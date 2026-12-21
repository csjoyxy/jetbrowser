import Foundation
import WebKit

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
    private let maxCacheEntries = 600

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
        if isTranslated(webView: webView) {
            let oid = ObjectIdentifier(webView)
            stateLock.lock()
            if var st = states[oid] {
                st.mode = mode
                states[oid] = st
            }
            stateLock.unlock()

            let modeLit = Self.jsStringLiteral(mode.rawValue)
            webView.evaluateJavaScript(
                "window.__jbTranslateCtl && window.__jbTranslateCtl.setMode(\(modeLit));",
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
        let initialURL = webView.url?.absoluteString
        let host = JBURLHelper.hostKey(initialURL)
        let siteOverride = host.isEmpty ? nil : initialConfig.siteOverrides[host]?.autoTranslate
        guard Self.shouldAutoTranslate(forURL: initialURL, config: initialConfig) else {
            if !host.isEmpty && (initialConfig.isAutoTranslateEnabled || siteOverride != nil) {
                let ovStr = siteOverride.map { $0 ? "true" : "false" } ?? "nil"
                JBLogVerbose(
                    "TRANSLATE",
                    "Auto-probe skip host=\(host) global=\(initialConfig.isAutoTranslateEnabled) siteOverride=\(ovStr)"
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
                JBLogVerbose(
                    "TRANSLATE",
                    "Auto-probe aborted stage=pre_eval host=\(host) liveHost=\(liveHost)"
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
                self.stateLock.lock()
                let curEpochPost = self.states[oid]?.epoch ?? -1
                self.stateLock.unlock()
                guard curEpochPost == startEpoch,
                      postHost == host,
                      Self.shouldAutoTranslate(forURL: postURL, config: postConfig),
                      !self.isTranslated(webView: webView) else {
                    JBLogVerbose(
                        "TRANSLATE",
                        "Auto-probe aborted stage=post_eval host=\(host) postHost=\(postHost)"
                    )
                    return
                }
                let postOv = postHost.isEmpty ? nil : postConfig.siteOverrides[postHost]?.autoTranslate
                let ovStr = postOv.map { $0 ? "true" : "false" } ?? "nil"
                JBLogVerbose(
                    "TRANSLATE",
                    "Auto-probe activate host=\(postHost) global=\(postConfig.isAutoTranslateEnabled) siteOverride=\(ovStr)"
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

            if !cachedDeliveries.isEmpty {
                deliverBatchResults(cachedDeliveries, epoch: epoch, to: webView, frameInfo: frameInfo)
            }
            guard !misses.isEmpty else { return }

            translateBatch(
                items: misses,
                provider: provider,
                targetLang: targetLang,
                config: config,
                bypassCacheWrite: false
            ) { [weak self, weak webView] results, firstError in
                guard let self = self, let webView = webView else { return }
                self.stateLock.lock()
                let latest = self.states[oid]
                self.stateLock.unlock()
                guard let latest = latest, latest.isActive, latest.epoch == epoch else { return }

                var payload: [[String: Any]] = []
                var succeededCount = 0
                for item in misses {
                    if let translated = results[item.id], !translated.isEmpty {
                        payload.append(["id": item.id, "text": translated, "ok": true])
                        succeededCount += 1
                    } else {
                        payload.append(["id": item.id, "text": "", "ok": false])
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
                let dropCount = 150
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
You are a fast, accurate webpage translator. Translate every "t" string in the input JSON array into \(targetLang.llmLanguageName). Keep code identifiers, CLI flags, URLs, product names, and numbers intact. Return ONLY a valid JSON array of objects in the exact format [{"i":0,"t":"translated text"}, ...] with no markdown fences and no extra commentary.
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

  var SKIP_TAGS = {
    SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, PRE: 1, CODE: 1, KBD: 1, SAMP: 1, VAR: 1,
    SVG: 1, MATH: 1, CANVAS: 1, TEXTAREA: 1, INPUT: 1, SELECT: 1, OPTION: 1,
    BUTTON: 1, AUDIO: 1, VIDEO: 1, IFRAME: 1, IMG: 1, TIME: 1
  };
  var BLOCK_TAGS = {
    P: 1, H1: 1, H2: 1, H3: 1, H4: 1, H5: 1, H6: 1,
    LI: 1, BLOCKQUOTE: 1, TD: 1, TH: 1, FIGCAPTION: 1, DT: 1, DD: 1, SUMMARY: 1
  };
  var SKIP_CLOSEST = 'pre,code,nav,[role="navigation"],[role="menubar"],[role="toolbar"],button,[role="button"],[contenteditable="true"],[translate="no"],.notranslate,.__jb_trans_block,.monaco-editor,.cm-editor,.CodeMirror,.hljs,.blob-code';

  var active = false;
  var curMode = 'bilingual';
  var curLang = 'zh-CN';
  var curEpoch = 0;
  var nextId = 1;
  var hasWeakRef = (typeof WeakRef === 'function');
  var idMap = new Map();
  var pendingQueue = [];
  var flushTimer = null;
  var io = null;
  var mo = null;
  var rescanTimer = null;
  var pendingRescan = false;
  var pendingPrune = false;

  function wrapNodeRef(el) {
    return hasWeakRef ? new WeakRef(el) : el;
  }

  function unwrapNodeRef(entry) {
    if (!entry) return null;
    return hasWeakRef ? entry.deref() : entry;
  }

  function releaseCandidateNode(el) {
    if (!el) return;
    try { if (io) io.unobserve(el); } catch (_) {}
    try {
      el.removeAttribute('data-jb-tid');
      el.removeAttribute('data-jb-inflight');
    } catch (_) {}
  }

  function getConnectedMappedEl(tid) {
    var entry = idMap.get(tid);
    if (!entry) return null;
    var el = unwrapNodeRef(entry);
    if (!el || !el.isConnected) {
      idMap.delete(tid);
      releaseCandidateNode(el);
      return null;
    }
    return el;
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
      '[data-jb-flex-wrap="1"] > .__jb_trans_block { flex-basis: 100%; }' +
      'html[data-jb-trans-mode="replace"] [data-jb-translated="1"] > :not(.__jb_trans_block) {' +
      '  display: none !important;' +
      '}' +
      'html[data-jb-trans-mode="replace"] [data-jb-translated="1"] > .__jb_trans_block {' +
      '  display: inline;' +
      '  margin: 0;' +
      '  padding: 0;' +
      '  border: 0;' +
      '  background: transparent;' +
      '  border-radius: 0;' +
      '  font-size: inherit;' +
      '  font-weight: inherit;' +
      '  line-height: inherit;' +
      '  opacity: 1;' +
      '}';
    (document.head || document.documentElement).appendChild(st);
  }

  function extractCleanText(el) {
    var parts = [];
    function walk(n) {
      if (n.nodeType === 3) {
        var val = (n.__jbOrigVal !== undefined) ? n.__jbOrigVal : n.nodeValue;
        if (val) parts.push(val);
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

  function shouldTranslateText(txt) {
    if (!txt || txt.length < 3 || txt.length > 2600) return false;
    if (/^(https?:\/\/|www\.|\/|[0-9\s.,:%$€£¥+\-*/=()[\]{}|<>#@!~`^&_\\]+)$/i.test(txt)) return false;
    var tlBase = curLang.split('-')[0].toLowerCase();
    var cjk = (txt.match(/[\u4e00-\u9fff]/g) || []).length;
    var letters = (txt.match(/[A-Za-z\u00C0-\u024F\u0400-\u04FF\u3040-\u30FF\uAC00-\uD7AF]/g) || []).length;
    if (cjk + letters < 2) return false;
    if (curLang === 'zh-CN' && cjk > (cjk + letters) * 0.55) return false;
    if (curLang === 'en' && cjk === 0 && /^[\x00-\x7F\u2000-\u206F]+$/.test(txt)) return false;
    return true;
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

  function collectCandidates(root) {
    if (!root || !root.querySelectorAll) return;
    pruneDetachedIds(false);
    var sel = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,td,th,figcaption,dt,dd,summary,[dir="auto"],.commtext,.comment-body,.markdown-body > div';
    var list = root.querySelectorAll(sel);
    for (var i = 0; i < list.length; i++) {
      var raw = list[i];
      if (SKIP_TAGS[raw.tagName]) continue;
      if (raw.closest && raw.closest(SKIP_CLOSEST)) continue;
      if (hasBlockCandidateDescendant(raw)) continue;

      var target = resolveLeafTarget(raw);
      if (!target || !target.isConnected) continue;
      if (target.hasAttribute('data-jb-tid') || target.hasAttribute('data-jb-translated')) continue;
      if (target.closest && target.closest(SKIP_CLOSEST)) continue;

      var txt = extractCleanText(target);
      var minLen = (target.tagName && target.tagName.charAt(0) === 'H') ? 3 : 6;
      if (txt.length < minLen || !shouldTranslateText(txt)) continue;

      var tid = nextId++;
      target.setAttribute('data-jb-tid', String(tid));
      idMap.set(tid, wrapNodeRef(target));
      if (io) io.observe(target);
    }
  }

  function syncTextNodesForMode(el, mode) {
    for (var n = el.firstChild; n; n = n.nextSibling) {
      if (n.nodeType !== 3) continue;
      if (mode === 'replace') {
        if (n.__jbOrigVal === undefined) n.__jbOrigVal = n.nodeValue;
        n.nodeValue = '';
      } else {
        if (n.__jbOrigVal !== undefined) {
          n.nodeValue = n.__jbOrigVal;
          delete n.__jbOrigVal;
        }
      }
    }
  }

  function flushPending() {
    flushTimer = null;
    if (!active || !pendingQueue.length) return;
    var batch = [];
    while (pendingQueue.length > 0 && batch.length < 16) {
      var nextItem = pendingQueue.shift();
      if (getConnectedMappedEl(nextItem.id)) {
        batch.push(nextItem);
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

  function enqueueElement(el) {
    if (!active || !el || el.hasAttribute('data-jb-translated') || el.hasAttribute('data-jb-inflight')) return;
    var tid = parseInt(el.getAttribute('data-jb-tid') || '0', 10);
    if (!tid) return;
    if (!el.isConnected) {
      idMap.delete(tid);
      releaseCandidateNode(el);
      return;
    }
    var txt = extractCleanText(el);
    if (!shouldTranslateText(txt)) {
      idMap.delete(tid);
      releaseCandidateNode(el);
      return;
    }
    el.setAttribute('data-jb-inflight', '1');
    pendingQueue.push({ id: tid, text: txt });
    if (!flushTimer) {
      flushTimer = setTimeout(flushPending, 65);
    }
  }

  window.__jbTranslateCtl = {
    activate: function(mode, lang, epoch) {
      curMode = mode || 'bilingual';
      curLang = lang || 'zh-CN';
      curEpoch = epoch || 1;
      active = true;
      ensureStyle();
      document.documentElement.setAttribute('data-jb-trans-mode', curMode);

      if (!io) {
        io = new IntersectionObserver(function(entries) {
          if (!active) return;
          for (var i = 0; i < entries.length; i++) {
            if (entries[i].isIntersecting) {
              io.unobserve(entries[i].target);
              enqueueElement(entries[i].target);
            }
          }
        }, { rootMargin: '360px 0px' });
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
      return true;
    },

    setMode: function(mode) {
      curMode = mode || 'bilingual';
      document.documentElement.setAttribute('data-jb-trans-mode', curMode);
      var translated = document.querySelectorAll('[data-jb-translated="1"]');
      for (var i = 0; i < translated.length; i++) {
        syncTextNodesForMode(translated[i], curMode);
      }
      return true;
    },

    applyResults: function(epoch, items) {
      if (!active || epoch !== curEpoch || !Array.isArray(items)) return;
      for (var i = 0; i < items.length; i++) {
        var it = items[i];
        var el = getConnectedMappedEl(it.id);
        idMap.delete(it.id);
        if (!el) continue;
        el.removeAttribute('data-jb-inflight');
        if (!it.ok || !it.text) {
          el.removeAttribute('data-jb-tid');
          continue;
        }
        var existing = null;
        for (var k = 0; k < el.children.length; k++) {
          if (el.children[k].classList && el.children[k].classList.contains('__jb_trans_block')) {
            existing = el.children[k];
            break;
          }
        }
        if (!existing) {
          existing = document.createElement('span');
          existing.className = '__jb_trans_block';
          existing.setAttribute('translate', 'no');
          var cs = window.getComputedStyle ? window.getComputedStyle(el) : null;
          if (cs && (cs.display === 'flex' || cs.display === 'inline-flex') && cs.flexDirection === 'row') {
            el.setAttribute('data-jb-flex-wrap', '1');
          }
          el.appendChild(existing);
        }
        existing.textContent = it.text;
        el.setAttribute('data-jb-translated', '1');
        el.removeAttribute('data-jb-tid');
        syncTextNodesForMode(el, curMode);
      }
      pruneDetachedIds(false);
    },

    stats: function() {
      return { active: active, mapSize: idMap.size, pending: pendingQueue.length };
    },

    restore: function() {
      active = false;
      curEpoch++;
      pendingQueue = [];
      pendingRescan = false;
      pendingPrune = false;
      if (flushTimer) { clearTimeout(flushTimer); flushTimer = null; }
      if (rescanTimer) { clearTimeout(rescanTimer); rescanTimer = null; }
      if (io) { io.disconnect(); io = null; }
      if (mo) { mo.disconnect(); mo = null; }
      idMap.clear();

      document.documentElement.removeAttribute('data-jb-trans-mode');
      var translated = document.querySelectorAll('[data-jb-translated],[data-jb-tid],[data-jb-inflight],[data-jb-flex-wrap]');
      for (var i = 0; i < translated.length; i++) {
        var el = translated[i];
        syncTextNodesForMode(el, 'bilingual');
        el.removeAttribute('data-jb-translated');
        el.removeAttribute('data-jb-tid');
        el.removeAttribute('data-jb-inflight');
        el.removeAttribute('data-jb-flex-wrap');
      }
      var blocks = document.querySelectorAll('.__jb_trans_block');
      for (var j = 0; j < blocks.length; j++) {
        if (blocks[j].parentNode) blocks[j].parentNode.removeChild(blocks[j]);
      }
      return true;
    }
  };
})();
"""#
}
