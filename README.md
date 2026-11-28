# JetBrowser (`v0.1.1`)

专为 **iOS 15.0 / 16.4+ 巨魔（TrollStore）设备（主力验证机型：iPhone 11 / iOS 16.4.1 / 4GB RAM）** 打造的**超轻量（~1 MB）、零发热省电、可应用内一键设为 iOS 系统全局默认浏览器**的现代主力浏览器。

- **Bundle ID**：`com.lili.jetbrowser`
- **最低系统要求**：iOS 15.0+（`-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）
- **安装包形态**：`JetBrowser.tipa`（内置 `JetBrowser` 主程序、`Settings.bundle` 与短时按需 root 助手 `jetbrowserctl`）

---

## 核心特性（六大模块）

### 1. 巨魔特权底座与「免进系统设置 · 应用内一键默认浏览器」
- 针对 TrollStore `System` 权限应用被 iOS「系统设置」隐藏的机制，内置 **CoreServices / LaunchServices 直连默认浏览器引擎（`JBBridgeSetDefaultBrowser`）**：直接在起始页横幅或右上角 **「设置」** 面板点击 **「一键将 JetBrowser 设为系统默认浏览器」** 即可接管全局 `http` / `https` 链接（同时支持一键恢复系统原厂 Safari）。
- **全局锁定模式（Lockdown Mode）实时豁免联动**：在首个 `WKWebView` 初始化前自动执行进程级豁免（满血启用 JIT、WebAssembly、WebGL 与图标字体），实时检测 `<DataContainer>/System/Preferences/com.apple.WebKit.cpmconfig_ignore`（联动 `LockdownBypass`）并监听 `WKCaptivePortalModeContainerConfigurationChanged` Darwin 通知，同时支持单站点独立开启强制锁定沙盒。
- **外部浏览器一键兜底接力**：页面菜单内置 **Reynard（Gecko 内核）**、**系统原厂 Safari（通过 `LSApplicationWorkspace` 直拉，不回环默认浏览器）**、Firefox、Chrome、Alook、Edge 一键跳转。

### 2. iOS 16.4 WebKit「软内核升级」引擎（`WebCompatEngine`）
- 以 **0 额外物理内存** 在 `.atDocumentStart` 注入现代标准兼容层，补齐 ES2023 ~ ES2026 标准库：
  - `requestIdleCallback` / `cancelIdleCallback`、`scheduler.postTask` / `scheduler.yield`（解决 React 18/19 与 Next.js 报错）
  - `ReadableStream.prototype[Symbol.asyncIterator]` 与 `values()`（解决现代 AI 流式网页 `for await...of` 报错）
  - `Promise.withResolvers`、`Promise.try`、`Object.groupBy`、`Map.groupBy`、`URL.parse`、`URL.canParse`、`AbortSignal.any`、`AbortSignal.timeout`
  - `Set.prototype` 集合运算（`union`、`intersection`、`difference`、`symmetricDifference`、`isSubsetOf`、`isSupersetOf`、`isDisjointFrom`）
  - `Iterator.from` 及原型链惰性辅助方法（`map`、`filter`、`take`、`drop`、`flatMap`、`reduce`、`toArray`、`forEach`、`some`、`every`、`find`）
  - `Array.prototype` 不可变方法（`toSorted`、`toReversed`、`toSpliced`、`with`、`findLast`、`findLastIndex`、`at`）
  - `RegExp.escape`、`Error.isError`、`Uint8Array.fromBase64` / `toBase64` / `fromHex` / `toHex`
- 安全反射解锁 iOS 16.4 WebKit 隐藏稳定实验特性（`RequestIdleCallback`、`OffscreenCanvas`、`CSSSubgrid`、`FetchPriority` 等）。
- 默认伪装现代 `Safari 18.4` UA 绕过前端版本拦截，支持单站点一键切换「桌面端 Mac 模式」或回退原生 iOS UA。

### 3. GitHub 双向书签云同步 + 一键导入本机 Safari 书签（`BookmarkSyncEngine`）
- **多端防冲突增量合并**：多级文件夹树 + 软删除墓碑表（`Tombstone`）+ `updatedAt` 时间戳合并，绝不互相覆盖或复活已删书签。
- **GitHub Gist 模式（默认最简）**：填入具备 `gist` 权限的 Token，留空 Gist ID 时首次同步自动创建私有 Secret Gist，同步写入 `jetbrowser-bookmarks.json` 与标准 `bookmarks.html`。
- **GitHub 仓库文件模式（深度对接电脑端 Floccus）**：支持 `owner/repo` + `branch` + `.xbel`（Floccus 默认 XML 树）/ `.html` / `.json` 双向同步电脑 Chrome / Edge / Firefox。
- **一键迁入系统 Safari 书签（APFS DataVault 解锁）**：配备 `com.apple.private.security.storage.Safari` DataVault 权限，支持 POSIX 只读拷贝 + `jetbrowserctl --copy-safari-db` root 兜底 + `WebBookmarks.framework` 三重通道无缝导入本机 Safari / iCloud 存量书签。

### 4. 单手底部灵动胶囊地址栏 + 零内存起始页 + 多空间分身
- **底部悬浮胶囊地址栏**：左右横滑胶囊秒切相邻标签（最右端左滑快速新建标签），下滑网页自动收缩为迷你胶囊，输入时自动贴合软键盘顶部；支持一键切回顶部经典地址栏。
- **零内存原生起始页**：未打开网页前不创建 `WKWebView`（`0 MB` WebContent 占用），支持剪贴板链接一键直达。
- **四空间物理隔离标签抽屉**：`默认空间` / `分身空间 1` / `分身空间 2`（三层 `_WKWebsiteDataStoreConfiguration` 持久化隔离，同站点多账号同时在线）/ `无痕隐私空间`（一键销毁），支持固定常驻标签（Pinned Tabs）、页内查找、长按保存图片到相册与原生文件下载导出。

### 5. 轻量油猴脚本管理器（`.user.js`）+ Loon 互补网页净化
- 解析 `==UserScript==` 头，支持 `GM_addStyle`、`GM_getValue` / `GM_setValue` / `GM_deleteValue`、`GM_registerMenuCommand` 及原生 `URLSession` 免跨域代理的 `GM_xmlhttpRequest`。
- 点击任意 `*.user.js` 链接自动拦截一键安装，内置代码编辑器及 3 款可开关实用脚本（解除禁止复制、移动端免跳 App 自动展开全文、强制允许双指缩放）。
- 与 **Loon** 互补：零域名规则冗余，仅用原生零内存 `WKContentRuleList`（`css-display-none`）折叠广告请求被 `REJECT` 后的空白占位框，并拦截非手势恶意弹窗。

### 6. 4GB 内存闲置标签自动无损脱水与 0% 后台耗电 Jetsam 守护
- 可设 `10 / 20 / 30 / 60 分钟` 未访问自动销毁后台标签 `WKWebView` 清零内存，完整保留标题、URL 与阅读滚动百分比 `scrollYRatio`，切回无感恢复；收到系统 `didReceiveMemoryWarning` 时按 LRU 自动脱水后台非固定标签自救。
- **0% 后台耗电**：绝不使用静音音频后台保活；退后台仅异步派发一次短时 `jetbrowserctl --bg-guard` 锁住 Jetsam 保护水位，切去微信再切回不白屏重载。

---

## 编译与验包门禁

项目由 GitHub Actions（[`.github/workflows/build-jetbrowser.yml`](.github/workflows/build-jetbrowser.yml)）自动编译并通过 [`scripts/verify-jetbrowser.py`](scripts/verify-jetbrowser.py) 执行严格门禁校验（`arm64` Mach-O、`MinimumOSVersion == 15.0`、默认浏览器 URL Schemes、`LC_CODE_SIGNATURE` 与 `ldid -e` 权限一致性）。详细架构与发版记录见 [`docs/HANDOVER.md`](docs/HANDOVER.md)。
