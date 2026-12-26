import UIKit
import SwiftUI
import WebKit
import Security
import UniformTypeIdentifiers

private final class JBInjectionSignatureBox: NSObject {
    let signature: JBWebCompatInjectionSignature
    init(_ signature: JBWebCompatInjectionSignature) {
        self.signature = signature
    }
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

    private var representedTabId: String = ""
    private var isPrivacyMasked: Bool = false

    func configure(
        tabId: String,
        title: String,
        domain: String,
        snapshot: UIImage?,
        isIncognitoPrivacyMasked: Bool = false
    ) {
        representedTabId = tabId
        isPrivacyMasked = isIncognitoPrivacyMasked
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.text = cleanTitle.isEmpty ? (domain.isEmpty ? "已挂起标签页" : domain) : cleanTitle
        domainLabel.text = domain
        domainLabel.isHidden = domain.isEmpty
        if isIncognitoPrivacyMasked {
            iconView.tintColor = .systemPurple
            iconView.image = UIImage(
                systemName: "eye.slash.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
            )
            badgeView.backgroundColor = UIColor.systemPurple.withAlphaComponent(0.14)
            badgeLabel.text = "无痕隐私待机 · 已隐藏缩略图 · 占用 0 MB"
            badgeLabel.textColor = .systemPurple
            wakeButton.backgroundColor = .systemPurple
            backdropImageView.image = nil
            backdropImageView.isHidden = true
        } else {
            iconView.tintColor = .systemOrange
            iconView.image = UIImage(
                systemName: "moon.zzz.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
            )
            badgeView.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.14)
            badgeLabel.text = "已强制脱水释放内存 · 当前网页占用 0 MB"
            badgeLabel.textColor = .systemOrange
            wakeButton.backgroundColor = .systemBlue
            backdropImageView.image = snapshot
            backdropImageView.isHidden = (snapshot == nil)
        }
    }

    func applyAsyncSnapshot(_ snapshot: UIImage?, forTabId tabId: String) {
        guard !isPrivacyMasked, representedTabId == tabId, let snap = snapshot else { return }
        backdropImageView.image = snap
        backdropImageView.isHidden = false
    }

    @objc private func handleWakeTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onWake?()
    }
}

private final class FloatingPageZoomPillOverlay: UIView {
    var onStep: ((Int) -> Int)?
    var onReset: (() -> Int)?
    var onDismiss: (() -> Void)?

    private var currentPercent: Int = 100
    private let dismissBackdrop = UIControl()
    private let shadowWrap = UIView()
    private let pillBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let smallButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)
    private let largeButton = UIButton(type: .system)
    private let div1 = UIView()
    private let div2 = UIView()
    private var pillBottomConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        dismissBackdrop.translatesAutoresizingMaskIntoConstraints = false
        dismissBackdrop.backgroundColor = .clear
        dismissBackdrop.addTarget(self, action: #selector(handleBackdropTap), for: .touchUpInside)
        addSubview(dismissBackdrop)

        shadowWrap.translatesAutoresizingMaskIntoConstraints = false
        shadowWrap.backgroundColor = .clear
        shadowWrap.layer.shadowColor = UIColor.black.cgColor
        shadowWrap.layer.shadowOpacity = 0.16
        shadowWrap.layer.shadowRadius = 14
        shadowWrap.layer.shadowOffset = CGSize(width: 0, height: 5)
        addSubview(shadowWrap)

        pillBlur.translatesAutoresizingMaskIntoConstraints = false
        pillBlur.layer.cornerRadius = 14
        pillBlur.layer.cornerCurve = .continuous
        pillBlur.clipsToBounds = true
        shadowWrap.addSubview(pillBlur)

        smallButton.translatesAutoresizingMaskIntoConstraints = false
        smallButton.setTitle("小", for: .normal)
        smallButton.titleLabel?.font = .systemFont(ofSize: 13.5, weight: .semibold)
        smallButton.setTitleColor(.label, for: .normal)
        smallButton.setTitleColor(UIColor.label.withAlphaComponent(0.32), for: .disabled)
        smallButton.addTarget(self, action: #selector(handleSmallerTap), for: .touchUpInside)

        resetButton.translatesAutoresizingMaskIntoConstraints = false
        resetButton.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
        resetButton.setTitleColor(.label, for: .normal)
        resetButton.addTarget(self, action: #selector(handleResetTap), for: .touchUpInside)

        largeButton.translatesAutoresizingMaskIntoConstraints = false
        largeButton.setTitle("大", for: .normal)
        largeButton.titleLabel?.font = .systemFont(ofSize: 16.5, weight: .semibold)
        largeButton.setTitleColor(.label, for: .normal)
        largeButton.setTitleColor(UIColor.label.withAlphaComponent(0.32), for: .disabled)
        largeButton.addTarget(self, action: #selector(handleLargerTap), for: .touchUpInside)

        for div in [div1, div2] {
            div.translatesAutoresizingMaskIntoConstraints = false
            div.isUserInteractionEnabled = false
        }

        let stack = UIStackView(arrangedSubviews: [smallButton, div1, resetButton, div2, largeButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.spacing = 0
        pillBlur.contentView.addSubview(stack)

        let px = 1.0 / UIScreen.main.scale
        NSLayoutConstraint.activate([
            dismissBackdrop.topAnchor.constraint(equalTo: topAnchor),
            dismissBackdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            dismissBackdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            dismissBackdrop.bottomAnchor.constraint(equalTo: bottomAnchor),

            shadowWrap.centerXAnchor.constraint(equalTo: centerXAnchor),
            shadowWrap.widthAnchor.constraint(equalToConstant: 224),
            shadowWrap.heightAnchor.constraint(equalToConstant: 44),

            pillBlur.topAnchor.constraint(equalTo: shadowWrap.topAnchor),
            pillBlur.leadingAnchor.constraint(equalTo: shadowWrap.leadingAnchor),
            pillBlur.trailingAnchor.constraint(equalTo: shadowWrap.trailingAnchor),
            pillBlur.bottomAnchor.constraint(equalTo: shadowWrap.bottomAnchor),

            stack.topAnchor.constraint(equalTo: pillBlur.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: pillBlur.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: pillBlur.contentView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: pillBlur.contentView.bottomAnchor),

            div1.widthAnchor.constraint(equalToConstant: px),
            div2.widthAnchor.constraint(equalToConstant: px),
            resetButton.widthAnchor.constraint(equalTo: smallButton.widthAnchor),
            largeButton.widthAnchor.constraint(equalTo: smallButton.widthAnchor)
        ])

        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshAppearance()
    }

    func updateBottomConstraint(to anchor: NSLayoutYAxisAnchor, constant: CGFloat) {
        pillBottomConstraint?.isActive = false
        let c = shadowWrap.bottomAnchor.constraint(equalTo: anchor, constant: constant)
        c.isActive = true
        pillBottomConstraint = c
    }

    func present(percent: Int) {
        currentPercent = percent
        refreshAppearance()
        isHidden = false
        alpha = 0
        shadowWrap.transform = CGAffineTransform(translationX: 0, y: 10).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            usingSpringWithDamping: 0.85,
            initialSpringVelocity: 0.5,
            options: [.allowUserInteraction, .curveEaseOut]
        ) {
            self.alpha = 1
            self.shadowWrap.transform = .identity
        }
    }

    func dismiss(animated: Bool) {
        guard !isHidden else { return }
        if !animated {
            isHidden = true
            alpha = 0
            shadowWrap.transform = .identity
            return
        }
        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseIn]) {
            self.alpha = 0
            self.shadowWrap.transform = CGAffineTransform(translationX: 0, y: 8).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.isHidden = true
            self.shadowWrap.transform = .identity
        }
    }

    private func refreshAppearance() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let px = 1.0 / UIScreen.main.scale
        pillBlur.layer.borderWidth = px
        pillBlur.layer.borderColor = JBGlassPalette.specularBorderColor(isDark: isDark)
        let divColor = UIColor.separator.withAlphaComponent(isDark ? 0.35 : 0.42)
        div1.backgroundColor = divColor
        div2.backgroundColor = divColor

        let isCustom = (currentPercent != 100)
        resetButton.setTitle("\(currentPercent)%", for: .normal)
        resetButton.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: isCustom ? .bold : .semibold)
        resetButton.setTitleColor(isCustom ? .systemBlue : .label, for: .normal)
        resetButton.backgroundColor = isCustom ? UIColor.systemBlue.withAlphaComponent(isDark ? 0.20 : 0.12) : .clear

        smallButton.isEnabled = currentPercent > 50
        largeButton.isEnabled = currentPercent < 150
    }

    @objc private func handleSmallerTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        currentPercent = onStep?(-1) ?? currentPercent
        refreshAppearance()
    }

    @objc private func handleResetTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        currentPercent = onReset?() ?? 100
        refreshAppearance()
    }

    @objc private func handleLargerTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        currentPercent = onStep?(1) ?? currentPercent
        refreshAppearance()
    }

    @objc private func handleBackdropTap() {
        dismiss(animated: true)
        onDismiss?()
    }
}

// MARK: - BrowserViewController

final class BrowserViewController: UIViewController,
    UIDocumentPickerDelegate,
    UIGestureRecognizerDelegate
{
    var config: BrowserConfig = BrowserConfig.load()

    // DataStores per Space (Standard tracked lazily, Custom dynamic map, Incognito strict lazy)
    private var _standardDataStore: WKWebsiteDataStore? = nil
    private var standardDataStoreInstantiated: Bool = false
    private var standardDataStore: WKWebsiteDataStore {
        if let existing = _standardDataStore {
            return existing
        }
        let ds = WKWebsiteDataStore.default()
        _standardDataStore = ds
        standardDataStoreInstantiated = true
        return ds
    }
    private var isolatedDataStores: [String: WKWebsiteDataStore] = [:]
    private var incognitoDataStore: WKWebsiteDataStore? = nil

    // Live WKWebViews keyed by TabItem.id (StartPage & Dehydrated tabs are NOT in this map -> 0 MB!)
    var webViews: [String: WKWebView] = [:]
    private var kvoTokens: [String: [NSKeyValueObservation]] = [:]
    var popupOpenerTabIds: [String: String] = [:]
    var downloadOnlyTabIds: Set<String> = []
    var downloadOriginTabIds: [ObjectIdentifier: String] = [:]
    var recentDownloadPromptAt: [String: TimeInterval] = [:]
    var pendingDownloadConfirmations: [() -> Void] = []
    var isPresentingDownloadConfirmation: Bool = false
    var pendingScrollRestoreRatio: [String: Double] = [:]
    struct WebErrorDedupRecord {
        let host: String
        let kind: String
        let src: String
        let line: Int
        let col: Int
        let msg: String
        var timestamp: TimeInterval
        var suppressedCount: Int = 0
    }

    var crashedReloadOnceSet: Set<String> = []
    var recentCrashByTabId: [String: (count: Int, lastAt: TimeInterval)] = [:]
    var bgTerminatedActiveTabId: String? = nil
    var lastWebErrorRecord: WebErrorDedupRecord? = nil
    var inFlightSiteDataClearKeys: Set<String> = []
    var isRepairingCurrentSite: Bool = false
    struct PendingColdCookieReplay {
        let originalURL: URL
        let storeKey: ObjectIdentifier
        let netPID: pid_t
        let loadGeneration: UInt64
        var checking: Bool = false
        var recheckOnFinish: Bool = false
    }

    var warmedStoreNetPIDs: [ObjectIdentifier: pid_t] = [:]
    var storesKnownWithCookies: Set<ObjectIdentifier> = []
    var persistedSpacesWithCookies: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "jb_spaces_known_with_cookies_v1") ?? []
    )
    var pendingColdCookieReplayByTabId: [String: PendingColdCookieReplay] = [:]
    var coldCookieReplayedNetPIDByTabId: [String: pid_t] = [:]
    var tabLoadGeneration: [String: UInt64] = [:]
    var pendingSnapshotWorkItemByTabId: [String: DispatchWorkItem] = [:]
    var lastForegroundTransitionUptime: TimeInterval = 0
    var fgTransientRetryEpochByTabId: [String: UInt] = [:]
    var programmaticLoadGenByTabId: [String: UInt64] = [:]
    var recentUserLinkClickByTabId: [String: (uptime: TimeInterval, sourceScopeDomain: String)] = [:]
    var tabWebStayScopeDomainByTabId: [String: String] = [:]
    var suppressAutoCustomSchemeUntilByTabId: [String: TimeInterval] = [:]
    var oneShotSkipAppLinkURLByTabId: [String: String] = [:]
    var pendingAppLinkPromptCancelByTabId: [String: () -> Void] = [:]
    weak var presentedAppLinkSheet: JBGlassSheetController?

    static let lockdownIOQueue = DispatchQueue(label: "com.lili.jetbrowser.lockdown.io", qos: .utility)
    static let cachedSystemLockdownDomainsKey = "jb_cached_sys_lockdown_domains_v1"
    static let spacesKnownWithCookiesKey = "jb_spaces_known_with_cookies_v1"

    private var unlockedWebKitFeaturesCount: Int = 0
    private let appliedInjectionSignatureByUCC = NSMapTable<WKUserContentController, JBInjectionSignatureBox>.weakToStrongObjects()
    private var webCompatInjectSkipCount: Int = 0
    private var webCompatInjectApplyCount: Int = 0
    var systemLockdownEnabled: Bool = false
    var lockdownAppBypassIgnored: Bool = false
    var cachedSystemLockdownDomains: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "jb_cached_sys_lockdown_domains_v1") ?? []
    )
    var lockdownRefreshGeneration: UInt64 = 0
    let lockdownGenLock = NSLock()
    var mirroredLockdownRefreshGen: UInt64 = 0
    var lockdownStaleDropCount: Int = 0
    var lockdownBgDropCount: Int = 0
    var lockdownSuppressedCacheHits: Int = 0
    var lockdownWhitelistedDomains: Set<String> = []
    var lastLoggedLockdownSignature: String? = nil
    var lastUserTouchTime: TimeInterval = 0
    var lastBarTransitionAt: TimeInterval = 0
    var isAddressBarMinimized: Bool = false
    var isAddressBarManuallyLockedMinimized: Bool = false
    private var panAnchorY: CGFloat = 0
    let bgStateLock = NSLock()
    var mirroredBgEpoch: UInt64 = 1
    var mirroredInBackground: Bool = false
    let fgApplyGenLock = NSLock()
    var mirroredFgApplyDispatchGen: UInt64 = 0
    struct FgJetsamProbeCounters {
        var w1of1Ran: Int = 0
        var w1of1Hit: Int = 0
        var w1Ran: Int = 0
        var w1Hit: Int = 0
        var w2Ran: Int = 0
        var w2Hit: Int = 0
        var w3Ran: Int = 0
        var w3Hit: Int = 0
        var idleRan: Int = 0
        var idleHit: Int = 0
        var otherRan: Int = 0
        var otherHit: Int = 0
        var dropGen: Int = 0
        var dropBg: Int = 0
        var totalSinceFlush: Int = 0
    }
    let fgJetsamProbeLock = NSLock()
    var fgJetsamProbeCounters = FgJetsamProbeCounters()
    var lastJetsamProbeStandardFlushUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    struct ULProbeCounters {
        var probes: Int = 0
        var hits: Int = 0
        var misses: Int = 0
        var timeouts: Int = 0
        var spiFalseHit: Int = 0
        var spiUnavailHit: Int = 0
        var sumMs: Int = 0
        var maxMs: Int = 0
    }
    var ulProbeCounters = ULProbeCounters()
    var lastULProbeStandardFlushUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    var bgEpochCounter: UInt = 1 {
        didSet { syncBackgroundStateMirror() }
    }
    var isInBackgroundFreeze: Bool = false {
        didSet { syncBackgroundStateMirror() }
    }
    var hasTriggeredLaunchSilentBookmarkSync: Bool = false
    var lastBgFreezeAt: TimeInterval = 0
    var lastNavLogKey: String = ""
    var lastNavLogAt: TimeInterval = 0
    var diagHintShownHosts: Set<String> = []
    var lastDidFinishJetsamApplyAt: TimeInterval = 0
    var lastForegroundJetsamApplyAt: TimeInterval = 0
    var lastIdleJetsamTickUptime: TimeInterval = 0
    var lastForegroundJetsamPIDSpecs: [String] = []
    var lastAutoTrimAt: TimeInterval = 0
    var lastDeepTrimAt: TimeInterval = 0
    var lastAutoHighWaterTrimAt: TimeInterval = 0
    var autoHighWaterTrimCooldown: TimeInterval = 180.0
    var postLoadHeavyTrimWorkItem: DispatchWorkItem?
    var autoTrimVerifyWorkItem: DispatchWorkItem?
    var tabOffscreenSinceByTabId: [String: TimeInterval] = [:]
    var offscreenBFCacheTrimmedTabIds: Set<String> = []
    var lastTotalPressureLRUBFCacheTrimAt: TimeInterval = 0
    var lastBgHostCacheCleanAt: TimeInterval = 0
    var idleDehydrateTimer: Timer?
    var didBrowserEnableLowPowerMode: Bool = false
    var pendingLowPowerRestoreWorkItem: DispatchWorkItem?
    var lowPowerRestoreBgTask: UIBackgroundTaskIdentifier = .invalid
    var keyboardZoomSessionActive: Bool = false
    var preKeyboardZoomScale: CGFloat = 1.0
    var preKeyboardViewScale: CGFloat = 1.0
    var preKeyboardWebViewId: ObjectIdentifier?
    var preKeyboardIsLandscape: Bool = false
    var userPinchedDuringKeyboard: Bool = false
    var pendingKeyboardZoomResetWorkItem: DispatchWorkItem?
    var lastTouchPreZoomScale: CGFloat = 1.0
    var lastTouchPreZoomWebViewId: ObjectIdentifier?
    var lastTouchPreZoomAt: TimeInterval = 0
    var rotationZoomGeneration: UInt64 = 0
    var rotationSessionActive: Bool = false
    var preRotationWasAtMinZoom: Bool = false
    var preRotationWebViewId: ObjectIdentifier?
    var preRotationViewScale: CGFloat = 1.0
    var pendingRotationZoomResetWorkItem: DispatchWorkItem?
    var pendingRotationFollowUpWorkItem: DispatchWorkItem?
    var userManuallyZoomedWebViewIds: Set<ObjectIdentifier> = []
    var attachedPinchGestureIds: Set<ObjectIdentifier> = []
    var pendingRotationReconcileTabIds: Set<String> = []
    var isKeyboardVisibleForWebZoom: Bool = false
    var preKeyboardWasAtMinZoom: Bool = true

    // UI Hierarchy (JetWeb-aligned non-overlapping viewport + Safari-interactive specular dock)
    private let webContainerView = WebViewportContainerView()
    private let dehydratedStandbyView = DehydratedStandbyView(frame: .zero)
    private var webScrollPanObserver: UIPanGestureRecognizer!
    let startPageView = StartPageView(frame: .zero)
    let errorOverlay = ErrorOverlayView(frame: .zero)
    let addressBar = BottomBarView(frame: .zero)
    let findBar = FindInPageBarView(frame: .zero)
    let omnibarOverlay = AddressOmnibarOverlay(frame: .zero)
    private let floatingZoomOverlay = FloatingPageZoomPillOverlay(frame: .zero)

    private(set) var isAppModeActive: Bool = false
    var appModeTemporarilyRevealedTabIds: Set<String> = []
    private var lastAppModeReconciledHost: String = ""
    private let appModeFloatingButton = AppModeFloatingButton()
    private let appModeProgressView: UIProgressView = {
        let p = UIProgressView(progressViewStyle: .bar)
        p.translatesAutoresizingMaskIntoConstraints = false
        p.trackTintColor = .clear
        p.progressTintColor = .systemBlue
        p.isHidden = true
        p.isUserInteractionEnabled = false
        return p
    }()

    private var dynamicLayoutConstraints: [NSLayoutConstraint] = []
    private var queuedExternalURLs: [URL] = []
    weak var activeTabSwitcherSheet: TabSwitcherSheet?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        JBLogger.shared.setLevel(config.effectiveLogLevel)
        configurePrivacyLockManager()
        TabSnapshotStore.shared.setIncognitoThumbnailPrivacyEnabled(config.isIncognitoThumbnailPrivacyEnabled)

        syncGlobalLockdownPolicy()
        prewarmPersistentDataStoreCookies()
        JBBridgeRegisterLockdownConfigChangedHandler { [weak self] in
            guard let self = self else { return }
            self.syncGlobalLockdownPolicy(refreshSystemDomains: true, forceRefresh: true)
            JBToastBanner.show(in: self.view, message: "已实时同步系统锁定模式白名单状态", symbol: "bolt.shield.fill", tint: .systemGreen)
        }

        DOMPurifier.shared.prepareRuleList { [weak self] _ in
            self?.refreshRuleListsOnLiveWebViews()
        }
        if let store = WKContentRuleListStore.default() {
            store.removeContentRuleList(forIdentifier: "jb_site_lite_mode_v1") { _ in }
            store.removeContentRuleList(forIdentifier: "jb_site_lite_mode_v2") { _ in }
        }

        applyAppearanceStyle()
        setupViewHierarchy()
        wireCallbacks()
        registerLifecycleNotifications()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillShowForWebZoom(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardDidHideForWebZoom(_:)),
            name: UIResponder.keyboardDidHideNotification,
            object: nil
        )

        ensureValidSelection(in: config.activeSpaceId)
        renderActiveTab(keepHibernatedStandby: true)
        startForegroundIdleTimer()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self,
                  !self.isInBackgroundFreeze,
                  !self.hasTriggeredLaunchSilentBookmarkSync else {
                return
            }
            self.hasTriggeredLaunchSilentBookmarkSync = true
            BookmarkSyncEngine.shared.triggerLaunchSilentSyncIfNeeded(delay: 0)
        }
        pruneStaleHTMLPreviewDirs()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            self.retryPendingPurgeSpacesAndPruneFallbackOrphans()
            let validIds = Set(self.config.tabs.map { $0.id })
            TabSnapshotStore.shared.pruneOrphanFiles(validTabIds: validIds)
        }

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
        pendingLowPowerRestoreWorkItem?.cancel()
        pendingLowPowerRestoreWorkItem = nil
        pendingKeyboardZoomResetWorkItem?.cancel()
        pendingKeyboardZoomResetWorkItem = nil
        pendingRotationZoomResetWorkItem?.cancel()
        pendingRotationZoomResetWorkItem = nil
        pendingRotationFollowUpWorkItem?.cancel()
        pendingRotationFollowUpWorkItem = nil
        if lowPowerRestoreBgTask != .invalid {
            UIApplication.shared.endBackgroundTask(lowPowerRestoreBgTask)
            lowPowerRestoreBgTask = .invalid
        }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Native Keyboard & Rotation Auto-Zoom Recovery (UIKit-Only, Zero DOM/Delegate Mutation)

    func ensurePinchZoomTracking(for wv: WKWebView) {
        guard let pinch = wv.scrollView.pinchGestureRecognizer else { return }
        let pid = ObjectIdentifier(pinch)
        guard !attachedPinchGestureIds.contains(pid) else { return }
        pinch.addTarget(self, action: #selector(handleWebScrollPinchForKeyboardZoom(_:)))
        attachedPinchGestureIds.insert(pid)
    }

    func cleanupZoomTracking(for wv: WKWebView) {
        let wvId = ObjectIdentifier(wv)
        userManuallyZoomedWebViewIds.remove(wvId)
        if let pinch = wv.scrollView.pinchGestureRecognizer {
            attachedPinchGestureIds.remove(ObjectIdentifier(pinch))
        }
        if preRotationWebViewId == wvId {
            resetRotationZoomTracking()
        }
        if preKeyboardWebViewId == wvId {
            resetKeyboardZoomTracking()
        }
        if lastTouchPreZoomWebViewId == wvId {
            lastTouchPreZoomWebViewId = nil
        }
    }

    func clampHorizontalScrollOffsetIfNeeded(on wv: WKWebView, delay: TimeInterval = 0.32) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak wv] in
            guard let self = self,
                  let wv = wv,
                  self.currentWebView === wv else {
                return
            }
            let sv = wv.scrollView
            guard !sv.isDragging && !sv.isDecelerating && !sv.isZooming else { return }
            let minX = -sv.adjustedContentInset.left
            let maxX = max(minX, sv.contentSize.width - sv.bounds.width + sv.adjustedContentInset.right)
            let curX = sv.contentOffset.x
            let clampedX = min(max(curX, minX), maxX)
            if abs(clampedX - curX) > 0.5 {
                sv.setContentOffset(CGPoint(x: clampedX, y: sv.contentOffset.y), animated: false)
            }
        }
    }

    func cancelPendingRotationZoomWorkItems() {
        pendingRotationZoomResetWorkItem?.cancel()
        pendingRotationZoomResetWorkItem = nil
        pendingRotationFollowUpWorkItem?.cancel()
        pendingRotationFollowUpWorkItem = nil
    }

    func resetRotationZoomTracking() {
        cancelPendingRotationZoomWorkItems()
        rotationZoomGeneration &+= 1
        rotationSessionActive = false
        preRotationWasAtMinZoom = false
        preRotationWebViewId = nil
    }

    func resetKeyboardZoomTracking() {
        pendingKeyboardZoomResetWorkItem?.cancel()
        pendingKeyboardZoomResetWorkItem = nil
        keyboardZoomSessionActive = false
        isKeyboardVisibleForWebZoom = false
        userPinchedDuringKeyboard = false
        preKeyboardWebViewId = nil
        preKeyboardWasAtMinZoom = true
    }

    @objc private func handleWebScrollPinchForKeyboardZoom(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began || gesture.state == .changed {
            if keyboardZoomSessionActive {
                userPinchedDuringKeyboard = true
            }
            if rotationSessionActive || pendingRotationZoomResetWorkItem != nil || pendingRotationFollowUpWorkItem != nil {
                cancelPendingRotationZoomWorkItems()
                rotationSessionActive = false
            }
        } else if gesture.state == .ended || gesture.state == .cancelled {
            guard let sv = gesture.view as? UIScrollView,
                  let wv = currentWebView,
                  wv.scrollView === sv else {
                return
            }
            let wvId = ObjectIdentifier(wv)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self, weak wv] in
                guard let self = self,
                      let wv = wv,
                      self.webViews.values.contains(where: { $0 === wv }) else {
                    return
                }
                let sv = wv.scrollView
                if sv.minimumZoomScale > 0 && sv.zoomScale > sv.minimumZoomScale + 0.03 {
                    self.userManuallyZoomedWebViewIds.insert(wvId)
                } else {
                    self.userManuallyZoomedWebViewIds.remove(wvId)
                }
            }
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        let oldLandscape = view.bounds.width > view.bounds.height
        let newLandscape = size.width > size.height
        let orientationChanged = (oldLandscape != newLandscape)

        var sampledTabValid = false
        var sampledWvId: ObjectIdentifier?
        var sampledAtMin = false
        var sampledViewScale: CGFloat = 1.0
        if orientationChanged,
           let tab = currentTab,
           !tab.isStartPage,
           let wv = currentWebView,
           presentedViewController == nil {
            ensurePinchZoomTracking(for: wv)
            sampledTabValid = true
            let wvId = ObjectIdentifier(wv)
            sampledWvId = wvId
            if !rotationSessionActive || preRotationWebViewId != wvId {
                let sv = wv.scrollView
                sampledAtMin = (sv.minimumZoomScale > 0)
                    && (sv.zoomScale <= sv.minimumZoomScale + 0.03)
                    && !userManuallyZoomedWebViewIds.contains(wvId)
                sampledViewScale = JBWebViewGetViewScale(wv)
            }
        }

        super.viewWillTransition(to: size, with: coordinator)

        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self,
                  self.isAppModeActive,
                  !self.appModeFloatingButton.isDragging else {
                return
            }
            self.appModeFloatingButton.updatePosition(
                in: self.view,
                edge: self.config.effectiveAppModeFabEdge,
                yRatio: self.config.effectiveAppModeFabYRatio,
                animated: false
            )
        }, completion: nil)

        guard orientationChanged else { return }

        // Mark offscreen live tabs in memory only (zero XPC / zero wake of locked WebViews)
        let activeTabId = currentTab?.id
        for (tid, wv) in webViews where tid != activeTabId {
            if !userManuallyZoomedWebViewIds.contains(ObjectIdentifier(wv)) {
                pendingRotationReconcileTabIds.insert(tid)
            }
        }

        guard sampledTabValid, let wvId = sampledWvId else {
            resetRotationZoomTracking()
            return
        }

        if !rotationSessionActive || preRotationWebViewId != wvId {
            rotationSessionActive = true
            preRotationWasAtMinZoom = sampledAtMin
            preRotationWebViewId = wvId
            preRotationViewScale = sampledViewScale
        }

        // Defer zoom reset to handleKeyboardDidHideForWebZoom while keyboard is visible
        if isKeyboardVisibleForWebZoom {
            resetRotationZoomTracking()
            return
        }

        rotationZoomGeneration &+= 1
        let gen = rotationZoomGeneration
        let expectedWvId = preRotationWebViewId
        cancelPendingRotationZoomWorkItems()

        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self = self, self.rotationZoomGeneration == gen else { return }

            let performCheck: (_ isFollowUp: Bool) -> Void = { [weak self] isFollowUp in
                guard let self = self else { return }
                if isFollowUp {
                    self.pendingRotationFollowUpWorkItem = nil
                } else {
                    self.pendingRotationZoomResetWorkItem = nil
                }
                defer {
                    if isFollowUp && self.rotationZoomGeneration == gen {
                        self.rotationSessionActive = false
                    }
                }

                guard self.rotationZoomGeneration == gen,
                      self.rotationSessionActive,
                      self.preRotationWasAtMinZoom,
                      !self.isKeyboardVisibleForWebZoom,
                      self.presentedViewController == nil,
                      let tab = self.currentTab,
                      !tab.isStartPage,
                      let wv = self.currentWebView,
                      ObjectIdentifier(wv) == expectedWvId,
                      !self.userManuallyZoomedWebViewIds.contains(ObjectIdentifier(wv)),
                      abs(JBWebViewGetViewScale(wv) - self.preRotationViewScale) <= 0.001 else {
                    return
                }

                let sv = wv.scrollView
                guard sv.minimumZoomScale > 0,
                      !sv.isZooming,
                      !sv.isDragging,
                      !sv.isDecelerating else {
                    return
                }

                if sv.zoomScale > sv.minimumZoomScale + 0.02 {
                    let beforeScale = sv.zoomScale
                    sv.setZoomScale(sv.minimumZoomScale, animated: true)
                    self.lastTouchPreZoomWebViewId = nil
                    self.clampHorizontalScrollOffsetIfNeeded(on: wv, delay: 0.32)
                    JBLogVerbose(
                        "ZOOM",
                        "Rotation zoom reset from=\(String(format: "%.2f", beforeScale)) to=\(String(format: "%.2f", sv.minimumZoomScale)) host=\(self.logSafeHostFromURL(tab.urlString, isIncognito: tab.isIncognitoSpace, emptyFallback: ""))"
                    )
                }
            }

            let primaryItem = DispatchWorkItem {
                performCheck(false)
            }
            let followUpItem = DispatchWorkItem {
                performCheck(true)
            }
            self.pendingRotationZoomResetWorkItem = primaryItem
            self.pendingRotationFollowUpWorkItem = followUpItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: primaryItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: followUpItem)
        }
    }

    func scheduleOffscreenTabRotationReconcile(forTabId tabId: String, webView wv: WKWebView) {
        let wvId = ObjectIdentifier(wv)
        guard !userManuallyZoomedWebViewIds.contains(wvId) else { return }
        let expectedViewScale = JBWebViewGetViewScale(wv)
        rotationZoomGeneration &+= 1
        let gen = rotationZoomGeneration
        cancelPendingRotationZoomWorkItems()

        let workItem = DispatchWorkItem { [weak self, weak wv] in
            guard let self = self else { return }
            self.pendingRotationZoomResetWorkItem = nil
            guard self.rotationZoomGeneration == gen,
                  !self.isKeyboardVisibleForWebZoom,
                  self.presentedViewController == nil,
                  let curTab = self.currentTab,
                  curTab.id == tabId,
                  !curTab.isStartPage,
                  let wv = wv,
                  self.currentWebView === wv,
                  !self.userManuallyZoomedWebViewIds.contains(ObjectIdentifier(wv)),
                  abs(JBWebViewGetViewScale(wv) - expectedViewScale) <= 0.001 else {
                return
            }

            let sv = wv.scrollView
            guard sv.minimumZoomScale > 0,
                  !sv.isZooming,
                  !sv.isDragging,
                  !sv.isDecelerating,
                  sv.zoomScale > sv.minimumZoomScale + 0.02 else {
                return
            }

            let beforeScale = sv.zoomScale
            sv.setZoomScale(sv.minimumZoomScale, animated: false)
            self.lastTouchPreZoomWebViewId = nil
            self.clampHorizontalScrollOffsetIfNeeded(on: wv, delay: 0.05)
            JBLogVerbose(
                "ZOOM",
                "Offscreen tab rotation reconcile from=\(String(format: "%.2f", beforeScale)) to=\(String(format: "%.2f", sv.minimumZoomScale)) host=\(self.logSafeHostFromURL(curTab.urlString, isIncognito: curTab.isIncognitoSpace, emptyFallback: ""))"
            )
        }
        pendingRotationZoomResetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: workItem)
    }

    @objc private func handleKeyboardWillShowForWebZoom(_ note: Notification) {
        pendingKeyboardZoomResetWorkItem?.cancel()
        pendingKeyboardZoomResetWorkItem = nil

        guard let tab = currentTab,
              !tab.isStartPage,
              let wv = currentWebView,
              omnibarOverlay.isHidden,
              findBar.isHidden,
              presentedViewController == nil else {
            return
        }

        isKeyboardVisibleForWebZoom = true
        updateAppModeFloatingButtonAppearance(animated: true)
        ensurePinchZoomTracking(for: wv)

        guard !keyboardZoomSessionActive else { return }

        let sv = wv.scrollView
        let wvId = ObjectIdentifier(wv)
        let now = Date().timeIntervalSince1970
        var baseline = sv.zoomScale
        if lastTouchPreZoomWebViewId == wvId,
           (now - lastTouchPreZoomAt) <= 1.5,
           lastTouchPreZoomScale < baseline {
            baseline = lastTouchPreZoomScale
        }
        keyboardZoomSessionActive = true
        preKeyboardZoomScale = baseline
        preKeyboardViewScale = JBWebViewGetViewScale(wv)
        preKeyboardWebViewId = wvId
        preKeyboardIsLandscape = (view.bounds.width > view.bounds.height)
        preKeyboardWasAtMinZoom = (sv.minimumZoomScale > 0)
            && (baseline <= sv.minimumZoomScale + 0.03)
            && !userManuallyZoomedWebViewIds.contains(wvId)
        userPinchedDuringKeyboard = false
    }

    @objc private func handleKeyboardDidHideForWebZoom(_ note: Notification) {
        isKeyboardVisibleForWebZoom = false
        updateAppModeFloatingButtonAppearance(animated: true)
        guard keyboardZoomSessionActive else { return }

        pendingKeyboardZoomResetWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingKeyboardZoomResetWorkItem = nil
            let pinched = self.userPinchedDuringKeyboard
            let expectedZoom = self.preKeyboardZoomScale
            let expectedViewScale = self.preKeyboardViewScale
            let expectedWvId = self.preKeyboardWebViewId
            let expectedLandscape = self.preKeyboardIsLandscape
            let wasAtMinZoom = self.preKeyboardWasAtMinZoom
            self.keyboardZoomSessionActive = false
            self.userPinchedDuringKeyboard = false
            self.preKeyboardWebViewId = nil
            self.preKeyboardWasAtMinZoom = true

            guard !pinched,
                  let tab = self.currentTab,
                  !tab.isStartPage,
                  let wv = self.currentWebView else {
                return
            }
            let wvId = ObjectIdentifier(wv)
            guard wvId == expectedWvId,
                  abs(JBWebViewGetViewScale(wv) - expectedViewScale) <= 0.001 else {
                return
            }

            let sv = wv.scrollView
            let curLandscape = (self.view.bounds.width > self.view.bounds.height)
            let rotated = (curLandscape != expectedLandscape)
            let target: CGFloat
            if rotated {
                guard wasAtMinZoom,
                      !self.userManuallyZoomedWebViewIds.contains(wvId),
                      sv.minimumZoomScale > 0 else {
                    return
                }
                target = sv.minimumZoomScale
            } else {
                target = max(sv.minimumZoomScale, min(sv.maximumZoomScale, expectedZoom))
            }
            guard sv.zoomScale > target + 0.02 else { return }

            let beforeScale = sv.zoomScale
            sv.setZoomScale(target, animated: true)
            self.lastTouchPreZoomWebViewId = nil
            self.clampHorizontalScrollOffsetIfNeeded(on: wv, delay: 0.32)
            JBLogVerbose(
                "ZOOM",
                "Keyboard zoom reset from=\(String(format: "%.2f", beforeScale)) to=\(String(format: "%.2f", target)) rotated=\(rotated)"
            )
        }
        pendingKeyboardZoomResetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: workItem)
    }

    // MARK: - Non-Overlapping Viewport & Safari-Interactive Expand/Collapse Dock

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if isAppModeActive && !appModeFloatingButton.isDragging {
            appModeFloatingButton.updatePosition(
                in: view,
                edge: config.effectiveAppModeFabEdge,
                yRatio: config.effectiveAppModeFabYRatio,
                animated: false
            )
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if isAppModeActive && !appModeFloatingButton.isDragging {
            appModeFloatingButton.updatePosition(
                in: view,
                edge: config.effectiveAppModeFabEdge,
                yRatio: config.effectiveAppModeFabYRatio,
                animated: false
            )
        }
    }

    private func setupViewHierarchy() {
        webContainerView.translatesAutoresizingMaskIntoConstraints = false
        webContainerView.clipsToBounds = true
        webContainerView.backgroundColor = .systemBackground
        webContainerView.onNativeTouchHit = { [weak self] in
            guard let self = self else { return }
            let now = Date().timeIntervalSince1970
            self.lastUserTouchTime = now
            if !self.keyboardZoomSessionActive, let wv = self.currentWebView {
                self.lastTouchPreZoomScale = wv.scrollView.zoomScale
                self.lastTouchPreZoomWebViewId = ObjectIdentifier(wv)
                self.lastTouchPreZoomAt = now
            }
        }
        view.addSubview(webContainerView)

        // Native UIKit simultaneous vertical pan observer: drives Safari bottom-bar shrink/expand
        // with zero interference on WKScrollView, inner SPA scroll divs (Hermes), or CSP pages!
        let panObs = UIPanGestureRecognizer(target: self, action: #selector(handleWebViewportPan(_:)))
        panObs.cancelsTouchesInView = false
        panObs.delaysTouchesBegan = false
        panObs.delaysTouchesEnded = false
        panObs.delegate = self
        panObs.isEnabled = config.autoMinimizeBarOnScroll
        webContainerView.addGestureRecognizer(panObs)
        webScrollPanObserver = panObs

        dehydratedStandbyView.isHidden = true
        view.addSubview(dehydratedStandbyView)
        startPageView.isHidden = true
        view.addSubview(startPageView)
        view.addSubview(errorOverlay)
        view.addSubview(addressBar)
        appModeFloatingButton.isHidden = true
        view.addSubview(appModeProgressView)
        view.addSubview(appModeFloatingButton)
        view.addSubview(findBar)
        view.addSubview(floatingZoomOverlay)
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

            appModeProgressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            appModeProgressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            appModeProgressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            appModeProgressView.heightAnchor.constraint(equalToConstant: 2),

            findBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            findBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),

            floatingZoomOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            floatingZoomOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            floatingZoomOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            floatingZoomOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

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
        guard config.autoMinimizeBarOnScroll && !isAddressBarManuallyLockedMinimized else {
            return
        }
        guard config.addressBarPosition == .bottom,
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
        if isAppModeActive {
            addressBar.isHidden = true
            if config.addressBarPosition == .bottom {
                next.append(addressBar.bottomAnchor.constraint(equalTo: view.bottomAnchor))
            } else {
                next.append(addressBar.topAnchor.constraint(equalTo: view.topAnchor))
            }
            next.append(webContainerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor))
            next.append(webContainerView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor))
            next.append(startPageView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor))
            next.append(startPageView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor))
            next.append(findBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8))
            floatingZoomOverlay.updateBottomConstraint(to: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        } else {
            addressBar.isHidden = false
            if config.addressBarPosition == .bottom {
                next.append(addressBar.bottomAnchor.constraint(equalTo: view.bottomAnchor))
                next.append(webContainerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor))
                next.append(webContainerView.bottomAnchor.constraint(equalTo: addressBar.topAnchor))
                next.append(startPageView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor))
                next.append(startPageView.bottomAnchor.constraint(equalTo: addressBar.topAnchor))
                next.append(findBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8))
                floatingZoomOverlay.updateBottomConstraint(to: addressBar.topAnchor, constant: -10)
            } else {
                next.append(addressBar.topAnchor.constraint(equalTo: view.topAnchor))
                next.append(webContainerView.topAnchor.constraint(equalTo: addressBar.bottomAnchor))
                next.append(webContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor))
                next.append(startPageView.topAnchor.constraint(equalTo: addressBar.bottomAnchor))
                next.append(startPageView.bottomAnchor.constraint(equalTo: view.bottomAnchor))
                next.append(findBar.topAnchor.constraint(equalTo: addressBar.bottomAnchor, constant: 8))
                floatingZoomOverlay.updateBottomConstraint(to: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
            }
        }

        dynamicLayoutConstraints = next
        NSLayoutConstraint.activate(next)

        let syncLayout = {
            self.view.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction], animations: syncLayout)
        } else {
            syncLayout()
        }
    }

    func reconcileAppModePresentation(animated: Bool) {
        let tab = currentTab
        let isStart = (tab?.isStartPage ?? true) || !startPageView.isHidden
        let isStandby = !dehydratedStandbyView.isHidden
        let isError = !errorOverlay.isHidden
        let tempRevealed = tab.map { appModeTemporarilyRevealedTabIds.contains($0.id) } ?? false
        let liveURL: String? = isStart ? nil : (currentWebView?.url?.absoluteString ?? tab?.urlString)
        let host = JBURLHelper.hostKey(liveURL)
        lastAppModeReconciledHost = host

        let nextAppMode = BrowserConfig.shouldUseAppMode(
            forURL: liveURL,
            spaceId: config.activeSpaceId,
            isStartPage: isStart,
            isStandbyCard: isStandby,
            isErrorOverlay: isError,
            tempChromeRevealed: tempRevealed,
            config: config
        )

        webScrollPanObserver?.isEnabled = config.autoMinimizeBarOnScroll && !nextAppMode

        if nextAppMode != isAppModeActive {
            isAppModeActive = nextAppMode
            let isIncog = (config.activeSpaceId == SpaceProfile.incognitoID) || (currentTab?.isIncognitoSpace == true)
            JBLogVerbose(
                "APPMODE",
                "active=\(nextAppMode) space=\(config.activeSpaceId) host=\(logSafeHostLiteral(host, isIncognito: isIncog, emptyFallback: "")) start=\(isStart) standby=\(isStandby) err=\(isError) temp=\(tempRevealed)"
            )
            rebuildDynamicViewportConstraints(animated: animated)
        }

        updateAppModeFloatingButtonAppearance(animated: animated)
        let wv = currentWebView
        updateAppModeProgress(isLoading: wv?.isLoading ?? false, progress: wv?.estimatedProgress ?? 0)
    }

    func updateAppModeFloatingButtonAppearance(animated: Bool) {
        let shouldShow = isAppModeActive
            && findBar.isHidden
            && omnibarOverlay.isHidden
            && !isKeyboardVisibleForWebZoom
        let isTranslated = PageTranslationEngine.shared.isTranslated(webView: currentWebView)
        appModeFloatingButton.setShowsTabShortcut(config.isAppModeTabShortcutEnabled)
        let spaceProfile = config.activeSpaceProfile
        appModeFloatingButton.updateTabCount(
            max(1, tabs(in: spaceProfile.id).count),
            isIncognito: spaceProfile.isIncognito
        )
        appModeFloatingButton.updateBadge(
            isTranslated: isTranslated,
            hasActiveDownload: DownloadManager.shared.hasActiveDownloads
        )
        appModeFloatingButton.updatePosition(
            in: view,
            edge: config.effectiveAppModeFabEdge,
            yRatio: config.effectiveAppModeFabYRatio,
            animated: false
        )
        if shouldShow {
            let wasHidden = appModeFloatingButton.isHidden
            appModeFloatingButton.isHidden = false
            let targetAlpha: CGFloat = appModeFloatingButton.isDragging ? 1.0 : appModeFloatingButton.restingAlpha
            if animated && wasHidden {
                appModeFloatingButton.alpha = 0
                UIView.animate(
                    withDuration: 0.18,
                    delay: 0,
                    options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
                ) {
                    self.appModeFloatingButton.alpha = targetAlpha
                }
            } else if !appModeFloatingButton.isDragging {
                appModeFloatingButton.alpha = targetAlpha
            }
        } else {
            guard !appModeFloatingButton.isHidden else { return }
            if animated {
                UIView.animate(
                    withDuration: 0.14,
                    delay: 0,
                    options: [.curveEaseOut, .beginFromCurrentState],
                    animations: {
                        self.appModeFloatingButton.alpha = 0
                    },
                    completion: { [weak self] _ in
                        guard let self = self else { return }
                        if !self.isAppModeActive
                            || !self.findBar.isHidden
                            || !self.omnibarOverlay.isHidden
                            || self.isKeyboardVisibleForWebZoom {
                            self.appModeFloatingButton.isHidden = true
                        }
                    }
                )
            } else {
                appModeFloatingButton.alpha = 0
                appModeFloatingButton.isHidden = true
            }
        }
    }

    private func updateAppModeProgress(isLoading: Bool, progress: Double) {
        if isAppModeActive && isLoading && progress < 0.99 {
            let p = Float(max(0.06, progress))
            appModeProgressView.isHidden = false
            appModeProgressView.setProgress(p, animated: true)
        } else {
            appModeProgressView.isHidden = true
            appModeProgressView.setProgress(0, animated: false)
        }
    }

    func setAddressBarMinimized(_ minimized: Bool, animated: Bool) {
        guard !isAppModeActive else { return }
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
        let syncLayout = {
            self.view.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction], animations: syncLayout)
        } else {
            syncLayout()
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
            JBToastBanner.show(in: self.view, message: "正在导入本机 Safari 书签…", symbol: "safari.fill")
            BookmarkSyncEngine.shared.importSystemSafariBookmarksAsync { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let cnt):
                    JBToastBanner.show(in: self.view, message: "已从 Safari 导入 \(cnt) 条书签", symbol: "safari.fill")
                case .failure(let err):
                    JBToastBanner.show(in: self.view, message: err.localizedDescription, symbol: "exclamationmark.triangle.fill")
                }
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
            self.config.tabs[idx].customTitle = nil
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
        addressBar.onTapDownloads = { [weak self] in
            self?.presentHistoryAndDownloads(initialTab: 1)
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
            self.createNewTab(in: self.config.activeSpaceId, urlString: "", selectImmediately: true)
        }
        addressBar.onQuickNewIncognitoTab = { [weak self] in
            self?.openNewIncognitoTabFromUI(source: "bar_quick_incognito")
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
        addressBar.onTapSiteSettings = { [weak self] in
            self?.presentMoreControlSheet(startAtSiteSettings: true)
        }
        addressBar.onLongPressSiteSettings = { [weak self] in
            self?.presentFloatingZoomPill()
        }
        addressBar.onLongPressMore = { [weak self] in
            self?.presentFloatingZoomPill()
        }
        addressBar.attachContextMenus(delegate: self)
        floatingZoomOverlay.onStep = { [weak self] delta in
            self?.stepCurrentSitePageZoom(delta: delta) ?? 100
        }
        floatingZoomOverlay.onReset = { [weak self] in
            self?.resetCurrentSitePageZoom() ?? 100
        }
        addressBar.onRequestMinimize = { [weak self] in
            self?.isAddressBarManuallyLockedMinimized = true
            self?.setAddressBarMinimized(true, animated: true)
        }
        addressBar.onRequestExpand = { [weak self] in
            self?.isAddressBarManuallyLockedMinimized = false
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
        omnibarOverlay.onVisibilityChanged = { [weak self] _ in
            self?.updateAppModeFloatingButtonAppearance(animated: true)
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
        findBar.onVisibilityChanged = { [weak self] _ in
            self?.updateAppModeFloatingButtonAppearance(animated: true)
        }

        // App Mode Floating Action Button
        appModeFloatingButton.onTapTabSwitcher = { [weak self] in
            self?.presentTabSwitcher()
        }
        appModeFloatingButton.onTapControlCenter = { [weak self] in
            self?.presentMoreControlSheet(startAtSiteSettings: false)
        }
        appModeFloatingButton.onLongPressControlCenter = { [weak self] in
            self?.presentMoreControlSheet(startAtSiteSettings: false)
        }
        appModeFloatingButton.onDidReposition = { [weak self] edge, yRatio in
            guard let self = self else { return }
            self.config.appModeFabEdge = edge
            self.config.appModeFabYRatio = yRatio
            self.config.save()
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

    private func stageLocalFileForPreviewIfNeeded(_ incomingURL: URL) -> URL? {
        guard incomingURL.isFileURL else { return incomingURL }
        let ext = incomingURL.pathExtension.lowercased()
        guard ext == "html" || ext == "htm" || ext == "xhtml" else {
            JBLog("PREVIEW", "Blocked non-HTML local file preview: .\(ext)")
            return nil
        }
        let fm = FileManager.default
        let stdPath = incomingURL.standardizedFileURL.path
        let previewRootURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("HTMLPreview", isDirectory: true)
        let previewPrefix = previewRootURL.standardizedFileURL.path + "/"

        // Only reuse directly when already isolated inside its own HTMLPreview/<UUID>/ directory
        if stdPath.hasPrefix(previewPrefix),
           fm.fileExists(atPath: stdPath) {
            return incomingURL
        }

        let didAccess = incomingURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                incomingURL.stopAccessingSecurityScopedResource()
            }
        }

        let targetDir = previewRootURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            let rawName = incomingURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let fileName = rawName.isEmpty ? "preview.html" : rawName
            let destURL = targetDir.appendingPathComponent(fileName)
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            do {
                try fm.copyItem(at: incomingURL, to: destURL)
            } catch {
                let data = try Data(contentsOf: incomingURL)
                try data.write(to: destURL, options: .atomic)
            }
            return destURL
        } catch {
            JBLog("PREVIEW", "Failed staging local HTML file: \(error.localizedDescription)")
            return nil
        }
    }

    private func pruneStaleHTMLPreviewDirs() {
        let previewRootURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("HTMLPreview", isDirectory: true)
        let previewPrefix = previewRootURL.standardizedFileURL.path + "/"
        var activePreviewDirs: Set<String> = []
        for tab in config.tabs {
            if let u = URL(string: tab.urlString), u.isFileURL {
                let parentPath = u.standardizedFileURL.deletingLastPathComponent().path
                if parentPath.hasPrefix(previewPrefix) {
                    activePreviewDirs.insert(parentPath)
                }
            }
        }
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let subdirs = try? fm.contentsOfDirectory(
                at: previewRootURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            let cutoff = Date().addingTimeInterval(-86_400)
            for dirURL in subdirs {
                let stdDir = dirURL.standardizedFileURL.path
                if activePreviewDirs.contains(stdDir) { continue }
                let modDate = (try? dirURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                if modDate < cutoff {
                    try? fm.removeItem(at: dirURL)
                }
            }
        }
    }

    func previewLocalHTMLFile(_ fileURL: URL) {
        guard let staged = stageLocalFileForPreviewIfNeeded(fileURL) else {
            JBToastBanner.show(in: view, message: "无法读取本地 HTML 文件", symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
            return
        }
        if config.activeSpaceProfile.isIncognito {
            switchSpace(to: SpaceProfile.standardID)
        } else if activeTabSwitcherSheet?.activeSpaceId == SpaceProfile.incognitoID {
            activeTabSwitcherSheet?.forceSwitchToSpace(SpaceProfile.standardID)
            PrivacyLockManager.shared.didLeaveIncognitoSpace()
        }
        createNewTab(in: config.activeSpaceId, urlString: staged.absoluteString, selectImmediately: true)
    }

    private func handleIncomingExternalURL(_ incomingURL: URL) {
        if UserscriptManager.isUserscriptURL(incomingURL) {
            promptAndInstallUserscript(from: incomingURL)
            return
        }
        guard var resolved = JBURLHelper.resolveIncomingExternalURL(
            incomingURL,
            engine: config.searchEngine,
            customTemplate: config.customSearchTemplate
        ) else {
            return
        }
        if resolved.isFileURL {
            guard let staged = stageLocalFileForPreviewIfNeeded(resolved) else {
                JBToastBanner.show(in: view, message: "无法读取本地 HTML 文件", symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
                return
            }
            resolved = staged
        }
        if config.activeSpaceProfile.isIncognito {
            switchSpace(to: SpaceProfile.standardID)
        } else if activeTabSwitcherSheet?.activeSpaceId == SpaceProfile.incognitoID {
            activeTabSwitcherSheet?.forceSwitchToSpace(SpaceProfile.standardID)
            PrivacyLockManager.shared.didLeaveIncognitoSpace()
        }
        dismissPresentedIfNeeded { [weak self] in
            guard let self = self else { return }
            let targetSpaceId = self.config.activeSpaceProfile.isIncognito
                ? SpaceProfile.standardID
                : self.config.activeSpaceId
            // Reuse current tab if it is an empty StartPage; otherwise open a fresh foreground tab in active space
            if let cur = self.currentTab, cur.isStartPage {
                self.navigateCurrentTab(toURL: resolved)
            } else {
                self.createNewTab(in: targetSpaceId, urlString: resolved.absoluteString, selectImmediately: true)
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

    // MARK: - Incognito Privacy Lock & Shield Coordination

    private func configurePrivacyLockManager() {
        let mgr = PrivacyLockManager.shared
        mgr.hostWindowProvider = { [weak self] in
            self?.view.window
        }
        mgr.isIncognitoLockEnabledProvider = { [weak self] in
            self?.config.isIncognitoLockEnabled ?? false
        }
        mgr.shieldScopeProvider = { [weak self] in
            PrivacyShieldScope(rawValue: self?.config.effectiveBackgroundPrivacyShieldMode.rawValue ?? "incognito_only") ?? .incognitoOnly
        }
        mgr.isViewingIncognitoProvider = { [weak self] in
            self?.isViewingIncognitoSpaceNow() ?? false
        }
        mgr.onUnlockedInPlace = { [weak self] in
            self?.restoreBgTerminatedActiveTabIfNeeded()
        }
        mgr.onRequestFallbackToStandardSpace = { [weak self] in
            self?.fallbackFromLockedIncognitoToStandardSpace()
        }
    }

    func isViewingIncognitoSpaceNow() -> Bool {
        config.activeSpaceProfile.isIncognito || activeTabSwitcherSheet?.activeSpaceId == SpaceProfile.incognitoID
    }

    func shouldMaskIncognitoThumbnails() -> Bool {
        config.isIncognitoThumbnailPrivacyEnabled
    }

    func runAfterIncognitoUnlock(source: String, action: @escaping () -> Void) {
        PrivacyLockManager.shared.requestIncognitoAccess(reason: source) { granted in
            guard granted else { return }
            action()
        }
    }

    func openNewIncognitoTabFromUI(urlString: String = "", source: String) {
        runAfterIncognitoUnlock(source: source) { [weak self] in
            self?.createNewTab(in: SpaceProfile.incognitoID, urlString: urlString, selectImmediately: true)
        }
    }

    func fallbackFromLockedIncognitoToStandardSpace() {
        if config.activeSpaceProfile.isIncognito {
            switchSpace(to: SpaceProfile.standardID, keepHibernatedStandby: true)
        }
        activeTabSwitcherSheet?.forceSwitchToSpace(SpaceProfile.standardID)
        PrivacyLockManager.shared.didLeaveIncognitoSpace()
    }

    // MARK: - Multi-Space & Tab State Management

    private func tabs(in spaceId: String) -> [TabItem] {
        config.tabs.filter { $0.spaceId == spaceId }
    }

    var currentTabIndex: Int? {
        guard let selId = config.selectedTabIdsBySpace[config.activeSpaceId] else { return nil }
        return config.tabs.firstIndex { $0.id == selId && $0.spaceId == config.activeSpaceId }
    }

    var currentTab: TabItem? {
        guard let idx = currentTabIndex else { return nil }
        return config.tabs[idx]
    }

    var currentWebView: WKWebView? {
        guard let tab = currentTab else { return nil }
        return webViews[tab.id]
    }

    private func ensureValidSelection(in spaceId: String) {
        let resolvedId = config.resolvedSpace(for: spaceId).id
        let existing = tabs(in: resolvedId)
        if existing.isEmpty {
            let fresh = TabItem(spaceId: resolvedId, title: "起始页", urlString: "")
            config.tabs.append(fresh)
            config.selectedTabIdsBySpace[resolvedId] = fresh.id
            config.save()
            return
        }
        let sel = config.selectedTabIdsBySpace[resolvedId]
        if sel == nil || !existing.contains(where: { $0.id == sel }) {
            config.selectedTabIdsBySpace[resolvedId] = existing.last?.id
            config.save()
        }
    }

    func dehydrateLeavingSpaceNonLockedTabs(leavingSpaceId: String, targetSpaceId: String) {
        guard leavingSpaceId != targetSpaceId else { return }

        let activeId = currentTab?.id
        // Capture leaving space's visible tab scroll ratio & snapshot while still in view hierarchy
        if let cur = currentTab,
           cur.spaceId == leavingSpaceId,
           let wv = webViews[cur.id] {
            captureCurrentTabScrollRatio()
            if !cur.isStartPage,
               !(cur.isIncognitoSpace && config.isIncognitoThumbnailPrivacyEnabled),
               wv.window != nil,
               wv.bounds.width > 20,
               wv.bounds.height > 20,
               UIApplication.shared.applicationState == .active {
                let contentKey = snapshotContentKey(forTabId: cur.id, webView: wv)
                if !TabSnapshotStore.shared.hasFreshSnapshot(
                    forTabId: cur.id,
                    isIncognito: cur.isIncognitoSpace,
                    contentKey: contentKey,
                    maxAge: 2.5
                ) {
                    if let snap = TabSnapshotStore.captureDownsampledImage(from: wv) {
                        TabSnapshotStore.shared.store(
                            image: snap,
                            forTabId: cur.id,
                            isIncognito: cur.isIncognitoSpace,
                            contentKey: contentKey
                        )
                    } else if cur.keepAliveLocked {
                        captureSnapshotForTab(id: cur.id)
                    }
                }
            }
        }

        var dehydrated = 0
        var skippedLocked = 0
        var victimPIDs: [NSNumber] = []

        for idx in config.tabs.indices {
            guard config.tabs[idx].spaceId == leavingSpaceId else { continue }
            let tab = config.tabs[idx]
            guard !tab.isStartPage, let wv = webViews[tab.id] else { continue }

            // Hard guard: keepAliveLocked tabs are NEVER dehydrated or killed (zero XPC / JS / BFCache trim)
            if tab.keepAliveLocked {
                skippedLocked += 1
                continue
            }

            if tab.id == activeId {
                cancelPendingPostLoadHeavyTrim()
            }
            if !downloadOnlyTabIds.contains(tab.id) {
                let liveURL = JBURLHelper.sanitizePersistedURL(wv.url?.absoluteString)
                if !liveURL.isEmpty {
                    config.tabs[idx].urlString = liveURL
                }
                if let liveTitle = wv.title?.trimmingCharacters(in: .whitespacesAndNewlines), !liveTitle.isEmpty {
                    config.tabs[idx].title = liveTitle
                }
            }
            config.tabs[idx].scrollYRatio = captureScrollRatio(for: wv)
            config.tabs[idx].isHibernated = true
            let victims = destroyWebViewCollectingVictims(forTabId: tab.id, flushPool: false)
            victimPIDs.append(contentsOf: victims)
            dehydrated += 1
        }

        if !victimPIDs.isEmpty {
            reapVictimPIDsAsync(victimPIDs)
        }

        var releasedStore = false
        let leavingProfile = config.resolvedSpace(for: leavingSpaceId)
        if leavingProfile.isCustom {
            let hasRemainingLiveWV = config.tabs.contains { $0.spaceId == leavingSpaceId && webViews[$0.id] != nil }
            if !hasRemainingLiveWV, let store = isolatedDataStores.removeValue(forKey: leavingSpaceId) {
                if store.isPersistent {
                    JBBridgeFlushWebsiteDataStoreCookies(store)
                }
                let storeKey = ObjectIdentifier(store)
                warmedStoreNetPIDs.removeValue(forKey: storeKey)
                storesKnownWithCookies.remove(storeKey)
                releasedStore = true
            }
        }

        JBLog(
            "SPACE",
            "Switch \(leavingSpaceId) -> \(targetSpaceId) dehydrated=\(dehydrated) skippedLocked=\(skippedLocked) victims=\(victimPIDs.count) releasedStore=\(releasedStore)"
        )
    }

    func switchSpace(
        to targetSpaceId: String,
        autoSelectTabId: String? = nil,
        keepHibernatedStandby: Bool = true
    ) {
        JBToastBanner.dismissActive(in: view, animated: false)
        cancelAllPendingAppLinkPrompts()
        let resolvedTarget = config.resolvedSpace(for: targetSpaceId).id
        let leavingSpaceId = config.activeSpaceId
        if leavingSpaceId != resolvedTarget {
            dehydrateLeavingSpaceNonLockedTabs(leavingSpaceId: leavingSpaceId, targetSpaceId: resolvedTarget)
        } else {
            captureCurrentTabScrollRatio()
        }
        config.activeSpaceId = resolvedTarget
        if let tabId = autoSelectTabId,
           config.tabs.contains(where: { $0.id == tabId && $0.spaceId == resolvedTarget }) {
            config.selectedTabIdsBySpace[resolvedTarget] = tabId
        }
        ensureValidSelection(in: resolvedTarget)
        config.save()
        renderActiveTab(keepHibernatedStandby: keepHibernatedStandby)
        if leavingSpaceId == SpaceProfile.incognitoID && resolvedTarget != SpaceProfile.incognitoID {
            PrivacyLockManager.shared.didLeaveIncognitoSpace()
        }
    }

    @discardableResult
    func createNewTab(in spaceId: String, urlString: String, selectImmediately: Bool) -> TabItem {
        let targetSpaceId = config.resolvedSpace(for: spaceId).id
        let clean = JBURLHelper.sanitizePersistedURL(urlString)
        let item = TabItem(
            spaceId: targetSpaceId,
            title: clean.isEmpty ? "起始页" : JBURLHelper.displayDomain(clean),
            urlString: clean
        )
        config.tabs.append(item)
        if selectImmediately {
            if config.activeSpaceId != targetSpaceId {
                switchSpace(to: targetSpaceId, autoSelectTabId: item.id, keepHibernatedStandby: false)
            } else {
                captureCurrentTabScrollRatio()
                config.selectedTabIdsBySpace[targetSpaceId] = item.id
                config.save()
                renderActiveTab()
            }
        } else {
            config.save()
            refreshAddressBarState()
        }
        return item
    }

    func isIncognitoTab(id: String?) -> Bool {
        guard let id = id else { return false }
        return config.tabs.first(where: { $0.id == id })?.isIncognitoSpace == true
    }

    func isIncognitoWebView(_ wv: WKWebView?) -> Bool {
        guard let wv = wv else { return false }
        if !wv.configuration.websiteDataStore.isPersistent {
            return true
        }
        if let tid = webViews.first(where: { $0.value === wv })?.key {
            return isIncognitoTab(id: tid)
        }
        return false
    }

    func logSafeHostLiteral(_ host: String, isIncognito: Bool, emptyFallback: String = "-") -> String {
        if isIncognito { return "<incognito>" }
        return host.isEmpty ? emptyFallback : host
    }

    func logSafeHostFromURL(_ urlString: String?, isIncognito: Bool, emptyFallback: String = "-") -> String {
        if isIncognito { return "<incognito>" }
        let h = JBURLHelper.hostKey(urlString)
        return h.isEmpty ? emptyFallback : h
    }

    func logSafeURL(_ url: URL?, isIncognito: Bool) -> String {
        if isIncognito { return "<incognito>" }
        return JBLogger.maskURL(url)
    }

    func logSafeTitle(_ title: String, isIncognito: Bool) -> String {
        return isIncognito ? "<incognito>" : title
    }

    private func purgeDeadTabTracking(forTabId id: String) {
        downloadOnlyTabIds.remove(id)
        appModeTemporarilyRevealedTabIds.remove(id)
        pendingRotationReconcileTabIds.remove(id)
        tabOffscreenSinceByTabId.removeValue(forKey: id)
        offscreenBFCacheTrimmedTabIds.remove(id)
        fgTransientRetryEpochByTabId.removeValue(forKey: id)
        pendingColdCookieReplayByTabId.removeValue(forKey: id)
        coldCookieReplayedNetPIDByTabId.removeValue(forKey: id)
        pendingScrollRestoreRatio.removeValue(forKey: id)
        recentCrashByTabId.removeValue(forKey: id)
        crashedReloadOnceSet.remove(id)
        if bgTerminatedActiveTabId == id {
            bgTerminatedActiveTabId = nil
        }
        cleanupUniversalLinkTracking(forTabId: id)
        cancelPendingSnapshotCapture(forTabId: id)
        tabLoadGeneration.removeValue(forKey: id)
    }

    func cancelPendingSnapshotCapture(forTabId id: String) {
        pendingSnapshotWorkItemByTabId.removeValue(forKey: id)?.cancel()
    }

    func cancelAllPendingSnapshotCaptures() {
        let items = pendingSnapshotWorkItemByTabId.values
        pendingSnapshotWorkItemByTabId.removeAll()
        for item in items {
            item.cancel()
        }
    }

    func snapshotContentKey(forTabId id: String, webView: WKWebView) -> String {
        let rawURL = webView.url?.absoluteString
        let urlStr = (rawURL?.isEmpty == false)
            ? (rawURL ?? "")
            : (config.tabs.first(where: { $0.id == id })?.urlString ?? "")
        let scrollBucket = Int((captureScrollRatio(for: webView) * 20.0).rounded())
        return "\(urlStr)#s\(scrollBucket)"
    }

    func closeTab(id: String) {
        guard let idx = config.tabs.firstIndex(where: { $0.id == id }) else { return }
        if id == currentTab?.id {
            cancelPendingPostLoadHeavyTrim()
            resetKeyboardZoomTracking()
            resetRotationZoomTracking()
        }
        let removed = config.tabs.remove(at: idx)
        let openerId = popupOpenerTabIds.removeValue(forKey: id)
        popupOpenerTabIds = popupOpenerTabIds.filter { $0.value != id }
        TabSnapshotStore.shared.remove(forTabId: id)
        destroyWebView(forTabId: id, reapProcess: true, flushPool: false)
        purgeDeadTabTracking(forTabId: id)
        downloadOriginTabIds = downloadOriginTabIds.filter { $0.value != id }

        let remaining = tabs(in: removed.spaceId)
        if remaining.isEmpty {
            let replacement = TabItem(spaceId: removed.spaceId, title: "起始页", urlString: "")
            config.tabs.append(replacement)
            config.selectedTabIdsBySpace[removed.spaceId] = replacement.id
        } else if config.selectedTabIdsBySpace[removed.spaceId] == id {
            if let openerId = openerId, remaining.contains(where: { $0.id == openerId }) {
                config.selectedTabIdsBySpace[removed.spaceId] = openerId
            } else {
                config.selectedTabIdsBySpace[removed.spaceId] = remaining.last?.id
            }
        }
        config.save()
        renderActiveTab(keepHibernatedStandby: true)
    }

    func cancelPendingAppLinkPrompt(forTabId tid: String) {
        if let cancel = pendingAppLinkPromptCancelByTabId.removeValue(forKey: tid) {
            cancel()
        }
    }

    func cancelAllPendingAppLinkPrompts() {
        let pending = pendingAppLinkPromptCancelByTabId
        pendingAppLinkPromptCancelByTabId.removeAll()
        for (_, cancel) in pending {
            cancel()
        }
        if let sheet = presentedAppLinkSheet {
            presentedAppLinkSheet = nil
            if sheet.presentingViewController != nil {
                sheet.dismiss(animated: false, completion: nil)
            }
        }
    }

    func cleanupUniversalLinkTracking(forTabId tid: String) {
        cancelPendingAppLinkPrompt(forTabId: tid)
        programmaticLoadGenByTabId.removeValue(forKey: tid)
        recentUserLinkClickByTabId.removeValue(forKey: tid)
        tabWebStayScopeDomainByTabId.removeValue(forKey: tid)
        suppressAutoCustomSchemeUntilByTabId.removeValue(forKey: tid)
        oneShotSkipAppLinkURLByTabId.removeValue(forKey: tid)
    }

    func universalLinkScopeDomain(forHost host: String) -> String {
        SiteDataCleanupScope.resolve(forHost: host)?.scopeDomain
            ?? host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func setSiteUniversalLinkPolicy(host: String, overrideValue: SiteUniversalLinkOverride) {
        guard !host.isEmpty else { return }
        let isIncog = (currentTab?.isIncognitoSpace == true)
        guard UniversalLinkPolicyEngine.canPersistSiteOverride(isIncognito: isIncog) else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.universalLinkPolicy = overrideValue.storageRawValue
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        refreshAddressBarState()
        let msg: String
        let sym: String
        let tint: UIColor
        switch overrideValue {
        case .inherit:
            msg = "\(host) 跳转 App 策略已恢复跟随全局"
            sym = "arrow.uturn.backward"
            tint = .secondaryLabel
        case .ask:
            msg = "\(host) 已设为跳转 App 前每次询问"
            sym = "arrow.up.forward.app"
            tint = .systemIndigo
        case .web:
            msg = "已设为 \(host) 始终网页打开"
            sym = "globe"
            tint = .systemGreen
        case .app:
            msg = "已设为 \(host) 始终打开 App"
            sym = "checkmark.circle.fill"
            tint = .systemOrange
        }
        JBToastBanner.show(in: view, message: msg, symbol: sym, tint: tint)
    }

    private func handleAddressSwipeStep(_ step: Int) {
        let list = tabs(in: config.activeSpaceId)
        guard let cur = currentTab,
              let pos = list.firstIndex(where: { $0.id == cur.id }) else { return }
        let targetPos = pos + step
        if targetPos >= 0 && targetPos < list.count {
            captureCurrentTabScrollRatio()
            config.selectedTabIdsBySpace[config.activeSpaceId] = list[targetPos].id
            config.save()
            renderActiveTab()
            JBToastBanner.show(
                in: view,
                message: "切换至 (\(targetPos + 1)/\(list.count))：\(list[targetPos].displayTitle)",
                symbol: "rectangle.on.rectangle"
            )
        } else if step > 0 && pos == list.count - 1 {
            // Left swipe on rightmost tab -> quick create new tab!
            createNewTab(in: config.activeSpaceId, urlString: "", selectImmediately: true)
            JBToastBanner.show(in: view, message: "已快速新建标签页", symbol: "plus.circle.fill")
        }
    }

    // MARK: - DataStore Resolution & WebView Factory

    func dataStore(for spaceId: String) -> WKWebsiteDataStore {
        let profile = config.resolvedSpace(for: spaceId)
        switch profile.kind {
        case .standard:
            return standardDataStore
        case .incognito:
            if let existing = incognitoDataStore {
                return existing
            }
            let ds = WKWebsiteDataStore.nonPersistent()
            incognitoDataStore = ds
            return ds
        case .custom:
            if let ds = isolatedDataStores[profile.id] {
                return ds
            }
            let uuid = profile.isolatedUUIDString ?? ""
            var tier: Int = 0
            let created = JBBridgeCreateIsolatedDataStore(
                uuid,
                JBStoragePaths.isolatedStoresFallbackDir,
                &tier
            )
            isolatedDataStores[profile.id] = created
            JBLog("SPACE", "Created isolated store space=\(profile.id) uuid=\(uuid) tier=\(tier)")
            return created
        }
    }

    func flushPersistentDataStoreCookies() {
        if standardDataStoreInstantiated, let std = _standardDataStore {
            JBBridgeFlushWebsiteDataStoreCookies(std)
        }
        for store in isolatedDataStores.values where store.isPersistent {
            JBBridgeFlushWebsiteDataStoreCookies(store)
        }
    }

    func persistentSpaceId(for store: WKWebsiteDataStore) -> String? {
        guard store.isPersistent else { return nil }
        if standardDataStoreInstantiated, let std = _standardDataStore, store === std {
            return SpaceProfile.standardID
        }
        for (spaceId, ds) in isolatedDataStores where ds === store {
            return spaceId
        }
        return nil
    }

    func effectiveCookieCount(in cookies: [HTTPCookie]) -> Int {
        var count = 0
        for c in cookies {
            if c.name == "__jb_probe" && c.domain.hasSuffix("jb-warmup.invalid") {
                continue
            }
            count += 1
        }
        return count
    }

    func isStoreKnownToHaveCookies(_ store: WKWebsiteDataStore) -> Bool {
        guard store.isPersistent else { return false }
        if storesKnownWithCookies.contains(ObjectIdentifier(store)) {
            return true
        }
        if let raw = persistentSpaceId(for: store) {
            return persistedSpacesWithCookies.contains(raw)
        }
        return false
    }

    func markStoreKnownToHaveCookies(_ store: WKWebsiteDataStore) {
        guard store.isPersistent else { return }
        storesKnownWithCookies.insert(ObjectIdentifier(store))
        if let raw = persistentSpaceId(for: store),
           persistedSpacesWithCookies.insert(raw).inserted {
            UserDefaults.standard.set(
                Array(persistedSpacesWithCookies).sorted(),
                forKey: BrowserViewController.spacesKnownWithCookiesKey
            )
        }
    }

    func clearStoreKnownCookieState(for spaceId: String, store: WKWebsiteDataStore?) {
        if let store = store {
            let key = ObjectIdentifier(store)
            warmedStoreNetPIDs.removeValue(forKey: key)
            storesKnownWithCookies.remove(key)
        }
        if persistedSpacesWithCookies.remove(spaceId) != nil {
            UserDefaults.standard.set(
                Array(persistedSpacesWithCookies).sorted(),
                forKey: BrowserViewController.spacesKnownWithCookiesKey
            )
        }
    }

    private func makeWarmupProbeCookie() -> HTTPCookie? {
        return HTTPCookie(properties: [
            .domain: "jb-warmup.invalid",
            .path: "/",
            .name: "__jb_probe",
            .value: "1",
            .secure: "TRUE",
            .expires: Date(timeIntervalSinceNow: 60)
        ])
    }

    func prewarmPersistentDataStoreCookies() {
        var stores: [WKWebsiteDataStore] = []
        if standardDataStoreInstantiated, let std = _standardDataStore {
            stores.append(std)
        }
        for ds in isolatedDataStores.values where ds.isPersistent {
            if !stores.contains(where: { $0 === ds }) {
                stores.append(ds)
            }
        }
        let activeProfile = config.activeSpaceProfile
        if !activeProfile.isIncognito {
            let activeStore = dataStore(for: activeProfile.id)
            if activeStore.isPersistent && !stores.contains(where: { $0 === activeStore }) {
                stores.append(activeStore)
            }
        }
        var ranCount = 0
        var skippedCount = 0
        for store in stores where store.isPersistent {
            let liveNetPIDs = webViews.values
                .filter { $0.configuration.websiteDataStore === store }
                .map { Int32(JBBridgeWebViewNetworkingPID($0)) }
            let storeKey = ObjectIdentifier(store)
            let warmedPID = warmedStoreNetPIDs[storeKey].map { Int32($0) }
            if JBCookiePrewarmGate.shouldSkipPrewarm(
                isPersistent: store.isPersistent,
                liveNetPIDs: liveNetPIDs,
                warmedNetPID: warmedPID
            ) {
                skippedCount += 1
                continue
            }
            ranCount += 1
            store.fetchDataRecords(ofTypes: [WKWebsiteDataTypeCookies]) { [weak self] _ in
                store.httpCookieStore.getAllCookies { cookies in
                    DispatchQueue.main.async {
                        guard let self = self, self.effectiveCookieCount(in: cookies) > 0 else { return }
                        self.markStoreKnownToHaveCookies(store)
                        let postLiveNetPIDs = self.webViews.values
                            .filter { $0.configuration.websiteDataStore === store }
                            .map { JBBridgeWebViewNetworkingPID($0) }
                        if let firstPID = postLiveNetPIDs.first,
                           firstPID > 0,
                           postLiveNetPIDs.allSatisfy({ $0 == firstPID }) {
                            self.warmedStoreNetPIDs[storeKey] = firstPID
                        }
                    }
                }
            }
        }
        JBLogVerbose("COOKIE", "Prewarm ran=\(ranCount) skipped=\(skippedCount)")
    }

    private func retryPendingPurgeSpacesAndPruneFallbackOrphans() {
        let activeUUIDs = Set(
            config.effectiveSpaces.compactMap { SpaceProfile.normalizedValidUUIDString($0.isolatedUUIDString) }
        )

        if let pending = config.pendingPurgeSpaceUUIDs, !pending.isEmpty {
            var removedStale = false
            for raw in pending {
                guard let uuid = SpaceProfile.normalizedValidUUIDString(raw), !activeUUIDs.contains(uuid) else {
                    config.removePendingPurgeUUID(raw)
                    removedStale = true
                    continue
                }
                JBBridgePurgeIsolatedDataStore(uuid, JBStoragePaths.isolatedStoresFallbackDir) { [weak self] succeeded, detail in
                    let detailStr = detail ?? "-"
                    JBLog("SPACE", "Retry purge isolated store uuid=\(uuid) ok=\(succeeded) detail=\(detailStr)")
                    guard let self = self else { return }
                    if succeeded {
                        self.config.removePendingPurgeUUID(uuid)
                        self.config.save()
                    }
                }
            }
            if removedStale {
                config.save()
            }
        }

        // Only scan App-owned Tier 3 fallback dir; never touch system WebKit data directories
        let fallbackDir = JBStoragePaths.isolatedStoresFallbackDir
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let entries = try? fm.contentsOfDirectory(atPath: fallbackDir) else { return }
            var removedCount = 0
            for name in entries {
                guard let normUUID = SpaceProfile.normalizedValidUUIDString(name),
                      !activeUUIDs.contains(normUUID) else {
                    continue
                }
                let fullPath = (fallbackDir as NSString).appendingPathComponent(name)
                if (try? fm.removeItem(atPath: fullPath)) != nil {
                    removedCount += 1
                }
            }
            if removedCount > 0 {
                JBLog("SPACE", "Pruned orphan Tier3 fallback store dirs count=\(removedCount)")
            }
        }
    }

    private func attachWebViewIfNeeded(_ wv: WKWebView) {
        if wv.superview !== webContainerView {
            wv.removeFromSuperview()
            if webContainerView.bounds.width > 0 && webContainerView.bounds.height > 0 {
                wv.frame = webContainerView.bounds
            }
            wv.translatesAutoresizingMaskIntoConstraints = false
            webContainerView.addSubview(wv)
            NSLayoutConstraint.activate([
                wv.topAnchor.constraint(equalTo: webContainerView.topAnchor),
                wv.leadingAnchor.constraint(equalTo: webContainerView.leadingAnchor),
                wv.trailingAnchor.constraint(equalTo: webContainerView.trailingAnchor),
                wv.bottomAnchor.constraint(equalTo: webContainerView.bottomAnchor)
            ])
            webContainerView.layoutIfNeeded()
        }
        ensurePinchZoomTracking(for: wv)
    }

    private static var didLogUnlockedWebKitFeatures = false

    func buildWebView(for tab: TabItem, inheritedConfiguration: WKWebViewConfiguration? = nil) -> WKWebView {
        let wkConfig = inheritedConfiguration ?? WKWebViewConfiguration()
        if inheritedConfiguration == nil {
            wkConfig.websiteDataStore = dataStore(for: tab.spaceId)
            JBBridgeAttachSharedBFCacheProcessPool(wkConfig)
            let osVer = ProcessInfo.processInfo.operatingSystemVersion
            wkConfig.applicationNameForUserAgent = "Version/\(osVer.majorVersion).\(osVer.minorVersion) Mobile/15E148 Safari/604.1"
        }
        wkConfig.allowsInlineMediaPlayback = true
        wkConfig.mediaTypesRequiringUserActionForPlayback = [.audio]
        wkConfig.preferences.javaScriptCanOpenWindowsAutomatically = true
        wkConfig.defaultWebpagePreferences.allowsContentJavaScript = true
        JBBridgeConfigureBFCachePreferences(wkConfig.preferences)

        let enforceLockdown = shouldEnforceLockdown(forURL: tab.urlString)
        JBBridgeApplyWebpageLockdownPreference(wkConfig.defaultWebpagePreferences, enforceLockdown)

        if config.unlockExperimentalWebKit && !enforceLockdown {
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
        JBBridgeConfigureWebViewModernExtras(wv, config.effectiveLogLevel == .verbose)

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
        let obsProgress = wv.observe(\.estimatedProgress, options: [.new]) { [weak self, weak wv] _, _ in
            guard let self = self, let wv = wv, wv === self.currentWebView else { return }
            self.addressBar.updateProgress(isLoading: wv.isLoading, progress: wv.estimatedProgress)
            self.updateAppModeProgress(isLoading: wv.isLoading, progress: wv.estimatedProgress)
        }
        let obsLoading = wv.observe(\.isLoading, options: [.new]) { [weak self, weak wv] _, _ in
            guard let self = self, let wv = wv, wv === self.currentWebView else { return }
            self.refreshAddressBarState()
        }
        kvoTokens[tab.id] = [obsTitle, obsURL, obsProgress, obsLoading]
        webViews[tab.id] = wv
        ensurePinchZoomTracking(for: wv)
        return wv
    }

    func injectConfiguredScriptsAndRules(into ucc: WKUserContentController, forURL urlString: String?) {
        let diagnosticEnabled = (config.effectiveLogLevel == .verbose)
        let host = JBURLHelper.hostKey(urlString)
        let compatDisabledForSite = (!host.isEmpty && (config.siteOverrides[host]?.webCompatDisabled == true))
        let effectiveWebCompatEnabled = config.webCompatEnabled && !compatDisabledForSite
        let userscriptsGlobalEnabled = config.userscriptsEnabled
        let userscriptsScriptsRevision = UserscriptManager.shared.scriptsRevision
        let userscriptsKVRevision = UserscriptManager.shared.kvRevision
        let effectiveDomPurifierActive = DOMPurifier.isPurifierActive(
            forURL: urlString,
            globalEnabled: config.domPurifierEnabled,
            siteOverrides: config.siteOverrides
        )
        let cachedRuleList = DOMPurifier.shared.cachedRuleList
        let domPurifierRuleListRevision: UInt64 = (cachedRuleList != nil) ? DOMPurifier.shared.ruleListRevision : 0

        let nextSignature = JBWebCompatInjectionSignature(
            diagnosticEnabled: diagnosticEnabled,
            effectiveWebCompatEnabled: effectiveWebCompatEnabled,
            userscriptsGlobalEnabled: userscriptsGlobalEnabled,
            userscriptsScriptsRevision: userscriptsScriptsRevision,
            userscriptsKVRevision: userscriptsKVRevision,
            effectiveDomPurifierActive: effectiveDomPurifierActive,
            domPurifierRuleListRevision: domPurifierRuleListRevision
        )
        let previousSignature = appliedInjectionSignatureByUCC.object(forKey: ucc)?.signature
        let decision = JBWebCompatInjectionGate.evaluate(
            previous: previousSignature,
            next: nextSignature,
            hasExistingUserScripts: !ucc.userScripts.isEmpty
        )
        switch decision {
        case .skip:
            webCompatInjectSkipCount += 1
            JBLogVerbose(
                "COMPAT",
                "ucc_inject action=skip hits=\(webCompatInjectSkipCount) misses=\(webCompatInjectApplyCount)"
            )
            return
        case .apply(let reason):
            ucc.removeAllUserScripts()
            ucc.removeAllContentRuleLists()

            if diagnosticEnabled {
                ucc.addUserScript(WebCompatEngine.makeDiagnosticUserScript())
            }

            if effectiveWebCompatEnabled {
                ucc.addUserScript(WebCompatEngine.makeCompatUserScript())
                ucc.addUserScript(WebCompatEngine.makeCSSCompatUserScript())
                ucc.addUserScript(WebCompatEngine.makeInputContrastFixUserScript())
            }
            ucc.addUserScript(WebCompatEngine.makeInteractionHelperUserScript())

            for us in UserscriptManager.shared.buildUserScripts(globalEnabled: userscriptsGlobalEnabled) {
                ucc.addUserScript(us)
            }

            if let ruleList = cachedRuleList, effectiveDomPurifierActive {
                ucc.add(ruleList)
            }

            appliedInjectionSignatureByUCC.setObject(JBInjectionSignatureBox(nextSignature), forKey: ucc)
            webCompatInjectApplyCount += 1
            JBLogVerbose(
                "COMPAT",
                "ucc_inject action=apply reason=\(reason) hits=\(webCompatInjectSkipCount) misses=\(webCompatInjectApplyCount)"
            )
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

    func collectProtectedPIDs() -> [NSNumber] {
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
        return protectedSet.map { NSNumber(value: $0) }
    }

    func reapVictimPIDsAsync(_ victimPIDs: [NSNumber]) {
        guard !victimPIDs.isEmpty else { return }
        JBBridgeReapWebContentPIDsAsync(victimPIDs, collectProtectedPIDs())
    }

    func destroyWebViewCollectingVictims(forTabId id: String, flushPool: Bool = false) -> [NSNumber] {
        cancelPendingAppLinkPrompt(forTabId: id)
        cancelPendingSnapshotCapture(forTabId: id)
        kvoTokens.removeValue(forKey: id)?.forEach { $0.invalidate() }
        downloadOnlyTabIds.remove(id)
        pendingColdCookieReplayByTabId.removeValue(forKey: id)
        pendingRotationReconcileTabIds.remove(id)
        tabOffscreenSinceByTabId.removeValue(forKey: id)
        offscreenBFCacheTrimmedTabIds.remove(id)
        tabLoadGeneration[id] = (tabLoadGeneration[id] ?? 0) &+ 1
        guard let wv = webViews.removeValue(forKey: id) else { return [] }
        cancelPendingAppLinkPrompt(forTabId: "wv-\(ObjectIdentifier(wv).hashValue)")
        cleanupZoomTracking(for: wv)
        PageTranslationEngine.shared.removeWebView(wv)
        UserscriptManager.shared.removeWebView(wv)

        let store = wv.configuration.websiteDataStore
        if store.isPersistent {
            JBBridgeFlushWebsiteDataStoreCookies(store)
        }

        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: UserscriptManager.messageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.cssFetchMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.diagnosticMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: PageTranslationEngine.messageHandlerName)
        appliedInjectionSignatureByUCC.removeObject(forKey: wv.configuration.userContentController)
        wv.configuration.userContentController.removeAllUserScripts()
        wv.configuration.userContentController.removeAllContentRuleLists()
        wv.removeFromSuperview()

        let shouldFlushPool = flushPool || webViews.isEmpty
        return JBBridgeForceCloseWebViewReturningVictimPIDs(wv, shouldFlushPool)
    }

    @discardableResult
    func destroyWebView(forTabId id: String, reapProcess: Bool = true, flushPool: Bool = false) -> Int {
        if reapProcess {
            let victims = destroyWebViewCollectingVictims(forTabId: id, flushPool: flushPool)
            guard !victims.isEmpty else { return 0 }
            let protectedPIDs = collectProtectedPIDs()
            let protectedSet = Set(protectedPIDs.map { pid_t($0.intValue) })
            var estimatedMB = 0
            for num in victims {
                let p = pid_t(num.intValue)
                if p > 1 && !protectedSet.contains(p) {
                    let mb = JBBridgeProcessFootprintMB(p)
                    if mb > 0 { estimatedMB += mb }
                }
            }
            JBBridgeReapWebContentPIDsAsync(victims, protectedPIDs)
            return estimatedMB
        }

        cancelPendingAppLinkPrompt(forTabId: id)
        kvoTokens.removeValue(forKey: id)?.forEach { $0.invalidate() }
        downloadOnlyTabIds.remove(id)
        pendingColdCookieReplayByTabId.removeValue(forKey: id)
        pendingRotationReconcileTabIds.remove(id)
        tabOffscreenSinceByTabId.removeValue(forKey: id)
        offscreenBFCacheTrimmedTabIds.remove(id)
        tabLoadGeneration[id] = (tabLoadGeneration[id] ?? 0) &+ 1
        guard let wv = webViews.removeValue(forKey: id) else { return 0 }
        cancelPendingAppLinkPrompt(forTabId: "wv-\(ObjectIdentifier(wv).hashValue)")
        cleanupZoomTracking(for: wv)
        PageTranslationEngine.shared.removeWebView(wv)
        UserscriptManager.shared.removeWebView(wv)

        let store = wv.configuration.websiteDataStore
        if store.isPersistent {
            JBBridgeFlushWebsiteDataStoreCookies(store)
        }

        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: UserscriptManager.messageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.cssFetchMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: WebCompatEngine.diagnosticMessageHandlerName)
        wv.configuration.userContentController.removeScriptMessageHandler(forName: PageTranslationEngine.messageHandlerName)
        appliedInjectionSignatureByUCC.removeObject(forKey: wv.configuration.userContentController)
        wv.configuration.userContentController.removeAllUserScripts()
        wv.configuration.userContentController.removeAllContentRuleLists()
        wv.removeFromSuperview()

        JBBridgeTrimWebViewMemory(wv, true, true)
        if !hasOffscreenLiveLockedTabs() {
            JBBridgeTrimSharedProcessPool(wv)
        }
        return 0
    }

    // MARK: - Rendering Active Tab & Navigation

    func renderActiveTab(keepHibernatedStandby: Bool = false) {
        JBToastBanner.dismissActive(in: view, animated: false)
        cancelPendingPostLoadHeavyTrim()
        resetKeyboardZoomTracking()
        resetRotationZoomTracking()
        dismissFloatingZoomPill(animated: false)
        ensureValidSelection(in: config.activeSpaceId)
        guard let idx = currentTabIndex else { return }
        defer { reconcileAutoLowPowerMode() }
        let now = Date().timeIntervalSince1970
        config.tabs[idx].lastActiveAt = now
        let tab = config.tabs[idx]

        errorOverlay.isHidden = true
        findBar.deactivate()

        // Detach non-selected webViews from view hierarchy to save IOSurface backing memory.
        // v0.1.9 Step 1 debounce: never run 0s BFCache trim or shared ProcessPool GC on tab switch.
        let logVerbose = (JBLogger.shared.currentLevel() == .verbose)
        for (tid, wv) in webViews where tid != tab.id {
            let wasVisible = (wv.superview != nil)
            wv.removeFromSuperview()
            if wasVisible {
                tabOffscreenSinceByTabId[tid] = now
            }
            if wasVisible && logVerbose {
                let oldMB = webContentFootprintMB(forTabId: tid)
                if oldMB >= 400 {
                    let oldTab = config.tabs.first(where: { $0.id == tid })
                    let oldURL = wv.url?.absoluteString ?? oldTab?.urlString ?? ""
                    let oldHost = JBURLHelper.hostKey(oldURL)
                    let oldIncog = (oldTab?.isIncognitoSpace == true) || !wv.configuration.websiteDataStore.isPersistent
                    let oldLocked = oldTab?.keepAliveLocked ?? false
                    let pressure = captureLiveMemoryPressureSnapshot(includeBgMax: false)
                    let hostMBText = pressure.hostMB > 0 ? "\(pressure.hostMB)" : "n/a"
                    JBLogVerbose(
                        "MEMORY",
                        "TabSwitch action=detach_only host=\(logSafeHostLiteral(oldHost, isIncognito: oldIncog)) tabMB=\(oldMB) locked=\(oldLocked) hostMB=\(hostMBText) webTotalMB=\(pressure.webContentTotalMB) allTotalMB=\(pressure.totalFootprintMB) liveWV=\(pressure.liveWVCount) lockedLive=\(pressure.lockedLiveCount)"
                    )
                }
            }
        }

        if tab.isStartPage && webViews[tab.id] == nil {
            dehydratedStandbyView.isHidden = true
            startPageView.isHidden = false
            reconcileAppModePresentation(animated: false)
            isAddressBarManuallyLockedMinimized = false
            setAddressBarMinimized(false, animated: false)
            startPageView.updateSpace(config.activeSpaceProfile)
            startPageView.reloadBookmarksIfNeeded(deferInitialLoad: true)
            refreshAddressBarState()
            if hasLiveBackgroundLockedTabs() {
                applyForegroundJetsamProtectionSoon()
            }
            return
        }

        startPageView.isHidden = true
        if let existing = webViews[tab.id] {
            dehydratedStandbyView.isHidden = true
            tabOffscreenSinceByTabId.removeValue(forKey: tab.id)
            offscreenBFCacheTrimmedTabIds.remove(tab.id)
            attachWebViewIfNeeded(existing)
            applyPageZoom(to: existing, url: existing.url ?? URL(string: tab.urlString))
            if pendingRotationReconcileTabIds.remove(tab.id) != nil {
                scheduleOffscreenTabRotationReconcile(forTabId: tab.id, webView: existing)
            }
        } else if keepHibernatedStandby {
            if !config.tabs[idx].isHibernated {
                config.tabs[idx].isHibernated = true
                config.save()
            }
            let maskIncog = tab.isIncognitoSpace && shouldMaskIncognitoThumbnails()
            let snap = maskIncog ? nil : TabSnapshotStore.shared.cachedImage(forTabId: tab.id, isIncognito: tab.isIncognitoSpace)
            let dom = JBURLHelper.displayDomain(tab.urlString)
            dehydratedStandbyView.configure(
                tabId: tab.id,
                title: tab.displayTitle,
                domain: dom,
                snapshot: snap,
                isIncognitoPrivacyMasked: maskIncog
            )
            dehydratedStandbyView.isHidden = false
            if snap == nil && !maskIncog {
                let targetId = tab.id
                TabSnapshotStore.shared.loadImageAsync(forTabId: targetId, isIncognito: tab.isIncognitoSpace) { [weak self] decoded in
                    self?.dehydratedStandbyView.applyAsyncSnapshot(decoded, forTabId: targetId)
                }
            }
            reconcileAppModePresentation(animated: false)
            if !isAddressBarManuallyLockedMinimized {
                setAddressBarMinimized(false, animated: false)
            }
            refreshAddressBarState()
            if hasLiveBackgroundLockedTabs() {
                applyForegroundJetsamProtectionSoon()
            }
            return
        } else {
            // Wake from dehydrated/hibernated state seamlessly!
            dehydratedStandbyView.isHidden = true
            config.tabs[idx].isHibernated = false
            if tab.scrollYRatio > 0.01 {
                pendingScrollRestoreRatio[tab.id] = tab.scrollYRatio
            }
            let wv = buildWebView(for: config.tabs[idx])
            tabOffscreenSinceByTabId.removeValue(forKey: tab.id)
            offscreenBFCacheTrimmedTabIds.remove(tab.id)
            attachWebViewIfNeeded(wv)
            if let url = URL(string: tab.urlString) {
                applyPageZoom(to: wv, url: url)
                performCookieSafeLoad(url, forTabId: tab.id, on: wv)
            }
            config.save()
        }

        reconcileAppModePresentation(animated: false)
        if !isAddressBarManuallyLockedMinimized {
            setAddressBarMinimized(false, animated: false)
        }
        refreshAddressBarState()
        applyForegroundJetsamProtectionSoon()
    }

    private final class CookieWarmupState {
        var executed = false
        var retryCount = 0
        var didWriteBarrier = false
    }

    private func probeCookieWarmup(
        store: WKWebsiteDataStore,
        tid: String,
        gen: UInt64,
        wv: WKWebView,
        attempt: Int,
        state: CookieWarmupState,
        fireLoad: @escaping (Bool, Int, Int, Bool) -> Void
    ) {
        guard !state.executed else { return }
        store.fetchDataRecords(ofTypes: [WKWebsiteDataTypeCookies]) { [weak self, weak wv] _ in
            store.httpCookieStore.getAllCookies { cookies in
                DispatchQueue.main.async {
                    guard let self = self, let wv = wv, !state.executed else { return }
                    guard self.tabLoadGeneration[tid] == gen,
                          self.webViews[tid] === wv else {
                        state.executed = true
                        return
                    }
                    let count = self.effectiveCookieCount(in: cookies)
                    if count > 0 {
                        fireLoad(false, count, attempt, state.didWriteBarrier)
                        return
                    }
                    // Keep polling brief (at most 1 retry): logs proved multi-round getAllCookies polling never wakes a cold iOS 16.4 session.
                    if attempt < 1 {
                        state.retryCount = attempt + 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak wv] in
                            guard let self = self, let wv = wv, !state.executed else { return }
                            self.probeCookieWarmup(
                                store: store,
                                tid: tid,
                                gen: gen,
                                wv: wv,
                                attempt: attempt + 1,
                                state: state,
                                fireLoad: fireLoad
                            )
                        }
                        return
                    }
                    // For spaces known to hold persistent cookies, run one zero-traffic dummy write/delete barrier on .invalid
                    // to nudge WebKit.Networking's NetworkStorageSession before falling back to first-request replay.
                    if !state.didWriteBarrier,
                       self.isStoreKnownToHaveCookies(store),
                       let probeCookie = self.makeWarmupProbeCookie() {
                        state.didWriteBarrier = true
                        let cookieStore = store.httpCookieStore
                        cookieStore.setCookie(probeCookie) { [weak self, weak wv] in
                            DispatchQueue.main.async {
                                cookieStore.delete(probeCookie) {
                                    DispatchQueue.main.async {
                                        guard let self = self, wv != nil, !state.executed else { return }
                                        cookieStore.getAllCookies { postCookies in
                                            DispatchQueue.main.async {
                                                guard !state.executed else { return }
                                                let afterCount = self.effectiveCookieCount(in: postCookies)
                                                fireLoad(false, afterCount, attempt, true)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        return
                    }
                    fireLoad(false, 0, attempt, state.didWriteBarrier)
                }
            }
        }
    }

    func performCookieSafeLoad(_ url: URL, forTabId tid: String, on wv: WKWebView, allowColdZeroReplay: Bool = true) {
        pendingColdCookieReplayByTabId.removeValue(forKey: tid)
        if url.isFileURL {
            let gen = (tabLoadGeneration[tid] ?? 0) &+ 1
            tabLoadGeneration[tid] = gen
            programmaticLoadGenByTabId[tid] = gen
            recentUserLinkClickByTabId.removeValue(forKey: tid)
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            return
        }

        let gen = (tabLoadGeneration[tid] ?? 0) &+ 1
        tabLoadGeneration[tid] = gen
        programmaticLoadGenByTabId[tid] = gen
        recentUserLinkClickByTabId.removeValue(forKey: tid)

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

        // Cold / respawned WebKit.Networking barrier: quick read + 1 retry + optional .invalid write barrier;
        // if still 0 on a space known to hold cookies, arm a single per-tab/per-netPID replay upon 0 -> >0 hydration.
        let startUptime = ProcessInfo.processInfo.systemUptime
        let state = CookieWarmupState()

        let fireLoad: (Bool, Int, Int, Bool) -> Void = { [weak self, weak wv] timedOut, cookieCount, retries, usedBarrier in
            guard let self = self, let wv = wv, !state.executed else { return }
            state.executed = true
            guard self.tabLoadGeneration[tid] == gen,
                  self.webViews[tid] === wv else {
                return
            }
            let liveNet = JBBridgeWebViewNetworkingPID(wv)
            if cookieCount > 0 {
                self.markStoreKnownToHaveCookies(store)
            }
            let knownHasCookies = self.isStoreKnownToHaveCookies(store)
            if !timedOut && liveNet > 0 && (cookieCount > 0 || !knownHasCookies) {
                self.warmedStoreNetPIDs[storeKey] = liveNet
            }
            let scheme = url.scheme?.lowercased() ?? ""
            let isHTTP = (scheme == "http" || scheme == "https")
            let notYetReplayed = (liveNet <= 0) || (self.coldCookieReplayedNetPIDByTabId[tid] != liveNet)
            let armedReplay = allowColdZeroReplay && isHTTP && cookieCount <= 0 && knownHasCookies && notYetReplayed
            if armedReplay {
                self.pendingColdCookieReplayByTabId[tid] = PendingColdCookieReplay(
                    originalURL: url,
                    storeKey: storeKey,
                    netPID: liveNet,
                    loadGeneration: gen
                )
            }
            let elapsedMs = Int(((ProcessInfo.processInfo.systemUptime - startUptime) * 1000.0).rounded())
            let hostLabel = JBURLHelper.hostKey(url.absoluteString)
            let barrierTag = usedBarrier ? " barrier=1" : ""
            let replayTag = armedReplay ? " replayArmed=1" : ""
            JBLog(
                "COOKIE",
                "Warm-up \(timedOut ? "timeout" : "ready") ms=\(elapsedMs) cookies=\(cookieCount) retries=\(retries)\(barrierTag)\(replayTag) netPID=\(liveNet) host=\(hostLabel.isEmpty ? "-" : hostLabel)"
            )
            wv.load(req)
        }

        probeCookieWarmup(
            store: store,
            tid: tid,
            gen: gen,
            wv: wv,
            attempt: 0,
            state: state,
            fireLoad: fireLoad
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            fireLoad(true, -1, state.retryCount, state.didWriteBarrier)
        }
    }

    func navigateCurrentTab(userInput: String) {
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
        ensureValidSelection(in: config.activeSpaceId)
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
        downloadOnlyTabIds.remove(tab.id)
        tabOffscreenSinceByTabId.removeValue(forKey: tab.id)
        offscreenBFCacheTrimmedTabIds.remove(tab.id)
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
        applyPageZoom(to: wv, url: url)
        injectConfiguredScriptsAndRules(into: wv.configuration.userContentController, forURL: url.absoluteString)
        performCookieSafeLoad(url, forTabId: tab.id, on: wv)

        reconcileAppModePresentation(animated: true)
        if !isAddressBarManuallyLockedMinimized {
            setAddressBarMinimized(false, animated: true)
        }
        refreshAddressBarState()
    }

    func syncTabMetadata(from webView: WKWebView) {
        guard let (tid, _) = webViews.first(where: { $0.value === webView }),
              let idx = config.tabs.firstIndex(where: { $0.id == tid }) else { return }
        if downloadOnlyTabIds.contains(tid) {
            return
        }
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
            let liveURL = webView.url?.absoluteString ?? config.tabs[idx].urlString
            if JBURLHelper.hostKey(liveURL) != lastAppModeReconciledHost {
                reconcileAppModePresentation(animated: true)
            }
            refreshAddressBarState()
        }
    }

    func refreshAddressBarState() {
        let spaceProfile = config.activeSpaceProfile
        let spaceTabs = tabs(in: spaceProfile.id)
        guard let tab = currentTab else {
            addressBar.updateState(
                urlString: "",
                space: spaceProfile,
                canGoBack: false,
                canGoForward: false,
                isLoading: false,
                progress: 0,
                tabCount: max(1, spaceTabs.count),
                hasActiveDownloads: DownloadManager.shared.hasActiveDownloads
            )
            updateAppModeProgress(isLoading: false, progress: 0)
            appModeFloatingButton.updateTabCount(
                max(1, spaceTabs.count),
                isIncognito: spaceProfile.isIncognito
            )
            appModeFloatingButton.updateBadge(
                isTranslated: false,
                hasActiveDownload: DownloadManager.shared.hasActiveDownloads
            )
            return
        }
        let wv = webViews[tab.id]
        let urlStr = tab.isStartPage ? "" : (wv?.url?.absoluteString ?? tab.urlString)
        let isTranslated = PageTranslationEngine.shared.isTranslated(webView: wv)
        let activeMode = PageTranslationEngine.shared.activeMode(for: wv, fallback: config.effectiveTranslateDisplayMode)
        let isLockdownActive = tab.isStartPage ? false : shouldEnforceLockdown(forURL: urlStr)
        let lowerURL = urlStr.lowercased()
        let isHTTP = !tab.isStartPage && (lowerURL.hasPrefix("http://") || lowerURL.hasPrefix("https://"))
        let host = JBURLHelper.hostKey(urlStr)
        let ov = host.isEmpty ? nil : config.siteOverrides[host]
        let isLockdownWhitelisted = isHTTP
            && !isLockdownActive
            && (JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy) != JBLockdownPolicy.exempt)
        let hasCustomSitePolicy = isHTTP && ((ov != nil && !ov!.isDefault) || isLockdownWhitelisted)
        addressBar.updateState(
            urlString: urlStr,
            space: spaceProfile,
            canGoBack: wv?.canGoBack ?? false,
            canGoForward: wv?.canGoForward ?? false,
            isLoading: wv?.isLoading ?? false,
            progress: wv?.estimatedProgress ?? 0,
            tabCount: spaceTabs.count,
            isPageTranslated: isTranslated,
            translateMode: activeMode,
            translateProvider: config.effectiveTranslateProvider,
            isLockdownActive: isLockdownActive,
            hasCustomSitePolicy: hasCustomSitePolicy,
            hasActiveDownloads: DownloadManager.shared.hasActiveDownloads
        )
        updateAppModeProgress(isLoading: wv?.isLoading ?? false, progress: wv?.estimatedProgress ?? 0)
        appModeFloatingButton.updateTabCount(
            max(1, spaceTabs.count),
            isIncognito: spaceProfile.isIncognito
        )
        appModeFloatingButton.updateBadge(
            isTranslated: isTranslated,
            hasActiveDownload: DownloadManager.shared.hasActiveDownloads
        )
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

    func presentFloatingZoomPill() {
        let fallbackURL = (currentTab?.isStartPage == false) ? URL(string: currentTab?.urlString ?? "") : nil
        let targetURL = currentWebView?.url ?? fallbackURL
        guard let url = targetURL,
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return
        }
        let host = JBURLHelper.hostKey(url.absoluteString)
        guard !host.isEmpty else { return }

        if config.addressBarPosition == .bottom && isAddressBarMinimized {
            isAddressBarManuallyLockedMinimized = false
            setAddressBarMinimized(false, animated: true)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        floatingZoomOverlay.present(percent: sitePageZoomPercent(for: url))
    }

    func dismissFloatingZoomPill(animated: Bool = true) {
        floatingZoomOverlay.dismiss(animated: animated)
    }

    func presentAddressOmnibar() {
        dismissFloatingZoomPill(animated: false)
        let curURL = (currentTab?.isStartPage == true)
            ? ""
            : (currentWebView?.url?.absoluteString ?? currentTab?.urlString ?? "")
        omnibarOverlay.presentOmnibar(initialURL: curURL, engine: config.searchEngine)
    }

    func presentTabSwitcher() {
        dismissFloatingZoomPill(animated: false)
        captureCurrentTabScrollRatio()
        if let cur = currentTab,
           !cur.isStartPage,
           !(cur.isIncognitoSpace && config.isIncognitoThumbnailPrivacyEnabled),
           let wv = webViews[cur.id],
           wv.window != nil,
           wv.bounds.width > 20,
           wv.bounds.height > 20 {
            let contentKey = snapshotContentKey(forTabId: cur.id, webView: wv)
            if !TabSnapshotStore.shared.hasFreshSnapshot(
                forTabId: cur.id,
                isIncognito: cur.isIncognitoSpace,
                contentKey: contentKey,
                maxAge: 2.5
            ), let snap = TabSnapshotStore.captureDownsampledImage(from: wv) {
                TabSnapshotStore.shared.store(
                    image: snap,
                    forTabId: cur.id,
                    isIncognito: cur.isIncognitoSpace,
                    contentKey: contentKey
                )
            }
        }
        config.save()

        let sheet = TabSwitcherSheet(spaces: config.effectiveSpaces, initialSpaceId: config.activeSpaceId)
        self.activeTabSwitcherSheet = sheet
        sheet.incognitoThumbnailPrivacyProvider = { [weak self] in
            self?.config.isIncognitoThumbnailPrivacyEnabled ?? true
        }
        sheet.spacesProvider = { [weak self] in
            self?.config.effectiveSpaces ?? SpaceProfile.defaultSpaces()
        }
        sheet.canCreateCustomSpaceProvider = { [weak self] in
            self?.config.canCreateCustomSpace ?? false
        }
        sheet.tabsProvider = { [weak self] spaceId in
            self?.tabs(in: spaceId) ?? []
        }
        sheet.selectedTabIdProvider = { [weak self] spaceId in
            self?.config.selectedTabIdsBySpace[spaceId]
        }
        sheet.isTabLiveProvider = { [weak self] tid in
            self?.webViews[tid] != nil
        }
        sheet.tabMemoryMBProvider = { [weak self] tid in
            guard let self = self, self.webViews[tid] != nil else { return nil }
            let mb = self.webContentFootprintMB(forTabId: tid)
            return mb > 0 ? mb : nil
        }
        sheet.snapshotProvider = { [weak self] tab in
            guard !tab.isStartPage else { return nil }
            if tab.isIncognitoSpace && (self?.config.isIncognitoThumbnailPrivacyEnabled ?? true) {
                return nil
            }
            return TabSnapshotStore.shared.cachedImage(forTabId: tab.id, isIncognito: tab.isIncognitoSpace)
        }
        sheet.asyncSnapshotLoader = { [weak self] tab, done in
            guard !tab.isStartPage else {
                done(nil)
                return
            }
            if tab.isIncognitoSpace && (self?.config.isIncognitoThumbnailPrivacyEnabled ?? true) {
                done(nil)
                return
            }
            TabSnapshotStore.shared.loadImageAsync(forTabId: tab.id, isIncognito: tab.isIncognitoSpace, completion: done)
        }
        sheet.sourceViewportProvider = { [weak self] in
            guard let self = self, let win = self.view.window else { return (.zero, nil) }
            if self.config.isIncognitoThumbnailPrivacyEnabled,
               self.currentTab?.isIncognitoSpace == true,
               self.currentTab?.isStartPage == false {
                return (.zero, nil)
            }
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
        sheet.onSwitchSpace = { [weak self] spaceId in
            self?.switchSpace(to: spaceId)
        }
        sheet.onRequestSpaceSwitch = { [weak self] targetSpaceId, completion in
            guard let self = self else {
                completion(false)
                return
            }
            if targetSpaceId == SpaceProfile.incognitoID {
                PrivacyLockManager.shared.requestIncognitoAccess(reason: "switcher_pill") { [weak self] granted in
                    if granted {
                        self?.switchSpace(to: targetSpaceId)
                    }
                    completion(granted)
                }
            } else {
                self.switchSpace(to: targetSpaceId)
                completion(true)
            }
        }
        sheet.onSelectTab = { [weak self] item in
            guard let self = self else { return }
            if item.spaceId != self.config.activeSpaceId {
                self.switchSpace(to: item.spaceId, autoSelectTabId: item.id, keepHibernatedStandby: false)
            } else {
                self.captureCurrentTabScrollRatio()
                self.config.selectedTabIdsBySpace[item.spaceId] = item.id
                self.config.save()
                self.renderActiveTab()
            }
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
        sheet.onRenameTab = { [weak self, weak sheet] id in
            guard let self = self else { return }
            self.presentRenameTabAlert(forTabId: id, from: sheet) { [weak sheet] in
                sheet?.reloadSpaceTabs()
            }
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
        sheet.onCloseAllUnpinnedInSpace = { [weak self] spaceId in
            guard let self = self else { return }
            let victims = self.config.tabs.filter { $0.spaceId == spaceId && !$0.isPinned && !$0.keepAliveLocked }
            guard !victims.isEmpty else { return }
            let victimIds = Set(victims.map { $0.id })
            var victimPIDs: [NSNumber] = []
            for v in victims {
                TabSnapshotStore.shared.remove(forTabId: v.id)
                victimPIDs.append(contentsOf: self.destroyWebViewCollectingVictims(forTabId: v.id))
                self.purgeDeadTabTracking(forTabId: v.id)
            }
            self.popupOpenerTabIds = self.popupOpenerTabIds.filter { !victimIds.contains($0.key) && !victimIds.contains($0.value) }
            self.downloadOriginTabIds = self.downloadOriginTabIds.filter { !victimIds.contains($0.value) }
            self.reapVictimPIDsAsync(victimPIDs)
            self.config.tabs.removeAll { victimIds.contains($0.id) }
            self.ensureValidSelection(in: spaceId)
            self.config.save()
            self.renderActiveTab(keepHibernatedStandby: true)
        }
        sheet.onWipeIncognitoSpace = { [weak self] in
            self?.wipeIncognitoSpace()
        }
        sheet.onCreateNewTabInSpace = { [weak self] spaceId in
            self?.createNewTab(in: spaceId, urlString: "", selectImmediately: true)
        }
        sheet.onCloneTabToSpace = { [weak self] tab, targetSpaceId in
            self?.createNewTab(in: targetSpaceId, urlString: tab.urlString, selectImmediately: true)
        }
        sheet.onRequestCloneTabToSpace = { [weak self] tab, targetSpaceId, completion in
            guard let self = self else {
                completion(false)
                return
            }
            if targetSpaceId == SpaceProfile.incognitoID {
                PrivacyLockManager.shared.requestIncognitoAccess(reason: "switcher_clone") { [weak self] granted in
                    if granted {
                        self?.createNewTab(in: targetSpaceId, urlString: tab.urlString, selectImmediately: true)
                    }
                    completion(granted)
                }
            } else {
                self.createNewTab(in: targetSpaceId, urlString: tab.urlString, selectImmediately: true)
                completion(true)
            }
        }
        sheet.onCreateCustomSpace = { [weak self] name in
            self?.createCustomSpace(name: name, symbolName: nil)
        }
        sheet.onRenameCustomSpace = { [weak self] spaceId, name in
            self?.renameCustomSpace(spaceId: spaceId, name: name, symbolName: nil)
        }
        sheet.onDeleteCustomSpace = { [weak self] spaceId in
            self?.deleteCustomSpace(spaceId: spaceId) ?? false
        }

        present(sheet, animated: true)
    }

    func presentRenameTabAlert(forTabId id: String, from presenter: UIViewController? = nil, onCompleted: (() -> Void)? = nil) {
        guard let idx = config.tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = config.tabs[idx]
        guard !tab.isStartPage else { return }
        let hostVC = presenter ?? self
        guard hostVC.presentedViewController == nil else { return }

        let alert = UIAlertController(
            title: "重命名标签",
            message: "留空保存可恢复网页原标题（最多 \(TabItem.maxCustomTitleLength) 字）",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = tab.fallbackPageTitle
            tf.text = tab.normalizedCustomTitle ?? ""
            tf.clearButtonMode = .whileEditing
            tf.returnKeyType = .done
        }

        let applyRename: (String?) -> Void = { [weak self, weak hostVC] rawInput in
            guard let self = self,
                  let curIdx = self.config.tabs.firstIndex(where: { $0.id == id }) else {
                return
            }
            let normalized = TabItem.normalizeCustomTitle(rawInput)
            self.config.tabs[curIdx].customTitle = normalized
            self.config.save()

            let updated = self.config.tabs[curIdx]
            if updated.id == self.currentTab?.id && !self.dehydratedStandbyView.isHidden {
                let dom = JBURLHelper.displayDomain(updated.urlString)
                let maskIncog = updated.isIncognitoSpace && self.shouldMaskIncognitoThumbnails()
                let snap = maskIncog ? nil : TabSnapshotStore.shared.cachedImage(forTabId: updated.id, isIncognito: updated.isIncognitoSpace)
                self.dehydratedStandbyView.configure(
                    tabId: updated.id,
                    title: updated.displayTitle,
                    domain: dom,
                    snapshot: snap,
                    isIncognitoPrivacyMasked: maskIncog
                )
            }
            onCompleted?()

            if let toastTarget = hostVC?.view ?? self.view {
                if let name = normalized {
                    JBToastBanner.show(
                        in: toastTarget,
                        message: "已重命名为「\(name)」",
                        symbol: "pencil",
                        tint: .systemBlue
                    )
                } else {
                    JBToastBanner.show(
                        in: toastTarget,
                        message: "已恢复网页默认标题",
                        symbol: "arrow.uturn.backward",
                        tint: .secondaryLabel
                    )
                }
            }
        }

        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if tab.hasCustomTitle {
            alert.addAction(UIAlertAction(title: "恢复默认", style: .destructive) { _ in
                applyRename(nil)
            })
        }
        let saveAction = UIAlertAction(title: "保存", style: .default) { [weak alert] _ in
            applyRename(alert?.textFields?.first?.text)
        }
        alert.addAction(saveAction)
        alert.preferredAction = saveAction
        hostVC.present(alert, animated: true)
    }

    private func wipeIncognitoSpace() {
        let incTabs = config.tabs.filter { $0.isIncognitoSpace }
        let incIds = Set(incTabs.map { $0.id })
        var victimPIDs: [NSNumber] = []
        for t in incTabs {
            victimPIDs.append(contentsOf: destroyWebViewCollectingVictims(forTabId: t.id))
            purgeDeadTabTracking(forTabId: t.id)
        }
        popupOpenerTabIds = popupOpenerTabIds.filter { !incIds.contains($0.key) && !incIds.contains($0.value) }
        downloadOriginTabIds = downloadOriginTabIds.filter { !incIds.contains($0.value) }
        lastWebErrorRecord = nil
        diagHintShownHosts.removeAll()
        recentDownloadPromptAt.removeAll()
        PageTranslationEngine.shared.clearCache()
        reapVictimPIDsAsync(victimPIDs)
        TabSnapshotStore.shared.clearIncognito()
        config.tabs.removeAll { $0.isIncognitoSpace }
        config.selectedTabIdsBySpace.removeValue(forKey: SpaceProfile.incognitoID)
        if let oldStore = incognitoDataStore {
            oldStore.removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: Date(timeIntervalSince1970: 0),
                completionHandler: {}
            )
            incognitoDataStore = nil
        }
        if config.activeSpaceId == SpaceProfile.incognitoID {
            ensureValidSelection(in: SpaceProfile.incognitoID)
        }
        renderActiveTab()
        JBToastBanner.show(in: view, message: "已彻底销毁全部无痕标签与内存 Cookie", symbol: "flame.fill")
    }

    func presentExternalBrowserPicker(for pageURL: URL) {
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
                self.createNewTab(in: self.config.activeSpaceId, urlString: node.urlString, selectImmediately: true)
            },
            JBGlassRowItem(
                symbol: "plus.square.on.square",
                tint: .systemTeal,
                title: "后台新标签打开"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpaceId, urlString: node.urlString, selectImmediately: false)
                JBToastBanner.show(in: self.view, message: "已在后台打开标签", symbol: "plus.square.on.square", tint: .systemTeal)
            },
            JBGlassRowItem(
                symbol: "eye.slash.fill",
                tint: .systemPurple,
                title: "无痕隐私空间打开"
            ) { [weak self] in
                self?.openNewIncognitoTabFromUI(urlString: node.urlString, source: "bookmark_incognito")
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
                symbol: "folder.fill",
                tint: .systemBlue,
                title: "移动到文件夹"
            ) { [weak self] in
                self?.presentBookmarkFolderPicker(forBookmarkId: node.id)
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

    func presentBookmarkFolderPicker(forBookmarkId bookmarkId: String) {
        guard presentedViewController == nil, !PrivacyLockManager.shared.isIncognitoLockOverlayVisible else { return }
        guard let node = BookmarkSyncEngine.shared.node(byId: bookmarkId), node.kind == .bookmark else {
            JBToastBanner.show(in: view, message: "该书签已不存在", symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
            return
        }
        let hostVC = UIHostingController(rootView: BookmarkFolderPickerView(
            bookmarkId: bookmarkId,
            onMoved: { [weak self] targetName in
                self?.dismiss(animated: true) {
                    guard let self = self else { return }
                    JBToastBanner.show(
                        in: self.view,
                        message: "已移动到「\(targetName)」",
                        symbol: "folder.fill",
                        tint: .systemBlue
                    )
                }
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        ))
        present(hostVC, animated: true)
    }

    func presentBookmarkHub() {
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

    func presentUserscriptsHub() {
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

    func presentHistoryAndDownloads(initialTab: Int) {
        let hostVC = UIHostingController(rootView: HistoryAndDownloadsSheetView(
            initialTab: initialTab,
            onOpenHistoryURL: { [weak self] urlStr in
                self?.dismiss(animated: true) {
                    self?.navigateCurrentTab(userInput: urlStr)
                }
            },
            onPreviewHTMLFile: { [weak self] fileURL in
                self?.dismiss(animated: true) {
                    self?.previewLocalHTMLFile(fileURL)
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

    func presentGlobalSettings() {
        let model = BrowserSettingsBridgeModel(
            config: config,
            unlockedWebKitCount: unlockedWebKitFeaturesCount,
            initialWhitelistedDomains: Array(lockdownWhitelistedDomains).sorted(),
            initialSystemLockdownOn: systemLockdownEnabled,
            initialBypassMarkerFound: lockdownAppBypassIgnored
        )
        model.onSyncWhitelistSiteOverride = { [weak self] domain, addedToWhitelist in
            guard let self = self else { return }
            if addedToWhitelist {
                if var ov = self.config.siteOverrides[domain], ov.lockdownMode == JBLockdownPolicy.enforce {
                    ov.lockdownMode = JBLockdownPolicy.inherit
                    self.config.siteOverrides[domain] = ov.isDefault ? nil : ov
                }
            } else {
                if var ov = self.config.siteOverrides[domain], ov.lockdownMode == JBLockdownPolicy.exempt {
                    ov.lockdownMode = JBLockdownPolicy.inherit
                    self.config.siteOverrides[domain] = ov.isDefault ? nil : ov
                }
            }
        }
        model.onApplyConfig = { [weak self] updated in
            guard let self = self else { return }
            let prev = self.config
            let barChanged = (prev.addressBarPosition != updated.addressBarPosition)
            let autoMinChanged = (prev.autoMinimizeBarOnScroll != updated.autoMinimizeBarOnScroll)
            let appearanceChanged = (prev.appearanceMode != updated.appearanceMode)
            let logLevelChanged = (prev.effectiveLogLevel != updated.effectiveLogLevel)
            let lockdownPolicyChanged = (prev.lockdownGlobalPolicy != updated.lockdownGlobalPolicy)
            let customWhitelistChanged = (prev.effectiveCustomWhitelist != updated.effectiveCustomWhitelist)
            let rulesChanged = (prev.webCompatEnabled != updated.webCompatEnabled)
                || (prev.domPurifierEnabled != updated.domPurifierEnabled)
                || (prev.userscriptsEnabled != updated.userscriptsEnabled)
                || logLevelChanged
            let transModeChanged = (prev.effectiveTranslateDisplayMode != updated.effectiveTranslateDisplayMode)
            let bgGuardDisabledNow = (prev.jetsamBgGuardEnabled && !updated.jetsamBgGuardEnabled)
            let appModeFabStyleChanged = (prev.isAppModeTabShortcutEnabled != updated.isAppModeTabShortcutEnabled)
            let incogLockChanged = (prev.isIncognitoLockEnabled != updated.isIncognitoLockEnabled)
            let incogThumbPrivacyChanged = (prev.isIncognitoThumbnailPrivacyEnabled != updated.isIncognitoThumbnailPrivacyEnabled)

            // Field-by-field merge ONLY for settings edited in BrowserSettingsView.
            // Never overwrite live runtime state: tabs, spaces, spacesMigrationV019Applied,
            // activeSpaceId, selectedTabIdsBySpace, pendingPurgeSpaceUUIDs, siteOverrides,
            // trustedCertFingerprints, appModeFabEdge, appModeFabYRatio.
            self.config.addressBarPosition = updated.addressBarPosition
            self.config.autoMinimizeOnScroll = updated.autoMinimizeOnScroll
            self.config.appModeShowTabShortcut = updated.appModeShowTabShortcut
            self.config.incognitoLockEnabled = updated.incognitoLockEnabled
            self.config.incognitoThumbnailPrivacyEnabled = updated.incognitoThumbnailPrivacyEnabled
            self.config.backgroundPrivacyShieldMode = updated.backgroundPrivacyShieldMode
            self.config.universalLinkPolicy = updated.universalLinkPolicy
            self.config.searchEngine = updated.searchEngine
            self.config.customSearchTemplate = updated.customSearchTemplate
            self.config.defaultUAMode = updated.defaultUAMode
            self.config.webCompatEnabled = updated.webCompatEnabled
            self.config.unlockExperimentalWebKit = updated.unlockExperimentalWebKit
            self.config.lockdownGlobalPolicy = updated.lockdownGlobalPolicy
            self.config.customLockdownWhitelist = updated.customLockdownWhitelist
            self.config.domPurifierEnabled = updated.domPurifierEnabled
            self.config.blockPopupsWithoutGesture = updated.blockPopupsWithoutGesture
            self.config.popupPolicy = updated.popupPolicy
            self.config.userscriptsEnabled = updated.userscriptsEnabled
            self.config.idleDehydrateMinutes = updated.idleDehydrateMinutes
            self.config.jetsamBgGuardEnabled = updated.jetsamBgGuardEnabled
            self.config.targetJetsamBand = updated.targetJetsamBand
            self.config.maxWebContentMB = updated.maxWebContentMB
            self.config.appearanceMode = updated.appearanceMode
            self.config.translateProvider = updated.translateProvider
            self.config.translateDisplayMode = updated.translateDisplayMode
            self.config.translateTargetLang = updated.translateTargetLang
            self.config.autoTranslateForeignPages = updated.autoTranslateForeignPages
            self.config.translateOpenAIBaseURL = updated.translateOpenAIBaseURL
            self.config.translateOpenAIKey = updated.translateOpenAIKey
            self.config.translateOpenAIModel = updated.translateOpenAIModel
            self.config.logLevel = updated.logLevel
            self.config.save()

            if autoMinChanged {
                self.webScrollPanObserver?.isEnabled = self.config.autoMinimizeBarOnScroll && !self.isAppModeActive
            }
            if appModeFabStyleChanged {
                self.updateAppModeFloatingButtonAppearance(animated: true)
            }
            if incogLockChanged {
                PrivacyLockManager.shared.applyLockSettingChanged(enabled: self.config.isIncognitoLockEnabled)
            }
            if incogThumbPrivacyChanged {
                TabSnapshotStore.shared.setIncognitoThumbnailPrivacyEnabled(self.config.isIncognitoThumbnailPrivacyEnabled)
                if self.currentTab?.isIncognitoSpace == true && !self.dehydratedStandbyView.isHidden {
                    self.renderActiveTab(keepHibernatedStandby: true)
                }
            }
            if bgGuardDisabledNow {
                self.releaseJetsamFloorAsync()
            }
            if logLevelChanged {
                JBLogger.shared.setLevel(self.config.effectiveLogLevel)
            }
            if appearanceChanged {
                self.applyAppearanceStyle()
            }
            if lockdownPolicyChanged || customWhitelistChanged {
                self.syncGlobalLockdownPolicy(refreshSystemDomains: false)
            }
            if barChanged && self.config.addressBarPosition != .bottom {
                self.isAddressBarManuallyLockedMinimized = false
                self.setAddressBarMinimized(false, animated: true)
            } else if autoMinChanged && !self.config.autoMinimizeBarOnScroll && !self.isAddressBarManuallyLockedMinimized {
                self.setAddressBarMinimized(false, animated: true)
            }
            if barChanged {
                self.rebuildDynamicViewportConstraints(animated: true)
            }
            if rulesChanged {
                self.refreshRuleListsOnLiveWebViews()
            }
            if lockdownPolicyChanged, let wv = self.currentWebView {
                let locked = self.shouldEnforceLockdown(forURL: wv.url?.absoluteString ?? self.currentTab?.urlString)
                JBBridgeApplyWebpageLockdownPreference(wv.configuration.defaultWebpagePreferences, locked)
                wv.reload()
            } else if transModeChanged,
                      let wv = self.currentWebView,
                      PageTranslationEngine.shared.isTranslated(webView: wv) {
                PageTranslationEngine.shared.switchDisplayMode(
                    on: wv,
                    to: self.config.effectiveTranslateDisplayMode,
                    config: self.config
                ) { [weak self] _, _ in
                    self?.refreshAddressBarState()
                }
            }
            if barChanged || lockdownPolicyChanged || customWhitelistChanged || rulesChanged || transModeChanged {
                self.refreshAddressBarState()
            }
        }
        model.onLockdownWhitelistChanged = { [weak self] in
            guard let self = self else { return }
            self.cachedSystemLockdownDomains = Set(
                UserDefaults.standard.stringArray(forKey: BrowserViewController.cachedSystemLockdownDomainsKey) ?? []
            )
            self.syncGlobalLockdownPolicy(refreshSystemDomains: false)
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
            self.runManualSettingsKernelMemoryTrim(completion: done)
        }
        let syncSpaceStateToModel: () -> Void = { [weak self, weak model] in
            guard let self = self, let model = model else { return }
            model.config.spaces = self.config.effectiveSpaces
            model.config.activeSpaceId = self.config.activeSpaceId
            model.config.pendingPurgeSpaceUUIDs = self.config.pendingPurgeSpaceUUIDs
        }
        model.tabCountForSpace = { [weak self] spaceId in
            self?.tabs(in: spaceId).count ?? 0
        }
        model.onCreateCustomSpace = { [weak self] name, symbolName in
            guard let self = self else { return nil }
            let created = self.createCustomSpace(name: name, symbolName: symbolName)
            if created != nil {
                syncSpaceStateToModel()
            }
            return created
        }
        model.onRenameCustomSpace = { [weak self] spaceId, name, symbolName in
            guard let self = self else { return nil }
            let updated = self.renameCustomSpace(spaceId: spaceId, name: name, symbolName: symbolName)
            if updated != nil {
                syncSpaceStateToModel()
            }
            return updated
        }
        model.onDeleteCustomSpace = { [weak self] spaceId in
            guard let self = self else { return false }
            let ok = self.deleteCustomSpace(spaceId: spaceId)
            if ok {
                syncSpaceStateToModel()
            }
            return ok
        }
        model.onPurgePersonaSpace = { [weak self] spaceId in
            self?.purgeCustomSpaceData(spaceId: spaceId, deleteSpace: false)
            syncSpaceStateToModel()
        }
        model.onSetSpaceAppMode = { [weak self] spaceId, enabled in
            guard let self = self else { return nil }
            guard let updated = self.config.setSpaceAppMode(spaceId: spaceId, enabled: enabled) else {
                return nil
            }
            self.config.save()
            for tab in self.config.tabs where tab.spaceId == spaceId {
                self.appModeTemporarilyRevealedTabIds.remove(tab.id)
            }
            syncSpaceStateToModel()
            if spaceId == self.config.activeSpaceId {
                self.reconcileAppModePresentation(animated: false)
            }
            return updated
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

    @discardableResult
    func createCustomSpace(name: String, symbolName: String? = nil) -> SpaceProfile? {
        guard let profile = config.createCustomSpace(name: name, symbolName: symbolName) else {
            return nil
        }
        config.save(immediate: true)
        JBLog(
            "SPACE",
            "Created custom space id=\(profile.id) name=\(profile.displayName) uuid=\(profile.isolatedUUIDString ?? "-") customCount=\(config.customSpaces.count)"
        )
        if currentTab?.isStartPage == true {
            startPageView.updateSpace(config.activeSpaceProfile)
        }
        refreshAddressBarState()
        return profile
    }

    @discardableResult
    func renameCustomSpace(spaceId: String, name: String, symbolName: String? = nil) -> SpaceProfile? {
        guard let profile = config.renameCustomSpace(id: spaceId, name: name, symbolName: symbolName) else {
            return nil
        }
        config.save(immediate: true)
        JBLog("SPACE", "Renamed custom space id=\(profile.id) name=\(profile.displayName)")
        if config.activeSpaceId == profile.id {
            startPageView.updateSpace(profile)
            refreshAddressBarState()
        }
        return profile
    }

    @discardableResult
    func deleteCustomSpace(spaceId: String) -> Bool {
        guard let profile = config.spaceProfile(for: spaceId),
              profile.isDeletable,
              let uuid = SpaceProfile.normalizedValidUUIDString(profile.isolatedUUIDString) else {
            return false
        }
        purgeCustomSpaceData(spaceId: spaceId, deleteSpace: true)
        JBLog("SPACE", "Deleted custom space id=\(profile.id) name=\(profile.displayName) uuid=\(uuid)")
        return true
    }

    func purgeCustomSpaceData(spaceId: String, deleteSpace: Bool) {
        guard let profile = config.spaceProfile(for: spaceId),
              profile.isCustom,
              let uuid = SpaceProfile.normalizedValidUUIDString(profile.isolatedUUIDString) else {
            return
        }

        let victims = config.tabs.filter { $0.spaceId == spaceId }
        let victimIds = Set(victims.map { $0.id })
        var victimPIDs: [NSNumber] = []

        for tab in victims {
            let tid = tab.id
            if tid == currentTab?.id {
                cancelPendingPostLoadHeavyTrim()
                resetKeyboardZoomTracking()
                resetRotationZoomTracking()
            }
            TabSnapshotStore.shared.remove(forTabId: tid)
            victimPIDs.append(contentsOf: destroyWebViewCollectingVictims(forTabId: tid, flushPool: false))
            purgeDeadTabTracking(forTabId: tid)
        }
        popupOpenerTabIds = popupOpenerTabIds.filter {
            !victimIds.contains($0.key) && !victimIds.contains($0.value)
        }
        downloadOriginTabIds = downloadOriginTabIds.filter { !victimIds.contains($0.value) }
        reapVictimPIDsAsync(victimPIDs)

        config.tabs.removeAll { $0.spaceId == spaceId }
        config.selectedTabIdsBySpace.removeValue(forKey: spaceId)

        // Release strong DataStore reference BEFORE invoking WebKit store purge (prevents store lock/leak)
        let removedStore = isolatedDataStores.removeValue(forKey: spaceId)
        clearStoreKnownCookieState(for: spaceId, store: removedStore)

        if deleteSpace {
            var list = config.effectiveSpaces
            list.removeAll { $0.id == spaceId }
            config.spaces = list
            if config.activeSpaceId == spaceId {
                config.activeSpaceId = SpaceProfile.standardID
            }
            config.enqueuePendingPurgeUUID(uuid)
        }

        if deleteSpace {
            ensureValidSelection(in: config.activeSpaceId)
        } else {
            ensureValidSelection(in: spaceId)
            if config.activeSpaceId != spaceId {
                ensureValidSelection(in: config.activeSpaceId)
            }
        }
        config.save(immediate: true)
        renderActiveTab(keepHibernatedStandby: true)

        JBBridgePurgeIsolatedDataStore(uuid, JBStoragePaths.isolatedStoresFallbackDir) { [weak self] succeeded, detail in
            let detailStr = detail ?? "-"
            JBLog("SPACE", "Purge isolated store uuid=\(uuid) ok=\(succeeded) detail=\(detailStr)")
            guard let self = self else { return }
            if deleteSpace && succeeded {
                self.config.removePendingPurgeUUID(uuid)
                self.config.save()
            }
        }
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

    func presentSystemShare(items: [Any]) {
        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        let act = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = act.popoverPresentationController {
            if presenter === self {
                pop.sourceView = addressBar
                pop.sourceRect = addressBar.bounds
            } else {
                pop.sourceView = presenter.view
                pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: 64, width: 1, height: 1)
                pop.permittedArrowDirections = []
            }
        }
        presenter.present(act, animated: true)
    }

    func promptAndInstallUserscript(from url: URL) {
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
}
