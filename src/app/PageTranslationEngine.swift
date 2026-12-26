import Foundation
import WebKit

// JB_TRANSLATE_DIAG_CORE_START
enum JBTranslateDiagFormatter {
    private static func nonNegativeInt(_ value: Any?) -> Int {
        if let n = value as? Int { return max(0, n) }
        if let n = value as? NSNumber { return max(0, n.intValue) }
        return 0
    }

    static func formatLine(host: String, isIncognito: Bool, payload: [String: Any]) -> String? {
        guard let mode = payload["mode"] as? String,
              mode == "bilingual" || mode == "replace" else {
            return nil
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let logHost = isIncognito ? "<incognito>" : (trimmedHost.isEmpty ? "-" : trimmedHost)
        let visited = nonNegativeInt(payload["visited"])
        let skipProtect = nonNegativeInt(payload["skipProtect"])
        let skipIframe = nonNegativeInt(payload["skipIframe"])
        let xIframe = nonNegativeInt(payload["xIframe"])
        let shadowHosts = nonNegativeInt(payload["shadowHosts"])
        let closedCand = nonNegativeInt(payload["closedCand"])
        let skipText = nonNegativeInt(payload["skipText"])
        let ioObserved = nonNegativeInt(payload["ioObserved"])
        let ioFired = nonNegativeInt(payload["ioFired"])
        let enqueued = nonNegativeInt(payload["enqueued"])
        let idMap = nonNegativeInt(payload["idMap"])
        let idMapCap = nonNegativeInt(payload["idMapCap"]) > 0 ? 1 : 0
        let rootNoTrans = nonNegativeInt(payload["rootNoTrans"]) > 0 ? 1 : 0
        return "diag host=\(logHost) mode=\(mode) visited=\(visited) skipProtect=\(skipProtect) skipIframe=\(skipIframe) xIframe=\(xIframe) shadowHosts=\(shadowHosts) closedCand=\(closedCand) skipText=\(skipText) ioObserved=\(ioObserved) ioFired=\(ioFired) enqueued=\(enqueued) idMap=\(idMap) idMapCap=\(idMapCap) rootNoTrans=\(rootNoTrans)"
    }
}
// JB_TRANSLATE_DIAG_CORE_END

// MARK: - Native Ultra-Lightweight On-Demand Page Translation Engine (<15 KB, 0 MB Idle RAM)

final class PageTranslationEngine {
    static let shared = PageTranslationEngine()
    static let messageHandlerName = "jbTranslate"

    struct TranslateError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct WebViewState {
        var isActive: Bool = false
        var mode: TranslateDisplayMode = .bilingual
        var epoch: Int = 0
        var lastErrorToastAt: TimeInterval = 0
    }

    private let stateLock = NSLock()
    private var states: [ObjectIdentifier: WebViewState] = [:]

    private let cacheLock = NSLock()
    private var memoryCache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 1500

    private lazy var urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 14.0
        cfg.timeoutIntervalForResource = 26.0
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    private static let formAllowedChars: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return cs
    }()

    private init() {}

    // MARK: - Per-WebView State Management

    func isTranslated(webView: WKWebView?) -> Bool {
        guard let webView = webView else { return false }
        stateLock.lock()
        defer { stateLock.unlock() }
        return states[ObjectIdentifier(webView)]?.isActive ?? false
    }

    func activeMode(for webView: WKWebView?, fallback: TranslateDisplayMode) -> TranslateDisplayMode {
        guard let webView = webView else { return fallback }
        stateLock.lock()
        defer { stateLock.unlock() }
        if let st = states[ObjectIdentifier(webView)], st.isActive {
            return st.mode
        }
        return fallback
    }

    func resetState(for webView: WKWebView?) {
        guard let webView = webView else { return }
        stateLock.lock()
        if var st = states[ObjectIdentifier(webView)] {
            st.isActive = false
            st.epoch &+= 1
            states[ObjectIdentifier(webView)] = st
        }
        stateLock.unlock()
    }

    func removeWebView(_ webView: WKWebView?) {
        guard let webView = webView else { return }
        stateLock.lock()
        states.removeValue(forKey: ObjectIdentifier(webView))
        stateLock.unlock()
    }

    func clearCache() {
        cacheLock.lock()
        memoryCache.removeAll()
        cacheOrder.removeAll()
        cacheLock.unlock()
    }

    // MARK: - User Actions (1-Tap Toggle, Live Mode Switch, Auto-Translate Probe)

    func toggleTranslation(
        on webView: WKWebView,
        config: BrowserConfig,
        onStateChanged: @escaping (Bool, String?) -> Void
    ) {
        if isTranslated(webView: webView) {
            restoreOriginal(on: webView) {
                onStateChanged(false, "已还原网页原文")
            }
        } else {
            activateTranslation(
                on: webView,
                mode: config.effectiveTranslateDisplayMode,
                config: config,
                silentToast: false,
                onStateChanged: onStateChanged
            )
        }
    }

    func activateTranslation(
        on webView: WKWebView,
        mode: TranslateDisplayMode,
        config: BrowserConfig,
        silentToast: Bool = false,
        onStateChanged: @escaping (Bool, String?) -> Void
    ) {
        if config.effectiveTranslateProvider == .openAICompatible {
            let apiKey = config.effectiveOpenAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if apiKey.isEmpty {
                onStateChanged(false, "请先在「设置 → 网页翻译引擎」填写 API Key，或切换为免配置通道")
                return
            }
        }

        let oid = ObjectIdentifier(webView)
        stateLock.lock()
        var st = states[oid] ?? WebViewState()
        st.epoch &+= 1
        st.isActive = true
        st.mode = mode
        let epoch = st.epoch
        states[oid] = st
        stateLock.unlock()

        let modeLit = Self.jsStringLiteral(mode.rawValue)
        let langLit = Self.jsStringLiteral(config.effectiveTranslateTargetLang.rawValue)
        let boot = Self.clientBootstrapJS
        let invokeJS = """
\(boot)
window.__jbTranslateCtl.activate(\(modeLit), \(langLit), \(epoch));
"""
        webView.evaluateJavaScript(invokeJS, in: nil, in: .page) { [weak self, weak webView] result in
            if case .failure(let err) = result {
                JBLog("TRANSLATE", "Bootstrap evaluate error: \(err.localizedDescription)")
                if let webView = webView {
                    self?.resetState(for: webView)
                }
                onStateChanged(false, "当前页面禁止脚本注入，无法执行页内翻译")
                return
            }
            let providerLabel = config.effectiveTranslateProvider.shortTitle
            let msg = silentToast ? nil : "已开启\(mode.shortTitle)翻译（\(providerLabel)）"
            onStateChanged(true, msg)
        }
    }

    func switchDisplayMode(
        on webView: WKWebView,
        to mode: TranslateDisplayMode,
        config: BrowserConfig,
        onStateChanged: @escaping (Bool, String?) -> Void
    ) {
        let oid = ObjectIdentifier(webView)
        var wasActive = false
        var epoch = 0
        stateLock.lock()
        if var st = states[oid], st.isActive {
            st.epoch &+= 1
            st.mode = mode
            epoch = st.epoch
            states[oid] = st
            wasActive = true
        }
        stateLock.unlock()

        if wasActive {
            let modeLit = Self.jsStringLiteral(mode.rawValue)
            webView.evaluateJavaScript(
                "window.__jbTranslateCtl && window.__jbTranslateCtl.setMode(\(modeLit), \(epoch));",
                in: nil,
                in: .page
            ) { _ in
                onStateChanged(true, "已切换为「\(mode.shortTitle)」模式")
            }
        } else {
            activateTranslation(
                on: webView,
                mode: mode,
                config: config,
                silentToast: false,
                onStateChanged: onStateChanged
            )
        }
    }

    func restoreOriginal(on webView: WKWebView, completion: (() -> Void)? = nil) {
        resetState(for: webView)
        webView.evaluateJavaScript(
            "window.__jbTranslateCtl && window.__jbTranslateCtl.restore();",
            in: nil,
            in: .page
        ) { _ in
            completion?()
        }
    }

    static func shouldAutoTranslate(forURL urlString: String?, config: BrowserConfig) -> Bool {
        let host = JBURLHelper.hostKey(urlString)
        if !host.isEmpty, let siteOverride = config.siteOverrides[host]?.autoTranslate {
            return siteOverride
        }
        return config.isAutoTranslateEnabled
    }

    func probeAndAutoTranslateIfNeeded(
        on webView: WKWebView,
        configProvider: @escaping () -> BrowserConfig?,
        onActivated: @escaping () -> Void
    ) {
        guard let initialConfig = configProvider() else { return }
        let isIncog = !webView.configuration.websiteDataStore.isPersistent
        let initialURL = webView.url?.absoluteString
        let host = JBURLHelper.hostKey(initialURL)
        let logHost = isIncog ? "<incognito>" : host
        let siteOverride = host.isEmpty ? nil : initialConfig.siteOverrides[host]?.autoTranslate
        guard Self.shouldAutoTranslate(forURL: initialURL, config: initialConfig) else {
            if !host.isEmpty && (initialConfig.isAutoTranslateEnabled || siteOverride != nil) {
                let ovStr = siteOverride.map { $0 ? "true" : "false" } ?? "nil"
                JBLogVerbose(
                    "TRANSLATE",
                    "Auto-probe skip host=\(logHost) global=\(initialConfig.isAutoTranslateEnabled) siteOverride=\(ovStr)"
                )
            }
            return
        }
        guard !isTranslated(webView: webView) else { return }
        if initialConfig.effectiveTranslateProvider == .openAICompatible
            && initialConfig.effectiveOpenAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }

        let oid = ObjectIdentifier(webView)
        stateLock.lock()
        let st = states[oid] ?? WebViewState()
        states[oid] = st
        let startEpoch = st.epoch
        stateLock.unlock()

        let targetLang = initialConfig.effectiveTranslateTargetLang.rawValue
        let targetLit = Self.jsStringLiteral(targetLang)
        let probeJS = """
(function(tl) {
  var root = document.documentElement;
  if (!root || !document.body) return false;
  var decl = (root.getAttribute('lang') || root.getAttribute('xml:lang') || '').toLowerCase().trim();
  var tlBase = tl.split('-')[0].toLowerCase();
  if (decl && decl.indexOf(tlBase) === 0) {
    if (tl === 'zh-CN' && (decl.indexOf('tw') !== -1 || decl.indexOf('hk') !== -1 || decl.indexOf('hant') !== -1)) {
      return true;
    }
    if (tl === 'zh-TW' && (decl.indexOf('cn') !== -1 || decl.indexOf('hans') !== -1)) {
      return true;
    }
    return false;
  }
  var sample = (document.body.innerText || '').slice(0, 1200);
  if (sample.length < 60) return false;
  var cjk = (sample.match(/[\\u4e00-\\u9fff]/g) || []).length;
  var latin = (sample.match(/[A-Za-z]/g) || []).length;
  if (tlBase === 'zh') {
    if (cjk > sample.length * 0.10) return false;
    return latin >= 48;
  }
  if (tlBase === 'en') {
    return cjk >= 24 || latin < sample.length * 0.25;
  }
  return (cjk + latin) >= 40;
})(\(targetLit));
"""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self, weak webView] in
            guard let self = self,
                  let webView = webView,
                  let latestConfig = configProvider() else { return }
            let liveURL = webView.url?.absoluteString
            let liveHost = JBURLHelper.hostKey(liveURL)
            self.stateLock.lock()
            let curEpochPre = self.states[oid]?.epoch ?? -1
            self.stateLock.unlock()
            guard curEpochPre == startEpoch,
                  liveHost == host,
                  Self.shouldAutoTranslate(forURL: liveURL, config: latestConfig),
                  !self.isTranslated(webView: webView) else {
                let logLiveHost = isIncog ? "<incognito>" : liveHost
                JBLogVerbose(
                    "TRANSLATE",
                    "Auto-probe aborted stage=pre_eval host=\(logHost) liveHost=\(logLiveHost)"
                )
                return
            }
            webView.evaluateJavaScript(probeJS, in: nil, in: .page) { [weak self, weak webView] res in
                guard let self = self,
                      let webView = webView,
                      case .success(let val) = res,
                      (val as? Bool) == true,
                      let postConfig = configProvider() else { return }
                let postURL = webView.url?.absoluteString
                let postHost = JBURLHelper.hostKey(postURL)
                let logPostHost = isIncog ? "<incognito>" : postHost
                self.stateLock.lock()
                let curEpochPost = self.states[oid]?.epoch ?? -1
                self.stateLock.unlock()
                guard curEpochPost == startEpoch,
                      postHost == host,
                      Self.shouldAutoTranslate(forURL: postURL, config: postConfig),
                      !self.isTranslated(webView: webView) else {
                    JBLogVerbose(
                        "TRANSLATE",
                        "Auto-probe aborted stage=post_eval host=\(logHost) postHost=\(logPostHost)"
                    )
                    return
                }
                let postOv = postHost.isEmpty ? nil : postConfig.siteOverrides[postHost]?.autoTranslate
                let ovStr = postOv.map { $0 ? "true" : "false" } ?? "nil"
                JBLogVerbose(
                    "TRANSLATE",
                    "Auto-probe activate host=\(logPostHost) global=\(postConfig.isAutoTranslateEnabled) siteOverride=\(ovStr)"
                )
                self.activateTranslation(
                    on: webView,
                    mode: postConfig.effectiveTranslateDisplayMode,
                    config: postConfig,
                    silentToast: true
                ) { active, _ in
                    if active {
                        onActivated()
                    }
                }
            }
        }
    }

    static func deduplicateRequests(
        _ items: [(id: Int, text: String)]
    ) -> (unique: [(id: Int, text: String)], fanout: [Int: [Int]]) {
        var textToRepId: [String: Int] = [:]
        var unique: [(id: Int, text: String)] = []
        var fanout: [Int: [Int]] = [:]
        for item in items {
            if let repId = textToRepId[item.text] {
                fanout[repId, default: []].append(item.id)
            } else {
                textToRepId[item.text] = item.id
                unique.append(item)
                fanout[item.id] = [item.id]
            }
        }
        return (unique, fanout)
    }

    // MARK: - WKScriptMessageHandler Dispatch

    func handleScriptMessage(
        _ message: WKScriptMessage,
        config: BrowserConfig,
        onStateChanged: @escaping () -> Void,
        onErrorToast: @escaping (String) -> Void
    ) {
        guard let webView = message.webView,
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            return
        }

        if action == "batch" {
            guard let epoch = body["epoch"] as? Int,
                  let rawItems = body["items"] as? [[String: Any]],
                  !rawItems.isEmpty else {
                return
            }

            let oid = ObjectIdentifier(webView)
            stateLock.lock()
            let curState = states[oid]
            stateLock.unlock()
            guard let st = curState, st.isActive, st.epoch == epoch else { return }
            let isIncognito = !webView.configuration.websiteDataStore.isPersistent

            let provider = config.effectiveTranslateProvider
            let targetLang = config.effectiveTranslateTargetLang
            let frameInfo = message.frameInfo

            var cachedDeliveries: [[String: Any]] = []
            var misses: [(id: Int, text: String)] = []

            for entry in rawItems {
                guard let id = entry["id"] as? Int,
                      let rawText = entry["text"] as? String else { continue }
                let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let key = cacheKey(provider: provider, target: targetLang, text: trimmed)
                if let hit = cachedValue(forKey: key) {
                    cachedDeliveries.append(["id": id, "text": hit, "ok": true])
                } else {
                    misses.append((id: id, text: trimmed))
                }
            }

            let dedup = Self.deduplicateRequests(misses)
            let uniqueItems = dedup.unique
            let groupedIdsByRepId = dedup.fanout

            JBLogVerbose(
                "TRANSLATE",
                "batch total=\(rawItems.count) cacheHit=\(cachedDeliveries.count) misses=\(misses.count) unique=\(uniqueItems.count)"
            )

            if !cachedDeliveries.isEmpty {
                deliverBatchResults(cachedDeliveries, epoch: epoch, to: webView, frameInfo: frameInfo)
            }
            guard !uniqueItems.isEmpty else { return }

            translateBatch(
                items: uniqueItems,
                provider: provider,
                targetLang: targetLang,
                config: config,
                bypassCacheWrite: isIncognito
            ) { [weak self, weak webView] results, firstError in
                guard let self = self, let webView = webView else { return }
                self.stateLock.lock()
                let latest = self.states[oid]
                self.stateLock.unlock()
                guard let latest = latest, latest.isActive, latest.epoch == epoch else { return }

                var payload: [[String: Any]] = []
                var succeededCount = 0
                for rep in uniqueItems {
                    let allIds = groupedIdsByRepId[rep.id] ?? [rep.id]
                    if let translated = results[rep.id], !translated.isEmpty {
                        for targetId in allIds {
                            payload.append(["id": targetId, "text": translated, "ok": true])
                        }
                        succeededCount += allIds.count
                    } else {
                        for targetId in allIds {
                            payload.append(["id": targetId, "text": "", "ok": false])
                        }
                    }
                }

                DispatchQueue.main.async { [weak self, weak webView] in
                    guard let self = self, let webView = webView else { return }
                    self.deliverBatchResults(payload, epoch: epoch, to: webView, frameInfo: frameInfo)
                    if succeededCount == 0, let err = firstError {
                        let now = Date().timeIntervalSince1970
                        var shouldToast = false
                        self.stateLock.lock()
                        if var s = self.states[oid], (now - s.lastErrorToastAt) > 6.0 {
                            s.lastErrorToastAt = now
                            self.states[oid] = s
                            shouldToast = true
                        }
                        self.stateLock.unlock()
                        if shouldToast {
                            onErrorToast(err.localizedDescription)
                        }
                    }
                    onStateChanged()
                }
            }
        } else if action == "diag" {
            guard let epoch = body["epoch"] as? Int else { return }
            let oid = ObjectIdentifier(webView)
            stateLock.lock()
            let curState = states[oid]
            stateLock.unlock()
            guard let st = curState, st.isActive, st.epoch == epoch else { return }
            guard JBLogger.shared.currentLevel() == .verbose else { return }
            let isIncognito = !webView.configuration.websiteDataStore.isPersistent
            let host = JBURLHelper.hostKey(webView.url?.absoluteString)
            if let line = JBTranslateDiagFormatter.formatLine(host: host, isIncognito: isIncognito, payload: body) {
                JBLogVerbose("TRANSLATE", line)
            }
        }
    }

    private func deliverBatchResults(
        _ items: [[String: Any]],
        epoch: Int,
        to webView: WKWebView,
        frameInfo: WKFrameInfo
    ) {
        guard !items.isEmpty else { return }
        webView.callAsyncJavaScript(
            "if (window.__jbTranslateCtl) { window.__jbTranslateCtl.applyResults(epoch, items); }",
            arguments: ["epoch": epoch, "items": items],
            in: frameInfo,
            in: .page,
            completionHandler: nil
        )
    }

    // MARK: - Settings Connectivity Probe

    func probeConnectivity(
        config: BrowserConfig,
        completion: @escaping (Result<(translated: String, elapsedMS: Int), Error>) -> Void
    ) {
        let sample = "JetBrowser native page translation engine is ready."
        let start = Date()
        let provider = config.effectiveTranslateProvider
        let target = config.effectiveTranslateTargetLang

        if provider == .openAICompatible && config.effectiveOpenAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            completion(.failure(TranslateError(message: "请先填写 OpenAI 兼容接口的 API Key")))
            return
        }

        translateBatch(
            items: [(id: 1, text: sample)],
            provider: provider,
            targetLang: target,
            config: config,
            bypassCacheWrite: true
        ) { results, firstError in
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            DispatchQueue.main.async {
                if let out = results[1], !out.isEmpty {
                    completion(.success((translated: out, elapsedMS: ms)))
                } else {
                    completion(.failure(firstError ?? TranslateError(message: "未收到有效译文响应")))
                }
            }
        }
    }

    // MARK: - Bounded Memory Cache

    private func cacheKey(provider: TranslateProvider, target: TranslateTargetLanguage, text: String) -> String {
        "\(provider.rawValue)|\(target.rawValue)|\(text)"
    }

    private func cachedValue(forKey key: String) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return memoryCache[key]
    }

    private func storeCachedValue(_ value: String, forKey key: String) {
        cacheLock.lock()
        if memoryCache[key] == nil {
            if cacheOrder.count >= maxCacheEntries {
                let dropCount = 300
                for oldKey in cacheOrder.prefix(dropCount) {
                    memoryCache.removeValue(forKey: oldKey)
                }
                cacheOrder.removeFirst(min(dropCount, cacheOrder.count))
            }
            cacheOrder.append(key)
        }
        memoryCache[key] = value
        cacheLock.unlock()
    }

    // MARK: - Dual Backend Dispatcher (Free Aggregator + OpenAI-Compatible LLM)

    private func translateBatch(
        items: [(id: Int, text: String)],
        provider: TranslateProvider,
        targetLang: TranslateTargetLanguage,
        config: BrowserConfig,
        bypassCacheWrite: Bool,
        completion: @escaping ([Int: String], Error?) -> Void
    ) {
        switch provider {
        case .freeAggregator:
            translateViaFreeAggregator(
                items: items,
                targetLang: targetLang,
                bypassCacheWrite: bypassCacheWrite,
                completion: completion
            )
        case .openAICompatible:
            translateViaOpenAICompatible(
                items: items,
                targetLang: targetLang,
                config: config,
                bypassCacheWrite: bypassCacheWrite,
                completion: completion
            )
        }
    }

    // MARK: - Channel A: Zero-Config Free Multi-Endpoint Aggregator (HTTP/2 Multiplexed)

    private func translateViaFreeAggregator(
        items: [(id: Int, text: String)],
        targetLang: TranslateTargetLanguage,
        bypassCacheWrite: Bool,
        completion: @escaping ([Int: String], Error?) -> Void
    ) {
        let resultLock = NSLock()
        var results: [Int: String] = [:]
        var capturedError: Error?
        var nextIndex = 0

        let group = DispatchGroup()
        let workerCount = min(6, items.count)

        func stepWorker() {
            resultLock.lock()
            let myIdx = nextIndex
            if myIdx < items.count {
                nextIndex += 1
            }
            resultLock.unlock()

            guard myIdx < items.count else {
                group.leave()
                return
            }

            let item = items[myIdx]
            fetchSingleFreeTranslation(text: item.text, targetLang: targetLang.rawValue) { [weak self] res in
                if let self = self {
                    switch res {
                    case .success(let translated):
                        if !bypassCacheWrite {
                            let key = self.cacheKey(provider: .freeAggregator, target: targetLang, text: item.text)
                            self.storeCachedValue(translated, forKey: key)
                        }
                        resultLock.lock()
                        results[item.id] = translated
                        resultLock.unlock()
                    case .failure(let err):
                        resultLock.lock()
                        if capturedError == nil {
                            capturedError = err
                        }
                        resultLock.unlock()
                    }
                }
                stepWorker()
            }
        }

        for _ in 0..<workerCount {
            group.enter()
            stepWorker()
        }

        group.notify(queue: .global(qos: .userInitiated)) {
            completion(results, capturedError)
        }
    }

    private func fetchSingleFreeTranslation(
        text: String,
        targetLang: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let encodedQ = text.addingPercentEncoding(withAllowedCharacters: Self.formAllowedChars) ?? text
        let tlEncoded = targetLang.addingPercentEncoding(withAllowedCharacters: Self.formAllowedChars) ?? targetLang

        // Primary Endpoint 1: translate.googleapis.com (gtx POST)
        guard let url1 = URL(string: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=\(tlEncoded)&dt=t") else {
            completion(.failure(TranslateError(message: "翻译接口地址构造失败")))
            return
        }

        var req1 = URLRequest(url: url1)
        req1.httpMethod = "POST"
        req1.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req1.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        req1.httpBody = "q=\(encodedQ)".data(using: .utf8)

        urlSession.dataTask(with: req1) { [weak self] data, resp, err in
            if err == nil,
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let data = data,
               let parsed = Self.parseGTXResponse(data),
               !parsed.isEmpty {
                completion(.success(parsed))
                return
            }
            // Fallback Endpoint 2: clients5.google.com dict-chrome-ex
            self?.fetchFallbackClients5(encodedQ: encodedQ, tlEncoded: tlEncoded, originalText: text, completion: completion)
        }.resume()
    }

    private func fetchFallbackClients5(
        encodedQ: String,
        tlEncoded: String,
        originalText: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let url2 = URL(string: "https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=auto&tl=\(tlEncoded)") else {
            completion(.failure(TranslateError(message: "备用翻译通道不可用")))
            return
        }
        var req2 = URLRequest(url: url2)
        req2.httpMethod = "POST"
        req2.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req2.httpBody = "q=\(encodedQ)".data(using: .utf8)

        urlSession.dataTask(with: req2) { [weak self] data, resp, err in
            if err == nil,
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let data = data,
               let parsed = Self.parseClients5Response(data),
               !parsed.isEmpty {
                completion(.success(parsed))
                return
            }
            // Fallback Endpoint 3: MyMemory free endpoint (works without Google routing for <= 480 chars)
            if originalText.count <= 480, let self = self {
                self.fetchFallbackMyMemory(encodedQ: encodedQ, tlEncoded: tlEncoded, completion: completion)
            } else {
                let desc = err?.localizedDescription ?? "免配置翻译通道请求超时，请检查网络或代理分流"
                completion(.failure(TranslateError(message: desc)))
            }
        }.resume()
    }

    private func fetchFallbackMyMemory(
        encodedQ: String,
        tlEncoded: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let url3 = URL(string: "https://api.mymemory.translated.net/get?q=\(encodedQ)&langpair=Autodetect|\(tlEncoded)") else {
            completion(.failure(TranslateError(message: "免配置翻译通道连接失败")))
            return
        }
        urlSession.dataTask(with: url3) { data, resp, err in
            if err == nil,
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let respData = obj["responseData"] as? [String: Any],
               let trans = (respData["translatedText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trans.isEmpty,
               !trans.uppercased().hasPrefix("MYMEMORY WARNING") {
                completion(.success(trans))
                return
            }
            completion(.failure(TranslateError(message: err?.localizedDescription ?? "翻译服务暂时不可达，请检查网络连接")))
        }.resume()
    }

    private static func parseGTXResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = root.first as? [Any] else {
            return nil
        }
        var out = ""
        for item in sentences {
            if let seg = item as? [Any], let chunk = seg.first as? String {
                out.append(chunk)
            }
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseClients5Response(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let strArr = json as? [String] {
            let joined = strArr.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        if let nested = json as? [[Any]] {
            let joined = nested.compactMap { $0.first as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        if let dict = json as? [String: Any],
           let sentences = dict["sentences"] as? [[String: Any]] {
            let joined = sentences.compactMap { $0["trans"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    // MARK: - Channel B: Custom OpenAI-Compatible Chat Completions (JSON Batched)

    private func translateViaOpenAICompatible(
        items: [(id: Int, text: String)],
        targetLang: TranslateTargetLanguage,
        config: BrowserConfig,
        bypassCacheWrite: Bool,
        completion: @escaping ([Int: String], Error?) -> Void
    ) {
        let apiKey = config.effectiveOpenAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            completion([:], TranslateError(message: "未配置 OpenAI 兼容接口 API Key"))
            return
        }
        guard let endpoint = Self.resolveChatCompletionsURL(from: config.effectiveOpenAIBaseURL) else {
            completion([:], TranslateError(message: "OpenAI Base URL 格式无效"))
            return
        }
        let model = config.effectiveOpenAIModel

        // Split into chunks of up to 10 segments per LLM call
        var chunks: [[(id: Int, text: String)]] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + 10, items.count)
            chunks.append(Array(items[idx..<end]))
            idx = end
        }

        let lock = NSLock()
        var merged: [Int: String] = [:]
        var firstErr: Error?
        let group = DispatchGroup()

        for chunk in chunks {
            group.enter()
            sendOpenAIChunk(
                chunk: chunk,
                endpoint: endpoint,
                apiKey: apiKey,
                model: model,
                targetLang: targetLang
            ) { [weak self] res in
                switch res {
                case .success(let map):
                    if !bypassCacheWrite, let self = self {
                        for item in chunk {
                            if let t = map[item.id], !t.isEmpty {
                                let k = self.cacheKey(provider: .openAICompatible, target: targetLang, text: item.text)
                                self.storeCachedValue(t, forKey: k)
                            }
                        }
                    }
                    lock.lock()
                    for (k, v) in map { merged[k] = v }
                    lock.unlock()
                case .failure(let err):
                    lock.lock()
                    if firstErr == nil { firstErr = err }
                    lock.unlock()
                }
                group.leave()
            }
        }

        group.notify(queue: .global(qos: .userInitiated)) {
            completion(merged, firstErr)
        }
    }

    private func sendOpenAIChunk(
        chunk: [(id: Int, text: String)],
        endpoint: URL,
        apiKey: String,
        model: String,
        targetLang: TranslateTargetLanguage,
        completion: @escaping (Result<[Int: String], Error>) -> Void
    ) {
        let inputItems: [[String: Any]] = chunk.enumerated().map { offset, entry in
            ["i": offset, "t": entry.text]
        }
        guard let inputData = try? JSONSerialization.data(withJSONObject: inputItems, options: []),
              let inputJSON = String(data: inputData, encoding: .utf8) else {
            completion(.failure(TranslateError(message: "序列化待翻译段落失败")))
            return
        }

        let sysPrompt = """
You are a fast, accurate webpage translator. Translate every "t" string in the input JSON array into \(targetLang.llmLanguageName). Keep code identifiers, CLI flags, URLs, product names, and numbers intact. Preserve placeholder tokens matching XJB<number>X (such as XJB0X, XJB1X) verbatim without translating, renumbering, removing, or inserting spaces inside them. Return ONLY a valid JSON array of objects in the exact format [{"i":0,"t":"translated text"}, ...] with no markdown fences and no extra commentary.
"""
        let reqObj: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": sysPrompt],
                ["role": "user", "content": inputJSON]
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: reqObj, options: []) else {
            completion(.failure(TranslateError(message: "构造请求体失败")))
            return
        }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = bodyData

        urlSession.dataTask(with: req) { data, resp, err in
            if let err = err {
                completion(.failure(TranslateError(message: "OpenAI 接口连接失败：\(err.localizedDescription)")))
                return
            }
            guard let http = resp as? HTTPURLResponse, let data = data else {
                completion(.failure(TranslateError(message: "OpenAI 接口无响应")))
                return
            }
            if !(200...299).contains(http.statusCode) {
                var apiMsg = "HTTP \(http.statusCode)"
                if let errObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let eDict = errObj["error"] as? [String: Any],
                   let msg = eDict["message"] as? String {
                    apiMsg = "HTTP \(http.statusCode): \(msg)"
                }
                completion(.failure(TranslateError(message: apiMsg)))
                return
            }

            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = root["choices"] as? [[String: Any]],
                  let firstMsg = choices.first?["message"] as? [String: Any],
                  let content = firstMsg["content"] as? String else {
                completion(.failure(TranslateError(message: "OpenAI 响应格式无法解析")))
                return
            }

            let parsedOffsets = Self.parseLLMTranslatedArray(content: content, expectedCount: chunk.count)
            guard !parsedOffsets.isEmpty else {
                completion(.failure(TranslateError(message: "模型未返回可解析的 JSON 译文数组")))
                return
            }

            var out: [Int: String] = [:]
            for (offset, text) in parsedOffsets where offset >= 0 && offset < chunk.count {
                out[chunk[offset].id] = text
            }
            completion(.success(out))
        }.resume()
    }

    static func resolveChatCompletionsURL(from rawBase: String) -> URL? {
        var trimmed = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            trimmed = "https://api.openai.com/v1"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        let lower = trimmed.lowercased()
        let finalStr: String
        if lower.hasSuffix("/chat/completions") {
            finalStr = trimmed
        } else if lower.hasSuffix("/v1") || lower.hasSuffix("/v2") || lower.hasSuffix("/v3") || lower.hasSuffix("/v4") || lower.hasSuffix("/openai") {
            finalStr = trimmed + "/chat/completions"
        } else {
            finalStr = trimmed + "/v1/chat/completions"
        }
        return URL(string: finalStr)
    }

    private static func parseLLMTranslatedArray(content: String, expectedCount: Int) -> [Int: String] {
        var cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip optional <think>...</think> blocks from reasoning models
        if let thinkStart = cleaned.range(of: "<think>"),
           let thinkEnd = cleaned.range(of: "</think>"),
           thinkStart.lowerBound < thinkEnd.upperBound {
            cleaned.removeSubrange(thinkStart.lowerBound..<thinkEnd.upperBound)
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Extract JSON array [...] or object {...}
        var candidates: [String] = [cleaned]
        if let firstBracket = cleaned.firstIndex(of: "["),
           let lastBracket = cleaned.lastIndex(of: "]"),
           firstBracket < lastBracket {
            candidates.insert(String(cleaned[firstBracket...lastBracket]), at: 0)
        }
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace < lastBrace {
            candidates.append(String(cleaned[firstBrace...lastBrace]))
        }

        for cand in candidates {
            guard let data = cand.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            var arr: [[String: Any]]?
            if let direct = json as? [[String: Any]] {
                arr = direct
            } else if let dict = json as? [String: Any] {
                arr = (dict["items"] as? [[String: Any]]) ?? (dict["translations"] as? [[String: Any]])
            }
            if let arr = arr {
                var out: [Int: String] = [:]
                for (fallbackIdx, obj) in arr.enumerated() {
                    let i = (obj["i"] as? Int) ?? (obj["id"] as? Int) ?? fallbackIdx
                    if let t = (obj["t"] as? String) ?? (obj["text"] as? String) {
                        let trimmedT = t.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedT.isEmpty {
                            out[i] = trimmedT
                        }
                    }
                }
                if !out.isEmpty { return out }
            }
        }

        // Single-item plain-text fallback
        if expectedCount == 1 && !cleaned.isEmpty && !cleaned.hasPrefix("{") && !cleaned.hasPrefix("[") {
            return [0: cleaned]
        }
        return [:]
    }

    private static func jsStringLiteral(_ raw: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [raw], options: []),
           let str = String(data: data, encoding: .utf8),
           str.count >= 2 {
            let s = str.index(after: str.startIndex)
            let e = str.index(before: str.endIndex)
            return String(str[s..<e])
        }
        return "\"\""
    }

    // MARK: - On-Demand Frontend Extractor & Bilingual / Replace Renderer (Zero innerHTML, TrustedTypes-Safe)

    static let clientBootstrapJS: String = #"""
(function() {
  if (window.__jbTranslateCtl) return;

  var REPLACE_SKIP_TAGS = {
    SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, PRE: 1, CODE: 1, KBD: 1, SAMP: 1, VAR: 1,
    SVG: 1, MATH: 1, CANVAS: 1, AUDIO: 1, VIDEO: 1, IFRAME: 1, IMG: 1, PICTURE: 1, SOURCE: 1,
    OBJECT: 1, EMBED: 1, TEXTAREA: 1, INPUT: 1, SELECT: 1
  };
  var BILINGUAL_SKIP_TAGS = {
    SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, PRE: 1, CODE: 1, KBD: 1, SAMP: 1, VAR: 1,
    SVG: 1, MATH: 1, CANVAS: 1, TEXTAREA: 1, INPUT: 1, SELECT: 1, OPTION: 1,
    BUTTON: 1, AUDIO: 1, VIDEO: 1, IFRAME: 1, IMG: 1, PICTURE: 1, SOURCE: 1,
    OBJECT: 1, EMBED: 1, TIME: 1
  };
  var HARD_MEDIA_TAGS = {
    SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, SVG: 1, MATH: 1, CANVAS: 1,
    AUDIO: 1, VIDEO: 1, IFRAME: 1, IMG: 1, PICTURE: 1, SOURCE: 1, OBJECT: 1, EMBED: 1
  };
  var BLOCK_TAGS = {
    P: 1, H1: 1, H2: 1, H3: 1, H4: 1, H5: 1, H6: 1,
    LI: 1, BLOCKQUOTE: 1, TD: 1, TH: 1, FIGCAPTION: 1, DT: 1, DD: 1, SUMMARY: 1
  };
  var INLINE_FORBIDDEN_BLOCK_TAGS = {
    P: 1, DIV: 1, LI: 1, UL: 1, OL: 1, SECTION: 1, ARTICLE: 1, TABLE: 1, TR: 1, TD: 1, TH: 1,
    H1: 1, H2: 1, H3: 1, H4: 1, H5: 1, H6: 1, HEADER: 1, FOOTER: 1, NAV: 1, MAIN: 1, ASIDE: 1,
    FORM: 1, BLOCKQUOTE: 1, PRE: 1
  };
  var PROTECT_CLOSEST =
    'pre,code,kbd,samp,var,svg,math,' +
    '[translate="no"],.notranslate,.__jb_trans_block,' +
    '[contenteditable="true"],[contenteditable=""],[contenteditable="plaintext-only"],' +
    '.monaco-editor,.cm-editor,.CodeMirror,.hljs,.prism-code,' +
    '.katex,.MathJax,.mjx-container,' +
    '.material-icons,.material-symbols-outlined,.material-symbols-rounded,.fa,.fas,.far,.fab,.octicon,.codicon,' +
    '.blob-code,.blob-code-inner,.branch-name,.commit-ref,[data-testid="commit-sha"]';
  var BILINGUAL_SKIP_CLOSEST =
    PROTECT_CLOSEST + ',nav,[role="navigation"],[role="menubar"],[role="toolbar"],button,[role="button"]';
  var COMPACT_PROTECT_SEL = '[translate="no"],.notranslate,.commit-ref,.branch-name,[data-testid="commit-sha"]';

  var MAX_OBSERVE_PER_SCAN = 400;
  var MAX_ATTRS_PER_SCAN = 120;
  var MAX_ID_MAP_SIZE = 2000;
  var MAX_PAGE_CACHE = 800;
  var PAGE_CACHE_EVICT = 200;
  var MAX_SHADOW_DEPTH = 2;
  var MAX_SELECT_OPTIONS_EAGER = 30;

  var RE_URL_PATH_EMAIL = /^(https?:\/\/|www\.|mailto:|\/[\w\-./]+|[\w.+-]+@[\w.-]+\.[a-z]{2,})$/i;
  var RE_PURE_NUM_SYM = /^#?[0-9\s.,:%$€£¥+\-*/=()[\]{}|<>#@!~^&_\\]+$/;
  var RE_SHORT_UNIT = /^\d+(\.\d+)?\s*(ms|s|m|h|d|k|M|B|KB|MB|GB|px|em|rem|%)$/i;
  var RE_VERSION = /^v?\d+\.\d+(\.\d+)?([\-+][A-Za-z0-9._-]+)?$/i;
  var RE_GIT_SHA = /^(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{7,40}$/i;
  var RE_CLI_FLAG = /^--?[a-zA-Z0-9][\w-]*$/;
  var RE_REPO_SLUG = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.-]+)*$/;
  var RE_SNAKE_CASE = /^[a-z0-9]+(_[a-z0-9]+)+$/i;
  var RE_CAMEL_CASE = /^[a-z]+[A-Z][A-Za-z0-9]*$/;
  var RE_AT_HANDLE = /^@[A-Za-z0-9_.-]+$/;

  var active = false;
  var curMode = 'bilingual';
  var curLang = 'zh-CN';
  var curEpoch = 0;
  var nextId = 1;
  var hasWeakRef = (typeof WeakRef === 'function');

  var idMap = new Map();
  var pendingQueue = [];
  var inflightByText = new Map();
  var repIdToText = new Map();
  var pageTextCache = new Map();

  var observedReplaceEls = new WeakSet();
  var replaceElToId = new WeakMap();
  var inlineClaimedEls = new WeakSet();
  var claimedTextNodes = new WeakSet();
  var processedTextNodes = new WeakSet();
  var inflightTextNodes = new WeakSet();

  var origTextMap = new WeakMap();
  var lastWrittenTextMap = new WeakMap();
  var modifiedTextSet = new WeakSet();
  var modifiedTextRefs = [];

  var origAttrMap = new WeakMap();
  var lastWrittenAttrMap = new WeakMap();
  var processedAttrMap = new WeakMap();
  var inflightAttrMap = new WeakMap();
  var modifiedAttrSet = new WeakSet();
  var modifiedAttrRefs = [];

  var inlineFallbackCount = 0;

  var flushTimer = null;
  var io = null;
  var mo = null;
  var rescanTimer = null;
  var scanContinueTimer = null;
  var scrollContinueTimer = null;
  var pendingRescan = false;
  var pendingPrune = false;
  var hasMoreUnscanned = false;
  var scrollListenerBound = false;

  var diag = {
    visited: 0,
    skipProtect: 0,
    shadowHosts: 0,
    closedCand: 0,
    skipText: 0,
    ioObserved: 0,
    ioFired: 0,
    enqueued: 0,
    idMapCap: 0
  };
  var diagTimer = null;

  function resetDiagCounters() {
    diag.visited = 0;
    diag.skipProtect = 0;
    diag.shadowHosts = 0;
    diag.closedCand = 0;
    diag.skipText = 0;
    diag.ioObserved = 0;
    diag.ioFired = 0;
    diag.enqueued = 0;
    diag.idMapCap = 0;
  }

  function wrapNodeRef(node) {
    return hasWeakRef ? new WeakRef(node) : node;
  }

  function unwrapNodeRef(entry) {
    if (!entry) return null;
    return hasWeakRef ? entry.deref() : entry;
  }

  function releaseCandidateNode(el) {
    if (!el) return;
    try { if (io) io.unobserve(el); } catch (_) {}
    if (curMode === 'bilingual') {
      try {
        el.removeAttribute('data-jb-tid');
        el.removeAttribute('data-jb-inflight');
      } catch (_) {}
    } else {
      replaceElToId.delete(el);
    }
  }

  function pruneDetachedIds(force) {
    if (!force && idMap.size <= 48) return;
    idMap.forEach(function(entry, tid) {
      var el = unwrapNodeRef(entry);
      if (!el || !el.isConnected) {
        idMap.delete(tid);
        releaseCandidateNode(el);
      }
    });
  }

  function ensureStyle() {
    if (document.getElementById('__jb_trans_style')) return;
    var st = document.createElement('style');
    st.id = '__jb_trans_style';
    st.textContent =
      '.__jb_trans_block {' +
      '  display: block;' +
      '  margin-top: 5px;' +
      '  padding: 5px 9px;' +
      '  border-left: 2.5px solid rgba(10, 132, 255, 0.60);' +
      '  background: rgba(10, 132, 255, 0.06);' +
      '  border-radius: 3px 8px 8px 3px;' +
      '  font-size: 0.94em;' +
      '  line-height: 1.56;' +
      '  font-weight: normal;' +
      '  color: inherit;' +
      '  opacity: 0.95;' +
      '  word-break: break-word;' +
      '  text-align: start;' +
      '}' +
      '@media (prefers-color-scheme: dark) {' +
      '  .__jb_trans_block {' +
      '    border-left-color: rgba(64, 156, 255, 0.72);' +
      '    background: rgba(64, 156, 255, 0.11);' +
      '  }' +
      '}' +
      '[data-jb-flex-wrap="1"] { flex-wrap: wrap !important; }' +
      '[data-jb-flex-wrap="1"] > .__jb_trans_block { flex-basis: 100%; }';
    (document.head || document.documentElement).appendChild(st);
  }

  function removeStyle() {
    var st = document.getElementById('__jb_trans_style');
    if (st && st.parentNode) st.parentNode.removeChild(st);
  }

  function getPageCache(trimmed) {
    return pageTextCache.get(curLang + '|' + trimmed);
  }

  function setPageCache(trimmed, translated) {
    var key = curLang + '|' + trimmed;
    if (!pageTextCache.has(key) && pageTextCache.size >= MAX_PAGE_CACHE) {
      var it = pageTextCache.keys();
      for (var c = 0; c < PAGE_CACHE_EVICT; c++) {
        var step = it.next();
        if (step.done) break;
        pageTextCache.delete(step.value);
      }
    }
    pageTextCache.set(key, translated);
  }

  function isProtectedSelf(el) {
    if (!el || el.nodeType !== 1) return false;
    try {
      return !!(el.matches && el.matches(PROTECT_CLOSEST));
    } catch (_) {
      return false;
    }
  }

  function isProtectedElement(el) {
    if (!el || el.nodeType !== 1) return false;
    try {
      return !!(el.closest && el.closest(PROTECT_CLOSEST));
    } catch (_) {
      return isProtectedSelf(el);
    }
  }

  function shouldTranslateText(txt, mode, isHeading) {
    if (!txt) return false;
    var m = mode || curMode;
    var minLen = (m === 'replace') ? 2 : (isHeading ? 3 : 6);
    if (txt.length < minLen || txt.length > 2600) return false;

    if (RE_URL_PATH_EMAIL.test(txt)) return false;
    if (RE_PURE_NUM_SYM.test(txt)) return false;
    if (RE_SHORT_UNIT.test(txt)) return false;
    if (RE_VERSION.test(txt)) return false;
    if (RE_GIT_SHA.test(txt)) return false;
    if (RE_CLI_FLAG.test(txt)) return false;
    if (RE_REPO_SLUG.test(txt)) return false;
    if (RE_SNAKE_CASE.test(txt)) return false;
    if (RE_CAMEL_CASE.test(txt)) return false;
    if (RE_AT_HANDLE.test(txt)) return false;

    var cjk = (txt.match(/[\u4e00-\u9fff]/g) || []).length;
    var kana = (txt.match(/[\u3040-\u30FF]/g) || []).length;
    var hangul = (txt.match(/[\uAC00-\uD7AF]/g) || []).length;
    var letters = (txt.match(/[A-Za-z\u00C0-\u024F\u0400-\u04FF\u3040-\u30FF\uAC00-\uD7AF]/g) || []).length;
    var total = cjk + letters;
    if (total < 2) return false;

    if ((curLang === 'zh-CN' || curLang === 'zh-TW') && cjk > total * 0.55) return false;
    if (curLang === 'en' && cjk === 0 && /^[\x00-\x7F\u2000-\u206F]+$/.test(txt)) return false;
    if (curLang === 'ja' && kana > 0 && (cjk + kana) > total * 0.55) return false;
    if (curLang === 'ko' && hangul > 0 && hangul > total * 0.55) return false;
    return true;
  }

  function recordModifiedTextNode(tn, origVal, writtenVal) {
    if (!origTextMap.has(tn)) {
      origTextMap.set(tn, origVal);
    }
    lastWrittenTextMap.set(tn, writtenVal);
    if (!modifiedTextSet.has(tn)) {
      modifiedTextSet.add(tn);
      modifiedTextRefs.push(wrapNodeRef(tn));
    }
  }

  function recordModifiedAttr(el, attrName, origVal, writtenVal) {
    var origBucket = origAttrMap.get(el);
    if (!origBucket) {
      origBucket = new Map();
      origAttrMap.set(el, origBucket);
    }
    if (!origBucket.has(attrName)) {
      origBucket.set(attrName, origVal);
    }
    var lastBucket = lastWrittenAttrMap.get(el);
    if (!lastBucket) {
      lastBucket = new Map();
      lastWrittenAttrMap.set(el, lastBucket);
    }
    lastBucket.set(attrName, writtenVal);
    if (!modifiedAttrSet.has(el)) {
      modifiedAttrSet.add(el);
      modifiedAttrRefs.push(wrapNodeRef(el));
    }
  }

  function getAttrFlagSet(weakMap, el, create) {
    var s = weakMap.get(el);
    if (!s && create) {
      s = new Set();
      weakMap.set(el, s);
    }
    return s;
  }

  function isInteractiveControl(el) {
    if (!el || el.nodeType !== 1) return false;
    var tag = el.tagName;
    if (tag === 'BUTTON' || tag === 'A' || tag === 'SUMMARY') return true;
    var role = el.getAttribute && el.getAttribute('role');
    return role === 'button';
  }

  function hasVisibleTextOutsideMedia(el) {
    var stack = [el];
    while (stack.length > 0) {
      var node = stack.pop();
      for (var c = node.firstChild; c; c = c.nextSibling) {
        if (c.nodeType === 3) {
          if (c.nodeValue && c.nodeValue.trim().length > 0) return true;
        } else if (c.nodeType === 1) {
          if (!HARD_MEDIA_TAGS[c.tagName]) {
            stack.push(c);
          }
        }
      }
    }
    return false;
  }

  function getTranslatableAttrs(el) {
    if (!el || el.nodeType !== 1) return null;
    var tag = el.tagName;
    var names = null;
    if (tag === 'INPUT' || tag === 'TEXTAREA') {
      names = ['placeholder', 'title', 'aria-label'];
    } else if (tag === 'SELECT') {
      names = ['title', 'aria-label'];
    } else if (isInteractiveControl(el)) {
      names = ['title'];
      if (!hasVisibleTextOutsideMedia(el)) {
        names.push('aria-label');
      }
    } else {
      return null;
    }
    var out = [];
    var doneSet = processedAttrMap.get(el);
    var flySet = inflightAttrMap.get(el);
    for (var i = 0; i < names.length; i++) {
      var attr = names[i];
      if ((doneSet && doneSet.has(attr)) || (flySet && flySet.has(attr))) continue;
      if (!el.hasAttribute || !el.hasAttribute(attr)) continue;
      var raw = el.getAttribute(attr);
      if (!raw) continue;
      var trimmed = raw.trim();
      if (shouldTranslateText(trimmed, 'replace', false)) {
        out.push({ attr: attr, orig: raw, trimmed: trimmed });
      }
    }
    return out.length > 0 ? out : null;
  }

  function hasTranslatableAttr(el) {
    return getTranslatableAttrs(el) !== null;
  }

  function hasDirectTranslatableText(el) {
    for (var c = el.firstChild; c; c = c.nextSibling) {
      if (c.nodeType === 3 && c.nodeValue) {
        var trimmed = c.nodeValue.trim();
        if (trimmed.length >= 2) {
          if (shouldTranslateText(trimmed, 'replace', false)) {
            return true;
          }
          diag.skipText++;
        }
      }
    }
    return false;
  }

  function hasForbiddenBlockDescendant(el) {
    var stack = [];
    for (var i = 0; i < el.children.length; i++) {
      stack.push(el.children[i]);
    }
    while (stack.length > 0) {
      var ch = stack.pop();
      if (INLINE_FORBIDDEN_BLOCK_TAGS[ch.tagName]) return true;
      if (ch.children) {
        for (var j = 0; j < ch.children.length; j++) {
          stack.push(ch.children[j]);
        }
      }
    }
    return false;
  }

  function isCompactOrProtectedInlineChild(ch) {
    if (!ch || ch.nodeType !== 1) return false;
    var tag = ch.tagName;
    if (tag === 'CODE' || tag === 'KBD' || tag === 'SAMP' || tag === 'VAR' || tag === 'A') {
      return true;
    }
    if (tag && tag.indexOf('-') !== -1) return true;
    try {
      if (ch.matches && ch.matches(COMPACT_PROTECT_SEL)) return true;
    } catch (_) {}
    return false;
  }

  function buildInlineSentencePlan(el) {
    if (!el || el.nodeType !== 1) return null;
    if (el === document.body || el === document.documentElement) return null;
    if (inlineClaimedEls.has(el)) return null;
    if (REPLACE_SKIP_TAGS[el.tagName] || isProtectedElement(el)) return null;
    if (!el.children || el.children.length < 1 || el.children.length > 4) return null;
    if (hasForbiddenBlockDescendant(el)) return null;

    var inlineCount = 0;
    var hasCompactProtected = false;
    var hasTranslatableDirectText = false;
    var slots = [{ nodes: [], origJoined: '' }];
    var directTextNodes = [];
    var parts = [];

    for (var c = el.firstChild; c; c = c.nextSibling) {
      if (c.nodeType === 3) {
        if (claimedTextNodes.has(c) || processedTextNodes.has(c) || inflightTextNodes.has(c)) {
          return null;
        }
        var v = c.nodeValue || '';
        slots[inlineCount].nodes.push(c);
        slots[inlineCount].origJoined += v;
        directTextNodes.push(c);
        parts.push(v);
        var trimmedV = v.trim();
        if (trimmedV.length >= 2 && shouldTranslateText(trimmedV, 'replace', false)) {
          hasTranslatableDirectText = true;
        }
      } else if (c.nodeType === 1) {
        if (c.tagName === 'SCRIPT' || c.tagName === 'STYLE' || c.tagName === 'NOSCRIPT' || c.tagName === 'TEMPLATE') {
          return null;
        }
        if (isCompactOrProtectedInlineChild(c)) {
          hasCompactProtected = true;
        }
        parts.push('XJB' + inlineCount + 'X');
        inlineCount++;
        slots.push({ nodes: [], origJoined: '' });
      }
    }

    if (inlineCount < 1 || inlineCount > 4) return null;
    if (!hasCompactProtected || !hasTranslatableDirectText) return null;

    var joined = parts.join('').replace(/\s+/g, ' ').trim();
    if (!joined || joined.length < 3 || joined.length > 2600) return null;

    return {
      el: el,
      placeholderCount: inlineCount,
      slots: slots,
      directTextNodes: directTextNodes,
      text: joined
    };
  }

  function applyInlineTranslation(task, translated) {
    var el = unwrapNodeRef(task.elRef);
    if (!el || !el.isConnected) return false;

    var k = task.placeholderCount;
    var re = /xjb(\d+)x/gi;
    var matches = [];
    var m;
    while ((m = re.exec(translated)) !== null) {
      matches.push({ idx: parseInt(m[1], 10), start: m.index, end: m.index + m[0].length });
    }

    var valid = (matches.length === k);
    if (valid) {
      for (var p = 0; p < k; p++) {
        if (matches[p].idx !== p) {
          valid = false;
          break;
        }
      }
    }

    var rawSegs = [];
    if (valid) {
      rawSegs.push(translated.slice(0, matches[0].start));
      for (var q = 1; q < k; q++) {
        rawSegs.push(translated.slice(matches[q - 1].end, matches[q].start));
      }
      rawSegs.push(translated.slice(matches[k - 1].end));

      for (var s = 0; s <= k; s++) {
        if (/xjb\s*\d*\s*x/i.test(rawSegs[s])) {
          valid = false;
          break;
        }
        var trimmedSeg = rawSegs[s].trim();
        var slot = task.slots[s];
        if (trimmedSeg.length > 0) {
          if (!slot || slot.nodes.length === 0) {
            valid = false;
            break;
          }
          var headNode = unwrapNodeRef(slot.nodes[0]);
          if (!headNode || !headNode.isConnected) {
            valid = false;
            break;
          }
        }
      }
    }

    if (!valid) {
      inlineFallbackCount++;
      for (var d = 0; d < task.directTextRefs.length; d++) {
        var dtn = unwrapNodeRef(task.directTextRefs[d]);
        if (dtn) {
          claimedTextNodes.delete(dtn);
          if (dtn.isConnected) {
            enqueueTextNode(dtn);
          }
        }
      }
      return false;
    }

    for (var j = 0; j <= k; j++) {
      var sl = task.slots[j];
      if (!sl || sl.nodes.length === 0) continue;
      var rawSeg = rawSegs[j];
      var trimmedOut = rawSeg.trim();
      var firstTn = unwrapNodeRef(sl.nodes[0]);
      if (!firstTn || !firstTn.isConnected) continue;

      if (trimmedOut.length === 0) {
        if (sl.origJoined.trim().length === 0) {
          continue;
        }
        var blankVal = (j > 0 && j < k && rawSeg.length > 0) ? ' ' : '';
        var origFirstBlank = firstTn.nodeValue || '';
        firstTn.nodeValue = blankVal;
        recordModifiedTextNode(firstTn, origFirstBlank, blankVal);
      } else {
        var lead = '';
        if (j === 0) {
          var ml = sl.origJoined.match(/^(\s*)/);
          lead = ml ? ml[1] : '';
        } else if (/^\s/.test(rawSeg) || /^\s/.test(sl.origJoined)) {
          lead = ' ';
        }
        var trail = '';
        if (j === k) {
          if (sl.origJoined.trim().length > 0) {
            var mt = sl.origJoined.match(/(\s*)$/);
            trail = mt ? mt[1] : '';
          } else if (/\s$/.test(rawSeg)) {
            trail = ' ';
          }
        } else if (/\s$/.test(rawSeg) || /\s$/.test(sl.origJoined)) {
          trail = ' ';
        }
        var finalSeg = lead + trimmedOut + trail;
        var origFirst = firstTn.nodeValue || '';
        firstTn.nodeValue = finalSeg;
        recordModifiedTextNode(firstTn, origFirst, finalSeg);
      }

      for (var u = 1; u < sl.nodes.length; u++) {
        var extraTn = unwrapNodeRef(sl.nodes[u]);
        if (extraTn && extraTn.isConnected && extraTn.nodeValue !== '') {
          var origExtra = extraTn.nodeValue || '';
          extraTn.nodeValue = '';
          recordModifiedTextNode(extraTn, origExtra, '');
        }
      }
    }

    for (var f = 0; f < task.directTextRefs.length; f++) {
      var ftn = unwrapNodeRef(task.directTextRefs[f]);
      if (ftn) {
        processedTextNodes.add(ftn);
      }
    }
    return true;
  }

  function isTaskConnected(task) {
    if (task.kind === 'text') {
      var tn = unwrapNodeRef(task.nodeRef);
      return !!(tn && tn.isConnected);
    }
    var el = unwrapNodeRef(task.elRef);
    return !!(el && el.isConnected);
  }

  function applyTaskTranslation(task, translated) {
    if (task.kind === 'text') {
      var tn = unwrapNodeRef(task.nodeRef);
      if (!tn) return false;
      inflightTextNodes.delete(tn);
      if (!tn.isConnected) return false;
      var curVal = tn.nodeValue || '';
      var mLead = curVal.match(/^(\s*)/);
      var mTrail = curVal.match(/(\s*)$/);
      var finalVal = (mLead ? mLead[1] : '') + translated + (mTrail ? mTrail[1] : '');
      tn.nodeValue = finalVal;
      recordModifiedTextNode(tn, curVal, finalVal);
      processedTextNodes.add(tn);
      return true;
    }

    if (task.kind === 'inline') {
      return applyInlineTranslation(task, translated);
    }

    if (task.kind === 'attr') {
      var ael = unwrapNodeRef(task.elRef);
      if (!ael) return false;
      var flySet = inflightAttrMap.get(ael);
      if (flySet) flySet.delete(task.attr);
      if (!ael.isConnected) return false;
      var curAttr = ael.getAttribute(task.attr);
      if (curAttr === null) return false;
      ael.setAttribute(task.attr, translated);
      recordModifiedAttr(ael, task.attr, curAttr, translated);
      getAttrFlagSet(processedAttrMap, ael, true).add(task.attr);
      return true;
    }

    if (task.kind === 'bilingual') {
      var bel = unwrapNodeRef(task.elRef);
      if (task.tid) idMap.delete(task.tid);
      if (!bel || !bel.isConnected) return false;
      bel.removeAttribute('data-jb-inflight');
      var existing = null;
      for (var k = 0; k < bel.children.length; k++) {
        if (bel.children[k].classList && bel.children[k].classList.contains('__jb_trans_block')) {
          existing = bel.children[k];
          break;
        }
      }
      if (!existing) {
        existing = document.createElement('span');
        existing.className = '__jb_trans_block';
        existing.setAttribute('translate', 'no');
        var cs = window.getComputedStyle ? window.getComputedStyle(bel) : null;
        if (cs && (cs.display === 'flex' || cs.display === 'inline-flex') && cs.flexDirection === 'row') {
          bel.setAttribute('data-jb-flex-wrap', '1');
        }
        bel.appendChild(existing);
      }
      existing.textContent = translated;
      bel.setAttribute('data-jb-translated', '1');
      bel.removeAttribute('data-jb-tid');
      return true;
    }
    return false;
  }

  function releaseFailedTask(task) {
    if (task.kind === 'text') {
      var tn = unwrapNodeRef(task.nodeRef);
      if (tn) inflightTextNodes.delete(tn);
      return;
    }
    if (task.kind === 'inline') {
      var iel = unwrapNodeRef(task.elRef);
      if (iel) inlineClaimedEls.delete(iel);
      for (var i = 0; i < task.directTextRefs.length; i++) {
        var dtn = unwrapNodeRef(task.directTextRefs[i]);
        if (dtn) claimedTextNodes.delete(dtn);
      }
      return;
    }
    if (task.kind === 'attr') {
      var ael = unwrapNodeRef(task.elRef);
      if (ael) {
        var flySet = inflightAttrMap.get(ael);
        if (flySet) flySet.delete(task.attr);
      }
      return;
    }
    if (task.kind === 'bilingual') {
      var bel = unwrapNodeRef(task.elRef);
      if (task.tid) idMap.delete(task.tid);
      if (bel) {
        bel.removeAttribute('data-jb-inflight');
        bel.removeAttribute('data-jb-tid');
      }
    }
  }

  function submitTranslationTask(trimmedText, task) {
    if (!active || !trimmedText) return;
    diag.enqueued++;
    var cached = getPageCache(trimmedText);
    if (cached !== undefined) {
      applyTaskTranslation(task, cached);
      return;
    }

    var existing = inflightByText.get(trimmedText);
    if (existing) {
      existing.tasks.push(task);
      return;
    }

    var repId = nextId++;
    inflightByText.set(trimmedText, { repId: repId, text: trimmedText, tasks: [task] });
    repIdToText.set(repId, trimmedText);
    pendingQueue.push({ id: repId, text: trimmedText });
    if (!flushTimer) {
      flushTimer = setTimeout(flushPending, 65);
    }
  }

  function enqueueTextNode(tn) {
    if (!active || !tn || tn.nodeType !== 3 || !tn.isConnected) return;
    if (claimedTextNodes.has(tn) || processedTextNodes.has(tn) || inflightTextNodes.has(tn)) return;
    var parent = tn.parentNode;
    if (parent && parent.nodeType === 1) {
      if (REPLACE_SKIP_TAGS[parent.tagName] || isProtectedElement(parent)) return;
    }
    var raw = tn.nodeValue || '';
    var trimmed = raw.trim();
    if (!shouldTranslateText(trimmed, 'replace', false)) return;

    inflightTextNodes.add(tn);
    submitTranslationTask(trimmed, {
      kind: 'text',
      nodeRef: wrapNodeRef(tn)
    });
  }

  function enqueueInlineContainer(el) {
    var plan = buildInlineSentencePlan(el);
    if (!plan) return false;

    inlineClaimedEls.add(el);
    var wrappedSlots = [];
    for (var i = 0; i < plan.slots.length; i++) {
      var sl = plan.slots[i];
      var nodeRefs = [];
      for (var j = 0; j < sl.nodes.length; j++) {
        nodeRefs.push(wrapNodeRef(sl.nodes[j]));
      }
      wrappedSlots.push({ nodes: nodeRefs, origJoined: sl.origJoined });
    }
    var directRefs = [];
    for (var d = 0; d < plan.directTextNodes.length; d++) {
      claimedTextNodes.add(plan.directTextNodes[d]);
      directRefs.push(wrapNodeRef(plan.directTextNodes[d]));
    }

    submitTranslationTask(plan.text, {
      kind: 'inline',
      elRef: wrapNodeRef(el),
      placeholderCount: plan.placeholderCount,
      slots: wrappedSlots,
      directTextRefs: directRefs
    });
    return true;
  }

  function enqueueNamedAttr(el, attrName) {
    if (!active || !el || !el.isConnected || !attrName || isProtectedElement(el)) return false;
    var doneSet = processedAttrMap.get(el);
    var flySet = inflightAttrMap.get(el);
    if ((doneSet && doneSet.has(attrName)) || (flySet && flySet.has(attrName))) return false;
    if (!el.hasAttribute || !el.hasAttribute(attrName)) return false;
    var raw = el.getAttribute(attrName);
    if (!raw) return false;
    var trimmed = raw.trim();
    if (!shouldTranslateText(trimmed, 'replace', false)) return false;
    getAttrFlagSet(inflightAttrMap, el, true).add(attrName);
    submitTranslationTask(trimmed, {
      kind: 'attr',
      elRef: wrapNodeRef(el),
      attr: attrName
    });
    return true;
  }

  function enqueueAttrs(el) {
    if (!active || !el || !el.isConnected || isProtectedElement(el)) return;
    var items = getTranslatableAttrs(el);
    if (!items) return;
    for (var i = 0; i < items.length; i++) {
      enqueueNamedAttr(el, items[i].attr);
    }
  }

  function getAllSelectOptions(selectEl) {
    if (!selectEl) return [];
    if (selectEl.options && typeof selectEl.options.length === 'number') {
      return selectEl.options;
    }
    return selectEl.querySelectorAll ? selectEl.querySelectorAll('option') : [];
  }

  function getTargetSelectOptions(selectEl) {
    var opts = getAllSelectOptions(selectEl);
    var len = opts ? opts.length : 0;
    if (len === 0) return [];
    var out = [];
    if (len <= MAX_SELECT_OPTIONS_EAGER) {
      for (var i = 0; i < len; i++) {
        if (opts[i]) out.push(opts[i]);
      }
      return out;
    }
    if (selectEl.multiple) {
      for (var m = 0; m < len && out.length < 5; m++) {
        if (opts[m] && opts[m].selected === true) {
          out.push(opts[m]);
        }
      }
      return out;
    }
    var idx = (typeof selectEl.selectedIndex === 'number' && selectEl.selectedIndex >= 0 && selectEl.selectedIndex < len)
      ? selectEl.selectedIndex
      : 0;
    return opts[idx] ? [opts[idx]] : [];
  }

  function hasTranslatableSelectContent(selectEl) {
    if (!selectEl || selectEl.tagName !== 'SELECT' || isProtectedElement(selectEl)) return false;
    var allOpts = getAllSelectOptions(selectEl);
    var total = allOpts ? allOpts.length : 0;
    var targets = getTargetSelectOptions(selectEl);
    for (var i = 0; i < targets.length; i++) {
      var opt = targets[i];
      if (!opt || !opt.hasAttribute || !opt.hasAttribute('value') || isProtectedElement(opt)) continue;
      var lbl = opt.hasAttribute('label') ? (opt.getAttribute('label') || '').trim() : '';
      if (lbl.length > 0) {
        if (shouldTranslateText(lbl, 'replace', false)) return true;
      } else if (hasDirectTranslatableText(opt)) {
        return true;
      }
    }
    if (total <= MAX_SELECT_OPTIONS_EAGER && selectEl.querySelectorAll) {
      var groups = selectEl.querySelectorAll('optgroup');
      for (var g = 0; g < groups.length; g++) {
        var grp = groups[g];
        if (!grp || isProtectedElement(grp) || !grp.hasAttribute || !grp.hasAttribute('label')) continue;
        var glbl = (grp.getAttribute('label') || '').trim();
        if (glbl.length > 0 && shouldTranslateText(glbl, 'replace', false)) return true;
      }
    }
    return false;
  }

  function enqueueSelectOptions(selectEl) {
    if (!active || !selectEl || !selectEl.isConnected || isProtectedElement(selectEl)) return;
    var allOpts = getAllSelectOptions(selectEl);
    var total = allOpts ? allOpts.length : 0;
    var targets = getTargetSelectOptions(selectEl);
    for (var i = 0; i < targets.length; i++) {
      var opt = targets[i];
      if (!opt || !opt.isConnected || isProtectedElement(opt)) continue;
      if (!opt.hasAttribute || !opt.hasAttribute('value')) continue;
      var lbl = opt.hasAttribute('label') ? (opt.getAttribute('label') || '').trim() : '';
      if (lbl.length > 0) {
        enqueueNamedAttr(opt, 'label');
      } else {
        for (var c = opt.firstChild; c; c = c.nextSibling) {
          if (c.nodeType === 3) {
            enqueueTextNode(c);
          }
        }
      }
    }
    if (total <= MAX_SELECT_OPTIONS_EAGER && selectEl.querySelectorAll) {
      var groups = selectEl.querySelectorAll('optgroup');
      for (var g = 0; g < groups.length; g++) {
        var grp = groups[g];
        if (!grp || !grp.isConnected || isProtectedElement(grp)) continue;
        if (grp.hasAttribute && grp.hasAttribute('label')) {
          var glbl = (grp.getAttribute('label') || '').trim();
          if (glbl.length > 0) {
            enqueueNamedAttr(grp, 'label');
          }
        }
      }
    }
  }

  function walkReplaceSubtree(rootNode, depth) {
    if (!active || !rootNode || depth > MAX_SHADOW_DEPTH) return;
    if (document.createTreeWalker) {
      var walker = document.createTreeWalker(rootNode, 4, null);
      var tn;
      while ((tn = walker.nextNode())) {
        if (claimedTextNodes.has(tn) || processedTextNodes.has(tn) || inflightTextNodes.has(tn)) {
          continue;
        }
        var p = tn.parentNode;
        if (p && p.nodeType === 1) {
          if (REPLACE_SKIP_TAGS[p.tagName] || p.tagName === 'OPTION' || (p.closest && p.closest('select')) || isProtectedElement(p)) continue;
          if (p !== rootNode && !inlineClaimedEls.has(p) && buildInlineSentencePlan(p)) {
            enqueueInlineContainer(p);
            if (claimedTextNodes.has(tn)) continue;
          }
        }
        enqueueTextNode(tn);
      }
    }

    if (depth < MAX_SHADOW_DEPTH) {
      var stack = [];
      for (var c = rootNode.firstChild; c; c = c.nextSibling) {
        if (c.nodeType === 1) stack.push(c);
      }
      while (stack.length > 0) {
        var cur = stack.pop();
        if (HARD_MEDIA_TAGS[cur.tagName] || REPLACE_SKIP_TAGS[cur.tagName] || isProtectedSelf(cur)) continue;
        if (cur.shadowRoot) {
          walkReplaceSubtree(cur.shadowRoot, depth + 1);
        }
        if (cur.children) {
          for (var j = cur.children.length - 1; j >= 0; j--) {
            stack.push(cur.children[j]);
          }
        }
      }
    }
  }

  function processReplaceElement(el) {
    if (!active || !el || !el.isConnected) return;
    var obsId = replaceElToId.get(el);
    if (obsId !== undefined) {
      idMap.delete(obsId);
      replaceElToId.delete(el);
    }
    if (isProtectedElement(el)) return;

    enqueueAttrs(el);

    if (el.tagName === 'SELECT') {
      enqueueSelectOptions(el);
      return;
    }

    if (REPLACE_SKIP_TAGS[el.tagName]) return;

    if (el.shadowRoot) {
      walkReplaceSubtree(el.shadowRoot, 1);
    }

    enqueueInlineContainer(el);
    walkReplaceSubtree(el, 0);
  }

  function observeReplaceElement(el) {
    if (!el || observedReplaceEls.has(el)) return false;
    if (idMap.size >= MAX_ID_MAP_SIZE) {
      pruneDetachedIds(true);
      if (idMap.size >= MAX_ID_MAP_SIZE) return false;
    }
    observedReplaceEls.add(el);
    var oid = nextId++;
    replaceElToId.set(el, oid);
    idMap.set(oid, wrapNodeRef(el));
    if (io) {
      io.observe(el);
      diag.ioObserved++;
    }
    return true;
  }

  function scheduleScanContinuation(hasMore) {
    if (!hasMore) {
      hasMoreUnscanned = false;
      return;
    }
    if (idMap.size < MAX_ID_MAP_SIZE) {
      hasMoreUnscanned = false;
      if (!scanContinueTimer) {
        scanContinueTimer = setTimeout(function() {
          scanContinueTimer = null;
          if (active) collectCandidates(document.body || document.documentElement);
        }, 60);
      }
    } else {
      hasMoreUnscanned = true;
    }
  }

  function onScrollContinue() {
    if (!active || !hasMoreUnscanned) return;
    if (idMap.size >= Math.floor(MAX_ID_MAP_SIZE * 0.75)) return;
    if (scrollContinueTimer) return;
    scrollContinueTimer = setTimeout(function() {
      scrollContinueTimer = null;
      if (active && hasMoreUnscanned && idMap.size < Math.floor(MAX_ID_MAP_SIZE * 0.75)) {
        collectCandidates(document.body || document.documentElement);
      }
    }, 400);
  }

  function collectReplaceCandidates(root) {
    if (!root || !active || curMode !== 'replace') return;
    pruneDetachedIds(false);
    var observedCount = 0;
    var attrScanned = 0;
    var hitMapCap = false;
    var stack = [root];

    while (stack.length > 0 && observedCount < MAX_OBSERVE_PER_SCAN) {
      var el = stack.pop();
      if (!el || el.nodeType !== 1) continue;
      diag.visited++;
      var tag = el.tagName;
      if (HARD_MEDIA_TAGS[tag]) continue;
      if (isProtectedSelf(el)) {
        diag.skipProtect++;
        continue;
      }

      var skipSubtree = !!REPLACE_SKIP_TAGS[tag];
      if (!observedReplaceEls.has(el)) {
        var shouldObserve = false;
        if (attrScanned < MAX_ATTRS_PER_SCAN && hasTranslatableAttr(el)) {
          shouldObserve = true;
          attrScanned++;
        }

        if (!shouldObserve && tag === 'SELECT' && hasTranslatableSelectContent(el)) {
          shouldObserve = true;
        }

        if (!skipSubtree) {
          if (el.shadowRoot) {
            diag.shadowHosts++;
            shouldObserve = true;
          } else if (tag && tag.indexOf('-') !== -1 && el.childNodes && el.childNodes.length === 0) {
            diag.closedCand++;
          }
          if (!shouldObserve && hasDirectTranslatableText(el)) {
            shouldObserve = true;
          }
        }

        if (shouldObserve) {
          if (observeReplaceElement(el)) {
            observedCount++;
          } else if (idMap.size >= MAX_ID_MAP_SIZE) {
            hitMapCap = true;
            diag.idMapCap = 1;
            break;
          }
        }
      }

      if (!skipSubtree && el.children && el.children.length > 0) {
        for (var i = el.children.length - 1; i >= 0; i--) {
          stack.push(el.children[i]);
        }
      }
    }

    var hasMore = hitMapCap || (stack.length > 0 && observedCount >= MAX_OBSERVE_PER_SCAN);
    scheduleScanContinuation(hasMore);
  }

  // --- Bilingual Mode Helpers ---

  function extractCleanText(el) {
    var parts = [];
    function walk(n) {
      if (n.nodeType === 3) {
        if (n.nodeValue) parts.push(n.nodeValue);
        return;
      }
      if (n.nodeType !== 1) return;
      if (n.classList && n.classList.contains('__jb_trans_block')) return;
      var tag = n.tagName;
      if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'NOSCRIPT' || tag === 'SVG' || tag === 'PRE') return;
      if (tag === 'BR') { parts.push(' '); return; }
      for (var c = n.firstChild; c; c = c.nextSibling) walk(c);
    }
    walk(el);
    return parts.join('').replace(/\s+/g, ' ').trim();
  }

  function hasBlockCandidateDescendant(el) {
    var children = el.children;
    for (var i = 0; i < children.length; i++) {
      var ch = children[i];
      if (ch.classList && ch.classList.contains('__jb_trans_block')) continue;
      var t = ch.tagName;
      if (BLOCK_TAGS[t] && extractCleanText(ch).length >= 6) return true;
      if ((t === 'DIV' || t === 'SECTION' || t === 'ARTICLE' || t === 'UL' || t === 'OL' || t === 'TABLE') && hasBlockCandidateDescendant(ch)) {
        return true;
      }
    }
    return false;
  }

  function resolveLeafTarget(el) {
    var linkChild = null;
    var linkCount = 0;
    for (var i = 0; i < el.children.length; i++) {
      var ch = el.children[i];
      if (ch.classList && ch.classList.contains('__jb_trans_block')) continue;
      if (ch.tagName === 'A' && ch.hasAttribute('href')) {
        linkChild = ch;
        linkCount++;
      }
    }
    if (linkCount === 1 && linkChild) {
      var totalTxt = extractCleanText(el);
      var linkTxt = extractCleanText(linkChild);
      if (totalTxt.length > 0 && linkTxt.length >= totalTxt.length * 0.82) {
        return linkChild;
      }
    }
    return el;
  }

  function collectBilingualCandidates(root) {
    if (!root || !root.querySelectorAll || !active || curMode !== 'bilingual') return;
    pruneDetachedIds(false);
    var sel = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,td,th,figcaption,dt,dd,summary,[dir="auto"],.commtext,.comment-body,.markdown-body > div';
    var list = root.querySelectorAll(sel);
    var observedCount = 0;
    var hitMapCap = false;
    var i = 0;
    for (; i < list.length && observedCount < MAX_OBSERVE_PER_SCAN; i++) {
      var raw = list[i];
      diag.visited++;
      if (BILINGUAL_SKIP_TAGS[raw.tagName]) continue;
      if (raw.closest && raw.closest(BILINGUAL_SKIP_CLOSEST)) {
        diag.skipProtect++;
        continue;
      }
      if (hasBlockCandidateDescendant(raw)) continue;

      var target = resolveLeafTarget(raw);
      if (!target || !target.isConnected) continue;
      if (target.hasAttribute('data-jb-tid') || target.hasAttribute('data-jb-translated')) continue;
      if (target.closest && target.closest(BILINGUAL_SKIP_CLOSEST)) {
        diag.skipProtect++;
        continue;
      }

      var txt = extractCleanText(target);
      var isHeading = !!(target.tagName && target.tagName.charAt(0) === 'H');
      if (!shouldTranslateText(txt, 'bilingual', isHeading)) {
        diag.skipText++;
        continue;
      }

      if (idMap.size >= MAX_ID_MAP_SIZE) {
        pruneDetachedIds(true);
        if (idMap.size >= MAX_ID_MAP_SIZE) {
          hitMapCap = true;
          diag.idMapCap = 1;
          break;
        }
      }

      var tid = nextId++;
      target.setAttribute('data-jb-tid', String(tid));
      idMap.set(tid, wrapNodeRef(target));
      if (io) {
        io.observe(target);
        diag.ioObserved++;
      }
      observedCount++;
    }

    var hasMore = hitMapCap || (i < list.length && observedCount >= MAX_OBSERVE_PER_SCAN);
    scheduleScanContinuation(hasMore);
  }

  function enqueueBilingualElement(el) {
    if (!active || !el || el.hasAttribute('data-jb-translated') || el.hasAttribute('data-jb-inflight')) return;
    var tid = parseInt(el.getAttribute('data-jb-tid') || '0', 10);
    if (!tid) return;
    if (!el.isConnected) {
      idMap.delete(tid);
      releaseCandidateNode(el);
      return;
    }
    var txt = extractCleanText(el);
    var isHeading = !!(el.tagName && el.tagName.charAt(0) === 'H');
    if (!shouldTranslateText(txt, 'bilingual', isHeading)) {
      idMap.delete(tid);
      releaseCandidateNode(el);
      return;
    }
    el.setAttribute('data-jb-inflight', '1');
    submitTranslationTask(txt, {
      kind: 'bilingual',
      elRef: wrapNodeRef(el),
      tid: tid
    });
  }

  function collectCandidates(root) {
    if (!active || !root) return;
    if (curMode === 'replace') {
      collectReplaceCandidates(root);
    } else {
      collectBilingualCandidates(root);
    }
  }

  function flushPending() {
    flushTimer = null;
    if (!active || !pendingQueue.length) return;
    var batch = [];
    while (pendingQueue.length > 0 && batch.length < 16) {
      var nextItem = pendingQueue.shift();
      var text = repIdToText.get(nextItem.id);
      if (text === undefined) continue;
      var entry = inflightByText.get(text);
      if (!entry || entry.repId !== nextItem.id) continue;
      var alive = [];
      for (var i = 0; i < entry.tasks.length; i++) {
        if (isTaskConnected(entry.tasks[i])) {
          alive.push(entry.tasks[i]);
        }
      }
      if (alive.length > 0) {
        entry.tasks = alive;
        batch.push(nextItem);
      } else {
        inflightByText.delete(text);
        repIdToText.delete(nextItem.id);
      }
    }
    if (batch.length > 0 && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.jbTranslate) {
      window.webkit.messageHandlers.jbTranslate.postMessage({
        action: 'batch',
        epoch: curEpoch,
        lang: curLang,
        items: batch
      });
    }
    if (pendingQueue.length > 0) {
      flushTimer = setTimeout(flushPending, 85);
    }
  }

  function cleanupDomAndObservers(clearPageCache) {
    pendingQueue = [];
    pendingRescan = false;
    pendingPrune = false;
    hasMoreUnscanned = false;
    if (flushTimer) { clearTimeout(flushTimer); flushTimer = null; }
    if (rescanTimer) { clearTimeout(rescanTimer); rescanTimer = null; }
    if (scanContinueTimer) { clearTimeout(scanContinueTimer); scanContinueTimer = null; }
    if (scrollContinueTimer) { clearTimeout(scrollContinueTimer); scrollContinueTimer = null; }
    if (diagTimer) { clearTimeout(diagTimer); diagTimer = null; }
    resetDiagCounters();
    if (scrollListenerBound && window.removeEventListener) {
      window.removeEventListener('scroll', onScrollContinue);
      scrollListenerBound = false;
    }
    if (io) { io.disconnect(); io = null; }
    if (mo) { mo.disconnect(); mo = null; }

    idMap.clear();
    inflightByText.clear();
    repIdToText.clear();
    if (clearPageCache) {
      pageTextCache.clear();
    }

    // Lossless restore of modified TextNodes (do not overwrite external React re-renders)
    for (var i = 0; i < modifiedTextRefs.length; i++) {
      var tn = unwrapNodeRef(modifiedTextRefs[i]);
      if (!tn || !tn.isConnected) continue;
      var lastW = lastWrittenTextMap.get(tn);
      var origV = origTextMap.get(tn);
      if (origV !== undefined && tn.nodeValue === lastW) {
        tn.nodeValue = origV;
      }
    }
    modifiedTextRefs = [];
    modifiedTextSet = new WeakSet();
    origTextMap = new WeakMap();
    lastWrittenTextMap = new WeakMap();

    // Lossless restore of modified Attributes (do not overwrite external mutations)
    for (var a = 0; a < modifiedAttrRefs.length; a++) {
      var ael = unwrapNodeRef(modifiedAttrRefs[a]);
      if (!ael || !ael.isConnected) continue;
      var origBucket = origAttrMap.get(ael);
      var lastBucket = lastWrittenAttrMap.get(ael);
      if (origBucket && lastBucket) {
        origBucket.forEach(function(origAttrVal, attrName) {
          if (ael.getAttribute(attrName) === lastBucket.get(attrName)) {
            ael.setAttribute(attrName, origAttrVal);
          }
        });
      }
    }
    modifiedAttrRefs = [];
    modifiedAttrSet = new WeakSet();
    origAttrMap = new WeakMap();
    lastWrittenAttrMap = new WeakMap();
    processedAttrMap = new WeakMap();
    inflightAttrMap = new WeakMap();

    observedReplaceEls = new WeakSet();
    replaceElToId = new WeakMap();
    inlineClaimedEls = new WeakSet();
    claimedTextNodes = new WeakSet();
    processedTextNodes = new WeakSet();
    inflightTextNodes = new WeakSet();

    // Cleanup bilingual DOM artifacts & style tag
    if (document.documentElement) {
      document.documentElement.removeAttribute('data-jb-trans-mode');
    }
    var tagged = document.querySelectorAll('[data-jb-translated],[data-jb-tid],[data-jb-inflight],[data-jb-flex-wrap]');
    for (var t = 0; t < tagged.length; t++) {
      var el = tagged[t];
      el.removeAttribute('data-jb-translated');
      el.removeAttribute('data-jb-tid');
      el.removeAttribute('data-jb-inflight');
      el.removeAttribute('data-jb-flex-wrap');
    }
    var blocks = document.querySelectorAll('.__jb_trans_block');
    for (var b = 0; b < blocks.length; b++) {
      if (blocks[b].parentNode) blocks[b].parentNode.removeChild(blocks[b]);
    }
    removeStyle();
  }

  function startEngine(mode, lang, epoch) {
    if (diagTimer) { clearTimeout(diagTimer); diagTimer = null; }
    resetDiagCounters();
    curMode = mode || 'bilingual';
    curLang = lang || 'zh-CN';
    curEpoch = epoch || 1;
    active = true;

    if (curMode === 'bilingual') {
      ensureStyle();
      if (document.documentElement) {
        document.documentElement.setAttribute('data-jb-trans-mode', curMode);
      }
    }

    if (!io) {
      io = new IntersectionObserver(function(entries) {
        if (!active) return;
        for (var i = 0; i < entries.length; i++) {
          if (entries[i].isIntersecting) {
            diag.ioFired++;
            var target = entries[i].target;
            io.unobserve(target);
            if (curMode === 'replace') {
              processReplaceElement(target);
            } else {
              enqueueBilingualElement(target);
            }
          }
        }
      }, { rootMargin: '360px 0px' });
    }

    if (!scrollListenerBound && window.addEventListener) {
      window.addEventListener('scroll', onScrollContinue, { passive: true });
      scrollListenerBound = true;
    }

    collectCandidates(document.body || document.documentElement);

    if (!mo && document.body) {
      mo = new MutationObserver(function(muts) {
        if (!active) return;
        var addedAny = false;
        var removedAny = false;
        for (var i = 0; i < muts.length; i++) {
          if (!addedAny) {
            var added = muts[i].addedNodes;
            for (var j = 0; j < added.length; j++) {
              var nd = added[j];
              if (nd.nodeType === 1 && !(nd.classList && nd.classList.contains('__jb_trans_block'))) {
                addedAny = true;
                break;
              }
            }
          }
          if (!removedAny && idMap.size > 0) {
            var removed = muts[i].removedNodes;
            for (var r = 0; r < removed.length; r++) {
              var rm = removed[r];
              if (rm.nodeType === 1 && !(rm.classList && rm.classList.contains('__jb_trans_block'))) {
                removedAny = true;
                break;
              }
            }
          }
          if (addedAny && removedAny) break;
        }
        if (addedAny) pendingRescan = true;
        if (removedAny) pendingPrune = true;
        if ((pendingRescan || pendingPrune) && !rescanTimer) {
          rescanTimer = setTimeout(function() {
            rescanTimer = null;
            if (!active) return;
            if (pendingPrune) {
              pendingPrune = false;
              pruneDetachedIds(true);
            }
            if (pendingRescan) {
              pendingRescan = false;
              collectCandidates(document.body);
            }
          }, 350);
        }
      });
      mo.observe(document.body, { childList: true, subtree: true });
    }

    var diagEpoch = curEpoch;
    diagTimer = setTimeout(function() {
      diagTimer = null;
      if (!active || curEpoch !== diagEpoch) return;
      if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.jbTranslate) return;
      var iframes = document.getElementsByTagName ? document.getElementsByTagName('iframe') : [];
      var skipIframe = iframes.length || 0;
      var xIframe = 0;
      for (var f = 0; f < skipIframe; f++) {
        try {
          if (!iframes[f].contentDocument) xIframe++;
        } catch (_) {
          xIframe++;
        }
      }
      var rootNoTrans = (isProtectedSelf(document.documentElement) || isProtectedSelf(document.body)) ? 1 : 0;
      window.webkit.messageHandlers.jbTranslate.postMessage({
        action: 'diag',
        epoch: curEpoch,
        mode: curMode,
        visited: diag.visited,
        skipProtect: diag.skipProtect,
        skipIframe: skipIframe,
        xIframe: xIframe,
        shadowHosts: diag.shadowHosts,
        closedCand: diag.closedCand,
        skipText: diag.skipText,
        ioObserved: diag.ioObserved,
        ioFired: diag.ioFired,
        enqueued: diag.enqueued,
        idMap: idMap.size,
        idMapCap: diag.idMapCap,
        rootNoTrans: rootNoTrans
      });
    }, 900);
  }

  window.__jbTranslateCtl = {
    activate: function(mode, lang, epoch) {
      var nextLang = lang || 'zh-CN';
      cleanupDomAndObservers(nextLang !== curLang);
      inlineFallbackCount = 0;
      startEngine(mode || 'bilingual', nextLang, epoch || (curEpoch + 1));
      return true;
    },

    setMode: function(mode, epoch) {
      var nextMode = mode || 'bilingual';
      var nextEpoch = (typeof epoch === 'number' && epoch > 0) ? epoch : (curEpoch + 1);
      cleanupDomAndObservers(false);
      startEngine(nextMode, curLang, nextEpoch);
      return true;
    },

    applyResults: function(epoch, items) {
      if (!active || epoch !== curEpoch || !Array.isArray(items)) return;
      for (var i = 0; i < items.length; i++) {
        var it = items[i];
        var text = repIdToText.get(it.id);
        repIdToText.delete(it.id);
        if (text === undefined) continue;
        var entry = inflightByText.get(text);
        if (!entry || entry.repId !== it.id) continue;
        inflightByText.delete(text);

        if (!it.ok || !it.text) {
          for (var f = 0; f < entry.tasks.length; f++) {
            releaseFailedTask(entry.tasks[f]);
          }
          continue;
        }

        var anyApplied = false;
        for (var t = 0; t < entry.tasks.length; t++) {
          if (applyTaskTranslation(entry.tasks[t], it.text)) {
            anyApplied = true;
          }
        }
        if (anyApplied) {
          setPageCache(text, it.text);
        }
      }
      pruneDetachedIds(false);
    },

    prune: function() {
      pruneDetachedIds(true);
      return idMap.size;
    },

    stats: function() {
      return {
        active: active,
        mode: curMode,
        mapSize: idMap.size,
        pending: pendingQueue.length,
        inflightTexts: inflightByText.size,
        pageCacheSize: pageTextCache.size,
        textModified: modifiedTextRefs.length,
        attrModified: modifiedAttrRefs.length,
        inlineFallbacks: inlineFallbackCount
      };
    },

    restore: function() {
      active = false;
      curEpoch++;
      inlineFallbackCount = 0;
      cleanupDomAndObservers(true);
      return true;
    }
  };
})();
"""#
}
