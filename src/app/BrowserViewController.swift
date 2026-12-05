import UIKit
import SwiftUI
import WebKit
import Security
import UniformTypeIdentifiers

// MARK: - Thread-Safe One-Shot WebKit Completion Guards

private final class AuthChallengeGuard {
    private let lock = NSLock()
    private var handler: ((URLSession.AuthChallengeDisposition, URLCredential?) -> Void)?

    init(_ handler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.handler = handler
    }

    func invoke(_ disposition: URLSession.AuthChallengeDisposition, credential: URLCredential? = nil) {
        lock.lock()
        let block = handler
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
    func invoke() {
        let b = handler
        handler = nil
        b?()
    }
    deinit { invoke() }
}

private final class JSConfirmGuard {
    private var handler: ((Bool) -> Void)?
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    func invoke(_ val: Bool) {
        let b = handler
        handler = nil
        b?(val)
    }
    deinit { invoke(false) }
}

private final class JSPromptGuard {
    private var handler: ((String?) -> Void)?
    init(_ handler: @escaping (String?) -> Void) { self.handler = handler }
    func invoke(_ text: String?) {
        let b = handler
        handler = nil
        b?(text)
    }
    deinit { invoke(nil) }
}

private final class WebViewportContainerView: UIView {
    var onNativeTouchHit: (() -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit != nil && event?.type == .touches {
            onNativeTouchHit?()
        }
        return hit
    }
}

private final class DehydratedStandbyView: UIView {
    var onWake: (() -> Void)?

    private let backdropImageView = UIImageView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let cardView = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let domainLabel = UILabel()
    private let badgeView = UIView()
    private let badgeLabel = UILabel()
    private let wakeButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
        backgroundColor = .systemBackground

        backdropImageView.translatesAutoresizingMaskIntoConstraints = false
        backdropImageView.contentMode = .scaleAspectFill
        backdropImageView.alpha = 0.36
        addSubview(backdropImageView)

        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
        cardView.layer.cornerRadius = 22
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 0.6
        cardView.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.14
        cardView.layer.shadowRadius = 20
        cardView.layer.shadowOffset = CGSize(width: 0, height: 8)
        addSubview(cardView)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = .systemOrange
        iconView.image = UIImage(
            systemName: "moon.zzz.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        )

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 13, weight: .medium)
        domainLabel.textColor = .secondaryLabel
        domainLabel.textAlignment = .center
        domainLabel.lineBreakMode = .byTruncatingMiddle

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.14)
        badgeView.layer.cornerRadius = 11
        badgeView.layer.cornerCurve = .continuous

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.text = "已强制脱水释放内存 · 当前网页占用 0 MB"
        badgeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        badgeLabel.textColor = .systemOrange
        badgeLabel.textAlignment = .center
        badgeView.addSubview(badgeLabel)

        wakeButton.translatesAutoresizingMaskIntoConstraints = false
        wakeButton.setTitle("轻点立即恢复页面", for: .normal)
        wakeButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        wakeButton.setTitleColor(.white, for: .normal)
        wakeButton.backgroundColor = .systemBlue
        wakeButton.layer.cornerRadius = 14
        wakeButton.layer.cornerCurve = .continuous
        wakeButton.contentEdgeInsets = UIEdgeInsets(top: 11, left: 22, bottom: 11, right: 22)
        wakeButton.addTarget(self, action: #selector(handleWakeTap), for: .touchUpInside)

        for v in [iconView, titleLabel, domainLabel, badgeView, wakeButton] {
            cardView.addSubview(v)
        }

        NSLayoutConstraint.activate([
            backdropImageView.topAnchor.constraint(equalTo: topAnchor),
            backdropImageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropImageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropImageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -16),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 28),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),

            iconView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 24),
            iconView.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            iconView.heightAnchor.constraint(equalToConstant: 40),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20),

            domainLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            domainLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
            domainLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20),

            badgeView.topAnchor.constraint(equalTo: domainLabel.bottomAnchor, constant: 14),
            badgeView.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            badgeView.leadingAnchor.constraint(greaterThanOrEqualTo: cardView.leadingAnchor, constant: 16),
            badgeView.trailingAnchor.constraint(lessThanOrEqualTo: cardView.trailingAnchor, constant: -16),

            badgeLabel.topAnchor.constraint(equalTo: badgeView.topAnchor, constant: 6),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: -6),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 12),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -12),

            wakeButton.topAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: 18),
            wakeButton.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            wakeButton.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -22)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleWakeTap))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, domain: String, snapshot: UIImage?) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.text = cleanTitle.isEmpty ? (domain.isEmpty ? "已挂起标签页" : domain) : cleanTitle
        domainLabel.text = domain
        domainLabel.isHidden = domain.isEmpty
        backdropImageView.image = snapshot
        backdropImageView.isHidden = (snapshot == nil)
    }

    @objc private func handleWakeTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onWake?()
    }
}

// MARK: - BrowserViewController

final class BrowserViewController: UIViewController,
    WKNavigationDelegate,
    WKUIDelegate,
    WKDownloadDelegate,
    WKScriptMessageHandler,
    UIDocumentPickerDelegate,
    UIGestureRecognizerDelegate
{
    private var config: BrowserConfig = BrowserConfig.load()

    // DataStores per Space (Standard, Persona 1, Persona 2, Incognito)
    private lazy var standardDataStore: WKWebsiteDataStore = .default()
    private var persona1DataStore: WKWebsiteDataStore?
    private var persona2DataStore: WKWebsiteDataStore?
    private var incognitoDataStore: WKWebsiteDataStore = .nonPersistent()

    // Live WKWebViews keyed by TabItem.id (StartPage & Dehydrated tabs are NOT in this map -> 0 MB!)
    private var webViews: [String: WKWebView] = [:]
    private var kvoTokens: [String: [NSKeyValueObservation]] = [:]
    private var popupOpenerTabIds: [String: String] = [:]
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var pendingScrollRestoreRatio: [String: Double] = [:]
    private var crashedReloadOnceSet: Set<String> = []
    private var warmedStoreNetPIDs: [ObjectIdentifier: pid_t] = [:]
    private var tabLoadGeneration: [String: UInt64] = [:]

    private var unlockedWebKitFeaturesCount: Int = 0
    private var systemLockdownEnabled: Bool = false
    private var lockdownAppBypassIgnored: Bool = false
    private var lockdownWhitelistedDomains: Set<String> = []
    private var lastUserTouchTime: TimeInterval = 0
    private var lastBarTransitionAt: TimeInterval = 0
    private var isAddressBarMinimized: Bool = false
    private var panAnchorY: CGFloat = 0
    private var bgEpochCounter: UInt = 1
    private var lastDidFinishJetsamApplyAt: TimeInterval = 0
    private var idleDehydrateTimer: Timer?

    // UI Hierarchy (JetWeb-aligned non-overlapping viewport + Safari-interactive specular dock)
    private let webContainerView = WebViewportContainerView()
    private let dehydratedStandbyView = DehydratedStandbyView(frame: .zero)
    private var webScrollPanObserver: UIPanGestureRecognizer!
    private let startPageView = StartPageView(frame: .zero)
    private let errorOverlay = ErrorOverlayView(frame: .zero)
    private let addressBar = BottomBarView(frame: .zero)
    private let findBar = FindInPageBarView(frame: .zero)
    private let omnibarOverlay = AddressOmnibarOverlay(frame: .zero)

    private var dynamicLayoutConstraints: [NSLayoutConstraint] = []
    private var queuedExternalURLs: [URL] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        JBLogger.shared.setLevel(config.effectiveLogLevel)

        syncGlobalLockdownPolicy()
        JBBridgeRegisterLockdownConfigChangedHandler { [weak self] in
            guard let self = self else { return }
            self.syncGlobalLockdownPolicy()
            JBToastBanner.show(in: self.view, message: "已实时同步系统锁定模式白名单状态", symbol: "bolt.shield.fill", tint: .systemGreen)
        }

        DOMPurifier.shared.prepareRuleList { [weak self] _ in
            self?.refreshRuleListsOnLiveWebViews()
        }

        applyAppearanceStyle()
        setupViewHierarchy()
        wireCallbacks()
        registerLifecycleNotifications()

        ensureValidSelection(in: config.activeSpace)
        renderActiveTab()
        startForegroundIdleTimer()

        BookmarkSyncEngine.shared.triggerLaunchSilentSyncIfNeeded()

        if !queuedExternalURLs.isEmpty {
            let pending = queuedExternalURLs
            queuedExternalURLs.removeAll()
            for u in pending {
                handleIncomingExternalURL(u)
            }
        }
    }

    deinit {
        idleDehydrateTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Non-Overlapping Viewport & Safari-Interactive Expand/Collapse Dock

    private func setupViewHierarchy() {
        webContainerView.translatesAutoresizingMaskIntoConstraints = false
        webContainerView.backgroundColor = .systemBackground
        webContainerView.onNativeTouchHit = { [weak self] in
            self?.lastUserTouchTime = Date().timeIntervalSince1970
        }
        view.addSubview(webContainerView)

        // Native UIKit simultaneous vertical pan observer: drives Safari bottom-bar shrink/expand
        // with zero interference on WKScrollView, inner SPA scroll divs (Hermes), or CSP pages!
        let panObs = UIPanGestureRecognizer(target: self, action: #selector(handleWebViewportPan(_:)))
        panObs.cancelsTouchesInView = false
        panObs.delaysTouchesBegan = false
        panObs.delaysTouchesEnded = false
        panObs.delegate = self
        webContainerView.addGestureRecognizer(panObs)
        webScrollPanObserver = panObs

        dehydratedStandbyView.isHidden = true
        view.addSubview(dehydratedStandbyView)
        view.addSubview(startPageView)
        view.addSubview(errorOverlay)
        view.addSubview(findBar)
        view.addSubview(addressBar)
        view.addSubview(omnibarOverlay)

        NSLayoutConstraint.activate([
            webContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            dehydratedStandbyView.topAnchor.constraint(equalTo: webContainerView.topAnchor),
            dehydratedStandbyView.leadingAnchor.constraint(equalTo: webContainerView.leadingAnchor),
            dehydratedStandbyView.trailingAnchor.constraint(equalTo: webContainerView.trailingAnchor),
            dehydratedStandbyView.bottomAnchor.constraint(equalTo: webContainerView.bottomAnchor),

            startPageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            startPageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            errorOverlay.topAnchor.constraint(equalTo: webContainerView.topAnchor),
            errorOverlay.leadingAnchor.constraint(equalTo: webContainerView.leadingAnchor),
            errorOverlay.trailingAnchor.constraint(equalTo: webContainerView.trailingAnchor),
            errorOverlay.bottomAnchor.constraint(equalTo: webContainerView.bottomAnchor),

            addressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            addressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            findBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            findBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            omnibarOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            omnibarOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            omnibarOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            omnibarOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        rebuildDynamicViewportConstraints(animated: false)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === webScrollPanObserver {
            return true
        }
        return false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === webScrollPanObserver else { return true }
        let loc = webScrollPanObserver.location(in: webContainerView)
        let w = webContainerView.bounds.width
        // Never touch left/right 24pt screen edges reserved for WebKit back/forward swipe
        if w > 80 && (loc.x < 24 || loc.x > w - 24) {
            return false
        }
        let vel = webScrollPanObserver.velocity(in: webContainerView)
        // Ignore horizontal carousels & sliders
        return abs(vel.y) > abs(vel.x) * 1.15
    }

    @objc private func handleWebViewportPan(_ pan: UIPanGestureRecognizer) {
        guard config.isAutoHideBarEnabled,
              config.addressBarPosition == .bottom,
              currentTab?.isStartPage == false,
              omnibarOverlay.isHidden,
              findBar.isHidden,
              presentedViewController == nil else {
            return
        }

        let tr = pan.translation(in: view)
        switch pan.state {
        case .began:
            panAnchorY = tr.y
        case .changed:
            // Track extremum in current state so reversing finger direction mid-drag responds immediately
            if isAddressBarMinimized {
                if tr.y < panAnchorY { panAnchorY = tr.y }
            } else {
                if tr.y > panAnchorY { panAnchorY = tr.y }
            }
            let dy = tr.y - panAnchorY
            if dy <= -26 && !isAddressBarMinimized {
                // Finger dragging UP = scrolling DOWN the page -> shrink to Safari mini strip
                panAnchorY = tr.y
                setAddressBarMinimized(true, animated: true)
            } else if dy >= 24 && isAddressBarMinimized {
                // Finger dragging DOWN = scrolling UP the page -> expand full bar
                panAnchorY = tr.y
                setAddressBarMinimized(false, animated: true)
            }
        case .ended:
            let vy = pan.velocity(in: view).y
            if vy < -520 && !isAddressBarMinimized {
                setAddressBarMinimized(true, animated: true)
            } else if vy > 480 && isAddressBarMinimized {
                setAddressBarMinimized(false, animated: true)
            }
        default:
            break
        }
    }

    private func rebuildDynamicViewportConstraints(animated: Bool) {
        NSLayoutConstraint.deactivate(dynamicLayoutConstraints)

        let isStart = (currentTab?.isStartPage ?? true)
        let effectiveMin = !isStart && (config.addressBarPosition == .bottom) && isAddressBarMinimized

        addressBar.configureLayout(
            position: config.addressBarPosition,
            minimized: effectiveMin,
            safeAreaGuide: view.safeAreaLayoutGuide
        )

        var next: [NSLayoutConstraint] = []
        if config.addressBarPosition == .bottom {
            next.append(addressBar.bottomAnchor.constraint(equalTo: view.bottomAnchor))
            next.append(webContainerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor))
            next.append(webContainerView.bottomAnchor.constraint(equalTo: addressBar.topAnchor))
            next.append(startPageView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor))
            next.append(startPageView.bottomAnchor.constraint(equalTo: addressBar.topAnchor))
            next.append(findBar.bottomAnchor.constraint(equalTo: addressBar.topAnchor, constant: -8))
        } else {
            next.append(addressBar.topAnchor.constraint(equalTo: view.topAnchor))
            next.append(webContainerView.topAnchor.constraint(equalTo: addressBar.bottomAnchor))
            next.append(webContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor))
            next.append(startPageView.topAnchor.constraint(equalTo: addressBar.bottomAnchor))
            next.append(startPageView.bottomAnchor.constraint(equalTo: view.bottomAnchor))
            next.append(findBar.topAnchor.constraint(equalTo: addressBar.bottomAnchor, constant: 8))
        }

        dynamicLayoutConstraints = next
        NSLayoutConstraint.activate(next)

        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.view.layoutIfNeeded()
            }
        }
    }

    private func setAddressBarMinimized(_ minimized: Bool, animated: Bool) {
        let isStart = (currentTab?.isStartPage ?? true)
        let canMin = !isStart && (config.addressBarPosition == .bottom)
        let targetMin = canMin ? minimized : false
        guard isAddressBarMinimized != targetMin else {
            return
        }
        isAddressBarMinimized = targetMin
        lastBarTransitionAt = Date().timeIntervalSince1970
        addressBar.configureLayout(
            position: config.addressBarPosition,
            minimized: targetMin,
            safeAreaGuide: view.safeAreaLayoutGuide
        )
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.view.layoutIfNeeded()
            }
        }
    }

    private func applyAppearanceStyle() {
        let style: UIUserInterfaceStyle
        switch config.appearanceMode {
        case "light": style = .light
        case "dark": style = .dark
        default: style = .unspecified
        }
        overrideUserInterfaceStyle = style
        view.window?.overrideUserInterfaceStyle = style
    }

    private func syncGlobalLockdownPolicy() {
        systemLockdownEnabled = JBBridgeIsSystemLockdownModeEnabled()
        lockdownAppBypassIgnored = JBBridgeIsLockdownBypassIgnored()
        let mode = JBLockdownPolicy.bridgeOverrideMode(for: config.lockdownGlobalPolicy)
        let exempt = JBBridgeSyncProcessLockdownState(mode)
        let syncedDomains = JBBridgeLoadLockdownWhitelistedDomains()
        var merged = Set(syncedDomains.map { $0.lowercased() }.filter { !$0.isEmpty })
        for dom in config.effectiveCustomWhitelist {
            let norm = JBLockdownPolicy.normalizeDomainEntry(dom)
            if !norm.isEmpty {
                merged.insert(norm)
            }
        }
        lockdownWhitelistedDomains = merged
        JBLog(
            "LOCKDOWN",
            "Global policy=\(config.lockdownGlobalPolicy) sys=\(systemLockdownEnabled) appBypass=\(lockdownAppBypassIgnored) syncedSites=\(lockdownWhitelistedDomains.count) processExempt=\(exempt)"
        )
    }

    private func shouldEnforceLockdown(forURL urlString: String?) -> Bool {
        let host = JBURLHelper.hostKey(urlString)
        let siteLockdown = config.siteOverrides[host]?.lockdownMode ?? JBLockdownPolicy.inherit
        if siteLockdown == JBLockdownPolicy.enforce {
            return true
        }
        if siteLockdown == JBLockdownPolicy.exempt {
            return false
        }

        let globalPolicy = JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy)
        switch globalPolicy {
        case JBLockdownPolicy.enforce:
            return true
        case JBLockdownPolicy.exempt:
            return false
        default:
            // Default all sites to Lockdown Mode ON unless explicitly whitelisted (PerSitePreferences.db or JetBrowser custom whitelist)
            if JBLockdownPolicy.isHostWhitelisted(host, in: lockdownWhitelistedDomains) {
                return false
            }
            return true
        }
    }

    private func toggleDomainLockdownWhitelist(host: String, currentlyLocked: Bool) {
        let clean = JBLockdownPolicy.normalizeDomainEntry(host)
        let rawHost = JBURLHelper.hostKey(host)
        let target = clean.isEmpty ? rawHost : clean
        guard !target.isEmpty else { return }

        let willWhitelist = currentlyLocked
        let dbOK = JBBridgeSetDomainLockdownWhitelisted(target, willWhitelist)
        if !willWhitelist && !rawHost.isEmpty && rawHost != target {
            _ = JBBridgeSetDomainLockdownWhitelisted(rawHost, false)
        }

        var custom = Set(config.effectiveCustomWhitelist.map { JBLockdownPolicy.normalizeDomainEntry($0) }.filter { !$0.isEmpty })
        if willWhitelist {
            custom.insert(target)
        } else {
            custom.remove(target)
            if !rawHost.isEmpty { custom.remove(rawHost) }
        }
        config.customLockdownWhitelist = Array(custom).sorted()

        for key in Set([target, rawHost].filter { !$0.isEmpty }) {
            var ov = config.siteOverrides[key] ?? SitePolicyOverride()
            if willWhitelist {
                if ov.lockdownMode == JBLockdownPolicy.enforce {
                    ov.lockdownMode = JBLockdownPolicy.inherit
                }
            } else if ov.lockdownMode == JBLockdownPolicy.exempt {
                ov.lockdownMode = JBLockdownPolicy.inherit
            }
            config.siteOverrides[key] = ov.isDefault ? nil : ov
        }
        config.save()
        syncGlobalLockdownPolicy()

        if !willWhitelist {
            let checkHost = rawHost.isEmpty ? target : rawHost
            if JBLockdownPolicy.isHostWhitelisted(checkHost, in: lockdownWhitelistedDomains) || config.lockdownGlobalPolicy == JBLockdownPolicy.exempt {
                var ov = config.siteOverrides[checkHost] ?? SitePolicyOverride()
                ov.lockdownMode = JBLockdownPolicy.enforce
                config.siteOverrides[checkHost] = ov.isDefault ? nil : ov
                config.save()
            }
        }

        if let cur = currentTab, let wv = webViews[cur.id] {
            let nowLocked = shouldEnforceLockdown(forURL: cur.urlString)
            JBBridgeApplyWebpageLockdownPreference(wv.configuration.defaultWebpagePreferences, nowLocked)
            wv.reload()
        }
        refreshAddressBarState()

        let msg = willWhitelist
            ? (dbOK ? "已将 \(target) 加入例外白名单并同步安全模式库（JIT 满血放行）" : "已将 \(target) 加入本地例外白名单（JIT 满血放行）")
            : "已将 \(target) 移出白名单（恢复默认锁定模式防护）"
        JBToastBanner.show(
            in: view,
            message: msg,
            symbol: willWhitelist ? "bolt.shield.fill" : "lock.shield.fill",
            tint: willWhitelist ? .systemGreen : .systemOrange
        )
    }

    // MARK: - Wiring UI Callbacks

    private func wireCallbacks() {
        // StartPage
        startPageView.onOpenURLString = { [weak self] urlStr in
            self?.navigateCurrentTab(userInput: urlStr)
        }
        startPageView.onTapSearchBar = { [weak self] in
            self?.presentAddressOmnibar()
        }
        startPageView.onTapPasteAndGo = { [weak self] in
            guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !clip.isEmpty else {
                if let self = self {
                    JBToastBanner.show(in: self.view, message: "剪贴板为空", symbol: "doc.on.clipboard")
                }
                return
            }
            self?.navigateCurrentTab(userInput: clip)
        }
        startPageView.onTapManageBookmarks = { [weak self] in
            self?.presentBookmarkHub()
        }
        startPageView.onTapImportSafari = { [weak self] in
            guard let self = self else { return }
            switch BookmarkSyncEngine.shared.importSystemSafariBookmarks() {
            case .success(let cnt):
                JBToastBanner.show(in: self.view, message: "已从 Safari 导入 \(cnt) 条书签", symbol: "safari.fill")
            case .failure(let err):
                JBToastBanner.show(in: self.view, message: err.localizedDescription, symbol: "exclamationmark.triangle.fill")
            }
        }
        startPageView.onTapSyncGitHub = { [weak self] in
            guard let self = self else { return }
            if !BookmarkSyncEngine.shared.syncSettings.isConfigured {
                self.presentBookmarkHub()
                return
            }
            JBToastBanner.show(in: self.view, message: "正在执行 GitHub 书签云同步…", symbol: "icloud.and.arrow.up")
            BookmarkSyncEngine.shared.syncNow { [weak self] res in
                guard let self = self else { return }
                switch res {
                case .success(let msg):
                    JBToastBanner.show(in: self.view, message: msg, symbol: "checkmark.icloud.fill")
                case .failure(let err):
                    JBToastBanner.show(in: self.view, message: err.localizedDescription, symbol: "xmark.icloud.fill")
                }
            }
        }
        startPageView.onTapOpenSettings = { [weak self] in
            self?.presentGlobalSettings()
        }
        startPageView.onTapSetDefaultBrowser = { [weak self] in
            guard let self = self else { return }
            JBToastBanner.show(in: self.view, message: "正在将 JetBrowser 写入系统默认浏览器…", symbol: "safari.fill")
            JBBridgeSetDefaultBrowser("com.lili.jetbrowser") { [weak self] ok, activeID, detail in
                guard let self = self else { return }
                JBLog("DEFAULT_BROWSER", "startpage ok=\(ok) active=\(activeID) detail=\(detail)")
                self.startPageView.refreshDefaultBrowserBanner()
                JBToastBanner.show(
                    in: self.view,
                    message: detail,
                    symbol: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                )
            }
        }
        startPageView.onTapClearIncognito = { [weak self] in
            self?.wipeIncognitoSpace()
        }
        startPageView.onLongPressBookmark = { [weak self] node, sourceView in
            self?.presentBookmarkQuickActions(node: node, sourceView: sourceView)
        }

        // ErrorOverlay
        errorOverlay.onRetry = { [weak self] in
            guard let self = self else { return }
            let target = self.errorOverlay.failedURLString
            self.errorOverlay.isHidden = true
            if !target.isEmpty {
                self.navigateCurrentTab(userInput: target)
            } else if let wv = self.currentWebView {
                wv.reload()
            }
        }
        errorOverlay.onOpenExternal = { [weak self] in
            guard let self = self else { return }
            let urlStr = self.errorOverlay.failedURLString.isEmpty
                ? (self.currentTab?.urlString ?? "")
                : self.errorOverlay.failedURLString
            if let u = URL(string: urlStr) {
                self.presentExternalBrowserPicker(for: u)
            }
        }
        errorOverlay.onGoStartPage = { [weak self] in
            guard let self = self, let idx = self.currentTabIndex else { return }
            let tid = self.config.tabs[idx].id
            self.destroyWebView(forTabId: tid)
            self.config.tabs[idx].urlString = ""
            self.config.tabs[idx].title = "起始页"
            self.config.tabs[idx].isHibernated = false
            self.config.save()
            self.errorOverlay.isHidden = true
            self.renderActiveTab()
        }

        // AddressBar
        addressBar.onTapBack = { [weak self] in
            guard let self = self else { return }
            if let wv = self.currentWebView, wv.canGoBack {
                self.errorOverlay.isHidden = true
                wv.goBack()
            }
        }
        addressBar.onTapForward = { [weak self] in
            guard let self = self else { return }
            if let wv = self.currentWebView, wv.canGoForward {
                self.errorOverlay.isHidden = true
                wv.goForward()
            }
        }
        addressBar.onTapAddress = { [weak self] in
            self?.presentAddressOmnibar()
        }
        addressBar.onTapTranslate = { [weak self] in
            self?.togglePageTranslationOnCurrentTab()
        }
        addressBar.onSelectTranslateMode = { [weak self] mode in
            self?.switchPageTranslationModeOnCurrentTab(to: mode)
        }
        addressBar.onRestoreOriginal = { [weak self] in
            self?.restorePageTranslationOnCurrentTab()
        }
        addressBar.onToggleTranslateProvider = { [weak self] in
            self?.toggleTranslateProviderQuick()
        }
        addressBar.onTapReloadOrStop = { [weak self] in
            guard let self = self, let wv = self.currentWebView else { return }
            self.errorOverlay.isHidden = true
            if wv.isLoading {
                wv.stopLoading()
            } else {
                wv.reload()
            }
            self.refreshAddressBarState()
        }
        addressBar.onTapTabs = { [weak self] in
            self?.presentTabSwitcher()
        }
        addressBar.onQuickNewTab = { [weak self] in
            guard let self = self else { return }
            self.createNewTab(in: self.config.activeSpace, urlString: "", selectImmediately: true)
        }
        addressBar.onQuickNewIncognitoTab = { [weak self] in
            self?.switchSpace(to: .incognito)
            self?.createNewTab(in: .incognito, urlString: "", selectImmediately: true)
        }
        addressBar.onQuickDehydrateCurrentTab = { [weak self] in
            self?.forceDehydrateCurrentTab()
        }
        addressBar.onQuickCloseCurrentTab = { [weak self] in
            guard let self = self, let cur = self.currentTab else { return }
            self.closeTab(id: cur.id)
        }
        dehydratedStandbyView.onWake = { [weak self] in
            guard let self = self, let idx = self.currentTabIndex else { return }
            self.config.tabs[idx].isHibernated = false
            self.renderActiveTab()
        }
        addressBar.onTapMore = { [weak self] in
            self?.presentMoreControlSheet()
        }
        addressBar.onRequestMinimize = { [weak self] in
            self?.setAddressBarMinimized(true, animated: true)
        }
        addressBar.onRequestExpand = { [weak self] in
            self?.setAddressBarMinimized(false, animated: true)
        }
        addressBar.onSwipeAddressStep = { [weak self] step in
            self?.handleAddressSwipeStep(step)
        }

        // Omnibar
        omnibarOverlay.onSubmitInput = { [weak self] text in
            self?.omnibarOverlay.dismissOmnibar()
            self?.navigateCurrentTab(userInput: text)
        }
        omnibarOverlay.onSelectEngine = { [weak self] eng in
            self?.config.searchEngine = eng
            self?.config.save()
        }
        omnibarOverlay.onCancel = { [weak self] in
            self?.omnibarOverlay.dismissOmnibar()
        }

        // Find-in-page
        findBar.onQueryChanged = { [weak self] q in
            self?.runFindInPage(query: q)
        }
        findBar.onNavigateMatch = { [weak self] forward in
            self?.stepFindInPage(forward: forward)
        }
        findBar.onClose = { [weak self] in
            self?.clearFindInPage()
            self?.findBar.deactivate()
        }
    }

    // MARK: - Default Browser External URL Entry Point

    func enqueueOrOpenExternalURL(_ incomingURL: URL) {
        guard isViewLoaded else {
            queuedExternalURLs.append(incomingURL)
            return
        }
        handleIncomingExternalURL(incomingURL)
    }

    private func handleIncomingExternalURL(_ incomingURL: URL) {
        if UserscriptManager.isUserscriptURL(incomingURL) {
            promptAndInstallUserscript(from: incomingURL)
            return
        }
        guard let resolved = JBURLHelper.resolveIncomingExternalURL(
            incomingURL,
            engine: config.searchEngine,
            customTemplate: config.customSearchTemplate
        ) else {
            return
        }
        if config.activeSpace.isIncognito {
            switchSpace(to: .standard)
        }
        dismissPresentedIfNeeded { [weak self] in
            guard let self = self else { return }
            // Reuse current tab if it is an empty StartPage; otherwise open a fresh foreground tab
            if let cur = self.currentTab, cur.isStartPage {
                self.navigateCurrentTab(toURL: resolved)
            } else {
                self.createNewTab(in: .standard, urlString: resolved.absoluteString, selectImmediately: true)
            }
        }
    }

    private func dismissPresentedIfNeeded(then action: @escaping () -> Void) {
        if presentedViewController != nil {
            dismiss(animated: false, completion: action)
        } else {
            action()
        }
    }

    // MARK: - Multi-Space & Tab State Management

    private func tabs(in space: BrowserSpace) -> [TabItem] {
        config.tabs.filter { $0.space == space }
    }

    private var currentTabIndex: Int? {
        guard let selId = config.selectedTabIdsBySpace[config.activeSpace.rawValue] else { return nil }
        return config.tabs.firstIndex { $0.id == selId && $0.space == config.activeSpace }
    }

    private var currentTab: TabItem? {
        guard let idx = currentTabIndex else { return nil }
        return config.tabs[idx]
    }

    private var currentWebView: WKWebView? {
        guard let tab = currentTab else { return nil }
        return webViews[tab.id]
    }

    private func ensureValidSelection(in space: BrowserSpace) {
        let existing = tabs(in: space)
        if existing.isEmpty {
            let fresh = TabItem(space: space, title: "起始页", urlString: "")
            config.tabs.append(fresh)
            config.selectedTabIdsBySpace[space.rawValue] = fresh.id
            config.save()
            return
        }
        let sel = config.selectedTabIdsBySpace[space.rawValue]
        if sel == nil || !existing.contains(where: { $0.id == sel }) {
            config.selectedTabIdsBySpace[space.rawValue] = existing.last?.id
            config.save()
        }
    }

    private func switchSpace(to space: BrowserSpace) {
        captureCurrentTabScrollRatio()
        config.activeSpace = space
        ensureValidSelection(in: space)
        config.save()
        renderActiveTab()
    }

    @discardableResult
    private func createNewTab(in space: BrowserSpace, urlString: String, selectImmediately: Bool) -> TabItem {
        let clean = JBURLHelper.sanitizePersistedURL(urlString)
        let item = TabItem(
            space: space,
            title: clean.isEmpty ? "起始页" : JBURLHelper.displayDomain(clean),
            urlString: clean
        )
        config.tabs.append(item)
        if selectImmediately {
            captureCurrentTabScrollRatio()
            config.activeSpace = space
            config.selectedTabIdsBySpace[space.rawValue] = item.id
        }
        config.save()
        if selectImmediately {
            renderActiveTab()
        } else {
            refreshAddressBarState()
        }
        return item
    }

    private func closeTab(id: String) {
        guard let idx = config.tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = config.tabs.remove(at: idx)
        let openerId = popupOpenerTabIds.removeValue(forKey: id)
        popupOpenerTabIds = popupOpenerTabIds.filter { $0.value != id }
        TabSnapshotStore.shared.remove(forTabId: id)
        destroyWebView(forTabId: id, reapProcess: true, flushPool: false)

        let remaining = tabs(in: removed.space)
        if remaining.isEmpty {
            let replacement = TabItem(space: removed.space, title: "起始页", urlString: "")
            config.tabs.append(replacement)
            config.selectedTabIdsBySpace[removed.space.rawValue] = replacement.id
        } else if config.selectedTabIdsBySpace[removed.space.rawValue] == id {
            if let openerId = openerId, remaining.contains(where: { $0.id == openerId }) {
                config.selectedTabIdsBySpace[removed.space.rawValue] = openerId
            } else {
                config.selectedTabIdsBySpace[removed.space.rawValue] = remaining.last?.id
            }
        }
        config.save()
        renderActiveTab()
    }

    private func handleAddressSwipeStep(_ step: Int) {
        let list = tabs(in: config.activeSpace)
        guard let cur = currentTab,
              let pos = list.firstIndex(where: { $0.id == cur.id }) else { return }
        let targetPos = pos + step
        if targetPos >= 0 && targetPos < list.count {
            captureCurrentTabScrollRatio()
            config.selectedTabIdsBySpace[config.activeSpace.rawValue] = list[targetPos].id
            config.save()
            renderActiveTab()
            JBToastBanner.show(
                in: view,
                message: "切换至 (\(targetPos + 1)/\(list.count))：\(list[targetPos].title)",
                symbol: "rectangle.on.rectangle"
            )
        } else if step > 0 && pos == list.count - 1 {
            // Left swipe on rightmost tab -> quick create new tab!
            createNewTab(in: config.activeSpace, urlString: "", selectImmediately: true)
            JBToastBanner.show(in: view, message: "已快速新建标签页", symbol: "plus.circle.fill")
        }
    }

    // MARK: - DataStore Resolution & WebView Factory

    private func dataStore(for space: BrowserSpace) -> WKWebsiteDataStore {
        switch space {
        case .standard:
            return standardDataStore
        case .persona1:
            if let ds = persona1DataStore { return ds }
            let created = JBBridgeCreateIsolatedDataStore(
                space.isolatedUUIDString ?? "",
                JBStoragePaths.isolatedStoresFallbackDir
            )
            persona1DataStore = created
            return created
        case .persona2:
            if let ds = persona2DataStore { return ds }
            let created = JBBridgeCreateIsolatedDataStore(
                space.isolatedUUIDString ?? "",
                JBStoragePaths.isolatedStoresFallbackDir
            )
            persona2DataStore = created
            return created
        case .incognito:
            return incognitoDataStore
        }
    }

    private func attachWebViewIfNeeded(_ wv: WKWebView) {
        guard wv.superview !== webContainerView else { return }
        wv.removeFromSuperview()
        wv.translatesAutoresizingMaskIntoConstraints = false
        webContainerView.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: webContainerView.topAnchor),
            wv.leadingAnchor.constraint(equalTo: webContainerView.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: webContainerView.trailingAnchor),
            wv.bottomAnchor.constraint(equalTo: webContainerView.bottomAnchor)
        ])
    }

    private static var didLogUnlockedWebKitFeatures = false

    private func buildWebView(for tab: TabItem, inheritedConfiguration: WKWebViewConfiguration? = nil) -> WKWebView {
        let wkConfig = inheritedConfiguration ?? WKWebViewConfiguration()
        if inheritedConfiguration == nil {
            wkConfig.websiteDataStore = dataStore(for: tab.space)
            JBBridgeAttachSharedBFCacheProcessPool(wkConfig)
        }
        wkConfig.allowsInlineMediaPlayback = true
        wkConfig.mediaTypesRequiringUserActionForPlayback = [.audio]
        wkConfig.preferences.javaScriptCanOpenWindowsAutomatically = true
        wkConfig.defaultWebpagePreferences.allowsContentJavaScript = true
        JBBridgeConfigureBFCachePreferences(wkConfig.preferences)

        let enforceLockdown = shouldEnforceLockdown(forURL: tab.urlString)
        JBBridgeApplyWebpageLockdownPreference(wkConfig.defaultWebpagePreferences, enforceLockdown)

        if config.unlockExperimentalWebKit {
            let count = Int(JBBridgeUnlockExperimentalWebKitFeatures(wkConfig.preferences))
            if count > unlockedWebKitFeaturesCount {
                unlockedWebKitFeaturesCount = count
            }
            if !BrowserViewController.didLogUnlockedWebKitFeatures {
                BrowserViewController.didLogUnlockedWebKitFeatures = true
                let keys = JBBridgeLastUnlockedExperimentalFeatureKeys().joined(separator: ", ")
                JBLog("WEBKIT", "Unlocked \(count) features: [\(keys)]")
            }
        }

        let ucc = WKUserContentController()
        let proxy = WeakScriptMessageProxy(target: self)
        ucc.add(proxy, name: UserscriptManager.messageHandlerName)
        ucc.add(proxy, name: WebCompatEngine.interactionMessageHandlerName)
        ucc.add(proxy, name: WebCompatEngine.cssFetchMessageHandlerName)
        ucc.add(proxy, name: WebCompatEngine.diagnosticMessageHandlerName)
        ucc.add(proxy, name: PageTranslationEngine.messageHandlerName)
        injectConfiguredScriptsAndRules(into: ucc, forURL: tab.urlString)
        wkConfig.userContentController = ucc

        // Pure native WKWebView without overriding scrollView.delegate or scrollView.contentInset
        // (eliminates inner SPA scroll hijacking on WebApps like Hermes!)
        let initFrame = (webContainerView.bounds.width > 10 && webContainerView.bounds.height > 10)
            ? webContainerView.bounds
            : UIScreen.main.bounds
        let wv = WKWebView(frame: initFrame, configuration: wkConfig)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        JBBridgeConfigureWebViewModernExtras(wv)

        let uaMode = WebCompatEngine.effectiveUAMode(
            forURL: tab.urlString,
            defaultMode: config.defaultUAMode,
            siteOverrides: config.siteOverrides
        )
        wv.customUserAgent = WebCompatEngine.customUserAgentString(for: uaMode)

        let obsTitle = wv.observe(\.title, options: [.new]) { [weak self, weak wv] _, _ in
            guard let self = self, let wv = wv else { return }
            self.syncTabMetadata(from: wv)
        }
        let obsURL = wv.observe(\.url, options: [.new]) { [weak self, weak wv] _, _ in
            guard let self = self, let wv = wv else { return }
            self.syncTabMetadata(from: wv)
        }
        let obsProgress = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            self?.refreshAddressBarState()
        }
        let obsLoading = wv.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
            self?.refreshAddressBarState()
        }
        kvoTokens[tab.id] = [obsTitle, obsURL, obsProgress, obsLoading]
        webViews[tab.id] = wv
        return wv
    }

    private func injectConfiguredScriptsAndRules(into ucc: WKUserContentController, forURL urlString: String?) {
        ucc.removeAllUserScripts()
        ucc.removeAllContentRuleLists()

        if config.effectiveLogLevel == .verbose {
            ucc.addUserScript(WebCompatEngine.makeDiagnosticUserScript())
        }

        let host = JBURLHelper.hostKey(urlString)
        let compatDisabledForSite = (!host.isEmpty && (config.siteOverrides[host]?.webCompatDisabled == true))
        if config.webCompatEnabled && !compatDisabledForSite {
            ucc.addUserScript(WebCompatEngine.makeCompatUserScript())
            ucc.addUserScript(WebCompatEngine.makeCSSCompatUserScript())
        }
        ucc.addUserScript(WebCompatEngine.makeInteractionHelperUserScript())
        ucc.addUserScript(WebCompatEngine.makeInputContrastFixUserScript())

        for us in UserscriptManager.shared.buildUserScripts(globalEnabled: config.userscriptsEnabled) {
            ucc.addUserScript(us)
        }

        if let ruleList = DOMPurifier.shared.cachedRuleList,
           DOMPurifier.isPurifierActive(
               forURL: urlString,
               globalEnabled: config.domPurifierEnabled,
               siteOverrides: config.siteOverrides
           ) {
            ucc.add(ruleList)
        }
    }

    private func refreshRuleListsOnLiveWebViews() {
        for tab in config.tabs {
            if let wv = webViews[tab.id] {
                injectConfiguredScriptsAndRules(
                    into: wv.configuration.userContentController,
                    forURL: wv.url?.absoluteString ?? tab.urlString
                )
            }
        }
    }

    @discardableResult
    private func destroyWebView(forTabId id: String, reapProcess: Bool = true, flushPool: Bool = false) -> Int {
        kvoTokens.removeValue(forKey: id)?.forEach { $0.invalidate() }
        tabLoadGeneration[id] = (tabLoadGeneration[id] ?? 0) &+ 1
        guard let wv = webViews.removeValue(forKey: id) else { return 0 }
        PageTranslationEngine.shared.removeWebView(wv)

        let store = wv.configuration.websiteDataStore
        if store.isPersistent {
            JBBridgeFlushWebsiteDataStoreCookies(store)
        }

        var protectedSet: Set<pid_t> = [getpid()]
        for otherWV in webViews.values {
            for p in [
                JBBridgeWebViewContentPID(otherWV),
                JBBridgeWebViewNetworkingPID(otherWV),
                JBBridgeWebViewGPUPID(otherWV)
            ] where p > 0 {
                protectedSet.insert(p)
            }
        }
        let protectedPIDs = protectedSet.map { NSNumber(value: $0) }

        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: UserscriptManager.messageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.interactionMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.cssFetchMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.diagnosticMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: PageTranslationEngine.messageHandlerName)
        wv.configuration.userContentController.removeAllUserScripts()
        wv.configuration.userContentController.removeAllContentRuleLists()
        wv.removeFromSuperview()

        let shouldFlushPool = flushPool || webViews.isEmpty
        if reapProcess {
            return Int(JBBridgeForceCloseAndReapWebView(wv, protectedPIDs, shouldFlushPool))
        } else {
            JBBridgeTrimWebViewMemory(wv, true, true)
            return 0
        }
    }

    // MARK: - Rendering Active Tab & Navigation

    private func renderActiveTab(keepHibernatedStandby: Bool = false) {
        ensureValidSelection(in: config.activeSpace)
        guard let idx = currentTabIndex else { return }
        config.tabs[idx].lastActiveAt = Date().timeIntervalSince1970
        let tab = config.tabs[idx]

        errorOverlay.isHidden = true
        findBar.deactivate()

        // Detach non-selected webViews from view hierarchy to save IOSurface backing memory
        for (tid, wv) in webViews where tid != tab.id {
            wv.removeFromSuperview()
        }

        if tab.isStartPage && webViews[tab.id] == nil {
            dehydratedStandbyView.isHidden = true
            startPageView.isHidden = false
            setAddressBarMinimized(false, animated: false)
            startPageView.updateSpace(config.activeSpace)
            startPageView.reloadBookmarks()
            refreshAddressBarState()
            return
        }

        startPageView.isHidden = true
        if let existing = webViews[tab.id] {
            dehydratedStandbyView.isHidden = true
            attachWebViewIfNeeded(existing)
        } else if keepHibernatedStandby && tab.isHibernated {
            let snap = TabSnapshotStore.shared.image(forTabId: tab.id, isIncognito: tab.space.isIncognito)
            let dom = JBURLHelper.displayDomain(tab.urlString)
            dehydratedStandbyView.configure(title: tab.title, domain: dom, snapshot: snap)
            dehydratedStandbyView.isHidden = false
            setAddressBarMinimized(false, animated: false)
            refreshAddressBarState()
            return
        } else {
            // Wake from dehydrated/hibernated state seamlessly!
            dehydratedStandbyView.isHidden = true
            config.tabs[idx].isHibernated = false
            if tab.scrollYRatio > 0.01 {
                pendingScrollRestoreRatio[tab.id] = tab.scrollYRatio
            }
            let wv = buildWebView(for: config.tabs[idx])
            attachWebViewIfNeeded(wv)
            if let url = URL(string: tab.urlString) {
                performCookieSafeLoad(url, forTabId: tab.id, on: wv)
            }
            config.save()
        }

        setAddressBarMinimized(false, animated: false)
        refreshAddressBarState()
        applyForegroundJetsamProtectionSoon()
    }

    private func performCookieSafeLoad(_ url: URL, forTabId tid: String, on wv: WKWebView) {
        let gen = (tabLoadGeneration[tid] ?? 0) &+ 1
        tabLoadGeneration[tid] = gen

        var req = URLRequest(url: url)
        req.httpShouldHandleCookies = true
        req.mainDocumentURL = url
        req.cachePolicy = .useProtocolCachePolicy

        let store = wv.configuration.websiteDataStore
        let storeKey = ObjectIdentifier(store)
        let netPID = JBBridgeWebViewNetworkingPID(wv)

        if !store.isPersistent || (netPID > 0 && warmedStoreNetPIDs[storeKey] == netPID) {
            wv.load(req)
            return
        }

        // Cold WebKit.Networking process barrier: synchronize persistent Cookies.binarycookies via IPC before first GET
        var executed = false
        let fireLoad: () -> Void = { [weak self, weak wv] in
            guard let self = self, let wv = wv, !executed else { return }
            executed = true
            guard self.tabLoadGeneration[tid] == gen,
                  self.webViews[tid] === wv else {
                return
            }
            let liveNet = JBBridgeWebViewNetworkingPID(wv)
            if liveNet > 0 {
                self.warmedStoreNetPIDs[storeKey] = liveNet
            }
            wv.load(req)
        }

        store.httpCookieStore.getAllCookies { _ in
            DispatchQueue.main.async {
                fireLoad()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            fireLoad()
        }
    }

    private func navigateCurrentTab(userInput: String) {
        guard let url = JBURLHelper.resolveUserInput(
            userInput,
            engine: config.searchEngine,
            customTemplate: config.customSearchTemplate
        ) else {
            return
        }
        navigateCurrentTab(toURL: url)
    }

    private func navigateCurrentTab(toURL url: URL) {
        if UserscriptManager.isUserscriptURL(url) {
            promptAndInstallUserscript(from: url)
            return
        }
        ensureValidSelection(in: config.activeSpace)
        guard let idx = currentTabIndex else { return }
        errorOverlay.isHidden = true
        dehydratedStandbyView.isHidden = true
        config.tabs[idx].urlString = url.absoluteString
        config.tabs[idx].isHibernated = false
        config.tabs[idx].scrollYRatio = 0
        config.tabs[idx].lastActiveAt = Date().timeIntervalSince1970
        if config.tabs[idx].title == "起始页" || config.tabs[idx].title.isEmpty {
            config.tabs[idx].title = JBURLHelper.displayDomain(url.absoluteString)
        }
        config.save()

        startPageView.isHidden = true
        let tab = config.tabs[idx]
        let wv = webViews[tab.id] ?? buildWebView(for: tab)
        attachWebViewIfNeeded(wv)
        let enforceLockdown = shouldEnforceLockdown(forURL: url.absoluteString)
        JBBridgeApplyWebpageLockdownPreference(wv.configuration.defaultWebpagePreferences, enforceLockdown)
        let uaMode = WebCompatEngine.effectiveUAMode(
            forURL: url.absoluteString,
            defaultMode: config.defaultUAMode,
            siteOverrides: config.siteOverrides
        )
        wv.customUserAgent = WebCompatEngine.customUserAgentString(for: uaMode)
        injectConfiguredScriptsAndRules(into: wv.configuration.userContentController, forURL: url.absoluteString)
        performCookieSafeLoad(url, forTabId: tab.id, on: wv)

        setAddressBarMinimized(false, animated: true)
        refreshAddressBarState()
    }

    private func syncTabMetadata(from webView: WKWebView) {
        guard let (tid, _) = webViews.first(where: { $0.value === webView }),
              let idx = config.tabs.firstIndex(where: { $0.id == tid }) else { return }
        if let u = webView.url?.absoluteString {
            let clean = JBURLHelper.sanitizePersistedURL(u)
            if !clean.isEmpty {
                config.tabs[idx].urlString = clean
            }
        }
        if let t = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            config.tabs[idx].title = t
        }
        if tid == currentTab?.id {
            refreshAddressBarState()
        }
    }

    private func refreshAddressBarState() {
        let spaceTabs = tabs(in: config.activeSpace)
        guard let tab = currentTab else {
            addressBar.updateState(
                urlString: "",
                space: config.activeSpace,
                canGoBack: false,
                canGoForward: false,
                isLoading: false,
                progress: 0,
                tabCount: max(1, spaceTabs.count)
            )
            return
        }
        let wv = webViews[tab.id]
        let urlStr = tab.isStartPage ? "" : (wv?.url?.absoluteString ?? tab.urlString)
        let isTranslated = PageTranslationEngine.shared.isTranslated(webView: wv)
        let activeMode = PageTranslationEngine.shared.activeMode(for: wv, fallback: config.effectiveTranslateDisplayMode)
        let isLockdownActive = tab.isStartPage ? false : shouldEnforceLockdown(forURL: urlStr)
        addressBar.updateState(
            urlString: urlStr,
            space: config.activeSpace,
            canGoBack: wv?.canGoBack ?? false,
            canGoForward: wv?.canGoForward ?? false,
            isLoading: wv?.isLoading ?? false,
            progress: wv?.estimatedProgress ?? 0,
            tabCount: spaceTabs.count,
            isPageTranslated: isTranslated,
            translateMode: activeMode,
            translateProvider: config.effectiveTranslateProvider,
            isLockdownActive: isLockdownActive
        )
    }

    // MARK: - Module 6: Lossless Tab Dehydration, Memory Warning LRU & 0%-Power Jetsam Guard

    private func captureSnapshotForTab(id: String, completion: (() -> Void)? = nil) {
        guard let wv = webViews[id],
              let tab = config.tabs.first(where: { $0.id == id }),
              !tab.isStartPage,
              wv.bounds.width > 20,
              wv.bounds.height > 20 else {
            completion?()
            return
        }
        let snapCfg = WKSnapshotConfiguration()
        snapCfg.afterScreenUpdates = false
        snapCfg.snapshotWidth = NSNumber(value: Int(min(480, max(260, wv.bounds.width))))
        let isIncog = tab.space.isIncognito
        wv.takeSnapshot(with: snapCfg) { image, _ in
            if let img = image {
                TabSnapshotStore.shared.store(image: img, forTabId: id, isIncognito: isIncog)
            }
            completion?()
        }
    }

    private func captureScrollRatio(for wv: WKWebView) -> Double {
        let sv = wv.scrollView
        let scrollable = sv.contentSize.height - sv.bounds.height
        guard scrollable > 20 else { return 0 }
        return min(1.0, max(0.0, Double(sv.contentOffset.y / scrollable)))
    }

    private func captureCurrentTabScrollRatio() {
        guard let idx = currentTabIndex,
              let wv = webViews[config.tabs[idx].id] else { return }
        config.tabs[idx].scrollYRatio = captureScrollRatio(for: wv)
    }

    @discardableResult
    private func dehydrateTab(id: String, reason: String, allowActive: Bool = false) -> Bool {
        if !allowActive && id == currentTab?.id {
            return false
        }
        if !allowActive && reason != "manual" && popupOpenerTabIds.values.contains(id) {
            return false
        }
        guard let idx = config.tabs.firstIndex(where: { $0.id == id }),
              !config.tabs[idx].isStartPage,
              let wv = webViews[id] else {
            return false
        }
        if wv.window != nil && wv.bounds.width > 20 && wv.bounds.height > 20 {
            let renderer = UIGraphicsImageRenderer(bounds: wv.bounds)
            let snap = renderer.image { _ in
                wv.drawHierarchy(in: wv.bounds, afterScreenUpdates: false)
            }
            TabSnapshotStore.shared.store(image: snap, forTabId: id, isIncognito: config.tabs[idx].space.isIncognito)
        }
        let liveURL = JBURLHelper.sanitizePersistedURL(wv.url?.absoluteString)
        if !liveURL.isEmpty {
            config.tabs[idx].urlString = liveURL
        }
        if let liveTitle = wv.title?.trimmingCharacters(in: .whitespacesAndNewlines), !liveTitle.isEmpty {
            config.tabs[idx].title = liveTitle
        }
        config.tabs[idx].scrollYRatio = captureScrollRatio(for: wv)
        config.tabs[idx].isHibernated = true
        let reaped = destroyWebView(forTabId: id, reapProcess: true, flushPool: false)
        config.save()
        if id == currentTab?.id {
            renderActiveTab(keepHibernatedStandby: true)
        }
        JBLog(
            "MEMORY",
            "Dehydrated tab '\(config.tabs[idx].title)' reason=\(reason) reaped=\(reaped) yRatio=\(String(format: "%.2f", config.tabs[idx].scrollYRatio))"
        )
        return true
    }

    private func forceDehydrateCurrentTab() {
        guard let cur = currentTab else { return }
        if cur.isStartPage {
            JBToastBanner.show(in: view, message: "当前为起始页，本就处于 0 MB 零内存状态", symbol: "moon.zzz")
            return
        }
        if webViews[cur.id] == nil && cur.isHibernated {
            JBToastBanner.show(in: view, message: "当前标签页已处于脱水待机（0 MB）", symbol: "moon.zzz.fill", tint: .systemOrange)
            return
        }
        let title = cur.title.isEmpty ? JBURLHelper.displayDomain(cur.urlString) : cur.title
        let ok = dehydrateTab(id: cur.id, reason: "manual_force_active", allowActive: true)
        JBBridgeReleaseHostMemory()
        if ok {
            JBToastBanner.show(
                in: view,
                message: "已强制脱水「\(title)」并回收 WebContent（0 MB 待机）",
                symbol: "moon.zzz.fill",
                tint: .systemOrange
            )
        }
    }

    @discardableResult
    private func dehydrateAllBackgroundTabs(includePinned: Bool) -> Int {
        let activeId = currentTab?.id
        var count = 0
        var hasKeptLocked = false
        for tab in config.tabs {
            if tab.id == activeId { continue }
            if tab.isPinned && !includePinned { continue }
            if tab.keepAliveLocked {
                if webViews[tab.id] != nil { hasKeptLocked = true }
                continue
            }
            if dehydrateTab(id: tab.id, reason: "manual_or_batch", allowActive: false) {
                count += 1
            }
        }
        JBBridgeReleaseHostMemory()
        if hasKeptLocked {
            JBBridgeReleaseMallocPressure()
        }
        return count
    }

    @discardableResult
    private func dehydrateAllTabsIncludingActive() -> Int {
        var count = 0
        var hasKeptLocked = false
        let snapshotTabs = config.tabs
        for tab in snapshotTabs {
            if tab.keepAliveLocked {
                if webViews[tab.id] != nil { hasKeptLocked = true }
                continue
            }
            if dehydrateTab(id: tab.id, reason: "manual_force_all", allowActive: true) {
                count += 1
            }
        }
        JBBridgeReleaseHostMemory()
        if hasKeptLocked {
            JBBridgeReleaseMallocPressure()
        }
        TabSnapshotStore.shared.purgeMemoryCache()
        renderActiveTab(keepHibernatedStandby: true)
        refreshAddressBarState()
        return count
    }

    private func startForegroundIdleTimer() {
        idleDehydrateTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            self?.checkIdleTabsForDehydration()
        }
        t.tolerance = 12.0
        idleDehydrateTimer = t
    }

    private func checkIdleTabsForDehydration() {
        let mins = config.idleDehydrateMinutes
        guard mins > 0 else { return }
        let threshold = TimeInterval(mins * 60)
        let now = Date().timeIntervalSince1970
        let activeId = currentTab?.id
        var dehydratedAny = false

        for tab in config.tabs {
            if tab.id == activeId || tab.isPinned || tab.keepAliveLocked || tab.isStartPage { continue }
            if webViews[tab.id] != nil && (now - tab.lastActiveAt) >= threshold {
                if dehydrateTab(id: tab.id, reason: "idle_\(mins)m") {
                    dehydratedAny = true
                }
            }
        }
        if dehydratedAny {
            JBBridgeReleaseHostMemory()
        }
    }

    private func collectActivePIDSpecs() -> [String] {
        var specs: [String] = ["\(getpid()):\(config.targetJetsamBand)"]
        var seen: Set<pid_t> = [getpid()]
        if let wv = currentWebView {
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                specs.append("\(p):\(config.targetJetsamBand)")
            }
        }
        for tab in config.tabs where tab.keepAliveLocked {
            guard let wv = webViews[tab.id] else { continue }
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                specs.append("\(p):\(config.targetJetsamBand)")
            }
        }
        return specs
    }

    private func hasLiveBackgroundLockedTabs() -> Bool {
        return config.tabs.contains { $0.keepAliveLocked && webViews[$0.id] != nil }
    }

    private func applyForegroundJetsamProtectionSoon() {
        guard config.jetsamBgGuardEnabled || hasLiveBackgroundLockedTabs() else { return }
        let specs = collectActivePIDSpecs()
        let band = config.targetJetsamBand
        let maxMB = config.maxWebContentMB
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6) {
            var args = ["--apply", "\(band)", "\(maxMB)"]
            args.append(contentsOf: specs)
            var rc: Int32 = -1
            _ = JBBridgeRunJetBrowserCtl(args, &rc)
        }
    }

    private func releaseJetsamFloorAsync() {
        var pids: [pid_t] = [getpid()]
        var seen: Set<pid_t> = [getpid()]
        for wv in webViews.values {
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                pids.append(p)
            }
        }
        let pidArgs = pids.map { "\($0)" }
        DispatchQueue.global(qos: .utility).async {
            var args = ["--release"]
            args.append(contentsOf: pidArgs)
            var rc: Int32 = -1
            _ = JBBridgeRunJetBrowserCtl(args, &rc)
        }
    }

    private func writeBgEpoch(_ val: UInt) {
        let text = "\(val)\n"
        try? text.write(toFile: JBStoragePaths.bgEpochPath, atomically: true, encoding: .utf8)
    }

    private func registerLifecycleNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    @objc private func handleMemoryWarning() {
        let activeId = currentTab?.id
        // Sort background non-pinned, non-locked live tabs oldest-first (LRU eviction)
        let candidates = config.tabs
            .filter { $0.id != activeId && !$0.isPinned && !$0.keepAliveLocked && webViews[$0.id] != nil }
            .sorted { $0.lastActiveAt < $1.lastActiveAt }

        var count = 0
        for c in candidates {
            if dehydrateTab(id: c.id, reason: "memory_warning_lru") {
                count += 1
            }
        }
        TabSnapshotStore.shared.purgeMemoryCache()
        JBBridgeReleaseHostMemory()
        JBBridgeReleaseMallocPressure()
        let specs = collectActivePIDSpecs()
        DispatchQueue.global(qos: .utility).async {
            var args = ["--trim", "deep"]
            args.append(contentsOf: specs)
            var rc: Int32 = -1
            _ = JBBridgeRunJetBrowserCtl(args, &rc)
        }
        let activeHost = JBURLHelper.hostKey(currentTab?.urlString)
        JBLog("MEMORY", "System didReceiveMemoryWarning -> dehydrated \(count) background tabs + deep trim (active=\(activeHost) liveWV=\(webViews.count))")
    }

    @objc private func handleDidEnterBackground() {
        idleDehydrateTimer?.invalidate()
        idleDehydrateTimer = nil

        captureCurrentTabScrollRatio()
        if let activeId = currentTab?.id {
            captureSnapshotForTab(id: activeId)
        }
        config.save()

        // Detach off-screen webViews from window layer tree
        let activeId = currentTab?.id
        for (tid, wv) in webViews where tid != activeId {
            wv.removeFromSuperview()
        }
        JBBridgeReleaseMallocPressure()

        guard config.jetsamBgGuardEnabled else {
            releaseJetsamFloorAsync()
            return
        }
        bgEpochCounter &+= 1
        writeBgEpoch(bgEpochCounter)
        let specs = collectActivePIDSpecs()
        JBBridgeSpawnDetachedBgGuard(
            config.targetJetsamBand,
            config.maxWebContentMB,
            JBStoragePaths.bgEpochPath,
            bgEpochCounter,
            JBLogger.logFilePath,
            specs
        )
        JBLog("BG", "Entered 0%-power freeze with detached jetbrowserctl --bg-guard epoch=\(bgEpochCounter)")
    }

    @objc private func handleWillEnterForeground() {
        // Cancel any in-flight --bg-guard waves within <= 1s
        bgEpochCounter &+= 1
        writeBgEpoch(bgEpochCounter)
        syncGlobalLockdownPolicy()
        startForegroundIdleTimer()
        if currentTab?.isStartPage == true {
            startPageView.refreshClipboardHint()
            startPageView.refreshDefaultBrowserBanner()
        }
        applyForegroundJetsamProtectionSoon()
    }

    // MARK: - Find in Page (Universal iOS 15.0+ Highlight Engine)

    private func runFindInPage(query: String) {
        guard let wv = currentWebView else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearFindInPage()
            findBar.updateCount(current: 0, total: 0)
            return
        }
        guard let qData = try? JSONEncoder().encode(trimmed),
              let qLit = String(data: qData, encoding: .utf8) else { return }

        let js = """
(function(q) {
  if (window.__jbFindClear) window.__jbFindClear();
  window.__jbFindHits = [];
  window.__jbFindIdx = -1;
  window.__jbFindClear = function() {
    var marks = document.querySelectorAll('mark.__jb_find_mark');
    for (var i = 0; i < marks.length; i++) {
      var m = marks[i];
      var p = m.parentNode;
      if (p) {
        p.replaceChild(document.createTextNode(m.textContent), m);
        p.normalize();
      }
    }
    window.__jbFindHits = [];
    window.__jbFindIdx = -1;
  };
  if (!q) return [0, 0];
  var lowerQ = q.toLowerCase();
  var walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT, null);
  var textNodes = [];
  var n;
  while ((n = walker.nextNode())) {
    var pTag = n.parentElement ? n.parentElement.tagName : '';
    if (pTag === 'SCRIPT' || pTag === 'STYLE' || pTag === 'NOSCRIPT' || pTag === 'TEXTAREA') continue;
    if (n.nodeValue && n.nodeValue.toLowerCase().indexOf(lowerQ) !== -1) {
      textNodes.push(n);
      if (textNodes.length >= 250) break;
    }
  }
  for (var ti = 0; ti < textNodes.length; ti++) {
    var node = textNodes[ti];
    var val = node.nodeValue;
    var frag = document.createDocumentFragment();
    var pos = 0;
    while (true) {
      var found = val.toLowerCase().indexOf(lowerQ, pos);
      if (found === -1) break;
      if (found > pos) frag.appendChild(document.createTextNode(val.slice(pos, found)));
      var mark = document.createElement('mark');
      mark.className = '__jb_find_mark';
      mark.style.backgroundColor = '#FFE066';
      mark.style.color = '#000';
      mark.style.borderRadius = '2px';
      mark.textContent = val.slice(found, found + q.length);
      frag.appendChild(mark);
      window.__jbFindHits.push(mark);
      pos = found + q.length;
    }
    if (pos < val.length) frag.appendChild(document.createTextNode(val.slice(pos)));
    if (node.parentNode) node.parentNode.replaceChild(frag, node);
  }
  if (window.__jbFindHits.length > 0) {
    window.__jbFindIdx = 0;
    var cur = window.__jbFindHits[0];
    cur.style.backgroundColor = '#FF922B';
    cur.scrollIntoView({ block: 'center', behavior: 'smooth' });
    return [1, window.__jbFindHits.length];
  }
  return [0, 0];
})(\(qLit));
"""
        wv.evaluateJavaScript(js, in: nil, in: .page) { [weak self] result in
            if case .success(let val) = result, let arr = val as? [Int], arr.count == 2 {
                self?.findBar.updateCount(current: arr[0], total: arr[1])
            }
        }
    }

    private func stepFindInPage(forward: Bool) {
        guard let wv = currentWebView else { return }
        let dir = forward ? 1 : -1
        let js = """
(function(step) {
  var hits = window.__jbFindHits || [];
  if (!hits.length) return [0, 0];
  if (window.__jbFindIdx >= 0 && window.__jbFindIdx < hits.length) {
    hits[window.__jbFindIdx].style.backgroundColor = '#FFE066';
  }
  window.__jbFindIdx = (window.__jbFindIdx + step + hits.length) % hits.length;
  var cur = hits[window.__jbFindIdx];
  cur.style.backgroundColor = '#FF922B';
  cur.scrollIntoView({ block: 'center', behavior: 'smooth' });
  return [window.__jbFindIdx + 1, hits.length];
})(\(dir));
"""
        wv.evaluateJavaScript(js, in: nil, in: .page) { [weak self] result in
            if case .success(let val) = result, let arr = val as? [Int], arr.count == 2 {
                self?.findBar.updateCount(current: arr[0], total: arr[1])
            }
        }
    }

    private func clearFindInPage() {
        currentWebView?.evaluateJavaScript(
            "window.__jbFindClear && window.__jbFindClear();",
            in: nil,
            in: .page,
            completionHandler: nil
        )
    }

    // MARK: - Modals, Control Menu, External Browsers & Userscript Install

    private func presentAddressOmnibar() {
        let curURL = (currentTab?.isStartPage == true)
            ? ""
            : (currentWebView?.url?.absoluteString ?? currentTab?.urlString ?? "")
        omnibarOverlay.presentOmnibar(initialURL: curURL, engine: config.searchEngine)
    }

    private func presentTabSwitcher() {
        captureCurrentTabScrollRatio()
        if let cur = currentTab,
           !cur.isStartPage,
           let wv = webViews[cur.id],
           wv.window != nil,
           wv.bounds.width > 20,
           wv.bounds.height > 20 {
            let renderer = UIGraphicsImageRenderer(bounds: wv.bounds)
            let snap = renderer.image { _ in
                wv.drawHierarchy(in: wv.bounds, afterScreenUpdates: false)
            }
            TabSnapshotStore.shared.store(image: snap, forTabId: cur.id, isIncognito: cur.space.isIncognito)
        }
        config.save()

        let sheet = TabSwitcherSheet(initialSpace: config.activeSpace)
        sheet.tabsProvider = { [weak self] space in
            self?.tabs(in: space) ?? []
        }
        sheet.selectedTabIdProvider = { [weak self] space in
            self?.config.selectedTabIdsBySpace[space.rawValue]
        }
        sheet.isTabLiveProvider = { [weak self] tid in
            self?.webViews[tid] != nil
        }
        sheet.snapshotProvider = { tab in
            guard !tab.isStartPage else { return nil }
            return TabSnapshotStore.shared.image(forTabId: tab.id, isIncognito: tab.space.isIncognito)
        }
        sheet.sourceViewportProvider = { [weak self] in
            guard let self = self, let win = self.view.window else { return (.zero, nil) }
            let frameInWin = self.webContainerView.convert(self.webContainerView.bounds, to: win)
            let targetView: UIView
            if let wv = self.currentWebView, wv.superview === self.webContainerView {
                targetView = wv
            } else if !self.dehydratedStandbyView.isHidden {
                targetView = self.dehydratedStandbyView
            } else if !self.startPageView.isHidden {
                targetView = self.startPageView
            } else {
                targetView = self.webContainerView
            }
            return (frameInWin, targetView.snapshotView(afterScreenUpdates: false))
        }
        sheet.onSwitchSpace = { [weak self] space in
            self?.switchSpace(to: space)
        }
        sheet.onSelectTab = { [weak self] item in
            guard let self = self else { return }
            self.captureCurrentTabScrollRatio()
            self.config.activeSpace = item.space
            self.config.selectedTabIdsBySpace[item.space.rawValue] = item.id
            self.config.save()
            self.renderActiveTab()
        }
        sheet.onCloseTab = { [weak self] id in
            self?.closeTab(id: id)
        }
        sheet.onTogglePinTab = { [weak self] id in
            guard let self = self, let idx = self.config.tabs.firstIndex(where: { $0.id == id }) else { return }
            self.config.tabs[idx].isPinned.toggle()
            self.config.save()
        }
        sheet.onToggleBackgroundLockTab = { [weak self, weak sheet] id in
            guard let self = self,
                  let idx = self.config.tabs.firstIndex(where: { $0.id == id }),
                  !self.config.tabs[idx].isStartPage else { return }
            self.config.tabs[idx].keepAliveLocked.toggle()
            let locked = self.config.tabs[idx].keepAliveLocked
            self.config.save()
            if locked {
                self.applyForegroundJetsamProtectionSoon()
            }
            JBToastBanner.show(
                in: sheet?.view ?? self.view,
                message: locked ? "已后台锁定（防杀保活）" : "已取消后台锁定",
                symbol: locked ? "lock.fill" : "lock.open",
                tint: locked ? .systemTeal : .secondaryLabel
            )
        }
        sheet.onDehydrateTab = { [weak self, weak sheet] id in
            guard let self = self else { return }
            let ok = self.dehydrateTab(id: id, reason: "tab_sheet", allowActive: true)
            if ok {
                JBBridgeReleaseHostMemory()
                JBToastBanner.show(
                    in: sheet?.view ?? self.view,
                    message: "已强制脱水释放该标签内存（0 MB 待机）",
                    symbol: "moon.zzz.fill",
                    tint: .systemOrange
                )
            }
        }
        sheet.onDehydrateAllTabs = { [weak self, weak sheet] in
            guard let self = self else { return }
            let cnt = self.dehydrateAllTabsIncludingActive()
            JBToastBanner.show(
                in: sheet?.view ?? self.view,
                message: "已全量强制脱水 \(cnt) 个标签（含当前页，WebContent 归零）",
                symbol: "moon.zzz.fill",
                tint: .systemOrange
            )
        }
        sheet.onCloseAllUnpinnedInSpace = { [weak self] space in
            guard let self = self else { return }
            let victims = self.config.tabs.filter { $0.space == space && !$0.isPinned }
            for v in victims {
                TabSnapshotStore.shared.remove(forTabId: v.id)
                self.destroyWebView(forTabId: v.id)
            }
            self.config.tabs.removeAll { $0.space == space && !$0.isPinned }
            self.ensureValidSelection(in: space)
            self.config.save()
            self.renderActiveTab()
        }
        sheet.onWipeIncognitoSpace = { [weak self] in
            self?.wipeIncognitoSpace()
        }
        sheet.onCreateNewTabInSpace = { [weak self] space in
            self?.createNewTab(in: space, urlString: "", selectImmediately: true)
        }
        sheet.onCloneTabToSpace = { [weak self] tab, targetSpace in
            self?.createNewTab(in: targetSpace, urlString: tab.urlString, selectImmediately: true)
        }

        present(sheet, animated: true)
    }

    private func wipeIncognitoSpace() {
        let incTabs = config.tabs.filter { $0.space == .incognito }
        for t in incTabs {
            destroyWebView(forTabId: t.id)
        }
        TabSnapshotStore.shared.clearIncognito()
        config.tabs.removeAll { $0.space == .incognito }
        config.selectedTabIdsBySpace.removeValue(forKey: BrowserSpace.incognito.rawValue)
        let oldStore = incognitoDataStore
        oldStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: Date(timeIntervalSince1970: 0),
            completionHandler: {}
        )
        incognitoDataStore = .nonPersistent()
        if config.activeSpace == .incognito {
            ensureValidSelection(in: .incognito)
        }
        renderActiveTab()
        JBToastBanner.show(in: view, message: "已彻底销毁全部无痕标签与内存 Cookie", symbol: "flame.fill")
    }

    private func presentMoreControlSheet() {
        let wv = currentWebView
        let liveURLStr = (currentTab?.isStartPage == true)
            ? ""
            : (wv?.url?.absoluteString ?? currentTab?.urlString ?? "")
        let host = JBURLHelper.hostKey(liveURLStr)
        let rawTitle = (wv?.title ?? currentTab?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = host.isEmpty ? "JetBrowser 控制中心" : (rawTitle.isEmpty ? host : rawTitle)
        let subtitle = host.isEmpty ? "0 MB 原生起始页 · WebKit ES2026 软内核" : liveURLStr

        let headerIcon: JBGlassSheetController.HeaderIcon = host.isEmpty
            ? .symbol(
                name: "sparkles",
                top: UIColor(red: 0.14, green: 0.45, blue: 0.96, alpha: 1),
                bottom: UIColor(red: 0.08, green: 0.30, blue: 0.78, alpha: 1)
            )
            : .siteTitle(displayTitle, seedKey: host)

        let effectiveEnforceLockdown = shouldEnforceLockdown(forURL: liveURLStr)

        let chips: [JBGlassChipItem] = [
            JBGlassChipItem(
                symbol: config.activeSpace.symbolName,
                text: config.activeSpace.shortTitle,
                tint: config.activeSpace.isIncognito ? .systemPurple : .systemBlue
            ),
            JBGlassChipItem(
                symbol: "cpu",
                text: "ES2026",
                tint: .systemTeal
            ),
            JBGlassChipItem(
                symbol: effectiveEnforceLockdown ? "lock.shield.fill" : "bolt.shield.fill",
                text: effectiveEnforceLockdown ? "锁定沙盒" : "白名单满血",
                tint: effectiveEnforceLockdown ? .systemOrange : .systemGreen
            )
        ]

        let hasLivePage = !liveURLStr.isEmpty
        let existingBM = hasLivePage ? BookmarkSyncEngine.shared.findBookmark(byURL: liveURLStr) : nil
        let curUA = WebCompatEngine.effectiveUAMode(
            forURL: liveURLStr,
            defaultMode: config.defaultUAMode,
            siteOverrides: config.siteOverrides
        )
        let toggleUATarget: UAMode = (curUA == .desktopMac) ? .safari18Mobile : .desktopMac
        let isPageTranslated = hasLivePage && PageTranslationEngine.shared.isTranslated(webView: wv)
        let curTranslateMode = PageTranslationEngine.shared.activeMode(
            for: wv,
            fallback: config.effectiveTranslateDisplayMode
        )

        let tiles: [JBGlassTileItem] = [
            JBGlassTileItem(
                symbol: existingBM != nil ? "star.fill" : "star",
                title: existingBM != nil ? "已收藏" : "收藏网页",
                subtitle: existingBM != nil ? "点按移除" : "云端同步",
                tint: .systemOrange,
                isActive: existingBM != nil,
                isEnabled: hasLivePage
            ) { [weak self] in
                guard let self = self, hasLivePage else { return }
                if let bm = existingBM {
                    BookmarkSyncEngine.shared.deleteNode(id: bm.id)
                    JBToastBanner.show(in: self.view, message: "已移除书签", symbol: "bookmark.slash", tint: .systemOrange)
                } else {
                    BookmarkSyncEngine.shared.addOrUpdateBookmark(
                        title: rawTitle.isEmpty ? host : rawTitle,
                        urlString: liveURLStr,
                        isFavorite: true
                    )
                    JBToastBanner.show(in: self.view, message: "已加入收藏并排队同步", symbol: "star.fill", tint: .systemOrange)
                }
            },
            JBGlassTileItem(
                symbol: isPageTranslated ? "character.bubble.fill" : "character.bubble",
                title: isPageTranslated ? "还原原文" : "网页翻译",
                subtitle: isPageTranslated ? "当前\(curTranslateMode.shortTitle)" : curTranslateMode.shortTitle,
                tint: .systemBlue,
                isActive: isPageTranslated,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.togglePageTranslationOnCurrentTab()
            },
            JBGlassTileItem(
                symbol: curUA == .desktopMac ? "desktopcomputer" : "iphone",
                title: curUA == .desktopMac ? "桌面模式" : "移动模式",
                subtitle: curUA == .desktopMac ? "切回移动" : "切换桌面",
                tint: .systemIndigo,
                isActive: curUA == .desktopMac,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.setSiteUAMode(host: host, mode: toggleUATarget)
            },
            JBGlassTileItem(
                symbol: "doc.text.magnifyingglass",
                title: "页内查找",
                subtitle: "高亮定位",
                tint: .systemTeal,
                isActive: !findBar.isHidden,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.findBar.activate()
            }
        ]

        var sections: [[JBGlassRowItem]] = []

        if hasLivePage, let pageURL = URL(string: liveURLStr) {
            let purifierOn = DOMPurifier.isPurifierActive(
                forURL: liveURLStr,
                globalEnabled: config.domPurifierEnabled,
                siteOverrides: config.siteOverrides
            )
            let siteAllowsPopups = config.siteOverrides[host]?.allowPopups ?? false
            let siteAutoTrans = config.siteOverrides[host]?.autoTranslate ?? false
            let flippedTransMode: TranslateDisplayMode = (curTranslateMode == .bilingual) ? .targetOnly : .bilingual

            var pageRows: [JBGlassRowItem] = [
                JBGlassRowItem(
                    symbol: "arrow.clockwise",
                    tint: .systemBlue,
                    title: "刷新当前网页",
                    trailingText: host
                ) { [weak self] in
                    self?.currentWebView?.reload()
                },
                JBGlassRowItem(
                    symbol: "text.bubble.fill",
                    tint: .systemBlue,
                    title: "切换翻译显示样式",
                    trailingText: "\(curTranslateMode.shortTitle) → \(flippedTransMode.shortTitle)"
                ) { [weak self] in
                    self?.switchPageTranslationModeOnCurrentTab(to: flippedTransMode)
                },
                JBGlassRowItem(
                    symbol: "globe",
                    tint: .systemTeal,
                    title: "此域名自动翻译外文",
                    trailingText: siteAutoTrans ? "自动翻译" : "手动触发",
                    isSelected: siteAutoTrans
                ) { [weak self] in
                    self?.setSiteAutoTranslate(host: host, enabled: !siteAutoTrans)
                },
                JBGlassRowItem(
                    symbol: "square.and.arrow.up",
                    tint: .systemBlue,
                    title: "分享或拷贝链接"
                ) { [weak self] in
                    self?.presentSystemShare(items: [pageURL])
                },
                JBGlassRowItem(
                    symbol: "safari.fill",
                    tint: .systemTeal,
                    title: "用外部浏览器接力",
                    trailingText: "Reynard / Safari",
                    showsChevron: true
                ) { [weak self] in
                    self?.presentExternalBrowserPicker(for: pageURL)
                },
                JBGlassRowItem(
                    symbol: "uiwindow.split.2x1",
                    tint: .systemBlue,
                    title: "允许此站点新窗口弹窗",
                    trailingText: siteAllowsPopups ? "始终允许" : "跟随全局",
                    isSelected: siteAllowsPopups
                ) { [weak self] in
                    self?.setSiteAllowPopups(host: host, allow: !siteAllowsPopups)
                },
                JBGlassRowItem(
                    symbol: "sparkles",
                    tint: .systemGreen,
                    title: "DOM 空白框净化",
                    trailingText: purifierOn ? "已开启" : "已暂停",
                    isSelected: purifierOn
                ) { [weak self] in
                    self?.toggleSitePurifier(host: host)
                },
                JBGlassRowItem(
                    symbol: effectiveEnforceLockdown ? "lock.shield.fill" : "bolt.shield.fill",
                    tint: effectiveEnforceLockdown ? .systemOrange : .systemGreen,
                    title: effectiveEnforceLockdown ? "加入锁定模式例外白名单" : "移出例外白名单（恢复锁定）",
                    trailingText: effectiveEnforceLockdown ? "当前锁定沙盒" : "当前白名单满血",
                    isSelected: !effectiveEnforceLockdown
                ) { [weak self] in
                    self?.toggleDomainLockdownWhitelist(host: host, currentlyLocked: effectiveEnforceLockdown)
                },
                JBGlassRowItem(
                    symbol: "moon.zzz.fill",
                    tint: .systemOrange,
                    title: "立即强制脱水当前页（0 MB 挂起）",
                    trailingText: "释放 WebContent"
                ) { [weak self] in
                    self?.forceDehydrateCurrentTab()
                }
            ]

            if config.addressBarPosition == .bottom {
                pageRows.append(
                    JBGlassRowItem(
                        symbol: isAddressBarMinimized ? "rectangle.bottomthird.inset.filled" : "chevron.down.circle.fill",
                        tint: .systemTeal,
                        title: isAddressBarMinimized ? "展开底部完整地址栏" : "收缩底栏为极窄域名条"
                    ) { [weak self] in
                        guard let self = self else { return }
                        self.setAddressBarMinimized(!self.isAddressBarMinimized, animated: true)
                    }
                )
            }

            if curUA != .nativeIOS16 {
                pageRows.append(
                    JBGlassRowItem(
                        symbol: "iphone.radiowaves.left.and.right",
                        tint: .systemIndigo,
                        title: "此域名回退原生 iOS UA",
                        trailingText: curUA.shortLabel
                    ) { [weak self] in
                        self?.setSiteUAMode(host: host, mode: .nativeIOS16)
                    }
                )
            } else {
                let restoreMode: UAMode = (config.defaultUAMode == .nativeIOS16) ? .safari18Mobile : config.defaultUAMode
                pageRows.append(
                    JBGlassRowItem(
                        symbol: "iphone.radiowaves.left.and.right",
                        tint: .systemIndigo,
                        title: "此域名恢复伪装 UA",
                        trailingText: "→ \(restoreMode.shortLabel)"
                    ) { [weak self] in
                        self?.setSiteUAMode(host: host, mode: restoreMode)
                    }
                )
            }
            sections.append(pageRows)

            let menuCmds = UserscriptManager.shared.menuCommands(for: wv)
            if !menuCmds.isEmpty {
                let scriptRows = menuCmds.map { cmd in
                    JBGlassRowItem(
                        symbol: "bolt.fill",
                        tint: .systemOrange,
                        title: cmd.caption,
                        trailingText: "油猴命令"
                    ) { [weak wv] in
                        UserscriptManager.shared.invokeMenuCommand(cmd, on: wv)
                    }
                }
                sections.append(scriptRows)
            }
        }

        let enabledScriptsCount = UserscriptManager.shared.scripts.filter(\.isEnabled).count
        let hubRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "icloud.and.arrow.up",
                tint: .systemTeal,
                title: "书签与云端同步",
                trailingText: "GitHub / Safari",
                showsChevron: true
            ) { [weak self] in
                self?.presentBookmarkHub()
            },
            JBGlassRowItem(
                symbol: "clock.arrow.circlepath",
                tint: .systemBlue,
                title: "历史记录与文件下载",
                trailingText: "\(HistoryStore.shared.entries.count) 条",
                showsChevron: true
            ) { [weak self] in
                self?.presentHistoryAndDownloads(initialTab: 0)
            },
            JBGlassRowItem(
                symbol: "curlybraces.square.fill",
                tint: .systemOrange,
                title: "油猴脚本管理器 (.user.js)",
                trailingText: "\(enabledScriptsCount) 启用",
                showsChevron: true
            ) { [weak self] in
                self?.presentUserscriptsHub()
            },
            JBGlassRowItem(
                symbol: "gearshape.fill",
                tint: .systemIndigo,
                title: "设置与内存守护",
                trailingText: "v\(JB_VERSION)",
                showsChevron: true
            ) { [weak self] in
                self?.presentGlobalSettings()
            }
        ]
        sections.append(hubRows)

        let sheet = JBGlassSheetController(
            icon: headerIcon,
            title: displayTitle,
            subtitle: subtitle,
            chips: chips,
            tiles: tiles,
            sections: sections
        )
        present(sheet, animated: false)
    }

    private func togglePageTranslationOnCurrentTab() {
        guard currentTab?.isStartPage == false, let wv = currentWebView else { return }
        PageTranslationEngine.shared.toggleTranslation(on: wv, config: config) { [weak self] active, msg in
            guard let self = self else { return }
            self.refreshAddressBarState()
            if let msg = msg, !msg.isEmpty {
                JBToastBanner.show(
                    in: self.view,
                    message: msg,
                    symbol: active ? "character.bubble.fill" : "arrow.uturn.backward.circle.fill",
                    tint: active ? .systemBlue : .secondaryLabel
                )
            }
        }
    }

    private func switchPageTranslationModeOnCurrentTab(to mode: TranslateDisplayMode) {
        config.effectiveTranslateDisplayMode = mode
        config.save()
        guard currentTab?.isStartPage == false, let wv = currentWebView else {
            refreshAddressBarState()
            return
        }
        PageTranslationEngine.shared.switchDisplayMode(on: wv, to: mode, config: config) { [weak self] active, msg in
            guard let self = self else { return }
            self.refreshAddressBarState()
            if let msg = msg, !msg.isEmpty {
                JBToastBanner.show(
                    in: self.view,
                    message: msg,
                    symbol: active ? "character.bubble.fill" : "exclamationmark.triangle.fill",
                    tint: active ? .systemBlue : .systemOrange
                )
            }
        }
    }

    private func restorePageTranslationOnCurrentTab() {
        guard let wv = currentWebView else { return }
        PageTranslationEngine.shared.restoreOriginal(on: wv) { [weak self] in
            guard let self = self else { return }
            self.refreshAddressBarState()
            JBToastBanner.show(in: self.view, message: "已还原网页原文", symbol: "arrow.uturn.backward.circle.fill")
        }
    }

    private func toggleTranslateProviderQuick() {
        let next: TranslateProvider = (config.effectiveTranslateProvider == .freeAggregator)
            ? .openAICompatible
            : .freeAggregator
        if next == .openAICompatible && config.effectiveOpenAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            JBToastBanner.show(
                in: view,
                message: "请先在「设置 → 网页翻译引擎」填写 OpenAI API Key",
                symbol: "key.fill",
                tint: .systemOrange
            )
            presentGlobalSettings()
            return
        }
        config.effectiveTranslateProvider = next
        config.save()
        refreshAddressBarState()
        if let wv = currentWebView, PageTranslationEngine.shared.isTranslated(webView: wv) {
            let curMode = PageTranslationEngine.shared.activeMode(for: wv, fallback: config.effectiveTranslateDisplayMode)
            PageTranslationEngine.shared.restoreOriginal(on: wv) { [weak self, weak wv] in
                guard let self = self, let wv = wv else { return }
                PageTranslationEngine.shared.activateTranslation(on: wv, mode: curMode, config: self.config) { [weak self] _, _ in
                    self?.refreshAddressBarState()
                }
            }
        }
        JBToastBanner.show(
            in: view,
            message: "已切换为「\(next.shortTitle)」",
            symbol: "bolt.horizontal.circle.fill",
            tint: .systemBlue
        )
    }

    private func setSiteAutoTranslate(host: String, enabled: Bool) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.autoTranslate = enabled ? true : nil
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        if enabled, let wv = currentWebView, !PageTranslationEngine.shared.isTranslated(webView: wv) {
            PageTranslationEngine.shared.activateTranslation(
                on: wv,
                mode: config.effectiveTranslateDisplayMode,
                config: config
            ) { [weak self] _, _ in
                self?.refreshAddressBarState()
            }
        }
        JBToastBanner.show(
            in: view,
            message: enabled ? "已开启 \(host) 自动外文翻译" : "\(host) 已恢复手动触发翻译",
            symbol: "globe",
            tint: enabled ? .systemTeal : .systemBlue
        )
    }

    private func setSiteUAMode(host: String, mode: UAMode) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.uaMode = (mode == config.defaultUAMode) ? "inherit" : mode.rawValue
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()

        if let wv = currentWebView {
            wv.customUserAgent = WebCompatEngine.customUserAgentString(for: mode)
            wv.reload()
        }
        JBToastBanner.show(in: view, message: "\(host) 已切换为 \(mode.shortLabel)", symbol: "desktopcomputer", tint: .systemIndigo)
    }

    private func toggleSitePurifier(host: String) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.domPurifierDisabled.toggle()
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()

        if let wv = currentWebView {
            injectConfiguredScriptsAndRules(into: wv.configuration.userContentController, forURL: wv.url?.absoluteString)
            wv.reload()
        }
    }

    private func setSiteLockdown(host: String, policy: String) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.lockdownMode = policy
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        currentWebView?.reload()
        JBToastBanner.show(
            in: view,
            message: "\(host)：\(JBLockdownPolicy.siteTitle(for: policy))",
            symbol: "lock.shield.fill",
            tint: .systemOrange
        )
    }

    private func setSiteAllowPopups(host: String, allow: Bool) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.allowPopups = allow ? true : nil
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        JBToastBanner.show(
            in: view,
            message: allow ? "已始终允许 \(host) 打开新窗口" : "\(host) 已恢复默认弹窗策略",
            symbol: allow ? "checkmark.shield.fill" : "hand.raised.fill",
            tint: allow ? .systemGreen : .systemBlue
        )
    }

    private func presentExternalBrowserPicker(for pageURL: URL) {
        let installed = ExternalBrowserCandidate.availableTargets(for: pageURL)
        var browserRows: [JBGlassRowItem] = installed.map { cand in
            JBGlassRowItem(
                symbol: cand.symbol,
                tint: cand.id == "reynard" ? .systemOrange : .systemBlue,
                title: cand.title,
                trailingText: cand.id == "reynard" ? "Gecko" : "接力",
                showsChevron: true
            ) {
                if let targetURL = cand.buildOpenURL(pageURL) {
                    UIApplication.shared.open(targetURL, options: [:], completionHandler: nil)
                }
            }
        }

        // System MobileSafari direct handoff (works via LSApplicationWorkspace even when JetBrowser IS default browser!)
        browserRows.append(
            JBGlassRowItem(
                symbol: "safari.fill",
                tint: .systemBlue,
                title: "系统原厂 Safari 打开",
                trailingText: "直通唤起",
                showsChevron: true
            ) { [weak self] in
                if JBBridgeOpenURLInSafariApp(pageURL) {
                    return
                }
                let safariStr = pageURL.absoluteString
                    .replacingOccurrences(of: "https://", with: "x-safari-https://")
                    .replacingOccurrences(of: "http://", with: "x-safari-http://")
                if let sURL = URL(string: safariStr), UIApplication.shared.canOpenURL(sURL) {
                    UIApplication.shared.open(sURL, options: [:], completionHandler: nil)
                } else {
                    self?.presentSystemShare(items: [pageURL])
                }
            }
        )

        let utilRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "doc.on.doc.fill",
                tint: .systemTeal,
                title: "复制链接地址"
            ) { [weak self] in
                UIPasteboard.general.string = pageURL.absoluteString
                if let self = self {
                    JBToastBanner.show(in: self.view, message: "链接已复制到剪贴板", symbol: "doc.on.doc.fill", tint: .systemTeal)
                }
            },
            JBGlassRowItem(
                symbol: "square.and.arrow.up",
                tint: .systemIndigo,
                title: "更多系统分享方式…",
                showsChevron: true
            ) { [weak self] in
                self?.presentSystemShare(items: [pageURL])
            }
        ]

        let sheet = JBGlassSheetController(
            icon: .symbol(name: "safari.fill", top: .systemTeal, bottom: .systemBlue),
            title: "外部浏览器接力打开",
            subtitle: pageURL.absoluteString,
            sections: [browserRows, utilRows]
        )
        present(sheet, animated: false)
    }

    private func presentBookmarkQuickActions(node: BookmarkNode, sourceView: UIView) {
        let openRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "plus.square.fill",
                tint: .systemBlue,
                title: "新标签页打开"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpace, urlString: node.urlString, selectImmediately: true)
            },
            JBGlassRowItem(
                symbol: "plus.square.on.square",
                tint: .systemTeal,
                title: "后台新标签打开"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpace, urlString: node.urlString, selectImmediately: false)
                JBToastBanner.show(in: self.view, message: "已在后台打开标签", symbol: "plus.square.on.square", tint: .systemTeal)
            },
            JBGlassRowItem(
                symbol: "eye.slash.fill",
                tint: .systemPurple,
                title: "无痕隐私空间打开"
            ) { [weak self] in
                self?.createNewTab(in: .incognito, urlString: node.urlString, selectImmediately: true)
            },
            JBGlassRowItem(
                symbol: node.isFavorite ? "star.slash.fill" : "star.fill",
                tint: .systemOrange,
                title: node.isFavorite ? "从起始页收藏移除" : "加入起始页个人收藏",
                isSelected: node.isFavorite
            ) {
                BookmarkSyncEngine.shared.toggleFavorite(id: node.id)
            }
        ]

        let manageRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "doc.on.doc.fill",
                tint: .systemIndigo,
                title: "复制书签网址"
            ) { [weak self] in
                UIPasteboard.general.string = node.urlString
                if let self = self {
                    JBToastBanner.show(in: self.view, message: "网址已复制到剪贴板", symbol: "doc.on.doc.fill", tint: .systemIndigo)
                }
            },
            JBGlassRowItem(
                symbol: "trash.fill",
                tint: .systemRed,
                title: "删除此书签",
                isDestructive: true
            ) {
                BookmarkSyncEngine.shared.deleteNode(id: node.id)
            }
        ]

        let sheet = JBGlassSheetController(
            icon: .siteTitle(node.title, seedKey: JBURLHelper.hostKey(node.urlString)),
            title: node.title,
            subtitle: node.urlString,
            sections: [openRows, manageRows]
        )
        present(sheet, animated: false)
    }

    private func presentBookmarkHub() {
        let hostVC = UIHostingController(rootView: BookmarkHubSheetView(
            onOpenURL: { [weak self] urlStr in
                self?.dismiss(animated: true) {
                    self?.navigateCurrentTab(userInput: urlStr)
                }
            },
            onRequestImportLocalFile: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.presentBookmarkDocumentImporter()
                }
            },
            onRequestExportFile: { [weak self] content, fileName in
                self?.dismiss(animated: true) {
                    self?.exportTextAsTempFile(content: content, fileName: fileName)
                }
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        ))
        present(hostVC, animated: true)
    }

    private func presentUserscriptsHub() {
        let hostVC = UIHostingController(rootView: UserscriptHubSheetView(
            onScriptsMutated: { [weak self] in
                self?.refreshRuleListsOnLiveWebViews()
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        ))
        present(hostVC, animated: true)
    }

    private func presentHistoryAndDownloads(initialTab: Int) {
        let hostVC = UIHostingController(rootView: HistoryAndDownloadsSheetView(
            initialTab: initialTab,
            onOpenHistoryURL: { [weak self] urlStr in
                self?.dismiss(animated: true) {
                    self?.navigateCurrentTab(userInput: urlStr)
                }
            },
            onShareDownloadedFile: { [weak self] fileURL in
                self?.dismiss(animated: true) {
                    self?.presentSystemShare(items: [fileURL])
                }
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        ))
        present(hostVC, animated: true)
    }

    private func presentGlobalSettings() {
        let model = BrowserSettingsBridgeModel(
            config: config,
            unlockedWebKitCount: unlockedWebKitFeaturesCount
        )
        model.onApplyConfig = { [weak self] updated in
            guard let self = self else { return }
            let barChanged = (self.config.addressBarPosition != updated.addressBarPosition)
            let lockdownPolicyChanged = (self.config.lockdownGlobalPolicy != updated.lockdownGlobalPolicy)
            let transModeChanged = (self.config.effectiveTranslateDisplayMode != updated.effectiveTranslateDisplayMode)
            let bgGuardDisabledNow = (self.config.jetsamBgGuardEnabled && !updated.jetsamBgGuardEnabled)
            self.config = updated
            if bgGuardDisabledNow {
                self.releaseJetsamFloorAsync()
            }
            JBLogger.shared.setLevel(updated.effectiveLogLevel)
            self.applyAppearanceStyle()
            self.syncGlobalLockdownPolicy()
            if !updated.isAutoHideBarEnabled || updated.addressBarPosition != .bottom {
                self.setAddressBarMinimized(false, animated: true)
            }
            if barChanged {
                self.rebuildDynamicViewportConstraints(animated: true)
            }
            self.refreshRuleListsOnLiveWebViews()
            if lockdownPolicyChanged, let wv = self.currentWebView {
                let locked = self.shouldEnforceLockdown(forURL: wv.url?.absoluteString ?? self.currentTab?.urlString)
                JBBridgeApplyWebpageLockdownPreference(wv.configuration.defaultWebpagePreferences, locked)
                wv.reload()
            } else if transModeChanged,
                      let wv = self.currentWebView,
                      PageTranslationEngine.shared.isTranslated(webView: wv) {
                PageTranslationEngine.shared.switchDisplayMode(
                    on: wv,
                    to: updated.effectiveTranslateDisplayMode,
                    config: updated
                ) { [weak self] _, _ in
                    self?.refreshAddressBarState()
                }
            }
            self.refreshAddressBarState()
        }
        model.onLockdownWhitelistChanged = { [weak self] in
            guard let self = self else { return }
            self.syncGlobalLockdownPolicy()
            if let wv = self.currentWebView {
                let locked = self.shouldEnforceLockdown(forURL: wv.url?.absoluteString ?? self.currentTab?.urlString)
                JBBridgeApplyWebpageLockdownPreference(wv.configuration.defaultWebpagePreferences, locked)
                wv.reload()
            }
            self.refreshAddressBarState()
        }
        model.onDefaultBrowserChanged = { [weak self] in
            self?.startPageView.refreshDefaultBrowserBanner()
        }
        model.onDehydrateAllBackground = { [weak self] in
            self?.dehydrateAllBackgroundTabs(includePinned: false) ?? 0
        }
        model.onDehydrateAllIncludingActive = { [weak self] in
            self?.dehydrateAllTabsIncludingActive() ?? 0
        }
        model.onRunKernelMemoryTrim = { [weak self] done in
            guard let self = self else { return }
            JBBridgeReleaseHostMemory()
            let specs = self.collectActivePIDSpecs()
            DispatchQueue.global(qos: .userInitiated).async {
                var args = ["--trim", "gentle"]
                args.append(contentsOf: specs)
                var rc: Int32 = -1
                let out = JBBridgeRunJetBrowserCtl(args, &rc)
                DispatchQueue.main.async {
                    if rc == 0 {
                        let lastLine = out.components(separatedBy: .newlines).last { !$0.isEmpty } ?? "已完成无损内存压缩"
                        done("内核回收成功：\(lastLine)")
                    } else {
                        done("宿主缓存已清理（root 助手未激活，返回码 \(rc)）")
                    }
                }
            }
        }
        model.onPurgePersonaSpace = { [weak self] space in
            guard let self = self, let uuid = space.isolatedUUIDString else { return }
            for t in self.config.tabs where t.space == space {
                self.destroyWebView(forTabId: t.id)
            }
            self.config.tabs.removeAll { $0.space == space }
            let live = (space == .persona1) ? self.persona1DataStore : self.persona2DataStore
            JBBridgePurgeIsolatedDataStore(uuid, JBStoragePaths.isolatedStoresFallbackDir, live)
            if space == .persona1 { self.persona1DataStore = nil }
            if space == .persona2 { self.persona2DataStore = nil }
            self.ensureValidSelection(in: space)
            self.config.save()
            self.renderActiveTab()
        }
        model.onClearStandardCache = { [weak self] in
            guard let self = self else { return }
            let cacheTypes: Set<String> = [
                WKWebsiteDataTypeDiskCache,
                WKWebsiteDataTypeMemoryCache,
                WKWebsiteDataTypeOfflineWebApplicationCache,
                WKWebsiteDataTypeFetchCache
            ]
            self.standardDataStore.removeData(
                ofTypes: cacheTypes,
                modifiedSince: Date(timeIntervalSince1970: 0),
                completionHandler: {}
            )
        }

        let hostVC = UIHostingController(rootView: BrowserSettingsSheetView(
            model: model,
            onOpenBookmarksHub: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.presentBookmarkHub()
                }
            },
            onOpenUserscriptsHub: { [weak self] in
                self?.dismiss(animated: true) {
                    self?.presentUserscriptsHub()
                }
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        ))
        present(hostVC, animated: true)
    }

    private func presentBookmarkDocumentImporter() {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.html, .xml, .json, .data],
            asCopy: true
        )
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let first = urls.first,
              let data = try? Data(contentsOf: first) else { return }
        switch BookmarkSyncEngine.shared.importFromFileData(data, fileExtension: first.pathExtension) {
        case .success(let cnt):
            JBToastBanner.show(in: view, message: "成功导入 \(cnt) 条本地书签", symbol: "checkmark.circle.fill")
        case .failure(let err):
            JBToastBanner.show(in: view, message: err.localizedDescription, symbol: "exclamationmark.triangle.fill")
        }
    }

    private func exportTextAsTempFile(content: String, fileName: String) {
        let tempURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(fileName)
        try? content.data(using: .utf8)?.write(to: tempURL, options: .atomic)
        presentSystemShare(items: [tempURL])
    }

    private func presentSystemShare(items: [Any]) {
        let act = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = act.popoverPresentationController {
            pop.sourceView = addressBar
            pop.sourceRect = addressBar.bounds
        }
        present(act, animated: true)
    }

    private func promptAndInstallUserscript(from url: URL) {
        JBToastBanner.show(in: view, message: "正在解析油猴脚本…", symbol: "curlybraces")
        UserscriptManager.shared.fetchRemoteUserscript(from: url) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let parsed):
                let alert = UIAlertController(
                    title: "安装油猴脚本？",
                    message: "名称：\(parsed.name) (v\(parsed.version))\n匹配：\(parsed.matches.joined(separator: ", "))\n\(parsed.summary)",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                alert.addAction(UIAlertAction(title: "一键安装并启用", style: .default) { [weak self] _ in
                    guard let self = self else { return }
                    _ = UserscriptManager.shared.upsertScript(fromCode: parsed.code, sourceURL: parsed.sourceURL)
                    self.refreshRuleListsOnLiveWebViews()
                    JBToastBanner.show(in: self.view, message: "已安装脚本「\(parsed.name)」", symbol: "checkmark.seal.fill")
                })
                self.present(alert, animated: true)
            case .failure(let err):
                JBToastBanner.show(in: self.view, message: err.localizedDescription, symbol: "xmark.octagon.fill")
            }
        }
    }

    // MARK: - WKScriptMessageHandler (Unthrottled Gesture, Safari Scroll & Userscript GM_* Bridge)

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == WebCompatEngine.interactionMessageHandlerName {
            let now = Date().timeIntervalSince1970
            let kind = (message.body as? String) ?? ""
            if kind == "gesture" {
                lastUserTouchTime = now
                return
            }
            guard config.isAutoHideBarEnabled,
                  config.addressBarPosition == .bottom,
                  currentTab?.isStartPage == false,
                  omnibarOverlay.isHidden,
                  findBar.isHidden,
                  presentedViewController == nil,
                  (now - lastBarTransitionAt) > 0.26 else {
                return
            }
            if kind == "bar:collapse" && !isAddressBarMinimized {
                setAddressBarMinimized(true, animated: true)
            } else if kind == "bar:expand" && isAddressBarMinimized {
                setAddressBarMinimized(false, animated: true)
            }
            return
        }

        if message.name == WebCompatEngine.cssFetchMessageHandlerName {
            handleNativeCSSFetchMessage(message)
            return
        }

        if message.name == WebCompatEngine.diagnosticMessageHandlerName {
            guard let dict = message.body as? [String: Any] else { return }
            let host = JBURLHelper.hostKey(message.webView?.url?.absoluteString)
            let kind = (dict["kind"] as? String) ?? "error"
            let src = (dict["src"] as? String) ?? ""
            let line = (dict["line"] as? NSNumber)?.intValue ?? 0
            let col = (dict["col"] as? NSNumber)?.intValue ?? 0
            let msg = (dict["msg"] as? String) ?? ""
            JBLogVerbose("WEB-ERR", "host=\(host) kind=\(kind) src=\(src):\(line):\(col) msg=\(msg)")
            return
        }

        if message.name == PageTranslationEngine.messageHandlerName {
            PageTranslationEngine.shared.handleScriptMessage(
                message,
                config: config,
                onStateChanged: { [weak self] in
                    self?.refreshAddressBarState()
                },
                onErrorToast: { [weak self] errMsg in
                    guard let self = self else { return }
                    JBToastBanner.show(
                        in: self.view,
                        message: errMsg,
                        symbol: "exclamationmark.triangle.fill",
                        tint: .systemOrange
                    )
                }
            )
            return
        }

        guard message.name == UserscriptManager.messageHandlerName else { return }
        UserscriptManager.shared.handleScriptMessage(message) { [weak self] url, inBackground in
            guard let self = self else { return }
            self.createNewTab(
                in: self.config.activeSpace,
                urlString: url.absoluteString,
                selectImmediately: !inBackground
            )
        }
    }

    private func handleNativeCSSFetchMessage(_ message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let reqId = dict["id"] as? String,
              let urlStr = dict["url"] as? String,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let webView = message.webView else {
            return
        }
        let frameInfo = message.frameInfo
        var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 8.0)
        req.setValue("text/css,*/*;q=0.1", forHTTPHeaderField: "Accept")
        if let ua = webView.customUserAgent, !ua.isEmpty {
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
        }

        URLSession.shared.dataTask(with: req) { [weak webView] data, response, error in
            guard let webView = webView else { return }
            var cssPayloadLit = "null"
            if error == nil,
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let data = data,
               data.count > 0 && data.count <= 2_097_152 {
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
                if let text = text,
                   let encoded = try? JSONSerialization.data(withJSONObject: [text], options: []),
                   let arrStr = String(data: encoded, encoding: .utf8),
                   arrStr.count >= 2 {
                    let sIdx = arrStr.index(after: arrStr.startIndex)
                    let eIdx = arrStr.index(before: arrStr.endIndex)
                    cssPayloadLit = String(arrStr[sIdx..<eIdx])
                }
            }
            guard let idData = try? JSONSerialization.data(withJSONObject: [reqId], options: []),
                  let idArrStr = String(data: idData, encoding: .utf8),
                  idArrStr.count >= 2 else { return }
            let idStart = idArrStr.index(after: idArrStr.startIndex)
            let idEnd = idArrStr.index(before: idArrStr.endIndex)
            let idLit = String(idArrStr[idStart..<idEnd])

            DispatchQueue.main.async {
                webView.evaluateJavaScript(
                    "window.__jbResolveCSSFetch && window.__jbResolveCSSFetch(\(idLit), \(cssPayloadLit));",
                    in: frameInfo,
                    in: .page,
                    completionHandler: nil
                )
            }
        }.resume()
    }

    // MARK: - WKNavigationDelegate & WKDownloadDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated {
            lastUserTouchTime = Date().timeIntervalSince1970
        }

        if let url = navigationAction.request.url {
            let scheme = url.scheme?.lowercased() ?? ""

            // 1. Intercept *.user.js links for 1-click Userscript installation
            if (navigationAction.targetFrame?.isMainFrame ?? true), UserscriptManager.isUserscriptURL(url) {
                decisionHandler(.cancel, preferences)
                promptAndInstallUserscript(from: url)
                return
            }

            // 2. Non-web custom URL schemes (prompt before jumping out to WeChat / Alipay / App Store)
            if !scheme.isEmpty && !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
                decisionHandler(.cancel, preferences)
                if webView === currentWebView, UIApplication.shared.canOpenURL(url) {
                    let alert = UIAlertController(
                        title: "允许打开外部应用？",
                        message: "网页请求拉起「\(scheme)://」协议应用",
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "拦截", style: .cancel))
                    alert.addAction(UIAlertAction(title: "允许打开", style: .default) { _ in
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    })
                    present(alert, animated: true)
                }
                return
            }

            // 3. Per-webpage Desktop/Mobile Content Mode & Per-Site Lockdown Mode
            let uaMode = WebCompatEngine.effectiveUAMode(
                forURL: url.absoluteString,
                defaultMode: config.defaultUAMode,
                siteOverrides: config.siteOverrides
            )
            preferences.preferredContentMode = (uaMode == .desktopMac) ? .desktop : .mobile

            let enforceLockdown = shouldEnforceLockdown(forURL: url.absoluteString)
            JBBridgeApplyWebpageLockdownPreference(preferences, enforceLockdown)

            if (navigationAction.targetFrame?.isMainFrame ?? true) && (scheme == "http" || scheme == "https") {
                JBLogVerbose(
                    "NAV",
                    "url=\(JBLogger.maskURL(url)) ua=\(uaMode.rawValue) lockdown=\(enforceLockdown) compat=\(config.webCompatEnabled) exp=\(config.unlockExperimentalWebKit)"
                )
            }
        }

        decisionHandler(.allow, preferences)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disp = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
           disp.hasPrefix("attachment") {
            decisionHandler(.download)
            return
        }
        if !navigationResponse.canShowMIMEType {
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
        let baseName = suggestedFilename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "download-\(Int(Date().timeIntervalSince1970))"
            : suggestedFilename.replacingOccurrences(of: "/", with: "_")
        let dir = JBStoragePaths.downloadsDir
        var candidate = (dir as NSString).appendingPathComponent(baseName)
        var seq = 1
        while FileManager.default.fileExists(atPath: candidate) {
            let ns = baseName as NSString
            let ext = ns.pathExtension
            let stem = ns.deletingPathExtension
            let numbered = ext.isEmpty ? "\(stem) (\(seq))" : "\(stem) (\(seq)).\(ext)"
            candidate = (dir as NSString).appendingPathComponent(numbered)
            seq += 1
        }
        let destURL = URL(fileURLWithPath: candidate)
        downloadDestinations[ObjectIdentifier(download)] = destURL
        JBToastBanner.show(in: view, message: "开始下载：\(destURL.lastPathComponent)", symbol: "arrow.down.circle.fill")
        completionHandler(destURL)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let destURL = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        JBLog("DOWNLOAD", "Completed \(destURL.lastPathComponent)")
        let alert = UIAlertController(
            title: "文件下载完成",
            message: destURL.lastPathComponent,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "稍后查看", style: .cancel))
        alert.addAction(UIAlertAction(title: "导出 / 分享文件", style: .default) { [weak self] _ in
            self?.presentSystemShare(items: [destURL])
        })
        present(alert, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
        JBToastBanner.show(in: view, message: "下载失败：\(error.localizedDescription)", symbol: "xmark.octagon.fill")
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        UserscriptManager.shared.resetMenuCommands(for: webView)
        PageTranslationEngine.shared.resetState(for: webView)
        if webView === currentWebView {
            errorOverlay.isHidden = true
            refreshAddressBarState()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncTabMetadata(from: webView)
        let store = webView.configuration.websiteDataStore
        let netPID = JBBridgeWebViewNetworkingPID(webView)
        if store.isPersistent && netPID > 0 {
            warmedStoreNetPIDs[ObjectIdentifier(store)] = netPID
        }
        var finishedTabKeepAliveLocked = false
        if let (tid, _) = webViews.first(where: { $0.value === webView }),
           let idx = config.tabs.firstIndex(where: { $0.id == tid }) {
            let tab = config.tabs[idx]
            finishedTabKeepAliveLocked = tab.keepAliveLocked
            crashedReloadOnceSet.remove(tid)
            HistoryStore.shared.recordVisit(
                title: tab.title,
                urlString: tab.urlString,
                isIncognito: tab.space.isIncognito
            )
            config.save()

            // Restore scroll reading ratio after waking from dehydration!
            if let ratio = pendingScrollRestoreRatio.removeValue(forKey: tid), ratio > 0.01 {
                let js = """
setTimeout(function() {
  var maxH = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
  if (maxH > 0) window.scrollTo(0, Math.round(maxH * \(ratio)));
}, 140);
"""
                webView.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.captureSnapshotForTab(id: tid)
            }
        }
        PageTranslationEngine.shared.probeAndAutoTranslateIfNeeded(on: webView, config: config) { [weak self] in
            self?.refreshAddressBarState()
        }
        if webView === currentWebView {
            lastDidFinishJetsamApplyAt = Date().timeIntervalSince1970
            applyForegroundJetsamProtectionSoon()
        } else if finishedTabKeepAliveLocked || hasLiveBackgroundLockedTabs() {
            let now = Date().timeIntervalSince1970
            if (now - lastDidFinishJetsamApplyAt) >= 5.0 {
                lastDidFinishJetsamApplyAt = now
                applyForegroundJetsamProtectionSoon()
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let nsErr = error as NSError
        let isIgnoredNoise = (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled)
            || (nsErr.domain == "WebKitErrorDomain" && nsErr.code == 102)
        if !isIgnoredNoise {
            JBLogVerbose("NAV-FAIL", "stage=provisional url=\(JBLogger.maskURL(webView.url)) code=\(nsErr.code) domain=\(nsErr.domain) err=\(error.localizedDescription)")
        }
        handleWebLoadError(webView: webView, error: nsErr)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        let nsErr = error as NSError
        let isIgnoredNoise = (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled)
            || (nsErr.domain == "WebKitErrorDomain" && nsErr.code == 102)
        if !isIgnoredNoise {
            JBLogVerbose("NAV-FAIL", "stage=commit url=\(JBLogger.maskURL(webView.url)) code=\(nsErr.code) domain=\(nsErr.domain) err=\(error.localizedDescription)")
        }
        handleWebLoadError(webView: webView, error: nsErr)
    }

    private func handleWebLoadError(webView: WKWebView, error: NSError) {
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
        guard webView === currentWebView else { return }
        let failedURL = (error.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            ?? webView.url?.absoluteString
            ?? currentTab?.urlString
            ?? ""
        errorOverlay.configure(error: error, failedURL: failedURL)
        errorOverlay.isHidden = false
        refreshAddressBarState()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let (tid, _) = webViews.first(where: { $0.value === webView }) else { return }
        if tid != currentTab?.id {
            _ = dehydrateTab(id: tid, reason: "xnu_webcontent_terminated")
            return
        }
        if crashedReloadOnceSet.insert(tid).inserted {
            JBLog("WEBKIT", "Foreground WebContent terminated -> seamless auto-reload once")
            webView.reload()
        }
    }

    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let guardObj = AuthChallengeGuard(completionHandler)
        let method = challenge.protectionSpace.authenticationMethod

        if method == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            let host = challenge.protectionSpace.host.lowercased()
            let certInfo = JBBridgeExtractLeafCertInfo(trust)
            let fp = certInfo["fingerprint"] ?? ""
            if !fp.isEmpty, config.trustedCertFingerprints[host] == fp {
                guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
                return
            }
            guard webView === currentWebView, presentedViewController == nil else {
                guardObj.invoke(.performDefaultHandling, credential: nil)
                return
            }
            var secError: CFError?
            if SecTrustEvaluateWithError(trust, &secError) {
                guardObj.invoke(.performDefaultHandling, credential: nil)
                return
            }
            let shortFP = fp.count > 16 ? "\(fp.prefix(8))…\(fp.suffix(8))" : fp
            let alert = UIAlertController(
                title: "不受信任的 TLS 证书",
                message: "站点：\(host)\n指纹：\(shortFP)\n是否信任该自建/内网证书？",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "拒绝连接", style: .cancel) { _ in
                guardObj.invoke(.cancelAuthenticationChallenge, credential: nil)
            })
            alert.addAction(UIAlertAction(title: "信任此指纹", style: .destructive) { [weak self] _ in
                if !fp.isEmpty {
                    self?.config.trustedCertFingerprints[host] = fp
                    self?.config.save()
                }
                guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
            })
            present(alert, animated: true)
            return
        }

        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest {
            guard webView === currentWebView, presentedViewController == nil else {
                guardObj.invoke(.performDefaultHandling, credential: nil)
                return
            }
            let alert = UIAlertController(
                title: "网站登录认证",
                message: challenge.protectionSpace.host,
                preferredStyle: .alert
            )
            alert.addTextField { tf in tf.placeholder = "用户名" }
            alert.addTextField { tf in
                tf.placeholder = "密码"
                tf.isSecureTextEntry = true
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                guardObj.invoke(.cancelAuthenticationChallenge, credential: nil)
            })
            alert.addAction(UIAlertAction(title: "登录", style: .default) { [weak alert] _ in
                let user = alert?.textFields?.first?.text ?? ""
                let pass = alert?.textFields?.last?.text ?? ""
                let cred = URLCredential(user: user, password: pass, persistence: .forSession)
                guardObj.invoke(.useCredential, credential: cred)
            })
            present(alert, animated: true)
            return
        }

        guardObj.invoke(.performDefaultHandling, credential: nil)
    }

    // MARK: - WKUIDelegate (Popup Filter, Context Menu Save Image, Media & JS Dialogs)

    private func createChildPopupWebView(
        openerWebView: WKWebView,
        configuration: WKWebViewConfiguration,
        targetURL: URL?,
        sourceHost: String
    ) -> WKWebView {
        let openerEntry = webViews.first(where: { $0.value === openerWebView })
        let openerTabId = openerEntry?.key
        let openerSpace = openerTabId.flatMap { id in
            config.tabs.first(where: { $0.id == id })?.space
        } ?? config.activeSpace

        let rawURL = targetURL?.absoluteString ?? ""
        let cleanURL = JBURLHelper.sanitizePersistedURL(rawURL)
        let displayTitle: String
        if !cleanURL.isEmpty {
            displayTitle = JBURLHelper.displayDomain(cleanURL)
        } else if !sourceHost.isEmpty {
            displayTitle = "\(sourceHost) 窗口"
        } else {
            displayTitle = "新窗口"
        }

        let item = TabItem(
            space: openerSpace,
            title: displayTitle,
            urlString: cleanURL
        )
        if let openerTabId = openerTabId {
            popupOpenerTabIds[item.id] = openerTabId
        }
        captureCurrentTabScrollRatio()
        config.tabs.append(item)
        config.activeSpace = openerSpace
        config.selectedTabIdsBySpace[openerSpace.rawValue] = item.id

        // Crucial: reuse WebKit's passed-in WKWebViewConfiguration so _relatedWebView
        // preserves window.opener & window.close() for OAuth popups (e.g. Google Drive)!
        let childWV = buildWebView(for: item, inheritedConfiguration: configuration)
        config.save()
        renderActiveTab()
        return childWV
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let targetURL = navigationAction.request.url
        let scheme = targetURL?.scheme?.lowercased() ?? ""

        // Non-web custom URL scheme opened via window.open (e.g. apple-magnifier://)
        if let targetURL = targetURL,
           !scheme.isEmpty,
           !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
            if webView === currentWebView, UIApplication.shared.canOpenURL(targetURL) {
                let alert = UIAlertController(
                    title: "允许打开外部应用？",
                    message: "网页请求拉起「\(scheme)://」协议应用",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "拦截", style: .cancel))
                alert.addAction(UIAlertAction(title: "允许打开", style: .default) { _ in
                    UIApplication.shared.open(targetURL, options: [:], completionHandler: nil)
                })
                present(alert, animated: true)
            }
            return nil
        }

        let sourceHost = JBURLHelper.hostKey(webView.url?.absoluteString ?? currentTab?.urlString)
        let siteTrusted = (!sourceHost.isEmpty && (config.siteOverrides[sourceHost]?.allowPopups == true))
        let policy = config.effectivePopupPolicy

        if policy == .allowAll
            || siteTrusted
            || DOMPurifier.isUserGestureInitiated(
                navigationAction: navigationAction,
                lastNativeTouchTimestamp: lastUserTouchTime
            ) {
            return createChildPopupWebView(
                openerWebView: webView,
                configuration: configuration,
                targetURL: targetURL,
                sourceHost: sourceHost
            )
        }

        if policy == .blockAuto {
            JBToastBanner.show(
                in: view,
                message: "已静默拦截自动弹窗（可在设置切换为询问）",
                symbol: "hand.raised.fill",
                tint: .systemOrange
            )
            return nil
        }

        // Default (.ask): prompt user whether to open or trust site!
        if webView === currentWebView, let promptURL = targetURL ?? webView.url {
            presentPopupPermissionPrompt(targetURL: promptURL, sourceHost: sourceHost)
        }
        return nil
    }

    private func presentPopupPermissionPrompt(targetURL: URL, sourceHost: String) {
        if presentedViewController != nil {
            createNewTab(in: config.activeSpace, urlString: targetURL.absoluteString, selectImmediately: true)
            return
        }

        var allowRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "plus.square.fill",
                tint: .systemBlue,
                title: "允许打开新标签页"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpace, urlString: targetURL.absoluteString, selectImmediately: true)
            },
            JBGlassRowItem(
                symbol: "plus.square.on.square",
                tint: .systemTeal,
                title: "在后台静默打开标签"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpace, urlString: targetURL.absoluteString, selectImmediately: false)
                JBToastBanner.show(in: self.view, message: "已在后台打开新标签", symbol: "plus.square.on.square", tint: .systemTeal)
            }
        ]

        if !sourceHost.isEmpty {
            allowRows.append(
                JBGlassRowItem(
                    symbol: "checkmark.shield.fill",
                    tint: .systemGreen,
                    title: "始终允许 \(sourceHost) 打开弹窗"
                ) { [weak self] in
                    guard let self = self else { return }
                    self.setSiteAllowPopups(host: sourceHost, allow: true)
                    self.createNewTab(in: self.config.activeSpace, urlString: targetURL.absoluteString, selectImmediately: true)
                }
            )
        }

        let blockRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "hand.raised.fill",
                tint: .systemRed,
                title: "拦截此次弹窗",
                isDestructive: true
            ) {}
        ]

        let sheet = JBGlassSheetController(
            icon: .symbol(name: "uiwindow.split.2x1", top: .systemBlue, bottom: .systemIndigo),
            title: "网页请求打开新窗口",
            subtitle: targetURL.absoluteString,
            sections: [allowRows, blockRows]
        )
        present(sheet, animated: false)
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let (tid, _) = webViews.first(where: { $0.value === webView }) {
            closeTab(id: tid)
        }
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.prompt)
    }

    func webView(
        _ webView: WKWebView,
        contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
        completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
    ) {
        let linkURL = elementInfo.linkURL
        webView.evaluateJavaScript("window.__jbContextImgSrc || '';", in: nil, in: .page) { [weak self] result in
            var imgSrc = ""
            if case .success(let val) = result, let s = val as? String {
                imgSrc = s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if linkURL == nil && imgSrc.isEmpty {
                completionHandler(nil)
                return
            }

            let cfg = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var items: [UIMenuElement] = []
                if let linkURL = linkURL {
                    items.append(UIAction(title: "新标签页打开", image: UIImage(systemName: "plus.square")) { _ in
                        guard let self = self else { return }
                        self.createNewTab(in: self.config.activeSpace, urlString: linkURL.absoluteString, selectImmediately: true)
                    })
                    items.append(UIAction(title: "后台新标签打开", image: UIImage(systemName: "plus.square.on.square")) { _ in
                        guard let self = self else { return }
                        self.createNewTab(in: self.config.activeSpace, urlString: linkURL.absoluteString, selectImmediately: false)
                        JBToastBanner.show(in: self.view, message: "已在后台新建标签", symbol: "plus.square.on.square")
                    })
                    items.append(UIAction(title: "无痕隐私打开", image: UIImage(systemName: "eye.slash")) { _ in
                        self?.createNewTab(in: .incognito, urlString: linkURL.absoluteString, selectImmediately: true)
                    })
                    items.append(UIAction(title: "拷贝链接地址", image: UIImage(systemName: "doc.on.doc")) { _ in
                        UIPasteboard.general.string = linkURL.absoluteString
                    })
                    items.append(UIAction(title: "外部浏览器打开…", image: UIImage(systemName: "safari")) { _ in
                        self?.presentExternalBrowserPicker(for: linkURL)
                    })
                }
                if !imgSrc.isEmpty {
                    items.append(UIAction(title: "保存图片到系统相册", image: UIImage(systemName: "square.and.arrow.down")) { _ in
                        self?.saveWebImageToPhotos(src: imgSrc)
                    })
                    if let imgURL = URL(string: JBURLHelper.sanitizePersistedURL(imgSrc)) {
                        items.append(UIAction(title: "新标签查看原图", image: UIImage(systemName: "photo")) { _ in
                            guard let self = self else { return }
                            self.createNewTab(in: self.config.activeSpace, urlString: imgURL.absoluteString, selectImmediately: true)
                        })
                        items.append(UIAction(title: "拷贝图片链接", image: UIImage(systemName: "link")) { _ in
                            UIPasteboard.general.string = imgURL.absoluteString
                        })
                    }
                }
                return UIMenu(title: linkURL?.absoluteString ?? "图片操作", children: items)
            }
            completionHandler(cfg)
        }
    }

    private func saveWebImageToPhotos(src: String) {
        if src.hasPrefix("data:image"),
           let comma = src.firstIndex(of: ",") {
            let b64 = String(src[src.index(after: comma)...])
            if let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
               let img = UIImage(data: data) {
                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                JBToastBanner.show(in: view, message: "图片已保存到系统相册", symbol: "photo.fill")
                return
            }
        }
        guard let url = URL(string: src) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let img = UIImage(data: data) else {
                DispatchQueue.main.async {
                    if let self = self {
                        JBToastBanner.show(in: self.view, message: "图片下载失败", symbol: "exclamationmark.triangle.fill")
                    }
                }
                return
            }
            DispatchQueue.main.async {
                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                if let self = self {
                    JBToastBanner.show(in: self.view, message: "图片已保存到系统相册", symbol: "photo.fill")
                }
            }
        }.resume()
    }

    private func canPresentJSDialog(for webView: WKWebView) -> Bool {
        webView === currentWebView
            && view.window != nil
            && presentedViewController == nil
            && transitionCoordinator == nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let g = JSAlertGuard(completionHandler)
        guard canPresentJSDialog(for: webView) else {
            g.invoke()
            return
        }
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
        guard canPresentJSDialog(for: webView) else {
            g.invoke(false)
            return
        }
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
        guard canPresentJSDialog(for: webView) else {
            g.invoke(nil)
            return
        }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = defaultText }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in g.invoke(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak alert] _ in
            g.invoke(alert?.textFields?.first?.text ?? "")
        })
        present(alert, animated: true)
    }
}
