import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var host: BoardHost?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let opened = BoardHost.open()
        host = try? opened.get()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = BoardViewController(opened: opened)
        window.makeKeyAndVisible()
        self.window = window
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        host?.enterForeground()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        host?.enterBackground()
    }
}
