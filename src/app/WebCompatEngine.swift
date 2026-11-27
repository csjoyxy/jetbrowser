import Foundation
import WebKit

enum WebCompatEngine {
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

    static func makeInteractionHelperUserScript() -> WKUserScript {
        return WKUserScript(
            source: interactionHelperJavaScript,
            injectionTime: .atDocumentStart,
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
        var didTimeout = timeout > 0 && (nowFn() - start) >= timeout;
        cb({
          didTimeout: didTimeout,
          timeRemaining: function() {
            return didTimeout ? 0 : Math.max(0, 16.6 - (nowFn() - start));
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
      var prio = opts.priority || 'user-visible';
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
      var wrapGen = function(genFn) {
        return genFn;
      };
      def(iterProto, 'map', wrapGen(function* map(mapper) {
        if (typeof mapper !== 'function') throw new TypeError('mapper must be a function');
        var i = 0;
        var it = this;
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
      }));
      def(iterProto, 'filter', wrapGen(function* filter(predicate) {
        if (typeof predicate !== 'function') throw new TypeError('predicate must be a function');
        var i = 0;
        var it = this;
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
      }));
      def(iterProto, 'take', wrapGen(function* take(limit) {
        var rem = Math.floor(Number(limit));
        if (Number.isNaN(rem) || rem < 0) throw new RangeError('Invalid take limit');
        var it = this;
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
      }));
      def(iterProto, 'drop', wrapGen(function* drop(limit) {
        var rem = Math.floor(Number(limit));
        if (Number.isNaN(rem) || rem < 0) throw new RangeError('Invalid drop limit');
        var it = this;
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
      }));
      def(iterProto, 'flatMap', wrapGen(function* flatMap(mapper) {
        if (typeof mapper !== 'function') throw new TypeError('mapper must be a function');
        var i = 0;
        var it = this;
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
      }));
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
          if (new.target === IterCtor || this instanceof IterCtor) {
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
})();
"""#

    // MARK: - Passive Touch Gesture & Context-Menu Image Tracker

    static let interactionHelperJavaScript: String = #"""
(function() {
  'use strict';
  if (window.__jbInteractionReady) return;
  window.__jbInteractionReady = true;
  window.__jbLastUserGestureAt = 0;
  window.__jbContextImgSrc = '';

  function recordPoint(e) {
    window.__jbLastUserGestureAt = Date.now();
    var el = e.target;
    var found = '';
    for (var depth = 0; el && depth < 4; depth++, el = el.parentElement) {
      if (el.tagName === 'IMG') {
        found = el.currentSrc || el.src || '';
        if (found) break;
      }
    }
    window.__jbContextImgSrc = found;
  }

  document.addEventListener('touchstart', recordPoint, { capture: true, passive: true });
  document.addEventListener('mousedown', recordPoint, { capture: true, passive: true });
  document.addEventListener('contextmenu', recordPoint, { capture: true, passive: true });
})();
"""#
}
