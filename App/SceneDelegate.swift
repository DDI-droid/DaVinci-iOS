import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    lazy var pairing = Pairing(show: { [weak self] opened in self?.show(opened) })

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        self.window = window
        pairing.start(link: SceneDelegate.link(in: connectionOptions.urlContexts))
        window.makeKeyAndVisible()
        if !UserDefaults.standard.bool(forKey: "openingSeen") {
            let opening = OpeningViewController { UserDefaults.standard.set(true, forKey: "openingSeen") }
            window.rootViewController?.present(opening, animated: false)
        }
    }

    /// The main node's pairing link, from the camera, AirDrop or a tap.
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let link = SceneDelegate.link(in: contexts) { join(link) }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        pairing.host?.enterForeground()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        pairing.host?.enterBackground()
    }

    /// What is still open over the screen, such as the paste button, closes first.
    func join(_ link: PairingLink) {
        guard let screen = window?.rootViewController, screen.presentedViewController != nil else { return pairing.join(link) }
        screen.dismiss(animated: false) { [weak self] in self?.pairing.join(link) }
    }

    func show(_ opened: Pairing.Opened?) {
        window?.rootViewController = HubViewController(opened: opened) { [weak self] link in self?.join(link) }
    }

    private static func link(in contexts: Set<UIOpenURLContext>) -> PairingLink? {
        contexts.lazy.compactMap { PairingLink($0.url.absoluteString) }.first
    }
}
