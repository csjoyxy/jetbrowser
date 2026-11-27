import Foundation
import WebKit

enum UserscriptRunAt: String, Codable, CaseIterable {
    case documentStart = "document-start"
    case documentEnd = "document-end"
    case documentIdle = "document-idle"

    var displayName: String {
        switch self {
        case .documentStart: return "document-start"
        case .documentEnd: return "document-end"
        case .documentIdle: return "document-idle"
        }
    }
}

struct UserscriptMeta {
    var name: String
    var namespace: String
    var version: String
    var description: String
    var matches: [String]
    var includes: [String]
    var excludes: [String]
    var runAt: UserscriptRunAt
    var grants: [String]
    var updateURL: String
}

struct UserscriptItem: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var namespace: String
    var version: String
    var description: String
    var matches: [String]
    var includes: [String]
    var excludes: [String]
    var runAt: UserscriptRunAt
    var grants: [String]
    var updateURL: String
    var enabled: Bool
    var isBuiltIn: Bool
    var code: String
    var updatedAt: Date
}

struct UserscriptMenuCommand: Equatable {
    var scriptId: String
    var commandId: String
    var title: String
}

private struct PersistedUserscriptIndex: Codable {
    var seededDefaults: Bool = false
    var scripts: [UserscriptItem] = []
}

final class UserscriptManager: ObservableObject {
    static let shared = UserscriptManager()

    @Published private(set) var scripts: [UserscriptItem] = []
    private var seededDefaults: Bool = false
    private var kvStores: [String: [String: String]] = [:]
    private let kvLock = NSLock()

    private init() {
        loadFromDisk()
    }

    static var scriptsDir: String {
        let dir = (BrowserConfig.effectiveDir() as NSString).appendingPathComponent("userscripts")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    static var indexPath: String {
        (scriptsDir as NSString).appendingPathComponent("index.json")
    }

    static var kvDir: String {
        let dir = (scriptsDir as NSString).appendingPathComponent("kv")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    // MARK: - Metadata Parser & Pattern Matching

    static func parseMetadata(from code: String, fallbackName: String = "未命名脚本") -> UserscriptMeta {
        var name = fallbackName
        var ns = "jetbrowser.local"
        var version = "1.0"
        var desc = ""
        var matches: [String] = []
        var includes: [String] = []
        var excludes: [String] = []
        var runAt: UserscriptRunAt = .documentEnd
        var grants: [String] = []
        var updateURL = ""

        var inHeader = false
        for rawLine in code.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.contains("==UserScript==") {
                inHeader = true
                continue
            }
            if line.contains("==/UserScript==") {
                break
            }
            guard inHeader else { continue }
            guard let atRange = line.range(of: "@") else { continue }
            let tail = String(line[atRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            let parts = tail.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard let keySub = parts.first else { continue }
            let key = keySub.lowercased()
            let val = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            switch key {
            case "name": if !val.isEmpty { name = val }
            case "namespace": if !val.isEmpty { ns = val }
            case "version": if !val.isEmpty { version = val }
            case "description": desc = val
            case "match": if !val.isEmpty { matches.append(val) }
            case "include": if !val.isEmpty { includes.append(val) }
            case "exclude": if !val.isEmpty { excludes.append(val) }
            case "run-at":
                if val == "document-start" { runAt = .documentStart }
                else if val == "document-idle" { runAt = .documentIdle }
                else { runAt = .documentEnd }
            case "grant": if !val.isEmpty { grants.append(val) }
            case "updateurl", "downloadurl":
                if updateURL.isEmpty && !val.isEmpty { updateURL = val }
            default: break
            }
        }

        return UserscriptMeta(
            name: name,
            namespace: ns,
            version: version,
            description: desc,
            matches: matches,
            includes: includes,
            excludes: excludes,
            runAt: runAt,
            grants: grants,
            updateURL: updateURL
        )
    }

    static func matchesURL(_ urlString: String, script: UserscriptItem) -> Bool {
        guard script.enabled, !urlString.isEmpty else { return false }
        for ex in script.excludes {
            if patternMatches(ex, urlString: urlString) { return false }
        }
        let positives = script.matches + script.includes
        if positives.isEmpty { return true }
        return positives.contains { patternMatches($0, urlString: urlString) }
    }

    static func patternMatches(_ pattern: String, urlString: String) -> Bool {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return false }
        if p == "*" || p == "<all_urls>" || p == "*://*/*" { return true }

        if p.hasPrefix("/") && p.hasSuffix("/") && p.count >= 2 {
            let inner = String(p.dropFirst().dropLast())
            if let re = try? NSRegularExpression(pattern: inner, options: []) {
                let ns = urlString as NSString
                return re.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)) != nil
            }
        }

        // Convert Chrome @match / @include wildcard expression into regex
        var regexPattern = "^"
        var i = p.startIndex
        if p.hasPrefix("*://") {
            regexPattern += "https?://"
            i = p.index(p.startIndex, offsetBy: 4)
        }
        let remainder = String(p[i...])
        if remainder.hasPrefix("*.") {
            // Match optional subdomain in host part e.g. *.example.com
            regexPattern += "(?:[^/]+\\.)?"
            let afterSub = remainder.dropFirst(2)
            regexPattern += globToRegex(String(afterSub))
        } else {
            regexPattern += globToRegex(remainder)
        }
        regexPattern += "$"

        guard let re = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) else {
            return false
        }
        let ns = urlString as NSString
        return re.firstMatch(in: urlString, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func globToRegex(_ str: String) -> String {
        var out = ""
        for ch in str {
            switch ch {
            case "*": out += ".*"
            case "?": out += "."
            case ".", "+", "(", ")", "[", "]", "{", "}", "^", "$", "|", "\\":
                out += "\\" + String(ch)
            default:
                out += String(ch)
            }
        }
        return out
    }

    // MARK: - Persistence & CRUD

    private func loadFromDisk() {
        let path = UserscriptManager.indexPath
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let idx = try? JSONDecoder().decode(PersistedUserscriptIndex.self, from: data) {
            self.seededDefaults = idx.seededDefaults
            self.scripts = idx.scripts
        }
        if !seededDefaults {
            seedBuiltInScripts()
            seededDefaults = true
            saveToDisk()
        }
    }

    private func saveToDisk() {
        let idx = PersistedUserscriptIndex(seededDefaults: seededDefaults, scripts: scripts)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        guard let data = try? enc.encode(idx) else { return }
        try? data.write(to: URL(fileURLWithPath: UserscriptManager.indexPath), options: [.atomic])
    }

    private func seedBuiltInScripts() {
        let unlockCopy = #"""
// ==UserScript==
// @name         解除网页禁止复制与选中
// @namespace    jetbrowser.builtin
// @version      1.0.0
// @description  解除禁止文本选中、复制与右键菜单拦截
// @match        *://*/*
// @run-at       document-end
// @grant        GM_addStyle
// ==/UserScript==
GM_addStyle('* { -webkit-user-select: text !important; user-select: text !important; -webkit-touch-callout: default !important; }');
['copy','cut','selectstart','contextmenu'].forEach(function(ev){
  document.addEventListener(ev, function(e){ e.stopPropagation(); }, true);
});
"""#

        let expandMobile = #"""
// ==UserScript==
// @name         移动端免跳 App 展开全文
// @namespace    jetbrowser.builtin
// @version      1.0.0
// @description  自动展开常见移动端新闻/博客/问答折叠正文并移除遮罩
// @match        *://*/*
// @run-at       document-idle
// @grant        GM_addStyle
// ==/UserScript==
GM_addStyle('.OpenInAppButton,.open-in-app,.openApp,.callapp-btn,.app-open-bar,.download-app-banner,.read-more-mask{display:none!important;}');
try {
  var selectors = ['.RichContent-inner','.article-content','.post-content','#article_content','.markdown-body'];
  selectors.forEach(function(sel){
    document.querySelectorAll(sel).forEach(function(el){
      el.style.maxHeight = 'none';
      el.style.height = 'auto';
      el.style.overflow = 'visible';
    });
  });
} catch(_) {}
"""#

        let forceZoom = #"""
// ==UserScript==
// @name         强制允许双指缩放
// @namespace    jetbrowser.builtin
// @version      1.0.0
// @description  移除禁用页面双指缩放的 viewport 限制
// @match        *://*/*
// @run-at       document-end
// @grant        none
// ==/UserScript==
(function(){
  function unlock(){
    var metas = document.querySelectorAll('meta[name="viewport"]');
    if(!metas.length){ return; }
    metas.forEach(function(m){
      var c = m.getAttribute('content') || '';
      var next = c.replace(/user-scalable\s*=\s*(no|0)/ig,'user-scalable=yes')
                  .replace(/maximum-scale\s*=\s*[\d.]+/ig,'maximum-scale=5.0');
      if(next !== c){ m.setAttribute('content', next); }
    });
  }
  unlock();
  if(document.head){
    new MutationObserver(unlock).observe(document.head,{childList:true,subtree:true,attributes:true});
  }
})();
"""#

        let now = Date()
        for code in [unlockCopy, expandMobile, forceZoom] {
            let meta = UserscriptManager.parseMetadata(from: code)
            scripts.append(UserscriptItem(
                id: UUID().uuidString,
                name: meta.name,
                namespace: meta.namespace,
                version: meta.version,
                description: meta.description,
                matches: meta.matches,
                includes: meta.includes,
                excludes: meta.excludes,
                runAt: meta.runAt,
                grants: meta.grants,
                updateURL: meta.updateURL,
                enabled: true,
                isBuiltIn: true,
                code: code,
                updatedAt: now
            ))
        }
    }

    @discardableResult
    func upsertScript(code: String, existingId: String? = nil, sourceURL: String? = nil) -> UserscriptItem {
        let meta = UserscriptManager.parseMetadata(from: code)
        let now = Date()
        let finalUpdateURL = meta.updateURL.isEmpty ? (sourceURL ?? "") : meta.updateURL

        if let eid = existingId, let idx = scripts.firstIndex(where: { $0.id == eid }) {
            scripts[idx].name = meta.name
            scripts[idx].namespace = meta.namespace
            scripts[idx].version = meta.version
            scripts[idx].description = meta.description
            scripts[idx].matches = meta.matches
            scripts[idx].includes = meta.includes
            scripts[idx].excludes = meta.excludes
            scripts[idx].runAt = meta.runAt
            scripts[idx].grants = meta.grants
            scripts[idx].updateURL = finalUpdateURL
            scripts[idx].code = code
            scripts[idx].updatedAt = now
            saveToDisk()
            return scripts[idx]
        }

        if let idx = scripts.firstIndex(where: { $0.name == meta.name && $0.namespace == meta.namespace }) {
            scripts[idx].version = meta.version
            scripts[idx].description = meta.description
            scripts[idx].matches = meta.matches
            scripts[idx].includes = meta.includes
            scripts[idx].excludes = meta.excludes
            scripts[idx].runAt = meta.runAt
            scripts[idx].grants = meta.grants
            if !finalUpdateURL.isEmpty { scripts[idx].updateURL = finalUpdateURL }
            scripts[idx].code = code
            scripts[idx].enabled = true
            scripts[idx].updatedAt = now
            saveToDisk()
            return scripts[idx]
        }

        let created = UserscriptItem(
            id: UUID().uuidString,
            name: meta.name,
            namespace: meta.namespace,
            version: meta.version,
            description: meta.description,
            matches: meta.matches,
            includes: meta.includes,
            excludes: meta.excludes,
            runAt: meta.runAt,
            grants: meta.grants,
            updateURL: finalUpdateURL,
            enabled: true,
            isBuiltIn: false,
            code: code,
            updatedAt: now
        )
        scripts.append(created)
        saveToDisk()
        return created
    }

    func toggleEnabled(id: String) {
        guard let idx = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[idx].enabled.toggle()
        saveToDisk()
    }

    func deleteScript(id: String) {
        scripts.removeAll { $0.id == id }
        try? FileManager.default.removeItem(atPath: kvFilePath(for: id))
        kvLock.lock()
        kvStores.removeValue(forKey: id)
        kvLock.unlock()
        saveToDisk()
    }

    func installFromURL(_ urlString: String, completion: @escaping (Result<UserscriptItem, Error>) -> Void) {
        let clean = JBURLHelper.normalize(urlString)
        guard let url = URL(string: clean) else {
            completion(.failure(NSError(domain: "JetBrowser.Userscript", code: -1, userInfo: [NSLocalizedDescriptionKey: "脚本地址无效"])))
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            if let err = err {
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            guard let data = data, let code = String(data: data, encoding: .utf8), !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "JetBrowser.Userscript", code: -2, userInfo: [NSLocalizedDescriptionKey: "脚本内容为空或编码不支持"])))
                }
                return
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                let item = self.upsertScript(code: code, sourceURL: clean)
                JBLog("USERSCRIPT", "Installed/updated script name=\(item.name) v\(item.version)")
                completion(.success(item))
            }
        }.resume()
    }

    // MARK: - GM Storage

    private func kvFilePath(for scriptId: String) -> String {
        let safe = scriptId.replacingOccurrences(of: "/", with: "_")
        return (UserscriptManager.kvDir as NSString).appendingPathComponent("\(safe).json")
    }

    func loadKV(for scriptId: String) -> [String: String] {
        kvLock.lock()
        defer { kvLock.unlock() }
        if let cached = kvStores[scriptId] { return cached }
        let path = kvFilePath(for: scriptId)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            kvStores[scriptId] = dict
            return dict
        }
        return [:]
    }

    func setKV(scriptId: String, key: String, encodedValue: String) {
        kvLock.lock()
        var dict = kvStores[scriptId] ?? (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: kvFilePath(for: scriptId))))) ?? [:]
        dict[key] = encodedValue
        kvStores[scriptId] = dict
        kvLock.unlock()
        if let data = try? JSONEncoder().encode(dict) {
            try? data.write(to: URL(fileURLWithPath: kvFilePath(for: scriptId)), options: [.atomic])
        }
    }

    func deleteKV(scriptId: String, key: String) {
        kvLock.lock()
        var dict = kvStores[scriptId] ?? [:]
        dict.removeValue(forKey: key)
        kvStores[scriptId] = dict
        kvLock.unlock()
        if let data = try? JSONEncoder().encode(dict) {
            try? data.write(to: URL(fileURLWithPath: kvFilePath(for: scriptId)), options: [.atomic])
        }
    }

    // MARK: - Runtime Injection & Native XHR Bridge

    static func gmBootstrapJS() -> String {
        return #"""
        (function(){
        'use strict';
        if(window.__jbGMBootstrapped)return;
        window.__jbGMBootstrapped=true;
        var postGM=function(payload){
          try{
            if(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.jbGM){
              window.webkit.messageHandlers.jbGM.postMessage(payload);
            }
          }catch(_){}
        };
        var xhrCallbacks={};
        var menuCallbacks={};
        var xhrSeq=1;
        window.__jbGMInvokeMenu=function(cmdId){
          var fn=menuCallbacks[cmdId];
          if(typeof fn==='function'){try{fn();}catch(_){}}
        };
        window.__jbGMResolveXHR=function(reqId,kind,res){
          var cb=xhrCallbacks[reqId];
          if(!cb)return;
          delete xhrCallbacks[reqId];
          var fn=cb[kind];
          if(typeof fn==='function'){try{fn(res);}catch(_){}}
        };
        window.__jbCreateGMContext=function(scriptId,scriptName,scriptVer,initialStore){
          var store=Object.assign({},initialStore||{});
          var GM_addStyle=function(css){
            var s=document.createElement('style');
            s.textContent=String(css||'');
            (document.head||document.documentElement).appendChild(s);
            return s;
          };
          var GM_getValue=function(key,defVal){
            var k=String(key);
            if(Object.prototype.hasOwnProperty.call(store,k)){
              try{return JSON.parse(store[k]);}catch(_){return store[k];}
            }
            return defVal;
          };
          var GM_setValue=function(key,val){
            var k=String(key);
            var encoded=JSON.stringify(val===undefined?null:val);
            store[k]=encoded;
            postGM({op:'setValue',scriptId:scriptId,key:k,val:encoded});
          };
          var GM_deleteValue=function(key){
            var k=String(key);
            delete store[k];
            postGM({op:'deleteValue',scriptId:scriptId,key:k});
          };
          var GM_listValues=function(){
            return Object.keys(store);
          };
          var GM_registerMenuCommand=function(caption,fn){
            var cmdId=scriptId+':'+Date.now()+':'+Math.random().toString(36).slice(2,7);
            menuCallbacks[cmdId]=fn;
            postGM({op:'registerMenu',scriptId:scriptId,cmdId:cmdId,title:String(caption||scriptName)});
            return cmdId;
          };
          var GM_xmlhttpRequest=function(details){
            var d=details||{};
            var reqId='xhr_'+(xhrSeq++);
            xhrCallbacks[reqId]={onload:d.onload,onerror:d.onerror,ontimeout:d.ontimeout};
            postGM({
              op:'xhr',
              reqId:reqId,
              url:String(d.url||''),
              method:String(d.method||'GET').toUpperCase(),
              headers:d.headers||{},
              data:(d.data!==undefined&&d.data!==null)?String(d.data):'',
              timeout:Number(d.timeout||20000)
            });
            return{abort:function(){delete xhrCallbacks[reqId];}};
          };
          var GM_info={script:{name:scriptName,version:scriptVer},scriptHandler:'JetBrowser',version:'0.1.0'};
          var GM={
            info:GM_info,
            addStyle:function(c){return Promise.resolve(GM_addStyle(c));},
            getValue:function(k,d){return Promise.resolve(GM_getValue(k,d));},
            setValue:function(k,v){GM_setValue(k,v);return Promise.resolve();},
            deleteValue:function(k){GM_deleteValue(k);return Promise.resolve();},
            listValues:function(){return Promise.resolve(GM_listValues());},
            xmlHttpRequest:GM_xmlhttpRequest
          };
          return{
            GM_addStyle:GM_addStyle,
            GM_getValue:GM_getValue,
            GM_setValue:GM_setValue,
            GM_deleteValue:GM_deleteValue,
            GM_listValues:GM_listValues,
            GM_registerMenuCommand:GM_registerMenuCommand,
            GM_xmlhttpRequest:GM_xmlhttpRequest,
            GM_info:GM_info,
            GM:GM
          };
        };
        window.__jbURLMatchesScript=function(url,matches,includes,excludes){
          var matchOne=function(p){
            p=String(p||'').trim();
            if(!p)return false;
            if(p==='*'||p==='<all_urls>'||p==='*://*/*')return true;
            if(p.charAt(0)==='/'&&p.charAt(p.length-1)==='/'&&p.length>=2){
              try{return new RegExp(p.slice(1,-1)).test(url);}catch(_){return false;}
            }
            var rx='^';
            var rest=p;
            if(p.indexOf('*://')===0){rx+='https?://';rest=p.slice(4);}
            if(rest.indexOf('*.')===0){rx+='(?:[^/]+\\.)?';rest=rest.slice(2);}
            rx+=rest.replace(/[.+()[\]{}^$|\\]/g,'\\$&').replace(/\*/g,'.*').replace(/\?/g,'.')+'$';
            try{return new RegExp(rx,'i').test(url);}catch(_){return false;}
          };
          var i;
          for(i=0;i<(excludes||[]).length;i++){if(matchOne(excludes[i]))return false;}
          var pos=(matches||[]).concat(includes||[]);
          if(!pos.length)return true;
          for(i=0;i<pos.length;i++){if(matchOne(pos[i]))return true;}
          return false;
        };
        })();
        """#
    }

    func buildDocumentUserScripts() -> [WKUserScript] {
        var out: [WKUserScript] = [
            WKUserScript(
                source: UserscriptManager.gmBootstrapJS(),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: .page
            )
        ]

        for s in scripts where s.enabled && (s.runAt == .documentStart || s.runAt == .documentEnd) {
            let store = loadKV(for: s.id)
            let storeData = (try? JSONEncoder().encode(store)) ?? Data("{}".utf8)
            let storeJSON = String(data: storeData, encoding: .utf8) ?? "{}"
            let matchesJSON = String(data: (try? JSONEncoder().encode(s.matches)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
            let includesJSON = String(data: (try? JSONEncoder().encode(s.includes)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
            let excludesJSON = String(data: (try? JSONEncoder().encode(s.excludes)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"

            let idLit = jsStringLiteral(s.id)
            let nameLit = jsStringLiteral(s.name)
            let verLit = jsStringLiteral(s.version)
            let wrapped = """
            (function(){
            'use strict';
            if(typeof window.__jbURLMatchesScript!=='function'||typeof window.__jbCreateGMContext!=='function')return;
            if(!window.__jbURLMatchesScript(location.href,\(matchesJSON),\(includesJSON),\(excludesJSON)))return;
            var __ctx=window.__jbCreateGMContext(\(idLit),\(nameLit),\(verLit),\(storeJSON));
            var GM_addStyle=__ctx.GM_addStyle,GM_getValue=__ctx.GM_getValue,GM_setValue=__ctx.GM_setValue,GM_deleteValue=__ctx.GM_deleteValue,GM_listValues=__ctx.GM_listValues,GM_registerMenuCommand=__ctx.GM_registerMenuCommand,GM_xmlhttpRequest=__ctx.GM_xmlhttpRequest,GM_info=__ctx.GM_info,GM=__ctx.GM,unsafeWindow=window;
            try{
            \(s.code)
            }catch(err){try{console.error('[JetBrowser Userscript:'+ \(nameLit) +']',err);}catch(_){}}
            })();
            """
            out.append(WKUserScript(
                source: wrapped,
                injectionTime: s.runAt == .documentStart ? .atDocumentStart : .atDocumentEnd,
                forMainFrameOnly: true,
                in: .page
            ))
        }
        return out
    }

    func buildInjectionScript(for urlString: String, runAt: UserscriptRunAt) -> String? {
        let matched = scripts.filter { $0.runAt == runAt && UserscriptManager.matchesURL(urlString, script: $0) }
        guard !matched.isEmpty else { return nil }

        var blocks: [String] = []
        for s in matched {
            let store = loadKV(for: s.id)
            let storeData = (try? JSONEncoder().encode(store)) ?? Data("{}".utf8)
            let storeJSON = String(data: storeData, encoding: .utf8) ?? "{}"
            let idLit = jsStringLiteral(s.id)
            let nameLit = jsStringLiteral(s.name)
            let verLit = jsStringLiteral(s.version)
            let wrapped = """
            (function(){
            'use strict';
            if(typeof window.__jbCreateGMContext!=='function')return;
            var __ctx=window.__jbCreateGMContext(\(idLit),\(nameLit),\(verLit),\(storeJSON));
            var GM_addStyle=__ctx.GM_addStyle,GM_getValue=__ctx.GM_getValue,GM_setValue=__ctx.GM_setValue,GM_deleteValue=__ctx.GM_deleteValue,GM_listValues=__ctx.GM_listValues,GM_registerMenuCommand=__ctx.GM_registerMenuCommand,GM_xmlhttpRequest=__ctx.GM_xmlhttpRequest,GM_info=__ctx.GM_info,GM=__ctx.GM,unsafeWindow=window;
            try{
            \(s.code)
            }catch(err){try{console.error('[JetBrowser Userscript:'+ \(nameLit) +']',err);}catch(_){}}
            })();
            """
            blocks.append(wrapped)
        }
        return blocks.joined(separator: "\n")
    }

    func performGMXHR(body: [String: Any], webView: WKWebView) {
        guard let reqId = body["reqId"] as? String,
              let urlStr = body["url"] as? String,
              let url = URL(string: urlStr) else { return }
        let method = (body["method"] as? String) ?? "GET"
        let timeoutMs = (body["timeout"] as? NSNumber)?.doubleValue ?? 20000.0
        let rawHeaders = body["headers"] as? [String: Any] ?? [:]
        let postDataStr = (body["data"] as? String) ?? ""

        var req = URLRequest(url: url, timeoutInterval: max(3.0, timeoutMs / 1000.0))
        req.httpMethod = method
        for (k, v) in rawHeaders {
            if let sv = v as? String {
                req.setValue(sv, forHTTPHeaderField: k)
            }
        }
        if !postDataStr.isEmpty && method != "GET" && method != "HEAD" {
            req.httpBody = postDataStr.data(using: .utf8)
        }

        URLSession.shared.dataTask(with: req) { [weak self, weak webView] data, resp, err in
            guard let self = self, let webView = webView else { return }
            let kind: String
            var payloadObj: [String: Any] = [:]
            if let err = err {
                let nsErr = err as NSError
                kind = (nsErr.code == NSURLErrorTimedOut) ? "ontimeout" : "onerror"
                payloadObj = ["status": 0, "statusText": err.localizedDescription, "responseText": ""]
            } else {
                let http = resp as? HTTPURLResponse
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                var hdrLines: [String] = []
                if let fields = http?.allHeaderFields {
                    for (k, v) in fields {
                        hdrLines.append("\(k): \(v)")
                    }
                }
                kind = "onload"
                payloadObj = [
                    "status": http?.statusCode ?? 200,
                    "statusText": HTTPURLResponse.localizedString(forStatusCode: http?.statusCode ?? 200),
                    "responseText": text,
                    "responseHeaders": hdrLines.joined(separator: "\r\n"),
                    "finalUrl": http?.url?.absoluteString ?? urlStr
                ]
            }
            let jsonText: String
            if let jd = try? JSONSerialization.data(withJSONObject: payloadObj),
               let s = String(data: jd, encoding: .utf8) {
                jsonText = s
            } else {
                jsonText = "{}"
            }
            let js = "if(window.__jbGMResolveXHR)window.__jbGMResolveXHR(\(self.jsStringLiteral(reqId)),\(self.jsStringLiteral(kind)),\(jsonText));"
            DispatchQueue.main.async {
                webView.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
            }
        }.resume()
    }

    private func jsStringLiteral(_ str: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [str]),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2 {
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }
}
