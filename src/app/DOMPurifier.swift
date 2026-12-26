import Foundation
import WebKit

final class DOMPurifier {
    static let shared = DOMPurifier()

    private let ruleIdentifier = "com.lili.jetbrowser.loon.complement.v1"
    private(set) var cachedRuleList: WKContentRuleList?
    private(set) var ruleListRevision: UInt64 = 0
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
            if list != nil {
                var nextRev = self.ruleListRevision &+ 1
                if nextRev == 0 { nextRev = 1 }
                self.ruleListRevision = nextRev
            } else {
                self.ruleListRevision = 0
            }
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
