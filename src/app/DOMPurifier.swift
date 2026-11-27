import Foundation
import WebKit

final class DOMPurifier {
    static let shared = DOMPurifier()

    private let ruleIdentifier = "com.lili.jetbrowser.loon.complement.v1"
    private(set) var cachedRuleList: WKContentRuleList?

    private init() {}

    /// Pure CSS display-none rules complementary to Loon network ad-blocking (0 CPU/RAM cost,
    /// collapses residual empty ad placeholders after Loon REJECTs ad requests).
    static let loonComplementRulesJSON: String = #"""
    [
      {
        "trigger": { "url-filter": ".*" },
        "action": {
          "type": "css-display-none",
          "selector": "ins.adsbygoogle, [id^='div-gpt-ad-'], [id^='google_ads_iframe'], [data-ad-slot], [data-google-query-id], .adsbygoogle, .ad-placeholder, .ad-slot-wrapper, .gpt-ad, iframe[src*='doubleclick.net'], iframe[src*='googlesyndication.com'], iframe[src*='pos.baidu.com'], iframe[id^='aswift_']"
        }
      }
    ]
    """#

    func prepareRuleList(completion: ((WKContentRuleList?) -> Void)? = nil) {
        if let cached = cachedRuleList {
            completion?(cached)
            return
        }
        let store = WKContentRuleListStore.default()
        store.lookUpContentRuleList(forIdentifier: ruleIdentifier) { [weak self] existing, _ in
            if let existing = existing {
                self?.cachedRuleList = existing
                DispatchQueue.main.async { completion?(existing) }
                return
            }
            store.compileContentRuleList(
                forIdentifier: self?.ruleIdentifier ?? "com.lili.jetbrowser.loon.complement.v1",
                encodedContentRuleList: DOMPurifier.loonComplementRulesJSON
            ) { compiled, err in
                if let err = err {
                    JBLog("PURIFY", "Failed to compile WKContentRuleList: \(err.localizedDescription)")
                } else {
                    self?.cachedRuleList = compiled
                    JBLog("PURIFY", "Compiled zero-overhead Loon-complement WKContentRuleList")
                }
                DispatchQueue.main.async { completion?(compiled) }
            }
        }
    }

    static func popupBlockerScript() -> WKUserScript {
        let js = #"""
        (function(){
        'use strict';
        if(window.__jbPopupGuardInstalled)return;
        window.__jbPopupGuardInstalled=true;
        window.__jbLastUserGestureAt=0;
        var mark=function(){window.__jbLastUserGestureAt=Date.now();};
        ['touchstart','touchend','pointerdown','mousedown','click','keydown'].forEach(function(ev){
          window.addEventListener(ev,mark,{capture:true,passive:true});
        });
        var origOpen=window.open;
        if(typeof origOpen==='function'){
          window.open=function(url,target,features){
            var now=Date.now();
            var hasGesture=(now-window.__jbLastUserGestureAt)<=1400;
            if(!hasGesture&&window.__jbBlockUnrequestedPopups!==false){
              try{
                if(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.jbDiag){
                  window.webkit.messageHandlers.jbDiag.postMessage({k:'popup_blocked',m:String(url||'')});
                }
              }catch(_){}
              return null;
            }
            return origOpen.apply(this,arguments);
          };
        }
        })();
        """#
        return WKUserScript(
            source: js,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }
}
