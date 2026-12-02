import CoreData
import Foundation
import Observation

/// Watches the iCloud sync of the life list, for the status row in Settings.
///
/// SwiftData syncs through `NSPersistentCloudKitContainer`, which reports each setup,
/// import and export as an event. No events at all means sync is not running, usually
/// because the build has no iCloud entitlement (capabilities not set up yet).
@MainActor
@Observable
final class SyncMonitor {
    enum Status: Equatable {
        /// The build has no iCloud or App Group entitlement, or the store fell back to local.
        case unavailable
        /// Sync is set up but has not reported anything yet.
        case waiting
        case syncing
        case synced(Date)
        case failed(String)
    }

    /// Set when the SwiftData container could not be opened with CloudKit.
    static var cloudKitDisabled = false

    private(set) var status: Status

    init() {
        // The capabilities are enabled together; without the App Group, iCloud is missing too.
        let hasCapabilities = WidgetStore.directory != nil
        status = hasCapabilities ? .waiting : .unavailable
        _ = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            let finished = event.endDate
            let succeeded = event.succeeded
            let message = event.error?.localizedDescription
            MainActor.assumeIsolated {
                self?.record(finished: finished, succeeded: succeeded, error: message)
            }
        }
    }

    private func record(finished: Date?, succeeded: Bool, error: String?) {
        guard let finished else {
            if case .synced = status { return } // keep showing the last sync while busy
            status = .syncing
            return
        }
        status = succeeded ? .synced(finished) : .failed(error ?? String(localized: "Unknown error"))
    }

    /// Status after the container was created (it may have fallen back to local storage).
    var effectiveStatus: Status {
        Self.cloudKitDisabled ? .unavailable : status
    }
}
