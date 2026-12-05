# JetBrowser (`v0.1.4`)

专为 **iOS 15.0 / 16.4+ 巨魔（TrollStore）设备（主力验证机型：iPhone 11 / iOS 16.4.1 / 4GB RAM）** 打造的**超轻量（~1.0 MB）、零待机耗电、支持免进系统设置一键设为 iOS 系统全局默认浏览器**的现代主力浏览器。

- **Bundle ID**：`com.lili.jetbrowser`（短时按需 Root 助手：`com.lili.jetbrowser.ctl`）
- **最低系统要求**：iOS 15.0+（`-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）
- **视觉与视口底座**：对齐兄弟项目 [`csjoyxy/jetweb`](https://github.com/csjoyxy/jetweb) 非重叠安全视口与镜面毛玻璃（Specular Frosted Glass）设计语言
- **安装包形态**：`JetBrowser.tipa`（内置 `JetBrowser` 主程序、`Settings.bundle` 与短时按需 root 助手 `jetbrowserctl`）

---

## 核心特性（七大模块）

### 1. 巨魔特权底座与「免进系统设置 · 应用内一键默认浏览器」
- **直连 `CoreServices` 底层默认浏览器引擎（`JBBridgeSetDefaultBrowser`）**：针对 TrollStore `System` 权限应用被 iOS「系统设置」隐藏及上层 `isWebBrowser` 断言限制，直接调用 `CoreServices` 底层同步 C 符号 `_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion` 与 `_LSSetSchemeHandler`，在起始页或设置页一键接管系统全局 `http` / `https` 链接（支持一键恢复原厂 Safari）。
- **默认全站锁定模式（Lockdown Mode）与 `PerSitePreferences.db` 双向白名单同步**：支持直读与写入 Safari 站点白名单数据库（`PerSitePreferences.db`，通过 `jetbrowserctl --stage-safari-ldm` / `--set-safari-ldm` 与 [`lockdown-whitelist-ios`](https://github.com/csjoyxy/lockdown-whitelist-ios) 双向同步），默认对陌生站点启用锁定模式沙盒防护，仅对白名单信任域名（含子域名及 `www.` 前缀归一）满血启用 JIT / WebAssembly / WebGL；支持控制中心与设置页快速增删白名单及一键恢复伪装 UA。
- **完整 OAuth `window.opener` 跨窗口通信与三态弹窗控制**：原样复用 WebKit `_relatedWebView` 配置承接子窗口，完美支持 Google Drive / GitHub 等 OAuth 授权弹窗回传与自动关窗回跳；内置「询问确认 / 自动静默拦截 / 允许全部」三态弹窗策略与站点白名单。
- **外部浏览器一键兜底接力**：内置 **Reynard（Gecko 内核）**、**系统原厂 Safari（直拉不回环）**、Firefox、Chrome、Alook、Edge 一键跳转。

### 2. iOS 16.4 WebKit「JS + 现代 CSS 双重软内核升级」引擎（`WebCompatEngine`）
- **现代 CSS 软内核升级转译器（`cssCompatJavaScript`）**：针对 iOS 15.0 ~ 16.4 WebKit 缺失的新语法，实时将 **Tailwind CSS v4 原生嵌套（CSS Nesting）**、`@scope` 与 **Google Material 3 `light-dark()`** 无损转译为原生兼容 CSS；`v0.1.4` 将观察链路拆分为仅监听 `childList`、独立节流主题根属性监听（`html`/`body`）与每 `<style>` 去重观察，彻底消除 Gemini 等重型 SPA 的 CPU 飙升与内存膨胀。
- **ES2023 ~ ES2026 标准库零内存垫片 & 精准实验特性解锁**：在 `.atDocumentStart` 补齐 `requestIdleCallback`、`scheduler.yield`、`ReadableStream` 异步迭代、`Promise.withResolvers`、`Object.groupBy`、`URL.parse`、`Set` 集合运算、`Iterator` 原型链惰性方法、`Array.prototype.toSorted/with`、`RegExp.escape`、`Uint8Array.fromBase64` 等，并精准解锁经验证的稳定 WebKit 实验特性（剔除 iOS 16.4 半成品与冲突项）。

### 3. 原生超轻量内置网页翻译引擎（`PageTranslationEngine`，`v0.1.4` 新增）
- **可视区增量提取与零 `innerHTML` 渲染**：基于 `IntersectionObserver` 按可视区增量抓取文本节点并就地安全替换/插入译文（严禁 `innerHTML`，兼顾 TrustedTypes 安全站点），支持原文 / 双语对照 / 仅译文无缝切换。
- **多通道聚合译文后端**：内置免费三通道聚合翻译与 OpenAI 兼容 LLM 接口，支持按站点记忆自动翻译策略与目标语言。

### 4. GitHub 双向书签云同步 + 一键导入本机 Safari 书签（`BookmarkSyncEngine`）
- **多端防冲突增量合并**：多级文件夹树 + 软删除墓碑表（`Tombstone`）+ `updatedAt` 时间戳合并。
- **GitHub Secret Gist / GitHub 仓库双模式**：深度兼容桌面端 Chrome / Edge / Firefox 的 **Floccus**（`.xbel` / `.html` / `.json`）。
- **一键迁入系统 Safari 书签（APFS DataVault 解锁）**：配备 `com.apple.private.security.storage.Safari` 权限，通过 POSIX 直拷 + `jetbrowserctl --copy-safari-db` + `WebBookmarks.framework` 三重通道导入本机 Safari 书签。

### 5. 非重叠视口 + Safari 缩放标签管理 + BFCache 与 Cookie 同步栅栏
- **非重叠 WebKit 安全视口与原生底栏交互**：网页容器与地址栏采用严格 Auto Layout 非重叠约束且零 `scrollView` 劫持；并发 `UIPanGestureRecognizer` 实时感知网页上下滑动，下滑缩为贴底 `38pt` 极窄域名条，左右横滑胶囊秒切/新建标签。
- **BFCache 前进/后退缓存保活与冷启动 Cookie 同步栅栏**：共享 BFCache `WKProcessPool` 与持久化 `URLCache.shared`，退后台保留内存缓存以加速前进/后退；通过 `performCookieSafeLoad` 与 `httpCookieStore.getAllCookies` IPC 栅栏解决冷启动首次打开掉登录问题。
- **四空间物理隔离与 Safari 风格缩放标签管理（`TabSwitcherSheet`）**：`默认空间` / `分身 1` / `分身 2` / `无痕隐私` 四套独立存储，支持竖屏缩略图预览与 `SafariTabZoomAnimator` 缩放转场、强制 `0 MB` 主动脱水（含活动页 `DehydratedStandbyView` 待机与 `--reap-webcontent` 回收），以及独立于固定标签的单标签长按「后台锁定（防杀保活）」。

### 6. 轻量油猴脚本管理器（`.user.js`）+ Loon 互补网页净化
- 支持 `==UserScript==` 解析、`GM_*` API 与免跨域原生代理 `GM_xmlhttpRequest`，点击 `*.user.js` 链接一键安装，内置编辑器与高频脚本。
- 与 **Loon** 互补：零域名规则冗余，仅用原生零内存 `WKContentRuleList`（`css-display-none`）折叠被 `REJECT` 后的空白广告占位框。

### 7. 4GB 内存保护、无地板 Jetsam 共处与分级诊断日志
- **高保活低功耗内存管理**：起始页 `0 MB` WebContent 占用；闲置定时与 `didReceiveMemoryWarning` 按 LRU 自动脱水普通后台标签并保留滚动比例 `scrollYRatio`，同时跳过「后台锁定」标签并仅执行 `JBBridgeReleaseMallocPressure()` 无损瘦身。
- **移除 XNU 40 档粘性地板 & 与 JetPilot 和平共处**：`jetbrowserctl` 去除 `--apply`/`--bg-guard` 的粘性 40 档挂起地板（`ELEVATED_INACTIVEJETSAMPRIORITY_ENABLE`），新增 `--release` 释放命令；关闭退后台护航时，前台仍可独立托底已锁定标签、退后台主动释放回 `0` 档以便过夜被 JetPilot BGK 正常清理。
- **分级详细诊断日志与一键导出分享**：支持 `off` / `standard` / `verbose` 三级日志，记录解锁特性清单、导航/策略快照与前端异常采样，并支持通过系统分享面板一键导出完整日志 `.txt` 文件。

---

## 编译与验包门禁

项目由 GitHub Actions（[`.github/workflows/build-jetbrowser.yml`](.github/workflows/build-jetbrowser.yml)）在 `macos-latest` 环境执行回归测试、自动编译与 `ldid` 签名，并通过 [`scripts/verify-jetbrowser.py`](scripts/verify-jetbrowser.py) 执行严格的二进制架构、最低系统版本（`iOS 15.0`）、签名 SuperBlob 与权限矩阵校验门禁。
