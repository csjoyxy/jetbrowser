import Foundation
import WebKit

extension Notification.Name {
    static let jbUserscriptsDidChange = Notification.Name("com.lili.jetbrowser.userscriptsDidChange")
}

enum UserscriptRunAt: String, Codable, CaseIterable {
    case documentStart = "document-start"
    case documentEnd = "document-end"
    case documentIdle = "document-idle"

    var displayName: String {
        switch self {
        case .documentStart: return "document-start（最早注入）"
        case .documentEnd: return "document-end（DOM 就绪）"
        case .documentIdle: return "document-idle（空闲执行）"
        }
    }
}

struct UserscriptItem: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var version: String
    var summary: String
    var matches: [String]
    var includes: [String]
    var excludes: [String]
    var runAt: UserscriptRunAt
    var sourceURL: String
    var code: String
    var isEnabled: Bool
    var isBuiltIn: Bool
    var updatedAt: TimeInterval
    var allFrames: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, version, summary, matches, includes, excludes
        case runAt, sourceURL, code, isEnabled, isBuiltIn, updatedAt, allFrames
    }

    init(
        id: String = UUID().uuidString,
        name: String,
        version: String = "1.0.0",
        summary: String = "",
        matches: [String] = ["*://*/*"],
        includes: [String] = [],
        excludes: [String] = [],
        runAt: UserscriptRunAt = .documentEnd,
        sourceURL: String = "",
        code: String,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false,
        updatedAt: TimeInterval = Date().timeIntervalSince1970,
        allFrames: Bool = false
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.summary = summary
        self.matches = matches
        self.includes = includes
        self.excludes = excludes
        self.runAt = runAt
        self.sourceURL = sourceURL
        self.code = code
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.updatedAt = updatedAt
        self.allFrames = allFrames
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let rawCode = try? c.decodeIfPresent(String.self, forKey: .code),
              !rawCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .code, in: c, debugDescription: "Missing script code")
        }
        id = (try? c.decodeIfPresent(String.self, forKey: .id)).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        name = (try? c.decodeIfPresent(String.self, forKey: .name)).flatMap { $0.isEmpty ? nil : $0 } ?? "未命名脚本"
        version = (try? c.decodeIfPresent(String.self, forKey: .version)).flatMap { $0.isEmpty ? nil : $0 } ?? "1.0.0"
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        matches = (try? c.decodeIfPresent([String].self, forKey: .matches)).flatMap { $0.isEmpty ? nil : $0 } ?? ["*://*/*"]
        includes = (try? c.decodeIfPresent([String].self, forKey: .includes)) ?? []
        excludes = (try? c.decodeIfPresent([String].self, forKey: .excludes)) ?? []
        runAt = (try? c.decodeIfPresent(UserscriptRunAt.self, forKey: .runAt)) ?? .documentEnd
        sourceURL = (try? c.decodeIfPresent(String.self, forKey: .sourceURL)) ?? ""
        code = rawCode
        isEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
        isBuiltIn = (try? c.decodeIfPresent(Bool.self, forKey: .isBuiltIn)) ?? false
        updatedAt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt)) ?? 0
        allFrames = (try? c.decodeIfPresent(Bool.self, forKey: .allFrames)) ?? false
    }
}

struct UserscriptMenuCommand: Identifiable, Equatable {
    let id: String
    let scriptId: String
    let caption: String
}

final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// JB_GMXHR_CORE_START
struct GMXHRStreamAccumulator {
    static let defaultMaxBytes: Int = 4 * 1024 * 1024
    static let limitExceededErrorMessage: String = "Response exceeds 4MB limit"

    let maxBytes: Int
    private(set) var buffer: Data = Data()
    private(set) var exceededLimit: Bool = false
    private(set) var totalBytesObserved: Int64 = 0

    init(maxBytes: Int = GMXHRStreamAccumulator.defaultMaxBytes) {
        self.maxBytes = max(0, maxBytes)
    }

    mutating func checkExpectedContentLength(_ expectedLength: Int64) -> Bool {
        if expectedLength > Int64(maxBytes) {
            exceededLimit = true
            buffer.removeAll(keepingCapacity: false)
            return false
        }
        return true
    }

    mutating func appendChunk(_ chunk: Data) -> Bool {
        if exceededLimit {
            return false
        }
        totalBytesObserved += Int64(chunk.count)
        if chunk.count > maxBytes - buffer.count {
            exceededLimit = true
            buffer.removeAll(keepingCapacity: false)
            return false
        }
        buffer.append(chunk)
        return true
    }

    func buildResponsePayload(
        statusCode: Int,
        statusText: String,
        finalURL: String,
        responseHeaders: String,
        errorDescription: String?,
        timedOut: Bool
    ) -> [String: Any] {
        if exceededLimit {
            return [
                "error": Self.limitExceededErrorMessage,
                "timedOut": false
            ]
        }
        if let errDesc = errorDescription {
            return [
                "error": errDesc,
                "timedOut": timedOut
            ]
        }
        let text = String(data: buffer, encoding: .utf8)
            ?? String(data: buffer, encoding: .isoLatin1)
            ?? ""
        return [
            "status": statusCode,
            "statusText": statusText,
            "finalUrl": finalURL,
            "responseHeaders": responseHeaders,
            "responseText": text,
            "response": text,
            "readyState": 4
        ]
    }
}
// JB_GMXHR_CORE_END

private final class GMXHRStreamSessionDelegate: NSObject, URLSessionDataDelegate {
    private struct ActiveTask {
        weak var webView: WKWebView?
        weak var task: URLSessionDataTask?
        let webViewId: ObjectIdentifier
        let reqId: String
        let originalURLString: String
        var response: URLResponse?
        var accumulator: GMXHRStreamAccumulator
    }

    private let lock = NSLock()
    private var tasks: [Int: ActiveTask] = [:]

    func register(
        task: URLSessionDataTask,
        webView: WKWebView,
        reqId: String,
        originalURLString: String
    ) {
        let active = ActiveTask(
            webView: webView,
            task: task,
            webViewId: ObjectIdentifier(webView),
            reqId: reqId,
            originalURLString: originalURLString,
            response: nil,
            accumulator: GMXHRStreamAccumulator()
        )
        lock.lock()
        tasks[task.taskIdentifier] = active
        lock.unlock()
    }

    func cancelTasks(for webView: WKWebView) {
        let targetId = ObjectIdentifier(webView)
        var toCancel: [URLSessionDataTask] = []
        lock.lock()
        let keysToRemove = tasks.compactMap { (key, entry) -> Int? in
            if entry.webViewId == targetId || entry.webView == nil {
                return key
            }
            return nil
        }
        for key in keysToRemove {
            if let removed = tasks.removeValue(forKey: key), let t = removed.task {
                toCancel.append(t)
            }
        }
        lock.unlock()
        for t in toCancel {
            t.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let tid = dataTask.taskIdentifier
        var allow = false
        lock.lock()
        if var entry = tasks[tid] {
            if entry.webView == nil {
                tasks.removeValue(forKey: tid)
                allow = false
            } else {
                entry.response = response
                allow = entry.accumulator.checkExpectedContentLength(response.expectedContentLength)
                tasks[tid] = entry
            }
        }
        lock.unlock()
        completionHandler(allow ? .allow : .cancel)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        let tid = dataTask.taskIdentifier
        var shouldCancel = false
        lock.lock()
        if var entry = tasks[tid] {
            if entry.webView == nil {
                tasks.removeValue(forKey: tid)
                shouldCancel = true
            } else {
                let ok = entry.accumulator.appendChunk(data)
                tasks[tid] = entry
                if !ok {
                    shouldCancel = true
                }
            }
        } else {
            shouldCancel = true
        }
        lock.unlock()
        if shouldCancel {
            dataTask.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let tid = task.taskIdentifier
        lock.lock()
        let removed = tasks.removeValue(forKey: tid)
        lock.unlock()

        guard let entry = removed, let webView = entry.webView else {
            return
        }

        let http = (entry.response ?? task.response) as? HTTPURLResponse
        let code = http?.statusCode ?? 200
        let statusText = HTTPURLResponse.localizedString(forStatusCode: code)
        let finalURL = http?.url?.absoluteString ?? entry.originalURLString
        var hdrLines: [String] = []
        if let allHeaders = http?.allHeaderFields {
            for (k, v) in allHeaders {
                hdrLines.append("\(k): \(v)")
            }
        }
        let headersText = hdrLines.joined(separator: "\r\n")
        let nsErr = error as NSError?
        let timedOut = (nsErr?.domain == NSURLErrorDomain && nsErr?.code == NSURLErrorTimedOut)
        let payload = entry.accumulator.buildResponsePayload(
            statusCode: code,
            statusText: statusText,
            finalURL: finalURL,
            responseHeaders: headersText,
            errorDescription: nsErr?.localizedDescription,
            timedOut: timedOut
        )
        let reqId = entry.reqId
        DispatchQueue.main.async { [weak webView] in
            guard let webView = webView else { return }
            webView.callAsyncJavaScript(
                "if (window.__jbDeliverGMXHR) { window.__jbDeliverGMXHR(id, payload); }",
                arguments: ["id": reqId, "payload": payload],
                in: nil,
                in: .page,
                completionHandler: nil
            )
        }
    }
}

final class UserscriptManager {
    static let shared = UserscriptManager()
    static let messageHandlerName = "jbUserscriptBridge"

    private(set) var scripts: [UserscriptItem] = []
    private var kvStore: [String: [String: String]] = [:]
    private(set) var scriptsRevision: UInt64 = 1
    private(set) var kvRevision: UInt64 = 1
    private let bridgeSecretToken: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let xhrDelegate: GMXHRStreamSessionDelegate
    private let xhrDelegateQueue: OperationQueue
    private let xhrSession: URLSession

    // Active menu commands registered per WKWebView ObjectIdentifier
    private var menuCommandsByWebView: [ObjectIdentifier: [UserscriptMenuCommand]] = [:]

    private init() {
        let delegate = GMXHRStreamSessionDelegate()
        let queue = OperationQueue()
        queue.name = "com.lili.jetbrowser.gmxhr.delegate"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 30
        self.xhrDelegate = delegate
        self.xhrDelegateQueue = queue
        self.xhrSession = URLSession(configuration: cfg, delegate: delegate, delegateQueue: queue)
        loadKV()
        loadScripts()
    }

    private func loadKV() {
        let path = JBStoragePaths.userscriptKVPath
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) {
            kvStore = decoded
        }
    }

    private func saveKV() {
        guard let data = try? JSONEncoder().encode(kvStore) else { return }
        try? data.write(to: URL(fileURLWithPath: JBStoragePaths.userscriptKVPath), options: .atomic)
    }

    private func loadScripts() {
        let path = JBStoragePaths.userscriptsPath
        let fileExists = FileManager.default.fileExists(atPath: path)
        if fileExists {
            let data = try? Data(contentsOf: URL(fileURLWithPath: path))
            if let data = data,
               !data.isEmpty,
               let wrapped = try? JSONDecoder().decode([JBFailableDecodable<UserscriptItem>].self, from: data) {
                scripts = wrapped.compactMap { $0.value }
                ensureBuiltInScriptsPresent()
                return
            }
            JBPersistenceGuard.backupCorruptFileIfNeeded(at: path, data: data ?? Data(), tag: "USERSCRIPT")
            scripts = UserscriptManager.makeBuiltInScripts()
            return
        }
        scripts = UserscriptManager.makeBuiltInScripts()
        saveScripts(notify: false)
    }

    private func ensureBuiltInScriptsPresent() {
        let builtIns = UserscriptManager.makeBuiltInScripts()
        var mutated = false
        for bi in builtIns {
            if let existingIdx = scripts.firstIndex(where: { $0.id == bi.id }) {
                if scripts[existingIdx].isBuiltIn && scripts[existingIdx].version == "1.0.0" && bi.version != "1.0.0" {
                    scripts[existingIdx].code = bi.code
                    scripts[existingIdx].version = bi.version
                    scripts[existingIdx].isEnabled = bi.isEnabled
                    mutated = true
                }
            } else {
                scripts.insert(bi, at: 0)
                mutated = true
            }
        }
        if mutated {
            scriptsRevision = scriptsRevision &+ 1
            saveScripts(notify: false)
        }
    }

    private func saveScripts(notify: Bool = true) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(scripts) {
            try? data.write(to: URL(fileURLWithPath: JBStoragePaths.userscriptsPath), options: .atomic)
        }
        if notify {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .jbUserscriptsDidChange, object: nil)
            }
        }
    }

    // MARK: - Metadata Parser (==UserScript==)

    static func parseMetadata(from source: String, sourceURL: String = "") -> UserscriptItem {
        var name = "未命名脚本"
        var version = "1.0.0"
        var summary = ""
        var matches: [String] = []
        var includes: [String] = []
        var excludes: [String] = []
        var runAt: UserscriptRunAt = .documentEnd
        var updateURL = sourceURL
        var allFrames = false
        var hasNoFrames = false

        var inHeader = false
        for rawLine in source.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.contains("==UserScript==") {
                inHeader = true
                continue
            }
            if line.contains("==/UserScript==") {
                break
            }
            guard inHeader, line.hasPrefix("//") else { continue }
            let body = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@") else { continue }
            let parts = body.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard let keySub = parts.first else { continue }
            let key = String(keySub).lowercased()
            let val = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""

            switch key {
            case "@noframes":
                hasNoFrames = true
                continue
            case "@jb-all-frames":
                if val.isEmpty {
                    allFrames = true
                } else {
                    switch val.lowercased() {
                    case "true", "1", "yes":
                        allFrames = true
                    case "false", "0", "no":
                        allFrames = false
                    default:
                        break
                    }
                }
                continue
            default:
                break
            }

            if val.isEmpty { continue }

            switch key {
            case "@name", "@name:zh-cn", "@name:zh":
                if key.contains(":zh") || name == "未命名脚本" {
                    name = val
                }
            case "@version":
                version = val
            case "@description", "@description:zh-cn", "@description:zh":
                if key.contains(":zh") || summary.isEmpty {
                    summary = val
                }
            case "@match":
                matches.append(val)
            case "@include":
                includes.append(val)
            case "@exclude", "@exclude-match":
                excludes.append(val)
            case "@run-at":
                if let parsed = UserscriptRunAt(rawValue: val.lowercased()) {
                    runAt = parsed
                }
            case "@downloadurl", "@updateurl":
                if updateURL.isEmpty { updateURL = val }
            default:
                break
            }
        }

        if matches.isEmpty && includes.isEmpty {
            matches = ["*://*/*"]
        }

        let effectiveAllFrames = allFrames && !hasNoFrames

        return UserscriptItem(
            name: name,
            version: version,
            summary: summary,
            matches: matches,
            includes: includes,
            excludes: excludes,
            runAt: runAt,
            sourceURL: updateURL,
            code: source,
            isEnabled: true,
            isBuiltIn: false,
            allFrames: effectiveAllFrames
        )
    }

    // MARK: - URL Pattern Matching (@match / @include / @exclude)

    static func matchesURL(_ url: URL, item: UserscriptItem) -> Bool {
        guard let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
            return false
        }
        let full = url.absoluteString
        for ex in item.excludes {
            if patternMatches(pattern: ex, url: url, fullURL: full, isMatchSyntax: false) {
                return false
            }
        }
        for m in item.matches {
            if patternMatches(pattern: m, url: url, fullURL: full, isMatchSyntax: true) {
                return true
            }
        }
        for inc in item.includes {
            if patternMatches(pattern: inc, url: url, fullURL: full, isMatchSyntax: false) {
                return true
            }
        }
        return false
    }

    private static func patternMatches(pattern: String, url: URL, fullURL: String, isMatchSyntax: Bool) -> Bool {
        let pat = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if pat.isEmpty { return false }
        if pat == "*://*/*" || pat == "<all_urls>" || pat == "*" || pat == "http*://*" {
            return true
        }
        // Regex include: /.../
        if !isMatchSyntax && pat.count > 2 && pat.hasPrefix("/") && pat.hasSuffix("/") {
            let body = String(pat.dropFirst().dropLast())
            if let rx = try? NSRegularExpression(pattern: body, options: [.caseInsensitive]) {
                let ns = fullURL as NSString
                return rx.firstMatch(in: fullURL, options: [], range: NSRange(location: 0, length: ns.length)) != nil
            }
            return false
        }

        if isMatchSyntax, let sepRange = pat.range(of: "://") {
            let schemePat = String(pat[..<sepRange.lowerBound]).lowercased()
            let curScheme = url.scheme?.lowercased() ?? ""
            if schemePat != "*" && schemePat != "http*" && schemePat != curScheme {
                return false
            }
            let rest = String(pat[sepRange.upperBound...])
            let slashIdx = rest.firstIndex(of: "/") ?? rest.endIndex
            let hostPat = String(rest[..<slashIdx]).lowercased()
            let pathPat = slashIdx < rest.endIndex ? String(rest[slashIdx...]) : "/*"
            let curHost = url.host?.lowercased() ?? ""

            if hostPat != "*" {
                if hostPat.hasPrefix("*.") {
                    let baseDomain = String(hostPat.dropFirst(2))
                    if curHost != baseDomain && !curHost.hasSuffix("." + baseDomain) {
                        return false
                    }
                } else if curHost != hostPat {
                    return false
                }
            }
            var curPathAndQuery = url.path.isEmpty ? "/" : url.path
            if let q = url.query, !q.isEmpty {
                curPathAndQuery += "?" + q
            }
            return wildcardMatch(glob: pathPat, target: curPathAndQuery)
        }

        return wildcardMatch(glob: pat, target: fullURL)
    }

    private static func wildcardMatch(glob: String, target: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: glob)
            .replacingOccurrences(of: "\\*", with: ".*")
        guard let rx = try? NSRegularExpression(pattern: "^" + escaped + "$", options: [.caseInsensitive]) else {
            return false
        }
        let ns = target as NSString
        return rx.firstMatch(in: target, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }

    // MARK: - CRUD & Remote .user.js Install

    static func isUserscriptURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
            return false
        }
        return url.path.lowercased().hasSuffix(".user.js")
    }

    static func normalizeRawUserscriptURL(_ url: URL) -> URL {
        // Convert github.com/<owner>/<repo>/blob/<ref>/path.user.js -> raw.githubusercontent.com/<owner>/<repo>/<ref>/path.user.js
        if url.host?.lowercased() == "github.com" {
            let comps = url.pathComponents.filter { $0 != "/" }
            if comps.count >= 5 && comps[2] == "blob" {
                var rawParts = [comps[0], comps[1]]
                rawParts.append(contentsOf: comps.dropFirst(3))
                let rawStr = "https://raw.githubusercontent.com/" + rawParts.joined(separator: "/")
                if let r = URL(string: rawStr) { return r }
            }
        }
        return url
    }

    func fetchRemoteUserscript(from rawURL: URL, completion: @escaping (Result<UserscriptItem, Error>) -> Void) {
        let targetURL = UserscriptManager.normalizeRawUserscriptURL(rawURL)
        var req = URLRequest(url: targetURL)
        req.setValue("JetBrowser/\(JBBridgeVersion())", forHTTPHeaderField: "User-Agent")
        xhrSession.dataTask(with: req) { data, resp, err in
            if let err = err {
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code),
                  let data = data,
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                let e = NSError(domain: "JetBrowser.Userscript", code: code, userInfo: [NSLocalizedDescriptionKey: "下载油猴脚本失败 (HTTP \(code))"])
                DispatchQueue.main.async { completion(.failure(e)) }
                return
            }
            let parsed = UserscriptManager.parseMetadata(from: text, sourceURL: targetURL.absoluteString)
            DispatchQueue.main.async {
                completion(.success(parsed))
            }
        }.resume()
    }

    func upsertScript(fromCode code: String, existingId: String? = nil, sourceURL: String = "") -> UserscriptItem {
        var parsed = UserscriptManager.parseMetadata(from: code, sourceURL: sourceURL)
        let now = Date().timeIntervalSince1970
        parsed.updatedAt = now

        if let existingId = existingId,
           let idx = scripts.firstIndex(where: { $0.id == existingId }) {
            parsed.id = existingId
            parsed.isEnabled = scripts[idx].isEnabled
            parsed.isBuiltIn = scripts[idx].isBuiltIn
            if parsed.sourceURL.isEmpty { parsed.sourceURL = scripts[idx].sourceURL }
            scripts[idx] = parsed
        } else if let sameIdx = scripts.firstIndex(where: { !$0.isBuiltIn && $0.name == parsed.name }) {
            parsed.id = scripts[sameIdx].id
            scripts[sameIdx] = parsed
        } else {
            scripts.append(parsed)
        }
        scriptsRevision = scriptsRevision &+ 1
        saveScripts()
        JBLog("USERSCRIPT", "Saved script '\(parsed.name)' v\(parsed.version) allFrames=\(parsed.allFrames)")
        return parsed
    }

    func setScriptEnabled(id: String, enabled: Bool) {
        guard let idx = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[idx].isEnabled = enabled
        scripts[idx].updatedAt = Date().timeIntervalSince1970
        scriptsRevision = scriptsRevision &+ 1
        saveScripts()
    }

    func deleteScript(id: String) {
        guard let idx = scripts.firstIndex(where: { $0.id == id && !$0.isBuiltIn }) else { return }
        let removed = scripts.remove(at: idx)
        if kvStore.removeValue(forKey: removed.id) != nil {
            kvRevision = kvRevision &+ 1
        }
        scriptsRevision = scriptsRevision &+ 1
        saveKV()
        saveScripts()
    }

    // MARK: - WKUserScript Generation & GM_* Runtime Injection

    func buildUserScripts(globalEnabled: Bool) -> [WKUserScript] {
        guard globalEnabled else { return [] }
        let active = scripts.filter { $0.isEnabled }
        guard !active.isEmpty else { return [] }

        var result: [WKUserScript] = [
            WKUserScript(
                source: gmRuntimeBootstrapJS(),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true,
                in: .page
            )
        ]

        for item in active {
            let wrapped = wrapUserscript(item)
            let wkTime: WKUserScriptInjectionTime = (item.runAt == .documentStart) ? .atDocumentStart : .atDocumentEnd
            result.append(WKUserScript(
                source: wrapped,
                injectionTime: wkTime,
                forMainFrameOnly: !item.allFrames,
                in: .page
            ))
        }
        return result
    }

    private func gmRuntimeBootstrapJS() -> String {
        return #"""
(function() {
  'use strict';
  if (window.__jbGMRuntimeReady) return;
  Object.defineProperty(window, '__jbGMRuntimeReady', { value: true, configurable: false, enumerable: false, writable: false });
  var pendingXHR = Object.create(null);
  var menuCallbacks = Object.create(null);
  var bridgeHandler = (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.jbUserscriptBridge) || null;
  var nativeBridgePost = (bridgeHandler && typeof bridgeHandler.postMessage === 'function')
    ? bridgeHandler.postMessage.bind(bridgeHandler)
    : null;

  Object.defineProperty(window, '__jbPostGMBridge', {
    value: function(payload) {
      if (nativeBridgePost) nativeBridgePost(payload);
    },
    configurable: false, enumerable: false, writable: false
  });

  Object.defineProperty(window, '__jbRegisterGMXHR', {
    value: function(id, handlers) { pendingXHR[id] = handlers; },
    configurable: false, enumerable: false, writable: false
  });
  Object.defineProperty(window, '__jbDeliverGMXHR', {
    value: function(id, payload) {
      var h = pendingXHR[id];
      if (!h) return;
      delete pendingXHR[id];
      if (payload && payload.error) {
        if (payload.timedOut && typeof h.ontimeout === 'function') h.ontimeout(payload);
        else if (typeof h.onerror === 'function') h.onerror(payload);
        if (typeof h.reject === 'function') h.reject(new Error(payload.error));
      } else {
        if (typeof h.onload === 'function') h.onload(payload);
        if (typeof h.resolve === 'function') h.resolve(payload);
      }
    },
    configurable: false, enumerable: false, writable: false
  });
  Object.defineProperty(window, '__jbBindMenuCallback', {
    value: function(cmdId, fn) { menuCallbacks[cmdId] = fn; },
    configurable: false, enumerable: false, writable: false
  });
  Object.defineProperty(window, '__jbInvokeMenuCommand', {
    value: function(cmdId) {
      var fn = menuCallbacks[cmdId];
      if (typeof fn === 'function') fn();
    },
    configurable: false, enumerable: false, writable: false
  });
})();
"""#
    }

    private func jsStringLiteral(_ str: String) -> String {
        if let d = try? JSONEncoder().encode(str), let s = String(data: d, encoding: .utf8) {
            return s
        }
        return "\"\""
    }

    private func wrapUserscript(_ item: UserscriptItem) -> String {
        let kvDict = kvStore[item.id] ?? [:]
        let kvJSON: String
        if let data = try? JSONSerialization.data(withJSONObject: kvDict, options: []),
           let str = String(data: data, encoding: .utf8) {
            kvJSON = str
        } else {
            kvJSON = "{}"
        }

        let matchesData = (try? JSONEncoder().encode(item.matches)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let includesData = (try? JSONEncoder().encode(item.includes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let excludesData = (try? JSONEncoder().encode(item.excludes)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let scriptIdLit = jsStringLiteral(item.id)
        let scriptNameLit = jsStringLiteral(item.name)
        let scriptVerLit = jsStringLiteral(item.version)
        let tokenLit = jsStringLiteral(bridgeSecretToken)
        let isIdle = (item.runAt == .documentIdle) ? "true" : "false"

        return """
(function(__jbToken, __jbScriptId, __jbInitialKV, __jbMatches, __jbIncludes, __jbExcludes, __jbIdle) {
  'use strict';
  var locHref = String(location.href || '');
  if (!/^https?:/i.test(locHref)) return;

  function globToRegExp(g) {
    var esc = g.replace(/[.+?^${}()|[\\]\\\\]/g, '\\\\$&').replace(/\\*/g, '.*');
    return new RegExp('^' + esc + '$', 'i');
  }
  function checkPattern(pat, isMatch) {
    if (!pat) return false;
    if (pat === '*://*/*' || pat === '<all_urls>' || pat === '*' || pat === 'http*://*') return true;
    if (!isMatch && pat.length > 2 && pat[0] === '/' && pat[pat.length - 1] === '/') {
      try { return new RegExp(pat.slice(1, -1), 'i').test(locHref); } catch (_) { return false; }
    }
    if (isMatch && pat.indexOf('://') !== -1) {
      var parts = pat.split('://');
      var sp = parts[0].toLowerCase();
      var curS = location.protocol.replace(':', '').toLowerCase();
      if (sp !== '*' && sp !== 'http*' && sp !== curS) return false;
      var rest = parts.slice(1).join('://');
      var sl = rest.indexOf('/');
      var hp = (sl === -1 ? rest : rest.slice(0, sl)).toLowerCase();
      var pp = sl === -1 ? '/*' : rest.slice(sl);
      var curH = location.hostname.toLowerCase();
      if (hp !== '*') {
        if (hp.indexOf('*.') === 0) {
          var base = hp.slice(2);
          if (curH !== base && curH.slice(-(base.length + 1)) !== '.' + base) return false;
        } else if (curH !== hp) return false;
      }
      var curP = (location.pathname || '/') + (location.search || '');
      return globToRegExp(pp).test(curP);
    }
    return globToRegExp(pat).test(locHref);
  }

  for (var ei = 0; ei < __jbExcludes.length; ei++) {
    if (checkPattern(__jbExcludes[ei], false)) return;
  }
  var matched = false;
  for (var mi = 0; mi < __jbMatches.length; mi++) {
    if (checkPattern(__jbMatches[mi], true)) { matched = true; break; }
  }
  if (!matched) {
    for (var ii = 0; ii < __jbIncludes.length; ii++) {
      if (checkPattern(__jbIncludes[ii], false)) { matched = true; break; }
    }
  }
  if (!matched) return;

  function postNative(payload) {
    try {
      payload.token = __jbToken;
      payload.scriptId = __jbScriptId;
      if (typeof window.__jbPostGMBridge === 'function') {
        window.__jbPostGMBridge(payload);
      }
    } catch (_) {}
  }

  var kvCache = Object.assign(Object.create(null), __jbInitialKV || {});

  function GM_addStyle(css) {
    var el = document.createElement('style');
    el.textContent = String(css || '');
    var parent = document.head || document.documentElement;
    if (parent) parent.appendChild(el);
    else document.addEventListener('DOMContentLoaded', function() {
      (document.head || document.documentElement).appendChild(el);
    }, { once: true });
    return el;
  }

  function GM_getValue(key, defaultValue) {
    var k = String(key);
    if (!(k in kvCache)) return defaultValue;
    try { return JSON.parse(kvCache[k]); } catch (_) { return kvCache[k]; }
  }

  function GM_setValue(key, value) {
    var k = String(key);
    var encoded = JSON.stringify(value === undefined ? null : value);
    kvCache[k] = encoded;
    postNative({ type: 'kv_set', key: k, value: encoded });
  }

  function GM_deleteValue(key) {
    var k = String(key);
    delete kvCache[k];
    postNative({ type: 'kv_del', key: k });
  }

  function GM_listValues() {
    return Object.keys(kvCache);
  }

  var menuSeq = 0;
  function GM_registerMenuCommand(caption, callback) {
    var cmdId = __jbScriptId + '_cmd_' + (++menuSeq);
    if (typeof window.__jbBindMenuCallback === 'function') {
      window.__jbBindMenuCallback(cmdId, callback);
    }
    postNative({ type: 'menu_reg', cmdId: cmdId, caption: String(caption || '脚本命令') });
    return cmdId;
  }

  function GM_setClipboard(text) {
    postNative({ type: 'clipboard', text: String(text || '') });
  }

  function GM_openInTab(url, openInBg) {
    postNative({ type: 'open_tab', url: String(url || ''), background: !!openInBg });
  }

  var xhrSeq = 0;
  function GM_xmlhttpRequest(details) {
    var d = details || {};
    var reqId = __jbScriptId + '_xhr_' + Date.now() + '_' + (++xhrSeq);
    var method = String(d.method || 'GET').toUpperCase();
    var targetURL = String(d.url || '');
    var headers = d.headers || {};
    var body = (d.data !== undefined && d.data !== null) ? String(d.data) : '';
    var timeoutMs = (typeof d.timeout === 'number' && d.timeout > 0) ? d.timeout : 20000;

    var promiseResolve, promiseReject;
    var p = new Promise(function(res, rej) { promiseResolve = res; promiseReject = rej; });
    if (typeof window.__jbRegisterGMXHR === 'function') {
      window.__jbRegisterGMXHR(reqId, {
        onload: d.onload,
        onerror: d.onerror,
        ontimeout: d.ontimeout,
        resolve: promiseResolve,
        reject: promiseReject
      });
    }
    postNative({
      type: 'xhr',
      reqId: reqId,
      method: method,
      url: targetURL,
      headers: headers,
      body: body,
      timeoutMs: timeoutMs
    });
    return { abort: function() {}, promise: p };
  }

  var GM_info = { script: { name: \(scriptNameLit), version: \(scriptVerLit) }, scriptHandler: 'JetBrowser', version: \(jsStringLiteral(JBBridgeVersion())) };
  var GM = {
    info: GM_info,
    addStyle: GM_addStyle,
    getValue: function(k, defVal) { return Promise.resolve(GM_getValue(k, defVal)); },
    setValue: function(k, v) { GM_setValue(k, v); return Promise.resolve(); },
    deleteValue: function(k) { GM_deleteValue(k); return Promise.resolve(); },
    listValues: function() { return Promise.resolve(GM_listValues()); },
    registerMenuCommand: GM_registerMenuCommand,
    setClipboard: GM_setClipboard,
    openInTab: GM_openInTab,
    xmlHttpRequest: function(d) { return GM_xmlhttpRequest(d).promise; }
  };
  var unsafeWindow = window;

  function __jbRunUserCode() {
    try {
\(item.code)
    } catch (err) {
      console.error('[JetBrowser Userscript Error]', \(scriptNameLit), err);
    }
  }

  if (__jbIdle && typeof window.requestIdleCallback === 'function') {
    window.requestIdleCallback(__jbRunUserCode, { timeout: 1200 });
  } else {
    __jbRunUserCode();
  }
})(\(tokenLit), \(scriptIdLit), \(kvJSON), \(matchesData), \(includesData), \(excludesData), \(isIdle));
"""
    }

    // MARK: - Native Message Bridge Handler

    func resetMenuCommands(for webView: WKWebView) {
        menuCommandsByWebView.removeValue(forKey: ObjectIdentifier(webView))
    }

    func removeWebView(_ webView: WKWebView) {
        menuCommandsByWebView.removeValue(forKey: ObjectIdentifier(webView))
        xhrDelegate.cancelTasks(for: webView)
    }

    func menuCommands(for webView: WKWebView?) -> [UserscriptMenuCommand] {
        guard let webView = webView else { return [] }
        return menuCommandsByWebView[ObjectIdentifier(webView)] ?? []
    }

    func invokeMenuCommand(_ cmd: UserscriptMenuCommand, on webView: WKWebView?) {
        guard let webView = webView else { return }
        webView.callAsyncJavaScript(
            "if (window.__jbInvokeMenuCommand) { window.__jbInvokeMenuCommand(cmdId); }",
            arguments: ["cmdId": cmd.id],
            in: nil,
            in: .page,
            completionHandler: nil
        )
    }

    func handleScriptMessage(
        _ message: WKScriptMessage,
        openTabHandler: @escaping (URL, Bool) -> Void
    ) {
        guard message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let token = body["token"] as? String,
              token == bridgeSecretToken,
              let scriptId = body["scriptId"] as? String,
              scripts.contains(where: { $0.id == scriptId && $0.isEnabled }),
              let type = body["type"] as? String else {
            return
        }

        switch type {
        case "kv_set":
            guard let key = body["key"] as? String,
                  let val = body["value"] as? String,
                  key.count <= 256,
                  val.utf8.count <= 262_144 else { return }
            var bucket = kvStore[scriptId] ?? [:]
            guard bucket[key] != nil || bucket.count < 200 else { return }
            if bucket[key] != val {
                kvRevision = kvRevision &+ 1
            }
            bucket[key] = val
            kvStore[scriptId] = bucket
            saveKV()

        case "kv_del":
            guard let key = body["key"] as? String else { return }
            if kvStore[scriptId]?.removeValue(forKey: key) != nil {
                kvRevision = kvRevision &+ 1
            }
            saveKV()

        case "clipboard":
            if let text = body["text"] as? String {
                UIPasteboard.general.string = text
            }

        case "open_tab":
            if let urlStr = body["url"] as? String,
               let url = URL(string: JBURLHelper.sanitizePersistedURL(urlStr)),
               let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https") {
                let inBg = (body["background"] as? Bool) ?? false
                openTabHandler(url, inBg)
            }

        case "menu_reg":
            guard let webView = message.webView,
                  let cmdId = body["cmdId"] as? String,
                  let caption = body["caption"] as? String else { return }
            let oid = ObjectIdentifier(webView)
            var list = menuCommandsByWebView[oid] ?? []
            if !list.contains(where: { $0.id == cmdId }) {
                list.append(UserscriptMenuCommand(id: cmdId, scriptId: scriptId, caption: caption))
                menuCommandsByWebView[oid] = list
            }

        case "xhr":
            guard let webView = message.webView,
                  let reqId = body["reqId"] as? String,
                  let urlStr = body["url"] as? String,
                  let url = URL(string: urlStr),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https") else {
                return
            }
            let method = (body["method"] as? String) ?? "GET"
            let headers = (body["headers"] as? [String: Any]) ?? [:]
            let reqBody = (body["body"] as? String) ?? ""
            let timeoutMs = (body["timeoutMs"] as? Double) ?? 20_000

            var req = URLRequest(url: url)
            req.httpMethod = method
            req.timeoutInterval = max(2.0, min(60.0, timeoutMs / 1000.0))
            for (hk, hv) in headers {
                req.setValue("\(hv)", forHTTPHeaderField: hk)
            }
            if !reqBody.isEmpty && method != "GET" && method != "HEAD" {
                req.httpBody = reqBody.data(using: .utf8)
            }

            let task = xhrSession.dataTask(with: req)
            xhrDelegate.register(
                task: task,
                webView: webView,
                reqId: reqId,
                originalURLString: urlStr
            )
            task.resume()

        default:
            break
        }
    }

    // MARK: - 3 Built-In Practical Userscripts

    private static func makeBuiltInScripts() -> [UserscriptItem] {
        let copyUnlockCode = #"""
// ==UserScript==
// @name         解除网页禁止复制与选中限制
// @version      1.0.1
// @description  解除常见技术社区与文库禁止选中文本及复制小尾巴劫持（不影响单页 WebApp 滚动手势）
// @match        *://*/*
// @run-at       document-end
// ==/UserScript==
GM_addStyle('article p, article pre, article code, .markdown-body p, .markdown-body pre, #content_views p, #content_views pre, .RichContent-inner p { -webkit-user-select: text !important; user-select: text !important; }');
['copy', 'cut'].forEach(function(evtName) {
  document.addEventListener(evtName, function(e) {
    var t = e.target;
    if (t && (t.isContentEditable || t.tagName === 'INPUT' || t.tagName === 'TEXTAREA')) return;
    e.stopImmediatePropagation();
  }, true);
});
"""#

        let mobileExpandCode = #"""
// ==UserScript==
// @name         移动端免跳 App 自动展开全文
// @version      1.0.1
// @description  自动展开知乎、CSDN、百家号、新浪等移动网页折叠正文并隐藏跳 App 遮罩
// @match        *://*.zhihu.com/*
// @match        *://*.csdn.net/*
// @match        *://*.baidu.com/*
// @match        *://*.sina.cn/*
// @match        *://*.163.com/*
// @match        *://*.sohu.com/*
// @run-at       document-idle
// ==/UserScript==
GM_addStyle([
  '.RichContent--unescapable.is-collapsed .RichContent-inner, #article_content, .article_content, .mainContent, .art_content, .article-body { max-height: none !important; height: auto !important; overflow: visible !important; -webkit-mask-image: none !important; mask-image: none !important; }',
  '.ContentItem-expandButton, .readall_box, .hide-article-box, .btn-readmore, .open-app-banner, .OpenInAppButton, .MobileModalWrapper { display: none !important; }'
].join('\n'));
"""#

        let pinchZoomCode = #"""
// ==UserScript==
// @name         强制允许网页双指缩放
// @version      1.0.1
// @description  移除移动端 viewport 中 user-scalable=no 与 maximum-scale=1 限制
// @match        *://*/*
// @run-at       document-end
// ==/UserScript==
var meta = document.querySelector('meta[name="viewport"]');
if (meta) {
  var c = meta.getAttribute('content') || '';
  if (/user-scalable\s*=\s*(no|0)/i.test(c) || /maximum-scale\s*=\s*1(\.0+)?\b/i.test(c)) {
    c = c.replace(/user-scalable\s*=\s*(no|0)\s*,?/gi, '')
         .replace(/maximum-scale\s*=\s*[0-9.]+\s*,?/gi, '');
    meta.setAttribute('content', (c ? c + ', ' : '') + 'user-scalable=yes, maximum-scale=5.0');
  }
}
"""#

        return [
            UserscriptItem(
                id: "builtin-unlock-copy",
                name: "解除网页禁止复制与选中限制",
                version: "1.0.1",
                summary: "解除常见文档站与技术博客禁止选中文本及剪贴板劫持",
                matches: ["*://*/*"],
                runAt: .documentEnd,
                code: copyUnlockCode,
                isEnabled: true,
                isBuiltIn: true
            ),
            UserscriptItem(
                id: "builtin-mobile-expand",
                name: "移动端免跳 App 自动展开全文",
                version: "1.0.1",
                summary: "自动展开知乎 / CSDN / 百家号 / 门户折叠正文并隐藏打开 App 遮罩",
                matches: [
                    "*://*.zhihu.com/*",
                    "*://*.csdn.net/*",
                    "*://*.baidu.com/*",
                    "*://*.sina.cn/*",
                    "*://*.163.com/*",
                    "*://*.sohu.com/*"
                ],
                runAt: .documentIdle,
                code: mobileExpandCode,
                isEnabled: true,
                isBuiltIn: true
            ),
            UserscriptItem(
                id: "builtin-pinch-zoom",
                name: "强制允许网页双指缩放",
                version: "1.0.1",
                summary: "移除移动端网页禁止双指放大阅读的 viewport 限制（WebApp 建议关闭）",
                matches: ["*://*/*"],
                runAt: .documentEnd,
                code: pinchZoomCode,
                isEnabled: false,
                isBuiltIn: true
            )
        ]
    }
}
