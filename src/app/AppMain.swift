import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var browserRootVC: BrowserViewController?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Apply process-level Lockdown Mode exemption BEFORE any WKWebView / WKProcessPool is created!
        let initialConfig = BrowserConfig.load()
        let lockdownMode = JBLockdownPolicy.bridgeOverrideMode(for: initialConfig.lockdownGlobalPolicy)
        _ = JBBridgeSyncProcessLockdownState(lockdownMode)

        let rootVC = BrowserViewController()
        self.browserRootVC = rootVC

        let win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = rootVC
        win.makeKeyAndVisible()
        self.window = win

        if let launchURL = launchOptions?[.url] as? URL {
            rootVC.enqueueOrOpenExternalURL(launchURL)
        }
        return true
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        browserRootVC?.enqueueOrOpenExternalURL(url)
        return true
    }

    func application(
        _ application: UIApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any UIUserActivityRestoring]?) -> Void
    ) -> Bool {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
           let webURL = userActivity.webpageURL {
            browserRootVC?.enqueueOrOpenExternalURL(webURL)
            return true
        }
        return false
    }
}
