import Foundation
import WebKit

final class DOMPurifier {
    static let shared = DOMPurifier()

    private let ruleIdentifier = "com.lili.jetbrowser.loon.complement.v1"
    private(set) var cachedRuleList: WKContentRuleList?
    private var isCompiling = false
    private var waiters: [(WKContentRuleList?) -> Void] = []

    private init() {}

    /// Compiles and caches the zero-memory-overhead native WKContentRuleList that collapses
    /// leftover empty ad boxes & broken iframe slots after Loon REJECTs network ad requests.
    func prepareRuleList(completion: @escaping (WKContentRuleList?) -> Void) {
        if let existing = cachedRuleList {
            completion(existing)
            return
        }
        waiters.append(completion)
        guard !isCompiling else { return }
        isCompiling = true

        guard let store = WKContentRuleListStore.default() else {
            finishCompilation(with: nil)
            return
        }

        let ident = ruleIdentifier
        store.lookUpContentRuleList(forIdentifier: ident) { [weak self] found, _ in
            if let found = found {
                self?.finishCompilation(with: found)
                return
            }
            store.compileContentRuleList(
                forIdentifier: ident,
                encodedContentRuleList: DOMPurifier.loonComplementRulesJSON
            ) { [weak self] compiled, err in
                if let err = err {
                    JBLog("PURIFIER", "WKContentRuleList compile error: \(err.localizedDescription)")
                }
                self?.finishCompilation(with: compiled)
            }
        }
    }

    private func finishCompilation(with list: WKContentRuleList?) {
        DispatchQueue.main.async {
            self.cachedRuleList = list
            self.isCompiling = false
            let callbacks = self.waiters
            self.waiters.removeAll()
            for cb in callbacks {
                cb(list)
            }
        }
    }

    static func isPurifierActive(
        forURL urlString: String?,
        globalEnabled: Bool,
        siteOverrides: [String: SitePolicyOverride]
    ) -> Bool {
        guard globalEnabled else { return false }
        let host = JBURLHelper.hostKey(urlString)
        if !host.isEmpty, let ov = siteOverrides[host], ov.domPurifierDisabled {
            return false
        }
        return true
    }

    static func isUserGestureInitiated(
        navigationAction: WKNavigationAction,
        lastNativeTouchTimestamp: TimeInterval
    ) -> Bool {
        if navigationAction.navigationType == .linkActivated || navigationAction.navigationType == .formSubmitted {
            return true
        }
        let elapsed = Date().timeIntervalSince1970 - lastNativeTouchTimestamp
        return elapsed >= -0.1 && elapsed <= 4.0
    }

    // Compact CSS-display-none rules complementing Loon network REJECT (0 domain bloat)
    private static let loonComplementRulesJSON: String = #"""
[
  {
    "trigger": { "url-filter": ".*" },
    "action": {
      "type": "css-display-none",
      "selector": "ins.adsbygoogle:empty, ins.adsbygoogle[data-ad-status='unfilled'], div[id^='div-gpt-ad'], iframe[id^='google_ads_iframe'], iframe[src*='pos.baidu.com'], iframe[src*='doubleclick.net'], iframe[src*='googlesyndication.com'], .ad-placeholder, .ad-slot:empty, .ad-banner:empty, .adsbox:empty, [class*='ad-container']:empty, .cpro-iframe-container, [id^='BAIDU_SSP__wrapper']"
    }
  }
]
"""#
}

final class SiteLiteModeEngine {
    static let shared = SiteLiteModeEngine()

    private let ruleIdentifier = "jb_site_lite_mode_v2"
    private(set) var cachedRuleList: WKContentRuleList?
    private var isCompiling = false
    private var waiters: [(WKContentRuleList?) -> Void] = []

    private init() {}

    func prepareRuleList(completion: @escaping (WKContentRuleList?) -> Void) {
        if let existing = cachedRuleList {
            completion(existing)
            return
        }
        waiters.append(completion)
        guard !isCompiling else { return }
        isCompiling = true

        guard let store = WKContentRuleListStore.default() else {
            finishCompilation(with: nil)
            return
        }

        let ident = ruleIdentifier
        store.lookUpContentRuleList(forIdentifier: ident) { [weak self] found, _ in
            if let found = found {
                JBLog("LITE", "WKContentRuleList ready (id=\(ident))")
                self?.finishCompilation(with: found)
                return
            }
            store.compileContentRuleList(
                forIdentifier: ident,
                encodedContentRuleList: SiteLiteModeEngine.liteModeRulesJSON
            ) { [weak self] compiled, err in
                if let err = err {
                    let nsErr = err as NSError
                    JBLog("LITE", "WKContentRuleList compile error: \(err) userInfo=\(nsErr.userInfo)")
                } else if compiled != nil {
                    JBLog("LITE", "WKContentRuleList ready (id=\(ident))")
                }
                self?.finishCompilation(with: compiled)
            }
        }
    }

    private func finishCompilation(with list: WKContentRuleList?) {
        DispatchQueue.main.async {
            self.cachedRuleList = list
            self.isCompiling = false
            let callbacks = self.waiters
            self.waiters.removeAll()
            for cb in callbacks {
                cb(list)
            }
        }
    }

    static func isLiteModeActive(
        forURL urlString: String?,
        siteOverrides: [String: SitePolicyOverride]
    ) -> Bool {
        let host = JBURLHelper.hostKey(urlString)
        guard !host.isEmpty else { return false }
        return siteOverrides[host]?.liteModeEnabled == true
    }

    static func makeLiteModeUserScript() -> WKUserScript {
        return WKUserScript(
            source: liteModeCSSJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
    }

    static func liveToggleJavaScript(enabled: Bool) -> String {
        if enabled {
            return liteModeCSSJavaScript
        }
        return #"""
(function() {
  var el = document.getElementById('jb-lite-mode-style');
  if (el && el.parentNode) {
    el.parentNode.removeChild(el);
  }
})();
"""#
    }

    private static let liteModeCSSRules: String =
        "*, *::before, *::after {"
        + " backdrop-filter: none !important;"
        + " -webkit-backdrop-filter: none !important;"
        + " box-shadow: none !important;"
        + " text-shadow: none !important;"
        + " animation-duration: 0.001ms !important;"
        + " animation-iteration-count: 1 !important;"
        + " transition-duration: 0.001ms !important;"
        + " scroll-behavior: auto !important;"
        + " }"

    private static let liteModeCSSJavaScript: String = """
(function() {
  var STYLE_ID = 'jb-lite-mode-style';
  var CSS = "\(liteModeCSSRules)";
  function inject() {
    var root = document.head || document.documentElement;
    if (!root) return false;
    var existing = document.getElementById(STYLE_ID);
    if (existing) {
      if (existing.textContent !== CSS) existing.textContent = CSS;
      return true;
    }
    var st = document.createElement('style');
    st.id = STYLE_ID;
    st.type = 'text/css';
    st.textContent = CSS;
    root.appendChild(st);
    return true;
  }
  if (!inject()) {
    document.addEventListener('DOMContentLoaded', inject, { once: true });
  }
})();
"""

    private static let liteModeRulesJSON: String = #"""
[
  {
    "trigger": {
      "url-filter": "^https?://[^/]*google-analytics\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*googletagmanager\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*doubleclick\\.net/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*hm\\.baidu\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*hotjar\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*clarity\\.ms/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*sentry\\.io/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*googlesyndication\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*connect\\.facebook\\.net/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*analytics\\.tiktok\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["script", "raw"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*fonts\\.googleapis\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["font", "style-sheet"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*fonts\\.gstatic\\.com/",
      "load-type": ["third-party"],
      "resource-type": ["font", "style-sheet"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^/]*use\\.typekit\\.net/",
      "load-type": ["third-party"],
      "resource-type": ["font", "style-sheet"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^?#]+\\.gif$",
      "resource-type": ["image"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": "^https?://[^?#]+\\.gif\\?",
      "resource-type": ["image"]
    },
    "action": { "type": "block" }
  },
  {
    "trigger": {
      "url-filter": ".*",
      "load-type": ["third-party"],
      "resource-type": ["media"]
    },
    "action": { "type": "block" }
  }
]
"""#
}
