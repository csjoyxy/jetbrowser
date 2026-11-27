# JetBrowser (`v0.1.0`) 立项与完整开发实施方案

- **目标仓库**：`https://github.com/csjoyxy/jetbrowser`
- **Bundle ID**：`com.lili.jetbrowser`
- **最低系统要求**：iOS 15.0+（核心主力真机环境：**iPhone 11 / iOS 16.4.1 / 4GB RAM / TrollStore**，编译参数 `-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）
- **兄弟参考仓库（可直接通过 GitHub 读取复用底层验证代码）**：`https://github.com/csjoyxy/jetweb`（重点复用 `src/app/JetWebBridge.{h,m}`、`src/jetwebctl.c`、`src/entitlements-app.plist`、`src/entitlements-helper.plist`、`scripts/verify-jetweb.py` 与 `.github/workflows/build-jetweb.yml` 门禁体系）
- **长期交付规范**：每发布一个新版本（`vX.Y.Z`），必须同步生成/更新一份完整的工作交接文档（保存在仓库 `docs/HANDOVER.md` 及对话交接文档中）。

---

## 一、产品定位与核心目标

专为 **iOS 15/16+ 巨魔（TrollStore）老设备** 打造的**超轻量（~1 MB）、零发热省电、可设为 iOS 系统默认浏览器**的现代主力浏览器：
- 彻底避开 `Reynard`（Firefox Gecko 移植版）体积大、独占数百 MB 内存、发热耗电高、无系统钥匙串自动填充的短板；
- 通过「**iOS 16.4 WebKit 软内核满血升级**」解决 85%~90% 现代网页因 JS 新接口缺失或 UA 版本号过低引发的白屏/报错拦截问题；
- 内置 **GitHub Gist / 仓库双向书签云同步（兼容电脑 Chrome/Edge 的 Floccus 插件）**、**单手底部灵动悬浮地址栏**、**轻量油猴脚本（`.user.js`）管理器**、**与 Loon 互补的零冗余 DOM 除癣防弹窗**，以及 **4GB 内存闲置标签无损脱水休眠 + Jetsam 防杀守护**。

---

## 二、六大核心模块实施明细

### 模块 1：巨魔特权底座与「系统默认浏览器」注册
复用 `csjoyxy/jetweb` 已在 iOS 16.4.1 真机验证通过的底层桥接，定制独立 `JetBrowserBridge` 与 `jetbrowserctl`：
1. **系统默认浏览器注册**：
   - `src/entitlements-app.plist` 声明 `<key>com.apple.developer.web-browser</key><true/>`、`<key>com.apple.private.security.no-sandbox</key><true/>`、`<key>com.apple.private.security.storage.AppDataContainers</key><true/>`、`<key>com.apple.private.persona-mgmt</key><true/>`、`<key>com.apple.private.MobileContainerManager.allowed</key><true/>`、`<key>com.apple.private.coreservices.canmaplsdatabase</key><true/>`，以及 `/var/mobile/Library/JetBrowser/`、`/var/mobile/Library/JetPilot/` 读写权限；
   - `src/app/Info.plist` 在 `CFBundleURLTypes` 注册 `http`、`https`、`jetbrowser` URL Schemes（安装后可在「iOS 设置 → JetBrowser → 默认浏览器 App」中设为系统全局默认浏览器，微信/短信/备忘录点击链接直接拉起 `JetBrowser` 新标签打开）。
2. **系统全局「锁定模式（Lockdown Mode）」实时豁免联动**：
   - 自动检测 `com.lili.jetbrowser` 数据容器下 `<DataContainer>/System/Preferences/com.apple.WebKit.cpmconfig_ignore`（联动 `LockdownBypass` 白名单工具）并监听 Darwin 通知 `"WKCaptivePortalModeContainerConfigurationChanged"`；
   - 在创建首个 `WKWebView` 前通过 `+[WKProcessPool _setCaptivePortalModeEnabledGloballyForTesting:NO]` 豁免进程级锁定模式（满血启用 JIT、WebAssembly、WebGL 与网页图标字体），同时支持全局策略（`auto` / `exempt` / `enforce`，默认 `exempt` 或智能联动）及单站点 `WKWebpagePreferences` 强制开启锁定沙盒。
3. **一键外部浏览器兜底接力**：
   - `Info.plist` 配置 `LSApplicationQueriesSchemes`（`reynard`、`firefox`、`googlechrome`、`alook` 等），页面菜单提供「用外部浏览器打开（Reynard / 系统 Safari）」，无缝兜底极少数必须 Gecko/Blink 渲染的网页。

### 模块 2：iOS 16.4 WebKit「软内核升级」引擎（`WebCompatEngine.swift`）
以 **0 额外物理内存** 在 `.atDocumentStart`（`forMainFrameOnly: false`, `.page` world）注入现代标准兼容层：
1. **ES2023 ~ ES2026 标准库全补齐**：
   - `window.requestIdleCallback` / `cancelIdleCallback`、`scheduler.postTask` / `scheduler.yield`（解决 React 18/19 与 Next.js 站点报错）；
   - `ReadableStream.prototype[Symbol.asyncIterator]` 与 `values()`（解决现代 AI 流式网页 `for await...of` 报错）；
   - `Promise.withResolvers`、`Promise.try`、`Object.groupBy`、`Map.groupBy`、`URL.parse`、`URL.canParse`、`AbortSignal.any`、`AbortSignal.timeout`；
   - `Set.prototype` 集合新方法（`union`、`intersection`、`difference`、`symmetricDifference`、`isSubsetOf`、`isSupersetOf`、`isDisjointFrom`）；
   - `Iterator` 辅助方法（`Iterator.from` 及原型链 `map`、`filter`、`take`、`drop`、`flatMap`、`reduce`、`toArray`、`forEach`、`some`、`every`、`find`）；
   - `Array.prototype` 不可变方法兜底校验（`toSorted`、`toReversed`、`toSpliced`、`with`、`findLast`、`findLastIndex`、`at`）；
   - `RegExp.escape`、`Error.isError`、`Uint8Array.fromBase64` / `toBase64` / `fromHex` / `toHex`。
2. **解锁 WebKit 隐藏内部实验特性**：
   - 在 `JetBrowserBridge.m` 中安全反射 `WKPreferences` 的 `_features` / `_experimentalFeatures`（全程 `@try/@catch` 保护），开启 iOS 16.4 WebKit 已内置但默认关闭的稳定现代特性（如 `RequestIdleCallback`、`OffscreenCanvas`、`FetchPriority`、`CSSSubgrid` 等）。
3. **智能 User-Agent 伪装**：
   - 默认伪装为现代 `Safari 18.4`（`Version/18.4 Mobile/15E148 Safari/604.1`）绕过前端版本过低拦截，支持快捷切换「桌面端 Mac 模式」或针对特定域名回退原生 `iOS 16.4` UA。

### 模块 3：GitHub 双向书签云同步 + 一键导入本机 Safari 书签（`BookmarkSyncEngine.swift`）
用户已明确选择 **GitHub Gist / 仓库双向同步（兼容电脑端 Floccus 插件）**：
1. **数据结构与防冲突合并**：
   - 支持多级文件夹树、书签排序、起始页快捷收藏（Favorites）标记，以及软删除墓碑表（`Tombstone` 记录 `url/id + deletedAt`），按 `updatedAt` 时间戳实现多端增量合并，绝不互相覆盖或复活已删书签。
2. **双模式 GitHub 云端引擎（纯原生 `URLSession`）**：
   - **GitHub Gist 模式（默认最简）**：填入具备 `gist` 权限的 GitHub Token；若未填 Gist ID，首次同步自动创建私有 Secret Gist 并持久化 ID，同时写入 `jetbrowser-bookmarks.json`（完整元数据）与 `bookmarks.html`（标准 Netscape 书签格式，兼容 Floccus）；
   - **GitHub 仓库文件模式（深度对接电脑端 Floccus）**：支持配置 `owner/repo`、`branch` 与文件路径（支持读写 `.html` 与 Floccus 默认 `.xbel` XML 树格式），通过 GitHub Contents API 自动双向同步电脑 Chrome / Edge / Firefox 书签。
3. **自动同步时机与本机迁移**：
   - 启动静默增量拉取、增删改书签后 5 秒防抖自动推送，并提供手动「立即同步」状态栏；
   - 支持巨魔无沙盒**安全只读拷贝解析 `/var/mobile/Library/Safari/Bookmarks.db`（SQLite）**一键迁入系统原厂 Safari / iCloud 存量书签，同时支持本地 `.html` / `.json` 导入导出。

### 模块 4：单手底部悬浮地址栏与多空间浏览器 UI（`BrowserViewController.swift`）
用户已明确选择 **底部悬浮地址栏（支持设置切回顶部）**：
1. **底部灵动胶囊地址栏（`BottomBarView.swift`）**：
   - 单手拇指触达：后退/前进、锁/盾状态图标、精简域名、刷新/停止、加载进度条、标签计数徽标、`•••` 快捷菜单；
   - **左右横滑地址栏秒切相邻标签**（最右端左滑快速新建标签，带轻触觉反馈）；
   - 向下滚动网页自动收缩避让，上滑立即展开；输入网址/搜索词时自动贴合软键盘顶部（内置 Google / Bing / DuckDuckGo / Baidu / 自定义搜索引擎切换与剪贴板网址一键直达）；
   - 设置面板支持一键切换「底部悬浮地址栏 / 顶部经典地址栏」。
2. **零内存原生起始页（`StartPageView.swift`）**：
   - 新开空白标签页使用纯 UIKit 渲染个人收藏宫格与最近同步书签，未访问网页前不拉起 `WebContent` 进程（0 MB 网页内存占用）。
3. **多账号分身与无痕标签抽屉（`TabSwitcherSheet.swift`）**：
   - 双列卡片视图 + 顶部空间切换：**默认空间 / 分身空间 1 & 2（复用三层 `_WKWebsiteDataStoreConfiguration` 持久化物理隔离） / 无痕隐私空间（`nonPersistentDataStore` 一键销毁）**；
   - 支持固定常驻标签（Pinned Tabs）、页内查找关键词、浏览历史记录管理、长按保存图片与原生文件下载导出。

### 模块 5：轻量油猴脚本管理器 + Loon 互补网页净化（`UserscriptManager.swift`）
用户已有 **Loon 去广告**，因此绝不内置臃肿域名规则库，仅做 DOM 层精准互补：
1. **轻量油猴引擎（`.user.js`）**：
   - 解析 `==UserScript==` 头（`@name`、`@match`、`@include`、`@exclude`、`@run-at document-start|document-end|document-idle`）；
   - 支持 `GM_addStyle`、`GM_getValue`、`GM_setValue`、`GM_deleteValue`、`GM_registerMenuCommand`（挂载到页面 `•••` 菜单）及原生 `URLSession` 代理免跨域的 `GM_xmlhttpRequest`；
   - 点击任意 `*.user.js` 链接（如 GreasyFork / GitHub Raw）自动拦截弹窗一键安装，支持粘贴 URL 更新、内置代码编辑器新建/修改脚本，并预置 3 个可选关闭的实用脚本（解除禁止复制、移动端免跳 App 展开全文、强制允许双指缩放）。
2. **Loon 互补页面净化（`DOMPurifier`）**：
   - 默认拦截非用户手势触发的恶意 `window.open` 弹窗；
   - 使用零内存开销的原生 `WKContentRuleList`（`css-display-none`）折叠广告请求被 Loon `REJECT` 后残留的常见空白占位框（可在设置或单站点一键开关）。

### 模块 6：4GB 内存闲置标签自动脱水休眠与 Jetsam 防杀守护
继承 `JetWeb v0.2.1` 低功耗调优成果：
- **闲置标签自动无损脱水**：可设 10 / 20 / 30 / 60 分钟未访问自动销毁后台标签 `WebView` 腾出内存，完整保留标题、URL 与阅读滚动位置 `yRatio`，切回时无感恢复；
- **系统内存告警联动**：收到 `didReceiveMemoryWarning` 时自动按最久未访问顺序脱水后台普通标签（优先保护当前标签与固定标签）；
- **0% 后台耗电**：不使用后台静音音频保活，退后台仅异步调用一次 `jetbrowserctl --bg-guard` 抬升 Jetsam 水位防止切去微信再切回时白屏重载，待机零耗电。

---

## 三、CI 编译与自动化验证门禁

1. `.github/workflows/build-jetbrowser.yml`：在 `macos-latest` 编译 `JetBrowser` 主程序（Swift + ObjC Bridge）与 `jetbrowserctl`（C），使用 `ldid` 注入权限签名并打包 `JetBrowser.tipa`，遇到 `v*` tag 自动发布 GitHub Release。
2. `scripts/verify-jetbrowser.py`：严格校验 Mach-O `arm64` 架构、`MinimumOSVersion == 15.0`、`JB_VERSION == Info.plist(CFBundleShortVersionString)`、`ldid -e` 导出权限与 `entitlements-*.plist` 完全一致，以及 `Info.plist` 已正确声明 `http` / `https` 默认浏览器 URL Schemes。
3. 每次发版同步输出并提交 `docs/HANDOVER.md` 工作交接文档。
