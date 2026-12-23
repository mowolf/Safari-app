import UIKit
import UniformTypeIdentifiers

/// "Animal Guide" in the share sheet: saves the shared photo for the app and opens it there in
/// Identify Photo.
final class ShareViewController: UIViewController {
    private var hasStarted = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        Task { await handOver() }
    }

    private func handOver() async {
        guard await savePhoto() else {
            show(title: String(localized: "Could Not Open Photo"), message: nil)
            return
        }
        if await openApp() {
            finish()
        } else {
            // The app picks the photo up the next time it is opened.
            show(title: String(localized: "Photo Ready"),
                 message: String(localized: "Open Animal Guide to identify it."))
        }
    }

    private func savePhoto() async -> Bool {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let image = UTType.image.identifier
        guard let provider = items.flatMap({ $0.attachments ?? [] })
            .first(where: { $0.hasItemConformingToTypeIdentifier(image) }) else { return false }
        // The original file, which keeps the date and place. It is gone once the handler returns.
        let isSaved = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: image) { @Sendable url, _ in
                continuation.resume(returning: url.map { SharedPhotoInbox.save($0) } ?? false)
            }
        }
        if isSaved { return true }
        // Some apps (and new screenshots) share an image that is not a file.
        guard provider.canLoadObject(ofClass: UIImage.self) else { return false }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { @Sendable object, _ in
                let data = (object as? UIImage)?.jpegData(compressionQuality: 0.9)
                continuation.resume(returning: data.map { SharedPhotoInbox.save($0) } ?? false)
            }
        }
    }

    /// Share extensions have no API to open their app; the application is reachable through the
    /// responder chain. If iOS ever stops that, the message above takes over.
    private func openApp() async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await withCheckedContinuation { continuation in
                    application.open(SharedPhotoInbox.openURL, options: [:]) {
                        continuation.resume(returning: $0)
                    }
                }
            }
            responder = current.next
        }
        return false
    }

    private func show(title: String, message: String?) {
        var content = UIContentUnavailableConfiguration.empty()
        content.image = UIImage(systemName: "camera.viewfinder")
        content.text = title
        content.secondaryText = message
        content.button = .borderedProminent()
        content.button.title = String(localized: "Done")
        content.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.finish() }
        contentUnavailableConfiguration = content
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
