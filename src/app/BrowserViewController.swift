import UIKit
import SwiftUI
import WebKit
import Security

private final class AuthChallengeGuard {
    private let lock = NSLock()
    private var handler: ((URLSession.AuthChallengeDisposition, URLCredential?) -> Void)?

    init(_ handler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.handler = handler
    }

    func invoke(_ disposition: URLSession.AuthChallengeDisposition, credential: URLCredential? = nil) {
        var block: ((URLSession.AuthChallengeDisposition, URLCredential?) -> Void)?
        lock.lock()
        block = handler
        handler = nil
        lock.unlock()
        block?(disposition, credential)
    }

    deinit {
        invoke(.cancelAuthenticationChallenge, credential: nil)
    }
}

private final class JSAlertGuard {
    private var handler: (() -> Void)?
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    func invoke() { let b = handler; handler = nil; b?() }
    deinit { invoke() }
}

private final class JSConfirmGuard {
    private var handler: ((Bool) -> Void)?
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    func invoke(_ r: Bool) { let b = handler; handler = nil; b?(r) }
    deinit { invoke(false) }
}

private final class JSPromptGuard {
    private var handler: ((String?) -> Void)?
    init(_ handler: @escaping (String?) -> Void) { self.handler = handler }
    func invoke(_ s: String?) { let b = handler; handler = nil; b?(s) }
    deinit { invoke(nil) }
}

final class BrowserViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
    private let config = BrowserConfig.load()
    private let runtime = JBRuntimeState()
    private let bookmarks = BookmarkSyncEngine.shared
    private let userscripts = UserscriptManager.shared
    private let purifier = DOMPurifier.shared

    private var webViews: [String: WKWebView] = [:]
    private var webViewLockdownStates: [String: Bool] = [:]
    private var customDataStores: [String: WKWebsiteDataStore] = [:]
    private var incognitoDataStore: WKWebsiteDataStore = .nonPersistent()
    private var errorOverlays: [String: ErrorOverlayView] = [:]
    private var registeredMenuCommandsByTabId: [String: [UserscriptMenuCommand]] = [:]
    private var activeDownloads: [ObjectIdentifier: DownloadEntry] = [:]

    private var progressObs: [String: NSKeyValueObservation] = [:]
    private var urlObs: [String: NSKeyValueObservation] = [:]
    private var titleObs: [String: NSKeyValueObservation] = [:]
    private var loadingObs: [String: NSKeyValueObservation] = [:]
    private var canGoBackObs: [String: NSKeyValueObservation] = [:]
    private var scrollObs: [String: NSKeyValueObservation] = [:]
    private var lastScrollYByTabId: [String: CGFloat] = [:]

    private let protectQueue = DispatchQueue(label: "com.lili.jetbrowser.protect")
    private let trustEvalQueue = DispatchQueue(label: "com.lili.jetbrowser.trust")
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var bgEpoch: UInt = 1
    private var fgProtectTimer: Timer?
    private var lastAutoTrimUptime: TimeInterval = 0
    private var lastAutoDeepTrimUptime: TimeInterval = 0
    private var lastMemWarningUptime: TimeInterval = 0
    private var lastLoggedApplyDigest: String = ""
    private var sessionTrustedCerts: [String: String] = [:]
    private var sessionBasicAuth: [String: URLCredential] = [:]

    private let webContainerView = UIView()
    private let startPageView = StartPageView()
    private let hibernatedBannerCard = UIView()
    private let bottomBar = BottomBarView()
    private let addressOverlay = AddressInputOverlayView()

    private let findBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let findField = UITextField()
    private let findResultLabel = UILabel()
    private var findBarBottomConstraint: NSLayoutConstraint!

    private let toastWrap = UIView()
    private let toastPill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let toastIcon = UIImageView()
    private let toastLabel = UILabel()
    private var toastHideWork: DispatchWorkItem?

    private var barBottomConstraints: [NSLayoutConstraint] = []
    private var barTopConstraints: [NSLayoutConstraint] = []
    private var webTopToSafeConstraint: NSLayoutConstraint!
    private var webTopToBarConstraint: NSLayoutConstraint!

    deinit {
        fgProtectTimer?.invalidate()
        toastHideWork?.cancel()
        NotificationCenter.default.removeObserver(self)
        for tid in Array(webViews.keys) {
            teardownWebView(forTabId: tid)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        JBLogger.shared.setEnabled(config.debugLoggingEnabled)
        let ramMB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
        JBLog("BOOT", "JetBrowser v\(JBBridgeVersion()) (\(JBBridgeGitCommit())) launched | iOS \(UIDevice.current.systemVersion) | RAM=\(ramMB)MB | hostPID=\(getpid()) | tabs=\(config.tabs.count)")

        writeBgEpochToken(bgEpoch)
        bindRuntimeCallbacks()

        // Must run before instantiating the first WKWebView so WebContent launches with Lockdown exemption
        syncLockdownModeEnvironment(reason: "boot-pre-webview", recreateAffected: false)
        JBBridgeRegisterLockdownConfigChangedHandler { [weak self] in
            self?.syncLockdownModeEnvironment(reason: "darwin-notify", recreateAffected: true)
        }

        purifier.prepareRuleList { [weak self] compiled in
            guard let self = self, let list = compiled else { return }
            for (tid, wv) in self.webViews {
                if let tab = self.tab(forId: tid), self.config.effectivePurifierEnabled(for: tab) {
                    wv.configuration.userContentController.add(list)
                }
            }
        }

        protectQueue.async {
            var code: Int32 = -1
            _ = JBBridgeRunJetBrowserCtl(["--probe"], &code)
            JBLog("BOOT", "jetbrowserctl --probe exitCode=\(code)")
        }

        setupLayout()
        applyAddressBarPositionConstraints()
        applyAppearanceStyles()
        selectCurrentTab(triggerWaves: false)
        startForegroundProtectTimer()

        if config.bookmarkSync.enabled && config.bookmarkSync.autoSyncEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self else { return }
                self.bookmarks.syncNow(config: self.config, silent: true) { ok, _ in
                    if ok { self.refreshStartPageIfVisible() }
                }
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidReceiveMemoryWarning), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    // MARK: - External URL Handling (Default Browser Registration)

    func handleIncomingURL(_ rawURL: URL) {
        let scheme = rawURL.scheme?.lowercased() ?? ""
        var targetURLString = ""

        if scheme == "http" || scheme == "https" {
            targetURLString = rawURL.absoluteString
        } else if scheme == "jetbrowser" {
            if let comps = URLComponents(url: rawURL, resolvingAgainstBaseURL: false),
               let qUrl = comps.queryItems?.first(where: { $0.name == "url" })?.value {
                targetURLString = JBURLHelper.normalize(qUrl)
            } else {
                let tail = rawURL.absoluteString.replacingOccurrences(of: "jetbrowser://", with: "")
                targetURLString = JBURLHelper.normalize(tail)
            }
        }

        let clean = JBURLHelper.sanitizePersistedURL(targetURLString)
        guard !clean.isEmpty else { return }
        JBLog("URL", "Incoming external URL -> opening tab url=\(JBLogger.maskURL(URL(string: clean)))")
        openURLInNewTab(clean, space: .defaultSpace)
    }

    // MARK: - Runtime Bindings

    private func bindRuntimeCallbacks() {
        runtime.onAddressBarLayoutChanged = { [weak self] in
            self?.applyAddressBarPositionConstraints()
        }
        runtime.onAppearanceChanged = { [weak self] in
            self?.applyAppearanceStyles()
        }
        runtime.onLockdownPolicyChanged = { [weak self] in
            self?.syncLockdownModeEnvironment(reason: "user-policy", recreateAffected: true)
        }
        runtime.onPurifierPolicyChanged = { [weak self] in
            self?.refreshPurifierAndPopupFlagsOnLiveWebViews()
        }
        runtime.onUserscriptsChanged = { [weak self] in
            self?.rebuildUserscriptsOnLiveWebViews()
        }
        runtime.onUAPolicyChanged = { [weak self] in
            self?.applyUAToLiveWebViewsAndReloadActive()
        }
        runtime.onUpdateTrustedCerts = { [weak self] in
            guard let self = self else { return }
            for host in Array(self.sessionTrustedCerts.keys) where self.config.trustedCerts[host] == nil {
                self.sessionTrustedCerts.removeValue(forKey: host)
            }
        }
        runtime.onApplyProtectionNow = { [weak self] in
            self?.scheduleApplyProtectionAsync { summary in
                self?.runtime.helperBannerText = summary
                self?.runtime.liveStatuses = self?.runtime.liveStatuses ?? [:]
            }
        }
        runtime.onTrimMemoryNow = { [weak self] in
            self?.performMemoryTrim(deep: true, reason: "user-manual", showToast: true, completion: nil)
        }
        runtime.onMemoryPolicyChanged = { [weak self] in
            self?.evaluateIdleAutoHibernation(reason: "policy-updated")
        }
        runtime.onRefreshLiveStatus = { [weak self] in
            self?.queryLiveStatusesAsync()
        }
        runtime.onClearAllWebsiteData = { [weak self] in
            self?.clearAllWebsiteData()
        }
        runtime.onClearIncognitoSpace = { [weak self] in
            self?.clearIncognitoSpace()
        }
        runtime.onOpenURLInNewTab = { [weak self] urlStr in
            self?.openURLInNewTab(urlStr, space: self?.config.activeSpace ?? .defaultSpace)
        }
        runtime.onReloadActiveTab = { [weak self] in
            self?.reloadCurrentTab()
        }
        runtime.buildDiagnosticHeader = { [weak self] in
            self?.buildDiagnosticHeaderText() ?? ""
        }
    }

    // MARK: - Layout Setup

    private func setupLayout() {
        webContainerView.translatesAutoresizingMaskIntoConstraints = false
        webContainerView.backgroundColor = .systemBackground
        view.addSubview(webContainerView)

        startPageView.onOpenURL = { [weak self] urlStr in
            self?.navigateCurrentTab(to: urlStr)
        }
        startPageView.onTapSearch = { [weak self] in
            self?.openAddressInput()
        }
        startPageView.onOpenBookmarks = { [weak self] in
            self?.presentBookmarkManagerSheet()
        }
        startPageView.onOpenUserscripts = { [weak self] in
            self?.presentUserscriptsSheet()
        }
        startPageView.onOpenHistory = { [weak self] in
            self?.presentHistoryDownloadsSheet()
        }
        startPageView.onOpenSettings = { [weak self] in
            self?.presentSettingsSheet()
        }
        startPageView.onUnfavoriteBookmark = { [weak self] node in
            guard let self = self else { return }
            let alert = UIAlertController(title: "取消起始页收藏「\(node.title)」？", message: nil, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: "从起始页移除", style: .destructive) { _ in
                self.bookmarks.toggleFavorite(id: node.id, config: self.config)
                self.refreshStartPageIfVisible()
            })
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            if let pop = alert.popoverPresentationController {
                pop.sourceView = self.view
                pop.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                pop.permittedArrowDirections = []
            }
            self.present(alert, animated: true)
        }
        webContainerView.addSubview(startPageView)

        view.addSubview(bottomBar)
        bottomBar.onBack = { [weak self] in self?.goBackCurrentTab() }
        bottomBar.onForward = { [weak self] in self?.goForwardCurrentTab() }
        bottomBar.onAddressTap = { [weak self] in self?.openAddressInput() }
        bottomBar.onReloadOrStop = { [weak self] in self?.reloadOrStopCurrentTab() }
        bottomBar.onTabsTap = { [weak self] in self?.openTabSwitcher() }
        bottomBar.onTabsLongPress = { [weak self] in
            guard let self = self else { return }
            self.createNewTab(in: self.config.activeSpace, select: true)
        }
        bottomBar.onMenuTap = { [weak self] in self?.showPageMenu() }
        bottomBar.onSwipePreviousTab = { [weak self] in self?.switchRelativeTab(delta: -1) }
        bottomBar.onSwipeNextOrNewTab = { [weak self] in self?.switchRelativeTab(delta: 1) }

        setupFindBar()
        setupTopToast()

        view.addSubview(addressOverlay)
        addressOverlay.onSubmitInput = { [weak self] input in
            self?.handleAddressSubmit(input)
        }
        addressOverlay.onSelectEngine = { [weak self] eng in
            self?.config.searchEngine = eng
            self?.config.save()
        }

        webTopToSafeConstraint = webContainerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        webTopToBarConstraint = webContainerView.topAnchor.constraint(equalTo: bottomBar.bottomAnchor)

        barBottomConstraints = [
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            webTopToSafeConstraint,
            webContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ]

        barTopConstraints = [
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            webTopToBarConstraint,
            webContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ]

        NSLayoutConstraint.activate([
            webContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            startPageView.topAnchor.constraint(equalTo: webContainerView.topAnchor),
            startPageView.leadingAnchor.constraint(equalTo: webContainerView.leadingAnchor),
            startPageView.trailingAnchor.constraint(equalTo: webContainerView.trailingAnchor),
            startPageView.bottomAnchor.constraint(equalTo: webContainerView.bottomAnchor),

            addressOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            addressOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            addressOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            addressOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func applyAddressBarPositionConstraints() {
        NSLayoutConstraint.deactivate(barBottomConstraints)
        NSLayoutConstraint.deactivate(barTopConstraints)
        if config.addressBarPosition == .bottom {
            NSLayoutConstraint.activate(barBottomConstraints)
        } else {
            NSLayoutConstraint.activate(barTopConstraints)
            bottomBar.setCompact(false, animated: false)
        }
        view.layoutIfNeeded()
    }

    private func setupFindBar() {
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.layer.cornerRadius = 16
        findBar.layer.cornerCurve = .continuous
        findBar.clipsToBounds = true
        findBar.isHidden = true
        view.addSubview(findBar)

        findField.translatesAutoresizingMaskIntoConstraints = false
        findField.placeholder = "页内查找关键词…"
        findField.font = .systemFont(ofSize: 14.5)
        findField.returnKeyType = .search
        findField.clearButtonMode = .whileEditing
        findField.addTarget(self, action: #selector(findQuerySubmitted), for: .editingDidEndOnExit)

        findResultLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        findResultLabel.textColor = .secondaryLabel

        let prevBtn = UIButton(type: .system)
        prevBtn.setImage(UIImage(systemName: "chevron.up"), for: .normal)
        prevBtn.addTarget(self, action: #selector(findPrevTapped), for: .touchUpInside)

        let nextBtn = UIButton(type: .system)
        nextBtn.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        nextBtn.addTarget(self, action: #selector(findNextTapped), for: .touchUpInside)

        let closeBtn = UIButton(type: .system)
        closeBtn.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeBtn.tintColor = .secondaryLabel
        closeBtn.addTarget(self, action: #selector(closeFindBar), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [findField, findResultLabel, prevBtn, nextBtn, closeBtn])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        findBar.contentView.addSubview(stack)

        findBarBottomConstraint = findBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -68)
        NSLayoutConstraint.activate([
            findBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            findBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            findBarBottomConstraint,
            findBar.heightAnchor.constraint(equalToConstant: 44),

            stack.leadingAnchor.constraint(equalTo: findBar.contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: findBar.contentView.trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: findBar.contentView.centerYAnchor)
        ])
    }

    private func setupTopToast() {
        toastWrap.translatesAutoresizingMaskIntoConstraints = false
        toastWrap.layer.shadowColor = UIColor.black.cgColor
        toastWrap.layer.shadowOpacity = 0.16
        toastWrap.layer.shadowRadius = 14
        toastWrap.layer.shadowOffset = CGSize(width: 0, height: 5)
        toastWrap.alpha = 0
        toastWrap.isHidden = true
        toastWrap.isUserInteractionEnabled = false
        view.addSubview(toastWrap)

        toastPill.translatesAutoresizingMaskIntoConstraints = false
        toastPill.layer.cornerRadius = 18
        toastPill.layer.cornerCurve = .continuous
        toastPill.clipsToBounds = true
        toastWrap.addSubview(toastPill)

        toastIcon.translatesAutoresizingMaskIntoConstraints = false
        toastIcon.contentMode = .scaleAspectFit
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        toastLabel.numberOfLines = 1
        toastLabel.lineBreakMode = .byTruncatingTail

        let st = UIStackView(arrangedSubviews: [toastIcon, toastLabel])
        st.translatesAutoresizingMaskIntoConstraints = false
        st.axis = .horizontal
        st.alignment = .center
        st.spacing = 6.5
        toastPill.contentView.addSubview(st)

        NSLayoutConstraint.activate([
            toastWrap.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            toastWrap.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastWrap.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            toastWrap.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            toastWrap.heightAnchor.constraint(equalToConstant: 36),

            toastPill.topAnchor.constraint(equalTo: toastWrap.topAnchor),
            toastPill.leadingAnchor.constraint(equalTo: toastWrap.leadingAnchor),
            toastPill.trailingAnchor.constraint(equalTo: toastWrap.trailingAnchor),
            toastPill.bottomAnchor.constraint(equalTo: toastWrap.bottomAnchor),

            toastIcon.widthAnchor.constraint(equalToConstant: 15),
            toastIcon.heightAnchor.constraint(equalToConstant: 15),
            st.leadingAnchor.constraint(equalTo: toastPill.contentView.leadingAnchor, constant: 13),
            st.trailingAnchor.constraint(equalTo: toastPill.contentView.trailingAnchor, constant: -14),
            st.centerYAnchor.constraint(equalTo: toastPill.contentView.centerYAnchor)
        ])
    }

    private func showTopToast(symbol: String, tint: UIColor, text: String) {
        toastHideWork?.cancel()
        toastIcon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold))
        toastIcon.tintColor = JBGlassPalette.foreground(for: JBGlassPalette.role(for: tint))
        toastLabel.text = text
        view.bringSubviewToFront(toastWrap)
        toastWrap.isHidden = false
        toastWrap.transform = CGAffineTransform(translationX: 0, y: -16)
        toastWrap.alpha = 0
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut]) {
            self.toastWrap.alpha = 1
            self.toastWrap.transform = .identity
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            UIView.animate(withDuration: 0.2) {
                self.toastWrap.alpha = 0
            } completion: { _ in
                self.toastWrap.isHidden = true
            }
        }
        toastHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }

    // MARK: - Tab & Space Management

    private func tabIndex(forId id: String) -> Int? {
        config.tabs.firstIndex(where: { $0.id == id })
    }

    private func tab(forId id: String) -> BrowserTab? {
        config.tabs.first(where: { $0.id == id })
    }

    private func tabId(for webView: WKWebView?) -> String? {
        guard let wv = webView else { return nil }
        return webViews.first(where: { $0.value === wv })?.key
    }

    private func awakeTabs() -> [BrowserTab] {
        config.tabs.filter { !$0.isStartPage && !$0.isHibernated && webViews[$0.id] != nil }
    }

    @discardableResult
    private func createNewTab(in space: BrowserSpace, urlString: String = "", select: Bool = true) -> BrowserTab {
        let tab = BrowserTab(space: space)
        var created = tab
        if !urlString.isEmpty {
            created.urlString = JBURLHelper.sanitizePersistedURL(urlString)
            created.title = JBURLHelper.displayHost(created.urlString)
        }
        config.tabs.append(created)
        if select {
            config.activeSpace = space
            config.selectedTabId = created.id
        }
        config.saveSession()
        if select {
            selectCurrentTab()
        } else {
            updateBottomBarForCurrentTab()
        }
        return created
    }

    private func openURLInNewTab(_ urlString: String, space: BrowserSpace) {
        if let cur = config.currentTab, cur.isStartPage, cur.space == space {
            navigateCurrentTab(to: urlString)
            return
        }
        _ = createNewTab(in: space, urlString: urlString, select: true)
    }

    private func closeTab(_ tab: BrowserTab) {
        teardownWebView(forTabId: tab.id)
        config.tabs.removeAll { $0.id == tab.id }
        let remainingInSpace = config.tabs(in: tab.space)
        if remainingInSpace.isEmpty {
            let fresh = BrowserTab(space: tab.space)
            config.tabs.append(fresh)
            config.activeTabIdBySpace[tab.space.rawValue] = fresh.id
        } else if config.activeTabIdBySpace[tab.space.rawValue] == tab.id {
            config.activeTabIdBySpace[tab.space.rawValue] = remainingInSpace.last?.id
        }
        config.saveSession()
        if config.activeSpace == tab.space {
            selectCurrentTab()
        }
    }

    private func switchRelativeTab(delta: Int) {
        let list = config.tabs(in: config.activeSpace)
        guard !list.isEmpty else { return }
        guard let curIdx = list.firstIndex(where: { $0.id == config.selectedTabId }) else {
            config.selectedTabId = list[0].id
            selectCurrentTab()
            return
        }
        let nextIdx = curIdx + delta
        if nextIdx < 0 {
            return
        }
        if nextIdx >= list.count {
            createNewTab(in: config.activeSpace, select: true)
            showTopToast(symbol: "plus.circle.fill", tint: .systemBlue, text: "已新建标签页")
            return
        }
        config.selectedTabId = list[nextIdx].id
        config.saveSession()
        selectCurrentTab()
    }

    private func navigateCurrentTab(to rawURL: String) {
        let clean = JBURLHelper.sanitizePersistedURL(rawURL)
        guard !clean.isEmpty, let url = URL(string: clean) else { return }
        if config.currentTab == nil {
            _ = createNewTab(in: config.activeSpace, urlString: clean, select: true)
            return
        }
        guard let cur = config.currentTab, let idx = tabIndex(forId: cur.id) else { return }
        let hadLiveWebView = (webViews[cur.id] != nil)
        config.tabs[idx].urlString = clean
        config.tabs[idx].isHibernated = false
        config.tabs[idx].lastActiveAt = Date()
        if config.tabs[idx].title == "起始页" || config.tabs[idx].title.isEmpty {
            config.tabs[idx].title = JBURLHelper.displayHost(clean)
        }
        config.saveSession()
        selectCurrentTab()
        if hadLiveWebView, let wv = webViews[cur.id] {
            let host = url.host?.lowercased() ?? ""
            let desiredUA = config.effectiveUAMode(for: config.tabs[idx], host: host)
            wv.customUserAgent = WebCompatEngine.userAgent(for: desiredUA)
            wv.load(URLRequest(url: url))
        }
    }

    private func handleAddressSubmit(_ input: String) {
        guard let url = JBURLHelper.resolveInputToURL(
            input,
            engine: config.searchEngine,
            customTemplate: config.customSearchTemplate
        ) else { return }
        navigateCurrentTab(to: url.absoluteString)
    }

    private func selectCurrentTab(triggerWaves: Bool = true) {
        if config.tabs(in: config.activeSpace).isEmpty {
            let t = BrowserTab(space: config.activeSpace)
            config.tabs.append(t)
            config.selectedTabId = t.id
            config.saveSession()
        }
        guard let tab = config.currentTab else { return }
        if config.selectedTabId != tab.id {
            config.selectedTabId = tab.id
        }
        if let idx = tabIndex(forId: tab.id) {
            config.tabs[idx].lastActiveAt = Date()
            if config.tabs[idx].isHibernated {
                config.tabs[idx].isHibernated = false
            }
        }
        let activeTab = config.currentTab ?? tab

        for (_, wv) in webViews {
            wv.isHidden = true
            wv.isUserInteractionEnabled = false
        }

        if activeTab.isStartPage {
            startPageView.isHidden = false
            webContainerView.bringSubviewToFront(startPageView)
            refreshStartPageIfVisible()
        } else {
            startPageView.isHidden = true
            let wv = ensureWebView(for: activeTab)
            attachWebViewIfNeeded(wv, forTabId: activeTab.id)
            wv.isHidden = false
            wv.isUserInteractionEnabled = true
            webContainerView.bringSubviewToFront(wv)
        }

        bottomBar.setCompact(false, animated: true)
        updateBottomBarForCurrentTab()
        enforceLiveWebViewPoolLimit()

        if triggerWaves {
            scheduleApplyProtectionAsync(completion: nil)
        }
    }

    private func refreshStartPageIfVisible() {
        guard !startPageView.isHidden else { return }
        let recents = bookmarks.nodes
            .filter { $0.type == .bookmark && !$0.isFavorite }
            .sorted { $0.updatedAt > $1.updatedAt }
        startPageView.refresh(space: config.activeSpace, favorites: bookmarks.favorites, recentBookmarks: recents)
    }

    private func updateBottomBarForCurrentTab() {
        guard let tab = config.currentTab else { return }
        let wv = webViews[tab.id]
        let urlStr = wv?.url?.absoluteString ?? tab.urlString
        let spaceCount = max(1, config.tabs(in: config.activeSpace).count)
        let lockdownActive = config.effectiveTabLockdownEnabled(
            for: tab,
            systemLockdownEnabled: runtime.systemLockdownEnabled,
            bypassIgnored: runtime.lockdownBypassDetected
        )
        let purifierActive = config.effectivePurifierEnabled(for: tab)
        bottomBar.configure(
            urlString: tab.isStartPage ? "" : urlStr,
            space: config.activeSpace,
            tabCount: spaceCount,
            canGoBack: wv?.canGoBack ?? false,
            isLoading: wv?.isLoading ?? false,
            progress: Float(wv?.estimatedProgress ?? 0),
            lockdownActive: lockdownActive,
            purifierActive: purifierActive
        )
    }

    // MARK: - WKWebView Lifecycle & Isolated Stores

    private func dataStore(for space: BrowserSpace) -> WKWebsiteDataStore {
        if space.isIncognito {
            return incognitoDataStore
        }
        guard let uuid = space.storeIdentifier else {
            return .default()
        }
        if let cached = customDataStores[uuid] {
            return cached
        }
        let created = JBBridgeCreateIsolatedDataStore(uuid, BrowserConfig.effectiveFallbackDataStoresDir())
        customDataStores[uuid] = created
        return created
    }

    private func ensureWebView(for tab: BrowserTab) -> WKWebView {
        if let existing = webViews[tab.id] {
            return existing
        }

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = dataStore(for: tab.space)
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let lockdownOn = config.effectiveTabLockdownEnabled(
            for: tab,
            systemLockdownEnabled: runtime.systemLockdownEnabled,
            bypassIgnored: runtime.lockdownBypassDetected
        )
        JBBridgeApplyWebpageLockdownPreference(cfg.defaultWebpagePreferences, lockdownOn)

        if config.unlockWebKitFeatures {
            let unlocked = JBBridgeUnlockWebKitExperimentalFeatures(cfg.preferences, true)
            if runtime.unlockedWebKitFeatures.isEmpty && !unlocked.isEmpty {
                runtime.unlockedWebKitFeatures = unlocked
                JBLog("WEBKIT", "Unlocked \(unlocked.count) WebKit features: \(unlocked.joined(separator: ","))")
            }
        }

        installScriptsAndHandlers(onto: cfg.userContentController, tab: tab)

        let wv = WKWebView(frame: webContainerView.bounds, configuration: cfg)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true

        let host = URL(string: tab.urlString)?.host?.lowercased() ?? ""
        let effUA = config.effectiveUAMode(for: tab, host: host)
        wv.customUserAgent = WebCompatEngine.userAgent(for: effUA)

        let tid = tab.id
        progressObs[tid] = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            guard let self = self, self.config.selectedTabId == tid else { return }
            self.updateBottomBarForCurrentTab()
        }
        loadingObs[tid] = wv.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
            guard let self = self, self.config.selectedTabId == tid else { return }
            self.updateBottomBarForCurrentTab()
        }
        canGoBackObs[tid] = wv.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            guard let self = self, self.config.selectedTabId == tid else { return }
            self.updateBottomBarForCurrentTab()
        }
        titleObs[tid] = wv.observe(\.title, options: [.new]) { [weak self] webView, _ in
            guard let self = self, let idx = self.tabIndex(forId: tid) else { return }
            let t = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !t.isEmpty {
                self.config.tabs[idx].title = t
            }
        }
        urlObs[tid] = wv.observe(\.url, options: [.new]) { [weak self] webView, _ in
            guard let self = self,
                  let curURL = webView.url,
                  let idx = self.tabIndex(forId: tid) else { return }
            let clean = JBURLHelper.sanitizePersistedURL(curURL.absoluteString)
            if !clean.isEmpty {
                self.config.tabs[idx].urlString = clean
                if self.config.selectedTabId == tid {
                    self.updateBottomBarForCurrentTab()
                }
            }
        }
        scrollObs[tid] = wv.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
            guard let self = self else { return }
            let maxScroll = max(1.0, sv.contentSize.height - sv.bounds.height)
            if maxScroll > 20.0, let idx = self.tabIndex(forId: tid) {
                let ratio = Double(min(1.0, max(0.0, sv.contentOffset.y / maxScroll)))
                self.config.tabs[idx].scrollYRatio = ratio
            }
            guard self.config.selectedTabId == tid,
                  self.config.addressBarPosition == .bottom,
                  sv.isDragging else { return }
            let y = sv.contentOffset.y
            let prev = self.lastScrollYByTabId[tid] ?? y
            let dy = y - prev
            self.lastScrollYByTabId[tid] = y
            if dy > 16 && y > 60 {
                self.bottomBar.setCompact(true, animated: true)
            } else if dy < -12 || y <= 10 {
                self.bottomBar.setCompact(false, animated: true)
            }
        }

        let overlay = ErrorOverlayView(frame: .zero)
        overlay.onRetry = { [weak self, weak wv] in
            self?.errorOverlays[tid]?.isHidden = true
            wv?.reload()
        }
        overlay.onGoHome = { [weak self] in
            guard let self = self, let idx = self.tabIndex(forId: tid) else { return }
            self.teardownWebView(forTabId: tid)
            self.config.tabs[idx].urlString = ""
            self.config.tabs[idx].title = "起始页"
            self.config.saveSession()
            self.selectCurrentTab()
        }
        wv.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: wv.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: wv.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: wv.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: wv.bottomAnchor)
        ])

        webViews[tid] = wv
        webViewLockdownStates[tid] = lockdownOn
        errorOverlays[tid] = overlay
        applyAppearanceStyle(to: wv)

        if let url = URL(string: tab.urlString) {
            wv.load(URLRequest(url: url))
        }
        JBLog("WEBKIT", "Created WKWebView tab=\(tid.prefix(6)) space=\(tab.space.rawValue) lockdown=\(lockdownOn)")
        return wv
    }

    private func installScriptsAndHandlers(onto ucc: WKUserContentController, tab: BrowserTab) {
        ucc.removeAllUserScripts()
        ucc.addUserScript(WebCompatEngine.compatPolyfillScript())
        ucc.addUserScript(WebCompatEngine.scrollRatioScript())
        ucc.addUserScript(WebCompatEngine.inputContrastFixScript())
        ucc.addUserScript(WebCompatEngine.memoryReliefHelperScript())
        ucc.addUserScript(WebCompatEngine.diagnosticJSErrorScript())
        ucc.addUserScript(DOMPurifier.popupBlockerScript())

        let flagScript = WKUserScript(
            source: "window.__jbBlockUnrequestedPopups=\(config.blockUnrequestedPopups ? "true" : "false");",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
        ucc.addUserScript(flagScript)

        for us in userscripts.buildDocumentUserScripts() {
            ucc.addUserScript(us)
        }

        if config.effectivePurifierEnabled(for: tab), let rules = purifier.cachedRuleList {
            ucc.add(rules)
        }

        ucc.removeScriptMessageHandler(forName: "jbDiag")
        ucc.removeScriptMessageHandler(forName: "jbGM")
        ucc.add(WeakScriptMessageProxy(target: self), name: "jbDiag")
        ucc.add(WeakScriptMessageProxy(target: self), name: "jbGM")
    }

    private func attachWebViewIfNeeded(_ wv: WKWebView, forTabId tid: String) {
        if wv.superview !== webContainerView {
            wv.frame = webContainerView.bounds
            webContainerView.insertSubview(wv, belowSubview: startPageView)
            NSLayoutConstraint.activate([
                wv.topAnchor.constraint(equalTo: webContainerView.topAnchor),
                wv.leadingAnchor.constraint(equalTo: webContainerView.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: webContainerView.trailingAnchor),
                wv.bottomAnchor.constraint(equalTo: webContainerView.bottomAnchor)
            ])
            webContainerView.layoutIfNeeded()
        }
        runtime.detachedTabIds.remove(tid)
    }

    private func teardownWebView(forTabId tid: String) {
        guard let old = webViews.removeValue(forKey: tid) else { return }
        old.stopLoading()
        old.configuration.userContentController.removeScriptMessageHandler(forName: "jbDiag")
        old.configuration.userContentController.removeScriptMessageHandler(forName: "jbGM")
        progressObs.removeValue(forKey: tid)?.invalidate()
        urlObs.removeValue(forKey: tid)?.invalidate()
        titleObs.removeValue(forKey: tid)?.invalidate()
        loadingObs.removeValue(forKey: tid)?.invalidate()
        canGoBackObs.removeValue(forKey: tid)?.invalidate()
        scrollObs.removeValue(forKey: tid)?.invalidate()
        old.navigationDelegate = nil
        old.uiDelegate = nil
        old.removeFromSuperview()
        errorOverlays.removeValue(forKey: tid)
        webViewLockdownStates.removeValue(forKey: tid)
        registeredMenuCommandsByTabId.removeValue(forKey: tid)
        runtime.detachedTabIds.remove(tid)
        lastScrollYByTabId.removeValue(forKey: tid)
    }

    // MARK: - Policy Refreshers

    private func applyAppearanceStyles() {
        let mode = JBAppearanceHelper.normalizeGlobal(config.appearanceMode)
        overrideUserInterfaceStyle = JBAppearanceHelper.uiStyle(for: mode, fallback: .unspecified)
        if let presented = presentedViewController {
            presented.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        }
        for wv in webViews.values {
            applyAppearanceStyle(to: wv)
        }
        bottomBar.updateChromeColors()
    }

    private func applyAppearanceStyle(to wv: WKWebView) {
        let mode = JBAppearanceHelper.normalizeGlobal(config.appearanceMode)
        wv.overrideUserInterfaceStyle = JBAppearanceHelper.uiStyle(for: mode, fallback: .unspecified)
    }

    private func syncLockdownModeEnvironment(reason: String, recreateAffected: Bool) {
        let overrideMode = JBLockdownHelper.bridgeOverrideMode(for: config.lockdownPolicy)
        let procExempt = JBBridgeSyncProcessLockdownState(overrideMode)
        let sysLDM = JBBridgeIsSystemLockdownModeEnabled()
        let bypass = JBBridgeIsLockdownBypassIgnored()

        runtime.systemLockdownEnabled = sysLDM
        runtime.lockdownBypassDetected = bypass
        runtime.processLockdownExempted = procExempt
        runtime.dataContainerPath = JBBridgeResolveDataContainerPath()

        JBLog("LOCKDOWN", "reason=\(reason) policy=\(config.lockdownPolicy) sysLDM=\(sysLDM) bypass=\(bypass) exempt=\(procExempt)")
        guard recreateAffected else { return }

        var changedCurrent = false
        for tab in awakeTabs() {
            let desired = config.effectiveTabLockdownEnabled(
                for: tab,
                systemLockdownEnabled: sysLDM,
                bypassIgnored: bypass
            )
            if let prev = webViewLockdownStates[tab.id], prev != desired {
                snapshotScrollAndHibernate(tabId: tab.id, markHibernated: false)
                if tab.id == config.selectedTabId { changedCurrent = true }
            }
        }
        if changedCurrent {
            selectCurrentTab()
        }
    }

    private func refreshPurifierAndPopupFlagsOnLiveWebViews() {
        for (tid, wv) in webViews {
            guard let tab = tab(forId: tid) else { continue }
            let ucc = wv.configuration.userContentController
            ucc.removeAllContentRuleLists()
            if config.effectivePurifierEnabled(for: tab), let rules = purifier.cachedRuleList {
                ucc.add(rules)
            }
            let js = "window.__jbBlockUnrequestedPopups=\(config.blockUnrequestedPopups ? "true" : "false");"
            wv.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
        }
        updateBottomBarForCurrentTab()
    }

    private func rebuildUserscriptsOnLiveWebViews() {
        for (tid, wv) in webViews {
            guard let tab = tab(forId: tid) else { continue }
            installScriptsAndHandlers(onto: wv.configuration.userContentController, tab: tab)
        }
    }

    private func applyUAToLiveWebViewsAndReloadActive() {
        for (tid, wv) in webViews {
            guard let tab = tab(forId: tid) else { continue }
            let host = wv.url?.host?.lowercased() ?? URL(string: tab.urlString)?.host?.lowercased() ?? ""
            let eff = config.effectiveUAMode(for: tab, host: host)
            wv.customUserAgent = WebCompatEngine.userAgent(for: eff)
        }
        if let cur = config.currentTab, let wv = webViews[cur.id] {
            wv.reload()
        }
    }

    // MARK: - Actions & Menus

    private func goBackCurrentTab() {
        guard let cur = config.currentTab, let wv = webViews[cur.id] else { return }
        if wv.canGoBack { wv.goBack() }
    }

    private func goForwardCurrentTab() {
        guard let cur = config.currentTab, let wv = webViews[cur.id] else { return }
        if wv.canGoForward { wv.goForward() }
    }

    private func reloadOrStopCurrentTab() {
        guard let cur = config.currentTab, let wv = webViews[cur.id] else { return }
        if wv.isLoading {
            wv.stopLoading()
        } else {
            wv.reload()
        }
    }

    private func reloadCurrentTab() {
        guard let cur = config.currentTab, let wv = webViews[cur.id] else { return }
        wv.reload()
    }

    private func openAddressInput() {
        let curURL = config.currentTab.flatMap { tab in
            tab.isStartPage ? "" : (webViews[tab.id]?.url?.absoluteString ?? tab.urlString)
        } ?? ""
        addressOverlay.present(
            initialURL: curURL,
            engine: config.searchEngine,
            bookmarks: bookmarks.nodes,
            history: config.history
        )
    }

    private func openTabSwitcher() {
        queryLiveStatusesAsync()
        let switcher = TabSwitcherSheet(config: config, runtime: runtime)
        switcher.onSelectTab = { [weak self] tab in
            guard let self = self else { return }
            self.config.activeSpace = tab.space
            self.config.selectedTabId = tab.id
            self.config.saveSession()
            self.selectCurrentTab()
        }
        switcher.onCloseTab = { [weak self] tab in
            self?.closeTab(tab)
        }
        switcher.onNewTab = { [weak self] space in
            self?.createNewTab(in: space, select: true)
        }
        switcher.onSwitchSpace = { [weak self] space in
            guard let self = self else { return }
            self.config.activeSpace = space
            if self.config.tabs(in: space).isEmpty {
                _ = self.createNewTab(in: space, select: true)
            } else {
                self.config.saveSession()
                self.selectCurrentTab()
            }
        }
        switcher.onTogglePin = { [weak self] tab in
            guard let self = self, let idx = self.tabIndex(forId: tab.id) else { return }
            self.config.tabs[idx].isPinned.toggle()
            self.config.saveSession()
        }
        switcher.onToggleHibernate = { [weak self] tab in
            guard let self = self else { return }
            if tab.isHibernated {
                self.config.activeSpace = tab.space
                self.config.selectedTabId = tab.id
                self.selectCurrentTab()
            } else {
                self.snapshotScrollAndHibernate(tabId: tab.id, markHibernated: true)
            }
        }
        switcher.onMoveTabToSpace = { [weak self] tab, targetSpace in
            guard let self = self, let idx = self.tabIndex(forId: tab.id) else { return }
            self.teardownWebView(forTabId: tab.id)
            self.config.tabs[idx].space = targetSpace
            self.config.activeSpace = targetSpace
            self.config.selectedTabId = tab.id
            self.config.saveSession()
            self.selectCurrentTab()
        }
        switcher.onHibernateBackgroundTabs = { [weak self] space in
            guard let self = self else { return }
            var freed = 0
            for t in self.config.tabs(in: space) where !t.isStartPage && !t.isHibernated && t.id != self.config.selectedTabId {
                self.snapshotScrollAndHibernate(tabId: t.id, markHibernated: true)
                freed += 1
            }
            if freed > 0 {
                self.showTopToast(symbol: "moon.zzz.fill", tint: .systemIndigo, text: "已休眠 \(freed) 个后台标签")
            }
        }
        switcher.onClearIncognito = { [weak self] in
            self?.clearIncognitoSpace()
        }
        present(switcher, animated: true)
    }

    private func showPageMenu() {
        guard let tab = config.currentTab else { return }
        let wv = webViews[tab.id]
        let curURL = tab.isStartPage ? "" : (wv?.url?.absoluteString ?? tab.urlString)
        let isBookmarked = !curURL.isEmpty && bookmarks.isBookmarked(urlString: curURL)
        let host = URL(string: curURL)?.host?.lowercased() ?? ""
        let curUA = config.effectiveUAMode(for: tab, host: host)

        let tiles: [JBGlassTileItem] = [
            JBGlassTileItem(symbol: "chevron.forward", title: "前进", isEnabled: wv?.canGoForward ?? false) { [weak self] in
                self?.goForwardCurrentTab()
            },
            JBGlassTileItem(
                symbol: isBookmarked ? "bookmark.fill" : "bookmark",
                title: isBookmarked ? "已加书签" : "加书签",
                tint: .systemOrange,
                isActive: isBookmarked,
                isEnabled: !curURL.isEmpty
            ) { [weak self] in
                guard let self = self, !curURL.isEmpty else { return }
                if isBookmarked {
                    self.bookmarks.deleteBookmark(byURL: curURL, config: self.config)
                    self.showTopToast(symbol: "bookmark.slash", tint: .systemOrange, text: "已移出书签")
                } else {
                    _ = self.bookmarks.addBookmark(title: tab.title, urlString: curURL, isFavorite: true, config: self.config)
                    self.showTopToast(symbol: "bookmark.fill", tint: .systemOrange, text: "已收藏到书签与起始页")
                }
            },
            JBGlassTileItem(symbol: "plus", title: "新标签", tint: .systemBlue) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpace, select: true)
            },
            JBGlassTileItem(symbol: "eye.slash.fill", title: "无痕标签", tint: .systemPurple) { [weak self] in
                self?.createNewTab(in: .incognito, select: true)
            }
        ]

        var pageRows: [JBGlassRowItem] = []
        if !curURL.isEmpty {
            pageRows.append(JBGlassRowItem(
                symbol: "magnifyingglass",
                tint: .systemBlue,
                title: "页内查找关键词"
            ) { [weak self] in
                self?.openFindBar()
            })
            pageRows.append(JBGlassRowItem(
                symbol: curUA == .macDesktop ? "desktopcomputer" : "iphone",
                tint: .systemTeal,
                title: "切换浏览器 UA 标识",
                trailingText: curUA.shortName,
                showsChevron: true
            ) { [weak self] in
                self?.showQuickUAPicker(for: tab)
            })
            pageRows.append(JBGlassRowItem(
                symbol: "arrow.up.right.square",
                tint: .systemIndigo,
                title: "用外部浏览器打开（Safari / Reynard）",
                showsChevron: true
            ) { [weak self] in
                self?.showExternalBrowserPicker(for: curURL)
            })
            pageRows.append(JBGlassRowItem(
                symbol: "square.and.arrow.up",
                tint: .systemBlue,
                title: "分享当前网页…"
            ) { [weak self] in
                guard let self = self, let u = URL(string: curURL) else { return }
                let act = UIActivityViewController(activityItems: [u], applicationActivities: nil)
                if let pop = act.popoverPresentationController {
                    pop.sourceView = self.view
                    pop.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                    pop.permittedArrowDirections = []
                }
                self.present(act, animated: true)
            })
        }

        let gmCommands = registeredMenuCommandsByTabId[tab.id] ?? []
        if !gmCommands.isEmpty {
            for cmd in gmCommands {
                pageRows.append(JBGlassRowItem(
                    symbol: "terminal",
                    tint: .systemPurple,
                    title: "脚本菜单：\(cmd.title)"
                ) { [weak wv] in
                    let escaped = cmd.commandId.replacingOccurrences(of: "\"", with: "\\\"")
                    wv?.evaluateJavaScript("if(window.__jbGMInvokeMenu)window.__jbGMInvokeMenu(\"\(escaped)\");", in: nil, in: .page, completionHandler: nil)
                })
            }
        }

        let toolRows: [JBGlassRowItem] = [
            JBGlassRowItem(symbol: "bookmark.fill", tint: .systemBlue, title: "书签管理与 GitHub 云同步", showsChevron: true) { [weak self] in
                self?.presentBookmarkManagerSheet()
            },
            JBGlassRowItem(symbol: "terminal", tint: .systemPurple, title: "油猴脚本管理", showsChevron: true) { [weak self] in
                self?.presentUserscriptsSheet()
            },
            JBGlassRowItem(symbol: "clock", tint: .systemTeal, title: "浏览历史与文件下载", showsChevron: true) { [weak self] in
                self?.presentHistoryDownloadsSheet()
            },
            JBGlassRowItem(symbol: "wand.and.stars", tint: .systemGreen, title: "一键无损内存瘦身（不重载）") { [weak self] in
                self?.performMemoryTrim(deep: true, reason: "user-menu", showToast: true, completion: nil)
            },
            JBGlassRowItem(symbol: "slider.horizontal.3", tint: .secondaryLabel, title: "浏览器全部设置与诊断", showsChevron: true) { [weak self] in
                self?.presentSettingsSheet()
            }
        ]

        var sections: [[JBGlassRowItem]] = []
        if !pageRows.isEmpty { sections.append(pageRows) }
        sections.append(toolRows)

        let sheet = JBGlassSheetController(
            icon: tab.isStartPage
                ? .symbol(name: "safari.fill", top: .systemBlue, bottom: .systemTeal)
                : .siteTitle(tab.title),
            title: tab.isStartPage ? "JetBrowser" : tab.title,
            subtitle: curURL.isEmpty ? "原生零内存起始页 · \(config.activeSpace.fullTitle)" : curURL,
            tiles: tiles,
            sections: sections
        )
        sheet.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        present(sheet, animated: false)
    }

    private func showQuickUAPicker(for tab: BrowserTab) {
        let rows = UserAgentMode.allCases.map { mode in
            JBGlassRowItem(
                symbol: mode == .macDesktop ? "desktopcomputer" : "iphone",
                tint: .systemTeal,
                title: mode.displayName,
                isSelected: tab.uaMode == mode
            ) { [weak self] in
                guard let self = self, let idx = self.tabIndex(forId: tab.id) else { return }
                self.config.tabs[idx].uaMode = mode
                self.config.saveSession()
                if let wv = self.webViews[tab.id] {
                    wv.customUserAgent = WebCompatEngine.userAgent(for: mode)
                    wv.reload()
                }
            }
        }
        let sheet = JBGlassSheetController(
            icon: .symbol(name: "globe", top: .systemTeal, bottom: .systemBlue),
            title: "切换当前标签 UA",
            subtitle: "现代 Safari 18.4 可绕过绝大部分版本拦截",
            sections: [rows]
        )
        present(sheet, animated: false)
    }

    private func showExternalBrowserPicker(for urlString: String) {
        guard let url = URL(string: urlString) else { return }
        let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? urlString
        var rows: [JBGlassRowItem] = [
            JBGlassRowItem(symbol: "safari.fill", tint: .systemBlue, title: "系统 Safari") { [weak self] in
                if !JBBridgeOpenURLInSystemSafari(url) {
                    let safariTabURLStr: String
                    if #available(iOS 17.0, *), urlString.lowercased().hasPrefix("https://") {
                        safariTabURLStr = "x-safari-https://" + String(urlString.dropFirst(8))
                    } else {
                        safariTabURLStr = "com-apple-mobilesafari-tab:\(urlString)"
                    }
                    if let su = URL(string: safariTabURLStr), UIApplication.shared.canOpenURL(su) {
                        UIApplication.shared.open(su, options: [:], completionHandler: nil)
                    } else {
                        self?.showTopToast(symbol: "exclamationmark.triangle", tint: .systemOrange, text: "未检测到系统 Safari 兜底入口")
                    }
                }
            },
            JBGlassRowItem(symbol: "flame.fill", tint: .systemOrange, title: "Reynard (Gecko 内核)") { [weak self] in
                if let ru = URL(string: "reynard://open?url=\(encoded)"), UIApplication.shared.canOpenURL(ru) {
                    UIApplication.shared.open(ru, options: [:], completionHandler: nil)
                } else {
                    self?.showTopToast(symbol: "exclamationmark.triangle", tint: .systemOrange, text: "设备未安装 Reynard")
                }
            }
        ]

        let candidates: [(String, String, String)] = [
            ("Firefox", "flame", "firefox://open-url?url=\(encoded)"),
            ("Chrome", "globe", urlString.lowercased().hasPrefix("https://")
                ? "googlechromes://" + String(urlString.dropFirst(8))
                : "googlechrome://" + String(urlString.dropFirst(7))),
            ("Alook", "bolt.fill", "alook://\(urlString)")
        ]
        for (name, sym, targetStr) in candidates {
            if let u = URL(string: targetStr), UIApplication.shared.canOpenURL(u) {
                rows.append(JBGlassRowItem(symbol: sym, tint: .systemTeal, title: name) {
                    UIApplication.shared.open(u, options: [:], completionHandler: nil)
                })
            }
        }

        let sheet = JBGlassSheetController(
            icon: .symbol(name: "arrow.up.right.square", top: .systemIndigo, bottom: .systemBlue),
            title: "外部浏览器接力打开",
            subtitle: JBURLHelper.displayHost(urlString),
            sections: [rows]
        )
        present(sheet, animated: false)
    }

    // MARK: - Find in Page

    private func openFindBar() {
        findBar.isHidden = false
        findResultLabel.text = ""
        findField.becomeFirstResponder()
    }

    @objc private func closeFindBar() {
        findField.resignFirstResponder()
        findBar.isHidden = true
    }

    @objc private func findQuerySubmitted() {
        runFindInPage(backwards: false)
    }

    @objc private func findPrevTapped() {
        runFindInPage(backwards: true)
    }

    @objc private func findNextTapped() {
        runFindInPage(backwards: false)
    }

    private func runFindInPage(backwards: Bool) {
        guard let cur = config.currentTab,
              let wv = webViews[cur.id],
              let query = findField.text,
              !query.isEmpty else { return }
        let findCfg = WKFindConfiguration()
        findCfg.backwards = backwards
        findCfg.caseSensitive = false
        findCfg.wraps = true
        wv.find(query, configuration: findCfg) { [weak self] result in
            self?.findResultLabel.text = result.matchFound ? "已定位" : "无匹配"
        }
    }

    // MARK: - Modal Settings & Manager Presentations

    private func presentSwiftUIView<V: View>(_ rootView: V) {
        let host = UIHostingController(rootView: rootView)
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        host.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        present(host, animated: true)
    }

    private func presentSettingsSheet() {
        queryLiveStatusesAsync()
        presentSwiftUIView(BrowserSettingsView(
            config: config,
            runtime: runtime,
            bookmarks: bookmarks,
            userscripts: userscripts,
            onClose: { [weak self] in self?.dismiss(animated: true) }
        ))
    }

    private func presentBookmarkManagerSheet() {
        presentSwiftUIView(BookmarkManagerSheet(
            config: config,
            runtime: runtime,
            bookmarks: bookmarks,
            onOpenURL: { [weak self] u in self?.navigateCurrentTab(to: u) },
            onClose: { [weak self] in self?.dismiss(animated: true) }
        ))
    }

    private func presentUserscriptsSheet() {
        presentSwiftUIView(UserscriptsSheet(
            runtime: runtime,
            userscripts: userscripts,
            onClose: { [weak self] in self?.dismiss(animated: true) }
        ))
    }

    private func presentHistoryDownloadsSheet() {
        presentSwiftUIView(HistoryDownloadsSheet(
            config: config,
            onOpenURL: { [weak self] u in self?.navigateCurrentTab(to: u) },
            onClose: { [weak self] in self?.dismiss(animated: true) }
        ))
    }

    // MARK: - 4GB Memory Dehydration, Hibernation & Jetsam Guard

    private func snapshotScrollAndHibernate(tabId: String, markHibernated: Bool) {
        guard let idx = tabIndex(forId: tabId) else { return }
        if let wv = webViews[tabId] {
            if let liveURL = wv.url?.absoluteString {
                let clean = JBURLHelper.sanitizePersistedURL(liveURL)
                if !clean.isEmpty { config.tabs[idx].urlString = clean }
            }
            let sv = wv.scrollView
            let maxScroll = max(1.0, sv.contentSize.height - sv.bounds.height)
            if maxScroll > 20.0 {
                config.tabs[idx].scrollYRatio = Double(min(1.0, max(0.0, sv.contentOffset.y / maxScroll)))
            }
        }
        if markHibernated {
            config.tabs[idx].isHibernated = true
        }
        teardownWebView(forTabId: tabId)
        config.saveSession()
    }

    private func enforceLiveWebViewPoolLimit() {
        let liveBg = awakeTabs()
            .filter { $0.id != config.selectedTabId && !$0.isPinned }
            .sorted { $0.lastActiveAt < $1.lastActiveAt }
        var totalAwake = awakeTabs().count
        for candidate in liveBg {
            if totalAwake <= JBConstants.maxLiveWebViewsOn4GB { break }
            snapshotScrollAndHibernate(tabId: candidate.id, markHibernated: true)
            totalAwake -= 1
        }
    }

    private func evaluateIdleAutoHibernation(reason: String) {
        let mins = config.idleHibernateMinutes
        guard mins > 0 else { return }
        let threshold = TimeInterval(mins * 60)
        let now = Date()
        var hibernatedCount = 0

        for tab in awakeTabs() {
            if tab.id == config.selectedTabId || tab.isPinned { continue }
            if now.timeIntervalSince(tab.lastActiveAt) >= threshold {
                snapshotScrollAndHibernate(tabId: tab.id, markHibernated: true)
                hibernatedCount += 1
            }
        }
        if hibernatedCount > 0 {
            JBLog("HIBERNATE", "Auto-hibernated \(hibernatedCount) idle tab(s) reason=\(reason)")
        }
    }

    private func detachIdleBackgroundWebViewsIfNeeded() {
        guard config.idleDetachSeconds > 0 else { return }
        let threshold = TimeInterval(config.idleDetachSeconds)
        let now = Date()
        for tab in awakeTabs() where tab.id != config.selectedTabId {
            guard let wv = webViews[tab.id], wv.superview != nil, !wv.isLoading else { continue }
            if now.timeIntervalSince(tab.lastActiveAt) >= threshold {
                wv.isHidden = true
                wv.isUserInteractionEnabled = false
                wv.removeFromSuperview()
                runtime.detachedTabIds.insert(tab.id)
            }
        }
    }

    private func writeBgEpochToken(_ epoch: UInt) {
        let path = BrowserConfig.effectiveBgEpochPath()
        try? "\(epoch)\n".write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func collectTargetPIDStrings() -> (queryPIDs: [String], applySpecs: [String], hostBand: Int) {
        let awake = awakeTabs()
        let guardian = config.computedGuardianBands(awakeTabs: awake)
        var orderedPIDs: [Int32] = []
        var bandByPID: [Int32: Int] = [:]

        func record(_ p: Int32, band: Int) {
            guard p > 0 else { return }
            if let cur = bandByPID[p] {
                if band > cur { bandByPID[p] = band }
            } else {
                orderedPIDs.append(p)
                bandByPID[p] = band
            }
        }

        record(getpid(), band: guardian.hostBand)
        var pidMap: [String: Int32] = [:]
        for t in awake {
            let wv = webViews[t.id]
            let b = config.effectiveTabBand(for: t)
            let wpid = JBBridgeWebViewContentPID(wv)
            if wpid > 0 {
                record(wpid, band: b)
                pidMap[t.id] = wpid
            }
            record(JBBridgeWebViewProvisionalPID(wv), band: b)
            record(JBBridgeWebViewNetworkingPID(wv), band: guardian.auxBand)
            record(JBBridgeWebViewGPUPID(wv), band: guardian.auxBand)
        }
        if runtime.webPIDsByTabId != pidMap {
            runtime.webPIDsByTabId = pidMap
        }
        return (
            orderedPIDs.map { "\($0)" },
            orderedPIDs.map { "\($0):\(bandByPID[$0] ?? config.targetBand)" },
            guardian.hostBand
        )
    }

    private func startForegroundProtectTimer() {
        fgProtectTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 45.0, repeats: true) { [weak self] _ in
            guard let self = self, UIApplication.shared.applicationState == .active else { return }
            self.evaluateIdleAutoHibernation(reason: "fg-patrol")
            self.detachIdleBackgroundWebViewsIfNeeded()
            self.scheduleApplyProtectionAsync(completion: nil)
        }
        t.tolerance = 9.0
        fgProtectTimer = t
    }

    private func queryLiveStatusesAsync() {
        let collected = collectTargetPIDStrings()
        protectQueue.async { [weak self] in
            var args = ["--query"]
            args.append(contentsOf: collected.queryPIDs)
            var code: Int32 = -1
            let out = JBBridgeRunJetBrowserCtl(args, &code)
            let parsed = ProcStatus.parseHelperOutput(out)
            DispatchQueue.main.async {
                if !parsed.isEmpty {
                    self?.runtime.liveStatuses = parsed
                }
            }
        }
    }

    private func scheduleApplyProtectionAsync(completion: ((String) -> Void)?) {
        let collected = collectTargetPIDStrings()
        let band = config.targetBand
        let maxMB = config.maxMemoryMB
        protectQueue.async { [weak self] in
            var args = ["--apply", "\(band)", "\(maxMB)"]
            args.append(contentsOf: collected.applySpecs)
            var exitCode: Int32 = -1
            let out = JBBridgeRunJetBrowserCtl(args, &exitCode)
            let parsed = ProcStatus.parseHelperOutput(out)
            let summary = (exitCode == 0)
                ? "✓ Jetsam 护航中（主容器 \(collected.hostBand) 档 · 上限 \(maxMB) MB）"
                : "助手返回码 \(exitCode)（需 TrollStore 安装）"
            DispatchQueue.main.async {
                guard let self = self else { return }
                let digest = "rc=\(exitCode)|\(parsed.count)"
                if digest != self.lastLoggedApplyDigest || exitCode != 0 {
                    self.lastLoggedApplyDigest = digest
                    JBLog("JETSAM", "apply rc=\(exitCode) hostBand=\(collected.hostBand) tabs=\(self.awakeTabs().count)")
                }
                if !parsed.isEmpty {
                    self.runtime.liveStatuses = parsed
                }
                completion?(summary)
            }
        }
    }

    private func performMemoryTrim(
        deep: Bool,
        reason: String,
        showToast: Bool,
        completion: ((MemoryTrimSummary?) -> Void)?
    ) {
        guard !runtime.isTrimmingMemory else {
            completion?(nil)
            return
        }
        runtime.isTrimmingMemory = true
        let aggLit = deep ? "true" : "false"
        for (tid, wv) in webViews {
            let hidLit = (tid != config.selectedTabId) ? "true" : "false"
            wv.evaluateJavaScript("if(window.__jbTrimPageMemory)window.__jbTrimPageMemory({aggressive:\(aggLit),hiddenTab:\(hidLit)});", in: nil, in: .page, completionHandler: nil)
            JBBridgeTrimWebViewMemory(wv, deep, deep && (reason == "mem-warning") && tid != config.selectedTabId)
        }
        JBBridgeReleaseHostMemory()

        let collected = collectTargetPIDStrings()
        let modeArg = deep ? "deep" : "gentle"
        protectQueue.async { [weak self] in
            var trimArgs = ["--trim", modeArg]
            trimArgs.append(contentsOf: collected.queryPIDs)
            var trimCode: Int32 = -1
            let trimOut = JBBridgeRunJetBrowserCtl(trimArgs, &trimCode)
            let summary = MemoryTrimSummary.parseHelperOutput(trimOut)

            var applyArgs = ["--apply", "\(self?.config.targetBand ?? 85)", "\(self?.config.maxMemoryMB ?? 450)"]
            applyArgs.append(contentsOf: collected.applySpecs)
            var applyCode: Int32 = -1
            let applyOut = JBBridgeRunJetBrowserCtl(applyArgs, &applyCode)
            let applyStatuses = ProcStatus.parseHelperOutput(applyOut)

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.runtime.isTrimmingMemory = false
                if !applyStatuses.isEmpty { self.runtime.liveStatuses = applyStatuses }
                let saved = max(0, summary?.savedMB ?? 0)
                let after = summary?.afterMB ?? 0
                JBLog("MEM-TRIM", "mode=\(modeArg) reason=\(reason) saved=\(saved)MB after=\(after)MB")
                self.runtime.helperBannerText = saved > 0
                    ? "✓ 无损脱水释放 \(saved) MB（当前 \(after) MB）"
                    : "✓ 内存整理完成（当前 \(after) MB）"
                if showToast {
                    self.showTopToast(symbol: "wand.and.stars", tint: .systemTeal, text: self.runtime.helperBannerText)
                }
                completion?(summary)
            }
        }
    }

    @objc private func appDidEnterBackground() {
        fgProtectTimer?.invalidate()
        fgProtectTimer = nil
        evaluateIdleAutoHibernation(reason: "enter-bg")
        detachIdleBackgroundWebViewsIfNeeded()
        config.saveSession()

        // 0% CPU background sleep: no silent audio; just one short --bg-guard spawn via UIBackgroundTask
        bgEpoch &+= 1
        let epoch = bgEpoch
        writeBgEpochToken(epoch)
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "com.lili.jetbrowser.bg") { [weak self] in
            if let self = self, self.bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(self.bgTask)
                self.bgTask = .invalid
            }
        }

        let collected = collectTargetPIDStrings()
        let band = config.targetBand
        let maxMB = config.maxMemoryMB
        let epochPath = BrowserConfig.effectiveBgEpochPath()
        let logArg = config.debugLoggingEnabled ? JBLogger.logFilePath : "-"

        protectQueue.async { [weak self] in
            if self?.config.autoMemoryTrimEnabled == true && !collected.queryPIDs.isEmpty {
                var code: Int32 = -1
                _ = JBBridgeRunJetBrowserCtl(["--trim", "gentle"] + collected.queryPIDs, &code)
            }
            JBBridgeSpawnDetachedBgGuard(band, maxMB, epochPath, epoch, logArg, collected.applySpecs)
            DispatchQueue.main.async {
                if let self = self, self.bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.bgTask)
                    self.bgTask = .invalid
                }
            }
        }
    }

    @objc private func appWillEnterForeground() {
        bgEpoch &+= 1
        writeBgEpochToken(bgEpoch)
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        syncLockdownModeEnvironment(reason: "enter-fg", recreateAffected: true)
        evaluateIdleAutoHibernation(reason: "enter-fg")
        if let cur = config.currentTab, let wv = webViews[cur.id] {
            attachWebViewIfNeeded(wv, forTabId: cur.id)
        }
        startForegroundProtectTimer()
        scheduleApplyProtectionAsync(completion: nil)
    }

    @objc private func appDidReceiveMemoryWarning() {
        let now = ProcessInfo.processInfo.systemUptime
        let repeated = (lastMemWarningUptime > 0 && (now - lastMemWarningUptime) < 25.0)
        lastMemWarningUptime = now

        for tab in awakeTabs() where tab.id != config.selectedTabId {
            if let wv = webViews[tab.id], wv.superview != nil {
                wv.isHidden = true
                wv.removeFromSuperview()
                runtime.detachedTabIds.insert(tab.id)
            }
        }
        JBBridgeReleaseHostMemory()

        performMemoryTrim(deep: true, reason: "mem-warning", showToast: false) { [weak self] _ in
            guard let self = self, self.config.autoHibernateOnCriticalMemory else { return }
            let victims = self.awakeTabs()
                .filter { $0.id != self.config.selectedTabId && !$0.isPinned }
                .sorted { $0.lastActiveAt < $1.lastActiveAt }
            let countToEvict = repeated ? 2 : 1
            for v in victims.prefix(countToEvict) {
                self.snapshotScrollAndHibernate(tabId: v.id, markHibernated: true)
            }
        }
    }

    private func clearAllWebsiteData() {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let since = Date(timeIntervalSince1970: 0)
        var stores: [WKWebsiteDataStore] = [.default(), incognitoDataStore]
        stores.append(dataStore(for: .profile1))
        stores.append(dataStore(for: .profile2))
        let grp = DispatchGroup()
        for ds in stores {
            grp.enter()
            ds.removeData(ofTypes: types, modifiedSince: since) { grp.leave() }
        }
        grp.notify(queue: .main) { [weak self] in
            self?.reloadCurrentTab()
            self?.showTopToast(symbol: "trash", tint: .systemRed, text: "已清理全部网页数据")
        }
    }

    private func clearIncognitoSpace() {
        for t in config.tabs(in: .incognito) {
            teardownWebView(forTabId: t.id)
        }
        config.tabs.removeAll { $0.space == .incognito }
        incognitoDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: Date(timeIntervalSince1970: 0)) {}
        incognitoDataStore = .nonPersistent()
        if config.activeSpace == .incognito {
            _ = createNewTab(in: .incognito, select: true)
        }
        showTopToast(symbol: "eye.slash.fill", tint: .systemPurple, text: "已销毁全部无痕标签与数据")
    }

    private func buildDiagnosticHeaderText() -> String {
        let ramMB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
        let selfPid = getpid()
        let hostSt = runtime.liveStatuses[selfPid]
        var lines: [String] = []
        lines.append("=== JetBrowser 诊断摘要 ===")
        lines.append("版本: v\(JBBridgeVersion()) (\(JBBridgeGitCommit())) | iOS \(UIDevice.current.systemVersion) | RAM=\(ramMB) MB")
        lines.append("主进程: PID \(selfPid) | 档位 \(hostSt?.band ?? -1) | 内存 \(hostSt?.footprintMB ?? 0) MB")
        lines.append("锁定模式: 系统=\(runtime.systemLockdownEnabled) | 白名单=\(runtime.lockdownBypassDetected) | 策略=\(config.lockdownPolicy)")
        lines.append("标签总数: \(config.tabs.count) | 活跃 WebView: \(awakeTabs().count) | 书签: \(bookmarks.nodes.count) | 油猴: \(userscripts.scripts.filter(\.enabled).count)")
        lines.append("==========================")
        return lines.joined(separator: "\n")
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "jbDiag" {
            guard let dict = message.body as? [String: Any] else { return }
            let kind = (dict["k"] as? String) ?? "err"
            let msg = (dict["m"] as? String) ?? ""
            if kind == "popup_blocked" {
                JBLog("PURIFY", "Blocked unrequested popup: \(msg)")
                if !msg.isEmpty {
                    showTopToast(symbol: "shield.fill", tint: .systemOrange, text: "已拦截非手势恶意弹窗")
                }
                return
            }
            if config.debugLoggingEnabled && !msg.isEmpty {
                JBLog("JS-ERR", "(\(kind)) \(String(msg.prefix(200)))")
            }
            return
        }

        if message.name == "jbGM" {
            guard let dict = message.body as? [String: Any],
                  let op = dict["op"] as? String else { return }
            switch op {
            case "setValue":
                if let sid = dict["scriptId"] as? String,
                   let key = dict["key"] as? String,
                   let val = dict["val"] as? String {
                    userscripts.setKV(scriptId: sid, key: key, encodedValue: val)
                }
            case "deleteValue":
                if let sid = dict["scriptId"] as? String,
                   let key = dict["key"] as? String {
                    userscripts.deleteKV(scriptId: sid, key: key)
                }
            case "registerMenu":
                if let tid = tabId(for: message.webView),
                   let sid = dict["scriptId"] as? String,
                   let cid = dict["cmdId"] as? String,
                   let title = dict["title"] as? String {
                    var list = registeredMenuCommandsByTabId[tid] ?? []
                    if !list.contains(where: { $0.title == title && $0.scriptId == sid }) {
                        list.append(UserscriptMenuCommand(scriptId: sid, commandId: cid, title: title))
                        registeredMenuCommandsByTabId[tid] = list
                    }
                }
            case "xhr":
                if let wv = message.webView {
                    userscripts.performGMXHR(body: dict, webView: wv)
                }
            default:
                break
            }
        }
    }

    // MARK: - WKNavigationDelegate & WKDownloadDelegate

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let tid = tabId(for: webView) {
            errorOverlays[tid]?.isHidden = true
            registeredMenuCommandsByTabId.removeValue(forKey: tid)
        }
        updateBottomBarForCurrentTab()
        scheduleApplyProtectionAsync(completion: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let tid = tabId(for: webView), let idx = tabIndex(forId: tid) {
            errorOverlays[tid]?.isHidden = true
            let curURL = webView.url?.absoluteString ?? config.tabs[idx].urlString
            let title = webView.title ?? JBURLHelper.displayHost(curURL)
            config.tabs[idx].title = title
            if !config.tabs[idx].space.isIncognito {
                config.recordHistory(title: title, urlString: curURL)
            }
            let ratio = config.tabs[idx].scrollYRatio
            if ratio > 0.005 {
                webView.evaluateJavaScript("if(window.__jbSetScrollRatio)window.__jbSetScrollRatio(\(ratio));", in: nil, in: .page, completionHandler: nil)
                config.tabs[idx].scrollYRatio = 0
            }
            if let idleJS = userscripts.buildInjectionScript(for: curURL, runAt: .documentIdle) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak webView] in
                    webView?.evaluateJavaScript(idleJS, in: nil, in: .page, completionHandler: nil)
                }
            }
        }
        webView.evaluateJavaScript("if(window.__jbRecheckInputs)window.__jbRecheckInputs();", in: nil, in: .defaultClient, completionHandler: nil)
        updateBottomBarForCurrentTab()
        scheduleApplyProtectionAsync(completion: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavFailure(webView, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavFailure(webView, error: error)
    }

    private func handleNavFailure(_ webView: WKWebView, error: Error) {
        let nsErr = error as NSError
        if (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled) ||
            (nsErr.domain == "WebKitErrorDomain" && (nsErr.code == 102 || nsErr.code == 204)) {
            return
        }
        guard let tid = tabId(for: webView), let overlay = errorOverlays[tid] else { return }
        let failed = (nsErr.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            ?? webView.url?.absoluteString
            ?? tab(forId: tid)?.urlString
            ?? ""
        overlay.configure(error: nsErr, failedURL: failed, customTitle: nil, customDetail: nil)
        overlay.isHidden = false
        webView.bringSubviewToFront(overlay)
        updateBottomBarForCurrentTab()
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if !scheme.isEmpty && !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
            decisionHandler(.cancel)
            return
        }

        if (scheme == "http" || scheme == "https") &&
            url.path.lowercased().hasSuffix(".user.js") &&
            (navigationAction.targetFrame?.isMainFrame ?? true) {
            decisionHandler(.cancel)
            promptInstallUserscript(from: url)
            return
        }

        if let tid = tabId(for: webView), let tab = tab(forId: tid) {
            let host = url.host?.lowercased() ?? ""
            let desiredUA = WebCompatEngine.userAgent(for: config.effectiveUAMode(for: tab, host: host))
            if webView.customUserAgent != desiredUA {
                webView.customUserAgent = desiredUA
            }
        }

        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let url = navigationResponse.response.url,
           url.path.lowercased().hasSuffix(".user.js"),
           navigationResponse.isForMainFrame {
            decisionHandler(.cancel)
            promptInstallUserscript(from: url)
            return
        }
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disp = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
           disp.contains("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let dir = BrowserConfig.effectiveDownloadsDir()
        let safeName = suggestedFilename.isEmpty ? "download.bin" : (suggestedFilename as NSString).lastPathComponent
        var destURL = URL(fileURLWithPath: dir).appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            let stem = (safeName as NSString).deletingPathExtension
            let ext = (safeName as NSString).pathExtension
            let uniqueName = ext.isEmpty ? "\(stem)-\(Int(Date().timeIntervalSince1970))" : "\(stem)-\(Int(Date().timeIntervalSince1970)).\(ext)"
            destURL = URL(fileURLWithPath: dir).appendingPathComponent(uniqueName)
        }
        let entry = DownloadEntry(
            filename: destURL.lastPathComponent,
            sourceURL: response.url?.absoluteString ?? "",
            localPath: destURL.path,
            byteCount: max(0, response.expectedContentLength),
            status: "下载中"
        )
        DispatchQueue.main.async {
            self.activeDownloads[ObjectIdentifier(download)] = entry
            self.config.downloads.insert(entry, at: 0)
            self.config.saveDownloads()
            self.showTopToast(symbol: "arrow.down.circle.fill", tint: .systemBlue, text: "开始下载：\(entry.filename)")
        }
        completionHandler(destURL)
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        DispatchQueue.main.async {
            guard let entry = self.activeDownloads.removeValue(forKey: key) else { return }
            if let idx = self.config.downloads.firstIndex(where: { $0.id == entry.id }) {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: entry.localPath),
                   let sz = (attrs[.size] as? NSNumber)?.int64Value {
                    self.config.downloads[idx].byteCount = sz
                }
                self.config.downloads[idx].status = "已完成"
                self.config.saveDownloads()
            }
            self.showTopToast(symbol: "checkmark.circle.fill", tint: .systemGreen, text: "下载完成：\(entry.filename)")
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        DispatchQueue.main.async {
            guard let entry = self.activeDownloads.removeValue(forKey: key) else { return }
            if let idx = self.config.downloads.firstIndex(where: { $0.id == entry.id }) {
                self.config.downloads[idx].status = "失败"
                self.config.saveDownloads()
            }
            self.showTopToast(symbol: "xmark.circle.fill", tint: .systemRed, text: "下载失败：\(entry.filename)")
        }
    }

    private func promptInstallUserscript(from url: URL) {
        let alert = UIAlertController(
            title: "安装或更新油猴脚本？",
            message: url.absoluteString,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "下载并安装", style: .default) { [weak self] _ in
            self?.userscripts.installFromURL(url.absoluteString) { res in
                switch res {
                case .success(let item):
                    self?.rebuildUserscriptsOnLiveWebViews()
                    self?.showTopToast(symbol: "terminal", tint: .systemPurple, text: "已安装脚本「\(item.name)」")
                case .failure(let err):
                    self?.showTopToast(symbol: "xmark.circle.fill", tint: .systemRed, text: "安装失败：\(err.localizedDescription)")
                }
            }
        })
        present(alert, animated: true)
    }

    // MARK: - WKUIDelegate (New Tab, Context Menu Save Image, JS Dialogs)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            let space = tabId(for: webView).flatMap { tab(forId: $0)?.space } ?? config.activeSpace
            openURLInNewTab(url.absoluteString, space: space)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
        completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
    ) {
        let linkURL = elementInfo.linkURL
        webView.evaluateJavaScript("window.__jbLastImgSrc || '';", in: nil, in: .page) { [weak self, weak webView] result in
            let imgStr: String
            if case .success(let val) = result, let s = val as? String {
                imgStr = s
            } else {
                imgStr = ""
            }
            let imgURL = JBURLHelper.sanitizePersistedURL(imgStr)
            if linkURL == nil && imgURL.isEmpty {
                completionHandler(nil)
                return
            }
            let cfg = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                var items: [UIAction] = []
                if let link = linkURL {
                    items.append(UIAction(title: "在新标签页打开", image: UIImage(systemName: "plus.square.on.square")) { _ in
                        guard let self = self else { return }
                        self.openURLInNewTab(link.absoluteString, space: self.config.activeSpace)
                    })
                    items.append(UIAction(title: "在当前页打开", image: UIImage(systemName: "arrow.right.circle")) { _ in
                        webView?.load(URLRequest(url: link))
                    })
                    items.append(UIAction(title: "拷贝链接", image: UIImage(systemName: "doc.on.doc")) { _ in
                        UIPasteboard.general.string = link.absoluteString
                    })
                    items.append(UIAction(title: "外部浏览器打开…", image: UIImage(systemName: "safari")) { _ in
                        self?.showExternalBrowserPicker(for: link.absoluteString)
                    })
                }
                if !imgURL.isEmpty, let iu = URL(string: imgURL) {
                    items.append(UIAction(title: "保存图片到相册", image: UIImage(systemName: "photo")) { _ in
                        self?.saveImageToPhotoLibrary(from: iu)
                    })
                }
                return UIMenu(title: linkURL?.absoluteString ?? imgURL, children: items)
            }
            completionHandler(cfg)
        }
    }

    private func saveImageToPhotoLibrary(from url: URL) {
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let img = UIImage(data: data) else {
                DispatchQueue.main.async {
                    self?.showTopToast(symbol: "xmark.circle.fill", tint: .systemRed, text: "图片下载失败")
                }
                return
            }
            DispatchQueue.main.async {
                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                self?.showTopToast(symbol: "photo", tint: .systemGreen, text: "图片已保存到相册")
            }
        }.resume()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let g = JSAlertGuard(completionHandler)
        guard presentedViewController == nil else { g.invoke(); return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in g.invoke() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let g = JSConfirmGuard(completionHandler)
        guard presentedViewController == nil else { g.invoke(false); return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in g.invoke(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in g.invoke(true) })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let g = JSPromptGuard(completionHandler)
        guard presentedViewController == nil else { g.invoke(nil); return }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = defaultText }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in g.invoke(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak alert] _ in
            g.invoke(alert?.textFields?.first?.text ?? "")
        })
        present(alert, animated: true)
    }

    // MARK: - Auth Challenge (Self-Signed TLS & BasicAuth)

    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let guardObj = AuthChallengeGuard(completionHandler)
        let space = challenge.protectionSpace
        let method = space.authenticationMethod

        if method == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust {
            let host = space.host.lowercased()
            trustEvalQueue.async { [weak self] in
                var cfErr: CFError?
                if SecTrustEvaluateWithError(trust, &cfErr) {
                    DispatchQueue.main.async { guardObj.invoke(.performDefaultHandling) }
                    return
                }
                let info = JBBridgeExtractLeafCertInfo(trust)
                let fp = info["fingerprint"] ?? ""
                DispatchQueue.main.async {
                    guard let self = self else { guardObj.invoke(.cancelAuthenticationChallenge); return }
                    if !host.isEmpty && !fp.isEmpty && (self.config.trustedCerts[host] == fp || self.sessionTrustedCerts[host] == fp) {
                        guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
                        return
                    }
                    let alert = UIAlertController(
                        title: "证书不受系统信任",
                        message: "域名：\(host)\nSHA-256：\(JBURLHelper.shortFingerprint(fp))",
                        preferredStyle: .alert
                    )
                    if !host.isEmpty && !fp.isEmpty {
                        alert.addAction(UIAlertAction(title: "永久信任此域名", style: .default) { _ in
                            self.config.trustedCerts[host] = fp
                            self.config.save()
                            guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
                        })
                    }
                    alert.addAction(UIAlertAction(title: "仅本次信任", style: .default) { _ in
                        if !host.isEmpty && !fp.isEmpty { self.sessionTrustedCerts[host] = fp }
                        guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
                    })
                    alert.addAction(UIAlertAction(title: "拒绝", style: .cancel) { _ in
                        guardObj.invoke(.cancelAuthenticationChallenge)
                    })
                    self.present(alert, animated: true)
                }
            }
            return
        }

        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest {
            let host = space.host.lowercased()
            let key = "\(host):\(space.port):\(space.realm ?? "")"
            if challenge.previousFailureCount == 0, let cached = sessionBasicAuth[key] {
                guardObj.invoke(.useCredential, credential: cached)
                return
            }
            let alert = UIAlertController(title: "需要身份验证", message: "站点：\(host)", preferredStyle: .alert)
            alert.addTextField { tf in tf.placeholder = "用户名" }
            alert.addTextField { tf in tf.placeholder = "密码"; tf.isSecureTextEntry = true }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                guardObj.invoke(.cancelAuthenticationChallenge)
            })
            alert.addAction(UIAlertAction(title: "登录", style: .default) { [weak self, weak alert] _ in
                let user = alert?.textFields?.first?.text ?? ""
                let pass = alert?.textFields?.last?.text ?? ""
                let cred = URLCredential(user: user, password: pass, persistence: .forSession)
                self?.sessionBasicAuth[key] = cred
                guardObj.invoke(.useCredential, credential: cred)
            })
            present(alert, animated: true)
            return
        }

        guardObj.invoke(.performDefaultHandling)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tid = tabId(for: webView) else { return }
        JBLog("TERM", "WebContent terminated tab=\(tid.prefix(6))")
        if tid == config.selectedTabId && UIApplication.shared.applicationState == .active {
            webView.reload()
        }
    }
}
