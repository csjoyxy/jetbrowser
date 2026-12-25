import UIKit
import WebKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var browserRootVC: BrowserViewController?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Configure persistent HTTP disk/memory cache so Back/Forward & revisited assets never re-download unnecessarily
        let cacheDir = (JBStoragePaths.effectiveDir() as NSString).appendingPathComponent("HTTPCache")
        URLCache.shared = URLCache(
            memoryCapacity: 4 * 1024 * 1024,
            diskCapacity: 48 * 1024 * 1024,
            directory: URL(fileURLWithPath: cacheDir, isDirectory: true)
        )
        HTTPCookieStorage.shared.cookieAcceptPolicy = .always

        // Apply process-level Lockdown Mode policy BEFORE any WKWebView / WKProcessPool is created!
        let initialConfig = BrowserConfig.load()
        JBLogger.shared.setLevel(initialConfig.effectiveLogLevel)
        let bootBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "?"
        if initialConfig.effectiveLogLevel != .off {
            let bootDateFormatter = DateFormatter()
            bootDateFormatter.locale = Locale(identifier: "en_US_POSIX")
            bootDateFormatter.dateFormat = "yyyy-MM-dd"
            let bootDate = bootDateFormatter.string(from: Date())
            JBLog(
                "BOOT",
                "=== JetBrowser v\(JBBridgeVersion()) (build \(bootBuild), \(JBBridgeGitCommit()), pid \(getpid()), \(bootDate)) ==="
            )
            let spi = JBBridgeProbePrivateWebKitSPIs()
            let bf = (spi["clearBFCache"]?.boolValue == true)
            let fc = (spi["flushCookiesComp"]?.boolValue == true)
            let fa = (spi["flushCookiesAlt"]?.boolValue == true)
            let wc = (spi["clearWebProcessCache"]?.boolValue == true)
            JBLog("PROBE-SPI", "clearBFCache=\(bf) flushCookiesWithComp=\(fc) flushCookiesAlt=\(fa) clearWebProcessCache=\(wc)")
        }
        let bootExitLine = JBLifecycleTracker.shared.evaluatePreviousSessionAndMarkBoot(
            currentBuild: bootBuild,
            currentPid: Int(getpid())
        )
        JBLog("BOOT-EXIT", bootExitLine)
        JBHealthMetrics.shared.markForegroundEntered()
        JBStorageAuditor.logColdStartSummaryAsync()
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
