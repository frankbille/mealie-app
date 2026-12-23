import LinkPresentation
import MealieKit
import SwiftUI

/// Shares Mealie's own public link to a recipe. Presented through UIKit because the link only exists after a
/// request, and the same flow has to work from a toolbar button and a context menu.
@MainActor
enum RecipeSharing {
    static func share(_ id: UUID, name: String, imageVersion: String?, session: AppSession, store: RecipeStore,
                      anchor: CGRect = .zero) async {
        do {
            let url = try await session.shareLink(for: id)
            try Task.checkCancellation()
            let photo = store.images.cachedImage(for: id, version: imageVersion, size: .full)
                ?? store.images.cachedImage(for: id, version: imageVersion, size: .thumbnail)
            let item = ShareItem(url: url, name: name, photo: photo.map { UIImage(cgImage: $0) })
            let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
            await present(sheet) { presenter in
                // iPad shows a popover and crashes without something to point at.
                guard let popover = sheet.popoverPresentationController, let view = presenter.view else { return }
                popover.sourceView = view
                if anchor.isEmpty {
                    popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                    popover.permittedArrowDirections = []
                } else {
                    popover.sourceRect = view.convert(anchor, from: nil)
                }
            }
        } catch is CancellationError {
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't share recipe"),
                                          message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            await present(alert)
        }
    }

    /// Waits out a closing context menu or sheet; presenting during a transition silently does nothing.
    private static func present(_ controller: UIViewController, prepare: (UIViewController) -> Void = { _ in }) async {
        for _ in 0..<30 {
            // A presentation can be deferred, so look again before trying once more.
            if controller.presentingViewController != nil { return }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive && $0.keyWindow != nil } ?? scenes.first
            guard var top = scene?.keyWindow?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            if top === controller { return }
            var wait = Duration.milliseconds(100)
            if !top.isBeingDismissed, !top.isBeingPresented, top.transitionCoordinator == nil {
                prepare(top)
                top.present(controller, animated: true)
                wait = .milliseconds(500)
            }
            try? await Task.sleep(for: wait)
        }
    }
}

private final class ShareItem: NSObject, UIActivityItemSource {
    private let url: URL
    private let name: String
    private let photo: UIImage?

    init(url: URL, name: String, photo: UIImage?) {
        self.url = url
        self.name = name
        self.photo = photo
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { url }

    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?) -> String { name }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = name
        metadata.originalURL = url
        metadata.url = url
        if let photo { metadata.imageProvider = NSItemProvider(object: photo) }
        return metadata
    }
}
