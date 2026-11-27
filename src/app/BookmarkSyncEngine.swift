import Foundation
import SQLite3

enum BookmarkNodeType: Int, Codable {
    case bookmark = 0
    case folder = 1
}

struct BookmarkNode: Identifiable, Codable, Equatable {
    var id: String
    var parentId: String
    var type: BookmarkNodeType
    var title: String
    var urlString: String
    var isFavorite: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        parentId: String = "",
        type: BookmarkNodeType,
        title: String,
        urlString: String = "",
        isFavorite: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.parentId = parentId
        self.type = type
        self.title = title
        self.urlString = urlString
        self.isFavorite = isFavorite
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct BookmarkTombstone: Codable, Equatable {
    var id: String
    var key: String
    var deletedAt: Date
}

private struct PersistedBookmarksStore: Codable {
    var version: Int = 1
    var nodes: [BookmarkNode]
    var tombstones: [BookmarkTombstone]
    var lastRemoteSnapshotKeys: [String] = []
}

private struct CloudBookmarksJSON: Codable {
    var version: Int = 1
    var exportedAt: Date
    var nodes: [BookmarkNode]
    var tombstones: [BookmarkTombstone]
}

final class BookmarkSyncEngine: ObservableObject {
    static let shared = BookmarkSyncEngine()

    @Published private(set) var nodes: [BookmarkNode] = []
    @Published private(set) var tombstones: [BookmarkTombstone] = []
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var statusText: String = "未同步"

    private var lastRemoteSnapshotKeys: Set<String> = []
    private var debounceWorkItem: DispatchWorkItem?
    private let ioQueue = DispatchQueue(label: "com.lili.jetbrowser.bookmarks")

    private init() {
        loadFromDisk()
    }

    static var storeFilePath: String {
        (BrowserConfig.effectiveDir() as NSString).appendingPathComponent("bookmarks.json")
    }

    var favorites: [BookmarkNode] {
        nodes
            .filter { $0.type == .bookmark && $0.isFavorite }
            .sorted { ($0.sortOrder, $0.updatedAt) < ($1.sortOrder, $1.updatedAt) }
    }

    func children(of parentId: String) -> [BookmarkNode] {
        nodes
            .filter { $0.parentId == parentId }
            .sorted { a, b in
                if a.type != b.type { return a.type == .folder }
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
                return a.createdAt < b.createdAt
            }
    }

    func folders() -> [BookmarkNode] {
        nodes.filter { $0.type == .folder }.sorted { $0.title < $1.title }
    }

    func isBookmarked(urlString: String) -> Bool {
        let key = normalizedURLKey(urlString)
        guard !key.isEmpty else { return false }
        return nodes.contains { $0.type == .bookmark && normalizedURLKey($0.urlString) == key }
    }

    // MARK: - CRUD

    @discardableResult
    func addBookmark(
        title: String,
        urlString: String,
        parentId: String = "",
        isFavorite: Bool = false,
        config: BrowserConfig? = nil
    ) -> BookmarkNode? {
        let cleanURL = JBURLHelper.sanitizePersistedURL(urlString)
        guard !cleanURL.isEmpty else { return nil }
        let now = Date()
        let key = normalizedURLKey(cleanURL)
        if let idx = nodes.firstIndex(where: { $0.type == .bookmark && normalizedURLKey($0.urlString) == key }) {
            nodes[idx].title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? JBURLHelper.displayHost(cleanURL) : title
            nodes[idx].parentId = parentId
            if isFavorite { nodes[idx].isFavorite = true }
            nodes[idx].updatedAt = now
            tombstones.removeAll { $0.id == nodes[idx].id || $0.key == key }
            saveToDisk()
            if let cfg = config { scheduleDebouncedSync(config: cfg) }
            return nodes[idx]
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? JBURLHelper.displayHost(cleanURL) : cleanTitle
        let nextOrder = (children(of: parentId).map(\.sortOrder).max() ?? -1) + 1
        let item = BookmarkNode(
            parentId: parentId,
            type: .bookmark,
            title: finalTitle,
            urlString: cleanURL,
            isFavorite: isFavorite,
            sortOrder: nextOrder,
            createdAt: now,
            updatedAt: now
        )
        nodes.append(item)
        tombstones.removeAll { $0.key == key }
        saveToDisk()
        if let cfg = config { scheduleDebouncedSync(config: cfg) }
        return item
    }

    @discardableResult
    func addFolder(title: String, parentId: String = "", config: BrowserConfig? = nil) -> BookmarkNode {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? "新建文件夹" : cleanTitle
        let nextOrder = (children(of: parentId).map(\.sortOrder).max() ?? -1) + 1
        let folder = BookmarkNode(
            parentId: parentId,
            type: .folder,
            title: finalTitle,
            urlString: "",
            isFavorite: false,
            sortOrder: nextOrder
        )
        nodes.append(folder)
        saveToDisk()
        if let cfg = config { scheduleDebouncedSync(config: cfg) }
        return folder
    }

    func updateNode(
        id: String,
        title: String? = nil,
        urlString: String? = nil,
        parentId: String? = nil,
        isFavorite: Bool? = nil,
        config: BrowserConfig? = nil
    ) {
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return }
        if let t = title {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { nodes[idx].title = trimmed }
        }
        if let u = urlString, nodes[idx].type == .bookmark {
            let clean = JBURLHelper.sanitizePersistedURL(u)
            if !clean.isEmpty { nodes[idx].urlString = clean }
        }
        if let p = parentId, p != id {
            nodes[idx].parentId = p
        }
        if let fav = isFavorite {
            nodes[idx].isFavorite = fav
        }
        nodes[idx].updatedAt = Date()
        saveToDisk()
        if let cfg = config { scheduleDebouncedSync(config: cfg) }
    }

    func toggleFavorite(id: String, config: BrowserConfig? = nil) {
        guard let idx = nodes.firstIndex(where: { $0.id == id && $0.type == .bookmark }) else { return }
        nodes[idx].isFavorite.toggle()
        nodes[idx].updatedAt = Date()
        saveToDisk()
        if let cfg = config { scheduleDebouncedSync(config: cfg) }
    }

    func deleteNode(id: String, config: BrowserConfig? = nil) {
        let now = Date()
        var toDelete = Set<String>([id])
        var added = true
        while added {
            added = false
            for n in nodes where toDelete.contains(n.parentId) && !toDelete.contains(n.id) {
                toDelete.insert(n.id)
                added = true
            }
        }
        for n in nodes where toDelete.contains(n.id) {
            let k = nodeKey(n)
            tombstones.removeAll { $0.id == n.id || (!k.isEmpty && $0.key == k) }
            tombstones.append(BookmarkTombstone(id: n.id, key: k, deletedAt: now))
        }
        nodes.removeAll { toDelete.contains($0.id) }
        saveToDisk()
        if let cfg = config { scheduleDebouncedSync(config: cfg) }
    }

    func deleteBookmark(byURL urlString: String, config: BrowserConfig? = nil) {
        let key = normalizedURLKey(urlString)
        guard !key.isEmpty else { return }
        let matchingIds = nodes.filter { $0.type == .bookmark && normalizedURLKey($0.urlString) == key }.map(\.id)
        for id in matchingIds {
            deleteNode(id: id, config: nil)
        }
        if !matchingIds.isEmpty, let cfg = config {
            scheduleDebouncedSync(config: cfg)
        }
    }

    // MARK: - Persistence

    private func loadFromDisk() {
        let path = BookmarkSyncEngine.storeFilePath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            seedDefaultFavoritesIfFirstRun()
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let store = try? dec.decode(PersistedBookmarksStore.self, from: data) {
            self.nodes = store.nodes
            self.tombstones = store.tombstones
            self.lastRemoteSnapshotKeys = Set(store.lastRemoteSnapshotKeys)
        }
    }

    private func seedDefaultFavoritesIfFirstRun() {
        let now = Date()
        nodes = [
            BookmarkNode(type: .bookmark, title: "Apple", urlString: "https://www.apple.com", isFavorite: true, sortOrder: 0, createdAt: now, updatedAt: now),
            BookmarkNode(type: .bookmark, title: "GitHub", urlString: "https://github.com", isFavorite: true, sortOrder: 1, createdAt: now, updatedAt: now),
            BookmarkNode(type: .bookmark, title: "Wikipedia", urlString: "https://zh.wikipedia.org", isFavorite: true, sortOrder: 2, createdAt: now, updatedAt: now),
            BookmarkNode(type: .bookmark, title: "GreasyFork", urlString: "https://greasyfork.org/zh-CN", isFavorite: true, sortOrder: 3, createdAt: now, updatedAt: now)
        ]
        saveToDisk()
    }

    func saveToDisk() {
        let cutoff = Date().addingTimeInterval(-90 * 86400)
        tombstones.removeAll { $0.deletedAt < cutoff }
        let store = PersistedBookmarksStore(
            version: 1,
            nodes: nodes,
            tombstones: tombstones,
            lastRemoteSnapshotKeys: Array(lastRemoteSnapshotKeys)
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        guard let data = try? enc.encode(store) else { return }
        try? data.write(to: URL(fileURLWithPath: BookmarkSyncEngine.storeFilePath), options: [.atomic])
    }

    // MARK: - Normalization & Conflict-Free Merge

    private func normalizedURLKey(_ raw: String) -> String {
        guard var comps = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        comps.host = comps.host?.lowercased()
        comps.scheme = comps.scheme?.lowercased()
        if comps.path == "/" { comps.path = "" }
        return comps.string ?? raw.lowercased()
    }

    private func nodeKey(_ n: BookmarkNode) -> String {
        if n.type == .folder {
            return "folder:\(n.parentId):\(n.title.lowercased())"
        }
        return normalizedURLKey(n.urlString)
    }

    private func mergeTrees(
        remoteNodes: [BookmarkNode],
        remoteTombstones: [BookmarkTombstone],
        trackThreeWaySnapshot: Bool
    ) -> Bool {
        var mergedTombstones: [String: BookmarkTombstone] = [:]
        for t in tombstones + remoteTombstones {
            let mapKey = t.key.isEmpty ? t.id : t.key
            if let existing = mergedTombstones[mapKey] {
                if t.deletedAt > existing.deletedAt { mergedTombstones[mapKey] = t }
            } else {
                mergedTombstones[mapKey] = t
            }
        }

        let remoteKeysSet = Set(remoteNodes.map { nodeKey($0) })
        if trackThreeWaySnapshot {
            let now = Date()
            let deletedRemotely = lastRemoteSnapshotKeys.subtracting(remoteKeysSet)
            for dk in deletedRemotely {
                if let localHit = nodes.first(where: { nodeKey($0) == dk }) {
                    if mergedTombstones[dk] == nil {
                        mergedTombstones[dk] = BookmarkTombstone(id: localHit.id, key: dk, deletedAt: now)
                    }
                }
            }
        }

        var byId: [String: BookmarkNode] = [:]
        var keyToId: [String: String] = [:]

        func consider(_ node: BookmarkNode) {
            let k = nodeKey(node)
            if let tomb = mergedTombstones[k] ?? mergedTombstones[node.id], tomb.deletedAt >= node.updatedAt {
                return
            }
            if let existingId = keyToId[k], let existing = byId[existingId] {
                if node.updatedAt > existing.updatedAt {
                    var updated = node
                    updated.id = existing.id
                    if existing.isFavorite { updated.isFavorite = true }
                    byId[existing.id] = updated
                }
                return
            }
            if let existing = byId[node.id] {
                if node.updatedAt > existing.updatedAt {
                    var updated = node
                    if existing.isFavorite { updated.isFavorite = true }
                    byId[node.id] = updated
                }
                return
            }
            byId[node.id] = node
            if !k.isEmpty { keyToId[k] = node.id }
        }

        for n in nodes { consider(n) }
        for n in remoteNodes { consider(n) }

        let validIds = Set(byId.keys)
        var finalNodes = Array(byId.values)
        for i in finalNodes.indices {
            if !finalNodes[i].parentId.isEmpty && !validIds.contains(finalNodes[i].parentId) {
                finalNodes[i].parentId = ""
            }
        }
        finalNodes.sort { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }

        let changed = (finalNodes != nodes)
        self.nodes = finalNodes
        self.tombstones = Array(mergedTombstones.values)
        if trackThreeWaySnapshot {
            self.lastRemoteSnapshotKeys = Set(finalNodes.map { nodeKey($0) })
        }
        saveToDisk()
        return changed
    }

    // MARK: - Sync Scheduling & Execution

    func scheduleDebouncedSync(config: BrowserConfig) {
        guard config.bookmarkSync.enabled, config.bookmarkSync.autoSyncEnabled else { return }
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.syncNow(config: config, silent: true, completion: nil)
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    func syncNow(config: BrowserConfig, silent: Bool = false, completion: ((Bool, String) -> Void)? = nil) {
        guard !isSyncing else {
            completion?(false, "正在同步中")
            return
        }
        let token = JBKeychain.loadToken()
        guard !token.isEmpty else {
            let msg = "未配置 GitHub Token"
            if !silent { statusText = msg }
            completion?(false, msg)
            return
        }

        isSyncing = true
        statusText = "正在同步…"
        let settings = config.bookmarkSync

        switch settings.mode {
        case .gist:
            syncWithGist(token: token, config: config) { [weak self] ok, msg in
                DispatchQueue.main.async {
                    self?.isSyncing = false
                    self?.statusText = msg
                    config.bookmarkSync.lastSyncAt = Date()
                    config.bookmarkSync.lastSyncMessage = msg
                    config.save()
                    JBLog("BOOKMARK", "Gist sync ok=\(ok) msg=\(msg)")
                    completion?(ok, msg)
                }
            }
        case .repo:
            syncWithRepo(token: token, config: config) { [weak self] ok, msg in
                DispatchQueue.main.async {
                    self?.isSyncing = false
                    self?.statusText = msg
                    config.bookmarkSync.lastSyncAt = Date()
                    config.bookmarkSync.lastSyncMessage = msg
                    config.save()
                    JBLog("BOOKMARK", "Repo sync ok=\(ok) msg=\(msg)")
                    completion?(ok, msg)
                }
            }
        }
    }

    // MARK: - GitHub Gist Engine

    private func syncWithGist(token: String, config: BrowserConfig, completion: @escaping (Bool, String) -> Void) {
        let gistId = config.bookmarkSync.gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        if gistId.isEmpty {
            createSecretGist(token: token) { createdId, errMsg in
                if let createdId = createdId, !createdId.isEmpty {
                    DispatchQueue.main.async {
                        config.bookmarkSync.gistId = createdId
                        config.save()
                        completion(true, "已创建私有 Gist (\(createdId.prefix(8))) 并上传 \(self.nodes.count) 项")
                    }
                } else {
                    completion(false, errMsg ?? "创建 Gist 失败")
                }
            }
            return
        }

        guard let url = URL(string: "https://api.github.com/gists/\(gistId)") else {
            completion(false, "Gist ID 格式无效")
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            if let err = err {
                completion(false, "网络异常: \(err.localizedDescription)")
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let files = json["files"] as? [String: [String: Any]] else {
                completion(false, "读取 Gist 失败 (HTTP \(code))")
                return
            }

            var remoteNodes: [BookmarkNode] = []
            var remoteTombstones: [BookmarkTombstone] = []
            if let jbFile = files["jetbrowser-bookmarks.json"],
               let content = jbFile["content"] as? String,
               let contentData = content.data(using: .utf8) {
                let dec = JSONDecoder()
                dec.dateDecodingStrategy = .iso8601
                if let payload = try? dec.decode(CloudBookmarksJSON.self, from: contentData) {
                    remoteNodes = payload.nodes
                    remoteTombstones = payload.tombstones
                }
            } else if let htmlFile = files["bookmarks.html"],
                      let html = htmlFile["content"] as? String {
                remoteNodes = self.parseNetscapeHTML(html)
            }

            DispatchQueue.main.async {
                _ = self.mergeTrees(
                    remoteNodes: remoteNodes,
                    remoteTombstones: remoteTombstones,
                    trackThreeWaySnapshot: false
                )
                self.patchGist(gistId: gistId, token: token) { ok, errMsg in
                    if ok {
                        completion(true, "Gist 双向同步完成（共 \(self.nodes.count) 项）")
                    } else {
                        completion(false, errMsg ?? "推送 Gist 失败")
                    }
                }
            }
        }.resume()
    }

    private func buildGistFilesPayload() -> [String: [String: String]] {
        let payload = CloudBookmarksJSON(version: 1, exportedAt: Date(), nodes: nodes, tombstones: tombstones)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        let jsonStr = (try? enc.encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let htmlStr = exportNetscapeHTML()
        return [
            "jetbrowser-bookmarks.json": ["content": jsonStr],
            "bookmarks.html": ["content": htmlStr]
        ]
    }

    private func createSecretGist(token: String, completion: @escaping (String?, String?) -> Void) {
        guard let url = URL(string: "https://api.github.com/gists") else {
            completion(nil, "URL 无效")
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "description": "JetBrowser Bookmarks Cloud Sync (Floccus Compatible)",
            "public": false,
            "files": buildGistFilesPayload()
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err = err {
                completion(nil, err.localizedDescription)
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code), let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = json["id"] as? String else {
                completion(nil, "HTTP \(code)")
                return
            }
            completion(id, nil)
        }.resume()
    }

    private func patchGist(gistId: String, token: String, completion: @escaping (Bool, String?) -> Void) {
        guard let url = URL(string: "https://api.github.com/gists/\(gistId)") else {
            completion(false, "URL 无效")
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["files": buildGistFilesPayload()]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { _, resp, err in
            if let err = err {
                completion(false, err.localizedDescription)
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) {
                completion(true, nil)
            } else {
                completion(false, "Gist 更新失败 (HTTP \(code))")
            }
        }.resume()
    }

    // MARK: - GitHub Repo Contents API Engine (Floccus .xbel / .html)

    private func syncWithRepo(token: String, config: BrowserConfig, completion: @escaping (Bool, String) -> Void) {
        let s = config.bookmarkSync
        let owner = s.repoOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = s.repoName.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = s.repoBranch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "main" : s.repoBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = s.repoFilePath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        guard !owner.isEmpty, !repo.isEmpty, !path.isEmpty else {
            completion(false, "请填写完整的仓库 Owner / Repo / 文件路径")
            return
        }

        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? branch
        guard let apiURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/\(encodedPath)?ref=\(encodedBranch)") else {
            completion(false, "仓库 API 地址无效")
            return
        }

        var req = URLRequest(url: apiURL, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            if let err = err {
                completion(false, "网络异常: \(err.localizedDescription)")
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            var remoteSHA: String?
            var remoteText: String?

            if code == 200, let data = data,
               let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                remoteSHA = json["sha"] as? String
                if let b64 = json["content"] as? String {
                    let cleanB64 = b64.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                    if let rawData = Data(base64Encoded: cleanB64) {
                        remoteText = String(data: rawData, encoding: .utf8)
                    }
                }
            } else if code != 404 {
                completion(false, "读取仓库文件失败 (HTTP \(code))")
                return
            }

            let isXBEL = (s.repoFormat == .xbel) || path.lowercased().hasSuffix(".xbel")
            let remoteNodes: [BookmarkNode]
            if let text = remoteText, !text.isEmpty {
                remoteNodes = isXBEL ? self.parseXBEL(text) : self.parseNetscapeHTML(text)
            } else {
                remoteNodes = []
            }

            DispatchQueue.main.async {
                _ = self.mergeTrees(
                    remoteNodes: remoteNodes,
                    remoteTombstones: [],
                    trackThreeWaySnapshot: (remoteText != nil)
                )
                let newContent = isXBEL ? self.exportXBEL() : self.exportNetscapeHTML()
                let encodedContent = Data(newContent.utf8).base64EncodedString()
                guard let putURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/\(encodedPath)") else {
                    completion(false, "上传地址无效")
                    return
                }
                var putReq = URLRequest(url: putURL, timeoutInterval: 20)
                putReq.httpMethod = "PUT"
                putReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                putReq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                putReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                var body: [String: Any] = [
                    "message": "chore(bookmarks): sync from JetBrowser",
                    "content": encodedContent,
                    "branch": branch
                ]
                if let sha = remoteSHA, !sha.isEmpty {
                    body["sha"] = sha
                }
                putReq.httpBody = try? JSONSerialization.data(withJSONObject: body)

                URLSession.shared.dataTask(with: putReq) { putData, putResp, putErr in
                    if let putErr = putErr {
                        completion(false, "推送异常: \(putErr.localizedDescription)")
                        return
                    }
                    let putCode = (putResp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200...299).contains(putCode) {
                        if let pd = putData,
                           let pj = (try? JSONSerialization.jsonObject(with: pd)) as? [String: Any],
                           let contentObj = pj["content"] as? [String: Any],
                           let newSha = contentObj["sha"] as? String {
                            DispatchQueue.main.async {
                                config.bookmarkSync.lastRemoteFileSHA = newSha
                                config.save()
                            }
                        }
                        completion(true, "仓库双向同步完成（\(self.nodes.count) 项）")
                    } else {
                        completion(false, "推送仓库失败 (HTTP \(putCode))")
                    }
                }.resume()
            }
        }.resume()
    }

    // MARK: - XBEL (Floccus) Serializer & Parser

    func exportXBEL() -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<!DOCTYPE xbel PUBLIC \"+//IDN python.org//DTD XML Bookmark Exchange Language 1.0//EN//XML\" \"http://pyxml.sourceforge.net/topics/dtds/xbel-1.0.dtd\">\n"
        out += "<xbel version=\"1.0\">\n"
        let iso = ISO8601DateFormatter()

        func appendChildren(of parentId: String, indent: String) {
            for item in children(of: parentId) {
                let added = iso.string(from: item.createdAt)
                if item.type == .folder {
                    out += "\(indent)<folder id=\"\(escapeXML(item.id))\" added=\"\(added)\">\n"
                    out += "\(indent)  <title>\(escapeXML(item.title))</title>\n"
                    appendChildren(of: item.id, indent: indent + "  ")
                    out += "\(indent)</folder>\n"
                } else {
                    out += "\(indent)<bookmark href=\"\(escapeXML(item.urlString))\" id=\"\(escapeXML(item.id))\" added=\"\(added)\">\n"
                    out += "\(indent)  <title>\(escapeXML(item.title))</title>\n"
                    out += "\(indent)</bookmark>\n"
                }
            }
        }
        appendChildren(of: "", indent: "  ")
        out += "</xbel>\n"
        return out
    }

    func parseXBEL(_ xmlText: String) -> [BookmarkNode] {
        guard let data = xmlText.data(using: .utf8) else { return [] }
        let parser = XBELParserDelegate()
        let xp = XMLParser(data: data)
        xp.delegate = parser
        xp.parse()
        return parser.nodes
    }

    // MARK: - Netscape HTML Serializer & Parser

    func exportNetscapeHTML() -> String {
        var out = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n"
        out += "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n"
        out += "<TITLE>Bookmarks</TITLE>\n"
        out += "<H1>Bookmarks</H1>\n"
        out += "<DL><p>\n"

        func appendChildren(of parentId: String, indent: String) {
            for item in children(of: parentId) {
                let ts = Int(item.createdAt.timeIntervalSince1970)
                if item.type == .folder {
                    out += "\(indent)<DT><H3 ADD_DATE=\"\(ts)\">\(escapeHTML(item.title))</H3>\n"
                    out += "\(indent)<DL><p>\n"
                    appendChildren(of: item.id, indent: indent + "  ")
                    out += "\(indent)</DL><p>\n"
                } else {
                    out += "\(indent)<DT><A HREF=\"\(escapeHTML(item.urlString))\" ADD_DATE=\"\(ts)\">\(escapeHTML(item.title))</A>\n"
                }
            }
        }
        appendChildren(of: "", indent: "  ")
        out += "</DL><p>\n"
        return out
    }

    func parseNetscapeHTML(_ html: String) -> [BookmarkNode] {
        var result: [BookmarkNode] = []
        var folderStack: [String] = [""]
        var orderCounter: [String: Int] = [:]
        var lastFolderId: String?

        let lines = html.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let lower = line.lowercased()

            if lower.contains("<dl") {
                if let lf = lastFolderId {
                    folderStack.append(lf)
                    lastFolderId = nil
                }
            } else if lower.contains("</dl") {
                if folderStack.count > 1 {
                    folderStack.removeLast()
                }
                lastFolderId = nil
            }

            if let h3Range = line.range(of: "<H3[^>]*>(.*?)</H3>", options: [.regularExpression, .caseInsensitive]) {
                let snippet = String(line[h3Range])
                let inner = stripTags(snippet)
                let title = unescapeXML(inner)
                let parentId = folderStack.last ?? ""
                let idx = orderCounter[parentId, default: 0]
                orderCounter[parentId] = idx + 1
                let folder = BookmarkNode(parentId: parentId, type: .folder, title: title.isEmpty ? "文件夹" : title, sortOrder: idx)
                result.append(folder)
                lastFolderId = folder.id
            } else if let href = extractAttribute("href", from: line) {
                let cleanURL = JBURLHelper.sanitizePersistedURL(unescapeXML(href))
                guard !cleanURL.isEmpty else { continue }
                var title = ""
                if let aRange = line.range(of: "<A[^>]*>(.*?)</A>", options: [.regularExpression, .caseInsensitive]) {
                    title = unescapeXML(stripTags(String(line[aRange])))
                }
                let parentId = folderStack.last ?? ""
                let idx = orderCounter[parentId, default: 0]
                orderCounter[parentId] = idx + 1
                result.append(BookmarkNode(
                    parentId: parentId,
                    type: .bookmark,
                    title: title.isEmpty ? JBURLHelper.displayHost(cleanURL) : title,
                    urlString: cleanURL,
                    sortOrder: idx
                ))
            }
        }
        return result
    }

    // MARK: - Local Safari Bookmarks.db Read-Only Migration (TrollStore No-Sandbox)

    func importFromSystemSafariDatabase(config: BrowserConfig? = nil) -> (imported: Int, message: String) {
        let safariPath = "/var/mobile/Library/Safari/Bookmarks.db"
        let fm = FileManager.default
        guard fm.fileExists(atPath: safariPath) else {
            return (0, "未检测到系统 Safari 书签数据库（需巨魔无沙盒权限或尚未启用 Safari）")
        }

        let tmpDir = (NSTemporaryDirectory() as NSString).appendingPathComponent("jb_safari_\(UUID().uuidString)")
        do {
            try fm.createDirectory(atPath: tmpDir, withIntermediateDirectories: true, attributes: nil)
            defer { try? fm.removeItem(atPath: tmpDir) }
            let dstDB = (tmpDir as NSString).appendingPathComponent("Bookmarks.db")
            try fm.copyItem(atPath: safariPath, toPath: dstDB)
            for suffix in ["-wal", "-shm"] {
                let srcSide = safariPath + suffix
                if fm.fileExists(atPath: srcSide) {
                    try? fm.copyItem(atPath: srcSide, toPath: dstDB + suffix)
                }
            }

            var db: OpaquePointer?
            guard sqlite3_open_v2(dstDB, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle = db else {
                if db != nil { sqlite3_close(db) }
                return (0, "无法只读打开 Safari Bookmarks.db 拷贝")
            }
            defer { sqlite3_close(handle) }

            var cols = Set<String>()
            var pragmaStmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, "PRAGMA table_info(bookmarks)", -1, &pragmaStmt, nil) == SQLITE_OK {
                while sqlite3_step(pragmaStmt) == SQLITE_ROW {
                    if let cName = sqlite3_column_text(pragmaStmt, 1) {
                        cols.insert(String(cString: cName).lowercased())
                    }
                }
            }
            sqlite3_finalize(pragmaStmt)

            guard cols.contains("id"), cols.contains("type"), cols.contains("title") else {
                return (0, "Safari Bookmarks.db 表结构不受支持")
            }

            let hasParent = cols.contains("parent")
            let hasOrder = cols.contains("order_index")
            let hasDeleted = cols.contains("deleted")
            let hasHidden = cols.contains("hidden")

            var whereParts: [String] = []
            if hasDeleted { whereParts.append("IFNULL(deleted, 0) = 0") }
            if hasHidden { whereParts.append("IFNULL(hidden, 0) = 0") }
            let whereSQL = whereParts.isEmpty ? "" : ("WHERE " + whereParts.joined(separator: " AND "))
            let sql = "SELECT id, \(hasParent ? "IFNULL(parent, 0)" : "0"), type, IFNULL(title, ''), IFNULL(url, ''), \(hasOrder ? "IFNULL(order_index, 0)" : "0") FROM bookmarks \(whereSQL) ORDER BY \(hasOrder ? "order_index ASC, id ASC" : "id ASC")"

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                return (0, "查询 Safari 书签失败")
            }
            defer { sqlite3_finalize(stmt) }

            struct RawRow {
                let rowId: Int64
                let parentId: Int64
                let type: Int
                let title: String
                let url: String
                let order: Int
            }
            var rows: [RawRow] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let rid = sqlite3_column_int64(stmt, 0)
                let pid = sqlite3_column_int64(stmt, 1)
                let typ = Int(sqlite3_column_int(stmt, 2))
                let title = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
                let url = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                let ord = Int(sqlite3_column_int(stmt, 5))
                rows.append(RawRow(rowId: rid, parentId: pid, type: typ, title: title, url: url, order: ord))
            }

            let systemSkipTitles: Set<String> = ["BookmarksBar", "BookmarksMenu", "com.apple.ReadingList", "Root"]
            var idMap: [Int64: String] = [:]
            var importedNodes: [BookmarkNode] = []

            for r in rows where r.type == 1 {
                let trimmedTitle = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedTitle.isEmpty || systemSkipTitles.contains(trimmedTitle) {
                    idMap[r.rowId] = ""
                } else {
                    let nid = "safari-folder-\(r.rowId)"
                    idMap[r.rowId] = nid
                    let parentStr = idMap[r.parentId] ?? ""
                    importedNodes.append(BookmarkNode(id: nid, parentId: parentStr, type: .folder, title: trimmedTitle, sortOrder: r.order))
                }
            }

            var bookmarkCount = 0
            for r in rows where r.type == 0 {
                let cleanURL = JBURLHelper.sanitizePersistedURL(r.url)
                guard !cleanURL.isEmpty else { continue }
                let parentStr = idMap[r.parentId] ?? ""
                let title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
                importedNodes.append(BookmarkNode(
                    parentId: parentStr,
                    type: .bookmark,
                    title: title.isEmpty ? JBURLHelper.displayHost(cleanURL) : title,
                    urlString: cleanURL,
                    sortOrder: r.order
                ))
                bookmarkCount += 1
            }

            guard bookmarkCount > 0 else {
                return (0, "Safari 数据库中未发现可迁移的 HTTP/HTTPS 书签")
            }

            _ = mergeTrees(remoteNodes: importedNodes, remoteTombstones: [], trackThreeWaySnapshot: false)
            if let cfg = config { scheduleDebouncedSync(config: cfg) }
            JBLog("BOOKMARK", "Imported \(bookmarkCount) bookmark(s) from Safari Bookmarks.db")
            return (bookmarkCount, "成功从系统 Safari 迁入 \(bookmarkCount) 条书签")
        } catch {
            return (0, "读取 Safari 数据库失败: \(error.localizedDescription)")
        }
    }

    // MARK: - Local File Import / Export

    func importFile(at url: URL, config: BrowserConfig? = nil) -> (Int, String) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            return (0, "无法读取所选文件")
        }
        let ext = url.pathExtension.lowercased()
        let parsed: [BookmarkNode]
        if ext == "json" {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let cloud = try? dec.decode(CloudBookmarksJSON.self, from: data) {
                parsed = cloud.nodes
            } else if let arr = try? dec.decode([BookmarkNode].self, from: data) {
                parsed = arr
            } else {
                parsed = []
            }
        } else if ext == "xbel" || text.contains("<xbel") {
            parsed = parseXBEL(text)
        } else {
            parsed = parseNetscapeHTML(text)
        }
        guard !parsed.isEmpty else { return (0, "未识别到有效书签内容") }
        _ = mergeTrees(remoteNodes: parsed, remoteTombstones: [], trackThreeWaySnapshot: false)
        if let cfg = config { scheduleDebouncedSync(config: cfg) }
        return (parsed.filter { $0.type == .bookmark }.count, "导入完成（解析 \(parsed.count) 个节点）")
    }

    func exportToTemporaryFile(format: String) -> URL? {
        let filename: String
        let data: Data?
        switch format {
        case "json":
            filename = "jetbrowser-bookmarks.json"
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted]
            data = try? enc.encode(CloudBookmarksJSON(version: 1, exportedAt: Date(), nodes: nodes, tombstones: tombstones))
        case "xbel":
            filename = "jetbrowser-bookmarks.xbel"
            data = exportXBEL().data(using: .utf8)
        default:
            filename = "jetbrowser-bookmarks.html"
            data = exportNetscapeHTML().data(using: .utf8)
        }
        guard let outData = data else { return nil }
        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(filename)
        try? outData.write(to: outURL, options: [.atomic])
        return outURL
    }

    // MARK: - String Escaping Helpers

    private func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func unescapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractAttribute(_ attr: String, from line: String) -> String? {
        let pattern = "\(attr)\\s*=\\s*\"([^\"]*)\""
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = line as NSString
        let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length))
        guard let m = m, m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

private final class XBELParserDelegate: NSObject, XMLParserDelegate {
    var nodes: [BookmarkNode] = []
    private var folderIdStack: [String] = [""]
    private var orderCounter: [String: Int] = [:]
    private var currentTitle = ""
    private var capturingTitle = false
    private var currentBookmarkId: String?
    private var currentBookmarkHref: String?
    private var currentFolderIndex: Int?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        if tag == "folder" {
            let parentId = folderIdStack.last ?? ""
            let fid = attributeDict["id"].flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            let idx = orderCounter[parentId, default: 0]
            orderCounter[parentId] = idx + 1
            nodes.append(BookmarkNode(id: fid, parentId: parentId, type: .folder, title: "文件夹", sortOrder: idx))
            currentFolderIndex = nodes.count - 1
            folderIdStack.append(fid)
        } else if tag == "bookmark" {
            currentBookmarkId = attributeDict["id"].flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            currentBookmarkHref = attributeDict["href"]
        } else if tag == "title" {
            currentTitle = ""
            capturingTitle = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturingTitle {
            currentTitle += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = elementName.lowercased()
        if tag == "title" {
            capturingTitle = false
            let trimmed = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if currentBookmarkHref != nil {
                // Title will be committed when </bookmark> closes
            } else if let idx = currentFolderIndex, idx < nodes.count, !trimmed.isEmpty {
                nodes[idx].title = trimmed
            }
        } else if tag == "bookmark" {
            if let href = currentBookmarkHref {
                let cleanURL = JBURLHelper.sanitizePersistedURL(href)
                if !cleanURL.isEmpty {
                    let parentId = folderIdStack.last ?? ""
                    let idx = orderCounter[parentId, default: 0]
                    orderCounter[parentId] = idx + 1
                    let trimmed = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    nodes.append(BookmarkNode(
                        id: currentBookmarkId ?? UUID().uuidString,
                        parentId: parentId,
                        type: .bookmark,
                        title: trimmed.isEmpty ? JBURLHelper.displayHost(cleanURL) : trimmed,
                        urlString: cleanURL,
                        sortOrder: idx
                    ))
                }
            }
            currentBookmarkId = nil
            currentBookmarkHref = nil
            currentTitle = ""
        } else if tag == "folder" {
            if folderIdStack.count > 1 {
                folderIdStack.removeLast()
            }
            currentFolderIndex = nil
        }
    }
}
