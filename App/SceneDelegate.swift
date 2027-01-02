import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var enterClusterOnShow = false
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
        guard var presenter = window?.rootViewController, let presented = presenter.presentedViewController else { return tryJoin(link) }
        if presented is BoardViewController, presented.presentedViewController == nil { return tryJoin(link) }
        while let next = presenter.presentedViewController, next.presentedViewController != nil { presenter = next }
        presenter.dismiss(animated: false) { [weak self] in self?.tryJoin(link) }
    }

    private func tryJoin(_ link: PairingLink) {
        let title: String, message: String
        switch pairing.join(link) {
        case .joined: return
        case .unsent:
            title = "Changes are still sending"
            message = "Keep this board open until its changes reach the main node, then try again."
        case .failed(let error):
            title = "Could not open cluster"
            message = error.localizedDescription
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Keep board", style: .cancel) { [weak self] _ in self?.enterClusterOnShow = false })
        alert.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in self?.tryJoin(link) })
        var presenter = window?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        presenter?.present(alert, animated: true)
    }

    func show(_ opened: Pairing.Opened?) {
        let enterCluster = enterClusterOnShow
        enterClusterOnShow = false
        window?.rootViewController = HubViewController(opened: opened, clusters: pairing.knownClusters, enterCluster: enterCluster,
            remember: { [weak self] cluster in
                guard let self else { return }
                try self.pairing.remember(cluster)
            },
            select: { [weak self] node in
                self?.enterClusterOnShow = true
                self?.join(PairingLink(node: node))
            }, pair: { [weak self] link in self?.join(link) })
    }

    private static func link(in contexts: Set<UIOpenURLContext>) -> PairingLink? {
        contexts.lazy.compactMap { PairingLink($0.url.absoluteString) }.first
    }
}
