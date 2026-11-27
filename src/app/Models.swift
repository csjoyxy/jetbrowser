import Foundation
import UIKit
import Security

enum JBConstants {
    static let dataDir = "/var/mobile/Library/JetBrowser"
    static let configPath = "/var/mobile/Library/JetBrowser/config.json"
    static let pilotDir = "/var/mobile/Library/JetPilot"
    static let sharedPidPath = "/var/mobile/Library/JetPilot/jetbrowser_pids.txt"

    static let defaultBand = 85
    static let defaultMaxMB = 450
    static let defaultIdleDetachSeconds = 45
    static let defaultIdleHibernateMinutes = 30
    static let allowedIdleHibernateMinutes = [0, 10, 20, 30, 60]
    static let minTabBand = 30
    static let maxTabBand = 92
    static let maxHistoryCount = 500
    static let maxLiveWebViewsOn4GB = 6

    static let profile1UUID = "4A91B2C0-1111-4A00-9000-000000000001"
    static let profile2UUID = "4A91B2C0-2222-4A00-9000-000000000002"

    static let appearanceInherit = "inherit"
    static let appearanceSystem = "system"
    static let appearanceLight = "light"
    static let appearanceDark = "dark"

    static let lockdownAuto = "auto"
    static let lockdownExempt = "exempt"
    static let lockdownEnforce = "enforce"

    static let tabLockdownInherit = "inherit"
    static let tabLockdownExempt = "exempt"
    static let tabLockdownEnforce = "enforce"

    static let purifierInherit = "inherit"
    static let purifierEnabled = "enabled"
    static let purifierDisabled = "disabled"
}

enum BrowserSpace: String, CaseIterable, Codable, Identifiable {
    case defaultSpace = "default"
    case profile1 = "profile_1"
    case profile2 = "profile_2"
    case incognito = "incognito"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .defaultSpace: return "默认"
        case .profile1: return "分身 1"
        case .profile2: return "分身 2"
        case .incognito: return "无痕"
        }
    }

    var fullTitle: String {
        switch self {
        case .defaultSpace: return "默认空间"
        case .profile1: return "分身空间 1"
        case .profile2: return "分身空间 2"
        case .incognito: return "无痕隐私空间"
        }
    }

    var symbolName: String {
        switch self {
        case .defaultSpace: return "globe"
        case .profile1: return "person.crop.circle"
        case .profile2: return "person.crop.circle.badge.checkmark"
        case .incognito: return "eye.slash.fill"
        }
    }

    var storeIdentifier: String? {
        switch self {
        case .defaultSpace, .incognito: return nil
        case .profile1: return JBConstants.profile1UUID
        case .profile2: return JBConstants.profile2UUID
        }
    }

    var isIncognito: Bool {
        self == .incognito
    }
}

enum UserAgentMode: String, CaseIterable, Codable, Identifiable {
    case autoSafari18 = "safari18"
    case macDesktop = "mac"
    case ios16Native = "ios16"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .autoSafari18: return "现代 Safari 18.4"
        case .macDesktop: return "桌面端 Mac"
        case .ios16Native: return "原生 iOS 16.4"
        }
    }

    var shortName: String {
        switch self {
        case .autoSafari18: return "iOS 18.4"
        case .macDesktop: return "Mac 桌面"
        case .ios16Native: return "iOS 16.4"
        }
    }
}

enum AddressBarPosition: String, CaseIterable, Codable, Identifiable {
    case bottom = "bottom"
    case top = "top"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bottom: return "底部悬浮地址栏（单手推荐）"
        case .top: return "顶部经典地址栏"
        }
    }
}

enum SearchEngineKind: String, CaseIterable, Codable, Identifiable {
    case google = "google"
    case bing = "bing"
    case duckduckgo = "duckduckgo"
    case baidu = "baidu"
    case custom = "custom"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .bing: return "Bing"
        case .duckduckgo: return "DuckDuckGo"
        case .baidu: return "百度"
        case .custom: return "自定义引擎"
        }
    }

    func templateURL(customTemplate: String) -> String {
        switch self {
        case .google: return "https://www.google.com/search?q=%s"
        case .bing: return "https://www.bing.com/search?q=%s"
        case .duckduckgo: return "https://duckduckgo.com/?q=%s"
        case .baidu: return "https://www.baidu.com/s?wd=%s"
        case .custom:
            let trimmed = customTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.contains("%s") ? trimmed : "https://www.google.com/search?q=%s"
        }
    }

    func searchURL(for query: String, customTemplate: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let tpl = templateURL(customTemplate: customTemplate)
        return URL(string: tpl.replacingOccurrences(of: "%s", with: encoded))
    }
}

enum JBLockdownHelper {
    static func normalizeGlobal(_ raw: String?) -> String {
        guard let raw = raw else { return JBConstants.lockdownExempt }
        if raw == JBConstants.lockdownAuto || raw == JBConstants.lockdownExempt || raw == JBConstants.lockdownEnforce {
            return raw
        }
        return JBConstants.lockdownExempt
    }

    static func normalizeTab(_ raw: String?) -> String {
        guard let raw = raw else { return JBConstants.tabLockdownInherit }
        if raw == JBConstants.tabLockdownExempt || raw == JBConstants.tabLockdownEnforce {
            return raw
        }
        return JBConstants.tabLockdownInherit
    }

    static func bridgeOverrideMode(for globalPolicy: String) -> Int32 {
        switch normalizeGlobal(globalPolicy) {
        case JBConstants.lockdownExempt: return 1
        case JBConstants.lockdownEnforce: return 2
        default: return 0
        }
    }
}

enum JBAppearanceHelper {
    static func normalizeGlobal(_ raw: String?) -> String {
        guard let raw = raw else { return JBConstants.appearanceSystem }
        if raw == JBConstants.appearanceLight || raw == JBConstants.appearanceDark {
            return raw
        }
        return JBConstants.appearanceSystem
    }

    static func uiStyle(for resolvedMode: String, fallback: UIUserInterfaceStyle = .unspecified) -> UIUserInterfaceStyle {
        switch resolvedMode {
        case JBConstants.appearanceLight: return .light
        case JBConstants.appearanceDark: return .dark
        default: return fallback
        }
    }
}

enum JBPriorityHelper {
    static func normalizeCustomBand(_ raw: Int?) -> Int {
        guard let raw = raw, raw > 0 else { return 0 }
        return min(JBConstants.maxTabBand, max(JBConstants.minTabBand, raw))
    }

    static func clampTabBand(_ band: Int) -> Int {
        return min(JBConstants.maxTabBand, max(JBConstants.minTabBand, band))
    }
}

enum JBURLHelper {
    static func normalize(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme, !scheme.isEmpty,
              let host = url.host, !host.isEmpty else {
            return ""
        }
        return trimmed
    }

    static func resolveInputToURL(
        _ raw: String,
        engine: SearchEngineKind,
        customTemplate: String
    ) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let lowerRange = trimmed.range(of: "://"), lowerRange.lowerBound > trimmed.startIndex {
            let prefix = String(trimmed[..<lowerRange.lowerBound]).lowercased()
            if prefix == "http" || prefix == "https" || prefix == "about" {
                if let url = URL(string: trimmed) {
                    return url
                }
            }
        }

        let noSpaces = !trimmed.contains(where: { $0.isWhitespace })
        if noSpaces {
            let looksLikeHost = trimmed.contains(".") || trimmed.lowercased().hasPrefix("localhost")
            if looksLikeHost, let url = URL(string: "https://" + trimmed), url.host != nil {
                return url
            }
        }

        return engine.searchURL(for: trimmed, customTemplate: customTemplate)
    }

    static func displayHost(_ urlString: String) -> String {
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else {
            return urlString
        }
        if host.hasPrefix("www.") && host.count > 4 {
            return String(host.dropFirst(4))
        }
        return host
    }

    static func hostKey(_ urlStr: String) -> String {
        return URL(string: normalize(urlStr))?.host?.lowercased() ?? ""
    }

    static func shortFingerprint(_ hex: String) -> String {
        if hex.count < 16 { return hex }
        return "\(hex.prefix(8))...\(hex.suffix(8))"
    }

    static func sanitizePersistedURL(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "about:blank",
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return ""
        }
        return trimmed
    }
}

struct BrowserTab: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var urlString: String
    var space: BrowserSpace
    var isPinned: Bool
    var isHibernated: Bool
    var scrollYRatio: Double
    var lastActiveAt: Date
    var uaMode: UserAgentMode
    var lockdownMode: String
    var purifierOverride: String
    var customBand: Int

    init(
        id: String = UUID().uuidString,
        title: String = "起始页",
        urlString: String = "",
        space: BrowserSpace = .defaultSpace,
        isPinned: Bool = false,
        isHibernated: Bool = false,
        scrollYRatio: Double = 0.0,
        lastActiveAt: Date = Date(),
        uaMode: UserAgentMode = .autoSafari18,
        lockdownMode: String = JBConstants.tabLockdownInherit,
        purifierOverride: String = JBConstants.purifierInherit,
        customBand: Int = 0
    ) {
        self.id = id
        self.title = title
        self.urlString = JBURLHelper.sanitizePersistedURL(urlString)
        self.space = space
        self.isPinned = isPinned
        self.isHibernated = isHibernated
        self.scrollYRatio = min(1.0, max(0.0, scrollYRatio))
        self.lastActiveAt = lastActiveAt
        self.uaMode = uaMode
        self.lockdownMode = JBLockdownHelper.normalizeTab(lockdownMode)
        self.purifierOverride = purifierOverride
        self.customBand = JBPriorityHelper.normalizeCustomBand(customBand)
    }

    var isStartPage: Bool {
        urlString.isEmpty
    }
}

struct HistoryEntry: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var urlString: String
    var visitedAt: Date

    init(id: String = UUID().uuidString, title: String, urlString: String, visitedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.visitedAt = visitedAt
    }
}

struct DownloadEntry: Identifiable, Codable, Equatable {
    var id: String
    var filename: String
    var sourceURL: String
    var localPath: String
    var byteCount: Int64
    var createdAt: Date
    var status: String

    init(
        id: String = UUID().uuidString,
        filename: String,
        sourceURL: String,
        localPath: String,
        byteCount: Int64 = 0,
        createdAt: Date = Date(),
        status: String = "downloading"
    ) {
        self.id = id
        self.filename = filename
        self.sourceURL = sourceURL
        self.localPath = localPath
        self.byteCount = byteCount
        self.createdAt = createdAt
        self.status = status
    }
}

struct ProcStatus: Equatable {
    var pid: Int32
    var band: Int
    var footprintMB: Int
    var stateTag: String

    func displayBadge(targetBand: Int, maxMB: Int) -> String {
        if stateTag == "OVER_MEM" || (maxMB > 0 && footprintMB > maxMB) {
            return "OVER_MEM"
        }
        if stateTag == "FG" || band >= targetBand || band >= 100 {
            return "OK"
        }
        return stateTag
    }

    static func parseHelperOutput(_ output: String) -> [Int32: ProcStatus] {
        var map: [Int32: ProcStatus] = [:]
        guard !output.isEmpty else { return map }
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            if parts.count < 2 { continue }
            let tag = parts[0]
            var pid: Int32 = 0
            var band: Int = -1
            var fp: Int = 0
            for kv in parts.dropFirst() {
                if kv.hasPrefix("pid="), let v = Int32(kv.dropFirst(4)) {
                    pid = v
                } else if kv.hasPrefix("after="), let v = Int(kv.dropFirst(6)) {
                    band = v
                } else if kv.hasPrefix("cur="), band < 0, let v = Int(kv.dropFirst(4)) {
                    band = v
                } else if kv.hasPrefix("fp="), let v = Int(kv.dropFirst(3)) {
                    fp = v
                }
            }
            if pid > 0 {
                map[pid] = ProcStatus(pid: pid, band: band, footprintMB: fp, stateTag: tag)
            }
        }
        return map
    }
}

struct MemoryTrimSummary: Equatable {
    var mode: String
    var beforeMB: Int
    var afterMB: Int
    var savedMB: Int
    var count: Int

    static func parseHelperOutput(_ output: String) -> MemoryTrimSummary? {
        guard !output.isEmpty else { return nil }
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("TRIM_SUM ") else { continue }
            var mode = "deep"
            var before = 0
            var after = 0
            var saved = 0
            var count = 0
            for kv in trimmed.components(separatedBy: .whitespaces).dropFirst() {
                if kv.hasPrefix("mode=") {
                    mode = String(kv.dropFirst(5))
                } else if kv.hasPrefix("before="), let v = Int(kv.dropFirst(7)) {
                    before = v
                } else if kv.hasPrefix("after="), let v = Int(kv.dropFirst(6)) {
                    after = v
                } else if kv.hasPrefix("saved="), let v = Int(kv.dropFirst(6)) {
                    saved = v
                } else if kv.hasPrefix("count="), let v = Int(kv.dropFirst(6)) {
                    count = v
                }
            }
            return MemoryTrimSummary(mode: mode, beforeMB: before, afterMB: after, savedMB: saved, count: count)
        }
        return nil
    }
}

enum JBKeychain {
    private static let service = "com.lili.jetbrowser.credentials"

    @discardableResult
    static func saveToken(_ token: String, account: String = "github_pat") -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteToken(account: account)
        }
        guard let data = trimmed.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    static func loadToken(account: String = "github_pat") -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    @discardableResult
    static func deleteToken(account: String = "github_pat") -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum BookmarkSyncMode: String, CaseIterable, Codable, Identifiable {
    case gist = "gist"
    case repo = "repo"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gist: return "GitHub Gist（最简私有同步）"
        case .repo: return "GitHub 仓库文件（对接 Floccus）"
        }
    }
}

enum RepoBookmarkFormat: String, CaseIterable, Codable, Identifiable {
    case xbel = "xbel"
    case html = "html"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xbel: return "XBEL (.xbel · Floccus 默认)"
        case .html: return "HTML (.html · Netscape 通用)"
        }
    }
}

struct BookmarkSyncSettings: Codable, Equatable {
    var enabled: Bool = false
    var mode: BookmarkSyncMode = .gist
    var gistId: String = ""
    var repoOwner: String = ""
    var repoName: String = ""
    var repoBranch: String = "main"
    var repoFilePath: String = "bookmarks.xbel"
    var repoFormat: RepoBookmarkFormat = .xbel
    var autoSyncEnabled: Bool = true
    var lastSyncAt: Date?
    var lastSyncMessage: String = ""
    var lastRemoteFileSHA: String = ""
}

private struct PersistedSession: Codable {
    var tabs: [BrowserTab]
    var activeTabIdBySpace: [String: String]
    var activeSpace: BrowserSpace
}

final class BrowserConfig: ObservableObject {
    @Published var addressBarPosition: AddressBarPosition = .bottom
    @Published var searchEngine: SearchEngineKind = .google
    @Published var customSearchTemplate: String = "https://www.google.com/search?q=%s"
    @Published var appearanceMode: String = JBConstants.appearanceSystem
    @Published var lockdownPolicy: String = JBConstants.lockdownExempt
    @Published var unlockWebKitFeatures: Bool = true
    @Published var defaultUAMode: UserAgentMode = .autoSafari18
    @Published var nativeUAFallbackHosts: [String] = []
    @Published var domPurifierEnabled: Bool = true
    @Published var blockUnrequestedPopups: Bool = true
    @Published var targetBand: Int = JBConstants.defaultBand
    @Published var maxMemoryMB: Int = JBConstants.defaultMaxMB
    @Published var idleDetachSeconds: Int = JBConstants.defaultIdleDetachSeconds
    @Published var idleHibernateMinutes: Int = JBConstants.defaultIdleHibernateMinutes
    @Published var autoMemoryTrimEnabled: Bool = true
    @Published var autoHibernateOnCriticalMemory: Bool = true
    @Published var debugLoggingEnabled: Bool = true
    @Published var trustedCerts: [String: String] = [:]
    @Published var bookmarkSync: BookmarkSyncSettings = BookmarkSyncSettings()

    @Published var tabs: [BrowserTab] = []
    @Published var activeSpace: BrowserSpace = .defaultSpace
    @Published var activeTabIdBySpace: [String: String] = [:]
    @Published var history: [HistoryEntry] = []
    @Published var downloads: [DownloadEntry] = []

    var selectedTabId: String {
        get { activeTabIdBySpace[activeSpace.rawValue] ?? "" }
        set { activeTabIdBySpace[activeSpace.rawValue] = newValue }
    }

    var currentTab: BrowserTab? {
        let sid = selectedTabId
        if let hit = tabs.first(where: { $0.id == sid && $0.space == activeSpace }) {
            return hit
        }
        return tabs.first(where: { $0.space == activeSpace })
    }

    func tabs(in space: BrowserSpace) -> [BrowserTab] {
        tabs.filter { $0.space == space }
    }

    func effectiveGlobalLockdownEnabled(systemLockdownEnabled: Bool, bypassIgnored: Bool) -> Bool {
        switch JBLockdownHelper.normalizeGlobal(lockdownPolicy) {
        case JBConstants.lockdownExempt:
            return false
        case JBConstants.lockdownEnforce:
            return true
        default:
            return bypassIgnored ? false : systemLockdownEnabled
        }
    }

    func effectiveTabLockdownEnabled(
        for tab: BrowserTab,
        systemLockdownEnabled: Bool,
        bypassIgnored: Bool
    ) -> Bool {
        switch JBLockdownHelper.normalizeTab(tab.lockdownMode) {
        case JBConstants.tabLockdownExempt:
            return false
        case JBConstants.tabLockdownEnforce:
            return true
        default:
            return effectiveGlobalLockdownEnabled(
                systemLockdownEnabled: systemLockdownEnabled,
                bypassIgnored: bypassIgnored
            )
        }
    }

    func effectivePurifierEnabled(for tab: BrowserTab) -> Bool {
        switch tab.purifierOverride {
        case JBConstants.purifierEnabled: return true
        case JBConstants.purifierDisabled: return false
        default: return domPurifierEnabled
        }
    }

    func effectiveUAMode(for tab: BrowserTab, host: String) -> UserAgentMode {
        if tab.uaMode != .autoSafari18 {
            return tab.uaMode
        }
        let low = host.lowercased()
        if !low.isEmpty && nativeUAFallbackHosts.contains(where: { low == $0 || low.hasSuffix("." + $0) }) {
            return .ios16Native
        }
        return defaultUAMode
    }

    func effectiveTabBand(for tab: BrowserTab) -> Int {
        let norm = JBPriorityHelper.normalizeCustomBand(tab.customBand)
        if norm > 0 { return norm }
        if tab.isPinned { return min(JBConstants.maxTabBand, max(88, targetBand)) }
        return JBPriorityHelper.clampTabBand(targetBand)
    }

    func computedGuardianBands(awakeTabs: [BrowserTab]) -> (auxBand: Int, hostBand: Int) {
        let maxTab = awakeTabs.map { effectiveTabBand(for: $0) }.max() ?? JBPriorityHelper.clampTabBand(targetBand)
        let aux = min(94, maxTab + 1)
        let host = min(95, max(targetBand, maxTab + 2))
        return (aux, host)
    }

    static func effectiveDir() -> String {
        let fm = FileManager.default
        if (try? fm.createDirectory(
            atPath: JBConstants.dataDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )) != nil {
            return JBConstants.dataDir
        }
        let docs = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first
        return docs ?? NSTemporaryDirectory()
    }

    static func effectiveConfigPath() -> String {
        let dir = effectiveDir()
        return (dir == JBConstants.dataDir)
            ? JBConstants.configPath
            : (dir as NSString).appendingPathComponent("config.json")
    }

    static func effectiveSessionPath() -> String {
        (effectiveDir() as NSString).appendingPathComponent("session.json")
    }

    static func effectiveHistoryPath() -> String {
        (effectiveDir() as NSString).appendingPathComponent("history.json")
    }

    static func effectiveDownloadsIndexPath() -> String {
        (effectiveDir() as NSString).appendingPathComponent("downloads.json")
    }

    static func effectiveDownloadsDir() -> String {
        let path = (effectiveDir() as NSString).appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
        return path
    }

    static func effectiveBgEpochPath() -> String {
        (effectiveDir() as NSString).appendingPathComponent("bg_epoch.txt")
    }

    static func effectiveFallbackDataStoresDir() -> String {
        (effectiveDir() as NSString).appendingPathComponent("DataStores")
    }

    static func load() -> BrowserConfig {
        let cfg = BrowserConfig()
        if let data = try? Data(contentsOf: URL(fileURLWithPath: effectiveConfigPath())),
           !data.isEmpty,
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let pos = root["addressBarPosition"] as? String, let parsed = AddressBarPosition(rawValue: pos) {
                cfg.addressBarPosition = parsed
            }
            if let se = root["searchEngine"] as? String, let parsed = SearchEngineKind(rawValue: se) {
                cfg.searchEngine = parsed
            }
            if let ct = root["customSearchTemplate"] as? String, !ct.isEmpty {
                cfg.customSearchTemplate = ct
            }
            if let am = root["appearanceMode"] as? String {
                cfg.appearanceMode = JBAppearanceHelper.normalizeGlobal(am)
            }
            if let lp = root["lockdownPolicy"] as? String {
                cfg.lockdownPolicy = JBLockdownHelper.normalizeGlobal(lp)
            }
            if let uw = (root["unlockWebKitFeatures"] as? NSNumber)?.boolValue ?? (root["unlockWebKitFeatures"] as? Bool) {
                cfg.unlockWebKitFeatures = uw
            }
            if let ua = root["defaultUAMode"] as? String, let parsed = UserAgentMode(rawValue: ua) {
                cfg.defaultUAMode = parsed
            }
            if let hosts = root["nativeUAFallbackHosts"] as? [String] {
                cfg.nativeUAFallbackHosts = hosts.map { $0.lowercased() }.filter { !$0.isEmpty }
            }
            if let dp = (root["domPurifierEnabled"] as? NSNumber)?.boolValue ?? (root["domPurifierEnabled"] as? Bool) {
                cfg.domPurifierEnabled = dp
            }
            if let bp = (root["blockUnrequestedPopups"] as? NSNumber)?.boolValue ?? (root["blockUnrequestedPopups"] as? Bool) {
                cfg.blockUnrequestedPopups = bp
            }
            if let b = (root["targetBand"] as? NSNumber)?.intValue ?? (root["targetBand"] as? Int),
               (30...95).contains(b) {
                cfg.targetBand = b
            }
            if let m = (root["maxMemoryMB"] as? NSNumber)?.intValue ?? (root["maxMemoryMB"] as? Int),
               (150...1200).contains(m) {
                cfg.maxMemoryMB = m
            }
            if let ids = (root["idleDetachSeconds"] as? NSNumber)?.intValue ?? (root["idleDetachSeconds"] as? Int),
               [0, 30, 45, 90, 180].contains(ids) {
                cfg.idleDetachSeconds = ids
            }
            if let im = (root["idleHibernateMinutes"] as? NSNumber)?.intValue ?? (root["idleHibernateMinutes"] as? Int),
               JBConstants.allowedIdleHibernateMinutes.contains(im) {
                cfg.idleHibernateMinutes = im
            }
            if let amt = (root["autoMemoryTrimEnabled"] as? NSNumber)?.boolValue ?? (root["autoMemoryTrimEnabled"] as? Bool) {
                cfg.autoMemoryTrimEnabled = amt
            }
            if let ahc = (root["autoHibernateOnCriticalMemory"] as? NSNumber)?.boolValue ?? (root["autoHibernateOnCriticalMemory"] as? Bool) {
                cfg.autoHibernateOnCriticalMemory = ahc
            }
            if let dl = (root["debugLoggingEnabled"] as? NSNumber)?.boolValue ?? (root["debugLoggingEnabled"] as? Bool) {
                cfg.debugLoggingEnabled = dl
            }
            if let rawCerts = root["trustedCerts"] as? [String: Any] {
                for (k, v) in rawCerts {
                    if let s = v as? String, s.count >= 32 {
                        cfg.trustedCerts[k.lowercased()] = s.uppercased()
                    }
                }
            }
            if let syncDict = root["bookmarkSync"] as? [String: Any],
               let syncData = try? JSONSerialization.data(withJSONObject: syncDict),
               let syncDecoded = try? JSONDecoder().decode(BookmarkSyncSettings.self, from: syncData) {
                cfg.bookmarkSync = syncDecoded
            }
        }

        cfg.loadSession()
        cfg.loadHistory()
        cfg.loadDownloads()
        return cfg
    }

    @discardableResult
    func save() -> Bool {
        var syncJSON: Any = [:]
        if let sd = try? JSONEncoder().encode(bookmarkSync),
           let obj = try? JSONSerialization.jsonObject(with: sd) {
            syncJSON = obj
        }
        let root: [String: Any] = [
            "addressBarPosition": addressBarPosition.rawValue,
            "searchEngine": searchEngine.rawValue,
            "customSearchTemplate": customSearchTemplate,
            "appearanceMode": JBAppearanceHelper.normalizeGlobal(appearanceMode),
            "lockdownPolicy": JBLockdownHelper.normalizeGlobal(lockdownPolicy),
            "unlockWebKitFeatures": unlockWebKitFeatures,
            "defaultUAMode": defaultUAMode.rawValue,
            "nativeUAFallbackHosts": nativeUAFallbackHosts,
            "domPurifierEnabled": domPurifierEnabled,
            "blockUnrequestedPopups": blockUnrequestedPopups,
            "targetBand": targetBand,
            "maxMemoryMB": maxMemoryMB,
            "idleDetachSeconds": idleDetachSeconds,
            "idleHibernateMinutes": idleHibernateMinutes,
            "autoMemoryTrimEnabled": autoMemoryTrimEnabled,
            "autoHibernateOnCriticalMemory": autoHibernateOnCriticalMemory,
            "debugLoggingEnabled": debugLoggingEnabled,
            "trustedCerts": trustedCerts,
            "bookmarkSync": syncJSON
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]) else {
            return false
        }
        do {
            try json.write(to: URL(fileURLWithPath: BrowserConfig.effectiveConfigPath()), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    func saveSession() {
        let persistentTabs = tabs.filter { !$0.space.isIncognito }
        let safeMap = activeTabIdBySpace.filter { $0.key != BrowserSpace.incognito.rawValue }
        let safeSpace = activeSpace.isIncognito ? BrowserSpace.defaultSpace : activeSpace
        let session = PersistedSession(tabs: persistentTabs, activeTabIdBySpace: safeMap, activeSpace: safeSpace)
        guard let data = try? JSONEncoder().encode(session) else { return }
        try? data.write(to: URL(fileURLWithPath: BrowserConfig.effectiveSessionPath()), options: [.atomic])
    }

    private func loadSession() {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: BrowserConfig.effectiveSessionPath())),
           let session = try? JSONDecoder().decode(PersistedSession.self, from: data) {
            self.tabs = session.tabs.filter { !$0.space.isIncognito }
            self.activeTabIdBySpace = session.activeTabIdBySpace
            self.activeSpace = session.activeSpace.isIncognito ? .defaultSpace : session.activeSpace
        }
        if !tabs.contains(where: { $0.space == .defaultSpace }) {
            let initial = BrowserTab(space: .defaultSpace)
            tabs.append(initial)
            activeTabIdBySpace[BrowserSpace.defaultSpace.rawValue] = initial.id
        }
        for space in BrowserSpace.allCases where !space.isIncognito {
            let spaceTabs = tabs.filter { $0.space == space }
            if let first = spaceTabs.first {
                let cur = activeTabIdBySpace[space.rawValue] ?? ""
                if !spaceTabs.contains(where: { $0.id == cur }) {
                    activeTabIdBySpace[space.rawValue] = first.id
                }
            }
        }
    }

    func recordHistory(title: String, urlString: String) {
        guard !activeSpace.isIncognito else { return }
        let cleanURL = JBURLHelper.sanitizePersistedURL(urlString)
        guard !cleanURL.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? JBURLHelper.displayHost(cleanURL) : cleanTitle

        if let first = history.first, first.urlString == cleanURL {
            history[0].title = finalTitle
            history[0].visitedAt = Date()
        } else {
            history.removeAll { $0.urlString == cleanURL }
            history.insert(HistoryEntry(title: finalTitle, urlString: cleanURL, visitedAt: Date()), at: 0)
            if history.count > JBConstants.maxHistoryCount {
                history = Array(history.prefix(JBConstants.maxHistoryCount))
            }
        }
        saveHistory()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    func saveHistory() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: URL(fileURLWithPath: BrowserConfig.effectiveHistoryPath()), options: [.atomic])
    }

    private func loadHistory() {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: BrowserConfig.effectiveHistoryPath())),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            self.history = decoded
        }
    }

    func saveDownloads() {
        guard let data = try? JSONEncoder().encode(downloads) else { return }
        try? data.write(to: URL(fileURLWithPath: BrowserConfig.effectiveDownloadsIndexPath()), options: [.atomic])
    }

    private func loadDownloads() {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: BrowserConfig.effectiveDownloadsIndexPath())),
           let decoded = try? JSONDecoder().decode([DownloadEntry].self, from: data) {
            self.downloads = decoded
        }
    }
}

final class JBRuntimeState: ObservableObject {
    @Published var liveStatuses: [Int32: ProcStatus] = [:]
    @Published var webPIDsByTabId: [String: Int32] = [:]
    @Published var detachedTabIds: Set<String> = []
    @Published var isTrimmingMemory: Bool = false
    @Published var helperBannerText: String = ""
    @Published var systemLockdownEnabled: Bool = false
    @Published var lockdownBypassDetected: Bool = false
    @Published var processLockdownExempted: Bool = false
    @Published var dataContainerPath: String = ""
    @Published var unlockedWebKitFeatures: [String] = []

    var onAddressBarLayoutChanged: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onLockdownPolicyChanged: (() -> Void)?
    var onPurifierPolicyChanged: (() -> Void)?
    var onUserscriptsChanged: (() -> Void)?
    var onUAPolicyChanged: (() -> Void)?
    var onUpdateTrustedCerts: (() -> Void)?
    var onApplyProtectionNow: (() -> Void)?
    var onTrimMemoryNow: (() -> Void)?
    var onMemoryPolicyChanged: (() -> Void)?
    var onRefreshLiveStatus: (() -> Void)?
    var onClearAllWebsiteData: (() -> Void)?
    var onClearIncognitoSpace: (() -> Void)?
    var onOpenURLInNewTab: ((String) -> Void)?
    var onReloadActiveTab: (() -> Void)?
    var buildDiagnosticHeader: (() -> String)?
}
