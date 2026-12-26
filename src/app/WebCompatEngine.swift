import Foundation
import WebKit

// JB_STEP3B_GATE_CORE_START
struct JBWebCompatInjectionSignature: Equatable {
    let diagnosticEnabled: Bool
    let effectiveWebCompatEnabled: Bool
    let userscriptsGlobalEnabled: Bool
    let userscriptsScriptsRevision: UInt64
    let userscriptsKVRevision: UInt64
    let effectiveDomPurifierActive: Bool
    let domPurifierRuleListRevision: UInt64
}

enum JBWebCompatInjectionDedupDecision: Equatable {
    case skip
    case apply(reason: String)
}

enum JBWebCompatInjectionGate {
    static func evaluate(
        previous: JBWebCompatInjectionSignature?,
        next: JBWebCompatInjectionSignature,
        hasExistingUserScripts: Bool
    ) -> JBWebCompatInjectionDedupDecision {
        guard let prev = previous else {
            return .apply(reason: "cold_ucc")
        }
        if !hasExistingUserScripts {
            return .apply(reason: "empty_ucc")
        }
        if prev == next {
            return .skip
        }
        var diffs: [String] = []
        if prev.diagnosticEnabled != next.diagnosticEnabled { diffs.append("diag") }
        if prev.effectiveWebCompatEnabled != next.effectiveWebCompatEnabled { diffs.append("compat") }
        if prev.userscriptsGlobalEnabled != next.userscriptsGlobalEnabled { diffs.append("us_en") }
        if prev.userscriptsScriptsRevision != next.userscriptsScriptsRevision { diffs.append("us_rev") }
        if prev.userscriptsKVRevision != next.userscriptsKVRevision { diffs.append("us_kv") }
        if prev.effectiveDomPurifierActive != next.effectiveDomPurifierActive { diffs.append("purifier") }
        if prev.domPurifierRuleListRevision != next.domPurifierRuleListRevision { diffs.append("rule_rev") }
        return .apply(reason: diffs.isEmpty ? "changed" : diffs.joined(separator: "+"))
    }
}

struct JBCSSFetchCacheKey: Hashable {
    let partitionKey: String
    let urlString: String
    let userAgent: String
}

enum JBCSSFetchStoreDecision: Equatable {
    case allow(ttlSec: TimeInterval)
    case deny(reason: String)
}

struct JBCSSFetchCacheStats: Equatable {
    let hits: Int
    let misses: Int
    let stores: Int
    let evictions: Int
    let expirations: Int
    let clears: Int
    let entryCount: Int
    let totalBytes: Int
}

enum JBCSSFetchCachePolicy {
    static let defaultTTLSec: TimeInterval = 180.0
    static let maxEntries: Int = 64
    static let maxTotalBytes: Int = 4 * 1024 * 1024
    static let maxEntryBytes: Int = 512 * 1024

    static func canonicalURLString(_ url: URL) -> String {
        if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            comps.fragment = nil
            if let s = comps.string {
                return s
            }
        }
        let raw = url.absoluteString
        if let hashIdx = raw.firstIndex(of: "#") {
            return String(raw[..<hashIdx])
        }
        return raw
    }

    static func canLookup(
        isIncognito: Bool,
        pageIsPrivate: Bool,
        targetIsPrivate: Bool,
        scheme: String
    ) -> Bool {
        if isIncognito || pageIsPrivate || targetIsPrivate {
            return false
        }
        let lowerScheme = scheme.lowercased()
        return lowerScheme == "http" || lowerScheme == "https"
    }

    static func evaluateStorePolicy(
        isIncognito: Bool,
        pageIsPrivate: Bool,
        targetIsPrivate: Bool,
        finalHostIsPrivate: Bool,
        statusCode: Int,
        cacheControl: String?,
        pragma: String?,
        vary: String?,
        byteCount: Int
    ) -> JBCSSFetchStoreDecision {
        if isIncognito {
            return .deny(reason: "incognito")
        }
        if pageIsPrivate {
            return .deny(reason: "page_private")
        }
        if targetIsPrivate {
            return .deny(reason: "target_private")
        }
        if finalHostIsPrivate {
            return .deny(reason: "final_private")
        }
        guard statusCode == 200 else {
            return .deny(reason: "status_\(statusCode)")
        }
        guard byteCount > 0 && byteCount <= maxEntryBytes else {
            return .deny(reason: "size_limit")
        }

        var effectiveTTL = defaultTTLSec
        if let cc = cacheControl, !cc.isEmpty {
            var hasNoStore = false
            var hasNoCache = false
            var hasPrivate = false
            var hasInvalidOrZeroMaxAge = false

            for rawToken in splitCacheControlDirectives(cc) {
                let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }

                let name: String
                let rawValue: String?
                if let eqIdx = trimmed.firstIndex(of: "=") {
                    name = trimmed[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    var v = trimmed[trimmed.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    if v.count >= 2 && v.hasPrefix("\"") && v.hasSuffix("\"") {
                        v = String(v.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    rawValue = v
                } else {
                    name = trimmed.lowercased()
                    rawValue = nil
                }

                switch name {
                case "no-store":
                    hasNoStore = true
                case "no-cache":
                    hasNoCache = true
                case "private":
                    hasPrivate = true
                case "max-age", "s-maxage":
                    guard let v = rawValue, !v.isEmpty, v.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
                        hasInvalidOrZeroMaxAge = true
                        continue
                    }
                    if let seconds = Int(v) {
                        if seconds <= 0 {
                            hasInvalidOrZeroMaxAge = true
                        } else {
                            effectiveTTL = min(effectiveTTL, TimeInterval(seconds))
                        }
                    } else if v.allSatisfy({ $0 == "0" }) {
                        hasInvalidOrZeroMaxAge = true
                    }
                default:
                    break
                }
            }

            if hasNoStore {
                return .deny(reason: "no_store")
            }
            if hasNoCache {
                return .deny(reason: "no_cache")
            }
            if hasPrivate {
                return .deny(reason: "private_cc")
            }
            if hasInvalidOrZeroMaxAge {
                return .deny(reason: "max_age_zero")
            }
        }

        if let pragma = pragma, !pragma.isEmpty {
            for rawToken in pragma.split(separator: ",") {
                let tok = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if tok == "no-cache" || tok.hasPrefix("no-cache=") {
                    return .deny(reason: "pragma_no_cache")
                }
            }
        }

        if let vary = vary, !vary.isEmpty {
            for rawToken in vary.split(separator: ",") {
                if rawToken.trimmingCharacters(in: .whitespacesAndNewlines) == "*" {
                    return .deny(reason: "vary_star")
                }
            }
        }

        return .allow(ttlSec: effectiveTTL)
    }

    private static func splitCacheControlDirectives(_ header: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false
        for ch in header {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" && inQuotes {
                current.append(ch)
                escaped = true
            } else if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch == "," && !inQuotes {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}

final class JBCSSFetchCache {
    private struct Entry {
        let cssText: String
        let byteCount: Int
        let storedAtUptime: TimeInterval
        let expiresAtUptime: TimeInterval
        var accessSeq: UInt64
    }

    private let lock = NSLock()
    private let maxEntries: Int
    private let maxTotalBytes: Int
    private let maxEntryBytes: Int

    private var entries: [JBCSSFetchCacheKey: Entry] = [:]
    private var totalBytes: Int = 0
    private var accessCounter: UInt64 = 0

    private var hits: Int = 0
    private var misses: Int = 0
    private var stores: Int = 0
    private var evictions: Int = 0
    private var expirations: Int = 0
    private var clears: Int = 0

    init(
        maxEntries: Int = JBCSSFetchCachePolicy.maxEntries,
        maxTotalBytes: Int = JBCSSFetchCachePolicy.maxTotalBytes,
        maxEntryBytes: Int = JBCSSFetchCachePolicy.maxEntryBytes
    ) {
        self.maxEntries = max(0, maxEntries)
        self.maxTotalBytes = max(0, maxTotalBytes)
        self.maxEntryBytes = max(0, maxEntryBytes)
    }

    func lookup(key: JBCSSFetchCacheKey, nowUptime: TimeInterval) -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard var entry = entries[key] else {
            misses += 1
            return nil
        }

        if nowUptime < entry.storedAtUptime || nowUptime >= entry.expiresAtUptime {
            entries.removeValue(forKey: key)
            totalBytes -= entry.byteCount
            if totalBytes < 0 { totalBytes = 0 }
            expirations += 1
            misses += 1
            return nil
        }

        accessCounter &+= 1
        entry.accessSeq = accessCounter
        entries[key] = entry
        hits += 1
        return entry.cssText
    }

    func store(key: JBCSSFetchCacheKey, cssText: String, ttlSec: TimeInterval, nowUptime: TimeInterval) {
        let byteCount = cssText.utf8.count
        guard ttlSec > 0,
              byteCount > 0,
              byteCount <= maxEntryBytes,
              byteCount <= maxTotalBytes,
              maxEntries > 0 else {
            return
        }

        lock.lock()
        defer { lock.unlock() }

        if let existing = entries.removeValue(forKey: key) {
            totalBytes -= existing.byteCount
            if totalBytes < 0 { totalBytes = 0 }
        }

        accessCounter &+= 1
        entries[key] = Entry(
            cssText: cssText,
            byteCount: byteCount,
            storedAtUptime: nowUptime,
            expiresAtUptime: nowUptime + ttlSec,
            accessSeq: accessCounter
        )
        totalBytes += byteCount
        stores += 1

        while entries.count > maxEntries || totalBytes > maxTotalBytes {
            guard let victim = entries.min(by: { $0.value.accessSeq < $1.value.accessSeq }) else {
                break
            }
            entries.removeValue(forKey: victim.key)
            totalBytes -= victim.value.byteCount
            if totalBytes < 0 { totalBytes = 0 }
            evictions += 1
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        if !entries.isEmpty {
            entries.removeAll()
            totalBytes = 0
        }
        clears += 1
    }

    func clearPartition(_ partitionKey: String) {
        lock.lock()
        defer { lock.unlock() }
        let keysToRemove = entries.keys.filter { $0.partitionKey == partitionKey }
        for k in keysToRemove {
            if let removed = entries.removeValue(forKey: k) {
                totalBytes -= removed.byteCount
            }
        }
        if totalBytes < 0 { totalBytes = 0 }
        if !keysToRemove.isEmpty {
            clears += 1
        }
    }

    func snapshotStats() -> JBCSSFetchCacheStats {
        lock.lock()
        defer { lock.unlock() }
        return JBCSSFetchCacheStats(
            hits: hits,
            misses: misses,
            stores: stores,
            evictions: evictions,
            expirations: expirations,
            clears: clears,
            entryCount: entries.count,
            totalBytes: totalBytes
        )
    }
}
// JB_STEP3B_GATE_CORE_END

private final class JBCSSFetchRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url,
              let scheme = nextURL.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = nextURL.host,
              !host.isEmpty else {
            completionHandler(nil)
            return
        }
        let isPublicOrigin = (task.taskDescription != "priv")
        if isPublicOrigin && JBURLHelper.isPrivateOrLocalHost(host) {
            completionHandler(nil)
            return
        }
        var sanitized = request
        sanitized.httpShouldHandleCookies = false
        completionHandler(sanitized)
    }
}

enum WebCompatEngine {
    static let cssFetchMessageHandlerName = "jbCSSFetch"
    static let diagnosticMessageHandlerName = "jbDiag"
    static let cssFetchSecretToken: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    static let cssFetchCache = JBCSSFetchCache()
    private static let cssCompatResolvedJavaScript: String = cssCompatJavaScript.replacingOccurrences(
        of: "__JB_CSS_FETCH_TOKEN__",
        with: cssFetchSecretToken
    )
    private static let cssFetchRedirectGuard = JBCSSFetchRedirectGuard()
    static let cssFetchSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 12.0
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: cssFetchRedirectGuard, delegateQueue: nil)
    }()
    static let safari18MobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Mobile/15E148 Safari/604.1"
    static let safari18DesktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Safari/605.1.15"

    // Domains known to rely on exact native iOS WebKit UA (e.g. Apple system captive/icloud flows)
    private static let builtInNativeUADomains: Set<String> = [
        "captive.apple.com"
    ]

    static func effectiveUAMode(
        forURL urlString: String?,
        defaultMode: UAMode,
        siteOverrides: [String: SitePolicyOverride]
    ) -> UAMode {
        let host = JBURLHelper.hostKey(urlString)
        if !host.isEmpty, let ov = siteOverrides[host] {
            if let explicit = UAMode(rawValue: ov.uaMode) {
                return explicit
            }
        }
        if !host.isEmpty, builtInNativeUADomains.contains(host) {
            return .nativeIOS16
        }
        return defaultMode
    }

    static func customUserAgentString(for mode: UAMode) -> String? {
        switch mode {
        case .safari18Mobile:
            return safari18MobileUA
        case .desktopMac:
            return safari18DesktopUA
        case .nativeIOS16:
            return nil
        }
    }

    static func makeCompatUserScript() -> WKUserScript {
        return WKUserScript(
            source: polyfillJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    static func makeCSSCompatUserScript() -> WKUserScript {
        return WKUserScript(
            source: cssCompatResolvedJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        )
    }

    static func makeInteractionHelperUserScript() -> WKUserScript {
        return WKUserScript(
            source: interactionHelperJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        )
    }

    static func makeInputContrastFixUserScript() -> WKUserScript {
        return WKUserScript(
            source: inputContrastFixJavaScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .page
        )
    }

    // MARK: - ES2023 ~ ES2026 Zero-Overhead Polyfill Engine

    static let polyfillJavaScript: String = #"""
(function() {
  'use strict';
  var g = typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : self);
  if (!g || g.__jbWebCompatApplied) return;
  try {
    Object.defineProperty(g, '__jbWebCompatApplied', { value: true, configurable: false, enumerable: false, writable: false });
  } catch (_) {
    g.__jbWebCompatApplied = true;
  }

  function def(target, name, fn) {
    if (!target || (name in target && typeof target[name] === 'function')) return;
    try {
      Object.defineProperty(target, name, {
        value: fn,
        writable: true,
        configurable: true,
        enumerable: false
      });
    } catch (_) {}
  }

  // 1. Object.hasOwn & structuredClone & crypto.randomUUID (iOS 15.0-15.3 safety net)
  def(Object, 'hasOwn', function hasOwn(obj, prop) {
    if (obj == null) throw new TypeError('Cannot convert undefined or null to object');
    return Object.prototype.hasOwnProperty.call(Object(obj), prop);
  });

  if (typeof g.structuredClone !== 'function') {
    def(g, 'structuredClone', function structuredClone(val) {
      if (val === undefined || val === null || typeof val !== 'object') return val;
      if (val instanceof Date) return new Date(val.getTime());
      if (val instanceof RegExp) return new RegExp(val.source, val.flags);
      if (val instanceof Map) {
        var m = new Map();
        val.forEach(function(v, k) { m.set(structuredClone(k), structuredClone(v)); });
        return m;
      }
      if (val instanceof Set) {
        var s = new Set();
        val.forEach(function(v) { s.add(structuredClone(v)); });
        return s;
      }
      if (ArrayBuffer.isView(val)) {
        return new val.constructor(val.buffer.slice(val.byteOffset, val.byteOffset + val.byteLength));
      }
      if (val instanceof ArrayBuffer) return val.slice(0);
      return JSON.parse(JSON.stringify(val));
    });
  }

  if (g.crypto && typeof g.crypto.randomUUID !== 'function' && typeof g.crypto.getRandomValues === 'function') {
    def(g.crypto, 'randomUUID', function randomUUID() {
      var b = new Uint8Array(16);
      g.crypto.getRandomValues(b);
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      var h = [];
      for (var i = 0; i < 16; i++) h.push((b[i] + 0x100).toString(16).slice(1));
      return h[0]+h[1]+h[2]+h[3]+'-'+h[4]+h[5]+'-'+h[6]+h[7]+'-'+h[8]+h[9]+'-'+h[10]+h[11]+h[12]+h[13]+h[14]+h[15];
    });
  }

  // 2. requestIdleCallback / cancelIdleCallback & scheduler.postTask / scheduler.yield
  var nowFn = (g.performance && typeof g.performance.now === 'function')
    ? function() { return g.performance.now(); }
    : function() { return Date.now(); };

  if (typeof g.requestIdleCallback !== 'function') {
    def(g, 'requestIdleCallback', function requestIdleCallback(cb, opts) {
      if (typeof cb !== 'function') throw new TypeError('Callback must be a function');
      var start = nowFn();
      var timeout = (opts && typeof opts.timeout === 'number' && opts.timeout > 0) ? opts.timeout : 0;
      var delay = timeout > 0 ? Math.min(timeout, 24) : 1;
      return setTimeout(function() {
        var cbStart = nowFn();
        var didTimeout = timeout > 0 && (cbStart - start) >= timeout;
        cb({
          didTimeout: didTimeout,
          timeRemaining: function() {
            return didTimeout ? 0 : Math.max(0, 16.6 - (nowFn() - cbStart));
          }
        });
      }, delay);
    });
    def(g, 'cancelIdleCallback', function cancelIdleCallback(id) {
      clearTimeout(id);
    });
  }

  if (!g.scheduler || typeof g.scheduler !== 'object') {
    try {
      Object.defineProperty(g, 'scheduler', { value: {}, writable: true, configurable: true, enumerable: true });
    } catch (_) {
      g.scheduler = {};
    }
  }
  if (g.scheduler) {
    def(g.scheduler, 'yield', function yieldTask() {
      return new Promise(function(resolve) { setTimeout(resolve, 0); });
    });
    def(g.scheduler, 'postTask', function postTask(cb, options) {
      var opts = options || {};
      var signal = opts.signal;
      var delay = (typeof opts.delay === 'number' && opts.delay > 0) ? opts.delay : 0;
      var prio = opts.priority || (signal && signal.priority) || 'user-visible';
      if (delay === 0 && prio === 'background') delay = 4;
      return new Promise(function(resolve, reject) {
        if (signal && signal.aborted) {
          reject(signal.reason !== undefined ? signal.reason : new DOMException('The operation was aborted.', 'AbortError'));
          return;
        }
        var timerId = null;
        var onAbort = function() {
          if (timerId !== null) clearTimeout(timerId);
          reject(signal.reason !== undefined ? signal.reason : new DOMException('The operation was aborted.', 'AbortError'));
        };
        if (signal && typeof signal.addEventListener === 'function') {
          signal.addEventListener('abort', onAbort, { once: true });
        }
        timerId = setTimeout(function() {
          if (signal && typeof signal.removeEventListener === 'function') {
            signal.removeEventListener('abort', onAbort);
          }
          try {
            resolve(cb());
          } catch (err) {
            reject(err);
          }
        }, delay);
      });
    });
  }

  if (typeof g.TaskController !== 'function' && typeof AbortController === 'function') {
    var validTaskPriorities = { 'user-blocking': 1, 'user-visible': 1, 'background': 1 };
    var TaskControllerPoly = function TaskController(options) {
      if (!(this instanceof TaskControllerPoly)) {
        throw new TypeError("Failed to construct 'TaskController': Please use the 'new' operator.");
      }
      var prio = (options && options.priority !== undefined) ? String(options.priority) : 'user-visible';
      if (!validTaskPriorities[prio]) {
        throw new TypeError('Invalid TaskController priority: ' + prio);
      }
      var ac = new AbortController();
      var sig = ac.signal;
      var curPrio = prio;
      try {
        Object.defineProperty(sig, 'priority', {
          get: function() { return curPrio; },
          configurable: true,
          enumerable: true
        });
      } catch (_) {}
      this._jbAc = ac;
      this.signal = sig;
      this._jbSetPriority = function(nextPrio) {
        var p = String(nextPrio);
        if (!validTaskPriorities[p]) {
          throw new TypeError('Invalid TaskController priority: ' + p);
        }
        if (p === curPrio) return;
        var prev = curPrio;
        curPrio = p;
        try {
          var ev = new Event('prioritychange');
          try { Object.defineProperty(ev, 'previousPriority', { value: prev }); } catch (_) {}
          sig.dispatchEvent(ev);
        } catch (_) {}
      };
    };
    TaskControllerPoly.prototype.abort = function abort(reason) {
      if (arguments.length > 0) this._jbAc.abort(reason);
      else this._jbAc.abort();
    };
    TaskControllerPoly.prototype.setPriority = function setPriority(priority) {
      this._jbSetPriority(priority);
    };
    def(g, 'TaskController', TaskControllerPoly);
  }

  if (typeof g.TaskSignal !== 'function' && typeof AbortSignal === 'function') {
    var TaskSignalPoly = function TaskSignal() {
      throw new TypeError('Illegal constructor');
    };
    TaskSignalPoly.prototype = Object.create(AbortSignal.prototype);
    TaskSignalPoly.prototype.constructor = TaskSignalPoly;
    def(TaskSignalPoly, 'any', function any(signals, init) {
      var sig = typeof AbortSignal.any === 'function' ? AbortSignal.any(signals) : (new AbortController()).signal;
      var prio = 'user-visible';
      if (init && init.priority !== undefined) {
        prio = (typeof init.priority === 'object' && init.priority && init.priority.priority)
          ? String(init.priority.priority)
          : String(init.priority);
      }
      try {
        Object.defineProperty(sig, 'priority', {
          get: function() { return prio; },
          configurable: true,
          enumerable: true
        });
      } catch (_) {}
      return sig;
    });
    def(g, 'TaskSignal', TaskSignalPoly);
  }

  // 3. ReadableStream.prototype.values & [Symbol.asyncIterator] (AI streaming SSE/fetch support)
  if (typeof g.ReadableStream === 'function' && g.ReadableStream.prototype && typeof Symbol !== 'undefined' && Symbol.asyncIterator) {
    var rsProto = g.ReadableStream.prototype;
    if (typeof rsProto.values !== 'function') {
      def(rsProto, 'values', function values(options) {
        var preventCancel = !!(options && options.preventCancel);
        var stream = this;
        var reader = stream.getReader();
        var doneFlag = false;
        var iter = {
          next: function() {
            if (doneFlag) return Promise.resolve({ value: undefined, done: true });
            return reader.read().then(function(res) {
              if (res.done) {
                doneFlag = true;
                try { reader.releaseLock(); } catch (_) {}
                return { value: undefined, done: true };
              }
              return { value: res.value, done: false };
            }, function(err) {
              doneFlag = true;
              try { reader.releaseLock(); } catch (_) {}
              throw err;
            });
          },
          return: function(val) {
            if (!doneFlag) {
              doneFlag = true;
              if (!preventCancel) {
                return Promise.resolve(reader.cancel(val)).then(function() {
                  try { reader.releaseLock(); } catch (_) {}
                  return { value: val, done: true };
                });
              }
              try { reader.releaseLock(); } catch (_) {}
            }
            return Promise.resolve({ value: val, done: true });
          }
        };
        iter[Symbol.asyncIterator] = function() { return this; };
        return iter;
      });
    }
    if (typeof rsProto[Symbol.asyncIterator] !== 'function') {
      def(rsProto, Symbol.asyncIterator, rsProto.values);
    }
  }

  // 4. Promise.withResolvers & Promise.try
  def(Promise, 'withResolvers', function withResolvers() {
    var resolve, reject;
    var promise = new this(function(res, rej) {
      resolve = res;
      reject = rej;
    });
    return { promise: promise, resolve: resolve, reject: reject };
  });

  def(Promise, 'try', function promiseTry(fn) {
    var C = typeof this === 'function' ? this : Promise;
    var args = Array.prototype.slice.call(arguments, 1);
    return new C(function(resolve) {
      resolve(fn.apply(undefined, args));
    });
  });

  // 5. Object.groupBy & Map.groupBy
  def(Object, 'groupBy', function groupBy(items, callbackFn) {
    if (items == null) throw new TypeError('Object.groupBy requires an iterable');
    if (typeof callbackFn !== 'function') throw new TypeError('callbackFn must be a function');
    var out = Object.create(null);
    var k = 0;
    for (var item of items) {
      var key = String(callbackFn(item, k++));
      if (out[key] === undefined) out[key] = [item];
      else out[key].push(item);
    }
    return out;
  });

  if (typeof Map === 'function') {
    def(Map, 'groupBy', function groupBy(items, callbackFn) {
      if (items == null) throw new TypeError('Map.groupBy requires an iterable');
      if (typeof callbackFn !== 'function') throw new TypeError('callbackFn must be a function');
      var map = new Map();
      var k = 0;
      for (var item of items) {
        var key = callbackFn(item, k++);
        var bucket = map.get(key);
        if (bucket === undefined) map.set(key, [item]);
        else bucket.push(item);
      }
      return map;
    });
  }

  // 6. URL.canParse & URL.parse
  if (typeof URL === 'function') {
    def(URL, 'canParse', function canParse(url, base) {
      try {
        if (base !== undefined) new URL(url, base);
        else new URL(url);
        return true;
      } catch (_) {
        return false;
      }
    });
    def(URL, 'parse', function parse(url, base) {
      try {
        return base !== undefined ? new URL(url, base) : new URL(url);
      } catch (_) {
        return null;
      }
    });
  }

  // 7. AbortSignal.timeout & AbortSignal.any
  if (typeof AbortSignal === 'function' && typeof AbortController === 'function') {
    def(AbortSignal, 'timeout', function timeout(ms) {
      var ctrl = new AbortController();
      setTimeout(function() {
        var reason;
        try {
          reason = new DOMException('The operation timed out.', 'TimeoutError');
        } catch (_) {
          reason = new Error('TimeoutError');
          reason.name = 'TimeoutError';
        }
        ctrl.abort(reason);
      }, Number(ms) || 0);
      return ctrl.signal;
    });

    def(AbortSignal, 'any', function any(signals) {
      if (signals == null || typeof signals[Symbol.iterator] !== 'function') {
        throw new TypeError('AbortSignal.any requires an iterable of AbortSignals');
      }
      var list = Array.from(signals);
      var ctrl = new AbortController();
      for (var i = 0; i < list.length; i++) {
        var sig = list[i];
        if (!sig) continue;
        if (sig.aborted) {
          ctrl.abort(sig.reason);
          return ctrl.signal;
        }
      }
      var listeners = [];
      var cleanup = function() {
        for (var j = 0; j < listeners.length; j++) {
          listeners[j].s.removeEventListener('abort', listeners[j].fn);
        }
        listeners.length = 0;
      };
      for (var k = 0; k < list.length; k++) {
        (function(s) {
          if (!s || typeof s.addEventListener !== 'function') return;
          var fn = function() {
            cleanup();
            ctrl.abort(s.reason);
          };
          listeners.push({ s: s, fn: fn });
          s.addEventListener('abort', fn, { once: true });
        })(list[k]);
      }
      return ctrl.signal;
    });
  }

  // 8. ES2025 Set.prototype methods
  if (typeof Set === 'function' && Set.prototype) {
    var sp = Set.prototype;
    var toSetLike = function(other) {
      if (other instanceof Set) return other;
      if (other && typeof other === 'object' && typeof other.has === 'function' && typeof other.keys === 'function') {
        return other;
      }
      throw new TypeError('Argument must be a Set or Set-like object');
    };
    def(sp, 'union', function union(other) {
      var o = toSetLike(other);
      var res = new Set(this);
      var it = o.keys();
      for (var step = it.next(); !step.done; step = it.next()) res.add(step.value);
      return res;
    });
    def(sp, 'intersection', function intersection(other) {
      var o = toSetLike(other);
      var res = new Set();
      this.forEach(function(v) { if (o.has(v)) res.add(v); });
      return res;
    });
    def(sp, 'difference', function difference(other) {
      var o = toSetLike(other);
      var res = new Set();
      this.forEach(function(v) { if (!o.has(v)) res.add(v); });
      return res;
    });
    def(sp, 'symmetricDifference', function symmetricDifference(other) {
      var o = toSetLike(other);
      var res = new Set(this);
      var it = o.keys();
      for (var step = it.next(); !step.done; step = it.next()) {
        var v = step.value;
        if (this.has(v)) res.delete(v);
        else res.add(v);
      }
      return res;
    });
    def(sp, 'isSubsetOf', function isSubsetOf(other) {
      var o = toSetLike(other);
      if (typeof o.size === 'number' && this.size > o.size) return false;
      var it = this.values();
      for (var step = it.next(); !step.done; step = it.next()) {
        if (!o.has(step.value)) return false;
      }
      return true;
    });
    def(sp, 'isSupersetOf', function isSupersetOf(other) {
      var o = toSetLike(other);
      if (typeof o.size === 'number' && this.size < o.size) return false;
      var it = o.keys();
      for (var step = it.next(); !step.done; step = it.next()) {
        if (!this.has(step.value)) return false;
      }
      return true;
    });
    def(sp, 'isDisjointFrom', function isDisjointFrom(other) {
      var o = toSetLike(other);
      var it = this.values();
      for (var step = it.next(); !step.done; step = it.next()) {
        if (o.has(step.value)) return false;
      }
      return true;
    });
  }

  // 9. ES2025 Iterator Helpers (Iterator.from & IteratorPrototype methods)
  try {
    var iterProto = Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]()));
    if (iterProto) {
      var closeIter = function(it) {
        if (it && typeof it.return === 'function') {
          try { it.return(); } catch (_) {}
        }
      };
      def(iterProto, 'map', function map(mapper) {
        if (typeof mapper !== 'function') throw new TypeError('mapper must be a function');
        var it = this;
        return (function*() {
          var i = 0;
          try {
            while (true) {
              var step = it.next();
              if (step.done) return;
              yield mapper(step.value, i++);
            }
          } catch (e) {
            closeIter(it);
            throw e;
          }
        })();
      });
      def(iterProto, 'filter', function filter(predicate) {
        if (typeof predicate !== 'function') throw new TypeError('predicate must be a function');
        var it = this;
        return (function*() {
          var i = 0;
          try {
            while (true) {
              var step = it.next();
              if (step.done) return;
              if (predicate(step.value, i++)) yield step.value;
            }
          } catch (e) {
            closeIter(it);
            throw e;
          }
        })();
      });
      def(iterProto, 'take', function take(limit) {
        var rem = Math.floor(Number(limit));
        if (Number.isNaN(rem) || rem < 0) throw new RangeError('Invalid take limit');
        var it = this;
        return (function*() {
          try {
            while (rem > 0) {
              rem--;
              var step = it.next();
              if (step.done) return;
              yield step.value;
            }
            closeIter(it);
          } catch (e) {
            closeIter(it);
            throw e;
          }
        })();
      });
      def(iterProto, 'drop', function drop(limit) {
        var rem = Math.floor(Number(limit));
        if (Number.isNaN(rem) || rem < 0) throw new RangeError('Invalid drop limit');
        var it = this;
        return (function*() {
          try {
            while (rem > 0) {
              rem--;
              var skip = it.next();
              if (skip.done) return;
            }
            while (true) {
              var step = it.next();
              if (step.done) return;
              yield step.value;
            }
          } catch (e) {
            closeIter(it);
            throw e;
          }
        })();
      });
      def(iterProto, 'flatMap', function flatMap(mapper) {
        if (typeof mapper !== 'function') throw new TypeError('mapper must be a function');
        var it = this;
        return (function*() {
          var i = 0;
          try {
            while (true) {
              var step = it.next();
              if (step.done) return;
              var mapped = mapper(step.value, i++);
              if (mapped != null && typeof mapped[Symbol.iterator] === 'function') {
                yield* mapped;
              } else if (mapped != null && typeof mapped.next === 'function') {
                while (true) {
                  var inner = mapped.next();
                  if (inner.done) break;
                  yield inner.value;
                }
              } else {
                throw new TypeError('Iterator.prototype.flatMap mapper must return an iterable or iterator');
              }
            }
          } catch (e) {
            closeIter(it);
            throw e;
          }
        })();
      });
      def(iterProto, 'reduce', function reduce(reducer) {
        if (typeof reducer !== 'function') throw new TypeError('reducer must be a function');
        var hasInit = arguments.length >= 2;
        var acc = arguments[1];
        var i = 0;
        var it = this;
        if (!hasInit) {
          var first = it.next();
          if (first.done) throw new TypeError('Reduce of empty iterator with no initial value');
          acc = first.value;
          i = 1;
        }
        try {
          while (true) {
            var step = it.next();
            if (step.done) return acc;
            acc = reducer(acc, step.value, i++);
          }
        } catch (e) {
          closeIter(it);
          throw e;
        }
      });
      def(iterProto, 'toArray', function toArray() {
        var out = [];
        while (true) {
          var step = this.next();
          if (step.done) return out;
          out.push(step.value);
        }
      });
      def(iterProto, 'forEach', function forEach(fn) {
        if (typeof fn !== 'function') throw new TypeError('fn must be a function');
        var i = 0;
        try {
          while (true) {
            var step = this.next();
            if (step.done) return;
            fn(step.value, i++);
          }
        } catch (e) {
          closeIter(this);
          throw e;
        }
      });
      def(iterProto, 'some', function some(predicate) {
        if (typeof predicate !== 'function') throw new TypeError('predicate must be a function');
        var i = 0;
        try {
          while (true) {
            var step = this.next();
            if (step.done) return false;
            if (predicate(step.value, i++)) {
              closeIter(this);
              return true;
            }
          }
        } catch (e) {
          closeIter(this);
          throw e;
        }
      });
      def(iterProto, 'every', function every(predicate) {
        if (typeof predicate !== 'function') throw new TypeError('predicate must be a function');
        var i = 0;
        try {
          while (true) {
            var step = this.next();
            if (step.done) return true;
            if (!predicate(step.value, i++)) {
              closeIter(this);
              return false;
            }
          }
        } catch (e) {
          closeIter(this);
          throw e;
        }
      });
      def(iterProto, 'find', function find(predicate) {
        if (typeof predicate !== 'function') throw new TypeError('predicate must be a function');
        var i = 0;
        try {
          while (true) {
            var step = this.next();
            if (step.done) return undefined;
            if (predicate(step.value, i++)) {
              closeIter(this);
              return step.value;
            }
          }
        } catch (e) {
          closeIter(this);
          throw e;
        }
      });

      if (typeof g.Iterator !== 'function') {
        var IterCtor = function Iterator() {
          if (!new.target || new.target === IterCtor) {
            throw new TypeError('Abstract class Iterator not directly constructable');
          }
        };
        IterCtor.prototype = iterProto;
        def(g, 'Iterator', IterCtor);
      }
      if (g.Iterator) {
        def(g.Iterator, 'from', function from(O) {
          if (O == null) throw new TypeError('Iterator.from requires an object');
          if (typeof O[Symbol.iterator] === 'function') {
            var iter = O[Symbol.iterator]();
            if (iterProto.isPrototypeOf(iter)) return iter;
            O = iter;
          }
          if (typeof O.next === 'function') {
            if (iterProto.isPrototypeOf(O)) return O;
            var wrapper = Object.create(iterProto);
            wrapper.next = function(v) { return O.next(v); };
            wrapper.return = function(v) {
              return typeof O.return === 'function' ? O.return(v) : { value: v, done: true };
            };
            return wrapper;
          }
          throw new TypeError('Object is not iterable or an iterator');
        });
      }
    }
  } catch (_) {}

  // 10. Array.prototype immutable & search methods fallback
  var ap = Array.prototype;
  def(ap, 'at', function at(index) {
    var len = this.length >>> 0;
    var k = Math.trunc(Number(index) || 0);
    if (k < 0) k += len;
    return (k < 0 || k >= len) ? undefined : this[k];
  });
  def(String.prototype, 'at', function at(index) {
    var s = String(this);
    var len = s.length;
    var k = Math.trunc(Number(index) || 0);
    if (k < 0) k += len;
    return (k < 0 || k >= len) ? undefined : s.charAt(k);
  });
  def(ap, 'findLast', function findLast(pred, thisArg) {
    if (typeof pred !== 'function') throw new TypeError('predicate must be a function');
    for (var i = (this.length >>> 0) - 1; i >= 0; i--) {
      var val = this[i];
      if (pred.call(thisArg, val, i, this)) return val;
    }
    return undefined;
  });
  def(ap, 'findLastIndex', function findLastIndex(pred, thisArg) {
    if (typeof pred !== 'function') throw new TypeError('predicate must be a function');
    for (var i = (this.length >>> 0) - 1; i >= 0; i--) {
      if (pred.call(thisArg, this[i], i, this)) return i;
    }
    return -1;
  });
  def(ap, 'toReversed', function toReversed() {
    var len = this.length >>> 0;
    var out = new Array(len);
    for (var i = 0; i < len; i++) out[i] = this[len - 1 - i];
    return out;
  });
  def(ap, 'toSorted', function toSorted(compareFn) {
    if (compareFn !== undefined && typeof compareFn !== 'function') {
      throw new TypeError('Comparator must be a function');
    }
    var copy = Array.from(this);
    return compareFn ? copy.sort(compareFn) : copy.sort();
  });
  def(ap, 'toSpliced', function toSpliced(start, deleteCount) {
    var copy = Array.from(this);
    var args = Array.prototype.slice.call(arguments);
    Array.prototype.splice.apply(copy, args);
    return copy;
  });
  def(ap, 'with', function arrayWith(index, value) {
    var len = this.length >>> 0;
    var k = Math.trunc(Number(index) || 0);
    if (k < 0) k += len;
    if (k < 0 || k >= len) throw new RangeError('Invalid index');
    var copy = Array.from(this);
    copy[k] = value;
    return copy;
  });

  // 11. RegExp.escape & Error.isError
  def(RegExp, 'escape', function escape(str) {
    if (typeof str !== 'string') throw new TypeError('RegExp.escape requires a string');
    if (str.length === 0) return '';
    var out = '';
    for (var i = 0; i < str.length; i++) {
      var ch = str[i];
      var code = str.charCodeAt(i);
      if (i === 0 && ((code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122))) {
        out += '\\x' + code.toString(16).padStart(2, '0');
      } else if ('\\^$.*+?()[]{}|/'.indexOf(ch) !== -1) {
        out += '\\' + ch;
      } else if (ch === '-') {
        out += '\\x2d';
      } else if (ch === '\n') {
        out += '\\n';
      } else if (ch === '\r') {
        out += '\\r';
      } else if (ch === '\t') {
        out += '\\t';
      } else {
        out += ch;
      }
    }
    return out;
  });

  def(Error, 'isError', function isError(arg) {
    if (!arg || typeof arg !== 'object') return false;
    if (arg instanceof Error) return true;
    var tag = Object.prototype.toString.call(arg);
    return tag === '[object Error]' || tag === '[object DOMException]';
  });

  // 12. Uint8Array Base64 & Hex methods (ES2025/2026)
  if (typeof Uint8Array === 'function') {
    var b64Std = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var b64Url = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

    def(Uint8Array.prototype, 'toBase64', function toBase64(options) {
      if (!(this instanceof Uint8Array)) throw new TypeError('Expected Uint8Array');
      var opts = options || {};
      var alphabet = opts.alphabet === 'base64url' ? b64Url : b64Std;
      var omitPad = !!opts.omitPadding;
      var out = '';
      var len = this.length;
      for (var i = 0; i < len; i += 3) {
        var b0 = this[i];
        var has1 = (i + 1) < len;
        var has2 = (i + 2) < len;
        var b1 = has1 ? this[i + 1] : 0;
        var b2 = has2 ? this[i + 2] : 0;
        out += alphabet[b0 >> 2];
        out += alphabet[((b0 & 3) << 4) | (b1 >> 4)];
        if (has1) out += alphabet[((b1 & 15) << 2) | (b2 >> 6)];
        else if (!omitPad) out += '=';
        if (has2) out += alphabet[b2 & 63];
        else if (!omitPad) out += '=';
      }
      return out;
    });

    def(Uint8Array, 'fromBase64', function fromBase64(str, options) {
      if (typeof str !== 'string') throw new TypeError('Expected string');
      var opts = options || {};
      var isUrl = opts.alphabet === 'base64url';
      var clean = str.replace(/[\r\n\t ]+/g, '');
      if (isUrl) clean = clean.replace(/-/g, '+').replace(/_/g, '/');
      while (clean.length % 4 !== 0) clean += '=';
      var bin = g.atob(clean);
      var out = new Uint8Array(bin.length);
      for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
      return out;
    });

    def(Uint8Array.prototype, 'toHex', function toHex() {
      if (!(this instanceof Uint8Array)) throw new TypeError('Expected Uint8Array');
      var out = '';
      for (var i = 0; i < this.length; i++) {
        out += (this[i] + 0x100).toString(16).slice(1);
      }
      return out;
    });

    def(Uint8Array, 'fromHex', function fromHex(str) {
      if (typeof str !== 'string') throw new TypeError('Expected string');
      if (str.length % 2 !== 0 || /[^0-9a-fA-F]/.test(str)) {
        throw new SyntaxError('Invalid hex string');
      }
      var out = new Uint8Array(str.length / 2);
      for (var i = 0; i < out.length; i++) {
        out[i] = parseInt(str.slice(i * 2, i * 2 + 2), 16);
      }
      return out;
    });
  }

  // 13. Safari 17.0/17.4 lightweight DOM & URL standard APIs (URLSearchParams.size, Element.checkVisibility)
  if (typeof URLSearchParams === 'function' && URLSearchParams.prototype && !('size' in URLSearchParams.prototype)) {
    try {
      Object.defineProperty(URLSearchParams.prototype, 'size', {
        get: function size() {
          var count = 0;
          this.forEach(function() { count++; });
          return count;
        },
        configurable: true,
        enumerable: true
      });
    } catch (_) {}
  }

  if (typeof Element === 'function' && Element.prototype && typeof Element.prototype.checkVisibility !== 'function') {
    def(Element.prototype, 'checkVisibility', function checkVisibility(options) {
      if (!this || !this.isConnected) return false;
      var opts = options || {};
      var checkOpacity = !!(opts.checkOpacity || opts.opacityProperty);
      var checkVisCSS = !!(opts.checkVisibilityCSS || opts.visibilityProperty);
      var checkCV = (opts.contentVisibilityAuto === true);
      try {
        var selfCS = g.getComputedStyle(this);
        if (!selfCS || selfCS.display === 'none') return false;
        if (checkVisCSS && (selfCS.visibility === 'hidden' || selfCS.visibility === 'collapse')) return false;
        var node = this;
        var depth = 0;
        while (node && node.nodeType === 1 && depth < 64) {
          var cs = (node === this) ? selfCS : g.getComputedStyle(node);
          if (!cs || cs.display === 'none') return false;
          if (checkOpacity && parseFloat(cs.opacity) === 0) return false;
          if (node !== this) {
            var cv = cs.contentVisibility || cs.getPropertyValue('content-visibility');
            if (cv === 'hidden' || (checkCV && cv === 'auto')) return false;
          }
          var next = node.parentElement;
          if (!next && node.getRootNode) {
            var rn = node.getRootNode();
            if (rn && rn.host) next = rn.host;
          }
          node = next;
          depth++;
        }
      } catch (_) {}
      return true;
    });
  }

  // 14. Safari 15.0-16.x lightweight HTML Popover API + :popover-open selector compatibility (zero overhead on iOS 17.0+)
  var hasNativePopoverAPI = (
    typeof HTMLElement === 'function' &&
    HTMLElement.prototype &&
    ('popover' in HTMLElement.prototype) &&
    typeof HTMLElement.prototype.showPopover === 'function'
  );

  if (!hasNativePopoverAPI && typeof document !== 'undefined' && typeof HTMLElement === 'function' && HTMLElement.prototype) {
    var POPOVER_ATTR_OPEN = 'data-jb-popover-open';
    var POPOVER_UA_CSS =
      ':where([popover]){position:fixed;z-index:2147483640;inset:0;padding:0.25em;width:fit-content;height:fit-content;border:solid;background-color:canvas;color:canvastext;overflow:auto;margin:auto;}' +
      ':where([popover]:not([data-jb-popover-open]):not(dialog[open])){display:none;}';

    var hasWeakRef = (typeof WeakRef === 'function');
    var wrapWeak = function(obj) { return (obj && hasWeakRef) ? new WeakRef(obj) : obj; };
    var unwrapWeak = function(ref) {
      if (!ref) return null;
      return hasWeakRef ? (ref.deref() || null) : ref;
    };

    var makeDOMError = function(msg, name) {
      try {
        return new DOMException(msg, name);
      } catch (_) {
        var e = new Error(msg);
        e.name = name;
        return e;
      }
    };

    // 14a. ToggleEvent polyfill
    if (typeof g.ToggleEvent !== 'function' && typeof Event === 'function') {
      var ToggleEventPoly = function ToggleEvent(type, eventInitDict) {
        if (!(this instanceof ToggleEventPoly)) {
          throw new TypeError("Failed to construct 'ToggleEvent': Please use the 'new' operator.");
        }
        var init = eventInitDict || {};
        var ev = new Event(type, {
          bubbles: !!init.bubbles,
          cancelable: !!init.cancelable,
          composed: !!init.composed
        });
        var oldSt = (init.oldState !== undefined) ? String(init.oldState) : '';
        var newSt = (init.newState !== undefined) ? String(init.newState) : '';
        try {
          Object.defineProperty(ev, 'oldState', { value: oldSt, enumerable: true, configurable: true });
          Object.defineProperty(ev, 'newState', { value: newSt, enumerable: true, configurable: true });
          if (Object.setPrototypeOf) Object.setPrototypeOf(ev, ToggleEventPoly.prototype);
        } catch (_) {}
        return ev;
      };
      ToggleEventPoly.prototype = Object.create(Event.prototype);
      ToggleEventPoly.prototype.constructor = ToggleEventPoly;
      def(g, 'ToggleEvent', ToggleEventPoly);
    }

    // 14b. UA default :where(...) stylesheet injection (adoptedStyleSheets first to bypass strict CSP, fallback to <style>)
    var popoverStyleInjected = false;
    var findPopoverNonce = function() {
      try {
        var el = document.querySelector && document.querySelector('style[nonce],link[nonce],script[nonce]');
        if (el) return el.nonce || el.getAttribute('nonce') || '';
      } catch (_) {}
      return '';
    };
    var ensurePopoverUAStyle = function() {
      if (popoverStyleInjected) return true;
      try {
        if (typeof CSSStyleSheet === 'function' &&
            CSSStyleSheet.prototype &&
            typeof CSSStyleSheet.prototype.replaceSync === 'function' &&
            ('adoptedStyleSheets' in document) &&
            document.adoptedStyleSheets) {
          var sheet = new CSSStyleSheet();
          sheet.replaceSync(POPOVER_UA_CSS);
          var curSheets = Array.prototype.slice.call(document.adoptedStyleSheets);
          document.adoptedStyleSheets = [sheet].concat(curSheets);
          popoverStyleInjected = true;
          return true;
        }
      } catch (_) {}
      try {
        if (document.querySelector && document.querySelector('style[data-jb-compat-popover="1"]')) {
          popoverStyleInjected = true;
          return true;
        }
        var target = document.head || document.documentElement;
        if (!target || typeof document.createElement !== 'function') return false;
        var st = document.createElement('style');
        st.setAttribute('data-jb-compat-popover', '1');
        var n = findPopoverNonce();
        if (n) st.nonce = n;
        st.textContent = POPOVER_UA_CSS;
        target.insertBefore(st, target.firstChild);
        if (st.sheet) {
          popoverStyleInjected = true;
          return true;
        }
        if (st.parentNode) st.parentNode.removeChild(st);
      } catch (_) {}
      return false;
    };

    if (!ensurePopoverUAStyle() && typeof document.addEventListener === 'function') {
      document.addEventListener('readystatechange', function() {
        if (!popoverStyleInjected) ensurePopoverUAStyle();
      });
      document.addEventListener('DOMContentLoaded', function() {
        if (!popoverStyleInjected) ensurePopoverUAStyle();
      }, { once: true });
    }

    // 14c. Popover state management (WeakSet / WeakMap + disconnected pruning for zero DOM retention)
    var openSet = new WeakSet();
    var invokerMap = new WeakMap();
    var openedByEvent = new WeakMap();
    var pendingToggleMap = new WeakMap();
    var explicitTargetMap = new WeakMap();
    var openAutoStack = [];
    var activeClickEvent = null;

    var getPopoverMode = function(el) {
      if (!el || typeof el.hasAttribute !== 'function' || !el.hasAttribute('popover')) return null;
      var raw = (el.getAttribute('popover') || '').toLowerCase();
      if (raw === '' || raw === 'auto') return 'auto';
      if (raw === 'hint') return 'hint';
      return 'manual';
    };

    var pruneOpenAutoStack = function() {
      for (var i = openAutoStack.length - 1; i >= 0; i--) {
        var p = openAutoStack[i];
        if (!p || !p.isConnected || !openSet.has(p)) {
          openAutoStack.splice(i, 1);
          if (p) {
            openSet.delete(p);
            invokerMap.delete(p);
            openedByEvent.delete(p);
            try { p.removeAttribute(POPOVER_ATTR_OPEN); } catch (_) {}
          }
        }
      }
    };

    var isNodeWithin = function(container, node) {
      if (!container || !node) return false;
      var cur = node;
      var depth = 0;
      while (cur && depth < 128) {
        if (cur === container) return true;
        cur = cur.parentNode || cur.host || null;
        depth++;
      }
      return false;
    };

    var isPopoverAncestor = function(candidateAuto, targetPopover) {
      if (!candidateAuto || !targetPopover || candidateAuto === targetPopover) return false;
      if (isNodeWithin(candidateAuto, targetPopover)) return true;
      var inv = unwrapWeak(invokerMap.get(targetPopover));
      if (inv && isNodeWithin(candidateAuto, inv)) return true;
      return false;
    };

    var queueToggleEvent = function(el, oldState, newState) {
      var prev = pendingToggleMap.get(el);
      var effOld = oldState;
      if (prev) {
        clearTimeout(prev.timer);
        effOld = prev.oldState;
      }
      var rec = { oldState: effOld, newState: newState, timer: 0 };
      rec.timer = setTimeout(function() {
        if (pendingToggleMap.get(el) === rec) {
          pendingToggleMap.delete(el);
        }
        try {
          if (typeof el.dispatchEvent === 'function' && typeof g.ToggleEvent === 'function') {
            el.dispatchEvent(new g.ToggleEvent('toggle', {
              bubbles: false,
              cancelable: false,
              oldState: rec.oldState,
              newState: rec.newState
            }));
          }
        } catch (_) {}
      }, 0);
      pendingToggleMap.set(el, rec);
    };

    var hidePopoverInternal = function(el, fireEvents) {
      if (!openSet.has(el)) return;
      pruneOpenAutoStack();
      var stackIdx = openAutoStack.indexOf(el);
      if (stackIdx !== -1) {
        for (var m = openAutoStack.length - 1; m > stackIdx; m--) {
          var childP = openAutoStack[m];
          if (childP && childP !== el) {
            hidePopoverInternal(childP, fireEvents);
          }
        }
      }
      if (!openSet.has(el)) return;
      if (fireEvents && typeof el.dispatchEvent === 'function' && typeof g.ToggleEvent === 'function') {
        try {
          el.dispatchEvent(new g.ToggleEvent('beforetoggle', {
            bubbles: false,
            cancelable: false,
            oldState: 'open',
            newState: 'closed'
          }));
        } catch (_) {}
      }
      if (!openSet.has(el)) return;
      var rmIdx = openAutoStack.indexOf(el);
      if (rmIdx !== -1) openAutoStack.splice(rmIdx, 1);
      openSet.delete(el);
      invokerMap.delete(el);
      openedByEvent.delete(el);
      try { el.removeAttribute(POPOVER_ATTR_OPEN); } catch (_) {}
      if (fireEvents) {
        queueToggleEvent(el, 'open', 'closed');
      }
    };

    // 14d. HTMLElement.prototype.{popover, showPopover, hidePopover, togglePopover}
    try {
      Object.defineProperty(HTMLElement.prototype, 'popover', {
        get: function popover() {
          return getPopoverMode(this);
        },
        set: function popover(value) {
          if (value === null || value === undefined) {
            if (openSet.has(this)) {
              try { hidePopoverInternal(this, false); } catch (_) {}
            }
            this.removeAttribute('popover');
            return;
          }
          var prevMode = getPopoverMode(this);
          this.setAttribute('popover', String(value));
          var nextMode = getPopoverMode(this);
          if (openSet.has(this) && prevMode !== nextMode) {
            try { hidePopoverInternal(this, false); } catch (_) {}
          }
        },
        configurable: true,
        enumerable: true
      });
    } catch (_) {}

    def(HTMLElement.prototype, 'showPopover', function showPopover(options) {
      var mode = getPopoverMode(this);
      if (!mode) {
        throw makeDOMError('Not supported on elements that are not popovers.', 'NotSupportedError');
      }
      if (!this.isConnected) {
        throw makeDOMError('Cannot show a disconnected popover.', 'InvalidStateError');
      }
      if (openSet.has(this)) return;
      if (!popoverStyleInjected) ensurePopoverUAStyle();

      if (typeof this.dispatchEvent === 'function' && typeof g.ToggleEvent === 'function') {
        var beforeEv = new g.ToggleEvent('beforetoggle', {
          bubbles: false,
          cancelable: true,
          oldState: 'closed',
          newState: 'open'
        });
        if (!this.dispatchEvent(beforeEv)) return;
      }

      mode = getPopoverMode(this);
      if (!mode || !this.isConnected || openSet.has(this)) return;

      var sourceEl = (options && typeof options === 'object' && options.source && options.source.nodeType === 1)
        ? options.source
        : null;
      if (sourceEl) {
        invokerMap.set(this, wrapWeak(sourceEl));
      }

      if (mode === 'auto') {
        pruneOpenAutoStack();
        var keepIdx = -1;
        for (var k = openAutoStack.length - 1; k >= 0; k--) {
          if (isPopoverAncestor(openAutoStack[k], this)) {
            keepIdx = k;
            break;
          }
        }
        for (var m = openAutoStack.length - 1; m > keepIdx; m--) {
          var other = openAutoStack[m];
          if (other && other !== this) {
            hidePopoverInternal(other, true);
          }
        }
        if (!getPopoverMode(this) || !this.isConnected || openSet.has(this)) return;
        openAutoStack.push(this);
      }

      openSet.add(this);
      this.setAttribute(POPOVER_ATTR_OPEN, '1');
      if (activeClickEvent) {
        openedByEvent.set(this, activeClickEvent);
      }
      queueToggleEvent(this, 'closed', 'open');
    });

    def(HTMLElement.prototype, 'hidePopover', function hidePopover() {
      var mode = getPopoverMode(this);
      if (!mode) {
        throw makeDOMError('Not supported on elements that are not popovers.', 'NotSupportedError');
      }
      if (!openSet.has(this)) return;
      hidePopoverInternal(this, true);
    });

    def(HTMLElement.prototype, 'togglePopover', function togglePopover(forceOrOptions) {
      var mode = getPopoverMode(this);
      if (!mode) {
        throw makeDOMError('Not supported on elements that are not popovers.', 'NotSupportedError');
      }
      var force;
      var sourceEl = null;
      if (typeof forceOrOptions === 'boolean') {
        force = forceOrOptions;
      } else if (forceOrOptions && typeof forceOrOptions === 'object') {
        if (typeof forceOrOptions.force === 'boolean') force = forceOrOptions.force;
        if (forceOrOptions.source && forceOrOptions.source.nodeType === 1) sourceEl = forceOrOptions.source;
      }
      var isOpen = openSet.has(this);
      if (force === true) {
        if (!isOpen) this.showPopover(sourceEl ? { source: sourceEl } : undefined);
      } else if (force === false) {
        if (isOpen) this.hidePopover();
      } else if (isOpen) {
        this.hidePopover();
      } else {
        this.showPopover(sourceEl ? { source: sourceEl } : undefined);
      }
      return openSet.has(this);
    });

    // 14e. Lightweight popoverTargetElement / popoverTargetAction reflection on Button & Input
    var resolvePopoverTarget = function(invoker) {
      if (!invoker || invoker.nodeType !== 1) return null;
      if (explicitTargetMap.has(invoker)) {
        var explicit = unwrapWeak(explicitTargetMap.get(invoker));
        if (explicit && explicit.isConnected) return explicit;
        return null;
      }
      var id = invoker.getAttribute && invoker.getAttribute('popovertarget');
      if (!id) return null;
      try {
        var root = (typeof invoker.getRootNode === 'function') ? invoker.getRootNode() : document;
        if (root && typeof root.getElementById === 'function') {
          var found = root.getElementById(id);
          if (found) return found;
        }
        if (document && typeof document.getElementById === 'function') {
          return document.getElementById(id);
        }
      } catch (_) {}
      return null;
    };

    var definePopoverTargetProps = function(ctor) {
      if (typeof ctor !== 'function' || !ctor.prototype) return;
      if (!('popoverTargetElement' in ctor.prototype)) {
        try {
          Object.defineProperty(ctor.prototype, 'popoverTargetElement', {
            get: function popoverTargetElement() {
              return resolvePopoverTarget(this);
            },
            set: function popoverTargetElement(el) {
              if (el === null || el === undefined) {
                explicitTargetMap.delete(this);
                this.removeAttribute('popovertarget');
              } else if (el && el.nodeType === 1) {
                explicitTargetMap.set(this, wrapWeak(el));
              } else {
                throw new TypeError("Failed to set the 'popoverTargetElement' property: value is not an Element.");
              }
            },
            configurable: true,
            enumerable: true
          });
        } catch (_) {}
      }
      if (!('popoverTargetAction' in ctor.prototype)) {
        try {
          Object.defineProperty(ctor.prototype, 'popoverTargetAction', {
            get: function popoverTargetAction() {
              var raw = (this.getAttribute('popovertargetaction') || '').toLowerCase();
              if (raw === 'show' || raw === 'hide') return raw;
              return 'toggle';
            },
            set: function popoverTargetAction(val) {
              this.setAttribute('popovertargetaction', String(val));
            },
            configurable: true,
            enumerable: true
          });
        } catch (_) {}
      }
    };
    definePopoverTargetProps(g.HTMLButtonElement);
    definePopoverTargetProps(g.HTMLInputElement);

    // 14f. Same-event self-close guard, Shadow DOM light-dismiss, Escape dismiss & [popovertarget] delegation
    var findPopoverInvokerInEvent = function(ev, path) {
      var list = path;
      if (!list) {
        list = [];
        var cur = ev && ev.target;
        var depth = 0;
        while (cur && depth < 64) {
          list.push(cur);
          cur = cur.parentNode || cur.host || null;
          depth++;
        }
      }
      for (var i = 0; i < list.length; i++) {
        var nd = list[i];
        if (!nd || nd.nodeType !== 1) continue;
        var tag = nd.tagName;
        if (tag !== 'BUTTON' && tag !== 'INPUT') continue;
        if (nd.disabled) return null;
        if (explicitTargetMap.has(nd) || (typeof nd.hasAttribute === 'function' && nd.hasAttribute('popovertarget'))) {
          return nd;
        }
      }
      return null;
    };

    var eventHitsContainer = function(ev, path, container) {
      if (!container) return false;
      if (path) {
        for (var i = 0; i < path.length; i++) {
          if (path[i] === container) return true;
        }
        return false;
      }
      return isNodeWithin(container, ev && ev.target);
    };

    if (typeof g.addEventListener === 'function') {
      g.addEventListener('click', function(ev) {
        activeClickEvent = ev;
        var capturedEv = ev;
        setTimeout(function() {
          if (activeClickEvent === capturedEv) activeClickEvent = null;
        }, 0);
      }, true);

      g.addEventListener('click', function(ev) {
        try {
          var path = (ev && typeof ev.composedPath === 'function') ? ev.composedPath() : null;
          var invokerBtn = (!ev || !ev.defaultPrevented) ? findPopoverInvokerInEvent(ev, path) : null;
          var invokerTarget = invokerBtn ? resolvePopoverTarget(invokerBtn) : null;

          if (openAutoStack.length > 0) {
            pruneOpenAutoStack();
            if (openAutoStack.length > 0) {
              var keepIdx = -1;
              for (var k = openAutoStack.length - 1; k >= 0; k--) {
                var p = openAutoStack[k];
                var pInv = unwrapWeak(invokerMap.get(p));
                if (openedByEvent.get(p) === ev ||
                    eventHitsContainer(ev, path, p) ||
                    (pInv && eventHitsContainer(ev, path, pInv)) ||
                    (invokerTarget && invokerTarget === p)) {
                  keepIdx = k;
                  break;
                }
              }
              for (var m = openAutoStack.length - 1; m > keepIdx; m--) {
                var victim = openAutoStack[m];
                if (victim) {
                  hidePopoverInternal(victim, true);
                }
              }
            }
          }

          if (invokerBtn && invokerTarget && (!ev || !ev.defaultPrevented) && getPopoverMode(invokerTarget)) {
            var act = (invokerBtn.getAttribute('popovertargetaction') || 'toggle').toLowerCase();
            if (act === 'show') {
              invokerTarget.showPopover({ source: invokerBtn });
            } else if (act === 'hide') {
              invokerTarget.hidePopover();
            } else {
              invokerTarget.togglePopover({ source: invokerBtn });
            }
          }
        } catch (_) {}
        if (activeClickEvent === ev) activeClickEvent = null;
      }, false);

      g.addEventListener('keydown', function(ev) {
        if (openAutoStack.length === 0) return;
        if (!ev || ev.defaultPrevented) return;
        if (ev.key !== 'Escape' && ev.keyCode !== 27) return;
        pruneOpenAutoStack();
        if (openAutoStack.length > 0) {
          var topPopover = openAutoStack[openAutoStack.length - 1];
          if (topPopover) {
            try { hidePopoverInternal(topPopover, true); } catch (_) {}
          }
        }
      }, false);
    }

    // 14g. :popover-open selector lexical rewrite -> [data-jb-popover-open] (fast path zero alloc)
    if (typeof Element === 'function' && Element.prototype && typeof Element.prototype.matches === 'function') {
      var isSelectorSyntaxError = function(err) {
        if (!err) return false;
        if (err.name === 'SyntaxError') return true;
        return typeof DOMException === 'function' && err instanceof DOMException && err.code === 12;
      };

      var supportsPopoverOpenSelector = true;
      try {
        var probeEl = document.documentElement || (typeof document.createElement === 'function' ? document.createElement('div') : null);
        if (probeEl) {
          Element.prototype.matches.call(probeEl, ':popover-open');
        }
      } catch (probeErr) {
        if (isSelectorSyntaxError(probeErr)) {
          supportsPopoverOpenSelector = false;
        }
      }

      if (!supportsPopoverOpenSelector) {
        var isPopoverIdentOrParen = function(code) {
          return (code >= 48 && code <= 57) ||
            (code >= 65 && code <= 90) ||
            (code >= 97 && code <= 122) ||
            code === 45 ||
            code === 95 ||
            code === 92 ||
            code === 40 ||
            code >= 128;
        };

        var rewritePopoverOpenSelector = function(sel) {
          var len = sel.length;
          var out = '';
          var lastCopy = 0;
          var changed = false;
          var bracketDepth = 0;
          var i = 0;

          while (i < len) {
            var c = sel.charCodeAt(i);
            if (c === 92) {
              i += (i + 1 < len) ? 2 : 1;
              continue;
            }
            if (c === 34 || c === 39) {
              var q = c;
              i++;
              while (i < len) {
                var sc = sel.charCodeAt(i);
                if (sc === 92) {
                  i += (i + 1 < len) ? 2 : 1;
                  continue;
                }
                if (sc === q) {
                  i++;
                  break;
                }
                i++;
              }
              continue;
            }
            if (c === 47 && i + 1 < len && sel.charCodeAt(i + 1) === 42) {
              var endComment = sel.indexOf('*/', i + 2);
              i = (endComment === -1) ? len : (endComment + 2);
              continue;
            }
            if (c === 91) {
              bracketDepth++;
              i++;
              continue;
            }
            if (c === 93) {
              if (bracketDepth > 0) bracketDepth--;
              i++;
              continue;
            }
            if (c === 58) {
              if (i + 1 < len && sel.charCodeAt(i + 1) === 58) {
                i += 2;
                continue;
              }
              if (bracketDepth === 0 && i + 13 <= len && sel.slice(i + 1, i + 13).toLowerCase() === 'popover-open') {
                var nextIdx = i + 13;
                if (nextIdx >= len || !isPopoverIdentOrParen(sel.charCodeAt(nextIdx))) {
                  out += sel.slice(lastCopy, i) + '[data-jb-popover-open]';
                  lastCopy = nextIdx;
                  i = nextIdx;
                  changed = true;
                  continue;
                }
              }
            }
            i++;
          }
          return changed ? (out + sel.slice(lastCopy)) : null;
        };

        var wrapPopoverSelectorMethod = function(proto, methodName) {
          if (!proto || typeof proto[methodName] !== 'function') return;
          var orig = proto[methodName];
          if (orig.__jbPopoverOpenWrapped) return;
          var wrapped = function(selector) {
            try {
              return orig.apply(this, arguments);
            } catch (err) {
              if (!isSelectorSyntaxError(err) || arguments.length === 0) throw err;
              var selStr = (typeof selector === 'string') ? selector : String(selector);
              if (selStr.toLowerCase().indexOf(':popover-open') === -1) throw err;
              var rewritten = rewritePopoverOpenSelector(selStr);
              if (rewritten === null) throw err;
              try {
                return orig.call(this, rewritten);
              } catch (retryErr) {
                if (isSelectorSyntaxError(retryErr)) throw err;
                throw retryErr;
              }
            }
          };
          try {
            Object.defineProperty(wrapped, 'name', { value: methodName, configurable: true });
            Object.defineProperty(wrapped, 'length', { value: orig.length, configurable: true });
            Object.defineProperty(wrapped, '__jbPopoverOpenWrapped', { value: true, enumerable: false });
          } catch (_) {}
          try {
            Object.defineProperty(proto, methodName, {
              value: wrapped,
              writable: true,
              configurable: true,
              enumerable: true
            });
          } catch (_) {}
        };

        wrapPopoverSelectorMethod(Element.prototype, 'matches');
        wrapPopoverSelectorMethod(Element.prototype, 'webkitMatchesSelector');
        wrapPopoverSelectorMethod(Element.prototype, 'closest');
        wrapPopoverSelectorMethod(Element.prototype, 'querySelector');
        wrapPopoverSelectorMethod(Element.prototype, 'querySelectorAll');

        if (typeof Document === 'function' && Document.prototype) {
          wrapPopoverSelectorMethod(Document.prototype, 'querySelector');
          wrapPopoverSelectorMethod(Document.prototype, 'querySelectorAll');
        }
        if (typeof DocumentFragment === 'function' && DocumentFragment.prototype) {
          wrapPopoverSelectorMethod(DocumentFragment.prototype, 'querySelector');
          wrapPopoverSelectorMethod(DocumentFragment.prototype, 'querySelectorAll');
        }
        if (typeof ShadowRoot === 'function' && ShadowRoot.prototype) {
          wrapPopoverSelectorMethod(ShadowRoot.prototype, 'querySelector');
          wrapPopoverSelectorMethod(ShadowRoot.prototype, 'querySelectorAll');
        }
      }
    }
  }
})();
"""#

    // MARK: - Lightweight Gesture & Image Context Tracker (Zero Scroll Overhead)

    static let interactionHelperJavaScript: String = #"""
(function() {
  'use strict';
  if (window.__jbInteractionReady) return;
  window.__jbInteractionReady = true;
  window.__jbContextImgSrc = '';

  function recordImageContext(e) {
    var el = e && e.target;
    var found = '';
    for (var depth = 0; el && depth < 4; depth++, el = el.parentElement) {
      if (el.tagName === 'IMG') {
        found = el.currentSrc || el.src || '';
        if (found) break;
      }
    }
    window.__jbContextImgSrc = found;
  }

  document.addEventListener('touchstart', recordImageContext, { capture: true, passive: true });
  document.addEventListener('contextmenu', recordImageContext, { capture: true, passive: true });
})();
"""#

    static let inputContrastFixJavaScript: String = #"""
(function(){
  'use strict';
  if(window.__jbContrastFixInstalled)return;
  window.__jbContrastFixInstalled=true;
  var SKIP_TYPES={hidden:1,checkbox:1,radio:1,button:1,submit:1,reset:1,image:1,file:1,range:1,color:1};
  var patched=new WeakMap();
  var hasWeakRef=(typeof WeakRef==='function');
  var patchedRefs=[];
  var lastInputCheckAt=0;
  var lastFocusedInput=null;
  function derefEntry(entry){
    if(!entry)return null;
    return hasWeakRef?entry.deref():entry;
  }
  function prunePatchedRefs(){
    for(var i=patchedRefs.length-1;i>=0;i--){
      var el=derefEntry(patchedRefs[i]);
      if(!el||!el.isConnected)patchedRefs.splice(i,1);
    }
  }
  function isTextInput(el){
    if(!el||el.nodeType!==1)return false;
    var tag=el.tagName;
    if(tag==='TEXTAREA')return true;
    if(tag==='INPUT'){var t=(el.getAttribute('type')||'text').toLowerCase();return !SKIP_TYPES[t];}
    return false;
  }
  function parseColor(str){
    if(!str||typeof str!=='string')return null;
    str=str.trim().toLowerCase();
    if(str==='transparent')return{r:0,g:0,b:0,a:0};
    var m=str.match(/^rgba?\(([^)]+)\)$/);
    if(m){
      var body=m[1].trim();
      var alpha=1;
      var slash=body.split('/');
      if(slash.length===2){
        var aStr=slash[1].trim();
        alpha=aStr.endsWith('%')?parseFloat(aStr)/100:parseFloat(aStr);
        body=slash[0].trim();
      }
      var parts=body.indexOf(',')!==-1?body.split(','):body.split(/\s+/);
      if(parts.length<3)return null;
      var r=parseFloat(parts[0]),g=parseFloat(parts[1]),b=parseFloat(parts[2]);
      if(parts.length>=4&&slash.length===1){
        var a4=parts[3].trim();
        alpha=a4.endsWith('%')?parseFloat(a4)/100:parseFloat(a4);
      }
      if(isNaN(r)||isNaN(g)||isNaN(b)||isNaN(alpha))return null;
      return{r:Math.max(0,Math.min(255,r)),g:Math.max(0,Math.min(255,g)),b:Math.max(0,Math.min(255,b)),a:Math.max(0,Math.min(1,alpha))};
    }
    var srgb=str.match(/^color\(\s*srgb\s+([\d.e+-]+)\s+([\d.e+-]+)\s+([\d.e+-]+)(?:\s*\/\s*([\d.e+%-]+))?\s*\)$/);
    if(srgb){
      var a=1;
      if(srgb[4]!==undefined){a=srgb[4].endsWith('%')?parseFloat(srgb[4])/100:parseFloat(srgb[4]);}
      return{r:Math.max(0,Math.min(255,parseFloat(srgb[1])*255)),g:Math.max(0,Math.min(255,parseFloat(srgb[2])*255)),b:Math.max(0,Math.min(255,parseFloat(srgb[3])*255)),a:isNaN(a)?1:Math.max(0,Math.min(1,a))};
    }
    return null;
  }
  function compositeOver(fg,bg){
    var a=fg.a;
    return{r:fg.r*a+bg.r*(1-a),g:fg.g*a+bg.g*(1-a),b:fg.b*a+bg.b*(1-a),a:1};
  }
  function baseCanvasColor(){
    try{
      var isDark=window.matchMedia&&window.matchMedia('(prefers-color-scheme: dark)').matches;
      if(isDark&&document.documentElement){
        var cs=(getComputedStyle(document.documentElement).colorScheme||'').toLowerCase();
        if(cs.indexOf('dark')!==-1&&cs!=='only light')return{r:18,g:18,b:18,a:1};
      }
    }catch(_){}
    return{r:255,g:255,b:255,a:1};
  }
  function effectiveBackground(el){
    var layers=[],node=el,depth=0;
    while(node&&node.nodeType===1&&depth<32){
      var bg=parseColor(getComputedStyle(node).backgroundColor);
      if(bg&&bg.a>0.01){
        layers.push(bg);
        if(bg.a>=0.99)break;
      }
      var next=node.parentElement;
      if(!next&&node.getRootNode){var rn=node.getRootNode();if(rn&&rn.host)next=rn.host;}
      node=next;
      depth++;
    }
    var cur=(layers.length>0&&layers[layers.length-1].a>=0.99)?layers.pop():baseCanvasColor();
    for(var i=layers.length-1;i>=0;i--){cur=compositeOver(layers[i],cur);}
    return cur;
  }
  function luminance(c){
    function lin(v){v/=255;return v<=0.03928?v/12.92:Math.pow((v+0.055)/1.055,2.4);}
    return 0.2126*lin(c.r)+0.7152*lin(c.g)+0.0722*lin(c.b);
  }
  function contrastRatio(c1,c2){
    var l1=luminance(c1),l2=luminance(c2);
    return(Math.max(l1,l2)+0.05)/(Math.min(l1,l2)+0.05);
  }
  function restoreOriginal(el){
    var orig=patched.get(el);
    if(!orig)return;
    if(orig.color)el.style.setProperty('color',orig.color,orig.colorPrio);
    else el.style.removeProperty('color');
    if(orig.fill)el.style.setProperty('-webkit-text-fill-color',orig.fill,orig.fillPrio);
    else el.style.removeProperty('-webkit-text-fill-color');
    if(orig.caret)el.style.setProperty('caret-color',orig.caret,orig.caretPrio);
    else el.style.removeProperty('caret-color');
  }
  function saveOriginal(el){
    if(patched.has(el))return;
    patched.set(el,{
      color:el.style.getPropertyValue('color'),
      colorPrio:el.style.getPropertyPriority('color'),
      fill:el.style.getPropertyValue('-webkit-text-fill-color'),
      fillPrio:el.style.getPropertyPriority('-webkit-text-fill-color'),
      caret:el.style.getPropertyValue('caret-color'),
      caretPrio:el.style.getPropertyPriority('caret-color')
    });
    prunePatchedRefs();
    var maxRefs=hasWeakRef?16:8;
    var exists=false;
    for(var i=0;i<patchedRefs.length;i++){
      if(derefEntry(patchedRefs[i])===el){exists=true;break;}
    }
    if(!exists){
      if(patchedRefs.length>=maxRefs)patchedRefs.shift();
      patchedRefs.push(hasWeakRef?new WeakRef(el):el);
    }
  }
  function checkAndFix(el){
    try{
      if(!isTextInput(el))return;
      var wasPatched=patched.has(el);
      if(wasPatched)restoreOriginal(el);
      var cs=getComputedStyle(el);
      if(!cs||cs.display==='none'||cs.visibility==='hidden'){if(wasPatched)patched.delete(el);return;}
      var op=parseFloat(cs.opacity);
      if(!isNaN(op)&&op<0.05){if(wasPatched)patched.delete(el);return;}
      var fs=parseFloat(cs.fontSize);
      if(!isNaN(fs)&&fs<1){if(wasPatched)patched.delete(el);return;}
      var rect=el.getBoundingClientRect();
      if(rect.width<=2||rect.height<=2){if(wasPatched)patched.delete(el);return;}
      var rawColor=parseColor(cs.color);
      var rawFill=parseColor(cs.getPropertyValue('-webkit-text-fill-color'));
      if((rawColor&&rawColor.a<0.05)||(rawFill&&rawFill.a<0.05)){if(wasPatched)patched.delete(el);return;}
      var selfBg=parseColor(cs.backgroundColor);
      if((!selfBg||selfBg.a<0.05)&&cs.backgroundImage&&cs.backgroundImage!=='none'){if(wasPatched)patched.delete(el);return;}
      var fg=rawFill||rawColor;
      if(!fg){if(wasPatched)patched.delete(el);return;}
      var bg=effectiveBackground(el);
      var effFg=(fg.a<0.99)?compositeOver(fg,bg):fg;
      var ratio=contrastRatio(effFg,bg);
      if(ratio<2.6){
        saveOriginal(el);
        var target=luminance(bg)>0.35?'#111827':'#f8fafc';
        el.style.setProperty('color',target,'important');
        el.style.setProperty('-webkit-text-fill-color',target,'important');
        el.style.setProperty('caret-color',target,'important');
      }else if(wasPatched){
        patched.delete(el);
      }
    }catch(_){}
  }
  function eventTarget(ev){
    if(ev&&typeof ev.composedPath==='function'){var p=ev.composedPath();if(p&&p.length)return p[0];}
    return ev?ev.target:null;
  }
  document.addEventListener('focusin',function(ev){
    var t=eventTarget(ev);
    if(!isTextInput(t))return;
    lastFocusedInput=t;
    checkAndFix(t);
    requestAnimationFrame(function(){checkAndFix(t);});
  },true);
  document.addEventListener('input',function(ev){
    var t=eventTarget(ev);
    if(!isTextInput(t))return;
    if(patched.has(t)&&t===lastFocusedInput&&document.activeElement===t)return;
    var now=Date.now();
    if(now-lastInputCheckAt<300)return;
    lastInputCheckAt=now;
    checkAndFix(t);
  },true);
  document.addEventListener('change',function(ev){checkAndFix(eventTarget(ev));},true);
  document.addEventListener('blur',function(ev){
    var t=eventTarget(ev);
    if(lastFocusedInput===t)lastFocusedInput=null;
    if(isTextInput(t)&&patched.has(t)){checkAndFix(t);}
    prunePatchedRefs();
  },true);
  window.__jbRecheckInputs=function(){
    try{
      if(document.activeElement&&isTextInput(document.activeElement)){
        checkAndFix(document.activeElement);
      }
      for(var i=patchedRefs.length-1;i>=0;i--){
        var el=derefEntry(patchedRefs[i]);
        if(!el||!el.isConnected){patchedRefs.splice(i,1);continue;}
        checkAndFix(el);
      }
    }catch(_){}
  };
  try{
    var mq=window.matchMedia('(prefers-color-scheme: dark)');
    if(mq&&mq.addEventListener)mq.addEventListener('change',function(){setTimeout(window.__jbRecheckInputs,60);});
  }catch(_){}
})();
"""#

    // MARK: - Modern CSS Soft-Upgrade Engine (Tailwind v4 / CSS Nesting / light-dark() / @scope / Shadow DOM)

    static let cssCompatJavaScript: String = #"""
(function(__jbCSSToken) {
  'use strict';
  if (typeof window === 'undefined' || typeof document === 'undefined') return;
  if (window.__jbCSSCompatInstalled) return;
  try {
    Object.defineProperty(window, '__jbCSSCompatInstalled', { value: true, configurable: false, enumerable: false, writable: false });
  } catch (_) {
    window.__jbCSSCompatInstalled = true;
  }

  var cssBridgeHandler = (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.jbCSSFetch) || null;
  var cssBridgePost = (cssBridgeHandler && typeof cssBridgeHandler.postMessage === 'function')
    ? cssBridgeHandler.postMessage.bind(cssBridgeHandler)
    : null;

  // 1. Live engine capability detection (0 overhead on future iOS versions that support everything natively)
  var hasCSSSupports = typeof CSS !== 'undefined' && typeof CSS.supports === 'function';
  var hasLightDark = hasCSSSupports && CSS.supports('color', 'light-dark(#fff, #000)');
  var hasColorMix = hasCSSSupports && CSS.supports('color', 'color-mix(in srgb, #fff 100%, #000)');
  var hasScope = typeof window.CSSScopeRule !== 'undefined';
  var hasStartingStyle = typeof window.CSSStartingStyleRule !== 'undefined';
  var hasRelColorCurrent = hasCSSSupports && CSS.supports('color', 'rgb(from currentColor r g b / 0.5)');
  var hasPopoverOpen = hasCSSSupports && CSS.supports('selector(:popover-open)');
  var hasNesting = false;
  try {
    var probeDoc = document.implementation.createHTMLDocument('');
    var probeStyle = probeDoc.createElement('style');
    probeStyle.textContent = '.a{b{color:red}@media all{color:blue}z-index:3}';
    probeDoc.head.appendChild(probeStyle);
    var r0 = probeStyle.sheet && probeStyle.sheet.cssRules && probeStyle.sheet.cssRules[0];
    if (r0 && r0.cssRules && r0.cssRules.length === 2 && r0.style && r0.style.zIndex === '3') {
      hasNesting = true;
    }
  } catch (_) {}

  if (hasNesting && hasLightDark && hasScope && hasStartingStyle && hasRelColorCurrent && hasPopoverOpen) {
    return;
  }

  var preferDarkMedia = null;
  try {
    preferDarkMedia = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;
  } catch (_) {}

  var LEAF_AT_RE = /^@(?:-(?:webkit|moz|o|ms)-)?(?:keyframes|font-face|property|page|counter-style|font-palette-values|color-profile)\b/i;
  var COND_AT_RE = /^@(?:media|supports|container|layer|document)\b/i;

  function skipString(str, i) {
    var quote = str.charCodeAt(i);
    var len = str.length;
    i++;
    while (i < len) {
      var c = str.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === quote) return i + 1;
      i++;
    }
    return len;
  }

  function skipComment(str, i) {
    var end = str.indexOf('*/', i + 2);
    return end === -1 ? str.length : end + 2;
  }

  function findMatchingParen(str, openIdx) {
    var len = str.length;
    var depth = 1, i = openIdx + 1;
    while (i < len && depth > 0) {
      var c = str.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === 34 || c === 39) { i = skipString(str, i); continue; }
      if (c === 47 && str.charCodeAt(i + 1) === 42) { i = skipComment(str, i); continue; }
      if (c === 40) depth++;
      else if (c === 41) depth--;
      i++;
    }
    return depth === 0 ? i - 1 : -1;
  }

  function splitTopLevelCommas(str) {
    var parts = [];
    var len = str.length;
    var pDepth = 0, bDepth = 0, start = 0, i = 0;
    while (i < len) {
      var c = str.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === 34 || c === 39) { i = skipString(str, i); continue; }
      if (c === 47 && str.charCodeAt(i + 1) === 42) { i = skipComment(str, i); continue; }
      if (c === 40) pDepth++;
      else if (c === 41) { if (pDepth > 0) pDepth--; }
      else if (c === 91) bDepth++;
      else if (c === 93) { if (bDepth > 0) bDepth--; }
      else if (c === 44 && pDepth === 0 && bDepth === 0) {
        var s = str.slice(start, i).trim();
        if (s) parts.push(s);
        start = i + 1;
      }
      i++;
    }
    var tail = str.slice(start).trim();
    if (tail) parts.push(tail);
    return parts;
  }

  var didEmitLightDark = false;

  function mayNeedValueTransform(str) {
    if (!hasLightDark && (str.indexOf('light-dark(') !== -1 || str.indexOf('LIGHT-DARK(') !== -1)) return true;
    if (!hasRelColorCurrent && hasColorMix && str.indexOf('from ') !== -1) return true;
    return false;
  }

  function transformValues(val) {
    if (!val || !mayNeedValueTransform(val)) return val;
    var out = val;

    if (!hasLightDark && out.toLowerCase().indexOf('light-dark(') !== -1) {
      var res = '';
      var i = 0, lastCopy = 0;
      var len = out.length;
      while (i < len) {
        var c = out.charCodeAt(i);
        if (c === 92) { i += 2; continue; }
        if (c === 34 || c === 39) { i = skipString(out, i); continue; }
        if (c === 47 && out.charCodeAt(i + 1) === 42) { i = skipComment(out, i); continue; }
        if ((c === 108 || c === 76) && out.slice(i, i + 11).toLowerCase() === 'light-dark(') {
          var prev = i > 0 ? out.charCodeAt(i - 1) : 0;
          var isIdentPrev = (prev >= 48 && prev <= 57) || (prev >= 65 && prev <= 90) || (prev >= 97 && prev <= 122) || prev === 45 || prev === 95;
          if (!isIdentPrev) {
            var openIdx = i + 10;
            var closeIdx = findMatchingParen(out, openIdx);
            if (closeIdx !== -1) {
              var args = splitTopLevelCommas(out.slice(openIdx + 1, closeIdx));
              if (args.length === 2) {
                var a = transformValues(args[0]);
                var b = transformValues(args[1]);
                didEmitLightDark = true;
                res += out.slice(lastCopy, i);
                if (hasColorMix) {
                  res += 'color-mix(in srgb, ' + a + ' var(--jb-ld-pct, 100%), ' + b + ')';
                } else {
                  var isDarkNow = !!(preferDarkMedia && preferDarkMedia.matches);
                  res += isDarkNow ? b : a;
                }
                i = closeIdx + 1;
                lastCopy = i;
                continue;
              }
            }
          }
        }
        i++;
      }
      if (lastCopy > 0) out = res + out.slice(lastCopy);
    }

    if (!hasRelColorCurrent && hasColorMix && out.indexOf('from ') !== -1) {
      out = out.replace(/\b(?:rgba?|srgb|oklch|oklab|hsla?)\(\s*from\s+([^)\s]+)\s+(?:r\s+g\s+b|l\s+c\s+h|l\s+a\s+b|h\s+s\s+l)\s*\/\s*([^)]+)\)/gi, function(_, origin, alpha) {
        var a = alpha.trim();
        if (a.endsWith('%')) return 'color-mix(in srgb, ' + origin + ' ' + a + ', transparent)';
        var num = parseFloat(a);
        if (!Number.isNaN(num)) {
          var pct = Math.max(0, Math.min(100, +(num * 100).toFixed(3)));
          return 'color-mix(in srgb, ' + origin + ' ' + pct + '%, transparent)';
        }
        return 'color-mix(in srgb, ' + origin + ' calc(' + a + ' * 100%), transparent)';
      });
    }

    return out;
  }

  function hasUnescapedAmpersand(sel) {
    var len = sel.length;
    var i = 0;
    while (i < len) {
      var c = sel.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === 34 || c === 39) { i = skipString(sel, i); continue; }
      if (c === 38) return true;
      i++;
    }
    return false;
  }

  function hasPseudoElement(sel) {
    var len = sel.length;
    var pDepth = 0, bDepth = 0, i = 0;
    while (i < len) {
      var c = sel.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === 34 || c === 39) { i = skipString(sel, i); continue; }
      if (c === 40) pDepth++;
      else if (c === 41 && pDepth > 0) pDepth--;
      else if (c === 91) bDepth++;
      else if (c === 93 && bDepth > 0) bDepth--;
      else if (c === 58 && sel.charCodeAt(i + 1) === 58 && pDepth === 0 && bDepth === 0) return true;
      i++;
    }
    return false;
  }

  function hasUnescapedTopLevelCombinator(sel) {
    var len = sel.length;
    var pDepth = 0, bDepth = 0, i = 0;
    while (i < len) {
      var c = sel.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === 34 || c === 39) { i = skipString(sel, i); continue; }
      if (c === 40) pDepth++;
      else if (c === 41 && pDepth > 0) pDepth--;
      else if (c === 91) bDepth++;
      else if (c === 93 && bDepth > 0) bDepth--;
      else if (pDepth === 0 && bDepth === 0 && (c === 32 || c === 62 || c === 43 || c === 126)) return true;
      i++;
    }
    return false;
  }

  function resolveSinglePair(par, ch, parComplex) {
    if (hasUnescapedAmpersand(ch)) {
      var res = '';
      var len = ch.length;
      var i = 0;
      while (i < len) {
        var c = ch.charCodeAt(i);
        if (c === 92) { res += ch.slice(i, i + 2); i += 2; continue; }
        if (c === 34 || c === 39) { var nx = skipString(ch, i); res += ch.slice(i, nx); i = nx; continue; }
        if (c === 38) {
          var prev = i > 0 ? ch.charCodeAt(i - 1) : 0;
          var prevIsIdent = (prev >= 48 && prev <= 57) || (prev >= 65 && prev <= 90) || (prev >= 97 && prev <= 122) || prev === 45 || prev === 95 || prev === 41 || prev === 93;
          var needIs = (prevIsIdent && /^[a-zA-Z*]/.test(par)) || (i > 0 && parComplex && ch.slice(0, i).trim().length > 0 && ch[0] !== ':');
          res += needIs ? (':is(' + par + ')') : par;
          i++;
          continue;
        }
        res += ch[i++];
      }
      return res;
    }
    return par + ' ' + ch;
  }

  function resolveSelectors(parentSel, childSel) {
    if (!parentSel) return childSel.trim();
    var parents = splitTopLevelCommas(parentSel);
    var children = splitTopLevelCommas(childSel);
    var anyPseudo = parents.some(hasPseudoElement) || children.some(hasPseudoElement);

    if (parents.length > 1 && !anyPseudo) {
      var wrappedParent = ':is(' + parents.join(', ') + ')';
      var mapped = [];
      for (var k = 0; k < children.length; k++) {
        mapped.push(resolveSinglePair(wrappedParent, children[k], false));
      }
      return mapped.join(', ');
    }

    var out = [];
    for (var p = 0; p < parents.length; p++) {
      var par = parents[p];
      var parComplex = !anyPseudo && hasUnescapedTopLevelCombinator(par);
      for (var c = 0; c < children.length; c++) {
        out.push(resolveSinglePair(par, children[c], parComplex));
      }
    }
    return out.join(', ');
  }

  function isPopoverIdentOrParenCSS(code) {
    return (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code === 45 ||
      code === 95 ||
      code === 92 ||
      code === 40 ||
      code >= 128;
  }

  function rewriteAuthorPopoverOpen(sel) {
    if (hasPopoverOpen || !sel || sel.toLowerCase().indexOf(':popover-open') === -1) return sel;
    var len = sel.length;
    var out = '';
    var lastCopy = 0;
    var changed = false;
    var bDepth = 0;
    var i = 0;
    while (i < len) {
      var c = sel.charCodeAt(i);
      if (c === 92) { i += (i + 1 < len) ? 2 : 1; continue; }
      if (c === 34 || c === 39) { i = skipString(sel, i); continue; }
      if (c === 47 && i + 1 < len && sel.charCodeAt(i + 1) === 42) { i = skipComment(sel, i); continue; }
      if (c === 91) { bDepth++; i++; continue; }
      if (c === 93) { if (bDepth > 0) bDepth--; i++; continue; }
      if (c === 58) {
        if (i + 1 < len && sel.charCodeAt(i + 1) === 58) { i += 2; continue; }
        if (bDepth === 0 && i + 13 <= len && sel.slice(i + 1, i + 13).toLowerCase() === 'popover-open') {
          var nextIdx = i + 13;
          if (nextIdx >= len || !isPopoverIdentOrParenCSS(sel.charCodeAt(nextIdx))) {
            out += sel.slice(lastCopy, i) + '[data-jb-popover-open]';
            lastCopy = nextIdx;
            i = nextIdx;
            changed = true;
            continue;
          }
        }
      }
      i++;
    }
    return changed ? (out + sel.slice(lastCopy)) : sel;
  }

  function hasUnescapedPopoverOpenCSS(css) {
    if (hasPopoverOpen || !css || css.toLowerCase().indexOf(':popover-open') === -1) return false;
    var len = css.length;
    var bDepth = 0;
    var i = 0;
    while (i < len) {
      var c = css.charCodeAt(i);
      if (c === 92) { i += (i + 1 < len) ? 2 : 1; continue; }
      if (c === 34 || c === 39) { i = skipString(css, i); continue; }
      if (c === 47 && i + 1 < len && css.charCodeAt(i + 1) === 42) { i = skipComment(css, i); continue; }
      if (c === 91) { bDepth++; i++; continue; }
      if (c === 93) { if (bDepth > 0) bDepth--; i++; continue; }
      if (c === 58) {
        if (i + 1 < len && css.charCodeAt(i + 1) === 58) { i += 2; continue; }
        if (bDepth === 0 && i + 13 <= len && css.slice(i + 1, i + 13).toLowerCase() === 'popover-open') {
          var nextIdx = i + 13;
          if (nextIdx >= len || !isPopoverIdentOrParenCSS(css.charCodeAt(nextIdx))) {
            return true;
          }
        }
      }
      i++;
    }
    return false;
  }

  function quickNeedsTranspile(css) {
    if (!css || css.length < 4) return false;
    if (!hasLightDark && (css.indexOf('light-dark(') !== -1 || css.indexOf('LIGHT-DARK(') !== -1)) return true;
    if (!hasScope && css.indexOf('@scope') !== -1) return true;
    if (!hasStartingStyle && css.indexOf('@starting-style') !== -1) return true;
    if (!hasRelColorCurrent && hasColorMix && css.indexOf('from ') !== -1 && /\b(?:rgba?|srgb|oklch|oklab|hsla?)\(\s*from\s+/i.test(css)) return true;
    if (!hasPopoverOpen && hasUnescapedPopoverOpenCSS(css)) return true;
    if (!hasNesting) {
      var len = css.length;
      var pDepth = 0, bDepth = 0, i = 0, tokenStart = 0;
      var stack = [];
      while (i < len) {
        var c = css.charCodeAt(i);
        if (c === 92) { i += 2; continue; }
        if (c === 34 || c === 39) { i = skipString(css, i); continue; }
        if (c === 47 && css.charCodeAt(i + 1) === 42) { i = skipComment(css, i); continue; }
        if (c === 40) { pDepth++; i++; continue; }
        if (c === 41) { if (pDepth > 0) pDepth--; i++; continue; }
        if (c === 91) { bDepth++; i++; continue; }
        if (c === 93) { if (bDepth > 0) bDepth--; i++; continue; }
        if (pDepth === 0 && bDepth === 0) {
          if (c === 59) { tokenStart = i + 1; i++; continue; }
          if (c === 123) {
            var top = stack.length > 0 ? stack[stack.length - 1] : -1;
            if (top === 2) return true;
            if (top === 1) { stack.push(1); tokenStart = i + 1; i++; continue; }
            var s = tokenStart;
            while (s < i) {
              var sc = css.charCodeAt(s);
              if (sc <= 32) { s++; continue; }
              if (sc === 47 && css.charCodeAt(s + 1) === 42) { s = skipComment(css, s); continue; }
              break;
            }
            if (s < i && css.charCodeAt(s) === 64) {
              var prel = css.slice(s, i).trim();
              stack.push(LEAF_AT_RE.test(prel) ? 1 : 0);
            } else {
              stack.push(2);
            }
            tokenStart = i + 1;
            i++;
            continue;
          }
          if (c === 125) {
            if (stack.length > 0) stack.pop();
            tokenStart = i + 1;
            i++;
            continue;
          }
        }
        i++;
      }
    }
    return false;
  }

  function parseItems(css) {
    var items = [];
    var len = css.length;
    var pDepth = 0, bDepth = 0, tokenStart = 0, i = 0;

    while (i < len) {
      var c = css.charCodeAt(i);
      if (c === 92) { i += 2; continue; }
      if (c === 34 || c === 39) { i = skipString(css, i); continue; }
      if (c === 47 && css.charCodeAt(i + 1) === 42) { i = skipComment(css, i); continue; }
      if (c === 40) { pDepth++; i++; continue; }
      if (c === 41) { if (pDepth > 0) pDepth--; i++; continue; }
      if (c === 91) { bDepth++; i++; continue; }
      if (c === 93) { if (bDepth > 0) bDepth--; i++; continue; }

      if (pDepth === 0 && bDepth === 0) {
        if (c === 59) {
          var stmt = css.slice(tokenStart, i).trim();
          if (stmt) items.push({ type: 0, text: stmt });
          tokenStart = i + 1;
          i++;
          continue;
        }
        if (c === 123) {
          var prelude = css.slice(tokenStart, i).trim();
          var braceDepth = 1, j = i + 1, ip = 0, ib = 0, hasInnerBrace = false;
          while (j < len && braceDepth > 0) {
            var cc = css.charCodeAt(j);
            if (cc === 92) { j += 2; continue; }
            if (cc === 34 || cc === 39) { j = skipString(css, j); continue; }
            if (cc === 47 && css.charCodeAt(j + 1) === 42) { j = skipComment(css, j); continue; }
            if (cc === 40) ip++;
            else if (cc === 41 && ip > 0) ip--;
            else if (cc === 91) ib++;
            else if (cc === 93 && ib > 0) ib--;
            else if (ip === 0 && ib === 0) {
              if (cc === 123) { braceDepth++; hasInnerBrace = true; }
              else if (cc === 125) braceDepth--;
            }
            j++;
          }
          var bodyEnd = braceDepth === 0 ? j - 1 : len;
          items.push({ type: 1, prelude: prelude, body: css.slice(i + 1, bodyEnd), hasInnerBrace: hasInnerBrace });
          tokenStart = j;
          i = j;
          continue;
        }
      }
      i++;
    }
    var rem = css.slice(tokenStart).trim();
    if (rem) {
      var cleaned = rem.replace(/\/\*[\s\S]*?\*\//g, '').trim();
      if (cleaned) items.push({ type: 0, text: rem });
    }
    return items;
  }

  function wrapAt(atWrappers, content) {
    var res = content;
    for (var i = atWrappers.length - 1; i >= 0; i--) {
      res = atWrappers[i] + '{' + res + '}';
    }
    return res;
  }

  function emitRuleList(css, parentSel, atWrappers, out) {
    var items = parseItems(css);
    var directDecls = [];

    for (var i = 0; i < items.length; i++) {
      var it = items[i];
      if (it.type === 0) {
        if (!parentSel && it.text.charCodeAt(0) === 64) {
          out.push(wrapAt(atWrappers, it.text + ';'));
        } else {
          directDecls.push(transformValues(it.text));
        }
      }
    }

    if (directDecls.length > 0 && parentSel) {
      out.push(wrapAt(atWrappers, parentSel + '{' + directDecls.join(';') + ';}'));
      directDecls.length = 0;
    }

    for (var b = 0; b < items.length; b++) {
      var blk = items[b];
      if (blk.type !== 1) continue;
      var prel = blk.prelude;
      if (prel.indexOf('/*') !== -1) prel = prel.replace(/\/\*[\s\S]*?\*\//g, '').trim();
      if (!prel) continue;

      if (!blk.hasInnerBrace && prel.charCodeAt(0) !== 64) {
        var sel = rewriteAuthorPopoverOpen(parentSel ? resolveSelectors(parentSel, prel) : prel);
        out.push(wrapAt(atWrappers, sel + '{' + transformValues(blk.body) + '}'));
        continue;
      }

      if (prel.charCodeAt(0) === 64) {
        if (LEAF_AT_RE.test(prel)) {
          out.push(wrapAt(atWrappers, prel + '{' + transformValues(blk.body) + '}'));
          continue;
        }
        if (/^@starting-style\b/i.test(prel)) {
          if (hasStartingStyle) {
            var innerStart = [];
            emitRuleList(blk.body, parentSel, [], innerStart);
            if (innerStart.length) out.push(wrapAt(atWrappers.concat([prel]), innerStart.join('\n')));
          }
          continue;
        }
        if (/^@scope\b/i.test(prel) && !hasScope) {
          var openP = prel.indexOf('(');
          var scopeRoot = '';
          if (openP !== -1) {
            var closeP = findMatchingParen(prel, openP);
            if (closeP !== -1) scopeRoot = prel.slice(openP + 1, closeP).trim();
          }
          var scopeBody = blk.body.replace(/:scope\b/g, '&');
          var nextSel = scopeRoot ? resolveSelectors(parentSel, ':where(' + scopeRoot + ')') : (parentSel || ':root');
          emitRuleList(scopeBody, nextSel, atWrappers, out);
          continue;
        }
        if (COND_AT_RE.test(prel)) {
          if (!parentSel) {
            if (!blk.hasInnerBrace) {
              out.push(wrapAt(atWrappers, prel + '{' + transformValues(blk.body) + '}'));
            } else {
              var innerCond = [];
              emitRuleList(blk.body, null, [], innerCond);
              out.push(wrapAt(atWrappers, prel + '{' + innerCond.join('\n') + '}'));
            }
          } else {
            emitRuleList(blk.body, parentSel, atWrappers.concat([prel]), out);
          }
          continue;
        }
        out.push(wrapAt(atWrappers, prel + '{' + transformValues(blk.body) + '}'));
        continue;
      }

      var resolvedSel = rewriteAuthorPopoverOpen(resolveSelectors(parentSel, prel));
      emitRuleList(blk.body, resolvedSel, atWrappers, out);
    }
  }

  function transpileCSS(css) {
    if (typeof css !== 'string' || !quickNeedsTranspile(css)) return null;
    var out = [];
    emitRuleList(css, null, [], out);
    if (didEmitLightDark) ensureLightDarkVars();
    return out.join('\n');
  }

  function rebaseRelativeURLs(css, baseURL) {
    if (!baseURL || (css.indexOf('url(') === -1 && css.indexOf('URL(') === -1)) return css;
    return css.replace(/\burl\(\s*(['"]?)([^'")]+)\1\s*\)/gi, function(m, q, rawUrl) {
      var u = rawUrl.trim();
      if (!u || u.charAt(0) === '#' || /^(?:data:|blob:|https?:|\/\/)/i.test(u)) return m;
      try {
        var abs = new URL(u, baseURL).href;
        return 'url(' + (q || '"') + abs + (q || '"') + ')';
      } catch (_) {
        return m;
      }
    });
  }

  // 2. Reactive --jb-ld-pct variable synchronization for light-dark()
  var varsInjected = false;
  var LD_VARS_CSS =
    ':root,:host,.light,.light-theme,.vscode-light,[data-theme="light"],[data-color-scheme="light"],[data-color-mode="light"]{--jb-ld-pct:100%;}' +
    '@media (prefers-color-scheme:dark){:root:not(.light):not(.light-theme):not(.vscode-light):not([data-theme="light"]):not([data-color-scheme="light"]):not([data-color-mode="light"]),:host{--jb-ld-pct:0%;}}' +
    'html:has(>body.dark-theme),html:has(>body.dark),html:has(>body.vscode-dark),.dark,.dark-theme,.vscode-dark,[data-theme="dark"],[data-color-scheme="dark"],[data-color-mode="dark"]{--jb-ld-pct:0%;}' +
    'html:has(>body.light-theme),html:has(>body.light),html:has(>body.vscode-light){--jb-ld-pct:100%;}';

  function findPageNonce() {
    try {
      var el = document.querySelector('style[nonce],link[nonce],script[nonce]');
      if (el) return el.nonce || el.getAttribute('nonce') || '';
    } catch (_) {}
    return '';
  }

  function syncExplicitColorScheme() {
    if (!didEmitLightDark || !hasColorMix) return;
    try {
      var docEl = document.documentElement;
      if (!docEl) return;
      var body = document.body;
      var bodyCS = body ? (getComputedStyle(body).colorScheme || '').trim().toLowerCase() : '';
      var rootCS = (getComputedStyle(docEl).colorScheme || '').trim().toLowerCase();
      var eff = (bodyCS && bodyCS !== 'normal') ? bodyCS : rootCS;
      if (eff === 'dark' || eff === 'only dark') {
        docEl.style.setProperty('--jb-ld-pct', '0%');
      } else if (eff === 'light' || eff === 'only light') {
        docEl.style.setProperty('--jb-ld-pct', '100%');
      } else {
        docEl.style.removeProperty('--jb-ld-pct');
      }
    } catch (_) {}
  }

  var inlineStyleBlockedByCSP = false;

  function ensureLightDarkVars() {
    if (!hasColorMix || inlineStyleBlockedByCSP) return;
    if (!varsInjected) {
      var target = document.head || document.documentElement;
      if (!target) return;
      varsInjected = true;
      try {
        var st = document.createElement('style');
        st.setAttribute('data-jb-compat-vars', '1');
        var n = findPageNonce();
        if (n) st.nonce = n;
        st.textContent = LD_VARS_CSS;
        target.insertBefore(st, target.firstChild);
        if (!st.sheet) {
          if (st.parentNode) st.parentNode.removeChild(st);
          if (n || document.readyState !== 'loading') {
            inlineStyleBlockedByCSP = true;
          } else {
            varsInjected = false;
          }
          return;
        }
      } catch (_) {}
    }
    syncExplicitColorScheme();
    observeThemeTargets();
  }

  // 3. Process <style> and <link rel="stylesheet"> elements (head-only, zero DOM monkey-patches)
  var rewrittenTextByStyle = new WeakMap();
  var processedLinks = new WeakSet();
  var linkToReplacement = new WeakMap();
  var fetchedHrefs = Object.create(null);

  function cssFingerprint(s) {
    var h = 2166136261;
    for (var i = 0; i < s.length; i++) {
      h ^= s.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return s.length + ':' + (h >>> 0).toString(36);
  }

  function processStyleElement(styleEl) {
    if (!styleEl || styleEl.hasAttribute('data-jb-compat-vars') || styleEl.hasAttribute('data-jb-compat-link') || styleEl.hasAttribute('data-jb-compat-popover')) return;
    var raw = styleEl.textContent;
    if (!raw) return;
    var rawFp = cssFingerprint(raw);
    if (rewrittenTextByStyle.get(styleEl) === rawFp) return;
    var transpiled = transpileCSS(raw);
    if (transpiled !== null && transpiled !== raw) {
      rewrittenTextByStyle.set(styleEl, cssFingerprint(transpiled));
      styleEl.textContent = transpiled;
    } else {
      rewrittenTextByStyle.set(styleEl, rawFp);
    }
  }

  // Native fallback bridge for cross-origin <link rel="stylesheet"> without CORS headers
  var pendingCSSFetches = Object.create(null);
  var nextFetchId = 1;
  try {
    Object.defineProperty(window, '__jbResolveCSSFetch', {
      value: function(id, cssText) {
        var cb = pendingCSSFetches[id];
        if (cb) {
          delete pendingCSSFetches[id];
          cb(typeof cssText === 'string' ? cssText : null);
        }
      },
      configurable: false,
      enumerable: false,
      writable: false
    });
  } catch (_) {}

  function fetchExternalStylesheet(href, done) {
    var isSameOrigin = false;
    try {
      isSameOrigin = (new URL(href, location.href).origin === location.origin);
    } catch (_) {}

    var fetchOpts = isSameOrigin
      ? { credentials: 'same-origin', cache: 'force-cache' }
      : { mode: 'cors', credentials: 'omit', cache: 'force-cache' };

    if (typeof window.fetch === 'function') {
      window.fetch(href, fetchOpts).then(function(resp) {
        if (!resp || !resp.ok) throw new Error('HTTP ' + (resp ? resp.status : 0));
        return resp.text();
      }).then(function(txt) {
        done(txt);
      }).catch(function() {
        try {
          if (cssBridgePost) {
            var reqId = 'css_' + (nextFetchId++);
            pendingCSSFetches[reqId] = done;
            setTimeout(function() {
              if (pendingCSSFetches[reqId]) {
                delete pendingCSSFetches[reqId];
                done(null);
              }
            }, 8000);
            cssBridgePost({ id: reqId, url: href, token: __jbCSSToken });
            return;
          }
        } catch (_) {}
        done(null);
      });
    } else {
      done(null);
    }
  }

  function processLinkElement(linkEl) {
    if (!linkEl || inlineStyleBlockedByCSP || processedLinks.has(linkEl)) return;
    if (linkEl.disabled) return;
    var rel = (linkEl.getAttribute('rel') || '').toLowerCase();
    if (rel.indexOf('stylesheet') === -1 || rel.indexOf('preload') !== -1 || rel.indexOf('alternate') !== -1) return;
    var mediaAttr = (linkEl.getAttribute('media') || '').trim().toLowerCase();
    if (mediaAttr === 'print') return;
    var href = linkEl.href;
    if (!href || !/^https?:\/\//i.test(href)) return;
    // Skip pure Google/Adobe webfont CSS endpoints that never use CSS Nesting or light-dark()
    if (/^https:\/\/fonts\.googleapis\.com\//i.test(href) || /^https:\/\/use\.typekit\.net\//i.test(href)) return;
    if (fetchedHrefs[href]) return;
    fetchedHrefs[href] = 1;

    processedLinks.add(linkEl);
    fetchExternalStylesheet(href, function(rawCSS) {
      if (!linkEl.isConnected) {
        if (fetchedHrefs[href]) delete fetchedHrefs[href];
        return;
      }
      if (!rawCSS || inlineStyleBlockedByCSP) return;
      try {
        var transpiled = transpileCSS(rawCSS);
        if (transpiled !== null) {
          var rebased = rebaseRelativeURLs(transpiled, href);
          if (!rebased) return;
          var replacement = document.createElement('style');
          replacement.setAttribute('data-jb-compat-link', href);
          var nonce = linkEl.nonce || linkEl.getAttribute('nonce') || findPageNonce();
          if (nonce) replacement.nonce = nonce;
          var media = linkEl.getAttribute('media');
          if (media) replacement.setAttribute('media', media);
          replacement.textContent = rebased;
          if (linkEl.parentNode) {
            linkEl.parentNode.insertBefore(replacement, linkEl.nextSibling);
            if (replacement.sheet) {
              linkToReplacement.set(linkEl, replacement);
              linkEl.disabled = true;
            } else {
              if (replacement.parentNode) replacement.parentNode.removeChild(replacement);
              if (nonce || document.readyState !== 'loading') {
                inlineStyleBlockedByCSP = true;
              }
            }
          }
        }
      } catch (_) {}
    });
  }

  function cleanupRemovedHeadChild(node) {
    if (!node || node.nodeType !== 1 || node.tagName !== 'LINK') return;
    var rep = linkToReplacement.get(node);
    if (rep) {
      linkToReplacement.delete(node);
      if (rep.parentNode) {
        try { rep.parentNode.removeChild(rep); } catch (_) {}
      }
    }
    var href = node.href || node.getAttribute('href') || '';
    if (href && fetchedHrefs[href]) {
      delete fetchedHrefs[href];
    }
  }

  function processHeadChild(node) {
    if (!node || node.nodeType !== 1) return;
    var tag = node.tagName;
    if (tag === 'STYLE') {
      processStyleElement(node);
    } else if (tag === 'LINK') {
      processLinkElement(node);
    }
  }

  function scanHead(head) {
    if (!head || !head.children) return;
    var children = head.children;
    for (var i = 0; i < children.length; i++) {
      processHeadChild(children[i]);
    }
  }

  // 4. Constructable Stylesheets (Lit / Web Components) & CSSOM insertRule (Emotion / Styled-Components)
  if (typeof CSSStyleSheet !== 'undefined' && CSSStyleSheet.prototype) {
    var sp = CSSStyleSheet.prototype;
    if (typeof sp.replaceSync === 'function') {
      var origReplaceSync = sp.replaceSync;
      sp.replaceSync = function(text) {
        var next = text;
        try {
          if (typeof text === 'string') {
            var tr = transpileCSS(text);
            if (tr !== null) next = tr;
          }
        } catch (_) {}
        return origReplaceSync.call(this, next);
      };
    }
    if (typeof sp.replace === 'function') {
      var origReplace = sp.replace;
      sp.replace = function(text) {
        var next = text;
        try {
          if (typeof text === 'string') {
            var tr = transpileCSS(text);
            if (tr !== null) next = tr;
          }
        } catch (_) {}
        return origReplace.call(this, next);
      };
    }
    if (typeof sp.insertRule === 'function') {
      var origInsertRule = sp.insertRule;
      sp.insertRule = function(rule, index) {
        if (typeof rule === 'string' &&
            (rule.indexOf('{') !== -1 || rule.indexOf('light-dark(') !== -1 || rule.indexOf('from ') !== -1) &&
            quickNeedsTranspile(rule)) {
          try {
            var out = [];
            emitRuleList(rule, null, [], out);
            if (didEmitLightDark) ensureLightDarkVars();
            if (out.length === 1) {
              return index !== undefined ? origInsertRule.call(this, out[0], index) : origInsertRule.call(this, out[0]);
            } else if (out.length > 1) {
              var hasNonMediaAt = false;
              for (var oi = 0; oi < out.length; oi++) {
                if (/^@(?:import|charset|namespace|layer)\b/i.test(out[oi].trim())) {
                  hasNonMediaAt = true;
                  break;
                }
              }
              if (!hasNonMediaAt) {
                var grouped = '@media all{' + out.join('\n') + '}';
                return index !== undefined ? origInsertRule.call(this, grouped, index) : origInsertRule.call(this, grouped);
              }
              var firstIdx = -1;
              var curIdx = (index !== undefined) ? index : 0;
              for (var si = 0; si < out.length; si++) {
                var insIdx = origInsertRule.call(this, out[si], curIdx);
                if (firstIdx === -1) firstIdx = insIdx;
                curIdx = insIdx + 1;
              }
              return firstIdx >= 0 ? firstIdx : 0;
            }
          } catch (_) {}
        }
        return index !== undefined ? origInsertRule.call(this, rule, index) : origInsertRule.call(this, rule);
      };
    }
  }

  // 5. Head-only direct-child observer (0 fires on <body> streaming/scroll) + lazy theme observer
  var themeObservedTargets = new WeakSet();
  var themeSyncTimer = 0;

  function scheduleThemeSync() {
    if (themeSyncTimer) clearTimeout(themeSyncTimer);
    themeSyncTimer = setTimeout(function() {
      themeSyncTimer = 0;
      syncExplicitColorScheme();
    }, 120);
  }

  function observeThemeTargets() {
    if (!didEmitLightDark || typeof MutationObserver === 'undefined') return;
    var targets = [document.documentElement, document.body];
    for (var i = 0; i < targets.length; i++) {
      var target = targets[i];
      if (!target || themeObservedTargets.has(target)) continue;
      themeObservedTargets.add(target);
      try {
        var tmo = new MutationObserver(function() {
          scheduleThemeSync();
        });
        tmo.observe(target, {
          attributes: true,
          subtree: false,
          attributeFilter: ['class', 'style', 'data-theme', 'data-color-scheme', 'data-color-mode']
        });
      } catch (_) {}
    }
  }

  var headObserved = false;
  function observeHead(head) {
    if (headObserved || !head || typeof MutationObserver === 'undefined') return;
    headObserved = true;
    var hmo = new MutationObserver(function(mutations) {
      for (var i = 0; i < mutations.length; i++) {
        var removed = mutations[i].removedNodes;
        for (var r = 0; r < removed.length; r++) {
          cleanupRemovedHeadChild(removed[r]);
        }
        var added = mutations[i].addedNodes;
        for (var j = 0; j < added.length; j++) {
          processHeadChild(added[j]);
        }
      }
    });
    try {
      hmo.observe(head, {
        childList: true,
        subtree: false
      });
    } catch (_) {}
  }

  function tryBindHead() {
    if (document.head) {
      scanHead(document.head);
      observeHead(document.head);
      return true;
    }
    return false;
  }

  if (!tryBindHead() && typeof MutationObserver !== 'undefined') {
    var bootTarget = document.documentElement || document;
    var bootMo = new MutationObserver(function() {
      if (tryBindHead()) {
        bootMo.disconnect();
      } else if (document.documentElement && bootTarget !== document.documentElement) {
        bootMo.disconnect();
        bootTarget = document.documentElement;
        try { bootMo.observe(bootTarget, { childList: true, subtree: false }); } catch (_) {}
      }
    });
    try { bootMo.observe(bootTarget, { childList: true, subtree: false }); } catch (_) {}
  }

  document.addEventListener('DOMContentLoaded', function() {
    tryBindHead();
    if (didEmitLightDark) {
      ensureLightDarkVars();
      observeThemeTargets();
      syncExplicitColorScheme();
    }
  }, { once: true });
})("__JB_CSS_FETCH_TOKEN__");
"""#

    static func makeDiagnosticUserScript() -> WKUserScript {
        return WKUserScript(
            source: diagnosticJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    private static let diagnosticJavaScript = #"""
(() => {
  'use strict';
  if (window.__jbDiagInstalled) return;
  window.__jbDiagInstalled = true;

  var sent = 0;
  var maxCount = 32;
  var dedupWindowMs = 5000;
  var recentByKey = Object.create(null);
  var frameTag = 'top';
  try {
    frameTag = (window === window.top) ? 'top' : 'sub';
  } catch (_) {
    frameTag = 'sub';
  }

  function sanitizeSource(raw) {
    try {
      if (!raw || typeof raw !== 'string') return '';
      if (/^(https?:)?\/\//i.test(raw)) {
        var u = new URL(raw, location.href);
        return (u.host || '') + (u.pathname || '/');
      }
      var qIdx = raw.indexOf('?');
      return qIdx >= 0 ? raw.slice(0, qIdx) : raw;
    } catch (_) {
      return '';
    }
  }

  function sanitizeStack(raw) {
    try {
      if (!raw || typeof raw !== 'string') return '';
      var lines = raw.split(/\r?\n/);
      var out = [];
      for (var i = 0; i < lines.length && out.length < 2; i++) {
        var ln = lines[i].trim();
        if (!ln) continue;
        ln = ln.replace(/https?:\/\/[^\s)]+/gi, function(m) {
          return m.replace(/\?[^:)\s]*/, '');
        });
        out.push(ln);
      }
      return out.join(' | ').slice(0, 160);
    } catch (_) {
      return '';
    }
  }

  function postDiag(kind, msg, src, line, col, stack) {
    try {
      if (sent >= maxCount) return;
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.jbDiag;
      if (!handler) return;
      var safeKind = String(kind || 'error');
      var text = String(msg || '').slice(0, 240);
      var now = Date.now();
      var dedupKey = safeKind + '|' + text;
      var prevAt = recentByKey[dedupKey];
      if (typeof prevAt === 'number' && (now - prevAt) < dedupWindowMs) {
        return;
      }
      recentByKey[dedupKey] = now;
      sent += 1;
      var payload = {
        kind: safeKind,
        msg: text,
        src: sanitizeSource(src),
        line: Number(line) || 0,
        col: Number(col) || 0,
        frame: frameTag
      };
      var safeStack = sanitizeStack(stack);
      if (safeStack) payload.stack = safeStack;
      handler.postMessage(payload);
    } catch (_) {}
  }

  function isErrorReportURL(rawURL) {
    try {
      if (!rawURL || typeof rawURL !== 'string') return false;
      var u = new URL(rawURL, location.href);
      var p = (u.pathname || '').toLowerCase();
      return p.indexOf('/browser/errors') !== -1
        || p.indexOf('/_private/browser/errors') !== -1
        || p.indexOf('failbot') !== -1
        || p.indexOf('sentry') !== -1
        || p.indexOf('bugsnag') !== -1
        || /(?:^|\/)errors?(?:\/|$)/.test(p);
    } catch (_) {
      return false;
    }
  }

  function extractReportedErrorSummary(obj) {
    if (!obj || typeof obj !== 'object') return null;
    var errObj = null;
    if (obj.error && typeof obj.error === 'object') {
      errObj = obj.error;
    } else if (Array.isArray(obj.errors) && obj.errors.length > 0 && typeof obj.errors[0] === 'object') {
      errObj = obj.errors[0];
    } else if (obj.exception && Array.isArray(obj.exception.values) && obj.exception.values.length > 0) {
      errObj = obj.exception.values[0];
    } else if (obj.type || obj.name || obj.value || obj.message) {
      errObj = obj;
    }
    if (!errObj) return null;
    var errType = String(errObj.type || errObj.name || '').trim();
    var errVal = String(errObj.value || errObj.message || '').trim();
    var summary = errType && errVal ? (errType + ': ' + errVal) : (errVal || errType);
    if (!summary) return null;
    var stackLine = '';
    var firstLine = 0;
    var frames = errObj.stacktrace;
    if (frames && !Array.isArray(frames) && Array.isArray(frames.frames)) frames = frames.frames;
    if (Array.isArray(frames) && frames.length > 0) {
      var fr = frames[0] || {};
      var fn = fr.function || fr.func || '';
      var file = sanitizeSource(String(fr.filename || fr.url || ''));
      firstLine = Number(fr.lineno || fr.line || 0) || 0;
      var col = Number(fr.colno || fr.column || 0) || 0;
      stackLine = (fn ? (fn + '@') : '') + file + (firstLine ? (':' + firstLine + (col ? (':' + col) : '')) : '');
    } else if (typeof errObj.stack === 'string') {
      stackLine = sanitizeStack(errObj.stack);
    }
    return { msg: summary.slice(0, 240), line: firstLine, stack: stackLine.slice(0, 160) };
  }

  function inspectErrorReportText(endpoint, rawText) {
    try {
      if (!rawText || typeof rawText !== 'string' || rawText.length > 65536) return;
      var trimmed = rawText.trim();
      if (!trimmed || (trimmed.charAt(0) !== '{' && trimmed.charAt(0) !== '[')) return;
      var parsed = JSON.parse(trimmed);
      var item = Array.isArray(parsed) ? parsed[0] : parsed;
      var info = extractReportedErrorSummary(item);
      if (info && info.msg) {
        postDiag('reported_error', info.msg, endpoint, info.line || 0, 0, info.stack || '');
      }
    } catch (_) {}
  }

  try {
    window.addEventListener('error', function(e) {
      try {
        if (!e) return;
        var msg = e.message || (e.error && e.error.message) || '';
        if (msg) {
          postDiag('error', msg, e.filename || '', e.lineno || 0, e.colno || 0, e.error && e.error.stack);
          return;
        }
        var target = e.target;
        if (target && target !== window && target.tagName) {
          var tag = String(target.tagName).toUpperCase();
          if (tag === 'SCRIPT' || tag === 'LINK' || tag === 'IFRAME') {
            var rawURL = String(target.src || target.href || '');
            var cleanRes = sanitizeSource(rawURL);
            postDiag('resource', tag.toLowerCase() + ' load failed: ' + (cleanRes || 'unknown'), rawURL, 0, 0, '');
          }
        }
      } catch (_) {}
    }, true);
  } catch (_) {}

  try {
    var origConsoleError = console.error;
    if (typeof origConsoleError === 'function') {
      console.error = function() {
        try {
          origConsoleError.apply(console, arguments);
        } catch (_) {}
        try {
          var parts = [];
          var stack = '';
          for (var i = 0; i < arguments.length && i < 2; i++) {
            try {
              var arg = arguments[i];
              if (arg && typeof arg === 'object' && arg.message) {
                parts.push(String(arg.message));
                if (!stack && typeof arg.stack === 'string') stack = arg.stack;
              } else {
                parts.push(String(arg));
              }
            } catch (_) {
              parts.push('[unprintable]');
            }
          }
          var errText = parts.join(' ').trim();
          if (errText) {
            postDiag('console_error', errText.slice(0, 240), location.pathname || '/', 0, 0, stack);
          }
        } catch (_) {}
      };
    }
  } catch (_) {}

  try {
    if (typeof window.reportError === 'function') {
      var origReportError = window.reportError;
      window.reportError = function(err) {
        try {
          var msg = (err && typeof err === 'object' && err.message) ? err.message : String(err || 'reportError');
          postDiag('report_error', msg, location.pathname || '/', 0, 0, err && err.stack);
        } catch (_) {}
        return origReportError.apply(window, arguments);
      };
    }
  } catch (_) {}

  try {
    if (navigator && typeof navigator.sendBeacon === 'function') {
      var origSendBeacon = navigator.sendBeacon;
      navigator.sendBeacon = function(url, data) {
        var result = origSendBeacon.apply(this || navigator, arguments);
        try {
          var urlStr = String(url || '');
          if (isErrorReportURL(urlStr) && data) {
            var ep = sanitizeSource(urlStr);
            if (typeof data === 'string') {
              inspectErrorReportText(ep, data);
            } else if (typeof Blob !== 'undefined' && data instanceof Blob && data.size > 0 && data.size <= 65536 && typeof data.text === 'function') {
              data.text().then(function(txt) { inspectErrorReportText(ep, txt); }).catch(function() {});
            }
          }
        } catch (_) {}
        return result;
      };
    }
  } catch (_) {}

  try {
    if (typeof window.fetch === 'function') {
      var origFetch = window.fetch;
      window.fetch = function(input, init) {
        var p = origFetch.apply(window, arguments);
        try {
          var reqURL = (typeof input === 'string')
            ? input
            : (input && typeof input.url === 'string'
                ? input.url
                : (input && typeof input.href === 'string' ? input.href : ''));
          var method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
          if (method === 'POST' && init && typeof init.body === 'string' && isErrorReportURL(reqURL)) {
            inspectErrorReportText(sanitizeSource(reqURL), init.body);
          }
        } catch (_) {}
        return p;
      };
    }
  } catch (_) {}

  try {
    window.addEventListener('securitypolicyviolation', function(e) {
      try {
        if (!e) return;
        var directive = String(e.violatedDirective || '');
        var blocked = sanitizeSource(String(e.blockedURI || ''));
        postDiag('csp', 'violated=' + directive + ' blocked=' + (blocked || 'none'), location.pathname || '/', e.lineNumber || 0, e.columnNumber || 0, '');
      } catch (_) {}
    });
  } catch (_) {}

  try {
    window.addEventListener('unhandledrejection', function(e) {
      try {
        var reason = e && e.reason;
        var msg = (reason && typeof reason === 'object' && reason.message) ? reason.message : String(reason || 'UnhandledRejection');
        postDiag('rejection', msg, location.pathname || '/', 0, 0, reason && reason.stack);
      } catch (_) {}
    });
  } catch (_) {}
})();
"""#
}
