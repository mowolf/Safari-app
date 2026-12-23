import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Prepares photos the user adds to a sighting: scaled down so they sync quickly through
/// iCloud, plus a small thumbnail for lists. Also reads when and where a photo was taken.
enum SightingPhotoProcessing {
    /// Longest side of the stored photo (about 400–700 KB as JPEG).
    static let maxPixelSize = 2048
    static let thumbnailPixelSize = 240

    struct Processed: Sendable {
        let imageData: Data
        let thumbnailData: Data?
        /// From the photo's metadata, when present.
        let takenAt: Date?
        /// The camera's clock when the photo was taken, in minutes since midnight.
        let takenMinute: Int?
        let location: GeoPoint?
    }

    /// Nil if the data is not an image.
    static func process(_ data: Data) -> Processed? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = jpeg(from: source, maxPixelSize: maxPixelSize, quality: 0.8) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return Processed(imageData: image,
                         thumbnailData: jpeg(from: source, maxPixelSize: thumbnailPixelSize, quality: 0.7),
                         takenAt: properties.flatMap(captureDate),
                         takenMinute: properties.flatMap(captureText).flatMap(ClockTime.minutes(in:)),
                         location: properties.flatMap(gpsPosition))
    }

    /// Downsampled image for display, without decoding the full-size photo.
    static func image(from data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = thumbnail(from: source, maxPixelSize: maxPixelSize) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func thumbnail(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // apply the EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func jpeg(from source: CGImageSource, maxPixelSize: Int, quality: Double) -> Data? {
        guard let image = thumbnail(from: source, maxPixelSize: maxPixelSize) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        // Only the pixels are kept: no GPS or other metadata ends up in iCloud or exports.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// "2026:08:03 07:45:10", on the camera's clock.
    private static func captureText(_ properties: [CFString: Any]) -> String? {
        (properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String
    }

    private static func captureDate(_ properties: [CFString: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = captureText(properties) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // The camera's local time; its UTC offset (e.g. "+03:00") is stored separately when
        // known. Without it, the photo is taken as shot in the device's current time zone.
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssxxx"
            if let date = formatter.date(from: text + offset) { return date }
        }
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    private static func gpsPosition(_ properties: [CFString: Any]) -> GeoPoint? {
        guard let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude] as? Double,
              let longitude = gps[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        let south = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S"
        let west = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W"
        return GeoPoint(latitude: south ? -latitude : latitude, longitude: west ? -longitude : longitude)
    }
}

/// Decoded sighting photos kept in memory, keyed by the photo's identity and size.
@MainActor
enum SightingPhotoCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 200
        return cache
    }()

    static func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    static func store(_ image: UIImage, for key: String) { cache.setObject(image, forKey: key as NSString) }
}
