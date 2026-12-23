import Foundation

/// Hands a photo from the share extension to the app, through a folder in the App Group container.
enum SharedPhotoInbox {
    /// Opens the app on the photo waiting in the inbox.
    static let openURL = URL(string: "animalguide://photo")!

    /// nil when the App Group entitlement is missing (e.g. unsigned simulator builds).
    /// Named "Inbox" like iOS's own folder for opened files: `SharedPhoto` deletes what it read there.
    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetStore.appGroupID)?
            .appending(path: "Inbox", directoryHint: .isDirectory)
    }

    /// Replaces whatever is waiting with a copy of this file, metadata included. False if that failed.
    static func save(_ file: URL, in directory: URL? = SharedPhotoInbox.directory) -> Bool {
        put(in: directory) { try FileManager.default.copyItem(at: file, to: $0) }
    }

    static func save(_ data: Data, in directory: URL? = SharedPhotoInbox.directory) -> Bool {
        put(in: directory) { try data.write(to: $0) }
    }

    /// The photo waiting to be identified.
    static func waiting(in directory: URL? = SharedPhotoInbox.directory) -> URL? {
        guard let directory else { return nil }
        return try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                            options: .skipsHiddenFiles).first
    }

    /// Written under a hidden name first, so the app never reads half a photo.
    private static func put(in directory: URL?, write: (URL) throws -> Void) -> Bool {
        guard let directory else { return false }
        let files = FileManager.default
        do {
            try? files.removeItem(at: directory)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = UUID().uuidString
            let partial = directory.appending(path: ".\(name)")
            try write(partial)
            try files.moveItem(at: partial, to: directory.appending(path: name))
            return true
        } catch {
            return false
        }
    }
}
