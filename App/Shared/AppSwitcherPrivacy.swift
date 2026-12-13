import UIKit

/// SwiftUI overlays on the library sit below sheets and full-screen sessions.
/// Cover the entire scene synchronously, before UIKit captures its preview.
@MainActor
final class AppSwitcherPrivacy: NSObject {
    private var covers: [ObjectIdentifier: UIWindow] = [:]

    override init() {
        super.init()
        let center = NotificationCenter.default
        for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification] {
            center.addObserver(self, selector: #selector(cover), name: name, object: nil)
        }
        for name in [UIScene.didActivateNotification, UIScene.didDisconnectNotification] {
            center.addObserver(self, selector: #selector(uncover), name: name, object: nil)
        }
    }

    @objc private func cover(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        let id = ObjectIdentifier(scene)
        guard covers[id] == nil else { return }

        let window = PreviewWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.isUserInteractionEnabled = false
        window.backgroundColor = .systemBackground
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        window.rootViewController = controller
        covers[id] = window
        window.isHidden = false
    }

    @objc private func uncover(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        covers.removeValue(forKey: ObjectIdentifier(scene))?.isHidden = true
    }
}

/// Never take keyboard focus from an in-progress login or terminal.
private final class PreviewWindow: UIWindow {
    override var canBecomeKey: Bool { false }
}
