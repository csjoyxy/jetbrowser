# JetBrowser (`v0.1.2`)

专为 **iOS 15.0 / 16.4+ 巨魔（TrollStore）设备（主力验证机型：iPhone 11 / iOS 16.4.1 / 4GB RAM）** 打造的**超轻量（~843 KB）、零待机耗电、支持免进系统设置一键设为 iOS 系统全局默认浏览器**的现代主力浏览器。

- **Bundle ID**：`com.lili.jetbrowser`（短时按需 Root 助手：`com.lili.jetbrowser.ctl`）
- **最低系统要求**：iOS 15.0+（`-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）
- **视觉与视口底座**：对齐兄弟项目 [`csjoyxy/jetweb`](https://github.com/csjoyxy/jetweb) 非重叠安全视口与镜面毛玻璃（Specular Frosted Glass）设计语言
- **安装包形态**：`JetBrowser.tipa`（内置 `JetBrowser` 主程序、`Settings.bundle` 与短时按需 root 助手 `jetbrowserctl`）

---

## 核心特性（六大模块）

### 1. 巨魔特权底座与「免进系统设置 · 应用内一键默认浏览器」
- **直连 `CoreServices` 底层默认浏览器引擎（`JBBridgeSetDefaultBrowser`）**：针对 TrollStore `System` 权限应用被 iOS「系统设置」隐藏及上层 `isWebBrowser` 断言限制，直接调用 `CoreServices` 底层同步 C 符号 `_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion` 与 `_LSSetSchemeHandler`，在起始页或设置页一键接管系统全局 `http` / `https` 链接（支持一键恢复原厂 Safari）。
- **全局锁定模式（Lockdown Mode）实时豁免联动**：首个 `WKWebView` 初始化前自动执行进程级豁免（满血启用 JIT、WebAssembly、WebGL 与图标字体），联动 `LockdownBypass` 并支持单站点独立强制锁定沙盒。
- **完整 OAuth `window.opener` 跨窗口通信与三态弹窗控制**：原样复用 WebKit `_relatedWebView` 配置承接子窗口，完美支持 Google Drive / GitHub 等 OAuth 授权弹窗回传与自动关窗回跳；内置「询问确认 / 自动静默拦截 / 允许全部」三态弹窗策略与站点白名单。
- **外部浏览器一键兜底接力**：内置 **Reynard（Gecko 内核）**、**系统原厂 Safari（直拉不回环）**、Firefox、Chrome、Alook、Edge 一键跳转。

### 2. iOS 16.4 WebKit「软内核升级」引擎（`WebCompatEngine`）
- 以 **0 额外物理内存** 在 `.atDocumentStart` 注入 ES2023 ~ ES2026 标准库垫片（`requestIdleCallback`、`scheduler.yield`、`ReadableStream` 异步迭代、`Promise.withResolvers`、`Object.groupBy`、`URL.parse`、`Set` 集合运算、`Iterator` 原型链惰性方法、`Array.prototype.toSorted/with`、`RegExp.escape`、`Uint8Array.fromBase64` 等）。
- 安全反射解锁 WebKit 隐藏稳定特性，默认伪装现代 `Safari 18.4` UA，支持单站点一键切换「桌面端 Mac 模式」或原生 iOS UA。

### 3. GitHub 双向书签云同步 + 一键导入本机 Safari 书签（`BookmarkSyncEngine`）
- **多端防冲突增量合并**：多级文件夹树 + 软删除墓碑表（`Tombstone`）+ `updatedAt` 时间戳合并。
- **GitHub Secret Gist / GitHub 仓库双模式**：深度兼容桌面端 Chrome / Edge / Firefox 的 **Floccus**（`.xbel` / `.html` / `.json`）。
- **一键迁入系统 Safari 书签（APFS DataVault 解锁）**：配备 `com.apple.private.security.storage.Safari` 权限，通过 POSIX 直拷 + `jetbrowserctl --copy-safari-db` + `WebBookmarks.framework` 三重通道导入本机 Safari 书签。

### 4. 非重叠视口 + 原生 Safari 底栏交互 + 镜面毛玻璃多空间抽屉
- **非重叠 WebKit 安全视口**：网页容器与地址栏采用严格 Auto Layout 非重叠约束且零 `scrollView` 劫持，彻底杜绝底部按钮遮挡、顶部状态栏重叠及复杂 SPA（如 Hermes）内部滚动卡死。
- **原生 iOS Safari 底栏收缩/展开**：并发 `UIPanGestureRecognizer` 实时感知网页上下滑动，下滑平滑缩为贴底 `38pt` 极窄域名条，上滑或点按即刻展开；左右横滑胶囊秒切/新建标签。
- **四空间物理隔离标签管理（`TabSwitcherSheet`）**：`默认空间` / `分身 1` / `分身 2` / `无痕隐私` 四套独立存储，配备 `JetWeb` 同款悬浮镜面毛玻璃操作坞（一键脱水休眠、新建标签、清理非固定标签）。

### 5. 轻量油猴脚本管理器（`.user.js`）+ Loon 互补网页净化
- 支持 `==UserScript==` 解析、`GM_*` API 与免跨域原生代理 `GM_xmlhttpRequest`，点击 `*.user.js` 链接一键安装，内置编辑器与 3 款高频脚本（含 `v1.0.1` 增强版解除复制限制）。
- 与 **Loon** 互补：零域名规则冗余，仅用原生零内存 `WKContentRuleList`（`css-display-none`）折叠被 `REJECT` 后的空白广告占位框。

### 6. 4GB 内存闲置标签自动无损脱水与 0% 后台耗电 Jetsam 守护
- 起始页 `0 MB` WebContent 占用；闲置定时与 `didReceiveMemoryWarning` 按 LRU 自动脱水后台标签并无损保留阅读滚动百分比 `scrollYRatio`；退后台单次短时调用 `jetbrowserctl --bg-guard` 锁定 Jetsam 水位，0% 待机耗电。

---

## 编译、门禁与项目交接手册

项目由 GitHub Actions（[`.github/workflows/build-jetbrowser.yml`](.github/workflows/build-jetbrowser.yml)）自动构建，并通过 [`scripts/verify-jetbrowser.py`](scripts/verify-jetbrowser.py) 执行严格门禁校验。完整架构拆解、底层权限原理、排障指南与后续迭代路线图请直接阅读 **[`docs/HANDOVER.md`](docs/HANDOVER.md)**。
