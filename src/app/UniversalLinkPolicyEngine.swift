import Foundation

enum UniversalLinkPolicy: String, Codable, CaseIterable {
    case ask = "ask"
    case webOnly = "web_only"
    case openApp = "open_app"

    var displayName: String {
        switch self {
        case .ask: return "每次询问（推荐）"
        case .webOnly: return "始终网页打开"
        case .openApp: return "直接跳转 App"
        }
    }
}

enum SiteUniversalLinkOverride: String, Equatable, CaseIterable {
    case inherit = "inherit"
    case ask = "ask"
    case web = "web"
    case app = "app"

    var displayName: String {
        switch self {
        case .inherit: return "跟随全局"
        case .ask: return "每次询问"
        case .web: return "始终网页"
        case .app: return "始终 App"
        }
    }

    var storageRawValue: String? {
        switch self {
        case .inherit: return nil
        case .ask: return "ask"
        case .web: return "web"
        case .app: return "app"
        }
    }

    static func fromStorage(_ raw: String?) -> SiteUniversalLinkOverride {
        guard let raw = raw else { return .inherit }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "ask": return .ask
        case "web": return .web
        case "app": return .app
        default: return .inherit
        }
    }

    var nextCycled: SiteUniversalLinkOverride {
        switch self {
        case .inherit: return .web
        case .web: return .app
        case .app: return .ask
        case .ask: return .inherit
        }
    }
}

struct UniversalLinkAppCandidate: Equatable {
    let bundleId: String
    let appName: String
    let isWebBrowser: Bool
    let isEnabled: Bool

    init(
        bundleId: String,
        appName: String,
        isWebBrowser: Bool = false,
        isEnabled: Bool = true
    ) {
        self.bundleId = bundleId
        self.appName = appName
        self.isWebBrowser = isWebBrowser
        self.isEnabled = isEnabled
    }
}

enum UniversalLinkProbeFilter {
    static func selectThirdPartyApp(
        from candidates: [UniversalLinkAppCandidate],
        selfBundleId: String = "com.lili.jetbrowser"
    ) -> UniversalLinkAppCandidate? {
        let normalizedSelf = selfBundleId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for candidate in candidates {
            guard candidate.isEnabled else { continue }
            guard !candidate.isWebBrowser else { continue }
            let trimmedBundleId = candidate.bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBundleId.isEmpty else { continue }
            let lowerBundleId = trimmedBundleId.lowercased()
            if !normalizedSelf.isEmpty && lowerBundleId == normalizedSelf {
                continue
            }
            if lowerBundleId == "com.apple.mobilesafari" {
                continue
            }
            let trimmedName = candidate.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = trimmedName.isEmpty ? trimmedBundleId : trimmedName
            return UniversalLinkAppCandidate(
                bundleId: trimmedBundleId,
                appName: resolvedName,
                isWebBrowser: false,
                isEnabled: true
            )
        }
        return nil
    }
}

enum UniversalLinkNavigationKind: Equatable {
    case linkActivated
    case redirectAfterUserClick
    case windowOpenPopup
    case programmatic
    case reload
    case backForward
    case formSubmit
    case other
}

enum UniversalLinkDecision: Equatable {
    case passThroughOriginalAllow
    case allowWithoutAppLink(reason: String)
    case probeAndPrompt
    case allowAppLinkDirectly
}

struct UniversalLinkNavContext: Equatable {
    let isMainFrame: Bool
    let schemeLower: String
    let isOneShotFallbackWebLoad: Bool
    let isProgrammaticLoad: Bool
    let navKind: UniversalLinkNavigationKind
    let sourceScopeDomain: String
    let targetScopeDomain: String
    let tabWebStayScopeDomain: String
    let globalPolicy: UniversalLinkPolicy
    let siteOverrideRaw: String?
    let isCurrentActiveWebView: Bool
    let hasPresentedModal: Bool
    let isIncognitoLockOverlayVisible: Bool
}

enum UniversalLinkPolicyEngine {
    static let defaultAutoCustomSchemeSuppressSeconds: Double = 10.0
    static let recentUserLinkRedirectWindowSeconds: Double = 4.0
    /// Calibrated from Builds 81-84 [PROBE-UL] (probes=21, hits=0, misses=21, timeouts=5/23.8%,
    /// warm replies 15/21 <= 47ms, 1 cold miss=234ms, maxMs=316ms under 300ms cap).
    /// Reduced 300ms -> 200ms to cut stalled-swcd tap freeze by 33% while keeping >4x headroom over warm replies.
    static let probeTimeoutMs: Int = 200

    static func effectivePolicy(
        global: UniversalLinkPolicy,
        siteOverrideRaw: String?
    ) -> UniversalLinkPolicy {
        switch SiteUniversalLinkOverride.fromStorage(siteOverrideRaw) {
        case .inherit:
            return global
        case .ask:
            return .ask
        case .web:
            return .webOnly
        case .app:
            return .openApp
        }
    }

    static func evaluateNavigation(_ ctx: UniversalLinkNavContext) -> UniversalLinkDecision {
        guard ctx.isMainFrame && ctx.schemeLower.lowercased() == "https" else {
            return .passThroughOriginalAllow
        }

        if ctx.isOneShotFallbackWebLoad {
            return .allowWithoutAppLink(reason: "open_failed_fallback")
        }

        if ctx.isProgrammaticLoad {
            return .passThroughOriginalAllow
        }

        switch ctx.navKind {
        case .linkActivated, .redirectAfterUserClick, .windowOpenPopup:
            break
        case .reload, .backForward, .formSubmit, .programmatic, .other:
            return .passThroughOriginalAllow
        }

        let sourceScope = ctx.sourceScopeDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetScope = ctx.targetScopeDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let stayScope = ctx.tabWebStayScopeDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if !sourceScope.isEmpty && !targetScope.isEmpty && sourceScope == targetScope {
            return .passThroughOriginalAllow
        }

        if !stayScope.isEmpty && !targetScope.isEmpty && stayScope == targetScope {
            return .allowWithoutAppLink(reason: "tab_web_stay")
        }

        let effective = effectivePolicy(global: ctx.globalPolicy, siteOverrideRaw: ctx.siteOverrideRaw)
        switch effective {
        case .webOnly:
            return .allowWithoutAppLink(reason: "policy_web_only")
        case .openApp:
            return .allowAppLinkDirectly
        case .ask:
            if !ctx.isCurrentActiveWebView || ctx.hasPresentedModal || ctx.isIncognitoLockOverlayVisible {
                return .allowWithoutAppLink(reason: "ui_busy")
            }
            return .probeAndPrompt
        }
    }

    static func isWithinRecentUserLinkRedirectWindow(
        nowUptime: Double,
        clickUptime: Double?
    ) -> Bool {
        guard let click = clickUptime, nowUptime >= click else {
            return false
        }
        return (nowUptime - click) <= recentUserLinkRedirectWindowSeconds
    }

    static func shouldSuppressAutoCustomScheme(
        nowUptime: Double,
        suppressedUntilUptime: Double?,
        isExplicitUserLinkTap: Bool
    ) -> Bool {
        guard !isExplicitUserLinkTap, let until = suppressedUntilUptime else {
            return false
        }
        return nowUptime <= until
    }

    static func shouldReclaimZombiePopupTab(
        hasCommittedBackForwardItem: Bool,
        hasPopupOpener: Bool
    ) -> Bool {
        !hasCommittedBackForwardItem && hasPopupOpener
    }

    static func canPersistSiteOverride(isIncognito: Bool) -> Bool {
        !isIncognito
    }

    static func sanitizedLogHost(_ host: String, isIncognito: Bool) -> String {
        if isIncognito {
            return "incognito"
        }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "-" : trimmed
    }
}
