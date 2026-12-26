import CommonCrypto
import Foundation
import Security
import SQLite3

extension Notification.Name {
    static let jbBookmarksDidChange = Notification.Name("com.lili.jetbrowser.bookmarksDidChange")
    static let jbBookmarkSyncStatusDidChange = Notification.Name("com.lili.jetbrowser.bookmarkSyncStatusDidChange")
}

enum BookmarkNodeKind: String, Codable {
    case folder = "folder"
    case bookmark = "bookmark"
}

struct BookmarkNode: Identifiable, Codable, Equatable {
    var id: String
    var parentId: String?
    var kind: BookmarkNodeKind
    var title: String
    var urlString: String
    var sortIndex: Int
    var isFavorite: Bool
    var createdAt: TimeInterval
    var updatedAt: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id
        case parentId
        case kind
        case title
        case urlString
        case sortIndex
        case isFavorite
        case createdAt
        case updatedAt
    }

    init(
        id: String = UUID().uuidString,
        parentId: String? = nil,
        kind: BookmarkNodeKind,
        title: String,
        urlString: String = "",
        sortIndex: Int = 0,
        isFavorite: Bool = false,
        createdAt: TimeInterval = Date().timeIntervalSince1970,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.parentId = (parentId?.isEmpty == true) ? nil : parentId
        self.kind = kind
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.urlString = kind == .bookmark ? JBURLHelper.sanitizePersistedURL(urlString) : ""
        self.sortIndex = sortIndex
        self.isFavorite = (kind == .bookmark) ? isFavorite : false
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let decodedKind = try? c.decodeIfPresent(BookmarkNodeKind.self, forKey: .kind) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Invalid bookmark kind")
        }
        let rawURL = (try? c.decodeIfPresent(String.self, forKey: .urlString)) ?? ""
        let sanitizedURL = (decodedKind == .bookmark) ? JBURLHelper.sanitizePersistedURL(rawURL) : ""
        if decodedKind == .bookmark && sanitizedURL.isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .urlString, in: c, debugDescription: "Empty bookmark url")
        }
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        self.parentId = (try? c.decodeIfPresent(String.self, forKey: .parentId)).flatMap { $0.isEmpty ? nil : $0 }
        self.kind = decodedKind
        self.title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.urlString = sanitizedURL
        self.sortIndex = (try? c.decodeIfPresent(Int.self, forKey: .sortIndex)) ?? 0
        self.isFavorite = (decodedKind == .bookmark) ? ((try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)) ?? false) : false
        let created = (try? c.decodeIfPresent(TimeInterval.self, forKey: .createdAt)) ?? 0
        self.createdAt = created
        self.updatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt)) ?? created
    }
}

struct BookmarkTombstone: Codable, Equatable {
    var id: String
    var canonicalKey: String
    var deletedAt: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id
        case canonicalKey
        case deletedAt
    }

    init(id: String, canonicalKey: String, deletedAt: TimeInterval) {
        self.id = id
        self.canonicalKey = canonicalKey
        self.deletedAt = deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = try? c.decodeIfPresent(String.self, forKey: .canonicalKey), !key.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .canonicalKey, in: c, debugDescription: "Empty tombstone key")
        }
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        self.canonicalKey = key
        self.deletedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .deletedAt)) ?? 0
    }
}

struct BookmarkStoreData: Codable {
    var schemaVersion: Int = 1
    var nodes: [BookmarkNode] = []
    var tombstones: [BookmarkTombstone] = []
    var lastHTMLDigest: String = ""

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case nodes
        case tombstones
        case lastHTMLDigest
    }

    init(
        schemaVersion: Int = 1,
        nodes: [BookmarkNode] = [],
        tombstones: [BookmarkTombstone] = [],
        lastHTMLDigest: String = ""
    ) {
        self.schemaVersion = schemaVersion
        self.nodes = nodes
        self.tombstones = tombstones
        self.lastHTMLDigest = lastHTMLDigest
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.nodes) else {
            throw DecodingError.keyNotFound(
                CodingKeys.nodes,
                DecodingError.Context(codingPath: c.codingPath, debugDescription: "Missing nodes key in BookmarkStoreData")
            )
        }
        let wrappedNodes = try c.decode([JBFailableDecodable<BookmarkNode>].self, forKey: .nodes)
        self.nodes = wrappedNodes.compactMap { $0.value }
        self.schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        self.tombstones = (try? c.decodeIfPresent([JBFailableDecodable<BookmarkTombstone>].self, forKey: .tombstones))?.compactMap { $0.value } ?? []
        self.lastHTMLDigest = (try? c.decodeIfPresent(String.self, forKey: .lastHTMLDigest)) ?? ""
    }
}

enum BookmarkMoveResult: Equatable {
    case moved(BookmarkNode)
    case mergedIntoExisting(BookmarkNode)
    case unchanged(BookmarkNode)
    case invalidBookmark
    case invalidTargetFolder
}

struct BookmarkFolderOption: Identifiable, Equatable {
    let folderId: String?
    let title: String
    let fullPathDisplay: String
    let depth: Int
    let directBookmarkCount: Int
    let totalDescendantCount: Int

    var id: String { folderId ?? "__ROOT__" }
}

enum GitHubSyncMode: String, CaseIterable, Codable {
    case gist = "gist"
    case repo = "repo"

    var displayName: String {
        switch self {
        case .gist: return "GitHub Gist 模式（默认极简）"
        case .repo: return "GitHub 仓库模式（对接 Floccus）"
        }
    }
}

enum JBKeychainTokenError: Error, Equatable {
    case osStatus(OSStatus)
    case invalidUTF8
    case readBackMismatch

    var statusCode: OSStatus {
        switch self {
        case .osStatus(let status): return status
        case .invalidUTF8: return errSecDecode
        case .readBackMismatch: return errSecIO
        }
    }

    var logTag: String {
        switch self {
        case .osStatus(let status): return "\(status)"
        case .invalidUTF8: return "invalid_utf8"
        case .readBackMismatch: return "readback_mismatch"
        }
    }
}

protocol JBBookmarkTokenStore {
    func loadToken() -> Result<String?, JBKeychainTokenError>
    func saveToken(_ token: String) -> Result<Void, JBKeychainTokenError>
    func deleteToken() -> Result<Void, JBKeychainTokenError>
}

final class JBKeychainBookmarkTokenStore: JBBookmarkTokenStore {
    private let service = "com.lili.jetbrowser.bookmark-sync"
    private let account = "github-token"

    private func baseQuery() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    func loadToken() -> Result<String?, JBKeychainTokenError> {
        var query = baseQuery()
        query[kSecReturnData as String] = kCFBooleanTrue as Any
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return .success(nil)
        }
        guard status == errSecSuccess else {
            return .failure(.osStatus(status))
        }
        guard let data = item as? Data,
              let decoded = String(data: data, encoding: .utf8) else {
            return .failure(.invalidUTF8)
        }
        return .success(decoded)
    }

    func saveToken(_ token: String) -> Result<Void, JBKeychainTokenError> {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteToken()
        }
        guard let data = trimmed.data(using: .utf8) else {
            return .failure(.invalidUTF8)
        }
        let query = baseQuery()
        let attrsToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attrsToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query as CFDictionary, attrsToUpdate as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            return .failure(.osStatus(status))
        }
        return .success(())
    }

    func deleteToken() -> Result<Void, JBKeychainTokenError> {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return .success(())
        }
        return .failure(.osStatus(status))
    }
}

struct GitHubSyncSettings: Codable, Equatable {
    var enabled: Bool = false
    var mode: GitHubSyncMode = .gist
    var token: String = ""
    var gistId: String = ""
    var repoFullName: String = ""
    var branch: String = "main"
    var filePath: String = "bookmarks.xbel"
    var autoSyncEnabled: Bool = true
    var lastSyncAt: TimeInterval = 0
    var lastSyncSummary: String = "尚未同步"

    private enum CodingKeys: String, CodingKey {
        case enabled
        case mode
        case gistId
        case repoFullName
        case branch
        case filePath
        case autoSyncEnabled
        case lastSyncAt
        case lastSyncSummary
    }

    init(
        enabled: Bool = false,
        mode: GitHubSyncMode = .gist,
        token: String = "",
        gistId: String = "",
        repoFullName: String = "",
        branch: String = "main",
        filePath: String = "bookmarks.xbel",
        autoSyncEnabled: Bool = true,
        lastSyncAt: TimeInterval = 0,
        lastSyncSummary: String = "尚未同步"
    ) {
        self.enabled = enabled
        self.mode = mode
        self.token = token
        self.gistId = gistId
        self.repoFullName = repoFullName
        self.branch = branch
        self.filePath = filePath
        self.autoSyncEnabled = autoSyncEnabled
        self.lastSyncAt = lastSyncAt
        self.lastSyncSummary = lastSyncSummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        self.mode = (try? c.decodeIfPresent(GitHubSyncMode.self, forKey: .mode)) ?? .gist
        self.token = ""
        self.gistId = (try? c.decodeIfPresent(String.self, forKey: .gistId)) ?? ""
        self.repoFullName = (try? c.decodeIfPresent(String.self, forKey: .repoFullName)) ?? ""
        self.branch = (try? c.decodeIfPresent(String.self, forKey: .branch)) ?? "main"
        self.filePath = (try? c.decodeIfPresent(String.self, forKey: .filePath)) ?? "bookmarks.xbel"
        self.autoSyncEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .autoSyncEnabled)) ?? true
        self.lastSyncAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .lastSyncAt)) ?? 0
        self.lastSyncSummary = (try? c.decodeIfPresent(String.self, forKey: .lastSyncSummary)) ?? "尚未同步"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(mode, forKey: .mode)
        try c.encode(gistId, forKey: .gistId)
        try c.encode(repoFullName, forKey: .repoFullName)
        try c.encode(branch, forKey: .branch)
        try c.encode(filePath, forKey: .filePath)
        try c.encode(autoSyncEnabled, forKey: .autoSyncEnabled)
        try c.encode(lastSyncAt, forKey: .lastSyncAt)
        try c.encode(lastSyncSummary, forKey: .lastSyncSummary)
    }

    static var filePathOnDisk: String {
        JBStoragePaths.githubSyncSettingsPath
    }

    static func load(from path: String = GitHubSyncSettings.filePathOnDisk) -> GitHubSyncSettings {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let decoded = try? JSONDecoder().decode(GitHubSyncSettings.self, from: data) {
            return decoded
        }
        return GitHubSyncSettings()
    }

    func save(to path: String = GitHubSyncSettings.filePathOnDisk) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        _ = BookmarkSyncEngine.writeProtectedFile(data, toPath: path)
    }

    var isConfigured: Bool {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if mode == .repo {
            let r = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
            let p = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
            return r.contains("/") && !p.isEmpty
        }
        return true
    }
}

// MARK: - Three-Way Sync Base Snapshot & Merge Engine

struct BookmarkSyncBaseEntry: Codable, Equatable {
    var canonicalKey: String
    var kind: BookmarkNodeKind
    var title: String
    var urlString: String       // 文件夹为 ""
    var parentPath: String      // 规范化父路径，根目录为 ""
    var updatedAt: TimeInterval
}

struct BookmarkSyncBase: Codable, Equatable {
    static let currentSchemaVersion: Int = 1
    var schemaVersion: Int = BookmarkSyncBase.currentSchemaVersion
    var targetFingerprint: String
    var syncedAt: TimeInterval
    var entries: [BookmarkSyncBaseEntry]

    static func make(from nodes: [BookmarkNode], targetFingerprint: String, syncedAt: TimeInterval) -> BookmarkSyncBase {
        let folderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: nodes)
        var byKey: [String: BookmarkSyncBaseEntry] = [:]
        for node in nodes {
            if node.kind == .bookmark && node.urlString.isEmpty { continue }
            let key = BookmarkSyncEngine.canonicalKey(for: node, folderPaths: folderPaths)
            let pPath = node.parentId.flatMap { folderPaths[$0] } ?? ""
            let entry = BookmarkSyncBaseEntry(
                canonicalKey: key,
                kind: node.kind,
                title: node.title,
                urlString: node.kind == .bookmark ? node.urlString : "",
                parentPath: pPath,
                updatedAt: node.updatedAt
            )
            if let existing = byKey[key] {
                if entry.updatedAt > existing.updatedAt {
                    byKey[key] = entry
                }
            } else {
                byKey[key] = entry
            }
        }
        let sortedEntries = byKey.values.sorted { $0.canonicalKey < $1.canonicalKey }
        return BookmarkSyncBase(
            schemaVersion: BookmarkSyncBase.currentSchemaVersion,
            targetFingerprint: targetFingerprint,
            syncedAt: syncedAt,
            entries: sortedEntries
        )
    }
}

struct ParsedBookmarkNode: Equatable {
    var node: BookmarkNode
    var hasExplicitModifiedAt: Bool
}

enum BookmarkParseError: Error, LocalizedError, Equatable {
    case invalidUTF8
    case malformedXBEL(String)
    case malformedHTML(String)

    var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            return "书签文件 UTF-8 编码无效"
        case .malformedXBEL(let detail):
            return "远端 XBEL XML 解析失败（已中止合并以防误删）：\(detail)"
        case .malformedHTML(let detail):
            return "远端书签 HTML 解析失败（已中止合并以防误删）：\(detail)"
        }
    }
}

struct BookmarkThreeWayMergeResult: Equatable {
    var nodes: [BookmarkNode]
    var addedTombstones: [BookmarkTombstone]
    var clearedTombstoneKeys: Set<String>
    var keptCount: Int
    var addedCount: Int
    var deletedCount: Int
    var conflictCount: Int
    var changedCount: Int
}

enum BookmarkThreeWayMerger {
    static func normalizedComparableURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") {
            s.removeLast()
        }
        if let schemeRange = s.range(of: "://") {
            let afterScheme = schemeRange.upperBound
            let hostEnd = s[afterScheme...].firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? s.endIndex
            return String(s[..<hostEnd]).lowercased() + String(s[hostEnd...])
        }
        if let delim = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            return String(s[..<delim]).lowercased() + String(s[delim...])
        }
        return s.lowercased()
    }

    private static func isSemanticallyChanged(_ node: BookmarkNode, from base: BookmarkSyncBaseEntry) -> Bool {
        if node.kind == .bookmark {
            return node.title != base.title ||
                normalizedComparableURL(node.urlString) != normalizedComparableURL(base.urlString)
        }
        return node.title != base.title
    }

    private static func parentPathFromFolderKey(_ fKey: String) -> String {
        let own = String(fKey.dropFirst(2))
        guard let slash = own.lastIndex(of: "/") else { return "" }
        return String(own[..<slash])
    }

    static func parentPathFromBookmarkKey(_ bKey: String) -> String {
        let body = String(bKey.dropFirst(2))
        guard let bar = body.firstIndex(of: "|") else { return "" }
        return String(body[..<bar])
    }

    static func unescapeSegment(_ seg: String) -> String {
        return seg
            .replacingOccurrences(of: "%7C", with: "|")
            .replacingOccurrences(of: "%7c", with: "|")
            .replacingOccurrences(of: "%2F", with: "/")
            .replacingOccurrences(of: "%2f", with: "/")
            .replacingOccurrences(of: "%25", with: "%")
    }

    private static func materializeRemote(
        _ parsed: ParsedBookmarkNode,
        remoteCarriesFavorite: Bool,
        now: TimeInterval
    ) -> BookmarkNode {
        var n = parsed.node
        if n.createdAt <= 0 { n.createdAt = now }
        if n.updatedAt <= 0 { n.updatedAt = now }
        if !remoteCarriesFavorite && n.kind == .bookmark {
            n.isFavorite = false
        }
        return n
    }

    private static func deduplicateLocal(_ nodes: [BookmarkNode]) -> [String: BookmarkNode] {
        let folderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: nodes)
        var result: [String: BookmarkNode] = [:]
        for n in nodes {
            if n.kind == .bookmark && n.urlString.isEmpty { continue }
            let key = BookmarkSyncEngine.canonicalKey(for: n, folderPaths: folderPaths)
            if let existing = result[key] {
                if n.updatedAt > existing.updatedAt ||
                   (n.updatedAt == existing.updatedAt && (n.sortIndex < existing.sortIndex || (n.sortIndex == existing.sortIndex && n.id < existing.id))) {
                    result[key] = n
                }
            } else {
                result[key] = n
            }
        }
        return result
    }

    private static func deduplicateRemote(_ items: [ParsedBookmarkNode]) -> [String: ParsedBookmarkNode] {
        let folderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: items.map { $0.node })
        var result: [String: ParsedBookmarkNode] = [:]
        for item in items {
            let n = item.node
            if n.kind == .bookmark && n.urlString.isEmpty { continue }
            let key = BookmarkSyncEngine.canonicalKey(for: n, folderPaths: folderPaths)
            if let existing = result[key] {
                let takeNew: Bool
                if item.hasExplicitModifiedAt != existing.hasExplicitModifiedAt {
                    takeNew = item.hasExplicitModifiedAt
                } else if n.updatedAt != existing.node.updatedAt {
                    takeNew = n.updatedAt > existing.node.updatedAt
                } else if n.sortIndex != existing.node.sortIndex {
                    takeNew = n.sortIndex < existing.node.sortIndex
                } else {
                    takeNew = n.id < existing.node.id
                }
                if takeNew {
                    result[key] = item
                }
            } else {
                result[key] = item
            }
        }
        return result
    }

    static func merge(
        base: BookmarkSyncBase?,
        localNodes: [BookmarkNode],
        remoteNodes: [ParsedBookmarkNode],
        remoteCarriesFavorite: Bool,
        now: TimeInterval
    ) -> BookmarkThreeWayMergeResult {
        let localByKey = deduplicateLocal(localNodes)
        let remoteByKey = deduplicateRemote(remoteNodes)
        var baseByKey: [String: BookmarkSyncBaseEntry] = [:]
        if let base = base {
            for e in base.entries {
                baseByKey[e.canonicalKey] = e
            }
        }

        var survivingFolders: [String: BookmarkNode] = [:]
        var survivingBookmarks: [String: (node: BookmarkNode, parentPath: String)] = [:]
        var addedTombstonesByKey: [String: BookmarkTombstone] = [:]
        var clearedTombstoneKeys: Set<String> = []
        var deletedKeys: Set<String> = []

        var keptCount = 0
        var addedCount = 0
        var deletedCount = 0
        var conflictCount = 0
        var changedCount = 0

        func storeSurviving(key: String, node: BookmarkNode) {
            if node.kind == .folder {
                survivingFolders[key] = node
            } else {
                survivingBookmarks[key] = (node: node, parentPath: parentPathFromBookmarkKey(key))
            }
        }

        func applyRemoteMeta(onto local: BookmarkNode, from remote: ParsedBookmarkNode) -> BookmarkNode {
            var updated = local
            updated.title = remote.node.title
            if local.kind == .bookmark {
                updated.urlString = remote.node.urlString
                if remoteCarriesFavorite {
                    updated.isFavorite = local.isFavorite || remote.node.isFavorite
                }
            }
            updated.updatedAt = (remote.hasExplicitModifiedAt && remote.node.updatedAt > 0) ? remote.node.updatedAt : now
            return updated
        }

        if base == nil {
            // Safe union merge: NEVER delete any local or remote node
            let allKeys = Set(localByKey.keys).union(remoteByKey.keys).sorted()
            for key in allKeys {
                let l = localByKey[key]
                let r = remoteByKey[key]
                switch (l, r) {
                case (let local?, nil):
                    storeSurviving(key: key, node: local)
                    keptCount += 1
                case (nil, let remote?):
                    let mat = materializeRemote(remote, remoteCarriesFavorite: remoteCarriesFavorite, now: now)
                    storeSurviving(key: key, node: mat)
                    clearedTombstoneKeys.insert(key)
                    addedCount += 1
                    changedCount += 1
                case (let local?, let remote?):
                    let sameContent = (local.title == remote.node.title) &&
                        (local.kind == .folder || normalizedComparableURL(local.urlString) == normalizedComparableURL(remote.node.urlString))
                    if sameContent {
                        storeSurviving(key: key, node: local)
                        keptCount += 1
                    } else if remote.hasExplicitModifiedAt && remote.node.updatedAt > local.updatedAt {
                        storeSurviving(key: key, node: applyRemoteMeta(onto: local, from: remote))
                        keptCount += 1
                        changedCount += 1
                    } else {
                        storeSurviving(key: key, node: local)
                        keptCount += 1
                    }
                    clearedTombstoneKeys.insert(key)
                case (nil, nil):
                    break
                }
            }
        } else {
            let allKeys = Set(baseByKey.keys).union(localByKey.keys).union(remoteByKey.keys).sorted()
            for key in allKeys {
                let b = baseByKey[key]
                let l = localByKey[key]
                let r = remoteByKey[key]

                switch (b, l, r) {
                case (nil, let local?, nil):
                    // 1. Local added
                    storeSurviving(key: key, node: local)
                    clearedTombstoneKeys.insert(key)
                    keptCount += 1

                case (nil, nil, let remote?):
                    // 2. Remote added
                    let mat = materializeRemote(remote, remoteCarriesFavorite: remoteCarriesFavorite, now: now)
                    storeSurviving(key: key, node: mat)
                    clearedTombstoneKeys.insert(key)
                    addedCount += 1
                    changedCount += 1

                case (nil, let local?, let remote?):
                    // 3. Both added -> deduplicate to 1
                    let sameContent = (local.title == remote.node.title) &&
                        (local.kind == .folder || normalizedComparableURL(local.urlString) == normalizedComparableURL(remote.node.urlString))
                    if sameContent {
                        storeSurviving(key: key, node: local)
                        keptCount += 1
                    } else if remote.hasExplicitModifiedAt && remote.node.updatedAt > local.updatedAt {
                        storeSurviving(key: key, node: applyRemoteMeta(onto: local, from: remote))
                        keptCount += 1
                        changedCount += 1
                    } else {
                        storeSurviving(key: key, node: local)
                        keptCount += 1
                    }
                    clearedTombstoneKeys.insert(key)

                case (let baseEntry?, nil, let remote?):
                    // 4. Local deleted, remote present
                    let remoteChanged = isSemanticallyChanged(remote.node, from: baseEntry)
                    if !remoteChanged {
                        deletedKeys.insert(key)
                        deletedCount += 1
                        changedCount += 1
                    } else {
                        // Conflict: local delete vs remote modify -> Keep-Modify
                        let mat = materializeRemote(remote, remoteCarriesFavorite: remoteCarriesFavorite, now: now)
                        storeSurviving(key: key, node: mat)
                        clearedTombstoneKeys.insert(key)
                        addedCount += 1
                        conflictCount += 1
                        changedCount += 1
                    }

                case (let baseEntry?, let local?, nil):
                    // 5. Remote deleted, local present
                    let localChanged = isSemanticallyChanged(local, from: baseEntry)
                    if !localChanged {
                        deletedKeys.insert(key)
                        deletedCount += 1
                        changedCount += 1
                        addedTombstonesByKey[key] = BookmarkTombstone(id: local.id, canonicalKey: key, deletedAt: now)
                    } else {
                        // Conflict: local modify vs remote delete -> Keep-Modify
                        storeSurviving(key: key, node: local)
                        clearedTombstoneKeys.insert(key)
                        keptCount += 1
                        conflictCount += 1
                    }

                case (_?, nil, nil):
                    // 6. Both deleted
                    break

                case (let baseEntry?, let local?, let remote?):
                    // 7. Present in base, local, remote
                    let localChanged = isSemanticallyChanged(local, from: baseEntry)
                    let remoteChanged = isSemanticallyChanged(remote.node, from: baseEntry)
                    if !localChanged && !remoteChanged {
                        storeSurviving(key: key, node: local)
                        keptCount += 1
                    } else if localChanged && !remoteChanged {
                        storeSurviving(key: key, node: local)
                        keptCount += 1
                    } else if !localChanged && remoteChanged {
                        storeSurviving(key: key, node: applyRemoteMeta(onto: local, from: remote))
                        keptCount += 1
                        changedCount += 1
                    } else {
                        // Modify vs Modify conflict
                        conflictCount += 1
                        if remote.hasExplicitModifiedAt && remote.node.updatedAt > local.updatedAt {
                            storeSurviving(key: key, node: applyRemoteMeta(onto: local, from: remote))
                            keptCount += 1
                            changedCount += 1
                        } else {
                            storeSurviving(key: key, node: local)
                            keptCount += 1
                        }
                    }

                case (nil, nil, nil):
                    break
                }
            }
        }

        // Ancestor folder closure pass: keep alive ancestor folders for any surviving child (prevent orphan-to-root)
        var requiredParentPaths: Set<String> = []
        for (_, item) in survivingBookmarks where !item.parentPath.isEmpty {
            requiredParentPaths.insert(item.parentPath)
        }
        for fKey in survivingFolders.keys {
            let pPath = parentPathFromFolderKey(fKey)
            if !pPath.isEmpty {
                requiredParentPaths.insert(pPath)
            }
        }

        for fullParentPath in requiredParentPaths.sorted() {
            let segments = fullParentPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            var prefix = ""
            for seg in segments {
                prefix = prefix.isEmpty ? seg : "\(prefix)/\(seg)"
                let fKey = "F:\(prefix)"
                if survivingFolders[fKey] == nil {
                    let restored: BookmarkNode
                    if let lf = localByKey[fKey] {
                        restored = lf
                    } else if let rf = remoteByKey[fKey] {
                        restored = materializeRemote(rf, remoteCarriesFavorite: remoteCarriesFavorite, now: now)
                    } else if let bf = baseByKey[fKey] {
                        let ts = bf.updatedAt > 0 ? bf.updatedAt : now
                        restored = BookmarkNode(
                            kind: .folder,
                            title: bf.title.isEmpty ? unescapeSegment(seg) : bf.title,
                            createdAt: ts,
                            updatedAt: now
                        )
                    } else {
                        restored = BookmarkNode(
                            kind: .folder,
                            title: unescapeSegment(seg),
                            createdAt: now,
                            updatedAt: now
                        )
                    }
                    survivingFolders[fKey] = restored
                    addedTombstonesByKey.removeValue(forKey: fKey)
                    clearedTombstoneKeys.insert(fKey)
                    if deletedKeys.remove(fKey) != nil {
                        deletedCount = max(0, deletedCount - 1)
                        keptCount += 1
                        conflictCount += 1
                    } else {
                        addedCount += 1
                    }
                }
            }
        }

        // Ensure unique node IDs across all surviving nodes and re-link parentId strictly by normalized path
        var usedIds: Set<String> = []
        var folderKeyToId: [String: String] = [:]
        for fKey in survivingFolders.keys.sorted() {
            guard var fNode = survivingFolders[fKey] else { continue }
            if !usedIds.insert(fNode.id).inserted {
                fNode.id = UUID().uuidString
                usedIds.insert(fNode.id)
            }
            survivingFolders[fKey] = fNode
            folderKeyToId[fKey] = fNode.id
        }

        var finalFolders: [BookmarkNode] = []
        for fKey in survivingFolders.keys.sorted() {
            guard var fNode = survivingFolders[fKey] else { continue }
            let pPath = parentPathFromFolderKey(fKey)
            fNode.parentId = pPath.isEmpty ? nil : folderKeyToId["F:\(pPath)"]
            finalFolders.append(fNode)
        }

        var finalBookmarks: [BookmarkNode] = []
        for bKey in survivingBookmarks.keys.sorted() {
            guard let entry = survivingBookmarks[bKey] else { continue }
            var bNode = entry.node
            if !usedIds.insert(bNode.id).inserted {
                bNode.id = UUID().uuidString
                usedIds.insert(bNode.id)
            }
            bNode.parentId = entry.parentPath.isEmpty ? nil : folderKeyToId["F:\(entry.parentPath)"]
            finalBookmarks.append(bNode)
        }

        let sortNodes: (BookmarkNode, BookmarkNode) -> Bool = { a, b in
            if a.sortIndex != b.sortIndex { return a.sortIndex < b.sortIndex }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
        finalFolders.sort(by: sortNodes)
        finalBookmarks.sort(by: sortNodes)

        return BookmarkThreeWayMergeResult(
            nodes: finalFolders + finalBookmarks,
            addedTombstones: Array(addedTombstonesByKey.values),
            clearedTombstoneKeys: clearedTombstoneKeys,
            keptCount: keptCount,
            addedCount: addedCount,
            deletedCount: deletedCount,
            conflictCount: conflictCount,
            changedCount: changedCount
        )
    }
}

// MARK: - Thread-Safe ISO8601 Date & Timestamp Codec

// JB_BM_ISO8601_CORE_START
enum JBBookmarkISO8601Codec {
    private static let lock = NSLock()

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static let standardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    static func parseDate(_ raw: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if let d = fractionalFormatter.date(from: raw) {
            return d
        }
        return standardFormatter.date(from: raw)
    }

    static func parseTimestamp(_ raw: String?) -> TimeInterval? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let num = TimeInterval(raw) {
            if num >= 10_000_000_000 {
                let sec = num / 1000.0
                if sec > 946_684_800 && sec < 10_000_000_000 {
                    return sec
                }
            } else if num > 946_684_800 && num < 10_000_000_000 {
                return num
            }
        }
        if let date = parseDate(raw) {
            return date.timeIntervalSince1970
        }
        return nil
    }

    static func format(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return standardFormatter.string(from: date)
    }

    static func makeLocalFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }
}
// JB_BM_ISO8601_CORE_END

// MARK: - XBEL 1.0 XML Codec (Floccus Desktop Default Format)

private final class XBELParserDelegate: NSObject, XMLParserDelegate {
    var parsedItems: [ParsedBookmarkNode] = []
    var sawXBELRoot: Bool = false
    var sawXBELClose: Bool = false
    var parseErrorMessage: String? = nil

    var hasUnclosedElements: Bool {
        folderStack.count > 1 || inTitleElement || currentBookmarkIndex != nil
    }

    private struct FolderFrame {
        let id: String?
        var titleAssigned: Bool
        var childCount: Int
    }

    private var folderStack: [FolderFrame] = [FolderFrame(id: nil, titleAssigned: true, childCount: 0)]
    private var currentBookmarkIndex: Int?
    private var inTitleElement: Bool = false
    private var titleBuffer: String = ""
    private var usedIds: Set<String> = []

    static func parseTimestamp(_ raw: String?) -> TimeInterval? {
        JBBookmarkISO8601Codec.parseTimestamp(raw)
    }

    private func makeUniqueId(_ baseId: String) -> String {
        if usedIds.insert(baseId).inserted {
            return baseId
        }
        var suffix = 2
        while true {
            let candidate = "\(baseId)-\(suffix)"
            if usedIds.insert(candidate).inserted {
                return candidate
            }
            suffix += 1
        }
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        if lower == "xbel" {
            sawXBELRoot = true
        } else if lower == "folder" {
            let parent = folderStack.last?.id
            let sortIdx = folderStack[folderStack.count - 1].childCount
            folderStack[folderStack.count - 1].childCount += 1

            let rawId = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let baseId = rawId.isEmpty ? UUID().uuidString : "xbel-f-\(rawId)"
            let nodeId = makeUniqueId(baseId)
            let parsedAdded = XBELParserDelegate.parseTimestamp(attributeDict["added"])
            let parsedModified = XBELParserDelegate.parseTimestamp(attributeDict["modified"])
            let hasExplicitMod = (parsedModified != nil || parsedAdded != nil)
            let created = parsedAdded ?? parsedModified ?? 0
            let modified = parsedModified ?? parsedAdded ?? 0

            let folder = BookmarkNode(
                id: nodeId,
                parentId: parent,
                kind: .folder,
                title: "未命名文件夹",
                sortIndex: sortIdx,
                createdAt: created,
                updatedAt: modified
            )
            parsedItems.append(ParsedBookmarkNode(node: folder, hasExplicitModifiedAt: hasExplicitMod))
            folderStack.append(FolderFrame(id: nodeId, titleAssigned: false, childCount: 0))
            currentBookmarkIndex = nil
        } else if lower == "bookmark" {
            guard let href = attributeDict["href"],
                  !JBURLHelper.sanitizePersistedURL(href).isEmpty else {
                currentBookmarkIndex = nil
                return
            }
            let parent = folderStack.last?.id
            let sortIdx = folderStack[folderStack.count - 1].childCount
            folderStack[folderStack.count - 1].childCount += 1

            let rawId = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let baseId = rawId.isEmpty ? UUID().uuidString : "xbel-b-\(rawId)"
            let nodeId = makeUniqueId(baseId)
            let parsedAdded = XBELParserDelegate.parseTimestamp(attributeDict["added"])
            let parsedModified = XBELParserDelegate.parseTimestamp(attributeDict["modified"])
            let hasExplicitMod = (parsedModified != nil || parsedAdded != nil)
            let created = parsedAdded ?? parsedModified ?? 0
            let modified = parsedModified ?? parsedAdded ?? 0

            let bm = BookmarkNode(
                id: nodeId,
                parentId: parent,
                kind: .bookmark,
                title: JBURLHelper.displayDomain(href),
                urlString: href,
                sortIndex: sortIdx,
                isFavorite: false,
                createdAt: created,
                updatedAt: modified
            )
            parsedItems.append(ParsedBookmarkNode(node: bm, hasExplicitModifiedAt: hasExplicitMod))
            currentBookmarkIndex = parsedItems.count - 1
        } else if lower == "title" {
            inTitleElement = true
            titleBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTitleElement {
            titleBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        if lower == "title" {
            inTitleElement = false
            let clean = titleBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if let bmIdx = currentBookmarkIndex, bmIdx < parsedItems.count {
                if !clean.isEmpty {
                    parsedItems[bmIdx].node.title = clean
                }
            } else if folderStack.count > 1 && !folderStack[folderStack.count - 1].titleAssigned {
                folderStack[folderStack.count - 1].titleAssigned = true
                let fid = folderStack[folderStack.count - 1].id
                if let fIdx = parsedItems.lastIndex(where: { $0.node.id == fid }), !clean.isEmpty {
                    parsedItems[fIdx].node.title = clean
                }
            }
        } else if lower == "bookmark" {
            currentBookmarkIndex = nil
        } else if lower == "folder" {
            if folderStack.count > 1 {
                folderStack.removeLast()
            }
        } else if lower == "xbel" {
            sawXBELClose = true
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        parseErrorMessage = parseError.localizedDescription
    }
}

enum BookmarkFormatCodec {
    private static func xmlEscape(_ s: String) -> String {
        return s
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func htmlUnescape(_ s: String) -> String {
        return s
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func serializeXBEL(nodes: [BookmarkNode]) -> String {
        let iso = JBBookmarkISO8601Codec.makeLocalFormatter()

        var byParent: [String: [BookmarkNode]] = [:]
        for n in nodes {
            let key = n.parentId ?? "__ROOT__"
            byParent[key, default: []].append(n)
        }
        for k in byParent.keys {
            byParent[k]?.sort {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                return $0.createdAt < $1.createdAt
            }
        }

        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<!DOCTYPE xbel PUBLIC \"+//IDN python.org//DTD XML Bookmark Exchange Language 1.0//EN//XML\" \"http://pyxml.sourceforge.net/topics/dtds/xbel.dtd\">",
            "<xbel version=\"1.0\">"
        ]

        func emitChildren(parentKey: String, indent: String) {
            guard let children = byParent[parentKey] else { return }
            let fallbackTs = Date().timeIntervalSince1970
            for child in children {
                let rawId: String
                if child.id.hasPrefix("xbel-f-") {
                    rawId = String(child.id.dropFirst("xbel-f-".count))
                } else if child.id.hasPrefix("xbel-b-") {
                    rawId = String(child.id.dropFirst("xbel-b-".count))
                } else {
                    rawId = child.id
                }
                let createdTs = child.createdAt > 0 ? child.createdAt : fallbackTs
                let updatedTs = child.updatedAt > 0 ? child.updatedAt : createdTs
                let addedStr = iso.string(from: Date(timeIntervalSince1970: createdTs))
                let modStr = iso.string(from: Date(timeIntervalSince1970: updatedTs))
                if child.kind == .folder {
                    lines.append("\(indent)<folder id=\"\(xmlEscape(rawId))\" added=\"\(addedStr)\" modified=\"\(modStr)\">")
                    lines.append("\(indent)  <title>\(xmlEscape(child.title.isEmpty ? "文件夹" : child.title))</title>")
                    emitChildren(parentKey: child.id, indent: indent + "  ")
                    lines.append("\(indent)</folder>")
                } else if !child.urlString.isEmpty {
                    lines.append("\(indent)<bookmark href=\"\(xmlEscape(child.urlString))\" id=\"\(xmlEscape(rawId))\" added=\"\(addedStr)\" modified=\"\(modStr)\">")
                    lines.append("\(indent)  <title>\(xmlEscape(child.title.isEmpty ? child.urlString : child.title))</title>")
                    lines.append("\(indent)</bookmark>")
                }
            }
        }

        emitChildren(parentKey: "__ROOT__", indent: "  ")
        lines.append("</xbel>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseXBELStrict(_ xmlText: String) -> Result<[ParsedBookmarkNode], Error> {
        if xmlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .success([])
        }
        guard let data = xmlText.data(using: .utf8) else {
            return .failure(BookmarkParseError.invalidUTF8)
        }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let delegate = XBELParserDelegate()
        parser.delegate = delegate
        let ok = parser.parse()
        if !ok || !delegate.sawXBELRoot || !delegate.sawXBELClose || delegate.hasUnclosedElements || delegate.parseErrorMessage != nil {
            let reason = delegate.parseErrorMessage ?? (delegate.sawXBELRoot ? "XML 格式损坏或截断" : "未检测到 <xbel> 根节点")
            return .failure(BookmarkParseError.malformedXBEL(reason))
        }
        return .success(delegate.parsedItems)
    }

    static func parseXBEL(_ xmlText: String) -> [BookmarkNode] {
        switch parseXBELStrict(xmlText) {
        case .success(let items):
            let now = Date().timeIntervalSince1970
            return items.map { item in
                var n = item.node
                if n.createdAt <= 0 { n.createdAt = now }
                if n.updatedAt <= 0 { n.updatedAt = now }
                if n.kind == .bookmark && n.parentId == nil && n.sortIndex < 8 {
                    n.isFavorite = true
                }
                return n
            }
        case .failure:
            return []
        }
    }

    static func serializeNetscapeHTML(nodes: [BookmarkNode]) -> String {
        var byParent: [String: [BookmarkNode]] = [:]
        for n in nodes {
            let key = n.parentId ?? "__ROOT__"
            byParent[key, default: []].append(n)
        }
        for k in byParent.keys {
            byParent[k]?.sort {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                return $0.createdAt < $1.createdAt
            }
        }

        var lines: [String] = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<!-- Generated by JetBrowser (Floccus Compatible) -->",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Bookmarks</TITLE>",
            "<H1>Bookmarks</H1>",
            "<DL><p>"
        ]

        func emitHTML(parentKey: String, indent: String) {
            guard let children = byParent[parentKey] else { return }
            for child in children {
                let addSec = Int(max(0, child.createdAt))
                let modSec = Int(max(0, child.updatedAt))
                if child.kind == .folder {
                    lines.append("\(indent)<DT><H3 ADD_DATE=\"\(addSec)\" LAST_MODIFIED=\"\(modSec)\">\(xmlEscape(child.title.isEmpty ? "文件夹" : child.title))</H3>")
                    lines.append("\(indent)<DL><p>")
                    emitHTML(parentKey: child.id, indent: indent + "    ")
                    lines.append("\(indent)</DL><p>")
                } else if !child.urlString.isEmpty {
                    let favAttr = child.isFavorite ? " JB_FAV=\"1\"" : ""
                    lines.append("\(indent)<DT><A HREF=\"\(xmlEscape(child.urlString))\" ADD_DATE=\"\(addSec)\" LAST_MODIFIED=\"\(modSec)\"\(favAttr)>\(xmlEscape(child.title.isEmpty ? child.urlString : child.title))</A>")
                }
            }
        }

        emitHTML(parentKey: "__ROOT__", indent: "    ")
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseNetscapeHTMLStrict(_ html: String) -> Result<[ParsedBookmarkNode], Error> {
        let trimmedAll = html.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedAll.isEmpty {
            return .success([])
        }
        let lowerAll = trimmedAll.lowercased()
        if !lowerAll.contains("<dl") && !lowerAll.contains("<dt") && !lowerAll.contains("netscape-bookmark-file") {
            return .failure(BookmarkParseError.malformedHTML("未检测到标准 Netscape 书签结构 (<DL>/<DT>)"))
        }

        var items: [ParsedBookmarkNode] = []
        var folderStack: [String?] = [nil]
        var sortCounters: [String: Int] = ["__ROOT__": 0]

        let folderRegex = try? NSRegularExpression(pattern: #"(?i)<DT>\s*<H3([^>]*)>(.*?)</H3>"#, options: [])
        let linkRegex = try? NSRegularExpression(pattern: #"(?i)<DT>\s*<A\s+([^>]*)>(.*?)</A>"#, options: [])
        let attrRegex = try? NSRegularExpression(pattern: #"(?i)([A-Z_]+)\s*=\s*"([^"]*)""#, options: [])

        func extractAttrs(_ raw: String) -> [String: String] {
            guard let attrRegex = attrRegex else { return [:] }
            let ns = raw as NSString
            let matches = attrRegex.matches(in: raw, options: [], range: NSRange(location: 0, length: ns.length))
            var dict: [String: String] = [:]
            for m in matches where m.numberOfRanges >= 3 {
                let k = ns.substring(with: m.range(at: 1)).uppercased()
                let v = ns.substring(with: m.range(at: 2))
                dict[k] = v
            }
            return dict
        }

        var pendingFolderId: String?
        let rawLines = html.components(separatedBy: .newlines)
        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let upper = trimmed.uppercased()

            if upper.hasPrefix("<DL") {
                if let pf = pendingFolderId {
                    folderStack.append(pf)
                    pendingFolderId = nil
                }
                continue
            }
            if upper.hasPrefix("</DL") {
                if folderStack.count > 1 {
                    folderStack.removeLast()
                }
                pendingFolderId = nil
                continue
            }

            let nsLine = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let fMatch = folderRegex?.firstMatch(in: trimmed, options: [], range: fullRange),
               fMatch.numberOfRanges >= 3 {
                let attrs = extractAttrs(nsLine.substring(with: fMatch.range(at: 1)))
                let title = htmlUnescape(nsLine.substring(with: fMatch.range(at: 2))).trimmingCharacters(in: .whitespacesAndNewlines)
                let parent = folderStack.last ?? nil
                let pKey = parent ?? "__ROOT__"
                let sIdx = sortCounters[pKey, default: 0]
                sortCounters[pKey] = sIdx + 1

                let parsedAdd = XBELParserDelegate.parseTimestamp(attrs["ADD_DATE"])
                let parsedMod = XBELParserDelegate.parseTimestamp(attrs["LAST_MODIFIED"])
                let hasExplicitMod = (parsedMod != nil || parsedAdd != nil)
                let addTs = parsedAdd ?? parsedMod ?? 0
                let modTs = parsedMod ?? parsedAdd ?? 0
                let fid = UUID().uuidString

                let folder = BookmarkNode(
                    id: fid,
                    parentId: parent,
                    kind: .folder,
                    title: title.isEmpty ? "未命名文件夹" : title,
                    sortIndex: sIdx,
                    createdAt: addTs,
                    updatedAt: modTs
                )
                items.append(ParsedBookmarkNode(node: folder, hasExplicitModifiedAt: hasExplicitMod))
                pendingFolderId = fid
                continue
            }

            if let lMatch = linkRegex?.firstMatch(in: trimmed, options: [], range: fullRange),
               lMatch.numberOfRanges >= 3 {
                let attrs = extractAttrs(nsLine.substring(with: lMatch.range(at: 1)))
                guard let hrefRaw = attrs["HREF"] else { continue }
                let href = htmlUnescape(hrefRaw)
                guard !JBURLHelper.sanitizePersistedURL(href).isEmpty else { continue }
                let title = htmlUnescape(nsLine.substring(with: lMatch.range(at: 2))).trimmingCharacters(in: .whitespacesAndNewlines)
                let parent = folderStack.last ?? nil
                let pKey = parent ?? "__ROOT__"
                let sIdx = sortCounters[pKey, default: 0]
                sortCounters[pKey] = sIdx + 1

                let parsedAdd = XBELParserDelegate.parseTimestamp(attrs["ADD_DATE"])
                let parsedMod = XBELParserDelegate.parseTimestamp(attrs["LAST_MODIFIED"])
                let hasExplicitMod = (parsedMod != nil || parsedAdd != nil)
                let addTs = parsedAdd ?? parsedMod ?? 0
                let modTs = parsedMod ?? parsedAdd ?? 0
                let isFav = (attrs["JB_FAV"] == "1")

                let bm = BookmarkNode(
                    parentId: parent,
                    kind: .bookmark,
                    title: title.isEmpty ? JBURLHelper.displayDomain(href) : title,
                    urlString: href,
                    sortIndex: sIdx,
                    isFavorite: isFav,
                    createdAt: addTs,
                    updatedAt: modTs
                )
                items.append(ParsedBookmarkNode(node: bm, hasExplicitModifiedAt: hasExplicitMod))
            }
        }
        return .success(items)
    }

    static func parseNetscapeHTML(_ html: String) -> [BookmarkNode] {
        switch parseNetscapeHTMLStrict(html) {
        case .success(let items):
            let now = Date().timeIntervalSince1970
            return items.map { item in
                var n = item.node
                if n.createdAt <= 0 { n.createdAt = now }
                if n.updatedAt <= 0 { n.updatedAt = now }
                if n.kind == .bookmark && !n.isFavorite && n.parentId == nil && n.sortIndex < 8 {
                    n.isFavorite = true
                }
                return n
            }
        case .failure:
            return []
        }
    }
}

// JB_BM_INDEX_CORE_START
struct BookmarkSearchEntry {
    let node: BookmarkNode
    let titleLower: String
    let urlLower: String
    let folderPathLower: String
}

struct BookmarkReadIndex {
    let nodeById: [String: BookmarkNode]
    let firstBookmarkByNormURL: [String: BookmarkNode]
    let childrenByParent: [String?: [BookmarkNode]]
    let favorites: [BookmarkNode]
    let allBookmarks: [BookmarkNode]
    let allFolders: [BookmarkNode]
    let folderDisplayPathById: [String: String]
    let descendantCountsByFolderId: [String: (folders: Int, bookmarks: Int)]
    let folderOptions: [BookmarkFolderOption]
    let searchEntries: [BookmarkSearchEntry]

    static func normalizeLookupURL(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }

    static func build(nodes: [BookmarkNode]) -> BookmarkReadIndex {
        var nodeById: [String: BookmarkNode] = [:]
        nodeById.reserveCapacity(nodes.count)
        var firstBookmarkByNormURL: [String: BookmarkNode] = [:]
        var childrenByParent: [String?: [BookmarkNode]] = [:]
        var favorites: [BookmarkNode] = []
        var allBookmarks: [BookmarkNode] = []
        var allFolders: [BookmarkNode] = []
        var rawChildrenByParent: [String: [BookmarkNode]] = [:]
        var seenFolderIds: Set<String> = []
        var duplicateFolderIds: Set<String> = []
        var foldersByParent: [String?: [BookmarkNode]] = [:]
        var directBookmarksByParent: [String?: Int] = [:]
        var totalBookmarksAll = 0

        for n in nodes {
            if nodeById[n.id] == nil {
                nodeById[n.id] = n
            }
            childrenByParent[n.parentId, default: []].append(n)
            if let pid = n.parentId, !pid.isEmpty {
                rawChildrenByParent[pid, default: []].append(n)
            }
            let optParentKey: String? = (n.parentId?.isEmpty == false) ? n.parentId : nil
            if n.kind == .folder {
                allFolders.append(n)
                foldersByParent[optParentKey, default: []].append(n)
                if !seenFolderIds.insert(n.id).inserted {
                    duplicateFolderIds.insert(n.id)
                }
            } else if !n.urlString.isEmpty {
                allBookmarks.append(n)
                if n.isFavorite {
                    favorites.append(n)
                }
                let norm = normalizeLookupURL(n.urlString)
                if firstBookmarkByNormURL[norm] == nil {
                    firstBookmarkByNormURL[norm] = n
                }
                directBookmarksByParent[optParentKey, default: 0] += 1
                totalBookmarksAll += 1
            }
        }

        for key in childrenByParent.keys {
            childrenByParent[key]?.sort {
                if $0.kind != $1.kind {
                    return $0.kind == .folder
                }
                if $0.sortIndex != $1.sortIndex {
                    return $0.sortIndex < $1.sortIndex
                }
                return $0.createdAt < $1.createdAt
            }
        }

        favorites.sort {
            if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
            return $0.updatedAt > $1.updatedAt
        }

        allBookmarks.sort { $0.updatedAt > $1.updatedAt }
        allFolders.sort { $0.sortIndex < $1.sortIndex }

        var folderDisplayPathById: [String: String] = [:]
        folderDisplayPathById.reserveCapacity(allFolders.count)
        for (_, node) in nodeById where node.kind == .folder {
            var segments: [String] = []
            var visited: Set<String> = []
            var cur: String? = node.id
            var depth = 0
            while let id = cur, depth < 16, visited.insert(id).inserted {
                guard let folder = nodeById[id], folder.kind == .folder else { break }
                let clean = folder.title.trimmingCharacters(in: .whitespacesAndNewlines)
                segments.append(clean.isEmpty ? "文件夹" : clean)
                cur = folder.parentId
                depth += 1
            }
            if !segments.isEmpty {
                folderDisplayPathById[node.id] = segments.reversed().joined(separator: " / ")
            }
        }

        func bfsDescendantCounts(_ folderId: String) -> (folders: Int, bookmarks: Int) {
            var visitedFolders: Set<String> = [folderId]
            var queue: [String] = [folderId]
            var head = 0
            var folderCount = 0
            var bookmarkCount = 0
            while head < queue.count {
                let cur = queue[head]
                head += 1
                guard let kids = rawChildrenByParent[cur] else { continue }
                for kid in kids {
                    if kid.kind == .folder {
                        if visitedFolders.insert(kid.id).inserted {
                            folderCount += 1
                            queue.append(kid.id)
                        }
                    } else if !kid.urlString.isEmpty {
                        bookmarkCount += 1
                    }
                }
            }
            return (folders: folderCount, bookmarks: bookmarkCount)
        }

        var descendantCountsByFolderId: [String: (folders: Int, bookmarks: Int)] = [:]
        descendantCountsByFolderId.reserveCapacity(seenFolderIds.count + rawChildrenByParent.count)
        var cyclicFolders: Set<String> = []
        var visitingCounts: Set<String> = []

        func dfsDescendantCounts(_ fid: String) -> (folders: Int, bookmarks: Int, hasAnomaly: Bool) {
            if cyclicFolders.contains(fid) {
                return (0, 0, true)
            }
            if let cached = descendantCountsByFolderId[fid] {
                return (cached.folders, cached.bookmarks, false)
            }
            if visitingCounts.contains(fid) {
                cyclicFolders.insert(fid)
                return (0, 0, true)
            }
            visitingCounts.insert(fid)
            defer { visitingCounts.remove(fid) }

            var fCount = 0
            var bCount = 0
            var hasAnomaly = duplicateFolderIds.contains(fid)
            var seenChildFolderIds: Set<String> = []
            if let kids = rawChildrenByParent[fid] {
                for kid in kids {
                    if kid.kind == .folder {
                        if kid.id == fid || !seenChildFolderIds.insert(kid.id).inserted || duplicateFolderIds.contains(kid.id) {
                            hasAnomaly = true
                            continue
                        }
                        let sub = dfsDescendantCounts(kid.id)
                        if sub.hasAnomaly {
                            hasAnomaly = true
                        } else {
                            fCount += 1 + sub.folders
                            bCount += sub.bookmarks
                        }
                    } else if !kid.urlString.isEmpty {
                        bCount += 1
                    }
                }
            }
            if hasAnomaly {
                cyclicFolders.insert(fid)
                return (0, 0, true)
            }
            descendantCountsByFolderId[fid] = (folders: fCount, bookmarks: bCount)
            return (fCount, bCount, false)
        }

        for fid in seenFolderIds {
            _ = dfsDescendantCounts(fid)
        }
        for pid in rawChildrenByParent.keys {
            _ = dfsDescendantCounts(pid)
        }
        for fid in cyclicFolders {
            descendantCountsByFolderId[fid] = bfsDescendantCounts(fid)
        }

        for key in foldersByParent.keys {
            foldersByParent[key]?.sort {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id < $1.id
            }
        }

        var totalMemo: [String: Int] = [:]
        var counting: Set<String> = []
        func totalBookmarksInFolder(_ fid: String, depth: Int) -> Int {
            if let cached = totalMemo[fid] { return cached }
            guard depth <= 16, counting.insert(fid).inserted else { return 0 }
            defer { counting.remove(fid) }
            var sum = directBookmarksByParent[fid, default: 0]
            if let subFolders = foldersByParent[fid] {
                for sf in subFolders {
                    sum += totalBookmarksInFolder(sf.id, depth: depth + 1)
                }
            }
            totalMemo[fid] = sum
            return sum
        }

        let rootDirect = directBookmarksByParent[nil, default: 0]
        var folderOptions: [BookmarkFolderOption] = [
            BookmarkFolderOption(
                folderId: nil,
                title: "根目录",
                fullPathDisplay: "根目录",
                depth: 0,
                directBookmarkCount: rootDirect,
                totalDescendantCount: totalBookmarksAll
            )
        ]

        var visitedOptions: Set<String> = []
        func dfsOptions(parentKey: String?, parentPath: String, depth: Int) {
            guard depth <= 16, let kids = foldersByParent[parentKey] else { return }
            for folder in kids {
                guard visitedOptions.insert(folder.id).inserted else { continue }
                let cleanTitle = folder.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayTitle = cleanTitle.isEmpty ? "文件夹" : cleanTitle
                let fullPath = parentPath.isEmpty ? displayTitle : "\(parentPath) / \(displayTitle)"
                let direct = directBookmarksByParent[folder.id, default: 0]
                let total = totalBookmarksInFolder(folder.id, depth: 0)
                folderOptions.append(BookmarkFolderOption(
                    folderId: folder.id,
                    title: displayTitle,
                    fullPathDisplay: fullPath,
                    depth: depth,
                    directBookmarkCount: direct,
                    totalDescendantCount: total
                ))
                dfsOptions(parentKey: folder.id, parentPath: fullPath, depth: depth + 1)
            }
        }
        dfsOptions(parentKey: nil, parentPath: "", depth: 1)

        var searchEntries: [BookmarkSearchEntry] = []
        searchEntries.reserveCapacity(allBookmarks.count)
        for bm in allBookmarks {
            let displayPath: String
            if let pid = bm.parentId, !pid.isEmpty {
                displayPath = folderDisplayPathById[pid] ?? "根目录"
            } else {
                displayPath = "根目录"
            }
            searchEntries.append(BookmarkSearchEntry(
                node: bm,
                titleLower: bm.title.lowercased(),
                urlLower: bm.urlString.lowercased(),
                folderPathLower: displayPath.lowercased()
            ))
        }

        return BookmarkReadIndex(
            nodeById: nodeById,
            firstBookmarkByNormURL: firstBookmarkByNormURL,
            childrenByParent: childrenByParent,
            favorites: favorites,
            allBookmarks: allBookmarks,
            allFolders: allFolders,
            folderDisplayPathById: folderDisplayPathById,
            descendantCountsByFolderId: descendantCountsByFolderId,
            folderOptions: folderOptions,
            searchEntries: searchEntries
        )
    }

    func node(byId id: String) -> BookmarkNode? {
        nodeById[id]
    }

    func findBookmark(byNormalizedURL norm: String) -> BookmarkNode? {
        guard !norm.isEmpty else { return nil }
        return firstBookmarkByNormURL[norm]
    }

    func children(of parentId: String?) -> [BookmarkNode] {
        childrenByParent[parentId] ?? []
    }

    func folderDisplayPath(forParentId parentId: String?) -> String {
        guard let startId = parentId, !startId.isEmpty else { return "根目录" }
        return folderDisplayPathById[startId] ?? "根目录"
    }

    func descendantCounts(ofFolderId folderId: String) -> (folders: Int, bookmarks: Int) {
        descendantCountsByFolderId[folderId] ?? (folders: 0, bookmarks: 0)
    }

    private static func utf8Contains(_ haystack: String, needleUTF8: [UInt8], fallbackQuery: String) -> Bool {
        let nLen = needleUTF8.count
        if nLen == 0 { return true }
        let first = needleUTF8[0]
        if let matched = haystack.utf8.withContiguousStorageIfAvailable({ buf -> Bool in
            let hLen = buf.count
            if nLen > hLen { return false }
            let limit = hLen - nLen
            var i = 0
            while i <= limit {
                if buf[i] == first {
                    var j = 1
                    while j < nLen && buf[i + j] == needleUTF8[j] {
                        j += 1
                    }
                    if j == nLen { return true }
                }
                i += 1
            }
            return false
        }) {
            return matched
        }
        return haystack.contains(fallbackQuery)
    }

    func search(_ query: String, limit: Int = 8) -> [BookmarkNode] {
        guard limit > 0 else { return [] }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(allBookmarks.prefix(limit)) }
        let qBytes = Array(q.utf8)
        var out: [BookmarkNode] = []
        out.reserveCapacity(min(limit, searchEntries.count))
        for entry in searchEntries {
            if BookmarkReadIndex.utf8Contains(entry.titleLower, needleUTF8: qBytes, fallbackQuery: q)
                || BookmarkReadIndex.utf8Contains(entry.urlLower, needleUTF8: qBytes, fallbackQuery: q) {
                out.append(entry.node)
                if out.count >= limit { break }
            }
        }
        return out
    }

    func searchBookmarks(_ query: String) -> [BookmarkNode] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allBookmarks }
        let qBytes = Array(q.utf8)
        var out: [BookmarkNode] = []
        for entry in searchEntries {
            if BookmarkReadIndex.utf8Contains(entry.titleLower, needleUTF8: qBytes, fallbackQuery: q)
                || BookmarkReadIndex.utf8Contains(entry.urlLower, needleUTF8: qBytes, fallbackQuery: q)
                || BookmarkReadIndex.utf8Contains(entry.folderPathLower, needleUTF8: qBytes, fallbackQuery: q) {
                out.append(entry.node)
            }
        }
        return out
    }
}
// JB_BM_INDEX_CORE_END

// JB_BM_DEBOUNCE_CORE_START
final class JBActionDebouncer {
    private let queue: DispatchQueue
    private var workItem: DispatchWorkItem?
    private var pendingAction: (() -> Void)?
    private var generation: UInt64 = 0

    init(queue: DispatchQueue = .main) {
        self.queue = queue
    }

    var hasPending: Bool {
        pendingAction != nil
    }

    func schedule(delay: TimeInterval, action: @escaping () -> Void) {
        workItem?.cancel()
        generation &+= 1
        let myGen = generation
        pendingAction = action
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == myGen else { return }
            let act = self.pendingAction
            self.pendingAction = nil
            self.workItem = nil
            act?()
        }
        workItem = item
        queue.asyncAfter(deadline: .now() + max(0, delay), execute: item)
    }

    func flushIfNeeded() {
        guard let action = pendingAction else { return }
        generation &+= 1
        workItem?.cancel()
        workItem = nil
        pendingAction = nil
        action()
    }

    func cancel() {
        generation &+= 1
        workItem?.cancel()
        workItem = nil
        pendingAction = nil
    }

    deinit {
        cancel()
    }
}

enum JBBookmarkSyncSettingsGuard {
    static func isSameEditableFields(_ lhs: GitHubSyncSettings, _ rhs: GitHubSyncSettings) -> Bool {
        return lhs.enabled == rhs.enabled
            && lhs.mode == rhs.mode
            && lhs.token == rhs.token
            && lhs.gistId == rhs.gistId
            && lhs.repoFullName == rhs.repoFullName
            && lhs.branch == rhs.branch
            && lhs.filePath == rhs.filePath
            && lhs.autoSyncEnabled == rhs.autoSyncEnabled
    }

    static func mergeExternalRefresh(
        editing: GitHubSyncSettings,
        latestEngine: GitHubSyncSettings,
        hasPendingLocalEdit: Bool
    ) -> GitHubSyncSettings {
        guard hasPendingLocalEdit else {
            return latestEngine
        }
        var merged = editing
        merged.lastSyncAt = latestEngine.lastSyncAt
        merged.lastSyncSummary = latestEngine.lastSyncSummary
        return merged
    }
}
// JB_BM_DEBOUNCE_CORE_END

// MARK: - Background Sync Core (Payload Validation, Deterministic Diff, Pure Planner, Commit Guard)

// JB_BM_SYNC_CORE_START
enum JBGistPayloadError: Error, LocalizedError, Equatable {
    case truncatedFile(filename: String)
    case missingContent(filename: String)
    case malformedJSON(filename: String)

    var errorDescription: String? {
        switch self {
        case .truncatedFile(let filename):
            return "远端 Gist 文件 \(filename) 已被 GitHub 截断（truncated=true），已中止同步以防误覆盖或删除书签"
        case .missingContent(let filename):
            return "远端 Gist 文件 \(filename) 缺少完整 content 内容，已中止同步以防误覆盖"
        case .malformedJSON(let filename):
            return "远端 Gist 文件 \(filename) JSON 解析失败，已中止同步以防误覆盖"
        }
    }
}

struct JBGistValidatedFiles: Equatable {
    let jsonContent: String?
    let htmlContent: String?
}

enum JBGistPayloadValidator {
    static let jsonFilename = "jetbrowser-bookmarks.json"
    static let htmlFilename = "bookmarks.html"

    static func isTruncatedFlag(_ rawValue: Any?) -> Bool {
        if let b = rawValue as? Bool { return b }
        if let n = rawValue as? NSNumber { return n.boolValue }
        if let s = rawValue as? String {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return clean == "true" || clean == "1"
        }
        return false
    }

    static func extractAndValidate(files: [String: Any]) -> Result<JBGistValidatedFiles, JBGistPayloadError> {
        var jsonContent: String? = nil
        if let jsonObj = files[jsonFilename] as? [String: Any] {
            if isTruncatedFlag(jsonObj["truncated"]) {
                return .failure(.truncatedFile(filename: jsonFilename))
            }
            guard let content = jsonObj["content"] as? String else {
                return .failure(.missingContent(filename: jsonFilename))
            }
            jsonContent = content
        }

        var htmlContent: String? = nil
        if let htmlObj = files[htmlFilename] as? [String: Any] {
            if isTruncatedFlag(htmlObj["truncated"]) {
                return .failure(.truncatedFile(filename: htmlFilename))
            }
            guard let content = htmlObj["content"] as? String else {
                return .failure(.missingContent(filename: htmlFilename))
            }
            htmlContent = content
        }

        return .success(JBGistValidatedFiles(jsonContent: jsonContent, htmlContent: htmlContent))
    }
}

enum JBBookmarkStoreDiff {
    static func sortedTombstones(_ list: [BookmarkTombstone]) -> [BookmarkTombstone] {
        list.sorted {
            if $0.canonicalKey != $1.canonicalKey { return $0.canonicalKey < $1.canonicalKey }
            if $0.id != $1.id { return $0.id < $1.id }
            return $0.deletedAt < $1.deletedAt
        }
    }

    static func areNodesEquivalent(_ lhs: [BookmarkNode], _ rhs: [BookmarkNode]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        if lhs == rhs { return true }
        var lhsById: [String: BookmarkNode] = [:]
        lhsById.reserveCapacity(lhs.count)
        for n in lhs {
            if lhsById[n.id] != nil { return false }
            lhsById[n.id] = n
        }
        for n in rhs {
            guard lhsById[n.id] == n else { return false }
        }
        return true
    }

    static func isStoreEquivalent(_ lhs: BookmarkStoreData, _ rhs: BookmarkStoreData) -> Bool {
        guard lhs.schemaVersion == rhs.schemaVersion,
              lhs.lastHTMLDigest == rhs.lastHTMLDigest else {
            return false
        }
        guard areNodesEquivalent(lhs.nodes, rhs.nodes) else { return false }
        return sortedTombstones(lhs.tombstones) == sortedTombstones(rhs.tombstones)
    }

    static func isSyncBaseEquivalent(_ lhs: BookmarkSyncBase?, _ rhs: BookmarkSyncBase) -> Bool {
        guard let lhs = lhs else { return false }
        return lhs.schemaVersion == rhs.schemaVersion &&
               lhs.targetFingerprint == rhs.targetFingerprint &&
               lhs.entries == rhs.entries
    }
}

struct JBBookmarkSyncCommitGuard {
    enum CommitDecision: Equatable {
        case commit(applyStore: Bool, writeBase: Bool, pushRemote: Bool)
        case discardAndRetry(retryCount: Int)
        case discardAndDefer(retryCount: Int)
    }

    let maxConsecutiveConflictRetries: Int
    private(set) var localMutationRevision: UInt64 = 0
    private(set) var consecutiveConflictRetries: Int = 0

    init(maxConsecutiveConflictRetries: Int = 3) {
        self.maxConsecutiveConflictRetries = max(1, maxConsecutiveConflictRetries)
    }

    @discardableResult
    mutating func recordLocalMutation() -> UInt64 {
        localMutationRevision &+= 1
        return localMutationRevision
    }

    func captureSnapshotRevision() -> UInt64 {
        localMutationRevision
    }

    mutating func evaluateCommit(
        snapshotRevision: UInt64,
        storeChanged: Bool,
        shouldWriteBase: Bool,
        remoteUnchanged: Bool
    ) -> CommitDecision {
        guard localMutationRevision == snapshotRevision else {
            consecutiveConflictRetries += 1
            if consecutiveConflictRetries <= maxConsecutiveConflictRetries {
                return .discardAndRetry(retryCount: consecutiveConflictRetries)
            } else {
                let count = consecutiveConflictRetries
                consecutiveConflictRetries = 0
                return .discardAndDefer(retryCount: count)
            }
        }
        consecutiveConflictRetries = 0
        return .commit(
            applyStore: storeChanged,
            writeBase: shouldWriteBase,
            pushRemote: !remoteUnchanged
        )
    }

    mutating func resetRetryCounter() {
        consecutiveConflictRetries = 0
    }
}

struct JBRepoSyncPlan {
    let mergedStore: BookmarkStoreData
    let pushedBase: BookmarkSyncBase
    let serializedOut: String
    let outBase64: String?
    let encodedStoreData: Data?
    let prebuiltReadIndex: BookmarkReadIndex?
    let storeChanged: Bool
    let remoteUnchanged: Bool
    let shouldWriteSyncBase: Bool
    let hasBase: Bool
    let delta: Int
    let keptCount: Int
    let addedCount: Int
    let deletedCount: Int
    let conflictCount: Int
    let totalBookmarkCount: Int
    let bgMergeMs: Int
    let bgSerializeMs: Int
}

struct JBGistSyncPlan {
    let mergedStore: BookmarkStoreData
    let pushedBase: BookmarkSyncBase
    let newJSON: String
    let newHTML: String
    let encodedStoreData: Data?
    let prebuiltReadIndex: BookmarkReadIndex?
    let storeChanged: Bool
    let remoteUnchanged: Bool
    let shouldWriteSyncBase: Bool
    let ranHTMLThreeWay: Bool
    let hasBase: Bool
    let htmlMergeRes: BookmarkThreeWayMergeResult?
    let delta: Int
    let totalBookmarkCount: Int
    let bgMergeMs: Int
    let bgSerializeMs: Int
}

enum JBBookmarkSyncPlanner {
    static func encodeStoreData(_ store: BookmarkStoreData) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(store)
    }

    static func countBookmarks(in nodes: [BookmarkNode]) -> Int {
        nodes.reduce(0) { $0 + (($1.kind == .bookmark && !$1.urlString.isEmpty) ? 1 : 0) }
    }

    static func computeThreeWayStoreMerge(
        localStore: BookmarkStoreData,
        base: BookmarkSyncBase?,
        remoteNodes: [ParsedBookmarkNode],
        remoteCarriesFavorite: Bool,
        now: TimeInterval
    ) -> (mergedStore: BookmarkStoreData, result: BookmarkThreeWayMergeResult) {
        let result = BookmarkThreeWayMerger.merge(
            base: base,
            localNodes: localStore.nodes,
            remoteNodes: remoteNodes,
            remoteCarriesFavorite: remoteCarriesFavorite,
            now: now
        )
        var tombByKey: [String: BookmarkTombstone] = [:]
        for t in localStore.tombstones {
            if let cur = tombByKey[t.canonicalKey] {
                if t.deletedAt > cur.deletedAt { tombByKey[t.canonicalKey] = t }
            } else {
                tombByKey[t.canonicalKey] = t
            }
        }
        for key in result.clearedTombstoneKeys {
            tombByKey.removeValue(forKey: key)
        }
        for t in result.addedTombstones {
            if let cur = tombByKey[t.canonicalKey] {
                if t.deletedAt > cur.deletedAt { tombByKey[t.canonicalKey] = t }
            } else {
                tombByKey[t.canonicalKey] = t
            }
        }
        let survivingIds = Set(result.nodes.map { $0.id })
        let finalFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: result.nodes)
        let survivingKeys = Set(result.nodes.map { BookmarkSyncEngine.canonicalKey(for: $0, folderPaths: finalFolderPaths) })
        let cutoff = now - (90.0 * 86400.0)
        let filteredTombs = tombByKey.values.filter {
            !survivingIds.contains($0.id) &&
            !survivingKeys.contains($0.canonicalKey) &&
            $0.deletedAt >= cutoff
        }
        let sortedTombs = JBBookmarkStoreDiff.sortedTombstones(Array(filteredTombs))
        let mergedStore = BookmarkStoreData(
            schemaVersion: localStore.schemaVersion,
            nodes: result.nodes,
            tombstones: sortedTombs,
            lastHTMLDigest: localStore.lastHTMLDigest
        )
        return (mergedStore: mergedStore, result: result)
    }

    static func computeTwoWayStoreMerge(
        localStore: BookmarkStoreData,
        remoteNodes: [BookmarkNode],
        remoteTombstones: [BookmarkTombstone],
        now: TimeInterval
    ) -> (mergedStore: BookmarkStoreData, addedOrUpdated: Int) {
        var tombByKey: [String: BookmarkTombstone] = [:]
        for t in (localStore.tombstones + remoteTombstones) {
            if let cur = tombByKey[t.canonicalKey] {
                if t.deletedAt > cur.deletedAt { tombByKey[t.canonicalKey] = t }
            } else {
                tombByKey[t.canonicalKey] = t
            }
        }

        let localFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: localStore.nodes)
        let remoteFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: remoteNodes)

        var folderKeyToId: [String: String] = [:]
        var mergedFoldersByKey: [String: BookmarkNode] = [:]

        for f in localStore.nodes where f.kind == .folder {
            let key = BookmarkSyncEngine.canonicalKey(for: f, folderPaths: localFolderPaths)
            if let tomb = tombByKey[key], tomb.deletedAt >= f.updatedAt { continue }
            folderKeyToId[key] = f.id
            mergedFoldersByKey[key] = f
        }

        var addedOrUpdated = 0

        for rf in remoteNodes where rf.kind == .folder {
            let key = BookmarkSyncEngine.canonicalKey(for: rf, folderPaths: remoteFolderPaths)
            if let tomb = tombByKey[key], tomb.deletedAt >= rf.updatedAt { continue }
            if let existing = mergedFoldersByKey[key] {
                if rf.updatedAt > existing.updatedAt {
                    var updated = existing
                    updated.title = rf.title
                    updated.updatedAt = rf.updatedAt
                    mergedFoldersByKey[key] = updated
                    addedOrUpdated += 1
                }
            } else {
                folderKeyToId[key] = rf.id
                mergedFoldersByKey[key] = rf
                addedOrUpdated += 1
            }
        }

        var finalFolders: [BookmarkNode] = []
        finalFolders.reserveCapacity(mergedFoldersByKey.count)
        for fKey in mergedFoldersByKey.keys.sorted() {
            guard var fNode = mergedFoldersByKey[fKey] else { continue }
            let rawPath = String(fKey.dropFirst(2))
            if let slashIdx = rawPath.lastIndex(of: "/") {
                let parentPath = "F:" + String(rawPath[..<slashIdx])
                fNode.parentId = folderKeyToId[parentPath]
            } else {
                fNode.parentId = nil
            }
            tombByKey.removeValue(forKey: fKey)
            finalFolders.append(fNode)
        }

        var tombMaxDeletedAtById: [String: TimeInterval] = [:]
        for t in tombByKey.values {
            if let existing = tombMaxDeletedAtById[t.id] {
                if t.deletedAt > existing { tombMaxDeletedAtById[t.id] = t.deletedAt }
            } else {
                tombMaxDeletedAtById[t.id] = t.deletedAt
            }
        }

        var mergedBookmarksByKey: [String: BookmarkNode] = [:]
        for lb in localStore.nodes where lb.kind == .bookmark {
            let key = BookmarkSyncEngine.canonicalKey(for: lb, folderPaths: localFolderPaths)
            if let tomb = tombByKey[key], tomb.deletedAt >= lb.updatedAt { continue }
            if let tombDeletedAt = tombMaxDeletedAtById[lb.id], tombDeletedAt >= lb.updatedAt {
                continue
            }
            mergedBookmarksByKey[key] = lb
        }

        for rb in remoteNodes where rb.kind == .bookmark && !rb.urlString.isEmpty {
            let key = BookmarkSyncEngine.canonicalKey(for: rb, folderPaths: remoteFolderPaths)
            if let tomb = tombByKey[key], tomb.deletedAt >= rb.updatedAt { continue }
            if let tombDeletedAt = tombMaxDeletedAtById[rb.id], tombDeletedAt >= rb.updatedAt {
                continue
            }

            let remoteFolderPath = rb.parentId.flatMap { remoteFolderPaths[$0] } ?? ""
            let mappedParentId = remoteFolderPath.isEmpty ? nil : folderKeyToId["F:\(remoteFolderPath)"]

            if let existing = mergedBookmarksByKey[key] {
                if rb.updatedAt > existing.updatedAt {
                    var updated = existing
                    updated.title = rb.title
                    updated.urlString = rb.urlString
                    updated.parentId = mappedParentId
                    updated.isFavorite = existing.isFavorite || rb.isFavorite
                    updated.updatedAt = rb.updatedAt
                    mergedBookmarksByKey[key] = updated
                    addedOrUpdated += 1
                }
            } else {
                var inserted = rb
                inserted.parentId = mappedParentId
                mergedBookmarksByKey[key] = inserted
                addedOrUpdated += 1
            }
            tombByKey.removeValue(forKey: key)
        }

        var finalBookmarks = Array(mergedBookmarksByKey.values)
        let sortNodes: (BookmarkNode, BookmarkNode) -> Bool = { a, b in
            if a.sortIndex != b.sortIndex { return a.sortIndex < b.sortIndex }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
        finalFolders.sort(by: sortNodes)
        finalBookmarks.sort(by: sortNodes)

        let cutoff = now - (90.0 * 86400.0)
        let keptTombs = tombByKey.values.filter { $0.deletedAt >= cutoff }
        let sortedTombs = JBBookmarkStoreDiff.sortedTombstones(Array(keptTombs))

        let mergedStore = BookmarkStoreData(
            schemaVersion: localStore.schemaVersion,
            nodes: finalFolders + finalBookmarks,
            tombstones: sortedTombs,
            lastHTMLDigest: localStore.lastHTMLDigest
        )
        return (mergedStore: mergedStore, addedOrUpdated: addedOrUpdated)
    }

    static func computeRepoPlan(
        localStore: BookmarkStoreData,
        activeBase: BookmarkSyncBase?,
        httpCode: Int,
        existingSHA: String?,
        remoteText: String?,
        cleanPath: String,
        targetFingerprint: String,
        now: TimeInterval
    ) -> Result<JBRepoSyncPlan, Error> {
        let mergeT0 = ProcessInfo.processInfo.systemUptime
        let lowerPath = cleanPath.lowercased()
        let isRemoteUninitialized = (httpCode == 404) || (remoteText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let effectiveBase: BookmarkSyncBase? = isRemoteUninitialized ? nil : activeBase

        var workingStore = localStore
        var delta = 0
        var keptCount = workingStore.nodes.count
        var addedCount = 0
        var deletedCount = 0
        var conflictCount = 0

        if !isRemoteUninitialized, let rText = remoteText {
            if lowerPath.hasSuffix(".json") {
                guard let jData = rText.data(using: .utf8),
                      let remoteStore = try? JSONDecoder().decode(BookmarkStoreData.self, from: jData) else {
                    return .failure(NSError(
                        domain: "JetBrowser.Sync",
                        code: 422,
                        userInfo: [NSLocalizedDescriptionKey: "远端 JSON 书签解析失败（已中止合并以防误删）"]
                    ))
                }
                if effectiveBase != nil {
                    let parsedJSON = remoteStore.nodes.map {
                        ParsedBookmarkNode(node: $0, hasExplicitModifiedAt: $0.updatedAt > 0)
                    }
                    let merged = computeThreeWayStoreMerge(
                        localStore: workingStore,
                        base: effectiveBase,
                        remoteNodes: parsedJSON,
                        remoteCarriesFavorite: true,
                        now: now
                    )
                    workingStore = merged.mergedStore
                    delta = merged.result.changedCount
                    keptCount = merged.result.keptCount
                    addedCount = merged.result.addedCount
                    deletedCount = merged.result.deletedCount
                    conflictCount = merged.result.conflictCount
                } else {
                    let merged = computeTwoWayStoreMerge(
                        localStore: workingStore,
                        remoteNodes: remoteStore.nodes,
                        remoteTombstones: remoteStore.tombstones,
                        now: now
                    )
                    workingStore = merged.mergedStore
                    delta = merged.addedOrUpdated
                    keptCount = workingStore.nodes.count
                }
            } else if lowerPath.hasSuffix(".xbel") || lowerPath.hasSuffix(".xml") || rText.contains("<xbel") {
                switch BookmarkFormatCodec.parseXBELStrict(rText) {
                case .success(let parsedXBEL):
                    let merged = computeThreeWayStoreMerge(
                        localStore: workingStore,
                        base: effectiveBase,
                        remoteNodes: parsedXBEL,
                        remoteCarriesFavorite: false,
                        now: now
                    )
                    workingStore = merged.mergedStore
                    delta = merged.result.changedCount
                    keptCount = merged.result.keptCount
                    addedCount = merged.result.addedCount
                    deletedCount = merged.result.deletedCount
                    conflictCount = merged.result.conflictCount
                case .failure(let parseErr):
                    return .failure(parseErr)
                }
            } else {
                switch BookmarkFormatCodec.parseNetscapeHTMLStrict(rText) {
                case .success(let parsedHTML):
                    let merged = computeThreeWayStoreMerge(
                        localStore: workingStore,
                        base: effectiveBase,
                        remoteNodes: parsedHTML,
                        remoteCarriesFavorite: true,
                        now: now
                    )
                    workingStore = merged.mergedStore
                    delta = merged.result.changedCount
                    keptCount = merged.result.keptCount
                    addedCount = merged.result.addedCount
                    deletedCount = merged.result.deletedCount
                    conflictCount = merged.result.conflictCount
                case .failure(let parseErr):
                    return .failure(parseErr)
                }
            }
        }

        let bgMergeMs = Int(((ProcessInfo.processInfo.systemUptime - mergeT0) * 1000.0).rounded())
        let serT0 = ProcessInfo.processInfo.systemUptime

        var cachedEncodedJSON: Data? = nil
        let serializedOut: String
        if lowerPath.hasSuffix(".json") {
            let encoded = encodeStoreData(workingStore)
            cachedEncodedJSON = encoded
            serializedOut = encoded.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        } else if lowerPath.hasSuffix(".xbel") || lowerPath.hasSuffix(".xml") {
            serializedOut = BookmarkFormatCodec.serializeXBEL(nodes: workingStore.nodes)
        } else {
            serializedOut = BookmarkFormatCodec.serializeNetscapeHTML(nodes: workingStore.nodes)
        }

        let pushedBase = BookmarkSyncBase.make(
            from: workingStore.nodes,
            targetFingerprint: targetFingerprint,
            syncedAt: now
        )
        let storeChanged = !JBBookmarkStoreDiff.isStoreEquivalent(localStore, workingStore)
        let remoteUnchanged = (existingSHA != nil) && (remoteText == serializedOut)
        let shouldWriteSyncBase = !JBBookmarkStoreDiff.isSyncBaseEquivalent(effectiveBase, pushedBase)

        let encodedStoreData: Data? = storeChanged ? (cachedEncodedJSON ?? encodeStoreData(workingStore)) : nil
        let prebuiltReadIndex: BookmarkReadIndex? = storeChanged ? BookmarkReadIndex.build(nodes: workingStore.nodes) : nil
        let outBase64: String? = remoteUnchanged ? nil : Data(serializedOut.utf8).base64EncodedString()
        let bgSerializeMs = Int(((ProcessInfo.processInfo.systemUptime - serT0) * 1000.0).rounded())
        let totalBookmarkCount = prebuiltReadIndex?.allBookmarks.count ?? countBookmarks(in: workingStore.nodes)

        return .success(JBRepoSyncPlan(
            mergedStore: workingStore,
            pushedBase: pushedBase,
            serializedOut: serializedOut,
            outBase64: outBase64,
            encodedStoreData: encodedStoreData,
            prebuiltReadIndex: prebuiltReadIndex,
            storeChanged: storeChanged,
            remoteUnchanged: remoteUnchanged,
            shouldWriteSyncBase: shouldWriteSyncBase,
            hasBase: effectiveBase != nil,
            delta: delta,
            keptCount: keptCount,
            addedCount: addedCount,
            deletedCount: deletedCount,
            conflictCount: conflictCount,
            totalBookmarkCount: totalBookmarkCount,
            bgMergeMs: bgMergeMs,
            bgSerializeMs: bgSerializeMs
        ))
    }

    static func computeGistPlan(
        localStore: BookmarkStoreData,
        activeBase: BookmarkSyncBase?,
        files: [String: Any],
        targetFingerprint: String,
        now: TimeInterval,
        sha256: (String) -> String
    ) -> Result<JBGistSyncPlan, Error> {
        let validated: JBGistValidatedFiles
        switch JBGistPayloadValidator.extractAndValidate(files: files) {
        case .success(let v):
            validated = v
        case .failure(let err):
            return .failure(err)
        }

        let mergeT0 = ProcessInfo.processInfo.systemUptime
        var workingStore = localStore
        var delta = 0
        var ranHTMLThreeWay = false
        var htmlMergeRes: BookmarkThreeWayMergeResult? = nil

        if let jc = validated.jsonContent,
           !jc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let jData = jc.data(using: .utf8),
                  let remoteStore = try? JSONDecoder().decode(BookmarkStoreData.self, from: jData) else {
                return .failure(JBGistPayloadError.malformedJSON(filename: JBGistPayloadValidator.jsonFilename))
            }
            let twoWay = computeTwoWayStoreMerge(
                localStore: workingStore,
                remoteNodes: remoteStore.nodes,
                remoteTombstones: remoteStore.tombstones,
                now: now
            )
            workingStore = twoWay.mergedStore
            delta += twoWay.addedOrUpdated
        }

        if let hc = validated.htmlContent,
           !hc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           sha256(hc) != workingStore.lastHTMLDigest {
            switch BookmarkFormatCodec.parseNetscapeHTMLStrict(hc) {
            case .success(let parsedHTML):
                let threeWay = computeThreeWayStoreMerge(
                    localStore: workingStore,
                    base: activeBase,
                    remoteNodes: parsedHTML,
                    remoteCarriesFavorite: true,
                    now: now
                )
                workingStore = threeWay.mergedStore
                htmlMergeRes = threeWay.result
                ranHTMLThreeWay = true
                delta += threeWay.result.changedCount
            case .failure(let parseErr):
                return .failure(parseErr)
            }
        }

        let bgMergeMs = Int(((ProcessInfo.processInfo.systemUptime - mergeT0) * 1000.0).rounded())
        let serT0 = ProcessInfo.processInfo.systemUptime

        let newHTML = BookmarkFormatCodec.serializeNetscapeHTML(nodes: workingStore.nodes)
        workingStore.lastHTMLDigest = sha256(newHTML)
        let encodedWorkingData = encodeStoreData(workingStore)
        let newJSON = encodedWorkingData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let pushedBase = BookmarkSyncBase.make(
            from: workingStore.nodes,
            targetFingerprint: targetFingerprint,
            syncedAt: now
        )

        let storeChanged = !JBBookmarkStoreDiff.isStoreEquivalent(localStore, workingStore)
        let remoteUnchanged = (validated.jsonContent == newJSON) && (validated.htmlContent == newHTML)
        let shouldWriteSyncBase = !JBBookmarkStoreDiff.isSyncBaseEquivalent(activeBase, pushedBase)

        let encodedStoreData: Data? = storeChanged ? encodedWorkingData : nil
        let prebuiltReadIndex: BookmarkReadIndex? = storeChanged ? BookmarkReadIndex.build(nodes: workingStore.nodes) : nil
        let bgSerializeMs = Int(((ProcessInfo.processInfo.systemUptime - serT0) * 1000.0).rounded())
        let totalBookmarkCount = prebuiltReadIndex?.allBookmarks.count ?? countBookmarks(in: workingStore.nodes)

        return .success(JBGistSyncPlan(
            mergedStore: workingStore,
            pushedBase: pushedBase,
            newJSON: newJSON,
            newHTML: newHTML,
            encodedStoreData: encodedStoreData,
            prebuiltReadIndex: prebuiltReadIndex,
            storeChanged: storeChanged,
            remoteUnchanged: remoteUnchanged,
            shouldWriteSyncBase: shouldWriteSyncBase,
            ranHTMLThreeWay: ranHTMLThreeWay,
            hasBase: activeBase != nil,
            htmlMergeRes: htmlMergeRes,
            delta: delta,
            totalBookmarkCount: totalBookmarkCount,
            bgMergeMs: bgMergeMs,
            bgSerializeMs: bgSerializeMs
        ))
    }
}
// JB_BM_SYNC_CORE_END

// MARK: - BookmarkSyncEngine (Local Tree + Three-Way Merge + Keychain Token + GitHub Gist/Repo + Safari SQLite Import)

final class BookmarkSyncEngine {
    static let shared = BookmarkSyncEngine()

    private(set) var store: BookmarkStoreData {
        didSet {
            invalidateReadIndex()
        }
    }
    private var cachedReadIndex: BookmarkReadIndex? = nil
    private(set) var bookmarkDataVersion: UInt64 = 1
    private(set) var syncStatusVersion: UInt64 = 1
    private(set) var syncSettings: GitHubSyncSettings
    private(set) var isSyncing: Bool = false
    private(set) var tokenMigrationPending: Bool = false
    private(set) var tokenSavePending: Bool = false
    private(set) var tokenLoadFailed: Bool = false
    private(set) var lastKeychainErrorStatus: OSStatus? = nil
    private(set) var needsFollowUpSync: Bool = false

    private let syncWorkerQueue = DispatchQueue(label: "com.lili.jetbrowser.bookmark.sync.worker", qos: .utility)
    private var syncCommitGuard = JBBookmarkSyncCommitGuard(maxConsecutiveConflictRetries: 3)
    var localMutationRevision: UInt64 { syncCommitGuard.localMutationRevision }

    private let tokenStore: JBBookmarkTokenStore
    private let settingsPath: String
    private let syncBasePath: String
    private let bookmarksPath: String
    private var debounceWorkItem: DispatchWorkItem?
    private var followUpSyncWorkItem: DispatchWorkItem?
    private var pendingSyncCompletions: [(Result<String, Error>) -> Void] = []
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 35
        return URLSession(configuration: cfg)
    }()

    private static let githubTokenRegexes: [NSRegularExpression] = {
        let patterns = [
            #"github_pat_[A-Za-z0-9_]+"#,
            #"gh[pousr]_[A-Za-z0-9_]+"#,
            #"(?i)Bearer\s+[A-Za-z0-9._\-]+"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: []) }
    }()

    static func redactSecrets(_ text: String, token: String) -> String {
        var out = text
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedToken.isEmpty {
            out = out.replacingOccurrences(of: trimmedToken, with: "[REDACTED]")
        }
        for regex in githubTokenRegexes {
            let range = NSRange(location: 0, length: (out as NSString).length)
            out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "[REDACTED]")
        }
        return out
    }

    @discardableResult
    static func writeProtectedFile(_ data: Data, toPath path: String) -> Bool {
        var fileURL = URL(fileURLWithPath: path)
        do {
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? fileURL.setResourceValues(rv)
            return true
        } catch {
            return false
        }
    }

    static func targetFingerprint(for settings: GitHubSyncSettings) -> String {
        switch settings.mode {
        case .repo:
            let repo = settings.repoFullName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let rawBranch = settings.branch.trimmingCharacters(in: .whitespacesAndNewlines)
            let branch = rawBranch.isEmpty ? "main" : rawBranch
            let cleanPath = settings.filePath
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return "repo:\(repo)|\(branch)|\(cleanPath)"
        case .gist:
            let gistId = settings.gistId.trimmingCharacters(in: .whitespacesAndNewlines)
            return "gist:\(gistId)"
        }
    }

    private static func sha256Hex(_ text: String) -> String {
        let data = Data(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { rawBuf in
            _ = CC_SHA256(rawBuf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    init(
        tokenStore: JBBookmarkTokenStore = JBKeychainBookmarkTokenStore(),
        settingsPath: String = JBStoragePaths.githubSyncSettingsPath,
        syncBasePath: String = JBStoragePaths.bookmarkSyncBasePath,
        bookmarksPath: String = JBStoragePaths.bookmarksPath
    ) {
        let initT0 = ProcessInfo.processInfo.systemUptime
        self.tokenStore = tokenStore
        self.settingsPath = settingsPath
        self.syncBasePath = syncBasePath
        self.bookmarksPath = bookmarksPath
        self.syncSettings = GitHubSyncSettings()

        let fileExists = FileManager.default.fileExists(atPath: bookmarksPath)
        if fileExists {
            let data = try? Data(contentsOf: URL(fileURLWithPath: bookmarksPath))
            if let data = data,
               !data.isEmpty,
               let decoded = try? JSONDecoder().decode(BookmarkStoreData.self, from: data) {
                self.store = decoded
            } else {
                JBPersistenceGuard.backupCorruptFileIfNeeded(at: bookmarksPath, data: data ?? Data(), tag: "BOOKMARK")
                self.store = BookmarkSyncEngine.makeStarterStore()
            }
        } else {
            self.store = BookmarkSyncEngine.makeStarterStore()
            saveStoreToDisk()
        }
        pruneOldTombstones()
        loadAndMigrateSettingsOnInit()
        let loadMs = Int(((ProcessInfo.processInfo.systemUptime - initT0) * 1000.0).rounded())
        let folderCount = store.nodes.reduce(0) { $0 + ($1.kind == .folder ? 1 : 0) }
        let bookmarkCount = store.nodes.reduce(0) { $0 + ($1.kind == .bookmark && !$1.urlString.isEmpty ? 1 : 0) }
        JBLog("BOOKMARK", "Store ready nodes=\(store.nodes.count) folders=\(folderCount) bookmarks=\(bookmarkCount) loadMs=\(loadMs)")
    }

    private func invalidateReadIndex() {
        cachedReadIndex = nil
        bookmarkDataVersion &+= 1
    }

    private var readIndex: BookmarkReadIndex {
        if let cached = cachedReadIndex {
            return cached
        }
        let t0 = ProcessInfo.processInfo.systemUptime
        let built = BookmarkReadIndex.build(nodes: store.nodes)
        let ms = Int(((ProcessInfo.processInfo.systemUptime - t0) * 1000.0).rounded())
        cachedReadIndex = built
        JBLogVerbose("BOOKMARK", "ReadIndex built nodes=\(store.nodes.count) ms=\(ms)")
        return built
    }

    // MARK: - Keychain Token Migration & Safe Persistence

    private func readRawSettingsOnDisk() -> (hasTokenKey: Bool, rawToken: String?, decoded: GitHubSyncSettings) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: settingsPath)) else {
            return (false, nil, GitHubSyncSettings())
        }
        let decoded = (try? JSONDecoder().decode(GitHubSyncSettings.self, from: data)) ?? GitHubSyncSettings()
        var hasTokenKey = false
        var rawToken: String? = nil
        if let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           dict.keys.contains("token") {
            hasTokenKey = true
            rawToken = dict["token"] as? String
        }
        return (hasTokenKey, rawToken, decoded)
    }

    private func saveTokenWithReadBack(_ token: String) -> Result<Void, JBKeychainTokenError> {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        switch tokenStore.saveToken(trimmed) {
        case .failure(let err):
            return .failure(err)
        case .success:
            switch tokenStore.loadToken() {
            case .success(let readBack?):
                if readBack == trimmed {
                    return .success(())
                }
                return .failure(.readBackMismatch)
            case .success(nil):
                return .failure(.readBackMismatch)
            case .failure(let err):
                return .failure(err)
            }
        }
    }

    private func loadAndMigrateSettingsOnInit() {
        let raw = readRawSettingsOnDisk()
        self.syncSettings = raw.decoded
        let legacyTrimmed = raw.rawToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if raw.hasTokenKey && !legacyTrimmed.isEmpty {
            // Case 1: Legacy plaintext JSON contains non-empty token
            switch tokenStore.loadToken() {
            case .success(let existing?):
                let existingTrimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                if !existingTrimmed.isEmpty {
                    self.syncSettings.token = existingTrimmed
                    self.tokenMigrationPending = false
                    self.tokenLoadFailed = false
                    self.lastKeychainErrorStatus = nil
                    self.syncSettings.save(to: settingsPath)
                    JBLog("SYNC", "token_migrated_to_keychain cleanup_residual=true")
                } else {
                    performLegacyTokenMigration(legacyToken: legacyTrimmed)
                }
            case .success(nil):
                performLegacyTokenMigration(legacyToken: legacyTrimmed)
            case .failure(let err):
                self.syncSettings.token = legacyTrimmed
                self.tokenMigrationPending = true
                self.tokenLoadFailed = true
                self.lastKeychainErrorStatus = err.statusCode
                self.syncSettings.lastSyncSummary = "Keychain 迁移待重试 (OSStatus \(err.statusCode))"
                JBLog("SYNC", "token_migrate_keychain_failed status=\(err.logTag)")
            }
        } else if raw.hasTokenKey {
            // Case 2: Residual empty "token": "" key in legacy JSON
            switch tokenStore.loadToken() {
            case .success(let existing?):
                self.syncSettings.token = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                self.tokenMigrationPending = false
                self.tokenLoadFailed = false
                self.lastKeychainErrorStatus = nil
                self.syncSettings.save(to: settingsPath)
            case .success(nil):
                self.syncSettings.token = ""
                self.tokenMigrationPending = false
                self.tokenLoadFailed = false
                self.lastKeychainErrorStatus = nil
                self.syncSettings.save(to: settingsPath)
            case .failure(let err):
                self.syncSettings.token = ""
                self.tokenMigrationPending = false
                self.tokenLoadFailed = true
                self.lastKeychainErrorStatus = err.statusCode
                JBLog("SYNC", "token_load_keychain_failed status=\(err.logTag)")
            }
        } else {
            // Case 3: Clean JSON (no "token" key)
            switch tokenStore.loadToken() {
            case .success(let tok?):
                self.syncSettings.token = tok.trimmingCharacters(in: .whitespacesAndNewlines)
                self.tokenMigrationPending = false
                self.tokenLoadFailed = false
                self.lastKeychainErrorStatus = nil
            case .success(nil):
                self.syncSettings.token = ""
                self.tokenMigrationPending = false
                self.tokenLoadFailed = false
                self.lastKeychainErrorStatus = nil
            case .failure(let err):
                self.syncSettings.token = ""
                self.tokenMigrationPending = false
                self.tokenLoadFailed = true
                self.lastKeychainErrorStatus = err.statusCode
                JBLog("SYNC", "token_load_keychain_failed status=\(err.logTag)")
            }
        }
    }

    private func performLegacyTokenMigration(legacyToken: String) {
        switch saveTokenWithReadBack(legacyToken) {
        case .success:
            self.syncSettings.token = legacyToken
            self.tokenMigrationPending = false
            self.tokenLoadFailed = false
            self.lastKeychainErrorStatus = nil
            if self.syncSettings.lastSyncSummary.hasPrefix("Keychain 迁移待重试") {
                self.syncSettings.lastSyncSummary = self.syncSettings.lastSyncAt > 0 ? "配置已就绪" : "尚未同步"
            }
            self.syncSettings.save(to: settingsPath)
            JBLog("SYNC", "token_migrated_to_keychain ok=true")
        case .failure(let err):
            // NEVER overwrite or clear legacy github_sync.json on failure
            self.syncSettings.token = legacyToken
            self.tokenMigrationPending = true
            self.lastKeychainErrorStatus = err.statusCode
            self.syncSettings.lastSyncSummary = "Keychain 迁移待重试 (OSStatus \(err.statusCode))"
            JBLog("SYNC", "token_migrate_keychain_failed status=\(err.logTag)")
        }
    }

    func retryPendingTokenOperationsIfNeeded() {
        if tokenMigrationPending {
            let memToken = syncSettings.token.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidateToken: String
            if !memToken.isEmpty {
                candidateToken = memToken
            } else {
                let raw = readRawSettingsOnDisk()
                candidateToken = raw.rawToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            guard !candidateToken.isEmpty else {
                tokenMigrationPending = false
                return
            }
            switch tokenStore.loadToken() {
            case .success(let existing?):
                let existingTrimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
                if !existingTrimmed.isEmpty {
                    syncSettings.token = existingTrimmed
                    tokenMigrationPending = false
                    tokenLoadFailed = false
                    lastKeychainErrorStatus = nil
                    if syncSettings.lastSyncSummary.hasPrefix("Keychain 迁移待重试") {
                        syncSettings.lastSyncSummary = syncSettings.lastSyncAt > 0 ? "配置已就绪" : "尚未同步"
                    }
                    syncSettings.save(to: settingsPath)
                    JBLog("SYNC", "token_migrated_to_keychain cleanup_residual=true")
                } else {
                    performLegacyTokenMigration(legacyToken: candidateToken)
                }
            case .success(nil):
                performLegacyTokenMigration(legacyToken: candidateToken)
            case .failure(let err):
                tokenMigrationPending = true
                tokenLoadFailed = true
                lastKeychainErrorStatus = err.statusCode
                JBLog("SYNC", "token_migrate_keychain_failed status=\(err.logTag)")
            }
            return
        }

        if tokenSavePending {
            let candidateToken = syncSettings.token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidateToken.isEmpty else {
                tokenSavePending = false
                return
            }
            switch saveTokenWithReadBack(candidateToken) {
            case .success:
                tokenSavePending = false
                tokenLoadFailed = false
                lastKeychainErrorStatus = nil
                if syncSettings.lastSyncSummary.hasPrefix("Keychain 写入失败") {
                    syncSettings.lastSyncSummary = syncSettings.lastSyncAt > 0 ? "配置已就绪" : "尚未同步"
                }
                syncSettings.save(to: settingsPath)
                JBLog("SYNC", "token_saved_to_keychain retry_recovered=true")
            case .failure(let err):
                tokenSavePending = true
                lastKeychainErrorStatus = err.statusCode
                JBLog("SYNC", "token_save_keychain_failed status=\(err.logTag)")
            }
            return
        }

        if tokenLoadFailed {
            switch tokenStore.loadToken() {
            case .success(let tok?):
                syncSettings.token = tok.trimmingCharacters(in: .whitespacesAndNewlines)
                tokenLoadFailed = false
                lastKeychainErrorStatus = nil
                JBLog("SYNC", "token_load_keychain_recovered ok=true")
            case .success(nil):
                syncSettings.token = ""
                tokenLoadFailed = false
                lastKeychainErrorStatus = nil
            case .failure(let err):
                tokenLoadFailed = true
                lastKeychainErrorStatus = err.statusCode
            }
        }
    }

    private func saveSettingsIfSafe() {
        if tokenMigrationPending {
            retryPendingTokenOperationsIfNeeded()
            if tokenMigrationPending {
                // Skip writing github_sync.json so legacy plaintext token is preserved for future retry
                return
            }
        }
        syncSettings.save(to: settingsPath)
    }

    // MARK: - Sync Base Snapshot Persistence

    static func loadSyncBase(fromPath path: String, expectedFingerprint: String) -> BookmarkSyncBase? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let decoded = try? JSONDecoder().decode(BookmarkSyncBase.self, from: data),
              decoded.schemaVersion == BookmarkSyncBase.currentSchemaVersion,
              decoded.targetFingerprint == expectedFingerprint else {
            return nil
        }
        return decoded
    }

    @discardableResult
    static func saveSyncBase(_ base: BookmarkSyncBase, toPath path: String) -> Int {
        let t0 = ProcessInfo.processInfo.systemUptime
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(base) else {
            let elapsed = ProcessInfo.processInfo.systemUptime - t0
            return Int((elapsed * 1000.0).rounded())
        }
        _ = BookmarkSyncEngine.writeProtectedFile(data, toPath: path)
        let elapsed = ProcessInfo.processInfo.systemUptime - t0
        return Int((elapsed * 1000.0).rounded())
    }

    func loadSyncBase(expectedFingerprint: String) -> BookmarkSyncBase? {
        BookmarkSyncEngine.loadSyncBase(fromPath: syncBasePath, expectedFingerprint: expectedFingerprint)
    }

    @discardableResult
    func saveSyncBase(_ base: BookmarkSyncBase) -> Int {
        BookmarkSyncEngine.saveSyncBase(base, toPath: syncBasePath)
    }

    private static func makeStarterStore() -> BookmarkStoreData {
        let now = Date().timeIntervalSince1970
        let defaults: [(String, String)] = [
            ("GitHub", "https://github.com"),
            ("Bing 搜索", "https://www.bing.com"),
            ("V2EX", "https://www.v2ex.com"),
            ("哔哩哔哩", "https://m.bilibili.com"),
            ("Wikipedia", "https://zh.m.wikipedia.org"),
            ("Hacker News", "https://news.ycombinator.com")
        ]
        var list: [BookmarkNode] = []
        for (idx, pair) in defaults.enumerated() {
            list.append(BookmarkNode(
                parentId: nil,
                kind: .bookmark,
                title: pair.0,
                urlString: pair.1,
                sortIndex: idx,
                isFavorite: true,
                createdAt: now,
                updatedAt: now
            ))
        }
        return BookmarkStoreData(schemaVersion: 1, nodes: list, tombstones: [], lastHTMLDigest: "")
    }

    @discardableResult
    private func saveEncodedStoreDataToDisk(_ data: Data) -> Int {
        let t0 = ProcessInfo.processInfo.systemUptime
        try? data.write(to: URL(fileURLWithPath: bookmarksPath), options: .atomic)
        let elapsed = ProcessInfo.processInfo.systemUptime - t0
        return Int((elapsed * 1000.0).rounded())
    }

    @discardableResult
    private func saveStoreToDisk() -> Int {
        let t0 = ProcessInfo.processInfo.systemUptime
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(store) else {
            let elapsed = ProcessInfo.processInfo.systemUptime - t0
            return Int((elapsed * 1000.0).rounded())
        }
        try? data.write(to: URL(fileURLWithPath: bookmarksPath), options: .atomic)
        let elapsed = ProcessInfo.processInfo.systemUptime - t0
        return Int((elapsed * 1000.0).rounded())
    }

    @discardableResult
    private func notifyBookmarksChanged(
        triggerAutoSync: Bool,
        isLocalMutation: Bool = true,
        prebuiltIndex: BookmarkReadIndex? = nil,
        preEncodedStoreData: Data? = nil,
        skipDiskWrite: Bool = false
    ) -> Int {
        if isLocalMutation {
            syncCommitGuard.recordLocalMutation()
        }
        // 同步重建或安装预构建索引，确保通知观察者与同步调用方永不读到旧索引
        if let prebuilt = prebuiltIndex {
            cachedReadIndex = prebuilt
        } else {
            cachedReadIndex = BookmarkReadIndex.build(nodes: store.nodes)
        }
        var writeMs = 0
        if !skipDiskWrite {
            if let encoded = preEncodedStoreData {
                writeMs = saveEncodedStoreDataToDisk(encoded)
            } else {
                writeMs = saveStoreToDisk()
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .jbBookmarksDidChange, object: nil)
        }
        if triggerAutoSync {
            if isSyncing {
                needsFollowUpSync = true
            }
            scheduleDebouncedSync()
        }
        return writeMs
    }

    private func notifySyncStatusChanged() {
        syncStatusVersion &+= 1
        saveSettingsIfSafe()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .jbBookmarkSyncStatusDidChange, object: nil)
        }
    }

    private func pruneOldTombstones() {
        let cutoff = Date().timeIntervalSince1970 - (90.0 * 86400.0)
        store.tombstones.removeAll { $0.deletedAt < cutoff }
    }

    // MARK: - Canonical Keys for Conflict-Free Multi-Device Merge

    static func escapeFolderSegment(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clean
            .replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "|", with: "%7C")
    }

    static func buildFolderPathMap(nodes: [BookmarkNode]) -> [String: String] {
        let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var memo: [String: String] = [:]
        var visiting: Set<String> = []
        func resolve(_ id: String, depth: Int) -> String {
            if let hit = memo[id] { return hit }
            guard depth < 16, !visiting.contains(id), let node = byId[id] else { return "" }
            visiting.insert(id)
            defer { visiting.remove(id) }
            let cleanTitle = escapeFolderSegment(node.title)
            let parentPath = node.parentId.map { resolve($0, depth: depth + 1) } ?? ""
            let full = parentPath.isEmpty ? cleanTitle : "\(parentPath)/\(cleanTitle)"
            memo[id] = full
            return full
        }
        for n in nodes where n.kind == .folder {
            _ = resolve(n.id, depth: 0)
        }
        return memo
    }

    static func canonicalKey(for node: BookmarkNode, folderPaths: [String: String]) -> String {
        let pPath = node.parentId.flatMap { folderPaths[$0] } ?? ""
        if node.kind == .folder {
            let ownSeg = escapeFolderSegment(node.title)
            let own = pPath.isEmpty ? ownSeg : "\(pPath)/\(ownSeg)"
            return "F:\(own)"
        }
        let normURL = node.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return "B:\(pPath)|\(normURL)"
    }

    // MARK: - Query & CRUD Operations

    var favorites: [BookmarkNode] {
        readIndex.favorites
    }

    var allBookmarks: [BookmarkNode] {
        readIndex.allBookmarks
    }

    var allFolders: [BookmarkNode] {
        readIndex.allFolders
    }

    func children(of parentId: String?) -> [BookmarkNode] {
        readIndex.children(of: parentId)
    }

    func findBookmark(byURL urlString: String?) -> BookmarkNode? {
        let clean = JBURLHelper.sanitizePersistedURL(urlString)
        guard !clean.isEmpty else { return nil }
        return readIndex.findBookmark(byNormalizedURL: BookmarkReadIndex.normalizeLookupURL(clean))
    }

    func node(byId id: String) -> BookmarkNode? {
        readIndex.node(byId: id)
    }

    func folderDisplayPath(forParentId parentId: String?) -> String {
        readIndex.folderDisplayPath(forParentId: parentId)
    }

    func descendantCounts(ofFolderId folderId: String) -> (folders: Int, bookmarks: Int) {
        readIndex.descendantCounts(ofFolderId: folderId)
    }

    func folderOptionsSnapshot() -> [BookmarkFolderOption] {
        readIndex.folderOptions
    }

    func search(_ query: String, limit: Int = 8) -> [BookmarkNode] {
        readIndex.search(query, limit: limit)
    }

    func searchBookmarks(_ query: String) -> [BookmarkNode] {
        readIndex.searchBookmarks(query)
    }

    @discardableResult
    func addOrUpdateBookmark(
        title: String,
        urlString: String,
        parentId: String? = nil,
        isFavorite: Bool? = nil
    ) -> BookmarkNode? {
        let cleanURL = JBURLHelper.sanitizePersistedURL(urlString)
        guard !cleanURL.isEmpty else { return nil }
        let now = Date().timeIntervalSince1970
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)

        if let existing = findBookmark(byURL: cleanURL),
           let idx = store.nodes.firstIndex(where: { $0.id == existing.id }) {
            if !cleanTitle.isEmpty {
                store.nodes[idx].title = cleanTitle
            }
            if let fav = isFavorite {
                store.nodes[idx].isFavorite = fav
            }
            if parentId != nil {
                store.nodes[idx].parentId = parentId
            }
            store.nodes[idx].updatedAt = now
            let updated = store.nodes[idx]
            clearTombstone(forNode: updated)
            notifyBookmarksChanged(triggerAutoSync: true)
            return updated
        }

        let nextSort = children(of: parentId).count
        let node = BookmarkNode(
            parentId: parentId,
            kind: .bookmark,
            title: cleanTitle.isEmpty ? JBURLHelper.displayDomain(cleanURL) : cleanTitle,
            urlString: cleanURL,
            sortIndex: nextSort,
            isFavorite: isFavorite ?? false,
            createdAt: now,
            updatedAt: now
        )
        store.nodes.append(node)
        clearTombstone(forNode: node)
        notifyBookmarksChanged(triggerAutoSync: true)
        return node
    }

    @discardableResult
    func createFolder(title: String, parentId: String? = nil) -> BookmarkNode {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date().timeIntervalSince1970
        let folder = BookmarkNode(
            parentId: parentId,
            kind: .folder,
            title: clean.isEmpty ? "新建文件夹" : clean,
            sortIndex: children(of: parentId).count,
            createdAt: now,
            updatedAt: now
        )
        store.nodes.append(folder)
        clearTombstone(forNode: folder)
        notifyBookmarksChanged(triggerAutoSync: true)
        return folder
    }

    private func isNode(_ candidateId: String, equalOrDescendantOf ancestorId: String) -> Bool {
        if candidateId == ancestorId { return true }
        let byId = Dictionary(store.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var cur: String? = candidateId
        var visited: Set<String> = []
        var hops = 0
        while let id = cur, hops < 32, visited.insert(id).inserted {
            if id == ancestorId { return true }
            cur = byId[id]?.parentId
            hops += 1
        }
        return false
    }

    @discardableResult
    func moveBookmark(id: String, toParentId targetParentId: String?) -> BookmarkMoveResult {
        let normalizedTarget: String? = (targetParentId?.isEmpty == true) ? nil : targetParentId
        guard let idx = store.nodes.firstIndex(where: { $0.id == id && $0.kind == .bookmark }) else {
            return .invalidBookmark
        }
        if let targetId = normalizedTarget {
            guard store.nodes.contains(where: { $0.id == targetId && $0.kind == .folder }) else {
                return .invalidTargetFolder
            }
        }
        if store.nodes[idx].parentId == normalizedTarget {
            return .unchanged(store.nodes[idx])
        }

        let oldFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let movingNode = store.nodes[idx]
        let oldKey = BookmarkSyncEngine.canonicalKey(for: movingNode, folderPaths: oldFolderPaths)
        let tombAt = Date().timeIntervalSince1970
        let updatedAt = tombAt + 0.001

        let normURL = movingNode.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        if let existingIdx = store.nodes.firstIndex(where: {
            $0.id != id &&
            $0.kind == .bookmark &&
            $0.parentId == normalizedTarget &&
            $0.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() == normURL
        }) {
            store.nodes[existingIdx].isFavorite = store.nodes[existingIdx].isFavorite || movingNode.isFavorite
            store.nodes[existingIdx].updatedAt = updatedAt
            let mergedNode = store.nodes[existingIdx]
            store.nodes.removeAll { $0.id == id }
            let movedTombId = "moved:\(id):\(oldKey)"
            store.tombstones.removeAll { $0.canonicalKey == oldKey }
            store.tombstones.append(BookmarkTombstone(id: movedTombId, canonicalKey: oldKey, deletedAt: tombAt))
            clearTombstone(forNode: mergedNode)
            notifyBookmarksChanged(triggerAutoSync: true)
            return .mergedIntoExisting(mergedNode)
        }

        let nextSort = children(of: normalizedTarget).count
        store.nodes[idx].parentId = normalizedTarget
        store.nodes[idx].sortIndex = nextSort
        store.nodes[idx].updatedAt = updatedAt
        let updated = store.nodes[idx]

        let newFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let newKey = BookmarkSyncEngine.canonicalKey(for: updated, folderPaths: newFolderPaths)
        if oldKey != newKey {
            let movedTombId = "moved:\(id):\(oldKey)"
            store.tombstones.removeAll { $0.canonicalKey == oldKey }
            store.tombstones.append(BookmarkTombstone(id: movedTombId, canonicalKey: oldKey, deletedAt: tombAt))
        }
        clearTombstone(forNode: updated)
        notifyBookmarksChanged(triggerAutoSync: true)
        return .moved(updated)
    }

    @discardableResult
    func deleteFolderPromotingChildren(id: String) -> Bool {
        guard let folder = store.nodes.first(where: { $0.id == id && $0.kind == .folder }) else {
            return false
        }
        let oldFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let tombAt = Date().timeIntervalSince1970
        let updatedAt = tombAt + 0.001

        let targetParentId: String?
        if let pid = folder.parentId, !pid.isEmpty,
           store.nodes.contains(where: { $0.id == pid && $0.kind == .folder && $0.id != id }) {
            targetParentId = pid
        } else {
            targetParentId = nil
        }

        let folderOldKey = BookmarkSyncEngine.canonicalKey(for: folder, folderPaths: oldFolderPaths)

        // BFS collect all descendants and snapshot their old canonical keys
        var childrenByParent: [String: [BookmarkNode]] = [:]
        for n in store.nodes {
            if let pid = n.parentId, !pid.isEmpty {
                childrenByParent[pid, default: []].append(n)
            }
        }
        var oldKeyById: [String: String] = [:]
        var visited: Set<String> = [id]
        var queue: [String] = [id]
        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            guard let kids = childrenByParent[cur] else { continue }
            for kid in kids {
                guard visited.insert(kid.id).inserted else { continue }
                oldKeyById[kid.id] = BookmarkSyncEngine.canonicalKey(for: kid, folderPaths: oldFolderPaths)
                if kid.kind == .folder {
                    queue.append(kid.id)
                }
            }
        }

        let directChildren = children(of: id)
        var nextSort = children(of: targetParentId).count
        var removedDuplicateIds: Set<String> = []
        var mergedExistingIds: Set<String> = []

        for child in directChildren {
            guard let childIdx = store.nodes.firstIndex(where: { $0.id == child.id }) else { continue }
            if child.kind == .bookmark {
                let normURL = child.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
                if let existingIdx = store.nodes.firstIndex(where: {
                    $0.id != child.id &&
                    !removedDuplicateIds.contains($0.id) &&
                    $0.kind == .bookmark &&
                    $0.parentId == targetParentId &&
                    $0.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() == normURL
                }) {
                    store.nodes[existingIdx].isFavorite = store.nodes[existingIdx].isFavorite || child.isFavorite
                    store.nodes[existingIdx].updatedAt = updatedAt
                    mergedExistingIds.insert(store.nodes[existingIdx].id)
                    removedDuplicateIds.insert(child.id)
                } else {
                    store.nodes[childIdx].parentId = targetParentId
                    store.nodes[childIdx].sortIndex = nextSort
                    nextSort += 1
                    store.nodes[childIdx].updatedAt = updatedAt
                }
            } else {
                store.nodes[childIdx].parentId = targetParentId
                store.nodes[childIdx].sortIndex = nextSort
                nextSort += 1
                store.nodes[childIdx].updatedAt = updatedAt
            }
        }

        store.nodes.removeAll { $0.id == id || removedDuplicateIds.contains($0.id) }

        store.tombstones.removeAll { $0.id == folder.id || $0.canonicalKey == folderOldKey }
        store.tombstones.append(BookmarkTombstone(id: folder.id, canonicalKey: folderOldKey, deletedAt: tombAt))

        for dupId in removedDuplicateIds {
            if let oldKey = oldKeyById[dupId] {
                let movedTombId = "moved:\(dupId):\(oldKey)"
                store.tombstones.removeAll { $0.canonicalKey == oldKey }
                store.tombstones.append(BookmarkTombstone(id: movedTombId, canonicalKey: oldKey, deletedAt: tombAt))
            }
        }

        let newFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        for i in store.nodes.indices {
            let nodeId = store.nodes[i].id
            guard let oldKey = oldKeyById[nodeId] else { continue }
            let newKey = BookmarkSyncEngine.canonicalKey(for: store.nodes[i], folderPaths: newFolderPaths)
            if newKey != oldKey {
                if store.nodes[i].updatedAt < updatedAt {
                    store.nodes[i].updatedAt = updatedAt
                }
                let movedTombId = "moved:\(nodeId):\(oldKey)"
                store.tombstones.removeAll { $0.canonicalKey == oldKey }
                store.tombstones.append(BookmarkTombstone(id: movedTombId, canonicalKey: oldKey, deletedAt: tombAt))
            }
            clearTombstone(forNode: store.nodes[i])
        }

        for mergedId in mergedExistingIds {
            if let mergedNode = store.nodes.first(where: { $0.id == mergedId }) {
                clearTombstone(forNode: mergedNode)
            }
        }

        notifyBookmarksChanged(triggerAutoSync: true)
        return true
    }

    func updateNode(id: String, title: String, urlString: String?, isFavorite: Bool?, parentId: String?? = nil) {
        guard let idx = store.nodes.firstIndex(where: { $0.id == id }) else { return }
        let oldFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let oldKey = BookmarkSyncEngine.canonicalKey(for: store.nodes[idx], folderPaths: oldFolderPaths)
        let tombAt = Date().timeIntervalSince1970
        let updatedAt = tombAt + 0.001

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            store.nodes[idx].title = cleanTitle
        }
        if store.nodes[idx].kind == .bookmark, let u = urlString {
            let cleanU = JBURLHelper.sanitizePersistedURL(u)
            if !cleanU.isEmpty {
                store.nodes[idx].urlString = cleanU
            }
        }
        if let fav = isFavorite, store.nodes[idx].kind == .bookmark {
            store.nodes[idx].isFavorite = fav
        }
        if let pWrap = parentId {
            let normalizedTarget: String? = (pWrap?.isEmpty == true) ? nil : pWrap
            if let targetParent = normalizedTarget {
                let targetExists = store.nodes.contains { $0.id == targetParent && $0.kind == .folder }
                if !targetExists {
                    // Reject reparenting to missing or non-folder target
                } else if store.nodes[idx].kind == .folder, isNode(targetParent, equalOrDescendantOf: id) {
                    // Reject moving folder into itself or its descendant (prevent cycle)
                } else {
                    store.nodes[idx].parentId = targetParent
                }
            } else {
                store.nodes[idx].parentId = nil
            }
        }
        store.nodes[idx].updatedAt = updatedAt
        let updated = store.nodes[idx]
        let newFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let newKey = BookmarkSyncEngine.canonicalKey(for: updated, folderPaths: newFolderPaths)
        if oldKey != newKey {
            let movedTombId = "moved:\(updated.id):\(oldKey)"
            store.tombstones.removeAll { $0.canonicalKey == oldKey }
            store.tombstones.append(BookmarkTombstone(id: movedTombId, canonicalKey: oldKey, deletedAt: tombAt))
        }
        clearTombstone(forNode: updated)
        notifyBookmarksChanged(triggerAutoSync: true)
    }

    func toggleFavorite(id: String) {
        guard let idx = store.nodes.firstIndex(where: { $0.id == id && $0.kind == .bookmark }) else { return }
        store.nodes[idx].isFavorite.toggle()
        store.nodes[idx].updatedAt = Date().timeIntervalSince1970
        notifyBookmarksChanged(triggerAutoSync: true)
    }

    func deleteNode(id: String) {
        let folderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let now = Date().timeIntervalSince1970

        var idsToDelete: Set<String> = [id]
        var frontier: [String] = [id]
        while let cur = frontier.popLast() {
            for child in store.nodes where child.parentId == cur {
                if idsToDelete.insert(child.id).inserted {
                    frontier.append(child.id)
                }
            }
        }

        for victim in store.nodes where idsToDelete.contains(victim.id) {
            let key = BookmarkSyncEngine.canonicalKey(for: victim, folderPaths: folderPaths)
            store.tombstones.removeAll { $0.id == victim.id || $0.canonicalKey == key }
            store.tombstones.append(BookmarkTombstone(id: victim.id, canonicalKey: key, deletedAt: now))
        }
        store.nodes.removeAll { idsToDelete.contains($0.id) }
        notifyBookmarksChanged(triggerAutoSync: true)
    }

    private func clearTombstone(forNode node: BookmarkNode) {
        let folderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let key = BookmarkSyncEngine.canonicalKey(for: node, folderPaths: folderPaths)
        store.tombstones.removeAll { $0.id == node.id || $0.canonicalKey == key }
    }

    func updateSyncSettings(_ updated: GitHubSyncSettings) {
        let oldTrimmed = self.syncSettings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = updated.token.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = updated

        if !oldTrimmed.isEmpty && newTrimmed.isEmpty {
            // Explicit user clear -> delete from Keychain
            switch tokenStore.deleteToken() {
            case .success:
                next.token = ""
                self.syncSettings = next
                self.tokenMigrationPending = false
                self.tokenSavePending = false
                self.tokenLoadFailed = false
                self.lastKeychainErrorStatus = nil
                JBLog("SYNC", "token_deleted_from_keychain ok=true")
            case .failure(let err):
                next.token = ""
                next.lastSyncSummary = "Keychain 清除失败 (OSStatus \(err.statusCode))"
                self.syncSettings = next
                self.lastKeychainErrorStatus = err.statusCode
                JBLog("SYNC", "token_delete_keychain_failed status=\(err.logTag)")
            }
            notifySyncStatusChanged()
            return
        }

        if tokenLoadFailed && oldTrimmed.isEmpty && newTrimmed.isEmpty {
            // Transient Keychain load failure: preserve Keychain item, do NOT call deleteToken()
            next.token = ""
            self.syncSettings = next
            notifySyncStatusChanged()
            return
        }

        if newTrimmed != oldTrimmed && !newTrimmed.isEmpty {
            let wasTransition = oldTrimmed.isEmpty || tokenMigrationPending || tokenSavePending || tokenLoadFailed || lastKeychainErrorStatus != nil
            switch saveTokenWithReadBack(newTrimmed) {
            case .success:
                next.token = newTrimmed
                self.syncSettings = next
                self.tokenMigrationPending = false
                self.tokenSavePending = false
                self.tokenLoadFailed = false
                self.lastKeychainErrorStatus = nil
                if wasTransition {
                    JBLog("SYNC", "token_saved_to_keychain ok=true")
                } else {
                    JBLogVerbose("SYNC", "token_updated_in_keychain ok=true")
                }
            case .failure(let err):
                next.token = newTrimmed
                next.lastSyncSummary = "Keychain 写入失败 (OSStatus \(err.statusCode))，请重试"
                self.syncSettings = next
                self.tokenSavePending = true
                self.lastKeychainErrorStatus = err.statusCode
                JBLog("SYNC", "token_save_keychain_failed status=\(err.logTag)")
            }
            notifySyncStatusChanged()
            return
        }

        self.syncSettings = next
        notifySyncStatusChanged()
    }

    // MARK: - Three-Way Merge Application

    @discardableResult
    func applyThreeWayMerge(
        base: BookmarkSyncBase?,
        remoteNodes: [ParsedBookmarkNode],
        remoteCarriesFavorite: Bool,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> BookmarkThreeWayMergeResult {
        let merged = JBBookmarkSyncPlanner.computeThreeWayStoreMerge(
            localStore: store,
            base: base,
            remoteNodes: remoteNodes,
            remoteCarriesFavorite: remoteCarriesFavorite,
            now: now
        )
        store = merged.mergedStore
        _ = notifyBookmarksChanged(triggerAutoSync: false, isLocalMutation: true)
        return merged.result
    }

    // MARK: - Incremental Timestamp + Tombstone Two-Way Merge

    @discardableResult
    func mergeRemoteData(
        nodes remoteNodes: [BookmarkNode],
        remoteTombstones: [BookmarkTombstone],
        triggerAutoSync: Bool = false
    ) -> Int {
        let merged = JBBookmarkSyncPlanner.computeTwoWayStoreMerge(
            localStore: store,
            remoteNodes: remoteNodes,
            remoteTombstones: remoteTombstones,
            now: Date().timeIntervalSince1970
        )
        store = merged.mergedStore
        _ = notifyBookmarksChanged(triggerAutoSync: triggerAutoSync, isLocalMutation: true)
        return merged.addedOrUpdated
    }

    // MARK: - Native Safari Bookmarks Import (APFS DataVault Staging + WebBookmarks.framework Fallback)

    private struct RawSafariRow {
        let id: Int
        let parent: Int
        let type: Int
        let title: String
        let url: String
        let order: Int
    }

    private func loadSafariBookmarkNodesOffMain() -> Result<(nodes: [BookmarkNode], count: Int, diag: String), Error> {
        let fm = FileManager.default
        let baseStageRoot = JBStoragePaths.effectiveDir()
        let tempDir = (baseStageRoot as NSString).appendingPathComponent("jb_safari_\(UUID().uuidString)")
        do {
            try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true, attributes: nil)
        } catch {
            return .failure(error)
        }
        defer {
            try? fm.removeItem(atPath: tempDir)
        }

        var rows: [RawSafariRow] = []
        var diagParts: [String] = []

        // Tier 1 & 2: Direct DataVault POSIX copy or jetbrowserctl --copy-safari-db -> SQLite3 read-only parse
        let stageInfo = JBBridgeStageSafariBookmarksDB(tempDir)
        let stagedOK = (stageInfo["ok"] as? Bool) ?? false
        let stagedPath = (stageInfo["dbPath"] as? String) ?? ""
        let stageDetail = (stageInfo["detail"] as? String) ?? ""
        diagParts.append("stage(\(stageDetail))")

        if stagedOK, !stagedPath.isEmpty {
            var db: OpaquePointer?
            var rcOpen = sqlite3_open_v2(stagedPath, &db, SQLITE_OPEN_READONLY, nil)
            if rcOpen != SQLITE_OK {
                if let old = db { sqlite3_close(old) }
                db = nil
                let uri = "file:\(stagedPath)?immutable=1"
                rcOpen = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
            }
            if rcOpen == SQLITE_OK, let openDB = db {
                defer { sqlite3_close(openDB) }
                var stmt: OpaquePointer?
                let sqlPrimary = "SELECT id, parent, type, title, url, order_index FROM bookmarks ORDER BY parent ASC, order_index ASC;"
                let sqlFallback = "SELECT id, parent, type, title, url, 0 FROM bookmarks ORDER BY parent ASC, id ASC;"
                if sqlite3_prepare_v2(openDB, sqlPrimary, -1, &stmt, nil) == SQLITE_OK ||
                   sqlite3_prepare_v2(openDB, sqlFallback, -1, &stmt, nil) == SQLITE_OK {
                    defer {
                        if let stmt = stmt { sqlite3_finalize(stmt) }
                    }
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let rId = Int(sqlite3_column_int(stmt, 0))
                        let rParent = Int(sqlite3_column_int(stmt, 1))
                        let rType = Int(sqlite3_column_int(stmt, 2))
                        let rTitle = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
                        let rURL = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                        let rOrd = Int(sqlite3_column_int(stmt, 5))
                        rows.append(RawSafariRow(id: rId, parent: rParent, type: rType, title: rTitle, url: rURL, order: rOrd))
                    }
                    diagParts.append("sqlite_rows=\(rows.count)")
                } else {
                    let errMsg = String(cString: sqlite3_errmsg(openDB))
                    diagParts.append("sqlite_prep_err=\(errMsg)")
                }
            } else {
                let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(rcOpen)"
                if let db = db { sqlite3_close(db) }
                diagParts.append("sqlite_open_err=\(msg)")
            }
        }

        // Tier 3: Automatic fallback to Apple WebBookmarks.framework if SQLite yielded no leaf bookmarks
        let hasLeafInSQLite = rows.contains { $0.type == 0 && !JBURLHelper.sanitizePersistedURL($0.url).isEmpty }
        if !hasLeafInSQLite {
            let fwInfo = JBBridgeReadSafariBookmarksViaFramework()
            let fwDetail = (fwInfo["detail"] as? String) ?? ""
            diagParts.append("fw(\(fwDetail))")
            if let rawList = fwInfo["rows"] as? [[String: Any]], !rawList.isEmpty {
                var fwRows: [RawSafariRow] = []
                for item in rawList {
                    let rId = (item["id"] as? NSNumber)?.intValue ?? 0
                    let rParent = (item["parent"] as? NSNumber)?.intValue ?? 0
                    let rType = (item["type"] as? NSNumber)?.intValue ?? 0
                    let rTitle = (item["title"] as? String) ?? ""
                    let rURL = (item["url"] as? String) ?? ""
                    let rOrd = (item["order"] as? NSNumber)?.intValue ?? 0
                    fwRows.append(RawSafariRow(id: rId, parent: rParent, type: rType, title: rTitle, url: rURL, order: rOrd))
                }
                if !fwRows.isEmpty {
                    rows = fwRows
                }
            }
        }

        if rows.isEmpty {
            let joined = diagParts.joined(separator: " | ")
            JBLog("BOOKMARK", "Safari import failed: \(joined)")
            return .failure(NSError(
                domain: "JetBrowser.SafariImport",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "未能读取本机 Safari 书签库（\(joined)）"]
            ))
        }

        let now = Date().timeIntervalSince1970
        var safariFolderMap: [Int: String?] = [0: nil]
        var favoritesFolderIds: Set<Int> = []
        var importedNodes: [BookmarkNode] = []

        // Pass 1: Folders
        for row in rows where row.type == 1 && row.id != 0 {
            let cleanTitle = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = cleanTitle.lowercased()
            if cleanTitle.isEmpty || lower == "history" || lower == "com.apple.readinglist" || cleanTitle == "阅读列表" {
                if lower == "com.apple.readinglist" || cleanTitle == "阅读列表" {
                    let rlId = "safari-rl"
                    safariFolderMap[row.id] = rlId
                    if !importedNodes.contains(where: { $0.id == rlId }) {
                        importedNodes.append(BookmarkNode(
                            id: rlId,
                            parentId: nil,
                            kind: .folder,
                            title: "Safari 阅读列表",
                            sortIndex: row.order,
                            createdAt: now,
                            updatedAt: now
                        ))
                    }
                } else {
                    safariFolderMap[row.id] = nil
                }
                continue
            }
            if lower == "bookmarksbar" || lower == "bookmarksmenu" || lower == "favorites" ||
               cleanTitle == "个人收藏" || cleanTitle == "书签栏" {
                favoritesFolderIds.insert(row.id)
                safariFolderMap[row.id] = nil
                continue
            }
            let mappedId = "safari-f-\(row.id)"
            safariFolderMap[row.id] = mappedId
            importedNodes.append(BookmarkNode(
                id: mappedId,
                parentId: nil,
                kind: .folder,
                title: cleanTitle,
                sortIndex: row.order,
                createdAt: now,
                updatedAt: now
            ))
        }

        // Resolve nested folder parentIds safely
        let rowById = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for idx in importedNodes.indices where importedNodes[idx].kind == .folder {
            if importedNodes[idx].id.hasPrefix("safari-f-"),
               let rawId = Int(importedNodes[idx].id.dropFirst("safari-f-".count)),
               let orig = rowById[rawId] {
                importedNodes[idx].parentId = safariFolderMap[orig.parent] ?? nil
            }
        }

        // Pass 2: Leaf Bookmarks
        var bookmarkCount = 0
        for row in rows where row.type == 0 {
            let cleanURL = JBURLHelper.sanitizePersistedURL(row.url)
            guard !cleanURL.isEmpty else { continue }
            let mappedParent = safariFolderMap[row.parent] ?? nil
            let isFav = favoritesFolderIds.contains(row.parent)
            let cleanTitle = row.title.trimmingCharacters(in: .whitespacesAndNewlines)

            importedNodes.append(BookmarkNode(
                id: "safari-b-\(row.id)",
                parentId: mappedParent,
                kind: .bookmark,
                title: cleanTitle.isEmpty ? JBURLHelper.displayDomain(cleanURL) : cleanTitle,
                urlString: cleanURL,
                sortIndex: row.order,
                isFavorite: isFav,
                createdAt: now,
                updatedAt: now
            ))
            bookmarkCount += 1
        }

        // Remove empty reading list folder if unused
        let usedParentIds = Set(importedNodes.compactMap { $0.parentId })
        importedNodes.removeAll { $0.id == "safari-rl" && !usedParentIds.contains("safari-rl") }

        return .success((nodes: importedNodes, count: bookmarkCount, diag: diagParts.joined(separator: " | ")))
    }

    func importSystemSafariBookmarks() -> Result<Int, Error> {
        switch loadSafariBookmarkNodesOffMain() {
        case .success(let res):
            _ = mergeRemoteData(nodes: res.nodes, remoteTombstones: [], triggerAutoSync: true)
            JBLog("BOOKMARK", "Imported \(res.count) Safari bookmarks [\(res.diag)]")
            return .success(res.count)
        case .failure(let err):
            return .failure(err)
        }
    }

    func importSystemSafariBookmarksAsync(completion: @escaping (Result<Int, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let loadRes = self.loadSafariBookmarkNodesOffMain()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                switch loadRes {
                case .success(let res):
                    _ = self.mergeRemoteData(nodes: res.nodes, remoteTombstones: [], triggerAutoSync: true)
                    JBLog("BOOKMARK", "Imported \(res.count) Safari bookmarks [\(res.diag)]")
                    completion(.success(res.count))
                case .failure(let err):
                    completion(.failure(err))
                }
            }
        }
    }

    // MARK: - Local File Import / Export (.html / .xbel / .json)

    func importFromFileData(_ data: Data, fileExtension: String) -> Result<Int, Error> {
        let ext = fileExtension.lowercased()
        if ext == "json",
           let decoded = try? JSONDecoder().decode(BookmarkStoreData.self, from: data) {
            let count = decoded.nodes.filter { $0.kind == .bookmark }.count
            _ = mergeRemoteData(nodes: decoded.nodes, remoteTombstones: decoded.tombstones, triggerAutoSync: true)
            return .success(count)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return .failure(NSError(domain: "JetBrowser.Import", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解码书签文件文本"]))
        }
        let parsed: [BookmarkNode]
        if ext == "xbel" || ext == "xml" || text.contains("<xbel") {
            parsed = BookmarkFormatCodec.parseXBEL(text)
        } else {
            parsed = BookmarkFormatCodec.parseNetscapeHTML(text)
        }
        let bmCount = parsed.filter { $0.kind == .bookmark }.count
        _ = mergeRemoteData(nodes: parsed, remoteTombstones: [], triggerAutoSync: true)
        return .success(bmCount)
    }

    func exportNetscapeHTML() -> String {
        BookmarkFormatCodec.serializeNetscapeHTML(nodes: store.nodes)
    }

    func exportXBEL() -> String {
        BookmarkFormatCodec.serializeXBEL(nodes: store.nodes)
    }

    func exportJSONData() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(store)
    }

    // MARK: - GitHub Gist & Repository Cloud Sync (Pure URLSession)

    func triggerLaunchSilentSyncIfNeeded(delay: TimeInterval = 1.5) {
        retryPendingTokenOperationsIfNeeded()
        guard syncSettings.enabled, syncSettings.autoSyncEnabled, syncSettings.isConfigured else { return }
        if delay <= 0 {
            syncNow(completion: nil)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.syncNow(completion: nil)
            }
        }
    }

    func scheduleDebouncedSync() {
        guard syncSettings.enabled, syncSettings.autoSyncEnabled, syncSettings.isConfigured else { return }
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.syncNow(completion: nil)
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: item)
    }

    private enum JBSyncRoundOutcome {
        case completed(String)
        case failed(Error)
        case revisionConflictRetry(retryCount: Int)
        case revisionConflictDefer(retryCount: Int)
    }

    func syncNow(completion: ((Result<String, Error>) -> Void)?) {
        let startOnMain = { [weak self] in
            guard let self = self else { return }
            self.followUpSyncWorkItem?.cancel()
            self.followUpSyncWorkItem = nil
            self.retryPendingTokenOperationsIfNeeded()
            guard self.syncSettings.isConfigured else {
                let err = NSError(domain: "JetBrowser.Sync", code: 400, userInfo: [NSLocalizedDescriptionKey: "请先配置 GitHub Token 与同步目标"])
                self.syncCommitGuard.resetRetryCounter()
                let staleCallbacks = self.pendingSyncCompletions
                self.pendingSyncCompletions.removeAll()
                for cb in staleCallbacks {
                    cb(.failure(err))
                }
                completion?(.failure(err))
                return
            }
            if let completion = completion {
                self.pendingSyncCompletions.append(completion)
            }
            if self.isSyncing {
                self.needsFollowUpSync = true
                return
            }
            self.isSyncing = true
            self.notifySyncStatusChanged()

            let currentSettings = self.syncSettings
            switch currentSettings.mode {
            case .gist:
                self.performGistSync(settings: currentSettings) { [weak self] outcome in
                    self?.finishSync(outcome: outcome)
                }
            case .repo:
                self.performRepoSync(settings: currentSettings) { [weak self] outcome in
                    self?.finishSync(outcome: outcome)
                }
            }
        }
        if Thread.isMainThread {
            startOnMain()
        } else {
            DispatchQueue.main.async(execute: startOnMain)
        }
    }

    private func finishSync(outcome: JBSyncRoundOutcome) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isSyncing = false
            let tok = self.syncSettings.token
            switch outcome {
            case .completed(let summary):
                self.syncCommitGuard.resetRetryCounter()
                let cleanSummary = BookmarkSyncEngine.redactSecrets(summary, token: tok)
                self.syncSettings.lastSyncAt = Date().timeIntervalSince1970
                self.syncSettings.lastSyncSummary = cleanSummary
                JBLog("SYNC", cleanSummary)
                let shouldFollowUp = self.needsFollowUpSync
                self.needsFollowUpSync = false
                self.notifySyncStatusChanged()
                let callbacks = self.pendingSyncCompletions
                self.pendingSyncCompletions.removeAll()
                for cb in callbacks {
                    cb(.success(cleanSummary))
                }
                if shouldFollowUp {
                    self.followUpSyncWorkItem?.cancel()
                    let item = DispatchWorkItem { [weak self] in
                        self?.syncNow(completion: nil)
                    }
                    self.followUpSyncWorkItem = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
                }
            case .failed(let error):
                self.syncCommitGuard.resetRetryCounter()
                self.needsFollowUpSync = false
                let cleanMsg = BookmarkSyncEngine.redactSecrets(error.localizedDescription, token: tok)
                self.syncSettings.lastSyncSummary = "同步失败：\(cleanMsg)"
                JBLog("SYNC", "ERR \(cleanMsg)")
                let nsErr = error as NSError
                let redactedErr = NSError(
                    domain: nsErr.domain,
                    code: nsErr.code,
                    userInfo: [NSLocalizedDescriptionKey: cleanMsg]
                )
                self.notifySyncStatusChanged()
                let callbacks = self.pendingSyncCompletions
                self.pendingSyncCompletions.removeAll()
                for cb in callbacks {
                    cb(.failure(redactedErr))
                }
            case .revisionConflictRetry(let retryCount):
                self.needsFollowUpSync = false
                self.syncSettings.lastSyncSummary = "检测到本地书签新改动，正在重新同步（第 \(retryCount) 次）…"
                self.notifySyncStatusChanged()
                self.followUpSyncWorkItem?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    self?.syncNow(completion: nil)
                }
                self.followUpSyncWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
            case .revisionConflictDefer:
                self.needsFollowUpSync = false
                let deferMsg = "本地持续修改中，已延后自动同步"
                self.syncSettings.lastSyncSummary = deferMsg
                self.notifySyncStatusChanged()
                let callbacks = self.pendingSyncCompletions
                self.pendingSyncCompletions.removeAll()
                for cb in callbacks {
                    cb(.success(deferMsg))
                }
                self.scheduleDebouncedSync()
            }
        }
    }

    private func makeGitHubRequest(url: URL, method: String, token: String, jsonBody: [String: Any]? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("JetBrowser/\(JBBridgeVersion())", forHTTPHeaderField: "User-Agent")
        if let jsonBody = jsonBody {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: jsonBody, options: [])
        }
        return req
    }

    private func performGistSync(settings: GitHubSyncSettings, done: @escaping (JBSyncRoundOutcome) -> Void) {
        let gistId = settings.gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        let syncToken = settings.token
        let basePath = self.syncBasePath

        // First-time sync with empty Gist ID -> auto-create private Secret Gist
        if gistId.isEmpty {
            guard let url = URL(string: "https://api.github.com/gists") else {
                done(.failed(NSError(domain: "JetBrowser.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Gist API URL 无效"])))
                return
            }
            let snapT0 = ProcessInfo.processInfo.systemUptime
            let snapshotStore = self.store
            let snapshotRev = self.syncCommitGuard.captureSnapshotRevision()
            let snapMs = Int(((ProcessInfo.processInfo.systemUptime - snapT0) * 1000.0).rounded())
            let now = Date().timeIntervalSince1970

            self.syncWorkerQueue.async { [weak self] in
                let serT0 = ProcessInfo.processInfo.systemUptime
                let htmlText = BookmarkFormatCodec.serializeNetscapeHTML(nodes: snapshotStore.nodes)
                let htmlDigest = BookmarkSyncEngine.sha256Hex(htmlText)
                var storeWithDigest = snapshotStore
                storeWithDigest.lastHTMLDigest = htmlDigest
                let encodedStoreData = JBBookmarkSyncPlanner.encodeStoreData(storeWithDigest)
                let jsonStr = encodedStoreData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let totalSnapshot = JBBookmarkSyncPlanner.countBookmarks(in: storeWithDigest.nodes)
                let payload: [String: Any] = [
                    "description": "JetBrowser Bookmarks Cloud Sync (Floccus Compatible)",
                    "public": false,
                    "files": [
                        JBGistPayloadValidator.jsonFilename: ["content": jsonStr],
                        JBGistPayloadValidator.htmlFilename: ["content": htmlText]
                    ]
                ]
                let bgSerMs = Int(((ProcessInfo.processInfo.systemUptime - serT0) * 1000.0).rounded())

                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    let commitT0 = ProcessInfo.processInfo.systemUptime
                    let decision = self.syncCommitGuard.evaluateCommit(
                        snapshotRevision: snapshotRev,
                        storeChanged: false,
                        shouldWriteBase: true,
                        remoteUnchanged: false
                    )
                    switch decision {
                    case .discardAndRetry(let retryCount):
                        let mainCommitMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                        let totalMainMs = snapMs + mainCommitMs
                        JBLog("SYNC", "merge_discarded_stale_revision mode=gist snapRev=\(snapshotRev) curRev=\(self.localMutationRevision) retry=\(retryCount)")
                        BookmarkSyncEngine.logBookmarkProbe(
                            mode: "gist",
                            nodes: self.store.nodes.count,
                            bgMergeMs: 0,
                            bgSerMs: bgSerMs,
                            mainApplyMs: mainCommitMs,
                            writeMs: 0,
                            totalMainMs: totalMainMs,
                            unchanged: false,
                            skippedStoreWrite: true,
                            skippedBaseWrite: true,
                            revConflict: true
                        )
                        done(.revisionConflictRetry(retryCount: retryCount))
                        return
                    case .discardAndDefer(let retryCount):
                        let mainCommitMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                        let totalMainMs = snapMs + mainCommitMs
                        JBLog("SYNC", "merge_discarded_stale_revision mode=gist snapRev=\(snapshotRev) curRev=\(self.localMutationRevision) retry=\(retryCount) deferred=true")
                        BookmarkSyncEngine.logBookmarkProbe(
                            mode: "gist",
                            nodes: self.store.nodes.count,
                            bgMergeMs: 0,
                            bgSerMs: bgSerMs,
                            mainApplyMs: mainCommitMs,
                            writeMs: 0,
                            totalMainMs: totalMainMs,
                            unchanged: false,
                            skippedStoreWrite: true,
                            skippedBaseWrite: true,
                            revConflict: true
                        )
                        done(.revisionConflictDefer(retryCount: retryCount))
                        return
                    case .commit:
                        let mainCommitMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                        let totalMainMs = snapMs + mainCommitMs
                        BookmarkSyncEngine.logBookmarkProbe(
                            mode: "gist",
                            nodes: self.store.nodes.count,
                            bgMergeMs: 0,
                            bgSerMs: bgSerMs,
                            mainApplyMs: mainCommitMs,
                            writeMs: 0,
                            totalMainMs: totalMainMs,
                            unchanged: false,
                            skippedStoreWrite: true,
                            skippedBaseWrite: false,
                            revConflict: false
                        )
                    }

                    let req = self.makeGitHubRequest(url: url, method: "POST", token: syncToken, jsonBody: payload)
                    self.session.dataTask(with: req) { [weak self] data, resp, err in
                        if let err = err {
                            let msg = BookmarkSyncEngine.redactSecrets(err.localizedDescription, token: syncToken)
                            done(.failed(NSError(domain: "JetBrowser.Sync", code: (err as NSError).code, userInfo: [NSLocalizedDescriptionKey: msg])))
                            return
                        }
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        guard (200...299).contains(code),
                              let data = data,
                              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                              let createdId = obj["id"] as? String, !createdId.isEmpty else {
                            let rawBody = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                            let body = BookmarkSyncEngine.redactSecrets(String(rawBody.prefix(120)), token: syncToken)
                            done(.failed(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "创建私有 Gist 失败 (HTTP \(code)) \(body)"])))
                            return
                        }
                        guard let self = self else { return }
                        self.syncWorkerQueue.async { [weak self] in
                            let fp = "gist:\(createdId)"
                            let pushedBase = BookmarkSyncBase.make(from: snapshotStore.nodes, targetFingerprint: fp, syncedAt: now)
                            _ = BookmarkSyncEngine.saveSyncBase(pushedBase, toPath: basePath)
                            DispatchQueue.main.async { [weak self] in
                                if let self = self {
                                    self.syncSettings.gistId = createdId
                                    self.saveSettingsIfSafe()
                                    if self.localMutationRevision == snapshotRev && self.store.lastHTMLDigest != htmlDigest {
                                        self.store.lastHTMLDigest = htmlDigest
                                        if let encoded = encodedStoreData {
                                            _ = self.saveEncodedStoreDataToDisk(encoded)
                                        } else {
                                            _ = self.saveStoreToDisk()
                                        }
                                    }
                                }
                                done(.completed("已自动创建私有 Gist (\(createdId.prefix(8))…) · 同步 \(totalSnapshot) 条书签"))
                            }
                        }
                    }.resume()
                }
            }
            return
        }

        // Existing Gist: pull -> validate -> background merge/serialize -> main atomic commit -> optional PATCH
        guard let getURL = URL(string: "https://api.github.com/gists/\(gistId)") else {
            done(.failed(NSError(domain: "JetBrowser.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Gist ID 格式无效"])))
            return
        }
        let targetFP = BookmarkSyncEngine.targetFingerprint(for: settings)
        let getReq = makeGitHubRequest(url: getURL, method: "GET", token: syncToken)
        session.dataTask(with: getReq) { [weak self] data, resp, err in
            if let err = err {
                let msg = BookmarkSyncEngine.redactSecrets(err.localizedDescription, token: syncToken)
                done(.failed(NSError(domain: "JetBrowser.Sync", code: (err as NSError).code, userInfo: [NSLocalizedDescriptionKey: msg])))
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code),
                  let data = data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let files = obj["files"] as? [String: Any] else {
                done(.failed(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "读取 Gist 失败 (HTTP \(code))"])))
                return
            }

            // Fail-closed immediately if any Gist file is truncated or missing content
            if case .failure(let payloadErr) = JBGistPayloadValidator.extractAndValidate(files: files) {
                done(.failed(payloadErr))
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let snapT0 = ProcessInfo.processInfo.systemUptime
                let snapshotStore = self.store
                let snapshotRev = self.syncCommitGuard.captureSnapshotRevision()
                let snapMs = Int(((ProcessInfo.processInfo.systemUptime - snapT0) * 1000.0).rounded())
                let now = Date().timeIntervalSince1970

                self.syncWorkerQueue.async { [weak self] in
                    let activeBase = BookmarkSyncEngine.loadSyncBase(fromPath: basePath, expectedFingerprint: targetFP)
                    let planResult = JBBookmarkSyncPlanner.computeGistPlan(
                        localStore: snapshotStore,
                        activeBase: activeBase,
                        files: files,
                        targetFingerprint: targetFP,
                        now: now,
                        sha256: BookmarkSyncEngine.sha256Hex
                    )
                    switch planResult {
                    case .failure(let planErr):
                        done(.failed(planErr))
                        return
                    case .success(let plan):
                        DispatchQueue.main.async { [weak self] in
                            guard let self = self else { return }
                            let commitT0 = ProcessInfo.processInfo.systemUptime
                            let decision = self.syncCommitGuard.evaluateCommit(
                                snapshotRevision: snapshotRev,
                                storeChanged: plan.storeChanged,
                                shouldWriteBase: plan.shouldWriteSyncBase,
                                remoteUnchanged: plan.remoteUnchanged
                            )
                            switch decision {
                            case .discardAndRetry(let retryCount):
                                let mainCommitTotalMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                                let totalMainMs = snapMs + mainCommitTotalMs
                                JBLog("SYNC", "merge_discarded_stale_revision mode=gist snapRev=\(snapshotRev) curRev=\(self.localMutationRevision) retry=\(retryCount)")
                                BookmarkSyncEngine.logBookmarkProbe(
                                    mode: "gist",
                                    nodes: self.store.nodes.count,
                                    bgMergeMs: plan.bgMergeMs,
                                    bgSerMs: plan.bgSerializeMs,
                                    mainApplyMs: mainCommitTotalMs,
                                    writeMs: 0,
                                    totalMainMs: totalMainMs,
                                    unchanged: false,
                                    skippedStoreWrite: true,
                                    skippedBaseWrite: true,
                                    revConflict: true
                                )
                                done(.revisionConflictRetry(retryCount: retryCount))
                                return
                            case .discardAndDefer(let retryCount):
                                let mainCommitTotalMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                                let totalMainMs = snapMs + mainCommitTotalMs
                                JBLog("SYNC", "merge_discarded_stale_revision mode=gist snapRev=\(snapshotRev) curRev=\(self.localMutationRevision) retry=\(retryCount) deferred=true")
                                BookmarkSyncEngine.logBookmarkProbe(
                                    mode: "gist",
                                    nodes: self.store.nodes.count,
                                    bgMergeMs: plan.bgMergeMs,
                                    bgSerMs: plan.bgSerializeMs,
                                    mainApplyMs: mainCommitTotalMs,
                                    writeMs: 0,
                                    totalMainMs: totalMainMs,
                                    unchanged: false,
                                    skippedStoreWrite: true,
                                    skippedBaseWrite: true,
                                    revConflict: true
                                )
                                done(.revisionConflictDefer(retryCount: retryCount))
                                return
                            case .commit(let applyStore, let writeBase, let pushRemote):
                                var writeMs = 0
                                if applyStore {
                                    self.store = plan.mergedStore
                                    writeMs = self.notifyBookmarksChanged(
                                        triggerAutoSync: false,
                                        isLocalMutation: false,
                                        prebuiltIndex: plan.prebuiltReadIndex,
                                        preEncodedStoreData: plan.encodedStoreData,
                                        skipDiskWrite: false
                                    )
                                }
                                if plan.ranHTMLThreeWay, let mergeRes = plan.htmlMergeRes {
                                    let logLine = BookmarkSyncEngine.redactSecrets(
                                        "mode=gist_html hasBase=\(plan.hasBase) kept=\(mergeRes.keptCount) added=\(mergeRes.addedCount) deleted=\(mergeRes.deletedCount) conflicts=\(mergeRes.conflictCount)",
                                        token: syncToken
                                    )
                                    JBLog("SYNC", logLine)
                                }
                                let mainCommitTotalMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                                let mainApplyMs = max(0, mainCommitTotalMs - writeMs)
                                let totalMainMs = snapMs + mainCommitTotalMs
                                let unchanged = (!plan.storeChanged && plan.remoteUnchanged)
                                BookmarkSyncEngine.logBookmarkProbe(
                                    mode: "gist",
                                    nodes: self.store.nodes.count,
                                    bgMergeMs: plan.bgMergeMs,
                                    bgSerMs: plan.bgSerializeMs,
                                    mainApplyMs: mainApplyMs,
                                    writeMs: writeMs,
                                    totalMainMs: totalMainMs,
                                    unchanged: unchanged,
                                    skippedStoreWrite: !applyStore,
                                    skippedBaseWrite: !writeBase,
                                    revConflict: false
                                )

                                if !pushRemote {
                                    let summary = "Gist 已最新 · 共 \(plan.totalBookmarkCount) 条书签"
                                    if writeBase {
                                        self.syncWorkerQueue.async {
                                            _ = BookmarkSyncEngine.saveSyncBase(plan.pushedBase, toPath: basePath)
                                            done(.completed(summary))
                                        }
                                    } else {
                                        done(.completed(summary))
                                    }
                                    return
                                }

                                let patchPayload: [String: Any] = [
                                    "files": [
                                        JBGistPayloadValidator.jsonFilename: ["content": plan.newJSON],
                                        JBGistPayloadValidator.htmlFilename: ["content": plan.newHTML]
                                    ]
                                ]
                                let patchReq = self.makeGitHubRequest(url: getURL, method: "PATCH", token: syncToken, jsonBody: patchPayload)
                                self.session.dataTask(with: patchReq) { [weak self] pData, pResp, pErr in
                                    if let pErr = pErr {
                                        let msg = BookmarkSyncEngine.redactSecrets(pErr.localizedDescription, token: syncToken)
                                        done(.failed(NSError(domain: "JetBrowser.Sync", code: (pErr as NSError).code, userInfo: [NSLocalizedDescriptionKey: msg])))
                                        return
                                    }
                                    let pCode = (pResp as? HTTPURLResponse)?.statusCode ?? 0
                                    guard (200...299).contains(pCode) else {
                                        let rawMsg = pData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                                        let msg = BookmarkSyncEngine.redactSecrets(String(rawMsg.prefix(100)), token: syncToken)
                                        done(.failed(NSError(domain: "JetBrowser.Sync", code: pCode, userInfo: [NSLocalizedDescriptionKey: "推送 Gist 失败 (HTTP \(pCode)) \(msg)"])))
                                        return
                                    }
                                    let summary = "Gist 双向同步完成 · 共 \(plan.totalBookmarkCount) 条书签（更新 \(plan.delta) 项）"
                                    if writeBase {
                                        guard let self = self else { return }
                                        self.syncWorkerQueue.async {
                                            _ = BookmarkSyncEngine.saveSyncBase(plan.pushedBase, toPath: basePath)
                                            done(.completed(summary))
                                        }
                                    } else {
                                        done(.completed(summary))
                                    }
                                }.resume()
                            }
                        }
                    }
                }
            }
        }.resume()
    }

    private func performRepoSync(settings: GitHubSyncSettings, done: @escaping (JBSyncRoundOutcome) -> Void) {
        let syncToken = settings.token
        let repo = settings.repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = settings.branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "main"
            : settings.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPath = settings.filePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedPath = cleanPath
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? branch
        let targetFP = BookmarkSyncEngine.targetFingerprint(for: settings)
        let basePath = self.syncBasePath

        guard let getURL = URL(string: "https://api.github.com/repos/\(repo)/contents/\(encodedPath)?ref=\(encodedBranch)"),
              let putURL = URL(string: "https://api.github.com/repos/\(repo)/contents/\(encodedPath)") else {
            done(.failed(NSError(domain: "JetBrowser.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "仓库名或文件路径格式无效"])))
            return
        }

        let getReq = makeGitHubRequest(url: getURL, method: "GET", token: syncToken)
        session.dataTask(with: getReq) { [weak self] data, resp, err in
            if let err = err {
                let msg = BookmarkSyncEngine.redactSecrets(err.localizedDescription, token: syncToken)
                done(.failed(NSError(domain: "JetBrowser.Sync", code: (err as NSError).code, userInfo: [NSLocalizedDescriptionKey: msg])))
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            var existingSHA: String?
            var remoteText: String?

            if (200...299).contains(code) {
                guard let data = data,
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    done(.failed(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "读取仓库书签文件响应异常（非合法文件对象，已中止以防误覆写）"])))
                    return
                }
                if JBGistPayloadValidator.isTruncatedFlag(obj["truncated"]) {
                    done(.failed(NSError(
                        domain: "JetBrowser.Sync",
                        code: 422,
                        userInfo: [NSLocalizedDescriptionKey: "远端仓库书签文件 \(cleanPath) 已被 GitHub 截断（truncated=true），已中止同步以防误覆写"]
                    )))
                    return
                }
                existingSHA = obj["sha"] as? String
                if let b64 = obj["content"] as? String,
                   let decodedData = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                   let decodedText = String(data: decodedData, encoding: .utf8) {
                    remoteText = decodedText
                } else {
                    done(.failed(NSError(domain: "JetBrowser.Sync", code: 422, userInfo: [NSLocalizedDescriptionKey: "远端书签文件内容无法解码（可能超过 1MB、路径为目录或非 UTF-8，已中止以防误覆写）"])))
                    return
                }
            } else if code != 404 {
                done(.failed(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "读取仓库书签文件失败 (HTTP \(code))"])))
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let snapT0 = ProcessInfo.processInfo.systemUptime
                let snapshotStore = self.store
                let snapshotRev = self.syncCommitGuard.captureSnapshotRevision()
                let snapMs = Int(((ProcessInfo.processInfo.systemUptime - snapT0) * 1000.0).rounded())
                let now = Date().timeIntervalSince1970
                let isRemoteUninitialized = (code == 404) || (remoteText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

                self.syncWorkerQueue.async { [weak self] in
                    let activeBase: BookmarkSyncBase? = isRemoteUninitialized
                        ? nil
                        : BookmarkSyncEngine.loadSyncBase(fromPath: basePath, expectedFingerprint: targetFP)
                    let planResult = JBBookmarkSyncPlanner.computeRepoPlan(
                        localStore: snapshotStore,
                        activeBase: activeBase,
                        httpCode: code,
                        existingSHA: existingSHA,
                        remoteText: remoteText,
                        cleanPath: cleanPath,
                        targetFingerprint: targetFP,
                        now: now
                    )
                    switch planResult {
                    case .failure(let planErr):
                        done(.failed(planErr))
                        return
                    case .success(let plan):
                        DispatchQueue.main.async { [weak self] in
                            guard let self = self else { return }
                            let commitT0 = ProcessInfo.processInfo.systemUptime
                            let decision = self.syncCommitGuard.evaluateCommit(
                                snapshotRevision: snapshotRev,
                                storeChanged: plan.storeChanged,
                                shouldWriteBase: plan.shouldWriteSyncBase,
                                remoteUnchanged: plan.remoteUnchanged
                            )
                            switch decision {
                            case .discardAndRetry(let retryCount):
                                let mainCommitTotalMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                                let totalMainMs = snapMs + mainCommitTotalMs
                                JBLog("SYNC", "merge_discarded_stale_revision mode=repo snapRev=\(snapshotRev) curRev=\(self.localMutationRevision) retry=\(retryCount)")
                                BookmarkSyncEngine.logBookmarkProbe(
                                    mode: "repo",
                                    nodes: self.store.nodes.count,
                                    bgMergeMs: plan.bgMergeMs,
                                    bgSerMs: plan.bgSerializeMs,
                                    mainApplyMs: mainCommitTotalMs,
                                    writeMs: 0,
                                    totalMainMs: totalMainMs,
                                    unchanged: false,
                                    skippedStoreWrite: true,
                                    skippedBaseWrite: true,
                                    revConflict: true
                                )
                                done(.revisionConflictRetry(retryCount: retryCount))
                                return
                            case .discardAndDefer(let retryCount):
                                let mainCommitTotalMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                                let totalMainMs = snapMs + mainCommitTotalMs
                                JBLog("SYNC", "merge_discarded_stale_revision mode=repo snapRev=\(snapshotRev) curRev=\(self.localMutationRevision) retry=\(retryCount) deferred=true")
                                BookmarkSyncEngine.logBookmarkProbe(
                                    mode: "repo",
                                    nodes: self.store.nodes.count,
                                    bgMergeMs: plan.bgMergeMs,
                                    bgSerMs: plan.bgSerializeMs,
                                    mainApplyMs: mainCommitTotalMs,
                                    writeMs: 0,
                                    totalMainMs: totalMainMs,
                                    unchanged: false,
                                    skippedStoreWrite: true,
                                    skippedBaseWrite: true,
                                    revConflict: true
                                )
                                done(.revisionConflictDefer(retryCount: retryCount))
                                return
                            case .commit(let applyStore, let writeBase, let pushRemote):
                                var writeMs = 0
                                if applyStore {
                                    self.store = plan.mergedStore
                                    writeMs = self.notifyBookmarksChanged(
                                        triggerAutoSync: false,
                                        isLocalMutation: false,
                                        prebuiltIndex: plan.prebuiltReadIndex,
                                        preEncodedStoreData: plan.encodedStoreData,
                                        skipDiskWrite: false
                                    )
                                }
                                let logLine = BookmarkSyncEngine.redactSecrets(
                                    "mode=repo hasBase=\(plan.hasBase) kept=\(plan.keptCount) added=\(plan.addedCount) deleted=\(plan.deletedCount) conflicts=\(plan.conflictCount)",
                                    token: syncToken
                                )
                                JBLog("SYNC", logLine)
                                let mainCommitTotalMs = Int(((ProcessInfo.processInfo.systemUptime - commitT0) * 1000.0).rounded())
                                let mainApplyMs = max(0, mainCommitTotalMs - writeMs)
                                let totalMainMs = snapMs + mainCommitTotalMs
                                let unchanged = (!plan.storeChanged && plan.remoteUnchanged)
                                BookmarkSyncEngine.logBookmarkProbe(
                                    mode: "repo",
                                    nodes: self.store.nodes.count,
                                    bgMergeMs: plan.bgMergeMs,
                                    bgSerMs: plan.bgSerializeMs,
                                    mainApplyMs: mainApplyMs,
                                    writeMs: writeMs,
                                    totalMainMs: totalMainMs,
                                    unchanged: unchanged,
                                    skippedStoreWrite: !applyStore,
                                    skippedBaseWrite: !writeBase,
                                    revConflict: false
                                )

                                if !pushRemote {
                                    let summary = "仓库已最新 (\(repo)) · 共 \(plan.totalBookmarkCount) 条书签"
                                    if writeBase {
                                        self.syncWorkerQueue.async {
                                            _ = BookmarkSyncEngine.saveSyncBase(plan.pushedBase, toPath: basePath)
                                            done(.completed(summary))
                                        }
                                    } else {
                                        done(.completed(summary))
                                    }
                                    return
                                }

                                let outB64 = plan.outBase64 ?? Data(plan.serializedOut.utf8).base64EncodedString()
                                var putBody: [String: Any] = [
                                    "message": "chore(bookmarks): sync from JetBrowser",
                                    "content": outB64,
                                    "branch": branch
                                ]
                                if let sha = existingSHA {
                                    putBody["sha"] = sha
                                }
                                let putReq = self.makeGitHubRequest(url: putURL, method: "PUT", token: syncToken, jsonBody: putBody)
                                self.session.dataTask(with: putReq) { [weak self] pData, pResp, pErr in
                                    if let pErr = pErr {
                                        let msg = BookmarkSyncEngine.redactSecrets(pErr.localizedDescription, token: syncToken)
                                        done(.failed(NSError(domain: "JetBrowser.Sync", code: (pErr as NSError).code, userInfo: [NSLocalizedDescriptionKey: msg])))
                                        return
                                    }
                                    let pCode = (pResp as? HTTPURLResponse)?.statusCode ?? 0
                                    guard (200...299).contains(pCode) else {
                                        let rawMsg = pData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                                        let msg = BookmarkSyncEngine.redactSecrets(String(rawMsg.prefix(100)), token: syncToken)
                                        done(.failed(NSError(domain: "JetBrowser.Sync", code: pCode, userInfo: [NSLocalizedDescriptionKey: "写入仓库书签失败 (HTTP \(pCode)) \(msg)"])))
                                        return
                                    }
                                    let summary = "仓库双向同步成功 (\(cleanPath)) · 共 \(plan.totalBookmarkCount) 条（合并 \(plan.delta) 项）"
                                    if writeBase {
                                        guard let self = self else { return }
                                        self.syncWorkerQueue.async {
                                            _ = BookmarkSyncEngine.saveSyncBase(plan.pushedBase, toPath: basePath)
                                            done(.completed(summary))
                                        }
                                    } else {
                                        done(.completed(summary))
                                    }
                                }.resume()
                            }
                        }
                    }
                }
            }
        }.resume()
    }

    private static func logBookmarkProbe(
        mode: String,
        nodes: Int,
        bgMergeMs: Int,
        bgSerMs: Int,
        mainApplyMs: Int,
        writeMs: Int,
        totalMainMs: Int,
        unchanged: Bool,
        skippedStoreWrite: Bool,
        skippedBaseWrite: Bool,
        revConflict: Bool
    ) {
        let msg = "mode=\(mode) nodes=\(nodes) bgMergeMs=\(bgMergeMs) bgSerMs=\(bgSerMs) mainApplyMs=\(mainApplyMs) writeMs=\(writeMs) totalMainMs=\(totalMainMs) unchanged=\(unchanged) skippedStoreWrite=\(skippedStoreWrite) skippedBaseWrite=\(skippedBaseWrite) revConflict=\(revConflict)"
        if JBProbeLogPolicy.shouldLogBookmarkProbeAtStandard(
            revConflict: revConflict,
            totalMainMs: totalMainMs,
            bgMergeMs: bgMergeMs,
            bgSerMs: bgSerMs
        ) {
            JBLog("PROBE-BM", msg)
        } else {
            JBLogVerbose("PROBE-BM", msg)
        }
    }
}
