import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private lazy var pairing: Pairing = Pairing(show: { [weak self] opened in
        self?.window?.rootViewController = BoardViewController(opened: opened) { node in self?.pairing.join(node) }
    })

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        self.window = window
        pairing.start(link: SceneDelegate.node(in: connectionOptions.urlContexts))
        window.makeKeyAndVisible()
    }

    /// The main node's pairing link, from the camera, AirDrop or a tap.
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let node = SceneDelegate.node(in: contexts) { pairing.join(node) }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        pairing.host?.enterForeground()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        pairing.host?.enterBackground()
    }

    private static func node(in contexts: Set<UIOpenURLContext>) -> MainNode? {
        contexts.lazy.compactMap { MainNode(link: $0.url) }.first
    }
}
