import CommonCrypto
import Foundation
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
}

struct BookmarkTombstone: Codable, Equatable {
    var id: String
    var canonicalKey: String
    var deletedAt: TimeInterval
}

struct BookmarkStoreData: Codable {
    var schemaVersion: Int = 1
    var nodes: [BookmarkNode] = []
    var tombstones: [BookmarkTombstone] = []
    var lastHTMLDigest: String = ""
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

    static var filePathOnDisk: String {
        (JBStoragePaths.effectiveDir() as NSString).appendingPathComponent("github_sync.json")
    }

    static func load() -> GitHubSyncSettings {
        let path = filePathOnDisk
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let decoded = try? JSONDecoder().decode(GitHubSyncSettings.self, from: data) {
            return decoded
        }
        return GitHubSyncSettings()
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        let url = URL(fileURLWithPath: GitHubSyncSettings.filePathOnDisk)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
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

// MARK: - XBEL 1.0 XML Codec (Floccus Desktop Default Format)

private final class XBELParserDelegate: NSObject, XMLParserDelegate {
    var parsedNodes: [BookmarkNode] = []

    private struct FolderFrame {
        let id: String?
        var titleAssigned: Bool
        var childCount: Int
    }

    private var folderStack: [FolderFrame] = [FolderFrame(id: nil, titleAssigned: true, childCount: 0)]
    private var currentBookmarkIndex: Int?
    private var inTitleElement: Bool = false
    private var titleBuffer: String = ""

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private func parseTimestamp(_ raw: String?) -> TimeInterval? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let num = TimeInterval(raw), num > 946_684_800 { return num }
        if let date = XBELParserDelegate.isoFormatter.date(from: raw) {
            return date.timeIntervalSince1970
        }
        return nil
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        if lower == "folder" {
            let parent = folderStack.last?.id
            let sortIdx = folderStack[folderStack.count - 1].childCount
            folderStack[folderStack.count - 1].childCount += 1

            let rawId = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let nodeId = rawId.isEmpty ? UUID().uuidString : "xbel-f-\(rawId)"
            let now = Date().timeIntervalSince1970
            let added = parseTimestamp(attributeDict["added"]) ?? now
            let modified = parseTimestamp(attributeDict["modified"]) ?? added

            let folder = BookmarkNode(
                id: nodeId,
                parentId: parent,
                kind: .folder,
                title: "未命名文件夹",
                sortIndex: sortIdx,
                createdAt: added,
                updatedAt: modified
            )
            parsedNodes.append(folder)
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
            let nodeId = rawId.isEmpty ? UUID().uuidString : "xbel-b-\(rawId)"
            let now = Date().timeIntervalSince1970
            let added = parseTimestamp(attributeDict["added"]) ?? now
            let modified = parseTimestamp(attributeDict["modified"]) ?? added

            let bm = BookmarkNode(
                id: nodeId,
                parentId: parent,
                kind: .bookmark,
                title: JBURLHelper.displayDomain(href),
                urlString: href,
                sortIndex: sortIdx,
                isFavorite: (parent == nil && sortIdx < 8),
                createdAt: added,
                updatedAt: modified
            )
            parsedNodes.append(bm)
            currentBookmarkIndex = parsedNodes.count - 1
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
            if let bmIdx = currentBookmarkIndex, bmIdx < parsedNodes.count {
                if !clean.isEmpty {
                    parsedNodes[bmIdx].title = clean
                }
            } else if folderStack.count > 1 && !folderStack[folderStack.count - 1].titleAssigned {
                folderStack[folderStack.count - 1].titleAssigned = true
                let fid = folderStack[folderStack.count - 1].id
                if let fIdx = parsedNodes.lastIndex(where: { $0.id == fid }), !clean.isEmpty {
                    parsedNodes[fIdx].title = clean
                }
            }
        } else if lower == "bookmark" {
            currentBookmarkIndex = nil
        } else if lower == "folder" {
            if folderStack.count > 1 {
                folderStack.removeLast()
            }
        }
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
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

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
            for child in children {
                let rawId = child.id
                    .replacingOccurrences(of: "xbel-f-", with: "")
                    .replacingOccurrences(of: "xbel-b-", with: "")
                let addedStr = iso.string(from: Date(timeIntervalSince1970: child.createdAt))
                let modStr = iso.string(from: Date(timeIntervalSince1970: child.updatedAt))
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

    static func parseXBEL(_ xmlText: String) -> [BookmarkNode] {
        guard let data = xmlText.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        let delegate = XBELParserDelegate()
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.parsedNodes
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

    static func parseNetscapeHTML(_ html: String) -> [BookmarkNode] {
        var nodes: [BookmarkNode] = []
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

                let now = Date().timeIntervalSince1970
                let addTs = TimeInterval(attrs["ADD_DATE"] ?? "") ?? now
                let modTs = TimeInterval(attrs["LAST_MODIFIED"] ?? "") ?? addTs
                let fid = UUID().uuidString

                nodes.append(BookmarkNode(
                    id: fid,
                    parentId: parent,
                    kind: .folder,
                    title: title.isEmpty ? "未命名文件夹" : title,
                    sortIndex: sIdx,
                    createdAt: addTs,
                    updatedAt: modTs
                ))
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

                let now = Date().timeIntervalSince1970
                let addTs = TimeInterval(attrs["ADD_DATE"] ?? "") ?? now
                let modTs = TimeInterval(attrs["LAST_MODIFIED"] ?? "") ?? addTs
                let isFav = (attrs["JB_FAV"] == "1") || (parent == nil && sIdx < 8)

                nodes.append(BookmarkNode(
                    parentId: parent,
                    kind: .bookmark,
                    title: title.isEmpty ? JBURLHelper.displayDomain(href) : title,
                    urlString: href,
                    sortIndex: sIdx,
                    isFavorite: isFav,
                    createdAt: addTs,
                    updatedAt: modTs
                ))
            }
        }
        return nodes
    }
}

// MARK: - BookmarkSyncEngine (Local Tree + Tombstone Merge + GitHub Gist/Repo + Safari SQLite Import)

final class BookmarkSyncEngine {
    static let shared = BookmarkSyncEngine()

    private(set) var store: BookmarkStoreData
    private(set) var syncSettings: GitHubSyncSettings
    private(set) var isSyncing: Bool = false

    private var debounceWorkItem: DispatchWorkItem?
    private var pendingSyncCompletions: [(Result<String, Error>) -> Void] = []
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 35
        return URLSession(configuration: cfg)
    }()

    private static func sha256Hex(_ text: String) -> String {
        let data = Data(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { rawBuf in
            _ = CC_SHA256(rawBuf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private init() {
        self.syncSettings = GitHubSyncSettings.load()
        let path = JBStoragePaths.bookmarksPath
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let decoded = try? JSONDecoder().decode(BookmarkStoreData.self, from: data) {
            self.store = decoded
        } else {
            self.store = BookmarkSyncEngine.makeStarterStore()
            saveStoreToDisk()
        }
        pruneOldTombstones()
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

    private func saveStoreToDisk() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(store) else { return }
        try? data.write(to: URL(fileURLWithPath: JBStoragePaths.bookmarksPath), options: .atomic)
    }

    private func notifyBookmarksChanged(triggerAutoSync: Bool) {
        saveStoreToDisk()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .jbBookmarksDidChange, object: nil)
        }
        if triggerAutoSync {
            scheduleDebouncedSync()
        }
    }

    private func notifySyncStatusChanged() {
        syncSettings.save()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .jbBookmarkSyncStatusDidChange, object: nil)
        }
    }

    private func pruneOldTombstones() {
        let cutoff = Date().timeIntervalSince1970 - (90.0 * 86400.0)
        store.tombstones.removeAll { $0.deletedAt < cutoff }
    }

    // MARK: - Canonical Keys for Conflict-Free Multi-Device Merge

    private static func buildFolderPathMap(nodes: [BookmarkNode]) -> [String: String] {
        let byId = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var memo: [String: String] = [:]
        func resolve(_ id: String, depth: Int) -> String {
            if let hit = memo[id] { return hit }
            guard depth < 16, let node = byId[id] else { return "" }
            let cleanTitle = node.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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

    private static func canonicalKey(for node: BookmarkNode, folderPaths: [String: String]) -> String {
        let pPath = node.parentId.flatMap { folderPaths[$0] } ?? ""
        if node.kind == .folder {
            let own = pPath.isEmpty ? node.title.lowercased() : "\(pPath)/\(node.title.lowercased())"
            return "F:\(own)"
        }
        let normURL = node.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return "B:\(pPath)|\(normURL)"
    }

    // MARK: - Query & CRUD Operations

    var favorites: [BookmarkNode] {
        store.nodes
            .filter { $0.kind == .bookmark && $0.isFavorite && !$0.urlString.isEmpty }
            .sorted {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                return $0.updatedAt > $1.updatedAt
            }
    }

    var allBookmarks: [BookmarkNode] {
        store.nodes
            .filter { $0.kind == .bookmark && !$0.urlString.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var allFolders: [BookmarkNode] {
        store.nodes
            .filter { $0.kind == .folder }
            .sorted { $0.sortIndex < $1.sortIndex }
    }

    func children(of parentId: String?) -> [BookmarkNode] {
        store.nodes
            .filter { $0.parentId == parentId }
            .sorted {
                if $0.kind != $1.kind {
                    return $0.kind == .folder
                }
                if $0.sortIndex != $1.sortIndex {
                    return $0.sortIndex < $1.sortIndex
                }
                return $0.createdAt < $1.createdAt
            }
    }

    func findBookmark(byURL urlString: String?) -> BookmarkNode? {
        let clean = JBURLHelper.sanitizePersistedURL(urlString)
        guard !clean.isEmpty else { return nil }
        let norm = clean.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return store.nodes.first {
            $0.kind == .bookmark &&
            $0.urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() == norm
        }
    }

    func search(_ query: String, limit: Int = 8) -> [BookmarkNode] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(allBookmarks.prefix(limit)) }
        return Array(
            allBookmarks.filter {
                $0.title.lowercased().contains(q) || $0.urlString.lowercased().contains(q)
            }.prefix(limit)
        )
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

    func updateNode(id: String, title: String, urlString: String?, isFavorite: Bool?, parentId: String?? = nil) {
        guard let idx = store.nodes.firstIndex(where: { $0.id == id }) else { return }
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
            store.nodes[idx].parentId = pWrap
        }
        store.nodes[idx].updatedAt = Date().timeIntervalSince1970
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
        self.syncSettings = updated
        notifySyncStatusChanged()
    }

    // MARK: - Incremental Timestamp + Tombstone Two-Way Merge

    @discardableResult
    func mergeRemoteData(nodes remoteNodes: [BookmarkNode], remoteTombstones: [BookmarkTombstone]) -> Int {
        // 1. Merge Tombstone tables (keep latest deletedAt per key/id)
        var tombByKey: [String: BookmarkTombstone] = [:]
        for t in (store.tombstones + remoteTombstones) {
            if let cur = tombByKey[t.canonicalKey] {
                if t.deletedAt > cur.deletedAt { tombByKey[t.canonicalKey] = t }
            } else {
                tombByKey[t.canonicalKey] = t
            }
        }

        let localFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: store.nodes)
        let remoteFolderPaths = BookmarkSyncEngine.buildFolderPathMap(nodes: remoteNodes)

        // Map canonical folder path -> unified local folder ID so cross-format (.xbel/.html) folders align
        var folderKeyToId: [String: String] = [:]
        var mergedFoldersByKey: [String: BookmarkNode] = [:]

        for f in store.nodes where f.kind == .folder {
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

        // Re-link folder parentIds using canonical folder path hierarchy
        var finalNodes: [BookmarkNode] = []
        for (fKey, var fNode) in mergedFoldersByKey {
            let rawPath = String(fKey.dropFirst(2)) // strip "F:"
            if let slashIdx = rawPath.lastIndex(of: "/") {
                let parentPath = "F:" + String(rawPath[..<slashIdx])
                fNode.parentId = folderKeyToId[parentPath]
            } else {
                fNode.parentId = nil
            }
            tombByKey.removeValue(forKey: fKey)
            finalNodes.append(fNode)
        }

        // Merge Bookmarks by canonical (folderPath + normalizedURL) or id
        var mergedBookmarksByKey: [String: BookmarkNode] = [:]
        for lb in store.nodes where lb.kind == .bookmark {
            let key = BookmarkSyncEngine.canonicalKey(for: lb, folderPaths: localFolderPaths)
            if let tomb = tombByKey[key], tomb.deletedAt >= lb.updatedAt { continue }
            if let tombById = tombByKey.values.first(where: { $0.id == lb.id }), tombById.deletedAt >= lb.updatedAt {
                continue
            }
            mergedBookmarksByKey[key] = lb
        }

        for rb in remoteNodes where rb.kind == .bookmark && !rb.urlString.isEmpty {
            let key = BookmarkSyncEngine.canonicalKey(for: rb, folderPaths: remoteFolderPaths)
            if let tomb = tombByKey[key], tomb.deletedAt >= rb.updatedAt { continue }
            if let tombById = tombByKey.values.first(where: { $0.id == rb.id }), tombById.deletedAt >= rb.updatedAt {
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

        finalNodes.append(contentsOf: mergedBookmarksByKey.values)
        store.nodes = finalNodes
        store.tombstones = Array(tombByKey.values)
        pruneOldTombstones()
        notifyBookmarksChanged(triggerAutoSync: false)
        return addedOrUpdated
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
            _ = mergeRemoteData(nodes: res.nodes, remoteTombstones: [])
            scheduleDebouncedSync()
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
            DispatchQueue.main.async {
                switch loadRes {
                case .success(let res):
                    _ = self.mergeRemoteData(nodes: res.nodes, remoteTombstones: [])
                    self.scheduleDebouncedSync()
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
            _ = mergeRemoteData(nodes: decoded.nodes, remoteTombstones: decoded.tombstones)
            scheduleDebouncedSync()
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
        _ = mergeRemoteData(nodes: parsed, remoteTombstones: [])
        scheduleDebouncedSync()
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

    func triggerLaunchSilentSyncIfNeeded() {
        guard syncSettings.enabled, syncSettings.autoSyncEnabled, syncSettings.isConfigured else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.syncNow(completion: nil)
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

    func syncNow(completion: ((Result<String, Error>) -> Void)?) {
        let startOnMain = { [self] in
            guard syncSettings.isConfigured else {
                let err = NSError(domain: "JetBrowser.Sync", code: 400, userInfo: [NSLocalizedDescriptionKey: "请先配置 GitHub Token 与同步目标"])
                completion?(.failure(err))
                return
            }
            if let completion = completion {
                pendingSyncCompletions.append(completion)
            }
            if isSyncing {
                return
            }
            isSyncing = true
            notifySyncStatusChanged()

            let currentSettings = syncSettings
            switch currentSettings.mode {
            case .gist:
                performGistSync(settings: currentSettings) { [weak self] result in
                    self?.finishSync(result: result)
                }
            case .repo:
                performRepoSync(settings: currentSettings) { [weak self] result in
                    self?.finishSync(result: result)
                }
            }
        }
        if Thread.isMainThread {
            startOnMain()
        } else {
            DispatchQueue.main.async(execute: startOnMain)
        }
    }

    private func finishSync(result: Result<String, Error>) {
        DispatchQueue.main.async {
            self.isSyncing = false
            switch result {
            case .success(let summary):
                self.syncSettings.lastSyncAt = Date().timeIntervalSince1970
                self.syncSettings.lastSyncSummary = summary
                JBLog("SYNC", summary)
            case .failure(let error):
                self.syncSettings.lastSyncSummary = "同步失败：\(error.localizedDescription)"
                JBLog("SYNC", "ERR \(error.localizedDescription)")
            }
            self.notifySyncStatusChanged()
            let callbacks = self.pendingSyncCompletions
            self.pendingSyncCompletions.removeAll()
            for cb in callbacks {
                cb(result)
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

    private func performGistSync(settings: GitHubSyncSettings, done: @escaping (Result<String, Error>) -> Void) {
        let gistId = settings.gistId.trimmingCharacters(in: .whitespacesAndNewlines)

        // First-time sync with empty Gist ID -> auto-create private Secret Gist
        if gistId.isEmpty {
            guard let url = URL(string: "https://api.github.com/gists") else {
                done(.failure(NSError(domain: "JetBrowser.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Gist API URL 无效"])))
                return
            }
            let htmlText = exportNetscapeHTML()
            store.lastHTMLDigest = BookmarkSyncEngine.sha256Hex(htmlText)
            saveStoreToDisk()
            let jsonStr = exportJSONData().flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

            let payload: [String: Any] = [
                "description": "JetBrowser Bookmarks Cloud Sync (Floccus Compatible)",
                "public": false,
                "files": [
                    "jetbrowser-bookmarks.json": ["content": jsonStr],
                    "bookmarks.html": ["content": htmlText]
                ]
            ]
            let req = makeGitHubRequest(url: url, method: "POST", token: settings.token, jsonBody: payload)
            session.dataTask(with: req) { [weak self] data, resp, err in
                if let err = err {
                    done(.failure(err))
                    return
                }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(code),
                      let data = data,
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let createdId = obj["id"] as? String, !createdId.isEmpty else {
                    let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    done(.failure(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "创建私有 Gist 失败 (HTTP \(code)) \(body.prefix(120))"])))
                    return
                }
                DispatchQueue.main.async {
                    if let self = self {
                        self.syncSettings.gistId = createdId
                        self.syncSettings.save()
                    }
                    let count = self?.allBookmarks.count ?? 0
                    done(.success("已自动创建私有 Gist (\(createdId.prefix(8))…) · 同步 \(count) 条书签"))
                }
            }.resume()
            return
        }

        // Existing Gist: pull -> incremental merge -> push updated JSON & HTML
        guard let getURL = URL(string: "https://api.github.com/gists/\(gistId)") else {
            done(.failure(NSError(domain: "JetBrowser.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Gist ID 格式无效"])))
            return
        }
        let getReq = makeGitHubRequest(url: getURL, method: "GET", token: settings.token)
        session.dataTask(with: getReq) { [weak self] data, resp, err in
            if let err = err {
                done(.failure(err))
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code),
                  let data = data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let files = obj["files"] as? [String: Any] else {
                done(.failure(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "读取 Gist 失败 (HTTP \(code))"])))
                return
            }

            let jsonContent = (files["jetbrowser-bookmarks.json"] as? [String: Any])?["content"] as? String
            let htmlContent = (files["bookmarks.html"] as? [String: Any])?["content"] as? String

            DispatchQueue.main.async {
                guard let self = self else { return }
                var delta = 0
                if let jc = jsonContent, let jData = jc.data(using: .utf8),
                   let remoteStore = try? JSONDecoder().decode(BookmarkStoreData.self, from: jData) {
                    delta += self.mergeRemoteData(nodes: remoteStore.nodes, remoteTombstones: remoteStore.tombstones)
                }
                if let hc = htmlContent, BookmarkSyncEngine.sha256Hex(hc) != self.store.lastHTMLDigest {
                    let htmlNodes = BookmarkFormatCodec.parseNetscapeHTML(hc)
                    delta += self.mergeRemoteData(nodes: htmlNodes, remoteTombstones: [])
                }

                let newHTML = self.exportNetscapeHTML()
                self.store.lastHTMLDigest = BookmarkSyncEngine.sha256Hex(newHTML)
                self.saveStoreToDisk()
                let newJSON = self.exportJSONData().flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let totalSnapshot = self.allBookmarks.count

                let patchPayload: [String: Any] = [
                    "files": [
                        "jetbrowser-bookmarks.json": ["content": newJSON],
                        "bookmarks.html": ["content": newHTML]
                    ]
                ]
                let patchReq = self.makeGitHubRequest(url: getURL, method: "PATCH", token: settings.token, jsonBody: patchPayload)
                self.session.dataTask(with: patchReq) { pData, pResp, pErr in
                    if let pErr = pErr {
                        done(.failure(pErr))
                        return
                    }
                    let pCode = (pResp as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200...299).contains(pCode) else {
                        let msg = pData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        done(.failure(NSError(domain: "JetBrowser.Sync", code: pCode, userInfo: [NSLocalizedDescriptionKey: "推送 Gist 失败 (HTTP \(pCode)) \(msg.prefix(100))"])))
                        return
                    }
                    done(.success("Gist 双向同步完成 · 共 \(totalSnapshot) 条书签（更新 \(delta) 项）"))
                }.resume()
            }
        }.resume()
    }

    private func performRepoSync(settings: GitHubSyncSettings, done: @escaping (Result<String, Error>) -> Void) {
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

        guard let getURL = URL(string: "https://api.github.com/repos/\(repo)/contents/\(encodedPath)?ref=\(encodedBranch)"),
              let putURL = URL(string: "https://api.github.com/repos/\(repo)/contents/\(encodedPath)") else {
            done(.failure(NSError(domain: "JetBrowser.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "仓库名或文件路径格式无效"])))
            return
        }

        let getReq = makeGitHubRequest(url: getURL, method: "GET", token: settings.token)
        session.dataTask(with: getReq) { [weak self] data, resp, err in
            if let err = err {
                done(.failure(err))
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            var existingSHA: String?
            var remoteText: String?

            if (200...299).contains(code),
               let data = data,
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                existingSHA = obj["sha"] as? String
                if let b64 = obj["content"] as? String,
                   let decodedData = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                    remoteText = String(data: decodedData, encoding: .utf8)
                }
            } else if code != 404 {
                done(.failure(NSError(domain: "JetBrowser.Sync", code: code, userInfo: [NSLocalizedDescriptionKey: "读取仓库书签文件失败 (HTTP \(code))"])))
                return
            }

            DispatchQueue.main.async {
                guard let self = self else { return }
                let lowerPath = cleanPath.lowercased()
                var delta = 0

                if let remoteText = remoteText, !remoteText.isEmpty {
                    if lowerPath.hasSuffix(".json"),
                       let jData = remoteText.data(using: .utf8),
                       let remoteStore = try? JSONDecoder().decode(BookmarkStoreData.self, from: jData) {
                        delta = self.mergeRemoteData(nodes: remoteStore.nodes, remoteTombstones: remoteStore.tombstones)
                    } else if lowerPath.hasSuffix(".xbel") || lowerPath.hasSuffix(".xml") || remoteText.contains("<xbel") {
                        let parsed = BookmarkFormatCodec.parseXBEL(remoteText)
                        delta = self.mergeRemoteData(nodes: parsed, remoteTombstones: [])
                    } else {
                        let parsed = BookmarkFormatCodec.parseNetscapeHTML(remoteText)
                        delta = self.mergeRemoteData(nodes: parsed, remoteTombstones: [])
                    }
                }

                let serializedOut: String
                if lowerPath.hasSuffix(".json") {
                    serializedOut = self.exportJSONData().flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                } else if lowerPath.hasSuffix(".xbel") || lowerPath.hasSuffix(".xml") {
                    serializedOut = self.exportXBEL()
                } else {
                    serializedOut = self.exportNetscapeHTML()
                }

                // Skip PUT if remote content is already byte-identical
                if let remoteText = remoteText, remoteText == serializedOut, existingSHA != nil {
                    let total = self.allBookmarks.count
                    done(.success("仓库已最新 (\(repo)) · 共 \(total) 条书签"))
                    return
                }

                let outB64 = Data(serializedOut.utf8).base64EncodedString()
                var putBody: [String: Any] = [
                    "message": "chore(bookmarks): sync from JetBrowser",
                    "content": outB64,
                    "branch": branch
                ]
                if let sha = existingSHA {
                    putBody["sha"] = sha
                }

                let totalSnapshot = self.allBookmarks.count
                let putReq = self.makeGitHubRequest(url: putURL, method: "PUT", token: settings.token, jsonBody: putBody)
                self.session.dataTask(with: putReq) { pData, pResp, pErr in
                    if let pErr = pErr {
                        done(.failure(pErr))
                        return
                    }
                    let pCode = (pResp as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200...299).contains(pCode) else {
                        let msg = pData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        done(.failure(NSError(domain: "JetBrowser.Sync", code: pCode, userInfo: [NSLocalizedDescriptionKey: "写入仓库书签失败 (HTTP \(pCode)) \(msg.prefix(100))"])))
                        return
                    }
                    done(.success("仓库双向同步成功 (\(cleanPath)) · 共 \(totalSnapshot) 条（合并 \(delta) 项）"))
                }.resume()
            }
        }.resume()
    }
}
