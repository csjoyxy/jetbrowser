import Foundation

// MARK: - Pure Incognito Privacy Lock & Background Shield State Machine (Foundation-Only)

enum PrivacyOverlayVisualMode: Equatable {
    case hidden
    case passiveShield
    case incognitoLockPrompt
}

enum PrivacyShieldScope: String, Equatable {
    case incognitoOnly = "incognito_only"
    case always = "always"
    case off = "off"
}

enum PrivacyAuthOutcome: Equatable {
    case succeeded
    case failedOrCancelled
}

struct PrivacyTransitionResult: Equatable {
    let overlayMode: PrivacyOverlayVisualMode
    let shouldTriggerAutoAuth: Bool
    let shouldAnimateHide: Bool
}

struct IncognitoLockStateMachine {
    private(set) var isIncognitoUnlocked: Bool = false
    private(set) var isAuthenticating: Bool = false
    private(set) var awaitingManualRetry: Bool = false
    private(set) var overlayMode: PrivacyOverlayVisualMode = .hidden

    init() {}

    func requiresAuthToEnterIncognito(lockEnabled: Bool) -> Bool {
        lockEnabled && !isIncognitoUnlocked
    }

    mutating func beginAuthentication() -> Bool {
        if isAuthenticating {
            return false
        }
        isAuthenticating = true
        awaitingManualRetry = false
        return true
    }

    mutating func endAuxiliaryAuthentication() {
        isAuthenticating = false
    }

    mutating func completeAuthentication(
        _ outcome: PrivacyAuthOutcome,
        lockEnabled: Bool,
        isCurrentlyViewingIncognito: Bool
    ) -> PrivacyTransitionResult {
        isAuthenticating = false
        switch outcome {
        case .succeeded:
            isIncognitoUnlocked = true
            awaitingManualRetry = false
            overlayMode = .hidden
            return PrivacyTransitionResult(
                overlayMode: .hidden,
                shouldTriggerAutoAuth: false,
                shouldAnimateHide: true
            )
        case .failedOrCancelled:
            isIncognitoUnlocked = false
            if lockEnabled && isCurrentlyViewingIncognito {
                awaitingManualRetry = true
                overlayMode = .incognitoLockPrompt
                return PrivacyTransitionResult(
                    overlayMode: .incognitoLockPrompt,
                    shouldTriggerAutoAuth: false,
                    shouldAnimateHide: false
                )
            } else {
                awaitingManualRetry = false
                overlayMode = .hidden
                return PrivacyTransitionResult(
                    overlayMode: .hidden,
                    shouldTriggerAutoAuth: false,
                    shouldAnimateHide: false
                )
            }
        }
    }

    mutating func handleWillResignActive(
        lockEnabled: Bool,
        shieldScope: PrivacyShieldScope,
        isViewingIncognito: Bool
    ) -> PrivacyTransitionResult {
        if isAuthenticating {
            return PrivacyTransitionResult(
                overlayMode: overlayMode,
                shouldTriggerAutoAuth: false,
                shouldAnimateHide: false
            )
        }
        if lockEnabled && isViewingIncognito && !isIncognitoUnlocked {
            overlayMode = .incognitoLockPrompt
        } else if shieldScope == .always || (shieldScope == .incognitoOnly && isViewingIncognito) {
            overlayMode = .passiveShield
        } else {
            overlayMode = .hidden
        }
        return PrivacyTransitionResult(
            overlayMode: overlayMode,
            shouldTriggerAutoAuth: false,
            shouldAnimateHide: false
        )
    }

    mutating func handleDidEnterBackground(
        lockEnabled: Bool,
        shieldScope: PrivacyShieldScope,
        isViewingIncognito: Bool
    ) -> PrivacyTransitionResult {
        if lockEnabled {
            isIncognitoUnlocked = false
            awaitingManualRetry = false
        }
        if lockEnabled && isViewingIncognito {
            overlayMode = .incognitoLockPrompt
        } else if shieldScope == .always || (shieldScope == .incognitoOnly && isViewingIncognito) {
            overlayMode = .passiveShield
        } else {
            overlayMode = .hidden
        }
        return PrivacyTransitionResult(
            overlayMode: overlayMode,
            shouldTriggerAutoAuth: false,
            shouldAnimateHide: false
        )
    }

    mutating func handleDidBecomeActive(
        lockEnabled: Bool,
        isViewingIncognito: Bool
    ) -> PrivacyTransitionResult {
        if isAuthenticating {
            return PrivacyTransitionResult(
                overlayMode: overlayMode,
                shouldTriggerAutoAuth: false,
                shouldAnimateHide: false
            )
        }
        if lockEnabled && isViewingIncognito && !isIncognitoUnlocked {
            overlayMode = .incognitoLockPrompt
            let autoAuth = !awaitingManualRetry
            return PrivacyTransitionResult(
                overlayMode: .incognitoLockPrompt,
                shouldTriggerAutoAuth: autoAuth,
                shouldAnimateHide: false
            )
        } else {
            let wasVisible = (overlayMode != .hidden)
            overlayMode = .hidden
            awaitingManualRetry = false
            return PrivacyTransitionResult(
                overlayMode: .hidden,
                shouldTriggerAutoAuth: false,
                shouldAnimateHide: wasVisible
            )
        }
    }

    mutating func didLeaveIncognitoSpace() -> PrivacyTransitionResult {
        isIncognitoUnlocked = false
        awaitingManualRetry = false
        if overlayMode == .incognitoLockPrompt {
            overlayMode = .hidden
            return PrivacyTransitionResult(
                overlayMode: .hidden,
                shouldTriggerAutoAuth: false,
                shouldAnimateHide: false
            )
        }
        return PrivacyTransitionResult(
            overlayMode: overlayMode,
            shouldTriggerAutoAuth: false,
            shouldAnimateHide: false
        )
    }

    mutating func applyLockSettingChanged(
        enabled: Bool,
        isCurrentlyViewingIncognito: Bool
    ) -> PrivacyTransitionResult {
        if enabled {
            isIncognitoUnlocked = isCurrentlyViewingIncognito
            awaitingManualRetry = false
        } else {
            isIncognitoUnlocked = false
            awaitingManualRetry = false
            if overlayMode == .incognitoLockPrompt {
                overlayMode = .hidden
            }
        }
        return PrivacyTransitionResult(
            overlayMode: overlayMode,
            shouldTriggerAutoAuth: false,
            shouldAnimateHide: false
        )
    }
}

// MARK: - iOS Runtime Privacy Lock Coordinator & Dedicated Overlay Window

#if canImport(UIKit) && canImport(LocalAuthentication)
import UIKit
import LocalAuthentication

final class PrivacyShieldViewController: UIViewController {
    var onTapUnlock: (() -> Void)?
    var onTapFallbackStandard: (() -> Void)?

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let contentStack = UIStackView()
    private let badgeContainer = UIView()
    private let symbolView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let buttonsStack = UIStackView()
    private let unlockButton = UIButton(type: .system)
    private let fallbackButton = UIButton(type: .system)

    private var currentMode: PrivacyOverlayVisualMode = .passiveShield

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        blurView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blurView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.alignment = .center
        contentStack.spacing = 12
        view.addSubview(contentStack)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.layer.cornerRadius = 34
        badgeContainer.layer.cornerCurve = .continuous
        badgeContainer.layer.borderWidth = 1.0
        badgeContainer.addSubview(symbolView)

        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.contentMode = .scaleAspectFit
        symbolView.tintColor = .systemPurple

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .systemFont(ofSize: 14, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0

        unlockButton.translatesAutoresizingMaskIntoConstraints = false
        unlockButton.setTitle("面容 ID / 密码解锁", for: .normal)
        unlockButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        unlockButton.setTitleColor(.white, for: .normal)
        unlockButton.backgroundColor = .systemPurple
        unlockButton.layer.cornerRadius = 22
        unlockButton.layer.cornerCurve = .continuous
        unlockButton.contentEdgeInsets = UIEdgeInsets(top: 12, left: 26, bottom: 12, right: 26)
        unlockButton.addTarget(self, action: #selector(handleUnlockTapped), for: .touchUpInside)

        fallbackButton.translatesAutoresizingMaskIntoConstraints = false
        fallbackButton.setTitle("返回默认空间", for: .normal)
        fallbackButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        fallbackButton.setTitleColor(.label, for: .normal)
        fallbackButton.layer.cornerRadius = 20
        fallbackButton.layer.cornerCurve = .continuous
        fallbackButton.layer.borderWidth = 1.0
        fallbackButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 22, bottom: 10, right: 22)
        fallbackButton.addTarget(self, action: #selector(handleFallbackTapped), for: .touchUpInside)

        buttonsStack.translatesAutoresizingMaskIntoConstraints = false
        buttonsStack.axis = .vertical
        buttonsStack.alignment = .fill
        buttonsStack.spacing = 10
        buttonsStack.addArrangedSubview(unlockButton)
        buttonsStack.addArrangedSubview(fallbackButton)

        contentStack.addArrangedSubview(badgeContainer)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(subtitleLabel)
        contentStack.addArrangedSubview(buttonsStack)
        contentStack.setCustomSpacing(18, after: badgeContainer)
        contentStack.setCustomSpacing(24, after: subtitleLabel)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: view.topAnchor),
            blurView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            contentStack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -10),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: 320),

            badgeContainer.widthAnchor.constraint(equalToConstant: 68),
            badgeContainer.heightAnchor.constraint(equalToConstant: 68),

            symbolView.centerXAnchor.constraint(equalTo: badgeContainer.centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor),
            symbolView.widthAnchor.constraint(equalToConstant: 34),
            symbolView.heightAnchor.constraint(equalToConstant: 34),

            unlockButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            fallbackButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            buttonsStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 210)
        ])

        refreshDynamicColors()
        apply(mode: currentMode)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshDynamicColors()
    }

    func apply(mode: PrivacyOverlayVisualMode) {
        currentMode = mode
        guard isViewLoaded else { return }

        let symCfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
        switch mode {
        case .incognitoLockPrompt:
            symbolView.image = UIImage(systemName: "lock.shield.fill", withConfiguration: symCfg)
            titleLabel.text = "无痕隐私空间已锁定"
            subtitleLabel.text = "使用面容 ID 或设备密码验证后继续浏览"
            buttonsStack.isHidden = false
        case .passiveShield, .hidden:
            symbolView.image = UIImage(systemName: "eye.slash.fill", withConfiguration: symCfg)
            titleLabel.text = "JetBrowser 隐私保护中"
            subtitleLabel.text = "后台切换时已自动隐藏当前页面"
            buttonsStack.isHidden = true
        }
        refreshDynamicColors()
    }

    private func refreshDynamicColors() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        badgeContainer.backgroundColor = UIColor.systemPurple.withAlphaComponent(isDark ? 0.24 : 0.14)
        badgeContainer.layer.borderColor = UIColor.systemPurple.withAlphaComponent(isDark ? 0.45 : 0.30).cgColor
        fallbackButton.backgroundColor = UIColor.secondarySystemFill.withAlphaComponent(isDark ? 0.85 : 0.90)
        fallbackButton.layer.borderColor = UIColor.separator.withAlphaComponent(isDark ? 0.40 : 0.28).cgColor
    }

    @objc private func handleUnlockTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onTapUnlock?()
    }

    @objc private func handleFallbackTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapFallbackStandard?()
    }
}

final class PrivacyLockManager {
    static let shared = PrivacyLockManager()

    var hostWindowProvider: (() -> UIWindow?)?
    var isIncognitoLockEnabledProvider: (() -> Bool)?
    var shieldScopeProvider: (() -> PrivacyShieldScope)?
    var isViewingIncognitoProvider: (() -> Bool)?
    var onUnlockedInPlace: (() -> Void)?
    var onRequestFallbackToStandardSpace: (() -> Void)?

    private var stateMachine = IncognitoLockStateMachine()
    private var overlayWindow: UIWindow?

    private lazy var shieldVC: PrivacyShieldViewController = {
        let vc = PrivacyShieldViewController()
        vc.onTapUnlock = { [weak self] in
            self?.requestIncognitoAccess(reason: "manual_unlock") { _ in }
        }
        vc.onTapFallbackStandard = { [weak self] in
            self?.onRequestFallbackToStandardSpace?()
        }
        return vc
    }()

    private init() {}

    static func canEvaluateDeviceOwnerAuthentication() -> Bool {
        let context = LAContext()
        var err: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    var isIncognitoLockOverlayVisible: Bool {
        stateMachine.overlayMode == .incognitoLockPrompt
    }

    var isIncognitoAccessBlockedNow: Bool {
        (isIncognitoLockEnabledProvider?() ?? false) && !stateMachine.isIncognitoUnlocked
    }

    func requestIncognitoAccess(reason: String, completion: @escaping (Bool) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.requestIncognitoAccess(reason: reason, completion: completion)
            }
            return
        }

        let lockEnabled = isIncognitoLockEnabledProvider?() ?? false
        let isViewingIncognito = isViewingIncognitoProvider?() ?? false

        if !lockEnabled || !stateMachine.requiresAuthToEnterIncognito(lockEnabled: lockEnabled) {
            completion(true)
            return
        }

        if !Self.canEvaluateDeviceOwnerAuthentication() {
            JBLog("PRIVACY", "auth_bypass_unavailable source=\(reason)")
            let res = stateMachine.completeAuthentication(
                .succeeded,
                lockEnabled: lockEnabled,
                isCurrentlyViewingIncognito: isViewingIncognito
            )
            applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
            if isViewingIncognito {
                onUnlockedInPlace?()
            }
            completion(true)
            return
        }

        guard stateMachine.beginAuthentication() else {
            JBLogVerbose("PRIVACY", "auth_dedup source=\(reason)")
            completion(false)
            return
        }

        let context = LAContext()
        context.localizedFallbackTitle = "使用设备密码"
        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "解锁无痕隐私空间"
        ) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self = self else {
                    completion(false)
                    return
                }
                let errCode = (error as NSError?)?.code ?? 0
                JBLog("PRIVACY", "auth_result source=\(reason) ok=\(success) code=\(errCode)")
                let curLockEnabled = self.isIncognitoLockEnabledProvider?() ?? false
                let curViewingIncog = self.isViewingIncognitoProvider?() ?? false
                let res = self.stateMachine.completeAuthentication(
                    success ? .succeeded : .failedOrCancelled,
                    lockEnabled: curLockEnabled,
                    isCurrentlyViewingIncognito: curViewingIncog
                )
                self.applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
                if success && curViewingIncog {
                    self.onUnlockedInPlace?()
                }
                completion(success)
            }
        }
    }

    func authenticateForDisablingLock(completion: @escaping (Bool) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.authenticateForDisablingLock(completion: completion)
            }
            return
        }

        if !Self.canEvaluateDeviceOwnerAuthentication() {
            JBLog("PRIVACY", "disable_lock_bypass_unavailable")
            completion(true)
            return
        }

        guard stateMachine.beginAuthentication() else {
            JBLogVerbose("PRIVACY", "disable_lock_auth_dedup")
            completion(false)
            return
        }

        let context = LAContext()
        context.localizedFallbackTitle = "使用设备密码"
        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "验证身份以关闭无痕空间锁"
        ) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self = self else {
                    completion(false)
                    return
                }
                let errCode = (error as NSError?)?.code ?? 0
                JBLog("PRIVACY", "disable_lock_auth_result ok=\(success) code=\(errCode)")
                self.stateMachine.endAuxiliaryAuthentication()
                completion(success)
            }
        }
    }

    func handleWillResignActive() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.handleWillResignActive() }
            return
        }
        let lockEnabled = isIncognitoLockEnabledProvider?() ?? false
        let shieldScope = shieldScopeProvider?() ?? .incognitoOnly
        let isViewingIncog = isViewingIncognitoProvider?() ?? false
        let res = stateMachine.handleWillResignActive(
            lockEnabled: lockEnabled,
            shieldScope: shieldScope,
            isViewingIncognito: isViewingIncog
        )
        applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
        JBLogVerbose(
            "PRIVACY",
            "will_resign_active mode=\(overlayModeTag(res.overlayMode)) lock=\(lockEnabled) scope=\(shieldScope.rawValue) incog=\(isViewingIncog)"
        )
    }

    func handleDidEnterBackground() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.handleDidEnterBackground() }
            return
        }
        let lockEnabled = isIncognitoLockEnabledProvider?() ?? false
        let shieldScope = shieldScopeProvider?() ?? .incognitoOnly
        let isViewingIncog = isViewingIncognitoProvider?() ?? false
        let res = stateMachine.handleDidEnterBackground(
            lockEnabled: lockEnabled,
            shieldScope: shieldScope,
            isViewingIncognito: isViewingIncog
        )
        applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
        JBLogVerbose(
            "PRIVACY",
            "did_enter_bg mode=\(overlayModeTag(res.overlayMode)) lock=\(lockEnabled) scope=\(shieldScope.rawValue) incog=\(isViewingIncog)"
        )
    }

    func handleDidBecomeActive() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.handleDidBecomeActive() }
            return
        }
        let lockEnabled = isIncognitoLockEnabledProvider?() ?? false
        let isViewingIncog = isViewingIncognitoProvider?() ?? false
        let res = stateMachine.handleDidBecomeActive(
            lockEnabled: lockEnabled,
            isViewingIncognito: isViewingIncog
        )
        applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
        JBLogVerbose(
            "PRIVACY",
            "did_become_active mode=\(overlayModeTag(res.overlayMode)) autoAuth=\(res.shouldTriggerAutoAuth) lock=\(lockEnabled) incog=\(isViewingIncog)"
        )
        if res.shouldTriggerAutoAuth {
            requestIncognitoAccess(reason: "bg_return") { _ in }
        }
    }

    func didLeaveIncognitoSpace() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.didLeaveIncognitoSpace() }
            return
        }
        let res = stateMachine.didLeaveIncognitoSpace()
        applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
        JBLogVerbose("PRIVACY", "left_incognito mode=\(overlayModeTag(res.overlayMode))")
    }

    func applyLockSettingChanged(enabled: Bool) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.applyLockSettingChanged(enabled: enabled) }
            return
        }
        let isViewingIncog = isViewingIncognitoProvider?() ?? false
        let res = stateMachine.applyLockSettingChanged(
            enabled: enabled,
            isCurrentlyViewingIncognito: isViewingIncog
        )
        applyOverlayMode(res.overlayMode, animatedHide: res.shouldAnimateHide)
        JBLog("PRIVACY", "lock_setting_changed enabled=\(enabled) incog=\(isViewingIncog) unlocked=\(stateMachine.isIncognitoUnlocked)")
    }

    private func ensureOverlayWindow() -> UIWindow {
        if let existing = overlayWindow {
            if existing.windowScene == nil, let scene = hostWindowProvider?()?.windowScene {
                existing.windowScene = scene
            }
            return existing
        }
        let win: UIWindow
        if let scene = hostWindowProvider?()?.windowScene {
            win = UIWindow(windowScene: scene)
        } else {
            win = UIWindow(frame: UIScreen.main.bounds)
        }
        win.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 10)
        win.backgroundColor = .clear
        win.rootViewController = shieldVC
        win.isHidden = true
        overlayWindow = win
        return win
    }

    private func applyOverlayMode(_ mode: PrivacyOverlayVisualMode, animatedHide: Bool) {
        switch mode {
        case .passiveShield, .incognitoLockPrompt:
            let win = ensureOverlayWindow()
            win.layer.removeAllAnimations()
            win.alpha = 1.0
            win.isUserInteractionEnabled = (mode == .incognitoLockPrompt)
            shieldVC.apply(mode: mode)
            win.isHidden = false
        case .hidden:
            guard let win = overlayWindow, !win.isHidden else { return }
            if animatedHide {
                win.isUserInteractionEnabled = false
                UIView.animate(
                    withDuration: 0.18,
                    delay: 0,
                    options: [.curveEaseOut, .beginFromCurrentState],
                    animations: {
                        win.alpha = 0
                    },
                    completion: { [weak self] _ in
                        guard let self = self, self.stateMachine.overlayMode == .hidden else { return }
                        win.isHidden = true
                        win.alpha = 1.0
                    }
                )
            } else {
                win.layer.removeAllAnimations()
                win.isHidden = true
                win.alpha = 1.0
            }
        }
    }

    private func overlayModeTag(_ mode: PrivacyOverlayVisualMode) -> String {
        switch mode {
        case .hidden: return "hidden"
        case .passiveShield: return "passive"
        case .incognitoLockPrompt: return "lock_prompt"
        }
    }
}
#endif
