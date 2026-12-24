import Foundation
import UIKit

struct JBFailableDecodable<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        let container = try? decoder.singleValueContainer()
        self.value = try? container?.decode(T.self)
        if self.value == nil { JBHealthMetrics.shared.recordDecodeSkip() }
    }
}

enum JBPersistenceGuard {
    @discardableResult
    static func backupCorruptFileIfNeeded(at path: String, data: Data, tag: String) -> String? {
        guard !data.isEmpty else { return nil }
        let backupPath = path + ".corrupt"
        let backupURL = URL(fileURLWithPath: backupPath)
        do {
            try data.write(to: backupURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupPath)
            JBLog(tag, "Corrupt store backed up bytes=\(data.count) file=\(backupURL.lastPathComponent)")
            return backupPath
        } catch {
            JBLog(tag, "Failed to back up corrupt store bytes=\(data.count) file=\(backupURL.lastPathComponent)")
            return nil
        }
    }
}

enum SpaceKind: String, Codable, Equatable {
    case standard = "standard"
    case custom = "custom"
    case incognito = "incognito"
}

struct SpaceProfile: Identifiable, Codable, Equatable {
    static let standardID = "standard"
    static let incognitoID = "incognito"
    static let legacyPersona1ID = "persona1"
    static let legacyPersona1UUID = "A101B202-C303-4D04-8E05-111111111111"
    static let legacyPersona2ID = "persona2"
    static let legacyPersona2UUID = "A101B202-C303-4D04-8E05-222222222222"
    static let maxCustomSpaces = 12
    static let maxNameLength = 16
    static let defaultCustomSymbolName = "person.crop.circle.fill"
    static let presetCustomSymbols: [String] = [
        "person.crop.circle.fill",
        "briefcase.fill",
        "bubble.left.and.bubble.right.fill",
        "cart.fill",
        "gamecontroller.fill",
        "book.fill",
        "globe.asia.australia.fill",
        "sparkles",
        "star.circle.fill",
        "terminal.fill"
    ]

    var id: String
    var kind: SpaceKind
    var name: String
    var symbolName: String
    var isolatedUUIDString: String?
    var createdAt: TimeInterval
    // Forward contract reserved for v0.2.0 App Mode (lossless decodeIfPresent; no UI rendered yet)
    var appModeEnabled: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case name
        case symbolName
        case isolatedUUIDString
        case createdAt
        case appModeEnabled
    }

    init(
        id: String,
        kind: SpaceKind,
        name: String,
        symbolName: String,
        isolatedUUIDString: String? = nil,
        createdAt: TimeInterval = Date().timeIntervalSince1970,
        appModeEnabled: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.symbolName = symbolName
        self.isolatedUUIDString = isolatedUUIDString
        self.createdAt = createdAt
        self.appModeEnabled = appModeEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        self.kind = (try? c.decodeIfPresent(SpaceKind.self, forKey: .kind)) ?? .custom
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.symbolName = (try? c.decodeIfPresent(String.self, forKey: .symbolName)) ?? Self.defaultCustomSymbolName
        self.isolatedUUIDString = try? c.decodeIfPresent(String.self, forKey: .isolatedUUIDString)
        self.createdAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .createdAt)) ?? 0
        self.appModeEnabled = try? c.decodeIfPresent(Bool.self, forKey: .appModeEnabled)
    }

    var isStandard: Bool { kind == .standard }
    var isIncognito: Bool { kind == .incognito }
    var isCustom: Bool { kind == .custom }
    var isDeletable: Bool { kind == .custom }
    var displayName: String { name }

    var shortTitle: String {
        if isStandard { return "默认" }
        if isIncognito { return "无痕" }
        let clean = Self.normalizeName(name, fallback: "")
        if id == Self.legacyPersona1ID && (clean.isEmpty || clean == "分身空间 1") {
            return "分身 1"
        }
        if id == Self.legacyPersona2ID && (clean.isEmpty || clean == "分身空间 2") {
            return "分身 2"
        }
        let effective = clean.isEmpty ? "分身" : clean
        if effective.count > 6 {
            return String(effective.prefix(6))
        }
        return effective
    }

    static func normalizeName(_ raw: String, fallback: String) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return fallback }
        if collapsed.count > maxNameLength {
            return String(collapsed.prefix(maxNameLength))
        }
        return collapsed
    }

    static func normalizedValidUUIDString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let parsed = UUID(uuidString: trimmed) else {
            return nil
        }
        return parsed.uuidString.uppercased()
    }

    static func standardDefault() -> SpaceProfile {
        SpaceProfile(
            id: standardID,
            kind: .standard,
            name: "默认空间",
            symbolName: "safari.fill",
            isolatedUUIDString: nil,
            createdAt: 0,
            appModeEnabled: nil
        )
    }

    static func legacyPersona1Default() -> SpaceProfile {
        SpaceProfile(
            id: legacyPersona1ID,
            kind: .custom,
            name: "分身空间 1",
            symbolName: "person.crop.circle.badge.checkmark",
            isolatedUUIDString: legacyPersona1UUID,
            createdAt: 1,
            appModeEnabled: nil
        )
    }

    static func legacyPersona2Default() -> SpaceProfile {
        SpaceProfile(
            id: legacyPersona2ID,
            kind: .custom,
            name: "分身空间 2",
            symbolName: "person.2.circle.fill",
            isolatedUUIDString: legacyPersona2UUID,
            createdAt: 2,
            appModeEnabled: nil
        )
    }

    static func incognitoDefault() -> SpaceProfile {
        SpaceProfile(
            id: incognitoID,
            kind: .incognito,
            name: "无痕隐私",
            symbolName: "eye.slash.fill",
            isolatedUUIDString: nil,
            createdAt: 3,
            appModeEnabled: nil
        )
    }

    static func defaultSpaces() -> [SpaceProfile] {
        [
            standardDefault(),
            legacyPersona1Default(),
            legacyPersona2Default(),
            incognitoDefault()
        ]
    }
}

enum AddressBarPosition: String, CaseIterable, Codable {
    case bottom = "bottom"
    case top = "top"

    var displayName: String {
        switch self {
        case .bottom: return "底部灵动悬浮"
        case .top: return "顶部经典地址栏"
        }
    }
}

enum SearchEngine: String, CaseIterable, Codable {
    case google = "google"
    case bing = "bing"
    case duckduckgo = "duckduckgo"
    case baidu = "baidu"
    case custom = "custom"

    var displayName: String {
        switch self {
        case .google: return "Google"
        case .bing: return "Bing"
        case .duckduckgo: return "DuckDuckGo"
        case .baidu: return "百度"
        case .custom: return "自定义"
        }
    }

    var symbolName: String {
        switch self {
        case .google: return "globe"
        case .bing: return "magnifyingglass.circle.fill"
        case .duckduckgo: return "shield.lefthalf.filled"
        case .baidu: return "sparkles.magnifyingglass"
        case .custom: return "slider.horizontal.3"
        }
    }

    func buildSearchURL(query: String, customTemplate: String) -> URL? {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        let urlStr: String
        switch self {
        case .google:
            urlStr = "https://www.google.com/search?q=\(encoded)"
        case .bing:
            urlStr = "https://www.bing.com/search?q=\(encoded)"
        case .duckduckgo:
            urlStr = "https://duckduckgo.com/?q=\(encoded)"
        case .baidu:
            urlStr = "https://www.baidu.com/s?wd=\(encoded)"
        case .custom:
            let tpl = customTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            if tpl.contains("%s") {
                urlStr = tpl.replacingOccurrences(of: "%s", with: encoded)
            } else if !tpl.isEmpty {
                urlStr = tpl + encoded
            } else {
                urlStr = "https://www.google.com/search?q=\(encoded)"
            }
        }
        return URL(string: urlStr)
    }
}

enum UAMode: String, CaseIterable, Codable {
    case safari18Mobile = "safari18_mobile"
    case desktopMac = "desktop_mac"
    case nativeIOS16 = "native_ios"

    var displayName: String {
        switch self {
        case .safari18Mobile: return "现代 Safari 18.4（移动）"
        case .desktopMac: return "桌面端 macOS Safari 18.4"
        case .nativeIOS16: return "系统原生 WebKit UA"
        }
    }

    var shortLabel: String {
        switch self {
        case .safari18Mobile: return "移动 18.4"
        case .desktopMac: return "桌面 Mac"
        case .nativeIOS16: return "原生 iOS"
        }
    }
}

enum PopupPolicy: String, CaseIterable, Codable {
    case ask = "ask"
    case blockAuto = "block_auto"
    case allowAll = "allow_all"

    var displayName: String {
        switch self {
        case .ask: return "拦截时弹窗询问（推荐）"
        case .blockAuto: return "静默拦截非手势弹窗"
        case .allowAll: return "允许所有新窗口弹窗"
        }
    }
}

enum TranslateProvider: String, CaseIterable, Codable {
    case freeAggregator = "free_aggregator"
    case openAICompatible = "openai_compatible"

    var displayName: String {
        switch self {
        case .freeAggregator: return "免配置极速通道（开箱即用）"
        case .openAICompatible: return "自定义 OpenAI 兼容接口 (LLM)"
        }
    }

    var shortTitle: String {
        switch self {
        case .freeAggregator: return "免配置通道"
        case .openAICompatible: return "OpenAI 接口"
        }
    }
}

enum TranslateDisplayMode: String, CaseIterable, Codable {
    case bilingual = "bilingual"
    case targetOnly = "replace"

    var displayName: String {
        switch self {
        case .bilingual: return "双语对照（保留原文）"
        case .targetOnly: return "仅显示译文（沉浸替换）"
        }
    }

    var shortTitle: String {
        switch self {
        case .bilingual: return "双语对照"
        case .targetOnly: return "仅显示译文"
        }
    }
}

enum TranslateTargetLanguage: String, CaseIterable, Codable {
    case zhCN = "zh-CN"
    case zhTW = "zh-TW"
    case en = "en"
    case ja = "ja"
    case ko = "ko"

    var displayName: String {
        switch self {
        case .zhCN: return "简体中文"
        case .zhTW: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        }
    }

    var llmLanguageName: String {
        switch self {
        case .zhCN: return "Simplified Chinese (简体中文)"
        case .zhTW: return "Traditional Chinese (繁體中文)"
        case .en: return "English"
        case .ja: return "Japanese (日本語)"
        case .ko: return "Korean (한국어)"
        }
    }
}

enum JBLockdownPolicy {
    static let exempt = "exempt"
    static let auto = "auto"
    static let enforce = "enforce"
    static let inherit = "inherit"

    static func normalizeGlobal(_ raw: String?) -> String {
        guard let raw = raw else { return auto }
        if raw == auto || raw == enforce || raw == exempt {
            return raw
        }
        return auto
    }

    static func normalizeSite(_ raw: String?) -> String {
        guard let raw = raw else { return inherit }
        if raw == exempt || raw == enforce {
            return raw
        }
        return inherit
    }

    static func bridgeOverrideMode(for globalPolicy: String) -> Int32 {
        switch normalizeGlobal(globalPolicy) {
        case exempt: return 1
        case enforce: return 2
        default: return 0
        }
    }

    static func normalizeDomainEntry(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(" "),
              !trimmed.contains("\n"),
              !trimmed.contains("\t") else {
            return ""
        }
        var candidate = trimmed
        if candidate.contains("://") || candidate.contains("/") {
            let withScheme = candidate.contains("://") ? candidate : ("https://" + candidate)
            if let url = URL(string: withScheme), let h = url.host {
                candidate = h
            } else {
                return ""
            }
        } else if let colonIdx = candidate.firstIndex(of: ":") {
            candidate = String(candidate[..<colonIdx])
        }
        candidate = candidate.lowercased()
        while candidate.hasPrefix(".") {
            candidate = String(candidate.dropFirst())
        }
        if candidate.hasPrefix("www.") && candidate.count > 4 {
            candidate = String(candidate.dropFirst(4))
        }
        guard candidate.contains("."), !candidate.hasSuffix("."), !candidate.contains("..") else {
            return ""
        }
        let validChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard candidate.unicodeScalars.allSatisfy({ validChars.contains($0) }) else {
            return ""
        }
        return candidate
    }

    static func isHostWhitelisted(_ rawHost: String, in whitelistedDomains: Set<String>) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty, !whitelistedDomains.isEmpty else { return false }
        if whitelistedDomains.contains(host) { return true }
        if !host.hasPrefix("www.") && whitelistedDomains.contains("www." + host) { return true }
        let labels = host.split(separator: ".").map(String.init)
        // A 1- or 2-label host (e.g. "localhost", "google.com") has no parent domain with >= 2 labels,
        // and its exact match was already checked above. Bail out here: for 2 labels the range below
        // would be `1...0`, which traps at runtime (EXC_BREAKPOINT on launch).
        guard labels.count > 2 else { return false }
        // Walk parent domains requiring at least 2 labels (e.g. antigravity.google.com -> google.com)
        for start in 1...(labels.count - 2) {
            let suffix = labels[start...].joined(separator: ".")
            if whitelistedDomains.contains(suffix) {
                return true
            }
        }
        return false
    }
}

enum JBURLHelper {
    static func sanitizePersistedURL(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "about:blank",
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else {
            return ""
        }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty else { return "" }
            return trimmed
        }
        if scheme == "file", !url.path.isEmpty {
            return trimmed
        }
        return ""
    }

    static func hostKey(_ rawURL: String?) -> String {
        guard let rawURL = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty,
              let url = URL(string: rawURL),
              let host = url.host?.lowercased() else {
            return ""
        }
        if host.hasPrefix("www.") && host.count > 4 {
            return String(host.dropFirst(4))
        }
        return host
    }

    static func displayDomain(_ rawURL: String?) -> String {
        guard let trimmed = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let url = URL(string: trimmed) else {
            return "起始页"
        }
        if url.isFileURL {
            let name = url.lastPathComponent
            return name.isEmpty ? "本地文件" : name
        }
        let host = hostKey(trimmed)
        return host.isEmpty ? "起始页" : host
    }

    static func downloadSourceDomain(for url: URL?, fallbackHost: String? = nil) -> String {
        if let host = url?.host?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty {
            return host
        }
        if url?.isFileURL == true {
            return "本地文件"
        }
        if let url = url, url.scheme?.lowercased() == "blob" {
            let abs = url.absoluteString
            if abs.count > 5,
               let innerHost = URL(string: String(abs.dropFirst(5)))?.host?.trimmingCharacters(in: .whitespacesAndNewlines),
               !innerHost.isEmpty {
                return innerHost
            }
        }
        if let fallback = fallbackHost?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
            return fallback
        }
        return "未知来源"
    }

    static func fallbackExtension(forMIMEType rawMIMEType: String?) -> String? {
        guard let raw = rawMIMEType?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let primary = raw.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        switch primary {
        case "video/mp4": return "mp4"
        case "video/quicktime": return "mov"
        case "video/x-m4v": return "m4v"
        case "video/webm": return "webm"
        case "audio/mpeg": return "mp3"
        case "audio/mp4": return "m4a"
        case "image/jpeg": return "jpg"
        case "image/png": return "png"
        case "image/webp": return "webp"
        case "image/gif": return "gif"
        case "application/pdf": return "pdf"
        case "application/zip": return "zip"
        case "text/html": return "html"
        default: return nil
        }
    }

    static func resolvedDownloadFilename(
        suggestedFilename: String,
        mimeType: String?,
        preferredExtension: String?,
        fallbackTimestamp: Int = Int(Date().timeIntervalSince1970)
    ) -> String {
        let cleaned = suggestedFilename
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String = (cleaned.isEmpty || cleaned == "." || cleaned == "..")
            ? "download-\(fallbackTimestamp)"
            : cleaned
        if (base as NSString).pathExtension.isEmpty {
            let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
            let preferredTrimmed = preferredExtension?.trimmingCharacters(in: trimSet).lowercased()
            let candidateExt: String?
            if let pref = preferredTrimmed, !pref.isEmpty {
                candidateExt = pref
            } else {
                candidateExt = fallbackExtension(forMIMEType: mimeType)?
                    .trimmingCharacters(in: trimSet)
                    .lowercased()
            }
            if let ext = candidateExt,
               !ext.isEmpty,
               ext.count <= 10,
               ext != "bin",
               ext.unicodeScalars.allSatisfy({ ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57) }) {
                return "\(base).\(ext)"
            }
        }
        return base
    }

    static func isAttachmentContentDisposition(_ rawHeader: String?) -> Bool {
        guard let trimmed = rawHeader?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else {
            return false
        }
        return trimmed == "attachment"
            || trimmed.hasPrefix("attachment;")
            || trimmed.hasPrefix("attachment ")
            || trimmed.hasPrefix("attachment\t")
    }

    static func isPrivateOrLocalHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else { return true }

        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host == "0.0.0.0" {
            return true
        }

        // IPv6 loopback / unspecified / link-local / unique-local / IPv4-mapped
        if host.contains(":") {
            if host == "::1" || host == "::" || host == "0:0:0:0:0:0:0:1" || host == "0:0:0:0:0:0:0:0" {
                return true
            }
            if host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
                return true
            }
            if host.hasPrefix("::ffff:") {
                let mapped = String(host.dropFirst("::ffff:".count))
                return isPrivateOrLocalHost(mapped)
            }
            return false
        }

        // Standard dotted IPv4 (reject leading-zero octal forms such as 0177.0.0.1 as private/unsafe)
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 {
            let hasLeadingZeroOctet = parts.contains { $0.count > 1 && $0.hasPrefix("0") }
            if hasLeadingZeroOctet && parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
                return true
            }
            if let o0 = Int(parts[0]), let o1 = Int(parts[1]),
               let o2 = Int(parts[2]), let o3 = Int(parts[3]),
               (0...255).contains(o0), (0...255).contains(o1),
               (0...255).contains(o2), (0...255).contains(o3) {
                if o0 == 0 || o0 == 10 || o0 == 127 { return true }
                if o0 == 169 && o1 == 254 { return true }
                if o0 == 192 && o1 == 168 { return true }
                if o0 == 172 && (16...31).contains(o1) { return true }
                if o0 == 100 && (64...127).contains(o1) { return true }
                return false
            }
        }

        // Single-label hosts (intranet names, integer/hex IP encodings like 2130706433 or 0x7f000001)
        if !host.contains(".") {
            return true
        }
        // Obfuscated hex/numeric dotted IPv4 forms (e.g. 0x7f.0.0.1, 127.1)
        if parts.count <= 4 && parts.allSatisfy({ p in !p.isEmpty && (p.hasPrefix("0x") || p.allSatisfy(\.isNumber)) }) {
            return true
        }
        if let tld = parts.last, !tld.isEmpty {
            let hasLetter = tld.unicodeScalars.contains { CharacterSet.letters.contains($0) }
            if !hasLetter {
                return true
            }
        }
        return false
    }

    static func looksLikeDirectURL(_ input: String) -> Bool {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.contains(" ") || s.contains("\n") || s.contains("\t") {
            return false
        }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("jetbrowser://") {
            return true
        }
        if lower.hasPrefix("localhost") || lower == "127.0.0.1" || lower.hasPrefix("127.0.0.1:") {
            return true
        }
        // IPv4 address check (with optional port/path)
        let hostPart = s.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        let hostOnly = hostPart.split(separator: ":", maxSplits: 1).first.map(String.init) ?? hostPart
        let octets = hostOnly.split(separator: ".")
        if octets.count == 4 && octets.allSatisfy({ Int($0) != nil && (0...255).contains(Int($0)!) }) {
            return true
        }
        if hostOnly.contains(".") && !hostOnly.hasPrefix(".") && !hostOnly.hasSuffix(".") {
            let tld = hostOnly.split(separator: ".").last.map(String.init) ?? ""
            if tld.count >= 2 && tld.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) {
                return true
            }
        }
        return false
    }

    static func resolveUserInput(_ rawInput: String, engine: SearchEngine, customTemplate: String) -> URL? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if looksLikeDirectURL(trimmed) {
            var candidate = trimmed
            if !candidate.contains("://") {
                let lower = candidate.lowercased()
                let isLocal = lower.hasPrefix("localhost")
                    || lower.hasPrefix("127.")
                    || lower.hasPrefix("192.168.")
                    || lower.hasPrefix("10.")
                candidate = (isLocal ? "http://" : "https://") + candidate
            }
            if let url = URL(string: candidate), url.host != nil {
                return url
            }
        }
        return engine.buildSearchURL(query: trimmed, customTemplate: customTemplate)
    }

    static func resolveIncomingExternalURL(_ incoming: URL, engine: SearchEngine, customTemplate: String) -> URL? {
        if incoming.isFileURL {
            return incoming
        }
        guard let scheme = incoming.scheme?.lowercased() else { return nil }
        if scheme == "http" || scheme == "https" {
            return incoming
        }
        if scheme == "jetbrowser" {
            if let comps = URLComponents(url: incoming, resolvingAgainstBaseURL: false) {
                if let urlVal = comps.queryItems?.first(where: { $0.name == "url" || $0.name == "u" })?.value,
                   let resolved = resolveUserInput(urlVal, engine: engine, customTemplate: customTemplate) {
                    return resolved
                }
                if let qVal = comps.queryItems?.first(where: { $0.name == "q" || $0.name == "query" })?.value {
                    return engine.buildSearchURL(query: qVal, customTemplate: customTemplate)
                }
            }
            let rawStr = incoming.absoluteString
            if let range = rawStr.range(of: "://") {
                let tail = String(rawStr[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !tail.isEmpty, tail != "open", tail != "new" {
                    return resolveUserInput(tail.removingPercentEncoding ?? tail, engine: engine, customTemplate: customTemplate)
                }
            }
        }
        return nil
    }
}

struct ExternalBrowserCandidate {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let probeURL: URL?
    let buildOpenURL: (URL) -> URL?

    static func availableTargets(for pageURL: URL) -> [ExternalBrowserCandidate] {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = pageURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? pageURL.absoluteString
        let isHTTPS = (pageURL.scheme?.lowercased() == "https")
        let stripped = pageURL.absoluteString
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")

        let all: [ExternalBrowserCandidate] = [
            ExternalBrowserCandidate(
                id: "reynard",
                title: "Reynard（Gecko 内核）",
                subtitle: "Firefox Gecko 渲染引擎兜底",
                symbol: "flame.fill",
                probeURL: URL(string: "reynard://"),
                buildOpenURL: { _ in URL(string: "reynard://open?url=\(encoded)") }
            ),
            ExternalBrowserCandidate(
                id: "firefox",
                title: "Firefox",
                subtitle: "在 Firefox 中打开此网页",
                symbol: "globe.americas.fill",
                probeURL: URL(string: "firefox://"),
                buildOpenURL: { _ in URL(string: "firefox://open-url?url=\(encoded)") }
            ),
            ExternalBrowserCandidate(
                id: "chrome",
                title: "Google Chrome",
                subtitle: "在 Chrome 中打开此网页",
                symbol: "circle.hexagongrid.fill",
                probeURL: URL(string: "googlechrome://"),
                buildOpenURL: { _ in
                    URL(string: (isHTTPS ? "googlechromes://" : "googlechrome://") + stripped)
                }
            ),
            ExternalBrowserCandidate(
                id: "alook",
                title: "Alook 浏览器",
                subtitle: "在 Alook 中打开此网页",
                symbol: "bolt.horizontal.circle.fill",
                probeURL: URL(string: "alook://"),
                buildOpenURL: { url in URL(string: "alook://\(url.absoluteString)") }
            ),
            ExternalBrowserCandidate(
                id: "edge",
                title: "Microsoft Edge",
                subtitle: "在 Edge 中打开此网页",
                symbol: "wind",
                probeURL: URL(string: "microsoft-edge-https://"),
                buildOpenURL: { _ in
                    URL(string: (isHTTPS ? "microsoft-edge-https://" : "microsoft-edge://") + stripped)
                }
            ),
            ExternalBrowserCandidate(
                id: "brave",
                title: "Brave",
                subtitle: "在 Brave 中打开此网页",
                symbol: "shield.fill",
                probeURL: URL(string: "brave://"),
                buildOpenURL: { _ in URL(string: "brave://open-url?url=\(encoded)") }
            )
        ]

        return all.filter { item in
            guard let probe = item.probeURL else { return false }
            return UIApplication.shared.canOpenURL(probe)
        }
    }
}

struct SitePolicyOverride: Codable, Equatable {
    var uaMode: String = "inherit"
    var lockdownMode: String = JBLockdownPolicy.inherit
    var domPurifierDisabled: Bool = false
    var webCompatDisabled: Bool = false
    var allowPopups: Bool? = nil
    var autoTranslate: Bool? = nil
    var pageZoomPercent: Int? = nil
    var autoLowPowerMode: Bool? = nil
    var appMode: Bool? = nil
    var universalLinkPolicy: String? = nil

    enum CodingKeys: String, CodingKey {
        case uaMode
        case lockdownMode
        case domPurifierDisabled
        case webCompatDisabled
        case allowPopups
        case autoTranslate
        case pageZoomPercent
        case autoLowPowerMode
        case appMode
        case universalLinkPolicy
    }

    init(
        uaMode: String = "inherit",
        lockdownMode: String = JBLockdownPolicy.inherit,
        domPurifierDisabled: Bool = false,
        webCompatDisabled: Bool = false,
        allowPopups: Bool? = nil,
        autoTranslate: Bool? = nil,
        pageZoomPercent: Int? = nil,
        autoLowPowerMode: Bool? = nil,
        appMode: Bool? = nil,
        universalLinkPolicy: String? = nil
    ) {
        self.uaMode = uaMode
        self.lockdownMode = lockdownMode
        self.domPurifierDisabled = domPurifierDisabled
        self.webCompatDisabled = webCompatDisabled
        self.allowPopups = allowPopups
        self.autoTranslate = autoTranslate
        self.pageZoomPercent = pageZoomPercent
        self.autoLowPowerMode = autoLowPowerMode
        self.appMode = appMode
        self.universalLinkPolicy = universalLinkPolicy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uaMode = (try? c.decodeIfPresent(String.self, forKey: .uaMode)) ?? "inherit"
        lockdownMode = (try? c.decodeIfPresent(String.self, forKey: .lockdownMode)) ?? JBLockdownPolicy.inherit
        domPurifierDisabled = (try? c.decodeIfPresent(Bool.self, forKey: .domPurifierDisabled)) ?? false
        webCompatDisabled = (try? c.decodeIfPresent(Bool.self, forKey: .webCompatDisabled)) ?? false
        allowPopups = try? c.decodeIfPresent(Bool.self, forKey: .allowPopups)
        autoTranslate = try? c.decodeIfPresent(Bool.self, forKey: .autoTranslate)
        pageZoomPercent = try? c.decodeIfPresent(Int.self, forKey: .pageZoomPercent)
        autoLowPowerMode = try? c.decodeIfPresent(Bool.self, forKey: .autoLowPowerMode)
        appMode = try? c.decodeIfPresent(Bool.self, forKey: .appMode)
        universalLinkPolicy = try? c.decodeIfPresent(String.self, forKey: .universalLinkPolicy)
    }

    var isDefault: Bool {
        uaMode == "inherit"
            && lockdownMode == JBLockdownPolicy.inherit
            && !domPurifierDisabled
            && !webCompatDisabled
            && (allowPopups ?? false) == false
            && autoTranslate == nil
            && (pageZoomPercent == nil || pageZoomPercent == 100)
            && (autoLowPowerMode ?? false) == false
            && appMode == nil
            && universalLinkPolicy == nil
    }
}

struct TabItem: Identifiable, Codable, Equatable {
    static let maxCustomTitleLength: Int = 40

    var id: String
    var spaceId: String
    var title: String
    var customTitle: String? = nil
    var urlString: String
    var isPinned: Bool
    var isBackgroundLocked: Bool?
    var isHibernated: Bool
    var scrollYRatio: Double
    var lastActiveAt: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id
        case spaceId = "space"
        case title
        case customTitle
        case urlString
        case isPinned
        case isBackgroundLocked
        case isHibernated
        case scrollYRatio
        case lastActiveAt
    }

    var isIncognitoSpace: Bool {
        spaceId == SpaceProfile.incognitoID
    }

    var keepAliveLocked: Bool {
        get { isBackgroundLocked == true }
        set { isBackgroundLocked = newValue ? true : nil }
    }

    init(
        id: String = UUID().uuidString,
        spaceId: String = SpaceProfile.standardID,
        title: String = "起始页",
        customTitle: String? = nil,
        urlString: String = "",
        isPinned: Bool = false,
        isBackgroundLocked: Bool? = nil,
        isHibernated: Bool = false,
        scrollYRatio: Double = 0.0,
        lastActiveAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.spaceId = spaceId
        self.title = title
        self.customTitle = Self.normalizeCustomTitle(customTitle)
        self.urlString = JBURLHelper.sanitizePersistedURL(urlString)
        self.isPinned = isPinned
        self.isBackgroundLocked = isBackgroundLocked
        self.isHibernated = isHibernated
        self.scrollYRatio = min(1.0, max(0.0, scrollYRatio))
        self.lastActiveAt = lastActiveAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        self.spaceId = (try? c.decodeIfPresent(String.self, forKey: .spaceId)) ?? SpaceProfile.standardID
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "起始页"
        let rawCustom = try? c.decodeIfPresent(String.self, forKey: .customTitle)
        self.customTitle = Self.normalizeCustomTitle(rawCustom)
        let rawURL = try? c.decodeIfPresent(String.self, forKey: .urlString)
        self.urlString = JBURLHelper.sanitizePersistedURL(rawURL)
        self.isPinned = (try? c.decodeIfPresent(Bool.self, forKey: .isPinned)) ?? false
        self.isBackgroundLocked = try? c.decodeIfPresent(Bool.self, forKey: .isBackgroundLocked)
        self.isHibernated = (try? c.decodeIfPresent(Bool.self, forKey: .isHibernated)) ?? false
        let rawScroll = (try? c.decodeIfPresent(Double.self, forKey: .scrollYRatio)) ?? 0.0
        self.scrollYRatio = min(1.0, max(0.0, rawScroll))
        self.lastActiveAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .lastActiveAt)) ?? Date().timeIntervalSince1970
    }

    var isStartPage: Bool {
        urlString.isEmpty
    }

    static func normalizeCustomTitle(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        let collapsed = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count > maxCustomTitleLength {
            return String(collapsed.prefix(maxCustomTitleLength))
        }
        return collapsed
    }

    var normalizedCustomTitle: String? {
        Self.normalizeCustomTitle(customTitle)
    }

    var hasCustomTitle: Bool {
        normalizedCustomTitle != nil
    }

    var fallbackPageTitle: String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            return cleanTitle
        }
        if isStartPage {
            return "起始页"
        }
        let domain = JBURLHelper.displayDomain(urlString)
        return domain.isEmpty ? "标签页" : domain
    }

    var displayTitle: String {
        normalizedCustomTitle ?? fallbackPageTitle
    }
}

enum BackgroundPrivacyShieldMode: String, Codable, CaseIterable {
    case incognitoOnly = "incognito_only"
    case always = "always"
    case off = "off"

    var displayName: String {
        switch self {
        case .incognitoOnly: return "仅无痕空间"
        case .always: return "全部空间"
        case .off: return "关闭"
        }
    }
}

struct BrowserConfig: Codable {
    static let allowedDehydrateMinutes = [0, 10, 20, 30, 60]

    var addressBarPosition: AddressBarPosition = .bottom
    var autoMinimizeOnScroll: Bool? = nil
    var searchEngine: SearchEngine = .google
    var customSearchTemplate: String = "https://www.google.com/search?q=%s"
    var defaultUAMode: UAMode = .safari18Mobile
    var webCompatEnabled: Bool = true
    var unlockExperimentalWebKit: Bool = true
    var lockdownGlobalPolicy: String = JBLockdownPolicy.auto
    var lockdownDefaultAutoV014Applied: Bool? = true
    var customLockdownWhitelist: [String]? = nil
    var domPurifierEnabled: Bool = true
    var blockPopupsWithoutGesture: Bool = true
    var popupPolicy: PopupPolicy? = nil
    var userscriptsEnabled: Bool = true
    var idleDehydrateMinutes: Int = 20
    var jetsamBgGuardEnabled: Bool = true
    var targetJetsamBand: Int = 85
    var maxWebContentMB: Int = 550
    var maxWebContentDefaultV017Applied: Bool? = true
    var appearanceMode: String = "system"
    var activeSpaceId: String = SpaceProfile.standardID
    var selectedTabIdsBySpace: [String: String] = [:]
    var tabs: [TabItem] = []
    var spaces: [SpaceProfile]? = nil
    var spacesMigrationV019Applied: Bool? = nil
    var pendingPurgeSpaceUUIDs: [String]? = nil
    var siteOverrides: [String: SitePolicyOverride] = [:]
    var trustedCertFingerprints: [String: String] = [:]

    // Native Ultra-Lightweight Page Translation Settings (Optional for lossless upgrade from <= v0.1.3)
    var translateProvider: TranslateProvider? = nil
    var translateDisplayMode: TranslateDisplayMode? = nil
    var translateTargetLang: TranslateTargetLanguage? = nil
    var autoTranslateForeignPages: Bool? = nil
    var translateOpenAIBaseURL: String? = nil
    var translateOpenAIKey: String? = nil
    var translateOpenAIModel: String? = nil
    var logLevel: String? = JBLogLevel.standard.rawValue
    var appModeFabEdge: String? = nil
    var appModeFabYRatio: Double? = nil
    var appModeShowTabShortcut: Bool? = nil
    var incognitoLockEnabled: Bool? = nil
    var incognitoThumbnailPrivacyEnabled: Bool? = nil
    var backgroundPrivacyShieldMode: String? = nil
    var universalLinkPolicy: String? = nil

    enum CodingKeys: String, CodingKey {
        case addressBarPosition
        case autoMinimizeOnScroll
        case searchEngine
        case customSearchTemplate
        case defaultUAMode
        case webCompatEnabled
        case unlockExperimentalWebKit
        case lockdownGlobalPolicy
        case lockdownDefaultAutoV014Applied
        case customLockdownWhitelist
        case domPurifierEnabled
        case blockPopupsWithoutGesture
        case popupPolicy
        case userscriptsEnabled
        case idleDehydrateMinutes
        case jetsamBgGuardEnabled
        case targetJetsamBand
        case maxWebContentMB
        case maxWebContentDefaultV017Applied
        case appearanceMode
        case activeSpaceId = "activeSpace"
        case selectedTabIdsBySpace
        case tabs
        case spaces
        case spacesMigrationV019Applied
        case pendingPurgeSpaceUUIDs
        case siteOverrides
        case trustedCertFingerprints
        case translateProvider
        case translateDisplayMode
        case translateTargetLang
        case autoTranslateForeignPages
        case translateOpenAIBaseURL
        case translateOpenAIKey
        case translateOpenAIModel
        case logLevel
        case appModeFabEdge
        case appModeFabYRatio
        case appModeShowTabShortcut
        case incognitoLockEnabled
        case incognitoThumbnailPrivacyEnabled
        case backgroundPrivacyShieldMode
        case universalLinkPolicy
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        addressBarPosition = (try? c.decodeIfPresent(AddressBarPosition.self, forKey: .addressBarPosition)) ?? .bottom
        autoMinimizeOnScroll = try? c.decodeIfPresent(Bool.self, forKey: .autoMinimizeOnScroll)
        searchEngine = (try? c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine)) ?? .google
        customSearchTemplate = (try? c.decodeIfPresent(String.self, forKey: .customSearchTemplate)) ?? "https://www.google.com/search?q=%s"
        defaultUAMode = (try? c.decodeIfPresent(UAMode.self, forKey: .defaultUAMode)) ?? .safari18Mobile
        webCompatEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .webCompatEnabled)) ?? true
        unlockExperimentalWebKit = (try? c.decodeIfPresent(Bool.self, forKey: .unlockExperimentalWebKit)) ?? true
        lockdownGlobalPolicy = (try? c.decodeIfPresent(String.self, forKey: .lockdownGlobalPolicy)) ?? JBLockdownPolicy.auto
        lockdownDefaultAutoV014Applied = try? c.decodeIfPresent(Bool.self, forKey: .lockdownDefaultAutoV014Applied)
        customLockdownWhitelist = try? c.decodeIfPresent([String].self, forKey: .customLockdownWhitelist)
        domPurifierEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .domPurifierEnabled)) ?? true
        blockPopupsWithoutGesture = (try? c.decodeIfPresent(Bool.self, forKey: .blockPopupsWithoutGesture)) ?? true
        popupPolicy = try? c.decodeIfPresent(PopupPolicy.self, forKey: .popupPolicy)
        userscriptsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .userscriptsEnabled)) ?? true
        idleDehydrateMinutes = (try? c.decodeIfPresent(Int.self, forKey: .idleDehydrateMinutes)) ?? 20
        jetsamBgGuardEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .jetsamBgGuardEnabled)) ?? true
        targetJetsamBand = (try? c.decodeIfPresent(Int.self, forKey: .targetJetsamBand)) ?? 85
        maxWebContentMB = (try? c.decodeIfPresent(Int.self, forKey: .maxWebContentMB)) ?? 550
        maxWebContentDefaultV017Applied = try? c.decodeIfPresent(Bool.self, forKey: .maxWebContentDefaultV017Applied)
        appearanceMode = (try? c.decodeIfPresent(String.self, forKey: .appearanceMode)) ?? "system"
        activeSpaceId = (try? c.decodeIfPresent(String.self, forKey: .activeSpaceId)) ?? SpaceProfile.standardID
        selectedTabIdsBySpace = (try? c.decodeIfPresent([String: String].self, forKey: .selectedTabIdsBySpace)) ?? [:]
        tabs = (try? c.decodeIfPresent([TabItem].self, forKey: .tabs)) ?? []
        spaces = try? c.decodeIfPresent([SpaceProfile].self, forKey: .spaces)
        spacesMigrationV019Applied = try? c.decodeIfPresent(Bool.self, forKey: .spacesMigrationV019Applied)
        pendingPurgeSpaceUUIDs = try? c.decodeIfPresent([String].self, forKey: .pendingPurgeSpaceUUIDs)
        if let rawOverrides = try? c.decodeIfPresent([String: JBFailableDecodable<SitePolicyOverride>].self, forKey: .siteOverrides) {
            siteOverrides = rawOverrides.compactMapValues { $0.value }
        } else {
            siteOverrides = [:]
        }
        trustedCertFingerprints = (try? c.decodeIfPresent([String: String].self, forKey: .trustedCertFingerprints)) ?? [:]
        translateProvider = try? c.decodeIfPresent(TranslateProvider.self, forKey: .translateProvider)
        translateDisplayMode = try? c.decodeIfPresent(TranslateDisplayMode.self, forKey: .translateDisplayMode)
        translateTargetLang = try? c.decodeIfPresent(TranslateTargetLanguage.self, forKey: .translateTargetLang)
        autoTranslateForeignPages = try? c.decodeIfPresent(Bool.self, forKey: .autoTranslateForeignPages)
        translateOpenAIBaseURL = try? c.decodeIfPresent(String.self, forKey: .translateOpenAIBaseURL)
        translateOpenAIKey = try? c.decodeIfPresent(String.self, forKey: .translateOpenAIKey)
        translateOpenAIModel = try? c.decodeIfPresent(String.self, forKey: .translateOpenAIModel)
        logLevel = (try? c.decodeIfPresent(String.self, forKey: .logLevel)) ?? JBLogLevel.standard.rawValue
        appModeFabEdge = try? c.decodeIfPresent(String.self, forKey: .appModeFabEdge)
        appModeFabYRatio = try? c.decodeIfPresent(Double.self, forKey: .appModeFabYRatio)
        appModeShowTabShortcut = try? c.decodeIfPresent(Bool.self, forKey: .appModeShowTabShortcut)
        incognitoLockEnabled = try? c.decodeIfPresent(Bool.self, forKey: .incognitoLockEnabled)
        incognitoThumbnailPrivacyEnabled = try? c.decodeIfPresent(Bool.self, forKey: .incognitoThumbnailPrivacyEnabled)
        backgroundPrivacyShieldMode = try? c.decodeIfPresent(String.self, forKey: .backgroundPrivacyShieldMode)
        universalLinkPolicy = try? c.decodeIfPresent(String.self, forKey: .universalLinkPolicy)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(addressBarPosition, forKey: .addressBarPosition)
        try c.encodeIfPresent(autoMinimizeOnScroll, forKey: .autoMinimizeOnScroll)
        try c.encode(searchEngine, forKey: .searchEngine)
        try c.encode(customSearchTemplate, forKey: .customSearchTemplate)
        try c.encode(defaultUAMode, forKey: .defaultUAMode)
        try c.encode(webCompatEnabled, forKey: .webCompatEnabled)
        try c.encode(unlockExperimentalWebKit, forKey: .unlockExperimentalWebKit)
        try c.encode(lockdownGlobalPolicy, forKey: .lockdownGlobalPolicy)
        try c.encodeIfPresent(lockdownDefaultAutoV014Applied, forKey: .lockdownDefaultAutoV014Applied)
        try c.encodeIfPresent(customLockdownWhitelist, forKey: .customLockdownWhitelist)
        try c.encode(domPurifierEnabled, forKey: .domPurifierEnabled)
        try c.encode(blockPopupsWithoutGesture, forKey: .blockPopupsWithoutGesture)
        try c.encodeIfPresent(popupPolicy, forKey: .popupPolicy)
        try c.encode(userscriptsEnabled, forKey: .userscriptsEnabled)
        try c.encode(idleDehydrateMinutes, forKey: .idleDehydrateMinutes)
        try c.encode(jetsamBgGuardEnabled, forKey: .jetsamBgGuardEnabled)
        try c.encode(targetJetsamBand, forKey: .targetJetsamBand)
        try c.encode(maxWebContentMB, forKey: .maxWebContentMB)
        try c.encodeIfPresent(maxWebContentDefaultV017Applied, forKey: .maxWebContentDefaultV017Applied)
        try c.encode(appearanceMode, forKey: .appearanceMode)
        try c.encode(activeSpaceId, forKey: .activeSpaceId)
        try c.encode(selectedTabIdsBySpace, forKey: .selectedTabIdsBySpace)
        try c.encode(tabs, forKey: .tabs)
        try c.encodeIfPresent(spaces, forKey: .spaces)
        try c.encodeIfPresent(spacesMigrationV019Applied, forKey: .spacesMigrationV019Applied)
        try c.encodeIfPresent(pendingPurgeSpaceUUIDs, forKey: .pendingPurgeSpaceUUIDs)
        try c.encode(siteOverrides, forKey: .siteOverrides)
        try c.encode(trustedCertFingerprints, forKey: .trustedCertFingerprints)
        try c.encodeIfPresent(translateProvider, forKey: .translateProvider)
        try c.encodeIfPresent(translateDisplayMode, forKey: .translateDisplayMode)
        try c.encodeIfPresent(translateTargetLang, forKey: .translateTargetLang)
        try c.encodeIfPresent(autoTranslateForeignPages, forKey: .autoTranslateForeignPages)
        try c.encodeIfPresent(translateOpenAIBaseURL, forKey: .translateOpenAIBaseURL)
        try c.encodeIfPresent(translateOpenAIKey, forKey: .translateOpenAIKey)
        try c.encodeIfPresent(translateOpenAIModel, forKey: .translateOpenAIModel)
        try c.encodeIfPresent(logLevel, forKey: .logLevel)
        try c.encodeIfPresent(appModeFabEdge, forKey: .appModeFabEdge)
        try c.encodeIfPresent(appModeFabYRatio, forKey: .appModeFabYRatio)
        try c.encodeIfPresent(appModeShowTabShortcut, forKey: .appModeShowTabShortcut)
        try c.encodeIfPresent(incognitoLockEnabled, forKey: .incognitoLockEnabled)
        try c.encodeIfPresent(incognitoThumbnailPrivacyEnabled, forKey: .incognitoThumbnailPrivacyEnabled)
        try c.encodeIfPresent(backgroundPrivacyShieldMode, forKey: .backgroundPrivacyShieldMode)
        try c.encodeIfPresent(universalLinkPolicy, forKey: .universalLinkPolicy)
    }

    var effectiveAppModeFabEdge: String {
        appModeFabEdge == "left" ? "left" : "right"
    }

    var effectiveAppModeFabYRatio: Double {
        guard let raw = appModeFabYRatio, raw.isFinite else { return 0.74 }
        return min(1.0, max(0.0, raw))
    }

    var isAppModeTabShortcutEnabled: Bool {
        get { appModeShowTabShortcut ?? true }
        set { appModeShowTabShortcut = newValue }
    }

    var isIncognitoLockEnabled: Bool {
        get { incognitoLockEnabled ?? false }
        set { incognitoLockEnabled = newValue }
    }

    var isIncognitoThumbnailPrivacyEnabled: Bool {
        get { incognitoThumbnailPrivacyEnabled ?? true }
        set { incognitoThumbnailPrivacyEnabled = newValue }
    }

    var effectiveBackgroundPrivacyShieldMode: BackgroundPrivacyShieldMode {
        get {
            guard let raw = backgroundPrivacyShieldMode,
                  let parsed = BackgroundPrivacyShieldMode(rawValue: raw) else {
                return .incognitoOnly
            }
            return parsed
        }
        set {
            backgroundPrivacyShieldMode = newValue.rawValue
        }
    }

    var effectiveUniversalLinkPolicy: UniversalLinkPolicy {
        get {
            guard let raw = universalLinkPolicy,
                  let parsed = UniversalLinkPolicy(rawValue: raw) else {
                return .ask
            }
            return parsed
        }
        set {
            universalLinkPolicy = newValue.rawValue
        }
    }

    var effectiveSpaces: [SpaceProfile] {
        if let list = spaces, !list.isEmpty {
            return list
        }
        return SpaceProfile.defaultSpaces()
    }

    var customSpaces: [SpaceProfile] {
        effectiveSpaces.filter { $0.isCustom }
    }

    var canCreateCustomSpace: Bool {
        customSpaces.count < SpaceProfile.maxCustomSpaces
    }

    mutating func createCustomSpace(name: String, symbolName: String? = nil) -> SpaceProfile? {
        guard canCreateCustomSpace else { return nil }
        var list = effectiveSpaces
        let fallbackName = "分身 \(customSpaces.count + 1)"
        let normalizedName = SpaceProfile.normalizeName(name, fallback: fallbackName)
        let trimmedSymbol = symbolName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedSymbol = trimmedSymbol.isEmpty ? SpaceProfile.defaultCustomSymbolName : trimmedSymbol

        let existingIds = Set(list.map { $0.id })
        var candidateId = "space-\(UUID().uuidString.lowercased().prefix(8))"
        while existingIds.contains(candidateId) {
            candidateId = "space-\(UUID().uuidString.lowercased().prefix(8))"
        }

        var usedUUIDs = Set(list.compactMap { SpaceProfile.normalizedValidUUIDString($0.isolatedUUIDString) })
        for rawPending in (pendingPurgeSpaceUUIDs ?? []) {
            if let norm = SpaceProfile.normalizedValidUUIDString(rawPending) {
                usedUUIDs.insert(norm)
            }
        }
        usedUUIDs.insert(SpaceProfile.legacyPersona1UUID)
        usedUUIDs.insert(SpaceProfile.legacyPersona2UUID)

        var freshUUID = UUID().uuidString.uppercased()
        while usedUUIDs.contains(freshUUID) {
            freshUUID = UUID().uuidString.uppercased()
        }

        let profile = SpaceProfile(
            id: candidateId,
            kind: .custom,
            name: normalizedName,
            symbolName: resolvedSymbol,
            isolatedUUIDString: freshUUID,
            createdAt: Date().timeIntervalSince1970,
            appModeEnabled: nil
        )

        if let incIdx = list.firstIndex(where: { $0.kind == .incognito || $0.id == SpaceProfile.incognitoID }) {
            list.insert(profile, at: incIdx)
        } else {
            list.append(profile)
            list.append(SpaceProfile.incognitoDefault())
        }
        spaces = list
        return profile
    }

    mutating func renameCustomSpace(id: String, name: String, symbolName: String? = nil) -> SpaceProfile? {
        var list = effectiveSpaces
        guard let idx = list.firstIndex(where: { $0.id == id }),
              list[idx].kind == .custom else {
            return nil
        }
        let normalizedName = SpaceProfile.normalizeName(name, fallback: "")
        guard !normalizedName.isEmpty else {
            return nil
        }
        list[idx].name = normalizedName
        if let rawSymbol = symbolName {
            let trimmedSymbol = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSymbol.isEmpty {
                list[idx].symbolName = trimmedSymbol
            }
        }
        spaces = list
        return list[idx]
    }

    func spaceProfile(for id: String) -> SpaceProfile? {
        effectiveSpaces.first { $0.id == id }
    }

    func resolvedSpace(for id: String) -> SpaceProfile {
        spaceProfile(for: id) ?? SpaceProfile.standardDefault()
    }

    var activeSpaceProfile: SpaceProfile {
        resolvedSpace(for: activeSpaceId)
    }

    func spaceAppModeEnabled(for spaceId: String) -> Bool {
        spaceProfile(for: spaceId)?.appModeEnabled == true
    }

    @discardableResult
    mutating func setSpaceAppMode(spaceId: String, enabled: Bool) -> SpaceProfile? {
        var list = effectiveSpaces
        guard let idx = list.firstIndex(where: { $0.id == spaceId }) else {
            return nil
        }
        list[idx].appModeEnabled = enabled ? true : nil
        spaces = list
        return list[idx]
    }

    static func shouldUseAppMode(
        forURL urlString: String?,
        spaceId: String,
        isStartPage: Bool,
        isStandbyCard: Bool,
        isErrorOverlay: Bool,
        tempChromeRevealed: Bool,
        config: BrowserConfig
    ) -> Bool {
        if isStartPage || isStandbyCard || isErrorOverlay || tempChromeRevealed {
            return false
        }
        let host = JBURLHelper.hostKey(urlString)
        if !host.isEmpty, let siteOverride = config.siteOverrides[host]?.appMode {
            return siteOverride
        }
        return config.spaceAppModeEnabled(for: spaceId)
    }

    static func computeClampedFabLayout(
        containerWidth: Double,
        safeTop: Double,
        safeBottom: Double,
        safeLeft: Double,
        safeRight: Double,
        buttonWidth: Double,
        buttonHeight: Double,
        edge: String,
        yRatio: Double
    ) -> (x: Double, y: Double, clampedRatio: Double) {
        let minY = safeTop + 60.0
        let maxY = max(minY, safeBottom - 16.0 - buttonHeight)
        let finiteRatio = yRatio.isFinite ? yRatio : 0.74
        let clampedRatio = min(1.0, max(0.0, finiteRatio))
        let y = minY + (maxY - minY) * clampedRatio
        let leftX = safeLeft + 8.0
        let rightX = max(leftX, containerWidth - safeRight - 8.0 - buttonWidth)
        let x = (edge == "left") ? leftX : rightX
        return (x: x, y: y, clampedRatio: clampedRatio)
    }

    static func computeClampedFabLayout(
        containerWidth: Double,
        safeTop: Double,
        safeBottom: Double,
        safeLeft: Double,
        safeRight: Double,
        buttonSize: Double,
        edge: String,
        yRatio: Double
    ) -> (x: Double, y: Double, clampedRatio: Double) {
        computeClampedFabLayout(
            containerWidth: containerWidth,
            safeTop: safeTop,
            safeBottom: safeBottom,
            safeLeft: safeLeft,
            safeRight: safeRight,
            buttonWidth: buttonSize,
            buttonHeight: buttonSize,
            edge: edge,
            yRatio: yRatio
        )
    }

    mutating func enqueuePendingPurgeUUID(_ rawUUID: String) {
        guard let norm = SpaceProfile.normalizedValidUUIDString(rawUUID) else { return }
        var list = pendingPurgeSpaceUUIDs ?? []
        if !list.contains(norm) {
            list.append(norm)
        }
        pendingPurgeSpaceUUIDs = list
    }

    mutating func removePendingPurgeUUID(_ rawUUID: String) {
        guard var list = pendingPurgeSpaceUUIDs else { return }
        let norm = SpaceProfile.normalizedValidUUIDString(rawUUID) ?? rawUUID.uppercased()
        list.removeAll { $0.uppercased() == norm || $0 == rawUUID }
        pendingPurgeSpaceUUIDs = list.isEmpty ? nil : list
    }

    var effectiveLogLevel: JBLogLevel {
        get { JBLogLevel.normalize(logLevel) }
        set { logLevel = newValue.rawValue }
    }

    var effectiveCustomWhitelist: [String] {
        get {
            let normalized = (customLockdownWhitelist ?? [])
                .map { JBLockdownPolicy.normalizeDomainEntry($0) }
                .filter { !$0.isEmpty }
            return Array(Set(normalized)).sorted()
        }
        set {
            let normalized = newValue
                .map { JBLockdownPolicy.normalizeDomainEntry($0) }
                .filter { !$0.isEmpty }
            let cleaned = Array(Set(normalized)).sorted()
            customLockdownWhitelist = cleaned.isEmpty ? nil : cleaned
        }
    }

    var autoMinimizeBarOnScroll: Bool {
        get { autoMinimizeOnScroll ?? false }
        set { autoMinimizeOnScroll = newValue }
    }

    var effectivePopupPolicy: PopupPolicy {
        get {
            if let p = popupPolicy { return p }
            return blockPopupsWithoutGesture ? .ask : .allowAll
        }
        set {
            popupPolicy = newValue
            blockPopupsWithoutGesture = (newValue != .allowAll)
        }
    }

    var effectiveTranslateProvider: TranslateProvider {
        get { translateProvider ?? .freeAggregator }
        set { translateProvider = newValue }
    }

    var effectiveTranslateDisplayMode: TranslateDisplayMode {
        get { translateDisplayMode ?? .bilingual }
        set { translateDisplayMode = newValue }
    }

    var effectiveTranslateTargetLang: TranslateTargetLanguage {
        get { translateTargetLang ?? .zhCN }
        set { translateTargetLang = newValue }
    }

    var isAutoTranslateEnabled: Bool {
        get { autoTranslateForeignPages ?? false }
        set { autoTranslateForeignPages = newValue }
    }

    var effectiveOpenAIBaseURL: String {
        get {
            let v = (translateOpenAIBaseURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? "https://api.openai.com/v1" : v
        }
        set { translateOpenAIBaseURL = newValue }
    }

    var effectiveOpenAIKey: String {
        get { translateOpenAIKey ?? "" }
        set { translateOpenAIKey = newValue }
    }

    var effectiveOpenAIModel: String {
        get {
            let v = (translateOpenAIModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? "gpt-4o-mini" : v
        }
        set { translateOpenAIModel = newValue }
    }

    static func load() -> BrowserConfig {
        let path = JBStoragePaths.configPath
        let fileExists = FileManager.default.fileExists(atPath: path)
        let rawData = fileExists ? (try? Data(contentsOf: URL(fileURLWithPath: path))) : nil
        if let data = rawData,
           !data.isEmpty,
           var decoded = try? JSONDecoder().decode(BrowserConfig.self, from: data) {
            let needsSpacesMigration = (decoded.spacesMigrationV019Applied != true)
            if needsSpacesMigration {
                let backupPath = JBStoragePaths.preV019SpacesBackupPath
                let fm = FileManager.default
                if !fm.fileExists(atPath: backupPath) {
                    let backupURL = URL(fileURLWithPath: backupPath)
                    if (try? data.write(to: backupURL, options: .atomic)) != nil {
                        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupPath)
                        JBLog("SPACE", "Backed up pre-v0.1.9 config bytes=\(data.count)")
                    }
                }
            }
            let needsSave = (decoded.lockdownDefaultAutoV014Applied != true)
                || (decoded.maxWebContentDefaultV017Applied != true)
                || needsSpacesMigration
            decoded.sanitizeAfterLoad()
            JBLogger.shared.setLevel(decoded.effectiveLogLevel)
            if needsSave {
                decoded.save(immediate: true)
            }
            return decoded
        }
        if fileExists {
            JBPersistenceGuard.backupCorruptFileIfNeeded(at: path, data: rawData ?? Data(), tag: "CONFIG")
        }
        var fresh = BrowserConfig()
        fresh.sanitizeAfterLoad()
        JBLogger.shared.setLevel(fresh.effectiveLogLevel)
        if !fileExists {
            fresh.save(immediate: true)
        }
        return fresh
    }

    mutating func sanitizeAfterLoad() {
        if lockdownDefaultAutoV014Applied != true {
            lockdownGlobalPolicy = JBLockdownPolicy.auto
            lockdownDefaultAutoV014Applied = true
        }
        lockdownGlobalPolicy = JBLockdownPolicy.normalizeGlobal(lockdownGlobalPolicy)
        logLevel = JBLogLevel.normalize(logLevel).rawValue
        if !BrowserConfig.allowedDehydrateMinutes.contains(idleDehydrateMinutes) {
            idleDehydrateMinutes = 20
        }
        targetJetsamBand = min(92, max(30, targetJetsamBand))
        if maxWebContentDefaultV017Applied != true {
            if maxWebContentMB == 450 {
                maxWebContentMB = 550
            }
            maxWebContentDefaultV017Applied = true
        }
        maxWebContentMB = min(1200, max(200, maxWebContentMB))

        // Dynamic SpaceProfile migration & structural self-healing
        let isFirstSpaceMigration = (spacesMigrationV019Applied != true) || (spaces?.isEmpty ?? true)
        let sourceSpaces: [SpaceProfile]
        if isFirstSpaceMigration && (spaces == nil || spaces?.isEmpty == true) {
            sourceSpaces = SpaceProfile.defaultSpaces()
        } else {
            sourceSpaces = spaces ?? SpaceProfile.defaultSpaces()
        }

        var standardProfile = SpaceProfile.standardDefault()
        if let existingStd = sourceSpaces.first(where: { $0.kind == .standard || $0.id == SpaceProfile.standardID }) {
            standardProfile.name = SpaceProfile.normalizeName(existingStd.name, fallback: "默认空间")
            let sym = existingStd.symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
            standardProfile.symbolName = sym.isEmpty ? "safari.fill" : sym
            standardProfile.createdAt = existingStd.createdAt
            standardProfile.appModeEnabled = existingStd.appModeEnabled
        }

        var incognitoProfile = SpaceProfile.incognitoDefault()
        if let existingInc = sourceSpaces.first(where: { $0.kind == .incognito || $0.id == SpaceProfile.incognitoID }) {
            incognitoProfile.name = SpaceProfile.normalizeName(existingInc.name, fallback: "无痕隐私")
            let sym = existingInc.symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
            incognitoProfile.symbolName = sym.isEmpty ? "eye.slash.fill" : sym
            incognitoProfile.createdAt = existingInc.createdAt
            incognitoProfile.appModeEnabled = existingInc.appModeEnabled
        }

        var reservedUUIDs = Set<String>()
        if sourceSpaces.contains(where: { $0.id == SpaceProfile.legacyPersona1ID }) {
            reservedUUIDs.insert(SpaceProfile.legacyPersona1UUID)
        }
        if sourceSpaces.contains(where: { $0.id == SpaceProfile.legacyPersona2ID }) {
            reservedUUIDs.insert(SpaceProfile.legacyPersona2UUID)
        }

        var seenCustomIds = Set<String>([SpaceProfile.standardID, SpaceProfile.incognitoID])
        var usedUUIDs = Set<String>()
        var healedCustoms: [SpaceProfile] = []

        for raw in sourceSpaces {
            if raw.kind == .standard || raw.kind == .incognito { continue }
            if healedCustoms.count >= SpaceProfile.maxCustomSpaces { break }

            let trimmedId = raw.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedId == SpaceProfile.standardID || trimmedId == SpaceProfile.incognitoID { continue }
            let resolvedId: String
            if trimmedId.isEmpty {
                var candidate = "space-\(UUID().uuidString.lowercased().prefix(8))"
                while seenCustomIds.contains(candidate) {
                    candidate = "space-\(UUID().uuidString.lowercased().prefix(8))"
                }
                resolvedId = candidate
            } else {
                if seenCustomIds.contains(trimmedId) { continue }
                resolvedId = trimmedId
            }
            seenCustomIds.insert(resolvedId)

            let resolvedUUID: String
            if resolvedId == SpaceProfile.legacyPersona1ID {
                resolvedUUID = SpaceProfile.legacyPersona1UUID
            } else if resolvedId == SpaceProfile.legacyPersona2ID {
                resolvedUUID = SpaceProfile.legacyPersona2UUID
            } else if let valid = SpaceProfile.normalizedValidUUIDString(raw.isolatedUUIDString),
                      !usedUUIDs.contains(valid),
                      !reservedUUIDs.contains(valid) {
                resolvedUUID = valid
            } else {
                var freshUUID = UUID().uuidString.uppercased()
                while usedUUIDs.contains(freshUUID) || reservedUUIDs.contains(freshUUID) {
                    freshUUID = UUID().uuidString.uppercased()
                }
                resolvedUUID = freshUUID
            }
            usedUUIDs.insert(resolvedUUID)

            let fallbackName: String
            let fallbackSymbol: String
            if resolvedId == SpaceProfile.legacyPersona1ID {
                fallbackName = "分身空间 1"
                fallbackSymbol = "person.crop.circle.badge.checkmark"
            } else if resolvedId == SpaceProfile.legacyPersona2ID {
                fallbackName = "分身空间 2"
                fallbackSymbol = "person.2.circle.fill"
            } else {
                fallbackName = "分身 \(healedCustoms.count + 1)"
                fallbackSymbol = SpaceProfile.defaultCustomSymbolName
            }
            let normalizedName = SpaceProfile.normalizeName(raw.name, fallback: fallbackName)
            let trimmedSym = raw.symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedSym = trimmedSym.isEmpty ? fallbackSymbol : trimmedSym

            healedCustoms.append(SpaceProfile(
                id: resolvedId,
                kind: .custom,
                name: normalizedName,
                symbolName: normalizedSym,
                isolatedUUIDString: resolvedUUID,
                createdAt: raw.createdAt,
                appModeEnabled: raw.appModeEnabled
            ))
        }

        let healedSpaces = [standardProfile] + healedCustoms + [incognitoProfile]
        spaces = healedSpaces
        spacesMigrationV019Applied = true

        // Sanitize pending purge tombstones: valid uppercase UUIDs only, never any active space UUID
        let activeUUIDs = Set(healedSpaces.compactMap { SpaceProfile.normalizedValidUUIDString($0.isolatedUUIDString) })
        if let rawPending = pendingPurgeSpaceUUIDs {
            var seenPending = Set<String>()
            var cleanedPending: [String] = []
            for entry in rawPending {
                guard let norm = SpaceProfile.normalizedValidUUIDString(entry),
                      !activeUUIDs.contains(norm),
                      seenPending.insert(norm).inserted else {
                    continue
                }
                cleanedPending.append(norm)
            }
            pendingPurgeSpaceUUIDs = cleanedPending.isEmpty ? nil : cleanedPending
        }

        let validPersistentSpaceIds = Set(healedSpaces.filter { !$0.isIncognito }.map { $0.id })

        // Strip any incognito tabs, safely re-home orphan tabs to standard, and mark restored background tabs dehydrated
        tabs.removeAll { $0.spaceId == SpaceProfile.incognitoID }
        for idx in tabs.indices {
            if !validPersistentSpaceIds.contains(tabs[idx].spaceId) {
                tabs[idx].spaceId = SpaceProfile.standardID
            }
        }
        if !tabs.contains(where: { $0.spaceId == SpaceProfile.standardID }) {
            let first = TabItem(spaceId: SpaceProfile.standardID, title: "起始页", urlString: "")
            tabs.append(first)
            selectedTabIdsBySpace[SpaceProfile.standardID] = first.id
        }

        if activeSpaceId == SpaceProfile.incognitoID || !validPersistentSpaceIds.contains(activeSpaceId) {
            activeSpaceId = SpaceProfile.standardID
        }

        var cleanedSelections: [String: String] = [:]
        for (spaceKey, tabId) in selectedTabIdsBySpace {
            guard validPersistentSpaceIds.contains(spaceKey),
                  tabs.contains(where: { $0.id == tabId && $0.spaceId == spaceKey }) else {
                continue
            }
            cleanedSelections[spaceKey] = tabId
        }
        selectedTabIdsBySpace = cleanedSelections

        let activeSel = selectedTabIdsBySpace[activeSpaceId]
        for idx in tabs.indices {
            if !tabs[idx].isStartPage && tabs[idx].id != activeSel {
                tabs[idx].isHibernated = true
            }
        }

        if isFirstSpaceMigration {
            JBLog("SPACE", "Migrated spaces v0.1.9 count=\(healedSpaces.count) custom=\(healedCustoms.count) active=\(activeSpaceId)")
        }
    }

    func save(immediate: Bool = false) {
        var snapshot = self
        snapshot.logLevel = effectiveLogLevel.rawValue
        JBLogger.shared.setLevel(effectiveLogLevel)
        snapshot.tabs.removeAll { $0.spaceId == SpaceProfile.incognitoID }
        if snapshot.activeSpaceId == SpaceProfile.incognitoID {
            snapshot.activeSpaceId = SpaceProfile.standardID
        }
        snapshot.selectedTabIdsBySpace.removeValue(forKey: SpaceProfile.incognitoID)
        if immediate {
            JBConfigDiskWriter.writeNowSync(snapshot)
        } else {
            JBConfigDiskWriter.scheduleSave(snapshot)
        }
    }

    static func flushPendingSave() {
        JBConfigDiskWriter.flushSync()
    }
}

private enum JBConfigDiskWriter {
    private static let queue = DispatchQueue(label: "com.lili.jetbrowser.config.io", qos: .utility)
    private static let lock = NSLock()
    private static var pendingSnapshot: BrowserConfig?
    private static var pendingWorkItem: DispatchWorkItem?
    private static let debounceInterval: TimeInterval = 0.5

    static func scheduleSave(_ snapshot: BrowserConfig) {
        lock.lock()
        pendingSnapshot = snapshot
        pendingWorkItem?.cancel()
        let work = DispatchWorkItem {
            writePendingIfAny()
        }
        pendingWorkItem = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    static func writeNowSync(_ snapshot: BrowserConfig) {
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        pendingSnapshot = nil
        lock.unlock()
        queue.sync {
            writeSnapshotToDisk(snapshot)
        }
    }

    static func flushSync() {
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        let snap = pendingSnapshot
        pendingSnapshot = nil
        lock.unlock()
        queue.sync {
            if let snap = snap {
                writeSnapshotToDisk(snap)
            }
        }
    }

    private static func writePendingIfAny() {
        lock.lock()
        let snap = pendingSnapshot
        pendingSnapshot = nil
        pendingWorkItem = nil
        lock.unlock()
        guard let snap = snap else { return }
        writeSnapshotToDisk(snap)
    }

    private static func writeSnapshotToDisk(_ snapshot: BrowserConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        let url = URL(fileURLWithPath: JBStoragePaths.configPath)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

struct HistoryEntry: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var urlString: String
    var visitedAt: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case urlString
        case visitedAt
    }

    init(
        id: String = UUID().uuidString,
        title: String,
        urlString: String,
        visitedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.title = title.isEmpty ? urlString : title
        self.urlString = urlString
        self.visitedAt = visitedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let rawURL = try? c.decodeIfPresent(String.self, forKey: .urlString), !rawURL.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .urlString, in: c, debugDescription: "Missing urlString")
        }
        self.urlString = rawURL
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)).flatMap { $0.isEmpty ? nil : $0 } ?? rawURL
        self.visitedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .visitedAt)) ?? 0
    }
}

final class HistoryStore {
    static let shared = HistoryStore()

    private let maxEntries = 500
    private let ioQueue = DispatchQueue(label: "com.lili.jetbrowser.history.io", qos: .utility)
    private let ioLock = NSLock()
    private var pendingSnapshot: [HistoryEntry]?
    private var pendingSaveWork: DispatchWorkItem?
    private let debounceInterval: TimeInterval = 0.5
    private(set) var entries: [HistoryEntry] = []

    private init() {
        load()
    }

    private func load() {
        let path = JBStoragePaths.historyPath
        guard FileManager.default.fileExists(atPath: path),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              !data.isEmpty else {
            entries = []
            return
        }
        if let wrapped = try? JSONDecoder().decode([JBFailableDecodable<HistoryEntry>].self, from: data) {
            entries = wrapped.compactMap { $0.value }
            return
        }
        JBPersistenceGuard.backupCorruptFileIfNeeded(at: path, data: data, tag: "HISTORY")
        entries = []
    }

    private func writeSnapshotToDisk(_ snapshot: [HistoryEntry]) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let url = URL(fileURLWithPath: JBStoragePaths.historyPath)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func save(immediate: Bool = false) {
        let snapshot = entries
        if immediate {
            ioLock.lock()
            pendingSaveWork?.cancel()
            pendingSaveWork = nil
            pendingSnapshot = nil
            ioLock.unlock()
            ioQueue.sync {
                self.writeSnapshotToDisk(snapshot)
            }
            return
        }
        ioLock.lock()
        pendingSnapshot = snapshot
        pendingSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.ioLock.lock()
            let latest = self.pendingSnapshot
            self.pendingSnapshot = nil
            self.pendingSaveWork = nil
            self.ioLock.unlock()
            if let latest = latest {
                self.writeSnapshotToDisk(latest)
            }
        }
        pendingSaveWork = work
        ioLock.unlock()
        ioQueue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    func flushPendingSave() {
        ioLock.lock()
        pendingSaveWork?.cancel()
        pendingSaveWork = nil
        let latest = pendingSnapshot
        pendingSnapshot = nil
        ioLock.unlock()
        ioQueue.sync {
            if let latest = latest {
                self.writeSnapshotToDisk(latest)
            }
        }
    }

    func recordVisit(title: String, urlString: String, isIncognito: Bool) {
        guard !isIncognito else { return }
        let cleanURL = JBURLHelper.sanitizePersistedURL(urlString)
        guard !cleanURL.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date().timeIntervalSince1970

        if let existingIdx = entries.firstIndex(where: { $0.urlString == cleanURL }) {
            var updated = entries.remove(at: existingIdx)
            if !cleanTitle.isEmpty {
                updated.title = cleanTitle
            }
            updated.visitedAt = now
            entries.insert(updated, at: 0)
        } else {
            entries.insert(
                HistoryEntry(
                    title: cleanTitle.isEmpty ? JBURLHelper.displayDomain(cleanURL) : cleanTitle,
                    urlString: cleanURL,
                    visitedAt: now
                ),
                at: 0
            )
        }
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        save()
    }

    func deleteEntry(id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clearAll() {
        entries.removeAll()
        save(immediate: true)
    }

    func search(_ query: String, limit: Int = 8) -> [HistoryEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(entries.prefix(limit)) }
        return Array(
            entries.filter {
                $0.title.lowercased().contains(q) || $0.urlString.lowercased().contains(q)
            }.prefix(limit)
        )
    }
}

// MARK: - Ultra-Lightweight Safari Tab Preview Thumbnail Store (Disk JPEG + Bounded LRU, Incognito RAM-Only)

// JB_STEP2A_SNAPSHOT_CORE_START
enum JBSnapshotGeometry {
    static let targetMaxPixelWidth: Double = 384.0
    static let targetMaxPixelHeight: Double = 720.0

    static func targetPixelSize(
        origWidth: Double,
        origHeight: Double,
        maxPixelWidth: Double = targetMaxPixelWidth,
        maxPixelHeight: Double = targetMaxPixelHeight
    ) -> (width: Int, height: Int) {
        guard origWidth > 0, origHeight > 0, maxPixelWidth > 0, maxPixelHeight > 0 else {
            return (0, 0)
        }
        if origWidth <= maxPixelWidth && origHeight <= maxPixelHeight {
            return (
                max(20, Int(origWidth.rounded())),
                max(20, Int(origHeight.rounded()))
            )
        }
        let ratio = min(maxPixelWidth / origWidth, maxPixelHeight / origHeight)
        return (
            max(20, Int((origWidth * ratio).rounded())),
            max(20, Int((origHeight * ratio).rounded()))
        )
    }

    static func wkSnapshotWidthPoints(
        viewWidthPoints: Double,
        screenScale: Double,
        maxPixelWidth: Double = targetMaxPixelWidth
    ) -> Int {
        let safeScale = max(1.0, screenScale)
        let desiredPt = ceil(maxPixelWidth / safeScale)
        return Int(max(120.0, min(viewWidthPoints, desiredPt)))
    }

    static func estimatedDecodedBytesRGBA(pixelWidth: Int, pixelHeight: Int) -> Int {
        return max(0, pixelWidth) * max(0, pixelHeight) * 4
    }
}

final class JBSnapshotGuardCore {
    struct LoadToken: Equatable {
        let tabId: String
        let resetGen: UInt64
        let tabGen: UInt64
        let incogGen: UInt64
    }

    struct CaptureToken: Equatable {
        let tabId: String
        let isIncognito: Bool
        let resetGen: UInt64
        let tabGen: UInt64
        let incogGen: UInt64
        let captureId: UInt64
        let contentKey: String
    }

    private let lock = NSLock()
    private var storeResetGeneration: UInt64 = 0
    private var incognitoGeneration: UInt64 = 0
    private var incognitoPrivacyBlocked: Bool = true
    private var tabGenerationById: [String: UInt64] = [:]
    private var nextCaptureId: UInt64 = 0
    private var inFlightCaptureByTabId: [String: (captureId: UInt64, contentKey: String, isIncognito: Bool)] = [:]
    private var capturedMetaById: [String: (uptime: TimeInterval, contentKey: String, isIncognito: Bool)] = [:]

    func isIncognitoPrivacyBlocked() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return incognitoPrivacyBlocked
    }

    @discardableResult
    func setIncognitoPrivacyBlocked(_ blocked: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        incognitoPrivacyBlocked = blocked
        if blocked {
            incognitoGeneration &+= 1
            inFlightCaptureByTabId = inFlightCaptureByTabId.filter { !$0.value.isIncognito }
            capturedMetaById = capturedMetaById.filter { !$0.value.isIncognito }
            return true
        }
        return false
    }

    func beginLoadToken(forTabId id: String, isIncognito: Bool) -> LoadToken? {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito && incognitoPrivacyBlocked {
            return nil
        }
        return LoadToken(
            tabId: id,
            resetGen: storeResetGeneration,
            tabGen: tabGenerationById[id] ?? 0,
            incogGen: incognitoGeneration
        )
    }

    func canCommitLoadedImage(token: LoadToken, isIncognito: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito && incognitoPrivacyBlocked {
            return false
        }
        return token.resetGen == storeResetGeneration
            && token.tabGen == (tabGenerationById[token.tabId] ?? 0)
            && (!isIncognito || token.incogGen == incognitoGeneration)
    }

    func isFresh(
        forTabId id: String,
        isIncognito: Bool,
        hasCachedImage: Bool,
        contentKey: String?,
        maxAge: TimeInterval,
        now: TimeInterval
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito && incognitoPrivacyBlocked {
            return false
        }
        guard hasCachedImage, let meta = capturedMetaById[id] else {
            return false
        }
        if let key = contentKey, meta.contentKey != key {
            return false
        }
        return (now - meta.uptime) >= 0 && (now - meta.uptime) <= maxAge
    }

    func shouldSkipCapture(
        forTabId id: String,
        isIncognito: Bool,
        hasCachedImage: Bool,
        contentKey: String,
        maxAge: TimeInterval,
        now: TimeInterval
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito && incognitoPrivacyBlocked {
            return true
        }
        if let inFlight = inFlightCaptureByTabId[id], inFlight.contentKey == contentKey {
            return true
        }
        if hasCachedImage,
           let meta = capturedMetaById[id],
           meta.contentKey == contentKey,
           (now - meta.uptime) >= 0 && (now - meta.uptime) <= maxAge {
            return true
        }
        return false
    }

    func beginCaptureToken(
        forTabId id: String,
        isIncognito: Bool,
        contentKey: String
    ) -> CaptureToken? {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito && incognitoPrivacyBlocked {
            return nil
        }
        nextCaptureId &+= 1
        let cid = nextCaptureId
        inFlightCaptureByTabId[id] = (captureId: cid, contentKey: contentKey, isIncognito: isIncognito)
        return CaptureToken(
            tabId: id,
            isIncognito: isIncognito,
            resetGen: storeResetGeneration,
            tabGen: tabGenerationById[id] ?? 0,
            incogGen: incognitoGeneration,
            captureId: cid,
            contentKey: contentKey
        )
    }

    func finishCaptureToken(_ token: CaptureToken) {
        lock.lock()
        defer { lock.unlock() }
        if let cur = inFlightCaptureByTabId[token.tabId], cur.captureId == token.captureId {
            inFlightCaptureByTabId.removeValue(forKey: token.tabId)
        }
    }

    func commitStore(
        forTabId id: String,
        isIncognito: Bool,
        contentKey: String?,
        expectedToken: CaptureToken?,
        now: TimeInterval
    ) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito && incognitoPrivacyBlocked {
            return nil
        }
        if let token = expectedToken {
            guard token.tabId == id,
                  token.isIncognito == isIncognito,
                  token.resetGen == storeResetGeneration,
                  token.tabGen == (tabGenerationById[id] ?? 0),
                  (!isIncognito || token.incogGen == incognitoGeneration) else {
                return nil
            }
        }
        let newGen = (tabGenerationById[id] ?? 0) &+ 1
        tabGenerationById[id] = newGen
        capturedMetaById[id] = (uptime: now, contentKey: contentKey ?? "", isIncognito: isIncognito)
        return newGen
    }

    func shouldWriteDiskJPEG(forTabId id: String, writeTabGen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (tabGenerationById[id] ?? 0) == writeTabGen
    }

    func clearCapturedMeta(forTabId id: String) {
        lock.lock()
        defer { lock.unlock() }
        capturedMetaById.removeValue(forKey: id)
    }

    func markRemoved(tabId id: String) {
        lock.lock()
        defer { lock.unlock() }
        tabGenerationById[id] = (tabGenerationById[id] ?? 0) &+ 1
        inFlightCaptureByTabId.removeValue(forKey: id)
        capturedMetaById.removeValue(forKey: id)
    }

    func markClearIncognito(incognitoTabIds: [String]) {
        lock.lock()
        defer { lock.unlock() }
        incognitoGeneration &+= 1
        var idsToBump = Set(incognitoTabIds)
        for (tid, entry) in inFlightCaptureByTabId where entry.isIncognito {
            idsToBump.insert(tid)
        }
        for (tid, meta) in capturedMetaById where meta.isIncognito {
            idsToBump.insert(tid)
        }
        inFlightCaptureByTabId = inFlightCaptureByTabId.filter { !$0.value.isIncognito }
        capturedMetaById = capturedMetaById.filter { !$0.value.isIncognito }
        for tid in idsToBump {
            tabGenerationById[tid] = (tabGenerationById[tid] ?? 0) &+ 1
        }
    }

    func markPurgeMemoryCache() {
        lock.lock()
        defer { lock.unlock() }
        storeResetGeneration &+= 1
        incognitoGeneration &+= 1
        capturedMetaById.removeAll()
    }

    func pruneDeadTabGenerations(validTabIds: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        let inFlightIds = Set(inFlightCaptureByTabId.keys)
        tabGenerationById = tabGenerationById.filter { validTabIds.contains($0.key) || inFlightIds.contains($0.key) }
        capturedMetaById = capturedMetaById.filter { validTabIds.contains($0.key) }
    }
}

enum JBCookiePrewarmGate {
    static func shouldSkipPrewarm(
        isPersistent: Bool,
        liveNetPIDs: [Int32],
        warmedNetPID: Int32?
    ) -> Bool {
        guard isPersistent else { return true }
        guard !liveNetPIDs.isEmpty else { return false }
        if liveNetPIDs.contains(where: { $0 <= 0 }) {
            return false
        }
        guard let warmed = warmedNetPID, warmed > 0 else {
            return false
        }
        return liveNetPIDs.allSatisfy { $0 == warmed }
    }
}
// JB_STEP2A_SNAPSHOT_CORE_END

final class TabSnapshotStore {
    static let shared = TabSnapshotStore()

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.lili.jetbrowser.snapshots", qos: .utility)
    private let guardCore = JBSnapshotGuardCore()
    private var memoryCache: [String: UIImage] = [:]
    private var lruOrder: [String] = []
    private var incognitoCache: [String: UIImage] = [:]
    private var incognitoLruOrder: [String] = []
    private let maxMemoryItems = 8
    private let maxIncognitoItems = 6

    private init() {}

    func setIncognitoThumbnailPrivacyEnabled(_ enabled: Bool) {
        lock.lock()
        let shouldClear = guardCore.setIncognitoPrivacyBlocked(enabled)
        if shouldClear {
            incognitoCache.removeAll()
            incognitoLruOrder.removeAll()
        }
        lock.unlock()
    }

    static func captureDownsampledImage(from view: UIView) -> UIImage? {
        let bounds = view.bounds
        guard bounds.width > 20, bounds.height > 20 else { return nil }
        let screenScale = Double(max(1.0, UIScreen.main.scale))
        let targetPx = JBSnapshotGeometry.targetPixelSize(
            origWidth: Double(bounds.width) * screenScale,
            origHeight: Double(bounds.height) * screenScale
        )
        guard targetPx.width > 0, targetPx.height > 0 else { return nil }
        let targetSize = CGSize(width: CGFloat(targetPx.width), height: CGFloat(targetPx.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            view.drawHierarchy(in: CGRect(origin: .zero, size: targetSize), afterScreenUpdates: false)
        }
    }

    static func downsampleIfNeeded(_ image: UIImage) -> UIImage {
        let origPxW: Double
        let origPxH: Double
        if let cg = image.cgImage {
            origPxW = Double(cg.width)
            origPxH = Double(cg.height)
        } else {
            let s = Double(max(1.0, image.scale))
            origPxW = Double(image.size.width) * s
            origPxH = Double(image.size.height) * s
        }
        guard origPxW > 0, origPxH > 0 else { return image }
        if origPxW <= JBSnapshotGeometry.targetMaxPixelWidth,
           origPxH <= JBSnapshotGeometry.targetMaxPixelHeight {
            return image
        }
        let targetPx = JBSnapshotGeometry.targetPixelSize(origWidth: origPxW, origHeight: origPxH)
        guard targetPx.width > 0, targetPx.height > 0 else { return image }

        let imgScale = max(1.0, image.scale)
        let thumbPointSize = CGSize(
            width: CGFloat(targetPx.width) / imgScale,
            height: CGFloat(targetPx.height) / imgScale
        )
        if let thumb = image.preparingThumbnail(of: thumbPointSize) {
            let thumbW = Double(thumb.cgImage?.width ?? Int((thumb.size.width * thumb.scale).rounded()))
            let thumbH = Double(thumb.cgImage?.height ?? Int((thumb.size.height * thumb.scale).rounded()))
            if thumbW <= JBSnapshotGeometry.targetMaxPixelWidth + 2.0,
               thumbH <= JBSnapshotGeometry.targetMaxPixelHeight + 2.0,
               thumbW >= Double(targetPx.width) - 4.0,
               thumbH >= Double(targetPx.height) - 4.0 {
                return thumb
            }
        }

        let targetSize = CGSize(width: CGFloat(targetPx.width), height: CGFloat(targetPx.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func filePath(forTabId id: String) -> String {
        let safe = id.replacingOccurrences(of: "/", with: "_")
        return (JBStoragePaths.snapshotsDir as NSString).appendingPathComponent("\(safe).jpg")
    }

    func hasFreshSnapshot(
        forTabId id: String,
        isIncognito: Bool,
        contentKey: String? = nil,
        maxAge: TimeInterval = 2.5
    ) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        let hasImg = isIncognito ? (incognitoCache[id] != nil) : (memoryCache[id] != nil)
        return guardCore.isFresh(
            forTabId: id,
            isIncognito: isIncognito,
            hasCachedImage: hasImg,
            contentKey: contentKey,
            maxAge: maxAge,
            now: now
        )
    }

    func shouldSkipCapture(
        forTabId id: String,
        isIncognito: Bool,
        contentKey: String,
        maxAge: TimeInterval = 2.5
    ) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        let hasImg = isIncognito ? (incognitoCache[id] != nil) : (memoryCache[id] != nil)
        return guardCore.shouldSkipCapture(
            forTabId: id,
            isIncognito: isIncognito,
            hasCachedImage: hasImg,
            contentKey: contentKey,
            maxAge: maxAge,
            now: now
        )
    }

    func beginCaptureToken(
        forTabId id: String,
        isIncognito: Bool,
        contentKey: String
    ) -> JBSnapshotGuardCore.CaptureToken? {
        lock.lock()
        defer { lock.unlock() }
        return guardCore.beginCaptureToken(
            forTabId: id,
            isIncognito: isIncognito,
            contentKey: contentKey
        )
    }

    func finishCaptureToken(_ token: JBSnapshotGuardCore.CaptureToken) {
        lock.lock()
        guardCore.finishCaptureToken(token)
        lock.unlock()
    }

    func cachedImage(forTabId id: String, isIncognito: Bool) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        if isIncognito {
            if guardCore.isIncognitoPrivacyBlocked() {
                return nil
            }
            if let hit = incognitoCache[id] {
                touchIncognitoLRULocked(id: id)
                return hit
            }
            return nil
        }
        if let hit = memoryCache[id] {
            touchLRULocked(id: id)
            return hit
        }
        return nil
    }

    func loadImageAsync(forTabId id: String, isIncognito: Bool, completion: @escaping (UIImage?) -> Void) {
        if let hit = cachedImage(forTabId: id, isIncognito: isIncognito) {
            if Thread.isMainThread {
                completion(hit)
            } else {
                DispatchQueue.main.async { completion(hit) }
            }
            return
        }
        if isIncognito {
            if Thread.isMainThread {
                completion(nil)
            } else {
                DispatchQueue.main.async { completion(nil) }
            }
            return
        }
        lock.lock()
        let loadToken = guardCore.beginLoadToken(forTabId: id, isIncognito: isIncognito)
        lock.unlock()
        guard let token = loadToken else {
            if Thread.isMainThread {
                completion(nil)
            } else {
                DispatchQueue.main.async { completion(nil) }
            }
            return
        }
        let path = filePath(forTabId: id)
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let raw = UIImage(data: data) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let sized = Self.downsampleIfNeeded(raw)
            let decoded = sized.preparingForDisplay() ?? sized
            self.lock.lock()
            let allowed = self.guardCore.canCommitLoadedImage(token: token, isIncognito: isIncognito)
            if allowed {
                self.storeInMemoryLRULocked(id: id, image: decoded)
            }
            self.lock.unlock()
            DispatchQueue.main.async {
                completion(allowed ? decoded : nil)
            }
        }
    }

    @discardableResult
    func store(
        image: UIImage,
        forTabId id: String,
        isIncognito: Bool,
        contentKey: String? = nil,
        expectedToken: JBSnapshotGuardCore.CaptureToken? = nil
    ) -> Bool {
        if isIncognito && guardCore.isIncognitoPrivacyBlocked() {
            return false
        }
        let normalized = Self.downsampleIfNeeded(image)
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard let writeGen = guardCore.commitStore(
            forTabId: id,
            isIncognito: isIncognito,
            contentKey: contentKey,
            expectedToken: expectedToken,
            now: now
        ) else {
            lock.unlock()
            return false
        }
        if isIncognito {
            storeInIncognitoLRULocked(id: id, image: normalized)
            lock.unlock()
            return true
        }
        storeInMemoryLRULocked(id: id, image: normalized)
        lock.unlock()

        let path = filePath(forTabId: id)
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.guardCore.shouldWriteDiskJPEG(forTabId: id, writeTabGen: writeGen) else { return }
            if let jpeg = normalized.jpegData(compressionQuality: 0.72) {
                guard self.guardCore.shouldWriteDiskJPEG(forTabId: id, writeTabGen: writeGen) else { return }
                try? jpeg.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
        }
        return true
    }

    private func touchLRULocked(id: String) {
        if let idx = lruOrder.firstIndex(of: id), idx != lruOrder.count - 1 {
            lruOrder.remove(at: idx)
            lruOrder.append(id)
        }
    }

    private func touchIncognitoLRULocked(id: String) {
        if let idx = incognitoLruOrder.firstIndex(of: id), idx != incognitoLruOrder.count - 1 {
            incognitoLruOrder.remove(at: idx)
            incognitoLruOrder.append(id)
        }
    }

    private func storeInMemoryLRULocked(id: String, image: UIImage) {
        if memoryCache[id] == nil {
            if lruOrder.count >= maxMemoryItems, let oldest = lruOrder.first {
                lruOrder.removeFirst()
                memoryCache.removeValue(forKey: oldest)
                guardCore.clearCapturedMeta(forTabId: oldest)
            }
            lruOrder.append(id)
        } else {
            touchLRULocked(id: id)
        }
        memoryCache[id] = image
    }

    private func storeInIncognitoLRULocked(id: String, image: UIImage) {
        if incognitoCache[id] == nil {
            if incognitoLruOrder.count >= maxIncognitoItems, let oldest = incognitoLruOrder.first {
                incognitoLruOrder.removeFirst()
                incognitoCache.removeValue(forKey: oldest)
                guardCore.clearCapturedMeta(forTabId: oldest)
            }
            incognitoLruOrder.append(id)
        } else {
            touchIncognitoLRULocked(id: id)
        }
        incognitoCache[id] = image
    }

    func remove(forTabId id: String) {
        lock.lock()
        memoryCache.removeValue(forKey: id)
        lruOrder.removeAll { $0 == id }
        incognitoCache.removeValue(forKey: id)
        incognitoLruOrder.removeAll { $0 == id }
        guardCore.markRemoved(tabId: id)
        lock.unlock()

        let path = filePath(forTabId: id)
        ioQueue.async {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    func clearIncognito() {
        lock.lock()
        let incIds = Array(incognitoCache.keys)
        incognitoCache.removeAll()
        incognitoLruOrder.removeAll()
        guardCore.markClearIncognito(incognitoTabIds: incIds)
        lock.unlock()
    }

    func purgeMemoryCache() {
        lock.lock()
        memoryCache.removeAll()
        lruOrder.removeAll()
        incognitoCache.removeAll()
        incognitoLruOrder.removeAll()
        guardCore.markPurgeMemoryCache()
        lock.unlock()
    }

    func pruneOrphanFiles(validTabIds: Set<String>) {
        lock.lock()
        guardCore.pruneDeadTabGenerations(validTabIds: validTabIds)
        lock.unlock()

        let validFiles = Set(validTabIds.map { "\($0.replacingOccurrences(of: "/", with: "_")).jpg" })
        let dir = JBStoragePaths.snapshotsDir
        ioQueue.async {
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
            for f in files where f.hasSuffix(".jpg") && !validFiles.contains(f) {
                try? FileManager.default.removeItem(atPath: (dir as NSString).appendingPathComponent(f))
            }
        }
    }
}
