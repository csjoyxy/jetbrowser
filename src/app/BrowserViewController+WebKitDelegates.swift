import UIKit
import SwiftUI
import WebKit
import Security
import UniformTypeIdentifiers

// MARK: - Thread-Safe One-Shot WebKit Completion Guards

private final class AuthChallengeGuard {
    private let lock = NSLock()
    private var handler: ((URLSession.AuthChallengeDisposition, URLCredential?) -> Void)?

    init(_ handler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.handler = handler
    }

    func invoke(_ disposition: URLSession.AuthChallengeDisposition, credential: URLCredential? = nil) {
        lock.lock()
        let block = handler
        handler = nil
        lock.unlock()
        block?(disposition, credential)
    }

    deinit {
        invoke(.cancelAuthenticationChallenge, credential: nil)
    }
}

private final class JSAlertGuard {
    private var handler: (() -> Void)?
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    func invoke() {
        let b = handler
        handler = nil
        b?()
    }
    deinit { invoke() }
}

private final class JSConfirmGuard {
    private var handler: ((Bool) -> Void)?
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    func invoke(_ val: Bool) {
        let b = handler
        handler = nil
        b?(val)
    }
    deinit { invoke(false) }
}

private final class JSPromptGuard {
    private var handler: ((String?) -> Void)?
    init(_ handler: @escaping (String?) -> Void) { self.handler = handler }
    func invoke(_ text: String?) {
        let b = handler
        handler = nil
        b?(text)
    }
    deinit { invoke(nil) }
}

private final class NavigationPolicyDecisionGuard {
    private let lock = NSLock()
    private let preferences: WKWebpagePreferences
    private var handler: ((WKNavigationActionPolicy, WKWebpagePreferences) -> Void)?

    init(
        preferences: WKWebpagePreferences,
        handler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        self.preferences = preferences
        self.handler = handler
    }

    func invoke(_ policy: WKNavigationActionPolicy) {
        lock.lock()
        let block = handler
        handler = nil
        lock.unlock()
        guard let block = block else { return }
        let prefs = preferences
        if Thread.isMainThread {
            block(policy, prefs)
        } else {
            DispatchQueue.main.async {
                block(policy, prefs)
            }
        }
    }

    deinit {
        invoke(.cancel)
    }
}

private final class DownloadDestinationGuard {
    private let lock = NSLock()
    private var isCompleted = false
    private var handler: ((URL?) -> Void)?

    init(_ handler: @escaping (URL?) -> Void) {
        self.handler = handler
    }

    func invoke(_ url: URL?) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }
        isCompleted = true
        let block = handler
        handler = nil
        lock.unlock()

        guard let block = block else { return }
        if Thread.isMainThread {
            block(url)
        } else {
            DispatchQueue.main.async {
                block(url)
            }
        }
    }

    deinit {
        invoke(nil)
    }
}

extension BrowserViewController:
    WKNavigationDelegate,
    WKUIDelegate,
    WKDownloadDelegate,
    WKScriptMessageHandler
{
    // MARK: - WKScriptMessageHandler (Native CSS Fetch, Diagnostics, Translation & Userscript GM_* Bridge)

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == WebCompatEngine.cssFetchMessageHandlerName {
            handleNativeCSSFetchMessage(message)
            return
        }

        if message.name == WebCompatEngine.diagnosticMessageHandlerName {
            guard let dict = message.body as? [String: Any] else { return }
            JBHealthMetrics.shared.recordWebError()
            let rawHost = JBURLHelper.hostKey(message.webView?.url?.absoluteString)
            let isIncog = isIncognitoWebView(message.webView)
            let host = isIncog ? "<incognito>" : rawHost
            let frame = (dict["frame"] as? String) ?? "top"
            let kind = (dict["kind"] as? String) ?? "error"
            let rawSrc = (dict["src"] as? String) ?? ""
            let src = isIncog ? "<incognito>" : rawSrc
            let line = (dict["line"] as? NSNumber)?.intValue ?? 0
            let col = (dict["col"] as? NSNumber)?.intValue ?? 0
            let rawMsg = (dict["msg"] as? String) ?? ""
            let msg = isIncog ? "<redacted>" : rawMsg
            let rawStack = (dict["stack"] as? String) ?? ""
            let cleanStack = rawStack
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " | ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let stackSuffix = (isIncog || cleanStack.isEmpty) ? "" : " stack=\(String(cleanStack.prefix(180)))"
            let frameSuffix = (frame != "top") ? " frame=sub" : ""
            let now = Date().timeIntervalSince1970

            let staleWindow: TimeInterval = 300.0

            if var prev = lastWebErrorRecord {
                let age = now - prev.timestamp
                let sameError = (prev.host == host && prev.kind == kind && prev.msg == msg)
                if sameError && age <= 10.0 {
                    prev.suppressedCount += 1
                    lastWebErrorRecord = prev
                    return
                }
                if sameError {
                    let suffix = (prev.suppressedCount > 0 && age <= staleWindow) ? " suppressed=\(prev.suppressedCount)" : ""
                    JBLogVerbose("WEB-ERR", "host=\(host) kind=\(kind) src=\(src):\(line):\(col) msg=\(msg)\(frameSuffix)\(stackSuffix)\(suffix)")
                    lastWebErrorRecord = WebErrorDedupRecord(
                        host: host,
                        kind: kind,
                        src: src,
                        line: line,
                        col: col,
                        msg: msg,
                        timestamp: now,
                        suppressedCount: 0
                    )
                    return
                }
                if prev.suppressedCount > 0 && age <= staleWindow {
                    let ageSuffix = age > 15.0 ? " age=\(Int(age))s" : ""
                    JBLogVerbose(
                        "WEB-ERR",
                        "host=\(prev.host) kind=\(prev.kind) src=\(prev.src):\(prev.line):\(prev.col) msg=\(prev.msg) suppressed=\(prev.suppressedCount)\(ageSuffix)"
                    )
                }
            }

            JBLogVerbose("WEB-ERR", "host=\(host) kind=\(kind) src=\(src):\(line):\(col) msg=\(msg)\(frameSuffix)\(stackSuffix)")
            lastWebErrorRecord = WebErrorDedupRecord(
                host: host,
                kind: kind,
                src: src,
                line: line,
                col: col,
                msg: msg,
                timestamp: now,
                suppressedCount: 0
            )

            if message.webView === currentWebView,
               !rawHost.isEmpty,
               !diagHintShownHosts.contains(rawHost),
               (kind == "error" || kind == "rejection") {
                let currentURLStr = currentWebView?.url?.absoluteString ?? currentTab?.urlString ?? ""
                let lowerMsg = rawMsg.lowercased()
                if shouldEnforceLockdown(forURL: currentURLStr)
                    && (lowerMsg.contains("indexeddb") || lowerMsg.contains("webassembly")) {
                    diagHintShownHosts.insert(rawHost)
                    JBToastBanner.show(
                        in: view,
                        message: "当前站点受 Lockdown 限制，可在地址栏左侧「网站设置」放行白名单",
                        symbol: "exclamationmark.triangle.fill",
                        tint: .systemOrange
                    )
                } else if !config.webCompatEnabled || (config.siteOverrides[rawHost]?.webCompatDisabled == true) {
                    let modernAPIs = ["withResolvers", "checkVisibility", "groupBy", "toSorted", "toReversed", "findLast"]
                    let hitModernAPI = modernAPIs.contains { api in
                        rawMsg.contains(api) || lowerMsg.contains(api.lowercased())
                    }
                    if hitModernAPI {
                        diagHintShownHosts.insert(rawHost)
                        JBToastBanner.show(
                            in: view,
                            message: "页面依赖现代 JS 接口，建议开启「WebCompat 兼容层」避免白屏",
                            symbol: "exclamationmark.triangle.fill",
                            tint: .systemOrange
                        )
                    }
                }
            }
            return
        }

        if message.name == PageTranslationEngine.messageHandlerName {
            PageTranslationEngine.shared.handleScriptMessage(
                message,
                config: config,
                onStateChanged: { [weak self] in
                    self?.refreshAddressBarState()
                },
                onErrorToast: { [weak self] errMsg in
                    guard let self = self else { return }
                    JBToastBanner.show(
                        in: self.view,
                        message: errMsg,
                        symbol: "exclamationmark.triangle.fill",
                        tint: .systemOrange
                    )
                }
            )
            return
        }

        guard message.name == UserscriptManager.messageHandlerName else { return }
        UserscriptManager.shared.handleScriptMessage(message) { [weak self] url, inBackground in
            guard let self = self else { return }
            self.createNewTab(
                in: self.config.activeSpaceId,
                urlString: url.absoluteString,
                selectImmediately: !inBackground
            )
        }
    }

    private func handleNativeCSSFetchMessage(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let dict = message.body as? [String: Any],
              let token = dict["token"] as? String,
              token == WebCompatEngine.cssFetchSecretToken,
              let reqId = dict["id"] as? String,
              let urlStr = dict["url"] as? String,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let targetHost = url.host,
              !targetHost.isEmpty,
              let webView = message.webView else {
            return
        }
        let frameInfo = message.frameInfo
        let pageHost = message.frameInfo.request.url?.host ?? webView.url?.host ?? ""
        let pageIsPrivate = !pageHost.isEmpty && JBURLHelper.isPrivateOrLocalHost(pageHost)

        let deliverResult: (WKWebView, String?) -> Void = { wv, cssText in
            DispatchQueue.main.async {
                let cssArg: Any = cssText ?? NSNull()
                wv.callAsyncJavaScript(
                    "if (window.__jbResolveCSSFetch) { window.__jbResolveCSSFetch(id, cssText); }",
                    arguments: ["id": reqId, "cssText": cssArg],
                    in: frameInfo,
                    in: .page,
                    completionHandler: nil
                )
            }
        }

        if !pageIsPrivate && JBURLHelper.isPrivateOrLocalHost(targetHost) {
            deliverResult(webView, nil)
            return
        }

        let targetIsPrivate = JBURLHelper.isPrivateOrLocalHost(targetHost)
        let isIncognito = isIncognitoWebView(webView)
        let ua = webView.customUserAgent ?? ""
        let partitionKey = "ds:\(ObjectIdentifier(webView.configuration.websiteDataStore).hashValue)"
        let canonicalURL = JBCSSFetchCachePolicy.canonicalURLString(url)
        let cacheKey = JBCSSFetchCacheKey(
            partitionKey: partitionKey,
            urlString: canonicalURL,
            userAgent: ua
        )
        let logHost = logSafeHostLiteral(targetHost, isIncognito: isIncognito)

        if JBCSSFetchCachePolicy.canLookup(
            isIncognito: isIncognito,
            pageIsPrivate: pageIsPrivate,
            targetIsPrivate: targetIsPrivate,
            scheme: scheme
        ),
           let cached = WebCompatEngine.cssFetchCache.lookup(
               key: cacheKey,
               nowUptime: ProcessInfo.processInfo.systemUptime
           ) {
            JBLogVerbose("CSS-CACHE", "hit host=\(logHost) bytes=\(cached.utf8.count)")
            deliverResult(webView, cached)
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8.0)
        req.httpShouldHandleCookies = false
        req.setValue("text/css,*/*;q=0.1", forHTTPHeaderField: "Accept")
        if !ua.isEmpty {
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
        }

        let task = WebCompatEngine.cssFetchSession.dataTask(with: req) { [weak webView] data, response, error in
            guard let webView = webView else { return }
            var resolvedCSS: String? = nil
            if error == nil,
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let data = data,
               data.count > 0 && data.count <= 2_097_152 {
                let finalHost = http.url?.host ?? targetHost
                let finalHostIsPrivate = JBURLHelper.isPrivateOrLocalHost(finalHost)
                let finalBlocked = (!pageIsPrivate && finalHostIsPrivate)
                let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                let isCSSContentType = ct.contains("text/css")
                    || (ct.isEmpty && url.pathExtension.lowercased() == "css")
                if !finalBlocked && isCSSContentType,
                   let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    let headTrim = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let looksNonCSS = headTrim.hasPrefix("<") || headTrim.hasPrefix("{") || headTrim.hasPrefix("[")
                    if !looksNonCSS {
                        resolvedCSS = text
                        let storeDecision = JBCSSFetchCachePolicy.evaluateStorePolicy(
                            isIncognito: isIncognito,
                            pageIsPrivate: pageIsPrivate,
                            targetIsPrivate: targetIsPrivate,
                            finalHostIsPrivate: finalHostIsPrivate,
                            statusCode: http.statusCode,
                            cacheControl: http.value(forHTTPHeaderField: "Cache-Control"),
                            pragma: http.value(forHTTPHeaderField: "Pragma"),
                            vary: http.value(forHTTPHeaderField: "Vary"),
                            byteCount: text.utf8.count
                        )
                        switch storeDecision {
                        case .allow(let ttlSec):
                            WebCompatEngine.cssFetchCache.store(
                                key: cacheKey,
                                cssText: text,
                                ttlSec: ttlSec,
                                nowUptime: ProcessInfo.processInfo.systemUptime
                            )
                            JBLogVerbose(
                                "CSS-CACHE",
                                "store host=\(logHost) bytes=\(text.utf8.count) ttl=\(Int(ttlSec))s"
                            )
                        case .deny(let reason):
                            JBLogVerbose("CSS-CACHE", "skip_store host=\(logHost) reason=\(reason)")
                        }
                    }
                }
            }
            deliverResult(webView, resolvedCSS)
        }
        task.taskDescription = pageIsPrivate ? "priv" : "pub"
        task.resume()
    }

    // MARK: - WKNavigationDelegate & WKDownloadDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated {
            lastUserTouchTime = Date().timeIntervalSince1970
        }
        if navigationAction.targetFrame?.isMainFrame ?? true {
            switch navigationAction.navigationType {
            case .linkActivated, .formSubmitted, .backForward, .reload, .formResubmitted:
                if let (tid, _) = webViews.first(where: { $0.value === webView }) {
                    pendingColdCookieReplayByTabId.removeValue(forKey: tid)
                }
            default:
                break
            }
        }

        if let url = navigationAction.request.url {
            let scheme = url.scheme?.lowercased() ?? ""

            // 1. Intercept *.user.js links for 1-click Userscript installation
            if (navigationAction.targetFrame?.isMainFrame ?? true), UserscriptManager.isUserscriptURL(url) {
                decisionHandler(.cancel, preferences)
                promptAndInstallUserscript(from: url)
                return
            }

            // 2. Non-web custom URL schemes (prompt before jumping out to WeChat / Alipay / App Store)
            if !scheme.isEmpty && !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
                decisionHandler(.cancel, preferences)
                let tid = webViews.first(where: { $0.value === webView })?.key
                let tab = tid.flatMap { id in config.tabs.first(where: { $0.id == id }) }
                let isIncog = (tab?.isIncognitoSpace == true)
                let now = ProcessInfo.processInfo.systemUptime
                if UniversalLinkPolicyEngine.shouldSuppressAutoCustomScheme(
                    nowUptime: now,
                    suppressedUntilUptime: tid.flatMap { suppressAutoCustomSchemeUntilByTabId[$0] },
                    isExplicitUserLinkTap: navigationAction.navigationType == .linkActivated
                ) {
                    let rawHost = JBURLHelper.hostKey(webView.url?.absoluteString ?? tab?.urlString)
                    let logHost = UniversalLinkPolicyEngine.sanitizedLogHost(rawHost, isIncognito: isIncog)
                    JBLogVerbose("APPLINK", "suppressed_auto_custom_scheme host=\(logHost)")
                    return
                }
                if webView === currentWebView,
                   presentedViewController == nil,
                   !PrivacyLockManager.shared.isIncognitoLockOverlayVisible,
                   UIApplication.shared.canOpenURL(url) {
                    let alert = UIAlertController(
                        title: "允许打开外部应用？",
                        message: "网页请求拉起「\(scheme)://」协议应用",
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "拦截", style: .cancel))
                    alert.addAction(UIAlertAction(title: "允许打开", style: .default) { _ in
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    })
                    present(alert, animated: true)
                }
                return
            }

            // 2.5. Standard <a download> / blob: download requests (iOS 14.5+ WKNavigationAction.shouldPerformDownload)
            if navigationAction.shouldPerformDownload {
                let tid = webViews.first(where: { $0.value === webView })?.key
                let tab = tid.flatMap { id in config.tabs.first(where: { $0.id == id }) }
                let isIncog = (tab?.isIncognitoSpace == true)
                let logURL = isIncog ? "incognito" : JBLogger.maskURL(url)
                JBLogVerbose("DOWNLOAD", "Action requested download scheme=\(scheme) url=\(logURL)")
                decisionHandler(.download, preferences)
                return
            }

            // 3. Per-webpage Desktop/Mobile Content Mode & Per-Site Lockdown Mode
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            let isHTTP = (scheme == "http" || scheme == "https")
            let policyURLStr: String = {
                if isMainFrame && isHTTP {
                    return url.absoluteString
                }
                if let mainURLStr = webView.url?.absoluteString,
                   let mainURL = URL(string: mainURLStr),
                   let mainScheme = mainURL.scheme?.lowercased(),
                   (mainScheme == "http" || mainScheme == "https") {
                    return mainURLStr
                }
                if let tid = webViews.first(where: { $0.value === webView })?.key,
                   let tabURLStr = config.tabs.first(where: { $0.id == tid })?.urlString,
                   let tabURL = URL(string: tabURLStr),
                   let tabScheme = tabURL.scheme?.lowercased(),
                   (tabScheme == "http" || tabScheme == "https") {
                    return tabURLStr
                }
                return url.absoluteString
            }()

            let uaMode = WebCompatEngine.effectiveUAMode(
                forURL: policyURLStr,
                defaultMode: config.defaultUAMode,
                siteOverrides: config.siteOverrides
            )
            preferences.preferredContentMode = (uaMode == .desktopMac) ? .desktop : .mobile

            let enforceLockdown = shouldEnforceLockdown(forURL: policyURLStr)
            JBBridgeApplyWebpageLockdownPreference(preferences, enforceLockdown)

            let isNewWindow = (navigationAction.targetFrame == nil)

            if isMainFrame && scheme == "https" {
                let tid = webViews.first(where: { $0.value === webView })?.key
                let tab = tid.flatMap { id in config.tabs.first(where: { $0.id == id }) }
                let isIncog = (tab?.isIncognitoSpace == true)
                let targetHost = JBURLHelper.hostKey(url.absoluteString)
                let targetScope = targetHost.isEmpty ? "" : universalLinkScopeDomain(forHost: targetHost)
                let rawSourceURLStr = JBBridgeNavigationActionSourceURLString(navigationAction) ?? webView.url?.absoluteString
                let sourceHost = JBURLHelper.hostKey(rawSourceURLStr)
                let sourceScope = sourceHost.isEmpty ? "" : universalLinkScopeDomain(forHost: sourceHost)
                let now = ProcessInfo.processInfo.systemUptime

                if let tid = tid,
                   let stayScope = tabWebStayScopeDomainByTabId[tid],
                   !targetScope.isEmpty,
                   stayScope != targetScope {
                    tabWebStayScopeDomainByTabId.removeValue(forKey: tid)
                }

                let isOneShotFallback: Bool
                if let tid = tid, oneShotSkipAppLinkURLByTabId[tid] == url.absoluteString {
                    oneShotSkipAppLinkURLByTabId.removeValue(forKey: tid)
                    isOneShotFallback = true
                } else {
                    isOneShotFallback = false
                }

                let recentClick = tid.flatMap { recentUserLinkClickByTabId[$0] }
                var effectiveSourceScope = sourceScope
                let isProgrammaticLoad: Bool
                let navKind: UniversalLinkNavigationKind
                switch navigationAction.navigationType {
                case .linkActivated:
                    if let tid = tid {
                        programmaticLoadGenByTabId.removeValue(forKey: tid)
                        recentUserLinkClickByTabId[tid] = (uptime: now, sourceScopeDomain: sourceScope)
                    }
                    isProgrammaticLoad = false
                    navKind = .linkActivated
                case .reload:
                    isProgrammaticLoad = false
                    navKind = .reload
                case .backForward:
                    isProgrammaticLoad = false
                    navKind = .backForward
                case .formSubmitted, .formResubmitted:
                    isProgrammaticLoad = false
                    navKind = .formSubmit
                case .other:
                    if let tid = tid,
                       let progGen = programmaticLoadGenByTabId[tid],
                       tabLoadGeneration[tid] == progGen {
                        isProgrammaticLoad = true
                        navKind = .programmatic
                    } else if let tid = tid,
                              webView.backForwardList.currentItem == nil,
                              popupOpenerTabIds[tid] != nil {
                        isProgrammaticLoad = false
                        navKind = .windowOpenPopup
                    } else if UniversalLinkPolicyEngine.isWithinRecentUserLinkRedirectWindow(
                        nowUptime: now,
                        clickUptime: recentClick?.uptime
                    ) {
                        isProgrammaticLoad = false
                        navKind = .redirectAfterUserClick
                        if let recentSource = recentClick?.sourceScopeDomain, !recentSource.isEmpty {
                            effectiveSourceScope = recentSource
                        }
                    } else {
                        isProgrammaticLoad = false
                        navKind = .other
                    }
                @unknown default:
                    isProgrammaticLoad = false
                    navKind = .other
                }

                let stayScope = tid.flatMap { tabWebStayScopeDomainByTabId[$0] } ?? ""
                let siteOverrideRaw = targetHost.isEmpty ? nil : config.siteOverrides[targetHost]?.universalLinkPolicy
                let navCtx = UniversalLinkNavContext(
                    isMainFrame: isMainFrame,
                    schemeLower: scheme,
                    isOneShotFallbackWebLoad: isOneShotFallback,
                    isProgrammaticLoad: isProgrammaticLoad,
                    navKind: navKind,
                    sourceScopeDomain: effectiveSourceScope,
                    targetScopeDomain: targetScope,
                    tabWebStayScopeDomain: stayScope,
                    globalPolicy: config.effectiveUniversalLinkPolicy,
                    siteOverrideRaw: siteOverrideRaw,
                    isCurrentActiveWebView: (webView === currentWebView),
                    hasPresentedModal: (presentedViewController != nil),
                    isIncognitoLockOverlayVisible: PrivacyLockManager.shared.isIncognitoLockOverlayVisible
                )
                let logHost = UniversalLinkPolicyEngine.sanitizedLogHost(targetHost, isIncognito: isIncog)
                let decision = UniversalLinkPolicyEngine.evaluateNavigation(navCtx)

                switch decision {
                case .passThroughOriginalAllow:
                    applyMainFrameHTTPNavigationContext(
                        webView: webView,
                        url: url,
                        preferences: preferences,
                        uaMode: uaMode,
                        enforceLockdown: enforceLockdown,
                        isNewWindow: isNewWindow
                    )
                    decisionHandler(.allow, preferences)
                    return

                case .allowAppLinkDirectly:
                    applyMainFrameHTTPNavigationContext(
                        webView: webView,
                        url: url,
                        preferences: preferences,
                        uaMode: uaMode,
                        enforceLockdown: enforceLockdown,
                        isNewWindow: isNewWindow
                    )
                    JBLogVerbose("APPLINK", "allow_direct host=\(logHost)")
                    decisionHandler(.allow, preferences)
                    return

                case .allowWithoutAppLink(let reason):
                    if reason == "policy_web_only", let tid = tid {
                        suppressAutoCustomSchemeUntilByTabId[tid] = now + UniversalLinkPolicyEngine.defaultAutoCustomSchemeSuppressSeconds
                    }
                    applyMainFrameHTTPNavigationContext(
                        webView: webView,
                        url: url,
                        preferences: preferences,
                        uaMode: uaMode,
                        enforceLockdown: enforceLockdown,
                        isNewWindow: isNewWindow
                    )
                    decisionHandler(JBBridgePolicyAllowWithoutAppLink(), preferences)
                    return

                case .probeAndPrompt:
                    let promptKey = tid ?? "wv-\(ObjectIdentifier(webView).hashValue)"
                    cancelPendingAppLinkPrompt(forTabId: promptKey)
                    let guardDecision = NavigationPolicyDecisionGuard(
                        preferences: preferences,
                        handler: decisionHandler
                    )
                    let probeStart = ProcessInfo.processInfo.systemUptime
                    let spiHint = JBBridgeNavigationActionShouldOpenAppLinks(navigationAction)
                    var cancelled = false
                    weak var activeSheet: JBGlassSheetController? = nil

                    pendingAppLinkPromptCancelByTabId[promptKey] = { [weak self] in
                        cancelled = true
                        guardDecision.invoke(.cancel)
                        if let sheet = activeSheet {
                            if self?.presentedAppLinkSheet === sheet {
                                self?.presentedAppLinkSheet = nil
                            }
                            if sheet.presentingViewController != nil {
                                sheet.dismiss(animated: false, completion: nil)
                            }
                        }
                    }

                    JBBridgeProbeUniversalLinkApp(url, UniversalLinkPolicyEngine.probeTimeoutMs) { [weak self, weak webView] matched, appName, bundleId, detail in
                        guard !cancelled, let self = self, let webView = webView else {
                            guardDecision.invoke(.cancel)
                            return
                        }
                        let probeMs = Int(((ProcessInfo.processInfo.systemUptime - probeStart) * 1000.0).rounded())
                        self.ulProbeCounters.probes += 1
                        self.ulProbeCounters.sumMs += probeMs
                        if probeMs > self.ulProbeCounters.maxMs {
                            self.ulProbeCounters.maxMs = probeMs
                        }
                        if !matched {
                            self.ulProbeCounters.misses += 1
                            if detail == "timeout" {
                                self.ulProbeCounters.timeouts += 1
                                JBHealthMetrics.shared.recordULTimeout()
                            }
                        } else {
                            self.ulProbeCounters.hits += 1
                            if spiHint == 0 {
                                self.ulProbeCounters.spiFalseHit += 1
                            } else if spiHint < 0 {
                                self.ulProbeCounters.spiUnavailHit += 1
                            }
                        }
                        self.flushUniversalLinkProbeSummaryIfNeeded(isBackground: false)
                        if !matched {
                            self.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                            JBLogVerbose("APPLINK", "probe_miss detail=\(detail) spi=\(spiHint) ms=\(probeMs) host=\(logHost)")
                            self.applyMainFrameHTTPNavigationContext(
                                webView: webView,
                                url: url,
                                preferences: preferences,
                                uaMode: uaMode,
                                enforceLockdown: enforceLockdown,
                                isNewWindow: isNewWindow
                            )
                            guardDecision.invoke(JBBridgePolicyAllowWithoutAppLink())
                            return
                        }

                        guard self.currentWebView === webView,
                              self.view.window != nil,
                              self.presentedViewController == nil,
                              self.transitionCoordinator == nil,
                              !PrivacyLockManager.shared.isIncognitoLockOverlayVisible else {
                            self.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                            JBLogVerbose("APPLINK", "probe_hit_ui_busy detail=\(detail) spi=\(spiHint) ms=\(probeMs) host=\(logHost)")
                            self.applyMainFrameHTTPNavigationContext(
                                webView: webView,
                                url: url,
                                preferences: preferences,
                                uaMode: uaMode,
                                enforceLockdown: enforceLockdown,
                                isNewWindow: isNewWindow
                            )
                            guardDecision.invoke(JBBridgePolicyAllowWithoutAppLink())
                            return
                        }

                        JBLogVerbose("APPLINK", "probe_hit detail=\(detail) spi=\(spiHint) ms=\(probeMs) host=\(logHost)")
                        self.view.endEditing(true)

                        let openInAppAction: () -> Void = { [weak self, weak webView] in
                            guard !cancelled else { return }
                            guard let self = self, let webView = webView else {
                                self?.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                                if let self = self, self.presentedAppLinkSheet === activeSheet {
                                    self.presentedAppLinkSheet = nil
                                }
                                guardDecision.invoke(.cancel)
                                return
                            }
                            self.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                            if self.presentedAppLinkSheet === activeSheet {
                                self.presentedAppLinkSheet = nil
                            }
                            guardDecision.invoke(.cancel)
                            let reclaimZombie = UniversalLinkPolicyEngine.shouldReclaimZombiePopupTab(
                                hasCommittedBackForwardItem: webView.backForwardList.currentItem != nil,
                                hasPopupOpener: tid.flatMap { self.popupOpenerTabIds[$0] } != nil
                            )
                            if reclaimZombie, let tid = tid {
                                self.closeTab(id: tid)
                            }
                            self.openUniversalLinkInExternalApp(
                                url,
                                preferredBundleId: bundleId,
                                fallbackTabId: reclaimZombie ? nil : tid,
                                fallbackWebView: reclaimZombie ? nil : webView,
                                isIncognito: isIncog,
                                logHost: logHost
                            )
                        }

                        let stayInWebAction: () -> Void = { [weak self, weak webView] in
                            guard !cancelled else { return }
                            guard let self = self, let webView = webView else {
                                self?.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                                if let self = self, self.presentedAppLinkSheet === activeSheet {
                                    self.presentedAppLinkSheet = nil
                                }
                                guardDecision.invoke(.cancel)
                                return
                            }
                            self.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                            if self.presentedAppLinkSheet === activeSheet {
                                self.presentedAppLinkSheet = nil
                            }
                            if let tid = tid {
                                if !targetScope.isEmpty {
                                    self.tabWebStayScopeDomainByTabId[tid] = targetScope
                                }
                                self.suppressAutoCustomSchemeUntilByTabId[tid] = ProcessInfo.processInfo.systemUptime
                                    + UniversalLinkPolicyEngine.defaultAutoCustomSchemeSuppressSeconds
                                self.recentUserLinkClickByTabId.removeValue(forKey: tid)
                            }
                            self.applyMainFrameHTTPNavigationContext(
                                webView: webView,
                                url: url,
                                preferences: preferences,
                                uaMode: uaMode,
                                enforceLockdown: enforceLockdown,
                                isNewWindow: isNewWindow
                            )
                            guardDecision.invoke(JBBridgePolicyAllowWithoutAppLink())
                        }

                        let cancelAction: () -> Void = { [weak self, weak webView] in
                            guard !cancelled else { return }
                            self?.pendingAppLinkPromptCancelByTabId.removeValue(forKey: promptKey)
                            if let self = self, self.presentedAppLinkSheet === activeSheet {
                                self.presentedAppLinkSheet = nil
                            }
                            guardDecision.invoke(.cancel)
                            if let self = self,
                               let webView = webView,
                               let tid = tid,
                               UniversalLinkPolicyEngine.shouldReclaimZombiePopupTab(
                                   hasCommittedBackForwardItem: webView.backForwardList.currentItem != nil,
                                   hasPopupOpener: self.popupOpenerTabIds[tid] != nil
                               ) {
                                self.closeTab(id: tid)
                            }
                        }

                        let primaryRows: [JBGlassRowItem] = [
                            JBGlassRowItem(
                                symbol: "arrow.up.forward.app.fill",
                                tint: .systemBlue,
                                title: "在「\(appName)」中打开"
                            ) {
                                openInAppAction()
                            },
                            JBGlassRowItem(
                                symbol: "safari.fill",
                                tint: .systemTeal,
                                title: "继续在网页中打开"
                            ) {
                                stayInWebAction()
                            }
                        ]

                        var sections: [[JBGlassRowItem]] = [primaryRows]
                        if !isIncog
                            && UniversalLinkPolicyEngine.canPersistSiteOverride(isIncognito: isIncog)
                            && !targetHost.isEmpty {
                            let rememberRows: [JBGlassRowItem] = [
                                JBGlassRowItem(
                                    symbol: "globe",
                                    tint: .systemGreen,
                                    title: "此网站始终网页打开"
                                ) { [weak self] in
                                    self?.setSiteUniversalLinkPolicy(host: targetHost, overrideValue: .web)
                                    stayInWebAction()
                                },
                                JBGlassRowItem(
                                    symbol: "checkmark.circle.fill",
                                    tint: .systemOrange,
                                    title: "此网站始终打开 App"
                                ) { [weak self] in
                                    self?.setSiteUniversalLinkPolicy(host: targetHost, overrideValue: .app)
                                    openInAppAction()
                                }
                            ]
                            sections.append(rememberRows)
                        }

                        let subtitle = isIncog
                            ? "\(targetHost) · 跳出后将自动锁定无痕空间"
                            : targetHost

                        let sheet = JBGlassSheetController(
                            icon: .symbol(name: "arrow.up.forward.app.fill", top: .systemBlue, bottom: .systemIndigo),
                            title: "是否打开「\(appName)」？",
                            subtitle: subtitle,
                            sections: sections,
                            onCancel: cancelAction
                        )
                        activeSheet = sheet
                        self.presentedAppLinkSheet = sheet
                        self.present(sheet, animated: false)
                    }
                    return
                }
            }

            if isMainFrame && isHTTP {
                applyMainFrameHTTPNavigationContext(
                    webView: webView,
                    url: url,
                    preferences: preferences,
                    uaMode: uaMode,
                    enforceLockdown: enforceLockdown,
                    isNewWindow: isNewWindow
                )
            }
        }

        decisionHandler(.allow, preferences)
    }

    private func applyMainFrameHTTPNavigationContext(
        webView: WKWebView,
        url: URL,
        preferences: WKWebpagePreferences,
        uaMode: UAMode,
        enforceLockdown: Bool,
        isNewWindow: Bool
    ) {
        JBBridgeApplyWebpageLockdownPreference(webView.configuration.defaultWebpagePreferences, enforceLockdown)
        webView.configuration.defaultWebpagePreferences.preferredContentMode = preferences.preferredContentMode
        let desiredUA = WebCompatEngine.customUserAgentString(for: uaMode)
        if webView.customUserAgent != desiredUA {
            webView.customUserAgent = desiredUA
        }
        let targetHost = JBURLHelper.hostKey(url.absoluteString)
        let curHost = JBURLHelper.hostKey(webView.url?.absoluteString)
        if !targetHost.isEmpty && targetHost != curHost {
            injectConfiguredScriptsAndRules(into: webView.configuration.userContentController, forURL: url.absoluteString)
        }
        let navKey = "\(ObjectIdentifier(webView).hashValue)|\(JBLogger.maskURL(url))|\(isNewWindow ? "new" : "main")"
        let now = ProcessInfo.processInfo.systemUptime
        if navKey != lastNavLogKey || (now - lastNavLogAt) >= 0.2 {
            lastNavLogKey = navKey
            lastNavLogAt = now
            let targetSuffix = isNewWindow ? " target=new" : ""
            let siteCompatDisabled = (!targetHost.isEmpty && (config.siteOverrides[targetHost]?.webCompatDisabled == true))
            let effectiveCompat = config.webCompatEnabled && !siteCompatDisabled
            let compatOverrideSuffix = siteCompatDisabled ? " siteCompatDisabled=true" : ""
            let isIncog = isIncognitoWebView(webView)
            JBLogVerbose(
                "NAV",
                "url=\(logSafeURL(url, isIncognito: isIncog)) ua=\(uaMode.rawValue) lockdown=\(enforceLockdown) compat=\(effectiveCompat)\(compatOverrideSuffix) exp=\(config.unlockExperimentalWebKit)\(targetSuffix)"
            )
        }
    }

    func openUniversalLinkInExternalApp(
        _ url: URL,
        preferredBundleId: String,
        fallbackTabId: String?,
        fallbackWebView: WKWebView?,
        isIncognito: Bool,
        logHost: String
    ) {
        let safeHost = UniversalLinkPolicyEngine.sanitizedLogHost(logHost, isIncognito: isIncognito)
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { [weak self, weak fallbackWebView] success in
            if success {
                JBLog("APPLINK", "opened_app method=uiapp host=\(safeHost)")
                return
            }
            JBBridgeOpenUniversalLinkViaLSAppLink(url, preferredBundleId.isEmpty ? nil : preferredBundleId) { [weak self, weak fallbackWebView] opened in
                if opened {
                    JBLog("APPLINK", "opened_app method=lsapplink host=\(safeHost)")
                    return
                }
                JBLog("APPLINK", "open_app_failed_fallback_web host=\(safeHost)")
                guard let self = self,
                      let tid = fallbackTabId,
                      let wv = fallbackWebView,
                      self.webViews[tid] === wv,
                      self.config.tabs.contains(where: { $0.id == tid }) else {
                    return
                }
                self.oneShotSkipAppLinkURLByTabId[tid] = url.absoluteString
                self.performCookieSafeLoad(url, forTabId: tid, on: wv)
                JBToastBanner.show(
                    in: self.view,
                    message: "未能拉起外部应用，已改为网页打开",
                    symbol: "safari.fill",
                    tint: .systemOrange
                )
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let http = navigationResponse.response as? HTTPURLResponse,
           JBURLHelper.isAttachmentContentDisposition(http.value(forHTTPHeaderField: "Content-Disposition")) {
            decisionHandler(.download)
            return
        }
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    private func sanitizeTabURLAfterDownloadHandoff(for webView: WKWebView) {
        guard let (tid, _) = webViews.first(where: { $0.value === webView }),
              let idx = config.tabs.firstIndex(where: { $0.id == tid }) else {
            return
        }
        pendingColdCookieReplayByTabId.removeValue(forKey: tid)
        if let committed = webView.backForwardList.currentItem {
            let committedURL = JBURLHelper.sanitizePersistedURL(committed.url.absoluteString)
            if !committedURL.isEmpty {
                config.tabs[idx].urlString = committedURL
            }
            if let title = committed.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                config.tabs[idx].title = title
            }
            downloadOnlyTabIds.remove(tid)
        } else {
            // Pure download tab (never committed a normal webpage): clear persisted download URL
            // so restarting the app never re-triggers the same download link automatically.
            downloadOnlyTabIds.insert(tid)
            config.tabs[idx].urlString = ""
            config.tabs[idx].title = "起始页"
            config.tabs[idx].customTitle = nil
            config.tabs[idx].isHibernated = false
        }
        config.save()
        if tid == currentTab?.id {
            refreshAddressBarState()
        }
    }

    private func originTab(for download: WKDownload) -> TabItem? {
        guard let tid = downloadOriginTabIds[ObjectIdentifier(download)] else { return nil }
        return config.tabs.first(where: { $0.id == tid })
    }

    private func cleanupDownloadOnlyWebViewIfNeeded(for download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let tid = downloadOriginTabIds.removeValue(forKey: key) else { return }
        guard downloadOnlyTabIds.contains(tid) else { return }
        if downloadOriginTabIds.values.contains(tid) {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.downloadOnlyTabIds.contains(tid) else { return }
            self.destroyWebView(forTabId: tid, reapProcess: false)
            if tid == self.currentTab?.id {
                self.renderActiveTab()
            }
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        if let (tid, _) = webViews.first(where: { $0.value === webView }) {
            downloadOriginTabIds[ObjectIdentifier(download)] = tid
        }
        if navigationAction.targetFrame?.isMainFrame ?? true {
            sanitizeTabURLAfterDownloadHandoff(for: webView)
        }
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        if let (tid, _) = webViews.first(where: { $0.value === webView }) {
            downloadOriginTabIds[ObjectIdentifier(download)] = tid
        }
        if navigationResponse.isForMainFrame {
            sanitizeTabURLAfterDownloadHandoff(for: webView)
        }
    }

    private func makeUniqueDownloadDestinationURL(suggestedFilename: String) -> URL {
        let rawSuggested = suggestedFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = "download-\(Int(Date().timeIntervalSince1970))"
        var baseName = rawSuggested
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        if baseName.isEmpty || baseName == "." || baseName == ".." {
            baseName = fallbackName
        }

        let dir = JBStoragePaths.downloadsDir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)

        var candidate = (dir as NSString).appendingPathComponent(baseName)
        var seq = 1
        while FileManager.default.fileExists(atPath: candidate)
            || DownloadManager.shared.isDestinationPathReserved(candidate) {
            let ns = baseName as NSString
            let ext = ns.pathExtension
            let stem = ns.deletingPathExtension
            let numbered = ext.isEmpty ? "\(stem) (\(seq))" : "\(stem) (\(seq)).\(ext)"
            candidate = (dir as NSString).appendingPathComponent(numbered)
            seq += 1
        }
        return URL(fileURLWithPath: candidate)
    }

    private func enqueueDownloadConfirmation(_ presentWork: @escaping () -> Void) {
        pendingDownloadConfirmations.append(presentWork)
        drainPendingDownloadConfirmations()
    }

    private func drainPendingDownloadConfirmations() {
        guard !isPresentingDownloadConfirmation else { return }
        guard !pendingDownloadConfirmations.isEmpty else { return }
        let next = pendingDownloadConfirmations.removeFirst()
        isPresentingDownloadConfirmation = true
        next()
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let destGuard = DownloadDestinationGuard(completionHandler)
        let origin = originTab(for: download)
        let isIncog = (origin?.isIncognitoSpace == true)
        if let rawURL = response.url?.absoluteString, !rawURL.isEmpty {
            let now = ProcessInfo.processInfo.systemUptime
            if let prevAt = recentDownloadPromptAt[rawURL], (now - prevAt) < 2.0 {
                let logURL = isIncog ? "incognito" : JBLogger.maskURL(response.url)
                JBLogVerbose("DOWNLOAD", "Deduplicated rapid duplicate download prompt url=\(logURL)")
                destGuard.invoke(nil)
                cleanupDownloadOnlyWebViewIfNeeded(for: download)
                return
            }
            if recentDownloadPromptAt.count >= 32 {
                recentDownloadPromptAt = recentDownloadPromptAt.filter { (now - $0.value) < 10.0 }
            }
            recentDownloadPromptAt[rawURL] = now
        }
        let inferredExt: String? = {
            guard let rawMIME = response.mimeType?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawMIME.isEmpty else {
                return nil
            }
            let primaryMIME = rawMIME.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
                .first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
            guard !primaryMIME.isEmpty, primaryMIME != "application/octet-stream" else {
                return nil
            }
            return UTType(mimeType: primaryMIME)?.preferredFilenameExtension
        }()
        let displayFilename = JBURLHelper.resolvedDownloadFilename(
            suggestedFilename: suggestedFilename,
            mimeType: response.mimeType,
            preferredExtension: inferredExt
        )

        let expectedLength = response.expectedContentLength
        let sizeText = expectedLength > 0
            ? ByteCountFormatter.string(fromByteCount: expectedLength, countStyle: .file)
            : "未知大小"
        let fallbackHost: String? = {
            guard let origin = origin else { return nil }
            let liveHost = JBURLHelper.hostKey(webViews[origin.id]?.url?.absoluteString)
            if !liveHost.isEmpty {
                return liveHost
            }
            let savedHost = JBURLHelper.hostKey(origin.urlString)
            return savedHost.isEmpty ? nil : savedHost
        }()
        let sourceDomain = JBURLHelper.downloadSourceDomain(for: response.url, fallbackHost: fallbackHost)

        enqueueDownloadConfirmation { [weak self] in
            let releaseQueueAfterDismiss: () -> Void = { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                    guard let self = self else { return }
                    self.isPresentingDownloadConfirmation = false
                    self.drainPendingDownloadConfirmations()
                }
            }

            guard let self = self, self.view.window != nil else {
                destGuard.invoke(nil)
                self?.cleanupDownloadOnlyWebViewIfNeeded(for: download)
                self?.isPresentingDownloadConfirmation = false
                self?.drainPendingDownloadConfirmations()
                return
            }

            func attemptPresent(remainingRetries: Int) {
                guard self.view.window != nil else {
                    destGuard.invoke(nil)
                    self.cleanupDownloadOnlyWebViewIfNeeded(for: download)
                    self.isPresentingDownloadConfirmation = false
                    self.drainPendingDownloadConfirmations()
                    return
                }

                var presenter: UIViewController = self
                while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
                    presenter = presented
                }
                if presenter is UIAlertController || presenter is UIActivityViewController || presenter.isBeingDismissed || presenter.presentedViewController != nil {
                    if remainingRetries > 0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                            guard self != nil else {
                                destGuard.invoke(nil)
                                return
                            }
                            attemptPresent(remainingRetries: remainingRetries - 1)
                        }
                        return
                    }
                    destGuard.invoke(nil)
                    self.cleanupDownloadOnlyWebViewIfNeeded(for: download)
                    JBToastBanner.show(
                        in: self.view,
                        message: "当前弹窗未关闭，已跳过下载：\(displayFilename)",
                        symbol: "exclamationmark.triangle.fill",
                        tint: .systemOrange
                    )
                    releaseQueueAfterDismiss()
                    return
                }

                let alert = UIAlertController(
                    title: "下载文件",
                    message: "文件名：\(displayFilename)\n预估大小：\(sizeText)\n来源域名：\(sourceDomain)",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
                    destGuard.invoke(nil)
                    self?.cleanupDownloadOnlyWebViewIfNeeded(for: download)
                    releaseQueueAfterDismiss()
                })
                alert.addAction(UIAlertAction(title: "下载", style: .default) { [weak self] _ in
                    guard let self = self else {
                        destGuard.invoke(nil)
                        return
                    }
                    let destURL = self.makeUniqueDownloadDestinationURL(suggestedFilename: displayFilename)
                    DownloadManager.shared.startDownload(
                        download,
                        filename: destURL.lastPathComponent,
                        sourceDomain: sourceDomain,
                        destinationURL: destURL,
                        expectedBytes: expectedLength,
                        isIncognito: isIncog
                    )
                    destGuard.invoke(destURL)
                    JBToastBanner.show(
                        in: self.view,
                        message: "开始下载：\(destURL.lastPathComponent)",
                        symbol: "arrow.down.circle.fill",
                        duration: 1.5
                    )
                    releaseQueueAfterDismiss()
                })
                presenter.present(alert, animated: true)
            }

            attemptPresent(remainingRetries: 12)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        let isIncog = (originTab(for: download)?.isIncognitoSpace == true)
        cleanupDownloadOnlyWebViewIfNeeded(for: download)
        guard let item = DownloadManager.shared.completeDownload(download) else { return }
        let effectiveIncog = isIncog || item.isIncognito
        JBLog("DOWNLOAD", "Completed \(effectiveIncog ? "<incognito>" : item.filename)")
        if presentedViewController is UIHostingController<HistoryAndDownloadsSheetView> {
            return
        }
        guard UIApplication.shared.applicationState == .active, view.window != nil else {
            return
        }

        let fileURL = item.destinationURL
        let fileExt = fileURL.pathExtension.lowercased()
        let isHTML = (fileExt == "html" || fileExt == "htm" || fileExt == "xhtml")
        let actualBytes: Int64 = {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let sz = attrs[.size] as? NSNumber,
               sz.int64Value > 0 {
                return sz.int64Value
            }
            return max(item.receivedBytes, item.expectedBytes)
        }()
        let sizeText = actualBytes > 0
            ? ByteCountFormatter.string(fromByteCount: actualBytes, countStyle: .file)
            : "已完成"

        enqueueDownloadConfirmation { [weak self] in
            let releaseQueueAfterDismiss: () -> Void = { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                    guard let self = self else { return }
                    self.isPresentingDownloadConfirmation = false
                    self.drainPendingDownloadConfirmations()
                }
            }

            guard let self = self,
                  self.view.window != nil,
                  UIApplication.shared.applicationState == .active else {
                self?.isPresentingDownloadConfirmation = false
                self?.drainPendingDownloadConfirmations()
                return
            }

            func attemptPresentCompletion(remainingRetries: Int) {
                guard self.view.window != nil, UIApplication.shared.applicationState == .active else {
                    self.isPresentingDownloadConfirmation = false
                    self.drainPendingDownloadConfirmations()
                    return
                }
                if self.presentedViewController is UIHostingController<HistoryAndDownloadsSheetView> {
                    releaseQueueAfterDismiss()
                    return
                }

                var presenter: UIViewController = self
                while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
                    presenter = presented
                }
                if presenter is UIAlertController || presenter is UIActivityViewController || presenter.isBeingDismissed || presenter.presentedViewController != nil {
                    if remainingRetries > 0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                            guard self != nil else { return }
                            attemptPresentCompletion(remainingRetries: remainingRetries - 1)
                        }
                        return
                    }
                    let toastHost: UIView = (self.presentedViewController != nil && !(self.presentedViewController is UIAlertController))
                        ? self.presentedViewController!.view
                        : self.view
                    JBToastBanner.show(
                        in: toastHost,
                        message: "下载完成：\(item.filename)",
                        symbol: "checkmark.circle.fill",
                        tint: .systemGreen,
                        duration: 2.0
                    )
                    releaseQueueAfterDismiss()
                    return
                }

                let alert = UIAlertController(
                    title: "下载完成",
                    message: "文件名：\(item.filename)\n大小：\(sizeText)",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "稍后查看", style: .cancel) { _ in
                    releaseQueueAfterDismiss()
                })
                if isHTML {
                    let previewAction = UIAlertAction(title: "立即预览 HTML", style: .default) { [weak self] _ in
                        releaseQueueAfterDismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            guard let self = self else { return }
                            if self.presentedViewController != nil {
                                self.dismiss(animated: true) { [weak self] in
                                    self?.previewLocalHTMLFile(fileURL)
                                }
                            } else {
                                self.previewLocalHTMLFile(fileURL)
                            }
                        }
                    }
                    alert.addAction(previewAction)
                    alert.addAction(UIAlertAction(title: "打开 / 分享", style: .default) { [weak self] _ in
                        releaseQueueAfterDismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            self?.presentSystemShare(items: [fileURL])
                        }
                    })
                    alert.preferredAction = previewAction
                } else {
                    let openAction = UIAlertAction(title: "立即打开 / 分享", style: .default) { [weak self] _ in
                        releaseQueueAfterDismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            self?.presentSystemShare(items: [fileURL])
                        }
                    }
                    alert.addAction(openAction)
                    alert.preferredAction = openAction
                }
                presenter.present(alert, animated: true)
            }

            attemptPresentCompletion(remainingRetries: 10)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        let isIncog = (originTab(for: download)?.isIncognitoSpace == true)
        cleanupDownloadOnlyWebViewIfNeeded(for: download)
        let res = DownloadManager.shared.failDownload(download)
        guard let item = res.item else { return }
        try? FileManager.default.removeItem(at: item.destinationURL)
        let effectiveIncog = isIncog || item.isIncognito
        let logName = effectiveIncog ? "<incognito>" : item.filename
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            JBLog("DOWNLOAD", "Cancelled \(logName)")
            return
        }
        let safeErr = effectiveIncog ? "<redacted>" : error.localizedDescription
        JBLog("DOWNLOAD", "Failed \(logName): \(safeErr)")
        let toastHost: UIView = (presentedViewController != nil && !(presentedViewController is UIAlertController))
            ? presentedViewController!.view
            : view
        JBToastBanner.show(
            in: toastHost,
            message: "下载失败：\(error.localizedDescription)",
            symbol: "xmark.octagon.fill",
            tint: .systemRed
        )
    }

    private func checkAndReplayColdZeroCookieNavigationIfNeeded(for webView: WKWebView, stage: String) {
        guard let (tid, _) = webViews.first(where: { $0.value === webView }),
              var pending = pendingColdCookieReplayByTabId[tid] else {
            return
        }
        let store = webView.configuration.websiteDataStore
        let storeKey = ObjectIdentifier(store)
        guard store.isPersistent,
              storeKey == pending.storeKey,
              tabLoadGeneration[tid] == pending.loadGeneration else {
            pendingColdCookieReplayByTabId.removeValue(forKey: tid)
            return
        }
        if pending.checking {
            if stage == "finish" {
                pending.recheckOnFinish = true
                pendingColdCookieReplayByTabId[tid] = pending
            }
            return
        }
        pending.checking = true
        pendingColdCookieReplayByTabId[tid] = pending
        let expectedGen = pending.loadGeneration
        store.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
            DispatchQueue.main.async {
                guard let self = self,
                      let webView = webView,
                      var current = self.pendingColdCookieReplayByTabId[tid],
                      current.loadGeneration == expectedGen,
                      self.webViews[tid] === webView,
                      self.tabLoadGeneration[tid] == expectedGen else {
                    return
                }
                let count = self.effectiveCookieCount(in: cookies)
                let liveNet = JBBridgeWebViewNetworkingPID(webView)
                if count > 0 {
                    self.markStoreKnownToHaveCookies(store)
                    if liveNet > 0 {
                        self.warmedStoreNetPIDs[current.storeKey] = liveNet
                    }
                    self.pendingColdCookieReplayByTabId.removeValue(forKey: tid)
                    let alreadyReplayed = (liveNet > 0 && self.coldCookieReplayedNetPIDByTabId[tid] == liveNet)
                    if !alreadyReplayed {
                        if liveNet > 0 {
                            self.coldCookieReplayedNetPIDByTabId[tid] = liveNet
                        }
                        if let idx = self.config.tabs.firstIndex(where: { $0.id == tid }) {
                            let cleanOrig = JBURLHelper.sanitizePersistedURL(current.originalURL.absoluteString)
                            if !cleanOrig.isEmpty {
                                self.config.tabs[idx].urlString = cleanOrig
                            }
                        }
                        let hostLabel = JBURLHelper.hostKey(current.originalURL.absoluteString)
                        JBLog(
                            "COOKIE",
                            "Hydrated 0->\(count) at \(stage) netPID=\(liveNet) -> replaying original host=\(hostLabel.isEmpty ? "-" : hostLabel)"
                        )
                        webView.stopLoading()
                        self.performCookieSafeLoad(current.originalURL, forTabId: tid, on: webView, allowColdZeroReplay: false)
                    }
                    return
                }
                if current.recheckOnFinish && stage != "finish" {
                    current.checking = false
                    current.recheckOnFinish = false
                    self.pendingColdCookieReplayByTabId[tid] = current
                    self.checkAndReplayColdZeroCookieNavigationIfNeeded(for: webView, stage: "finish")
                } else if stage == "finish" {
                    self.pendingColdCookieReplayByTabId.removeValue(forKey: tid)
                } else {
                    current.checking = false
                    self.pendingColdCookieReplayByTabId[tid] = current
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        checkAndReplayColdZeroCookieNavigationIfNeeded(for: webView, stage: "redirect")
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        UserscriptManager.shared.resetMenuCommands(for: webView)
        PageTranslationEngine.shared.resetState(for: webView)
        userManuallyZoomedWebViewIds.remove(ObjectIdentifier(webView))
        if webView === currentWebView {
            cancelPendingPostLoadHeavyTrim()
            resetRotationZoomTracking()
            errorOverlay.isHidden = true
            reconcileAppModePresentation(animated: false)
            refreshAddressBarState()
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let (tid, _) = webViews.first(where: { $0.value === webView }) {
            downloadOnlyTabIds.remove(tid)
        }
        userManuallyZoomedWebViewIds.remove(ObjectIdentifier(webView))
        applyPageZoom(to: webView, url: webView.url)
        if webView === currentWebView {
            resetRotationZoomTracking()
            reconcileAutoLowPowerMode()
            reconcileAppModePresentation(animated: true)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncTabMetadata(from: webView)
        applyPageZoom(to: webView, url: webView.url)
        let store = webView.configuration.websiteDataStore
        let storeKey = ObjectIdentifier(store)
        let netPID = JBBridgeWebViewNetworkingPID(webView)
        if store.isPersistent && netPID > 0 && warmedStoreNetPIDs[storeKey] != netPID {
            store.httpCookieStore.getAllCookies { [weak self] cookies in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if self.effectiveCookieCount(in: cookies) > 0 {
                        self.markStoreKnownToHaveCookies(store)
                        self.warmedStoreNetPIDs[storeKey] = netPID
                    } else if !self.isStoreKnownToHaveCookies(store) {
                        self.warmedStoreNetPIDs[storeKey] = netPID
                    }
                }
            }
        }
        checkAndReplayColdZeroCookieNavigationIfNeeded(for: webView, stage: "finish")
        var finishedTabKeepAliveLocked = false
        if let (tid, _) = webViews.first(where: { $0.value === webView }),
           let idx = config.tabs.firstIndex(where: { $0.id == tid }) {
            let tab = config.tabs[idx]
            finishedTabKeepAliveLocked = tab.keepAliveLocked
            crashedReloadOnceSet.remove(tid)
            recentUserLinkClickByTabId.removeValue(forKey: tid)
            HistoryStore.shared.recordVisit(
                title: tab.title,
                urlString: tab.urlString,
                isIncognito: tab.isIncognitoSpace
            )
            config.save()

            // Restore scroll reading ratio after waking from dehydration!
            if let ratio = pendingScrollRestoreRatio.removeValue(forKey: tid), ratio > 0.01 {
                let js = """
setTimeout(function() {
  var maxH = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
  if (maxH > 0) window.scrollTo(0, Math.round(maxH * \(ratio)));
}, 140);
"""
                webView.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
            }
            cancelPendingSnapshotCapture(forTabId: tid)
            let snapWork = DispatchWorkItem { [weak self, weak webView] in
                guard let self = self else { return }
                self.pendingSnapshotWorkItemByTabId.removeValue(forKey: tid)
                guard let webView = webView,
                      UIApplication.shared.applicationState == .active,
                      self.webViews[tid] === webView else {
                    return
                }
                self.captureSnapshotForTab(id: tid)
            }
            pendingSnapshotWorkItemByTabId[tid] = snapWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: snapWork)
        }
        PageTranslationEngine.shared.probeAndAutoTranslateIfNeeded(
            on: webView,
            configProvider: { [weak self] in self?.config }
        ) { [weak self] in
            self?.refreshAddressBarState()
        }
        if config.effectiveLogLevel == .verbose,
           webView === currentWebView,
           let finishURL = webView.url,
           let scheme = finishURL.scheme?.lowercased(),
           (scheme == "http" || scheme == "https") {
            let expectedHost = JBURLHelper.hostKey(finishURL.absoluteString)
            if !expectedHost.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak webView] in
                    guard let self = self,
                          let webView = webView,
                          self.config.effectiveLogLevel == .verbose,
                          webView === self.currentWebView else {
                        return
                    }
                    let currentHost = JBURLHelper.hostKey(webView.url?.absoluteString)
                    guard !currentHost.isEmpty, currentHost == expectedHost else { return }
                    let probeJS = """
(() => {
  try {
    var b = document.body;
    var r = b ? b.getBoundingClientRect() : null;
    var txt = (b && b.innerText) ? b.innerText.trim().length : 0;
    return {
      rs: String(document.readyState || ''),
      ch: b ? Number(b.childElementCount || 0) : -1,
      visTxt: Number(txt),
      cvs: Number(document.querySelectorAll('canvas').length || 0),
      ifr: Number(document.querySelectorAll('iframe').length || 0),
      bh: r ? Math.round(r.height) : -1
    };
  } catch (_) {
    return null;
  }
})();
"""
                    webView.evaluateJavaScript(probeJS) { [weak self, weak webView] result, _ in
                        guard let self = self,
                              let webView = webView,
                              self.config.effectiveLogLevel == .verbose,
                              webView === self.currentWebView,
                              let dict = result as? [String: Any] else {
                            return
                        }
                        let liveHost = JBURLHelper.hostKey(webView.url?.absoluteString)
                        guard !liveHost.isEmpty, liveHost == expectedHost else { return }
                        let rs = (dict["rs"] as? String) ?? ""
                        let ch = (dict["ch"] as? NSNumber)?.intValue ?? -1
                        let visTxt = (dict["visTxt"] as? NSNumber)?.intValue ?? 0
                        let cvs = (dict["cvs"] as? NSNumber)?.intValue ?? 0
                        let ifr = (dict["ifr"] as? NSNumber)?.intValue ?? 0
                        let bh = (dict["bh"] as? NSNumber)?.intValue ?? -1
                        if visTxt == 0 || ch <= 0 || bh <= 0 {
                            let isIncog = self.isIncognitoWebView(webView)
                            JBLogVerbose("DOM-PROBE", "host=\(self.logSafeHostLiteral(liveHost, isIncognito: isIncog, emptyFallback: "")) rs=\(rs) ch=\(ch) visTxt=\(visTxt) cvs=\(cvs) ifr=\(ifr) bh=\(bh)")
                        }
                    }
                }
            }
        }
        if webView === currentWebView {
            if let tab = currentTab, !tab.isStartPage {
                schedulePostLoadHeavyTrimCheck(forTabId: tab.id)
            }
            let now = Date().timeIntervalSince1970
            let currentSpecs = collectActivePIDSpecs(includeCurrentTab: config.jetsamBgGuardEnabled)
            let pidsChanged = (currentSpecs != lastForegroundJetsamPIDSpecs)
            if pidsChanged {
                lastDidFinishJetsamApplyAt = now
                applyForegroundJetsamProtectionSoon()
            } else if (now - lastDidFinishJetsamApplyAt) >= 25.0 {
                lastDidFinishJetsamApplyAt = now
                applyForegroundJetsamProtectionSoon(singleWaveOnly: true)
            }
        } else if finishedTabKeepAliveLocked || hasLiveBackgroundLockedTabs() {
            let now = Date().timeIntervalSince1970
            if (now - lastDidFinishJetsamApplyAt) >= 25.0 {
                lastDidFinishJetsamApplyAt = now
                applyForegroundJetsamProtectionSoon(singleWaveOnly: true)
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let nsErr = error as NSError
        let isIgnoredNoise = (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled)
            || (nsErr.domain == "WebKitErrorDomain" && nsErr.code == 102)
        if !isIgnoredNoise {
            let isIncog = isIncognitoWebView(webView)
            let safeURL = logSafeURL(webView.url, isIncognito: isIncog)
            let safeErr = isIncog ? "<redacted>" : error.localizedDescription
            JBLogVerbose("NAV-FAIL", "stage=provisional url=\(safeURL) code=\(nsErr.code) domain=\(nsErr.domain) err=\(safeErr)")
            JBHealthMetrics.shared.recordNavFail()
            let stage = "provisional"
            let rawFailURL = webView.url?.absoluteString ?? (nsErr.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            let safeHost = logSafeHostFromURL(rawFailURL, isIncognito: isIncog)
            let dedupKey = "nav|\(stage)|\(nsErr.domain)|\(nsErr.code)|\(safeHost)"
            let gate = JBErrorDedupGate.shared.evaluate(key: dedupKey)
            if gate.emit {
                let supSuffix = gate.suppressed > 0 ? " suppressed=\(gate.suppressed)" : ""
                JBLog("NAV-FAIL", "stage=\(stage) domain=\(nsErr.domain) code=\(nsErr.code) host=\(safeHost)\(supSuffix)")
            }
        }
        handleWebLoadError(webView: webView, error: nsErr, isProvisional: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        let nsErr = error as NSError
        let isIgnoredNoise = (nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled)
            || (nsErr.domain == "WebKitErrorDomain" && nsErr.code == 102)
        if !isIgnoredNoise {
            let isIncog = isIncognitoWebView(webView)
            let safeURL = logSafeURL(webView.url, isIncognito: isIncog)
            let safeErr = isIncog ? "<redacted>" : error.localizedDescription
            JBLogVerbose("NAV-FAIL", "stage=commit url=\(safeURL) code=\(nsErr.code) domain=\(nsErr.domain) err=\(safeErr)")
            JBHealthMetrics.shared.recordNavFail()
            let stage = "commit"
            let rawFailURL = webView.url?.absoluteString ?? (nsErr.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            let safeHost = logSafeHostFromURL(rawFailURL, isIncognito: isIncog)
            let dedupKey = "nav|\(stage)|\(nsErr.domain)|\(nsErr.code)|\(safeHost)"
            let gate = JBErrorDedupGate.shared.evaluate(key: dedupKey)
            if gate.emit {
                let supSuffix = gate.suppressed > 0 ? " suppressed=\(gate.suppressed)" : ""
                JBLog("NAV-FAIL", "stage=\(stage) domain=\(nsErr.domain) code=\(nsErr.code) host=\(safeHost)\(supSuffix)")
            }
        }
        handleWebLoadError(webView: webView, error: nsErr, isProvisional: false)
    }

    private func handleWebLoadError(webView: WKWebView, error: NSError, isProvisional: Bool) {
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
        guard webView === currentWebView else { return }
        let failedURL = (error.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            ?? webView.url?.absoluteString
            ?? currentTab?.urlString
            ?? ""

        let isTransientOffline = (error.domain == NSURLErrorDomain)
            && (error.code == NSURLErrorNotConnectedToInternet || error.code == NSURLErrorNetworkConnectionLost)
        if isProvisional,
           isTransientOffline,
           let tid = currentTab?.id,
           let retryURL = URL(string: failedURL),
           let scheme = retryURL.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           lastForegroundTransitionUptime > 0,
           (ProcessInfo.processInfo.systemUptime - lastForegroundTransitionUptime) <= 3.0,
           fgTransientRetryEpochByTabId[tid] != bgEpochCounter {
            fgTransientRetryEpochByTabId[tid] = bgEpochCounter
            let expectedGen = tabLoadGeneration[tid]
            let hostLabel = JBURLHelper.hostKey(failedURL)
            let isIncog = isIncognitoTab(id: tid) || isIncognitoWebView(webView)
            JBLog("NAV", "Foreground transient error code=\(error.code) -> silent retry in 0.8s host=\(logSafeHostLiteral(hostLabel, isIncognito: isIncog))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak webView] in
                guard let self = self,
                      let webView = webView,
                      UIApplication.shared.applicationState == .active,
                      self.webViews[tid] === webView,
                      self.currentTab?.id == tid,
                      self.tabLoadGeneration[tid] == expectedGen else {
                    return
                }
                self.performCookieSafeLoad(retryURL, forTabId: tid, on: webView)
            }
            return
        }

        if let tid = currentTab?.id {
            pendingColdCookieReplayByTabId.removeValue(forKey: tid)
        }
        errorOverlay.configure(error: error, failedURL: failedURL)
        errorOverlay.isHidden = false
        reconcileAppModePresentation(animated: false)
        refreshAddressBarState()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let (tid, _) = webViews.first(where: { $0.value === webView }) else { return }
        JBHealthMetrics.shared.recordWebContentCrash()
        let appState = UIApplication.shared.applicationState
        let isForegroundActive = (appState == .active)
        let stateLabel: String
        switch appState {
        case .active: stateLabel = "active"
        case .inactive: stateLabel = "inactive"
        case .background: stateLabel = "background"
        @unknown default: stateLabel = "background"
        }

        let isActiveTab = (tid == currentTab?.id)
        let tabURL = config.tabs.first(where: { $0.id == tid })?.urlString
        let host = JBURLHelper.hostKey(webView.url?.absoluteString ?? tabURL)
        let isIncog = isIncognitoTab(id: tid) || isIncognitoWebView(webView)
        let logHost = logSafeHostLiteral(host, isIncognito: isIncog)

        if !isActiveTab {
            let dehydrated = dehydrateTab(id: tid, reason: "xnu_webcontent_terminated")
            let actionLabel = dehydrated ? "bg_tab_dehydrate" : "skipped_guard"
            JBLog(
                "WEBKIT",
                "WebContent terminated host=\(logHost) appState=\(stateLabel) activeTab=false -> \(actionLabel)"
            )
            return
        }

        if !isForegroundActive {
            bgTerminatedActiveTabId = tid
            _ = dehydrateTab(id: tid, reason: "bg_active_terminated", allowActive: true)
            JBLog(
                "WEBKIT",
                "WebContent terminated host=\(logHost) appState=\(stateLabel) activeTab=true -> deferred_dehydrate"
            )
            return
        }

        let now = Date().timeIntervalSince1970
        let prev = recentCrashByTabId[tid]
        let crashCount = (prev != nil && (now - prev!.lastAt) <= 90.0) ? (prev!.count + 1) : 1
        recentCrashByTabId[tid] = (count: crashCount, lastAt: now)

        if crashCount >= 2 {
            crashedReloadOnceSet.remove(tid)
            _ = dehydrateTab(id: tid, reason: "crash_circuit_breaker", allowActive: true)
            JBBridgeReleaseHostMemory()
            JBLog(
                "WEBKIT",
                "WebContent terminated host=\(logHost) appState=\(stateLabel) activeTab=true crashes=\(crashCount)/90s -> circuit_break"
            )
            JBToastBanner.show(
                in: view,
                message: "页面短时连续崩溃，已自动休眠防发热",
                symbol: "flame.fill",
                tint: .systemOrange
            )
            return
        }

        crashedReloadOnceSet.insert(tid)
        JBLog(
            "WEBKIT",
            "WebContent terminated host=\(logHost) appState=\(stateLabel) activeTab=true crashes=\(crashCount)/90s -> auto_reload"
        )
        webView.reload()
    }

    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let guardObj = AuthChallengeGuard(completionHandler)
        let method = challenge.protectionSpace.authenticationMethod

        if method == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            let host = challenge.protectionSpace.host.lowercased()
            let certInfo = JBBridgeExtractLeafCertInfo(trust)
            let fp = certInfo["fingerprint"] ?? ""
            if !fp.isEmpty, config.trustedCertFingerprints[host] == fp {
                guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
                return
            }
            guard webView === currentWebView, presentedViewController == nil else {
                guardObj.invoke(.performDefaultHandling, credential: nil)
                return
            }
            var secError: CFError?
            if SecTrustEvaluateWithError(trust, &secError) {
                guardObj.invoke(.performDefaultHandling, credential: nil)
                return
            }
            let shortFP = fp.count > 16 ? "\(fp.prefix(8))…\(fp.suffix(8))" : fp
            let alert = UIAlertController(
                title: "不受信任的 TLS 证书",
                message: "站点：\(host)\n指纹：\(shortFP)\n是否信任该自建/内网证书？",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "拒绝连接", style: .cancel) { _ in
                guardObj.invoke(.cancelAuthenticationChallenge, credential: nil)
            })
            alert.addAction(UIAlertAction(title: "信任此指纹", style: .destructive) { [weak self] _ in
                if !fp.isEmpty {
                    self?.config.trustedCertFingerprints[host] = fp
                    self?.config.save()
                }
                guardObj.invoke(.useCredential, credential: JBBridgeCredentialForAcceptedTrust(trust))
            })
            present(alert, animated: true)
            return
        }

        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest {
            guard webView === currentWebView, presentedViewController == nil else {
                guardObj.invoke(.performDefaultHandling, credential: nil)
                return
            }
            let alert = UIAlertController(
                title: "网站登录认证",
                message: challenge.protectionSpace.host,
                preferredStyle: .alert
            )
            alert.addTextField { tf in tf.placeholder = "用户名" }
            alert.addTextField { tf in
                tf.placeholder = "密码"
                tf.isSecureTextEntry = true
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
                guardObj.invoke(.cancelAuthenticationChallenge, credential: nil)
            })
            alert.addAction(UIAlertAction(title: "登录", style: .default) { [weak alert] _ in
                let user = alert?.textFields?.first?.text ?? ""
                let pass = alert?.textFields?.last?.text ?? ""
                let cred = URLCredential(user: user, password: pass, persistence: .forSession)
                guardObj.invoke(.useCredential, credential: cred)
            })
            present(alert, animated: true)
            return
        }

        guardObj.invoke(.performDefaultHandling, credential: nil)
    }

    // MARK: - WKUIDelegate (Popup Filter, Context Menu Save Image, Media & JS Dialogs)

    private func createChildPopupWebView(
        openerWebView: WKWebView,
        configuration: WKWebViewConfiguration,
        targetURL: URL?,
        sourceHost: String
    ) -> WKWebView {
        let openerEntry = webViews.first(where: { $0.value === openerWebView })
        let openerTabId = openerEntry?.key
        let openerSpaceId = openerTabId.flatMap { id in
            config.tabs.first(where: { $0.id == id })?.spaceId
        } ?? config.activeSpaceId

        let rawURL = targetURL?.absoluteString ?? ""
        let cleanURL = JBURLHelper.sanitizePersistedURL(rawURL)
        let displayTitle: String
        if !cleanURL.isEmpty {
            displayTitle = JBURLHelper.displayDomain(cleanURL)
        } else if !sourceHost.isEmpty {
            displayTitle = "\(sourceHost) 窗口"
        } else {
            displayTitle = "新窗口"
        }

        let item = TabItem(
            spaceId: openerSpaceId,
            title: displayTitle,
            urlString: cleanURL
        )
        if let openerTabId = openerTabId {
            popupOpenerTabIds[item.id] = openerTabId
        }
        let oldSpaceId = config.activeSpaceId
        let suppressLockedIncognitoTakeover = (
            openerSpaceId == SpaceProfile.incognitoID
            && oldSpaceId != SpaceProfile.incognitoID
            && PrivacyLockManager.shared.isIncognitoAccessBlockedNow
        )
        if suppressLockedIncognitoTakeover {
            config.tabs.append(item)
            config.selectedTabIdsBySpace[openerSpaceId] = item.id
            let childWV = buildWebView(for: item, inheritedConfiguration: configuration)
            config.save()
            refreshAddressBarState()
            JBLog("PRIVACY", "Suppressed silent space switch for locked incognito popup")
            return childWV
        }
        if openerSpaceId != oldSpaceId {
            dehydrateLeavingSpaceNonLockedTabs(leavingSpaceId: oldSpaceId, targetSpaceId: openerSpaceId)
        } else {
            captureCurrentTabScrollRatio()
        }
        config.tabs.append(item)
        config.activeSpaceId = openerSpaceId
        config.selectedTabIdsBySpace[openerSpaceId] = item.id

        // Crucial: reuse WebKit's passed-in WKWebViewConfiguration so _relatedWebView
        // preserves window.opener & window.close() for OAuth popups (e.g. Google Drive)!
        let childWV = buildWebView(for: item, inheritedConfiguration: configuration)
        config.save()
        renderActiveTab()
        return childWV
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let targetURL = navigationAction.request.url
        let scheme = targetURL?.scheme?.lowercased() ?? ""

        // Non-web custom URL scheme opened via window.open (e.g. apple-magnifier://)
        if let targetURL = targetURL,
           !scheme.isEmpty,
           !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
            let tid = webViews.first(where: { $0.value === webView })?.key
            let tab = tid.flatMap { id in config.tabs.first(where: { $0.id == id }) }
            let isIncog = (tab?.isIncognitoSpace == true)
            let now = ProcessInfo.processInfo.systemUptime
            if UniversalLinkPolicyEngine.shouldSuppressAutoCustomScheme(
                nowUptime: now,
                suppressedUntilUptime: tid.flatMap { suppressAutoCustomSchemeUntilByTabId[$0] },
                isExplicitUserLinkTap: navigationAction.navigationType == .linkActivated
            ) {
                let rawHost = JBURLHelper.hostKey(webView.url?.absoluteString ?? tab?.urlString)
                let logHost = UniversalLinkPolicyEngine.sanitizedLogHost(rawHost, isIncognito: isIncog)
                JBLogVerbose("APPLINK", "suppressed_auto_custom_scheme host=\(logHost)")
                return nil
            }
            if webView === currentWebView,
               presentedViewController == nil,
               !PrivacyLockManager.shared.isIncognitoLockOverlayVisible,
               UIApplication.shared.canOpenURL(targetURL) {
                let alert = UIAlertController(
                    title: "允许打开外部应用？",
                    message: "网页请求拉起「\(scheme)://」协议应用",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "拦截", style: .cancel))
                alert.addAction(UIAlertAction(title: "允许打开", style: .default) { _ in
                    UIApplication.shared.open(targetURL, options: [:], completionHandler: nil)
                })
                present(alert, animated: true)
            }
            return nil
        }

        let sourceHost = JBURLHelper.hostKey(webView.url?.absoluteString ?? currentTab?.urlString)
        let siteTrusted = (!sourceHost.isEmpty && (config.siteOverrides[sourceHost]?.allowPopups == true))
        let policy = config.effectivePopupPolicy

        if policy == .allowAll
            || siteTrusted
            || DOMPurifier.isUserGestureInitiated(
                navigationAction: navigationAction,
                lastNativeTouchTimestamp: lastUserTouchTime
            ) {
            return createChildPopupWebView(
                openerWebView: webView,
                configuration: configuration,
                targetURL: targetURL,
                sourceHost: sourceHost
            )
        }

        if policy == .blockAuto {
            JBToastBanner.show(
                in: view,
                message: "已静默拦截自动弹窗（可在设置切换为询问）",
                symbol: "hand.raised.fill",
                tint: .systemOrange
            )
            return nil
        }

        // Default (.ask): prompt user whether to open or trust site!
        if webView === currentWebView, let promptURL = targetURL ?? webView.url {
            presentPopupPermissionPrompt(targetURL: promptURL, sourceHost: sourceHost)
        }
        return nil
    }

    private func presentPopupPermissionPrompt(targetURL: URL, sourceHost: String) {
        if presentedViewController != nil {
            createNewTab(in: config.activeSpaceId, urlString: targetURL.absoluteString, selectImmediately: true)
            return
        }

        var allowRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "plus.square.fill",
                tint: .systemBlue,
                title: "允许打开新标签页"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpaceId, urlString: targetURL.absoluteString, selectImmediately: true)
            },
            JBGlassRowItem(
                symbol: "plus.square.on.square",
                tint: .systemTeal,
                title: "在后台静默打开标签"
            ) { [weak self] in
                guard let self = self else { return }
                self.createNewTab(in: self.config.activeSpaceId, urlString: targetURL.absoluteString, selectImmediately: false)
                JBToastBanner.show(in: self.view, message: "已在后台打开新标签", symbol: "plus.square.on.square", tint: .systemTeal)
            }
        ]

        if !sourceHost.isEmpty {
            allowRows.append(
                JBGlassRowItem(
                    symbol: "checkmark.shield.fill",
                    tint: .systemGreen,
                    title: "始终允许 \(sourceHost) 打开弹窗"
                ) { [weak self] in
                    guard let self = self else { return }
                    self.setSiteAllowPopups(host: sourceHost, allow: true)
                    self.createNewTab(in: self.config.activeSpaceId, urlString: targetURL.absoluteString, selectImmediately: true)
                }
            )
        }

        let blockRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "hand.raised.fill",
                tint: .systemRed,
                title: "拦截此次弹窗",
                isDestructive: true
            ) {}
        ]

        let sheet = JBGlassSheetController(
            icon: .symbol(name: "uiwindow.split.2x1", top: .systemBlue, bottom: .systemIndigo),
            title: "网页请求打开新窗口",
            subtitle: targetURL.absoluteString,
            sections: [allowRows, blockRows]
        )
        present(sheet, animated: false)
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let (tid, _) = webViews.first(where: { $0.value === webView }) {
            closeTab(id: tid)
        }
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.prompt)
    }

    func webView(
        _ webView: WKWebView,
        contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
        completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
    ) {
        let linkURL = elementInfo.linkURL
        webView.evaluateJavaScript("window.__jbContextImgSrc || '';", in: nil, in: .page) { [weak self] result in
            var imgSrc = ""
            if case .success(let val) = result, let s = val as? String {
                imgSrc = s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if linkURL == nil && imgSrc.isEmpty {
                completionHandler(nil)
                return
            }

            let cfg = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var items: [UIMenuElement] = []
                if let linkURL = linkURL {
                    items.append(UIAction(title: "新标签页打开", image: UIImage(systemName: "plus.square")) { _ in
                        guard let self = self else { return }
                        self.createNewTab(in: self.config.activeSpaceId, urlString: linkURL.absoluteString, selectImmediately: true)
                    })
                    items.append(UIAction(title: "后台新标签打开", image: UIImage(systemName: "plus.square.on.square")) { _ in
                        guard let self = self else { return }
                        self.createNewTab(in: self.config.activeSpaceId, urlString: linkURL.absoluteString, selectImmediately: false)
                        JBToastBanner.show(in: self.view, message: "已在后台新建标签", symbol: "plus.square.on.square")
                    })
                    items.append(UIAction(title: "无痕隐私打开", image: UIImage(systemName: "eye.slash")) { _ in
                        self?.openNewIncognitoTabFromUI(urlString: linkURL.absoluteString, source: "link_context_incognito")
                    })
                    items.append(UIAction(title: "拷贝链接地址", image: UIImage(systemName: "doc.on.doc")) { _ in
                        UIPasteboard.general.string = linkURL.absoluteString
                    })
                    items.append(UIAction(title: "外部浏览器打开…", image: UIImage(systemName: "safari")) { _ in
                        self?.presentExternalBrowserPicker(for: linkURL)
                    })
                }
                if !imgSrc.isEmpty {
                    items.append(UIAction(title: "保存图片到系统相册", image: UIImage(systemName: "square.and.arrow.down")) { _ in
                        self?.saveWebImageToPhotos(src: imgSrc)
                    })
                    if let imgURL = URL(string: JBURLHelper.sanitizePersistedURL(imgSrc)) {
                        items.append(UIAction(title: "新标签查看原图", image: UIImage(systemName: "photo")) { _ in
                            guard let self = self else { return }
                            self.createNewTab(in: self.config.activeSpaceId, urlString: imgURL.absoluteString, selectImmediately: true)
                        })
                        items.append(UIAction(title: "拷贝图片链接", image: UIImage(systemName: "link")) { _ in
                            UIPasteboard.general.string = imgURL.absoluteString
                        })
                    }
                }
                return UIMenu(title: linkURL?.absoluteString ?? "图片操作", children: items)
            }
            completionHandler(cfg)
        }
    }

    private func saveWebImageToPhotos(src: String) {
        if src.hasPrefix("data:image"),
           let comma = src.firstIndex(of: ",") {
            let b64 = String(src[src.index(after: comma)...])
            if let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
               let img = UIImage(data: data) {
                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                JBToastBanner.show(in: view, message: "图片已保存到系统相册", symbol: "photo.fill")
                return
            }
        }
        guard let url = URL(string: src) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let img = UIImage(data: data) else {
                DispatchQueue.main.async {
                    if let self = self {
                        JBToastBanner.show(in: self.view, message: "图片下载失败", symbol: "exclamationmark.triangle.fill")
                    }
                }
                return
            }
            DispatchQueue.main.async {
                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                if let self = self {
                    JBToastBanner.show(in: self.view, message: "图片已保存到系统相册", symbol: "photo.fill")
                }
            }
        }.resume()
    }

    private func canPresentJSDialog(for webView: WKWebView) -> Bool {
        webView === currentWebView
            && view.window != nil
            && presentedViewController == nil
            && transitionCoordinator == nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let g = JSAlertGuard(completionHandler)
        guard canPresentJSDialog(for: webView) else {
            g.invoke()
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in g.invoke() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let g = JSConfirmGuard(completionHandler)
        guard canPresentJSDialog(for: webView) else {
            g.invoke(false)
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in g.invoke(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in g.invoke(true) })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let g = JSPromptGuard(completionHandler)
        guard canPresentJSDialog(for: webView) else {
            g.invoke(nil)
            return
        }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = defaultText }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in g.invoke(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak alert] _ in
            g.invoke(alert?.textFields?.first?.text ?? "")
        })
        present(alert, animated: true)
    }
}
