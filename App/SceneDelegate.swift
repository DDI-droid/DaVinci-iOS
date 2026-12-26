import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    lazy var pairing = Pairing(show: { [weak self] opened in self?.show(opened) })

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        self.window = window
        pairing.start(link: SceneDelegate.node(in: connectionOptions.urlContexts))
        window.makeKeyAndVisible()
    }

    /// The main node's pairing link, from the camera, AirDrop or a tap.
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let node = SceneDelegate.node(in: contexts) { join(node) }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        pairing.host?.enterForeground()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        pairing.host?.enterBackground()
    }

    func join(_ node: MainNode) {
        pairing.join(node)
    }

    /// What is still open over the old screen, such as the paste button, goes with it.
    func show(_ opened: Pairing.Opened?) {
        let screen = BoardViewController(opened: opened) { [weak self] node in self?.pairing.join(node) }
        guard let old = window?.rootViewController, old.presentedViewController != nil else {
            window?.rootViewController = screen
            return
        }
        old.dismiss(animated: false) { [weak window] in window?.rootViewController = screen }
    }

    private static func node(in contexts: Set<UIOpenURLContext>) -> MainNode? {
        contexts.lazy.compactMap { MainNode(link: $0.url) }.first
    }
}
