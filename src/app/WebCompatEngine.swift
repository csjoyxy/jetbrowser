import Foundation
import WebKit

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

enum WebCompatEngine {
    static func userAgent(for mode: UserAgentMode) -> String? {
        switch mode {
        case .autoSafari18:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Mobile/15E148 Safari/604.1"
        case .macDesktop:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Safari/605.1.15"
        case .ios16Native:
            return nil
        }
    }

    static let modernWebCompatJS: String = #"""
    (function(){
    'use strict';
    if(window.__jbCompatInstalled)return;
    window.__jbCompatInstalled=true;
    var def=function(obj,prop,val){
      if(!obj)return;
      try{Object.defineProperty(obj,prop,{configurable:true,writable:true,value:val});}catch(_){try{obj[prop]=val;}catch(__){}}
    };

    /* 1. requestIdleCallback / cancelIdleCallback */
    try{
      if(typeof window.requestIdleCallback!=='function'){
        var ricMap=new Map(),ricSeq=1;
        def(window,'requestIdleCallback',function requestIdleCallback(cb,opts){
          if(typeof cb!=='function')throw new TypeError('Callback must be a function');
          var id=ricSeq++,start=Date.now(),timeout=(opts&&typeof opts.timeout==='number')?opts.timeout:0;
          var timer=setTimeout(function(){
            ricMap.delete(id);
            var elapsed=Date.now()-start;
            cb({
              didTimeout:timeout>0&&elapsed>=timeout,
              timeRemaining:function(){return Math.max(0,50-(Date.now()-start));}
            });
          },1);
          ricMap.set(id,timer);
          return id;
        });
        def(window,'cancelIdleCallback',function cancelIdleCallback(id){
          var t=ricMap.get(id);
          if(t!==undefined){clearTimeout(t);ricMap.delete(id);}
        });
      }
    }catch(_){}

    /* 2. scheduler.postTask / scheduler.yield */
    try{
      if(typeof window.scheduler!=='object'||!window.scheduler){
        def(window,'scheduler',{});
      }
      if(typeof window.scheduler.postTask!=='function'){
        def(window.scheduler,'postTask',function postTask(cb,opts){
          if(typeof cb!=='function')return Promise.reject(new TypeError('postTask requires a callback'));
          var o=opts||{};
          var signal=o.signal;
          if(signal&&signal.aborted)return Promise.reject(signal.reason!==undefined?signal.reason:new DOMException('Aborted','AbortError'));
          var delay=typeof o.delay==='number'&&o.delay>0?o.delay:0;
          var prio=o.priority||'user-visible';
          var prioDelay=delay||(prio==='background'?12:(prio==='user-blocking'?0:1));
          return new Promise(function(resolve,reject){
            var done=false;
            var onAbort=function(){
              if(done)return;done=true;
              clearTimeout(tid);
              reject(signal.reason!==undefined?signal.reason:new DOMException('Aborted','AbortError'));
            };
            if(signal&&signal.addEventListener)signal.addEventListener('abort',onAbort,{once:true});
            var tid=setTimeout(function(){
              if(done)return;done=true;
              if(signal&&signal.removeEventListener)signal.removeEventListener('abort',onAbort);
              try{resolve(cb());}catch(e){reject(e);}
            },prioDelay);
          });
        });
      }
      if(typeof window.scheduler.yield!=='function'){
        def(window.scheduler,'yield',function yieldToMain(){
          return new Promise(function(resolve){setTimeout(resolve,0);});
        });
      }
    }catch(_){}

    /* 3. ReadableStream asyncIterator & values() */
    try{
      if(typeof ReadableStream==='function'&&ReadableStream.prototype){
        var makeRSAsyncIter=function(options){
          var preventCancel=!!(options&&options.preventCancel);
          var reader=this.getReader();
          var finished=false;
          return{
            next:function(){
              if(finished)return Promise.resolve({done:true,value:undefined});
              return reader.read().then(function(res){
                if(res.done){finished=true;try{reader.releaseLock();}catch(_){}return{done:true,value:undefined};}
                return{done:false,value:res.value};
              },function(err){
                finished=true;try{reader.releaseLock();}catch(_){}throw err;
              });
            },
            'return':function(val){
              if(finished)return Promise.resolve({done:true,value:val});
              finished=true;
              var finish=function(){try{reader.releaseLock();}catch(_){}return{done:true,value:val};};
              if(!preventCancel&&typeof reader.cancel==='function'){
                return reader.cancel(val).then(finish,finish);
              }
              return Promise.resolve(finish());
            },
            'throw':function(err){
              finished=true;
              try{reader.releaseLock();}catch(_){}
              return Promise.reject(err);
            },
            [Symbol.asyncIterator]:function(){return this;}
          };
        };
        if(typeof ReadableStream.prototype.values!=='function'){
          def(ReadableStream.prototype,'values',makeRSAsyncIter);
        }
        if(typeof Symbol==='function'&&Symbol.asyncIterator&&typeof ReadableStream.prototype[Symbol.asyncIterator]!=='function'){
          def(ReadableStream.prototype,Symbol.asyncIterator,function(){return this.values();});
        }
      }
    }catch(_){}

    /* 4. Promise.withResolvers & Promise.try */
    try{
      if(typeof Promise==='function'&&typeof Promise.withResolvers!=='function'){
        def(Promise,'withResolvers',function withResolvers(){
          var resolve,reject;
          var promise=new this(function(res,rej){resolve=res;reject=rej;});
          return{promise:promise,resolve:resolve,reject:reject};
        });
      }
      if(typeof Promise==='function'&&typeof Promise.try!=='function'){
        def(Promise,'try',function promiseTry(fn){
          var args=Array.prototype.slice.call(arguments,1);
          return new this(function(resolve){resolve(fn.apply(undefined,args));});
        });
      }
    }catch(_){}

    /* 5. Object.groupBy & Map.groupBy */
    try{
      if(typeof Object.groupBy!=='function'){
        def(Object,'groupBy',function groupBy(items,cb){
          var out=Object.create(null),idx=0;
          for(var item of items){
            var k=cb(item,idx++);
            if(Object.prototype.hasOwnProperty.call(out,k))out[k].push(item);
            else out[k]=[item];
          }
          return out;
        });
      }
      if(typeof Map==='function'&&typeof Map.groupBy!=='function'){
        def(Map,'groupBy',function groupBy(items,cb){
          var out=new Map(),idx=0;
          for(var item of items){
            var k=cb(item,idx++),arr=out.get(k);
            if(arr)arr.push(item);
            else out.set(k,[item]);
          }
          return out;
        });
      }
    }catch(_){}

    /* 6. URL.parse & URL.canParse */
    try{
      if(typeof URL==='function'){
        if(typeof URL.parse!=='function'){
          def(URL,'parse',function parse(url,base){
            try{return(arguments.length>1&&base!==undefined)?new URL(url,base):new URL(url);}catch(_){return null;}
          });
        }
        if(typeof URL.canParse!=='function'){
          def(URL,'canParse',function canParse(url,base){
            try{if(arguments.length>1&&base!==undefined)new URL(url,base);else new URL(url);return true;}catch(_){return false;}
          });
        }
      }
    }catch(_){}

    /* 7. AbortSignal.any & AbortSignal.timeout */
    try{
      if(typeof AbortSignal==='function'){
        if(typeof AbortSignal.any!=='function'){
          def(AbortSignal,'any',function any(signals){
            var ctrl=new AbortController(),list=Array.from(signals||[]);
            for(var i=0;i<list.length;i++){
              if(list[i]&&list[i].aborted){ctrl.abort(list[i].reason);return ctrl.signal;}
            }
            var onAbort=function(ev){
              ctrl.abort(ev&&ev.target?ev.target.reason:undefined);
              for(var j=0;j<list.length;j++){if(list[j])list[j].removeEventListener('abort',onAbort);}
            };
            for(var k=0;k<list.length;k++){if(list[k])list[k].addEventListener('abort',onAbort,{once:true});}
            return ctrl.signal;
          });
        }
        if(typeof AbortSignal.timeout!=='function'){
          def(AbortSignal,'timeout',function timeout(ms){
            var ctrl=new AbortController();
            setTimeout(function(){
              var err=typeof DOMException==='function'?new DOMException('The operation timed out.','TimeoutError'):new Error('TimeoutError');
              ctrl.abort(err);
            },Math.max(0,Number(ms)||0));
            return ctrl.signal;
          });
        }
      }
    }catch(_){}

    /* 8. Set.prototype methods (ES2025) */
    try{
      if(typeof Set==='function'&&Set.prototype){
        var toSetRecord=function(other){
          if(!other||(typeof other!=='object'&&typeof other!=='function'))throw new TypeError('Set operation expects a Set-like object');
          var sz=Number(other.size);
          if(Number.isNaN(sz)||sz<0)throw new TypeError('Invalid Set-like size');
          if(typeof other.has!=='function'||typeof other.keys!=='function')throw new TypeError('Set-like must implement has() and keys()');
          return other;
        };
        var sp=Set.prototype;
        if(typeof sp.union!=='function'){
          def(sp,'union',function union(other){
            var o=toSetRecord(other),res=new Set(this),it=o.keys();
            for(var step=it.next();!step.done;step=it.next())res.add(step.value);
            return res;
          });
        }
        if(typeof sp.intersection!=='function'){
          def(sp,'intersection',function intersection(other){
            var o=toSetRecord(other),res=new Set();
            if(this.size<=o.size){
              this.forEach(function(v){if(o.has(v))res.add(v);});
            }else{
              var it=o.keys();
              for(var step=it.next();!step.done;step=it.next()){if(this.has(step.value))res.add(step.value);}
            }
            return res;
          });
        }
        if(typeof sp.difference!=='function'){
          def(sp,'difference',function difference(other){
            var o=toSetRecord(other),res=new Set(this);
            if(this.size<=o.size){
              this.forEach(function(v){if(o.has(v))res.delete(v);});
            }else{
              var it=o.keys();
              for(var step=it.next();!step.done;step=it.next())res.delete(step.value);
            }
            return res;
          });
        }
        if(typeof sp.symmetricDifference!=='function'){
          def(sp,'symmetricDifference',function symmetricDifference(other){
            var o=toSetRecord(other),res=new Set(this),it=o.keys();
            for(var step=it.next();!step.done;step=it.next()){
              if(this.has(step.value))res.delete(step.value);
              else res.add(step.value);
            }
            return res;
          });
        }
        if(typeof sp.isSubsetOf!=='function'){
          def(sp,'isSubsetOf',function isSubsetOf(other){
            var o=toSetRecord(other);
            if(this.size>o.size)return false;
            var ok=true;
            this.forEach(function(v){if(ok&&!o.has(v))ok=false;});
            return ok;
          });
        }
        if(typeof sp.isSupersetOf!=='function'){
          def(sp,'isSupersetOf',function isSupersetOf(other){
            var o=toSetRecord(other);
            if(this.size<o.size)return false;
            var it=o.keys();
            for(var step=it.next();!step.done;step=it.next()){if(!this.has(step.value))return false;}
            return true;
          });
        }
        if(typeof sp.isDisjointFrom!=='function'){
          def(sp,'isDisjointFrom',function isDisjointFrom(other){
            var o=toSetRecord(other);
            if(this.size<=o.size){
              var dis=true;
              this.forEach(function(v){if(dis&&o.has(v))dis=false;});
              return dis;
            }else{
              var it=o.keys();
              for(var step=it.next();!step.done;step=it.next()){if(this.has(step.value))return false;}
              return true;
            }
          });
        }
      }
    }catch(_){}

    /* 9. Iterator Helpers (ES2025) */
    try{
      var arrIterProto=Object.getPrototypeOf([].values());
      var iterProto=arrIterProto?Object.getPrototypeOf(arrIterProto):null;
      if(typeof window.Iterator!=='function'){
        var JBIterator=function Iterator(){};
        if(iterProto)JBIterator.prototype=iterProto;
        def(window,'Iterator',JBIterator);
      }
      var IP=window.Iterator.prototype;
      if(IP&&!IP[Symbol.iterator]){
        def(IP,Symbol.iterator,function(){return this;});
      }
      var makeHelper=function(nextFn,returnFn){
        var h=Object.create(IP||Object.prototype);
        var done=false;
        h.next=function(){
          if(done)return{done:true,value:undefined};
          var res=nextFn();
          if(res&&res.done)done=true;
          return res;
        };
        h['return']=function(){
          if(!done){
            done=true;
            if(typeof returnFn==='function')try{returnFn();}catch(_){}
          }
          return{done:true,value:undefined};
        };
        h[Symbol.iterator]=function(){return this;};
        return h;
      };
      var closeIter=function(it){
        if(it&&typeof it['return']==='function'){try{it['return']();}catch(_){}}
      };
      if(typeof window.Iterator.from!=='function'){
        def(window.Iterator,'from',function from(obj){
          if(obj==null)throw new TypeError('Iterator.from requires an object or iterable');
          if(typeof obj[Symbol.iterator]==='function'){
            var it=obj[Symbol.iterator]();
            if(IP&&IP.isPrototypeOf(it))return it;
            return makeHelper(function(){return it.next();},function(){closeIter(it);});
          }
          if(typeof obj.next==='function'){
            return makeHelper(function(){return obj.next();},function(){closeIter(obj);});
          }
          throw new TypeError('Object is not iterable or iterator-like');
        });
      }
      if(IP){
        if(typeof IP.map!=='function'){
          def(IP,'map',function map(fn){
            if(typeof fn!=='function')throw new TypeError('map requires a function');
            var self=this,idx=0;
            return makeHelper(function(){
              var step=self.next();
              if(step.done)return{done:true,value:undefined};
              try{return{done:false,value:fn(step.value,idx++)};}catch(e){closeIter(self);throw e;}
            },function(){closeIter(self);});
          });
        }
        if(typeof IP.filter!=='function'){
          def(IP,'filter',function filter(pred){
            if(typeof pred!=='function')throw new TypeError('filter requires a function');
            var self=this,idx=0;
            return makeHelper(function(){
              while(true){
                var step=self.next();
                if(step.done)return{done:true,value:undefined};
                try{if(pred(step.value,idx++))return{done:false,value:step.value};}catch(e){closeIter(self);throw e;}
              }
            },function(){closeIter(self);});
          });
        }
        if(typeof IP.take!=='function'){
          def(IP,'take',function take(limit){
            var n=Number(limit);
            if(Number.isNaN(n)||n<0)throw new RangeError('take limit must be non-negative');
            var self=this,rem=Math.floor(n);
            return makeHelper(function(){
              if(rem<=0){closeIter(self);return{done:true,value:undefined};}
              rem--;
              return self.next();
            },function(){closeIter(self);});
          });
        }
        if(typeof IP.drop!=='function'){
          def(IP,'drop',function drop(limit){
            var n=Number(limit);
            if(Number.isNaN(n)||n<0)throw new RangeError('drop limit must be non-negative');
            var self=this,rem=Math.floor(n);
            return makeHelper(function(){
              while(rem>0){
                rem--;
                var s=self.next();
                if(s.done)return{done:true,value:undefined};
              }
              return self.next();
            },function(){closeIter(self);});
          });
        }
        if(typeof IP.flatMap!=='function'){
          def(IP,'flatMap',function flatMap(fn){
            if(typeof fn!=='function')throw new TypeError('flatMap requires a function');
            var self=this,idx=0,inner=null;
            return makeHelper(function(){
              while(true){
                if(inner){
                  var s=inner.next();
                  if(!s.done)return{done:false,value:s.value};
                  inner=null;
                }
                var outer=self.next();
                if(outer.done)return{done:true,value:undefined};
                try{
                  var mapped=fn(outer.value,idx++);
                  inner=window.Iterator.from(mapped);
                }catch(e){closeIter(self);throw e;}
              }
            },function(){closeIter(inner);closeIter(self);});
          });
        }
        if(typeof IP.reduce!=='function'){
          def(IP,'reduce',function reduce(fn){
            if(typeof fn!=='function')throw new TypeError('reduce requires a function');
            var hasInit=arguments.length>=2,acc=hasInit?arguments[1]:undefined,idx=0;
            if(!hasInit){
              var first=this.next();
              if(first.done)throw new TypeError('Reduce of empty iterator with no initial value');
              acc=first.value;idx=1;
            }
            try{
              for(var step=this.next();!step.done;step=this.next()){
                acc=fn(acc,step.value,idx++);
              }
              return acc;
            }catch(e){closeIter(this);throw e;}
          });
        }
        if(typeof IP.toArray!=='function'){
          def(IP,'toArray',function toArray(){
            var out=[];
            for(var step=this.next();!step.done;step=this.next())out.push(step.value);
            return out;
          });
        }
        if(typeof IP.forEach!=='function'){
          def(IP,'forEach',function forEach(fn){
            if(typeof fn!=='function')throw new TypeError('forEach requires a function');
            var idx=0;
            try{
              for(var step=this.next();!step.done;step=this.next())fn(step.value,idx++);
            }catch(e){closeIter(this);throw e;}
          });
        }
        if(typeof IP.some!=='function'){
          def(IP,'some',function some(pred){
            if(typeof pred!=='function')throw new TypeError('some requires a function');
            var idx=0;
            try{
              for(var step=this.next();!step.done;step=this.next()){
                if(pred(step.value,idx++)){closeIter(this);return true;}
              }
              return false;
            }catch(e){closeIter(this);throw e;}
          });
        }
        if(typeof IP.every!=='function'){
          def(IP,'every',function every(pred){
            if(typeof pred!=='function')throw new TypeError('every requires a function');
            var idx=0;
            try{
              for(var step=this.next();!step.done;step=this.next()){
                if(!pred(step.value,idx++)){closeIter(this);return false;}
              }
              return true;
            }catch(e){closeIter(this);throw e;}
          });
        }
        if(typeof IP.find!=='function'){
          def(IP,'find',function find(pred){
            if(typeof pred!=='function')throw new TypeError('find requires a function');
            var idx=0;
            try{
              for(var step=this.next();!step.done;step=this.next()){
                if(pred(step.value,idx++)){closeIter(this);return step.value;}
              }
              return undefined;
            }catch(e){closeIter(this);throw e;}
          });
        }
      }
    }catch(_){}

    /* 10. Array.prototype immutable & search methods */
    try{
      var AP=Array.prototype;
      if(typeof AP.at!=='function'){
        def(AP,'at',function at(n){
          var len=this.length>>>0,k=Math.trunc(Number(n))||0;
          if(k<0)k+=len;
          return(k<0||k>=len)?undefined:this[k];
        });
      }
      if(typeof AP.findLast!=='function'){
        def(AP,'findLast',function findLast(pred,thisArg){
          for(var i=this.length-1;i>=0;i--){if(pred.call(thisArg,this[i],i,this))return this[i];}
          return undefined;
        });
      }
      if(typeof AP.findLastIndex!=='function'){
        def(AP,'findLastIndex',function findLastIndex(pred,thisArg){
          for(var i=this.length-1;i>=0;i--){if(pred.call(thisArg,this[i],i,this))return i;}
          return -1;
        });
      }
      if(typeof AP.toReversed!=='function'){
        def(AP,'toReversed',function toReversed(){return Array.prototype.slice.call(this).reverse();});
      }
      if(typeof AP.toSorted!=='function'){
        def(AP,'toSorted',function toSorted(cmp){return Array.prototype.slice.call(this).sort(cmp);});
      }
      if(typeof AP.toSpliced!=='function'){
        def(AP,'toSpliced',function toSpliced(){
          var copy=Array.prototype.slice.call(this);
          Array.prototype.splice.apply(copy,arguments);
          return copy;
        });
      }
      if(typeof AP.with!=='function'){
        def(AP,'with',function arrayWith(index,value){
          var len=this.length>>>0,k=Math.trunc(Number(index))||0;
          if(k<0)k+=len;
          if(k<0||k>=len)throw new RangeError('Invalid index');
          var copy=Array.prototype.slice.call(this);
          copy[k]=value;
          return copy;
        });
      }
    }catch(_){}

    /* 11. RegExp.escape (ES2025) */
    try{
      if(typeof RegExp==='function'&&typeof RegExp.escape!=='function'){
        var SYNTAX_RE=/[\\^$.*+?()[\]{}|/]/;
        var CTRL_MAP={'\t':'\\t','\n':'\\n','\u000B':'\\v','\f':'\\f','\r':'\\r'};
        var OTHER_ESC=new Set([' ','-',',',';','<','=','>','!','#','%','&',':','@','~','`','"',"'"]);
        def(RegExp,'escape',function escape(str){
          if(typeof str!=='string')throw new TypeError('RegExp.escape requires a string');
          var out='',i=0;
          for(var ch of str){
            var cp=ch.codePointAt(0);
            if(i===0&&((cp>=0x30&&cp<=0x39)||(cp>=0x41&&cp<=0x5A)||(cp>=0x61&&cp<=0x7A))){
              out+='\\x'+cp.toString(16).padStart(2,'0');
            }else if(CTRL_MAP[ch]){
              out+=CTRL_MAP[ch];
            }else if(SYNTAX_RE.test(ch)){
              out+='\\'+ch;
            }else if(OTHER_ESC.has(ch)){
              out+='\\x'+cp.toString(16).padStart(2,'0');
            }else if(cp<0x20||(cp>=0x7F&&cp<=0xA0)){
              out+='\\x'+cp.toString(16).padStart(2,'0');
            }else{
              out+=ch;
            }
            i++;
          }
          return out;
        });
      }
    }catch(_){}

    /* 12. Error.isError */
    try{
      if(typeof Error==='function'&&typeof Error.isError!=='function'){
        def(Error,'isError',function isError(arg){
          if(!arg||typeof arg!=='object')return false;
          if(arg instanceof Error)return true;
          var tag=Object.prototype.toString.call(arg);
          return tag==='[object Error]'||tag==='[object DOMException]';
        });
      }
    }catch(_){}

    /* 13. Uint8Array.fromBase64 / toBase64 / fromHex / toHex */
    try{
      if(typeof Uint8Array==='function'){
        var B64_STD='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        var B64_URL='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
        if(typeof Uint8Array.prototype.toBase64!=='function'){
          def(Uint8Array.prototype,'toBase64',function toBase64(opts){
            var o=opts||{};
            var alpha=o.alphabet==='base64url'?B64_URL:B64_STD;
            var omitPad=!!o.omitPadding;
            var out='',len=this.length;
            for(var i=0;i<len;i+=3){
              var b0=this[i],has1=i+1<len,has2=i+2<len;
              var b1=has1?this[i+1]:0,b2=has2?this[i+2]:0;
              var n=(b0<<16)|(b1<<8)|b2;
              out+=alpha[(n>>18)&63]+alpha[(n>>12)&63];
              out+=has1?alpha[(n>>6)&63]:(omitPad?'':'=');
              out+=has2?alpha[n&63]:(omitPad?'':'=');
            }
            return out;
          });
        }
        if(typeof Uint8Array.fromBase64!=='function'){
          def(Uint8Array,'fromBase64',function fromBase64(str,opts){
            if(typeof str!=='string')throw new TypeError('fromBase64 requires a string');
            var o=opts||{};
            var alpha=o.alphabet==='base64url'?B64_URL:B64_STD;
            var clean=str.replace(/[\t\n\f\r ]+/g,'').replace(/=+$/,'');
            var bytes=[];
            for(var i=0;i<clean.length;i+=4){
              var c0=alpha.indexOf(clean[i]);
              var c1=i+1<clean.length?alpha.indexOf(clean[i+1]):-1;
              if(c0<0||c1<0)throw new SyntaxError('Invalid base64');
              var c2=i+2<clean.length?alpha.indexOf(clean[i+2]):-1;
              var c3=i+3<clean.length?alpha.indexOf(clean[i+3]):-1;
              bytes.push((c0<<2)|(c1>>4));
              if(c2>=0){
                bytes.push(((c1&15)<<4)|(c2>>2));
                if(c3>=0)bytes.push(((c2&3)<<6)|c3);
              }
            }
            return new Uint8Array(bytes);
          });
        }
        if(typeof Uint8Array.prototype.toHex!=='function'){
          def(Uint8Array.prototype,'toHex',function toHex(){
            var out='';
            for(var i=0;i<this.length;i++){out+=this[i].toString(16).padStart(2,'0');}
            return out;
          });
        }
        if(typeof Uint8Array.fromHex!=='function'){
          def(Uint8Array,'fromHex',function fromHex(str){
            if(typeof str!=='string')throw new TypeError('fromHex requires a string');
            if(str.length%2!==0||!/^[0-9a-fA-F]*$/.test(str))throw new SyntaxError('Invalid hex string');
            var out=new Uint8Array(str.length/2);
            for(var i=0;i<str.length;i+=2){out[i/2]=parseInt(str.slice(i,i+2),16);}
            return out;
          });
        }
      }
    }catch(_){}
    })();
    """#

    static func compatPolyfillScript() -> WKUserScript {
        return WKUserScript(
            source: modernWebCompatJS,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    static func scrollRatioScript() -> WKUserScript {
        let js = #"""
        (function(){
        'use strict';
        if(window.__jbScrollRatioInstalled)return;
        window.__jbScrollRatioInstalled=true;
        window.__jbLastImgSrc='';
        window.addEventListener('touchstart',function(ev){
          try{
            var t=ev&&ev.target;
            if(t&&t.tagName==='IMG'&&t.currentSrc){window.__jbLastImgSrc=t.currentSrc;}
            else if(t&&t.tagName==='IMG'&&t.src){window.__jbLastImgSrc=t.src;}
            else{window.__jbLastImgSrc='';}
          }catch(_){}
        },{capture:true,passive:true});
        window.__jbGetScrollRatio=function(){
          try{
            var se=document.scrollingElement||document.documentElement||document.body;
            if(!se)return 0;
            var maxScroll=Math.max(1,(se.scrollHeight||0)-(window.innerHeight||0));
            if(maxScroll<=1)return 0;
            var y=window.pageYOffset||se.scrollTop||0;
            return Math.max(0,Math.min(1,y/maxScroll));
          }catch(_){return 0;}
        };
        window.__jbSetScrollRatio=function(ratio){
          try{
            var r=Number(ratio);
            if(!isFinite(r)||r<=0.005)return;
            var apply=function(){
              var se=document.scrollingElement||document.documentElement||document.body;
              if(!se)return;
              var maxScroll=Math.max(0,(se.scrollHeight||0)-(window.innerHeight||0));
              if(maxScroll>20)window.scrollTo(0,Math.round(maxScroll*Math.min(1,r)));
            };
            apply();
            setTimeout(apply,180);
            setTimeout(apply,600);
          }catch(_){}
        };
        })();
        """#
        return WKUserScript(
            source: js,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        )
    }

    static func inputContrastFixScript() -> WKUserScript {
        let js = #"""
        (function(){
        'use strict';
        if(window.__jbContrastFixInstalled)return;
        window.__jbContrastFixInstalled=true;
        var SKIP_TYPES={hidden:1,checkbox:1,radio:1,button:1,submit:1,reset:1,image:1,file:1,range:1,color:1};
        var patched=new WeakMap();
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
            var body=m[1].trim(),alpha=1,slash=body.split('/');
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
          while(node&&node.nodeType===1&&depth<40){
            var bg=parseColor(getComputedStyle(node).backgroundColor);
            if(bg&&bg.a>0.01){layers.push(bg);if(bg.a>=0.99)break;}
            var next=node.parentElement;
            if(!next&&node.getRootNode){var rn=node.getRootNode();if(rn&&rn.host)next=rn.host;}
            node=next;depth++;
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
        function checkAndFix(el){
          try{
            if(!isTextInput(el))return;
            var cs=getComputedStyle(el);
            if(!cs||cs.display==='none'||cs.visibility==='hidden')return;
            var rect=el.getBoundingClientRect();
            if(rect.width<=2||rect.height<=2)return;
            var rawColor=parseColor(cs.color),rawFill=parseColor(cs.getPropertyValue('-webkit-text-fill-color'));
            var fg=rawFill||rawColor;if(!fg)return;
            var bg=effectiveBackground(el),effFg=(fg.a<0.99)?compositeOver(fg,bg):fg;
            if(contrastRatio(effFg,bg)<2.6){
              if(!patched.has(el))patched.set(el,true);
              var target=luminance(bg)>0.35?'#111827':'#f8fafc';
              el.style.setProperty('color',target,'important');
              el.style.setProperty('-webkit-text-fill-color',target,'important');
              el.style.setProperty('caret-color',target,'important');
            }
          }catch(_){}
        }
        document.addEventListener('focusin',function(ev){
          var t=ev?ev.target:null;
          if(!isTextInput(t))return;
          checkAndFix(t);
          requestAnimationFrame(function(){checkAndFix(t);});
        },true);
        window.__jbRecheckInputs=function(){
          if(document.activeElement)checkAndFix(document.activeElement);
        };
        })();
        """#
        return WKUserScript(
            source: js,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false,
            in: .defaultClient
        )
    }

    static func memoryReliefHelperScript() -> WKUserScript {
        let js = #"""
        (function(){
        'use strict';
        if(window.__jbMemReliefInstalled)return;
        window.__jbMemReliefInstalled=true;
        window.__jbTrimPageMemory=function(opts){
          try{
            var o=opts||{};
            if(window.performance){
              if(typeof performance.clearResourceTimings==='function')performance.clearResourceTimings();
              if(o.aggressive){
                if(typeof performance.clearMarks==='function')performance.clearMarks();
                if(typeof performance.clearMeasures==='function')performance.clearMeasures();
              }
            }
            if(o.aggressive&&typeof console!=='undefined'&&console&&typeof console.clear==='function'){
              try{console.clear();}catch(_){}
            }
            if(o.hiddenTab&&window.getSelection){
              var ae=document.activeElement;
              var tag=ae&&ae.tagName?ae.tagName:'';
              var editing=!!(ae&&(tag==='INPUT'||tag==='TEXTAREA'||ae.isContentEditable));
              if(!editing){
                var sel=window.getSelection();
                if(sel&&sel.rangeCount>0&&sel.isCollapsed){sel.removeAllRanges();}
              }
            }
          }catch(_){}
        };
        })();
        """#
        return WKUserScript(
            source: js,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
    }

    static func diagnosticJSErrorScript() -> WKUserScript {
        let js = #"""
        (function(){
        'use strict';
        if(window.__jbDiagInstalled)return;
        window.__jbDiagInstalled=true;
        var count=0;
        function post(kind,msg){
          if(count>=25)return;
          count++;
          try{
            if(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.jbDiag){
              window.webkit.messageHandlers.jbDiag.postMessage({k:kind,m:String(msg||'')});
            }
          }catch(_){}
        }
        window.addEventListener('error',function(ev){
          var m=(ev&&ev.message?ev.message:'error')+(ev&&ev.filename?' @'+ev.filename+':'+(ev.lineno||0):'');
          post('error',m);
        });
        window.addEventListener('unhandledrejection',function(ev){
          var r=ev?ev.reason:null;
          post('promise',r?(r.message||String(r)):'unhandledrejection');
        });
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
