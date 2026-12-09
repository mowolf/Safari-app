import SwiftUI
import Photos

/// The library's photos from one day, to pick a sighting's photos from. The system photo
/// picker can't filter by date, so this reads the library through PhotoKit; "Show All Photos"
/// falls back to the system picker.
struct DayPhotoPicker: View {
    let day: Date
    let maxSelection: Int
    var onPick: ([PHAsset]) -> Void
    var onShowAll: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var assets: [PHAsset] = []
    @State private var didLoad = false
    /// Local identifiers, in the order they were tapped.
    @State private var selection: [String] = []

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(day.formatted(date: .long, time: .omitted))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            let picked = selection.compactMap { id in assets.first { $0.localIdentifier == id } }
                            onPick(picked)
                            dismiss()
                        }
                        .disabled(selection.isEmpty)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Show All Photos", systemImage: "photo.on.rectangle", action: showAll)
                    }
                }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if !didLoad {
            ProgressView()
        } else if status != .authorized && status != .limited {
            ContentUnavailableView {
                Label("No Access to Photos", systemImage: "photo.badge.exclamationmark")
            } description: {
                Text("Allow Animal Guide to read your photos in Settings to see the photos of this day, or pick from all photos.")
            } actions: {
                Button("Show All Photos", action: showAll)
                    .buttonStyle(.glassProminent)
            }
        } else if assets.isEmpty {
            ContentUnavailableView {
                Label("No Photos on This Day", systemImage: "photo.on.rectangle.angled")
            } description: {
                if status == .limited {
                    Text("Only the photos you shared with Animal Guide are shown.")
                }
            } actions: {
                Button("Show All Photos", action: showAll)
                    .buttonStyle(.glassProminent)
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 2)], spacing: 2) {
                    ForEach(assets, id: \.localIdentifier) { asset in
                        cell(asset)
                    }
                }
            }
        }
    }

    private func cell(_ asset: PHAsset) -> some View {
        let order = selection.firstIndex(of: asset.localIdentifier)
        return Button {
            toggle(asset)
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { LibraryThumbnail(asset: asset) }
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if let order {
                        Text("\(order + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Color.accentColor, in: .circle)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .padding(6)
                    }
                }
                .opacity(order == nil && selection.count >= maxSelection ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(asset.creationDate?.formatted(date: .omitted, time: .shortened) ?? ""))
        .accessibilityAddTraits(order != nil ? .isSelected : [])
    }

    private func toggle(_ asset: PHAsset) {
        if let index = selection.firstIndex(of: asset.localIdentifier) {
            selection.remove(at: index)
        } else if selection.count < maxSelection {
            selection.append(asset.localIdentifier)
        }
    }

    private func showAll() {
        onShowAll()
        dismiss()
    }

    private func load() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        if status == .authorized || status == .limited {
            let start = Calendar.current.startOfDay(for: day)
            let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                            start as NSDate, end as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let result = PHAsset.fetchAssets(with: .image, options: options)
            assets = result.objects(at: IndexSet(integersIn: 0..<result.count))
        }
        didLoad = true
    }
}

/// A square thumbnail of a library photo.
private struct LibraryThumbnail: View {
    let asset: PHAsset
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.fill.tertiary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .task(id: asset.localIdentifier) {
                image = await PhotoLibrary.thumbnail(of: asset, side: 120 * displayScale)
            }
    }
}

@MainActor
enum PhotoLibrary {
    static func thumbnail(of asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat  // one callback
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            // @Sendable: PhotoKit calls back on its own queue.
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFill, options: options) { @Sendable image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// The photo's data, scaled down for a sighting. Position and date come from the library,
    /// which also knows them when the file's metadata doesn't.
    static func processedPhoto(_ asset: PHAsset) async -> SightingPhotoProcessing.Processed? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let data: Data? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { @Sendable data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data else { return nil }
        let libraryLocation = asset.location.map { GeoPoint($0.coordinate) }
        let libraryDate = asset.creationDate
        guard let processed = await Task.detached(operation: { SightingPhotoProcessing.process(data) }).value
        else { return nil }
        return SightingPhotoProcessing.Processed(imageData: processed.imageData,
                                                 thumbnailData: processed.thumbnailData,
                                                 takenAt: libraryDate ?? processed.takenAt,
                                                 location: libraryLocation ?? processed.location)
    }
}
