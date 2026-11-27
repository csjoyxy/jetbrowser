# JetBrowser

专为 **iOS 15.0+**（核心主力真机环境：**iPhone 11 / iOS 16.4.1 / 4GB RAM / TrollStore**）打造的超轻量（~1 MB）、零发热省电、可设为系统默认浏览器的现代主力浏览器（`com.lili.jetbrowser`）。

- **完整立项与开发实施方案**：[`docs/PLAN.md`](docs/PLAN.md)
- **当前版本工作交接文档**：[`docs/HANDOVER.md`](docs/HANDOVER.md)

---

## 核心特性（`v0.1.0`）

1. **TrollStore 特权底座 & iOS 系统默认浏览器**
   - 注册 `http` / `https` / `jetbrowser` URL Schemes 与 `com.apple.developer.web-browser` 权限，安装后可在「**iOS 设置 → JetBrowser → 默认浏览器 App**」设为系统默认浏览器；
   - **系统锁定模式（Lockdown Mode）实时豁免联动**：支持 `LockdownBypass` 白名单检测与 `"WKCaptivePortalModeContainerConfigurationChanged"` Darwin 通知热切换，满血运行 JIT / WebAssembly / WebGL 与网页图标字体；
   - **一键外部浏览器接力**：页面菜单可直接跳转 **系统 Safari**（经由 `LSApplicationWorkspace` 定向拉起 `com.apple.mobilesafari`，不回跳自身）、**Reynard**、Firefox、Chrome、Alook 兜底极少数特殊页面。

2. **iOS 16.4 WebKit「软内核升级」引擎（0 额外物理内存）**
   - 在 `.atDocumentStart` 注入 ES2023–ES2026 标准兼容层：`requestIdleCallback`、`scheduler.postTask` / `yield`、`ReadableStream[Symbol.asyncIterator]` / `values()`、`Promise.withResolvers` / `try`、`Object/Map.groupBy`、`URL.parse` / `canParse`、`AbortSignal.any` / `timeout`、`Set.prototype` 集合运算、`Iterator` 辅助方法、`Array.prototype` 不可变方法、`RegExp.escape`、`Error.isError`、`Uint8Array.fromBase64/toBase64/fromHex/toHex`；
   - 安全反射解锁 iOS 16.4 WebKit 隐藏现代特性开关（`RequestIdleCallback`、`OffscreenCanvas`、`FetchPriority`、`CSSSubgrid`、`CSSNesting` 等）；
   - 默认伪装 `Safari 18.4` UA，支持一键切换「桌面端 Mac」或按域名回退原生 `iOS 16.4`。

3. **GitHub 双向书签云同步 + 本机 Safari 书签迁入**
   - **GitHub Gist 模式**：填入 PAT Token（存系统钥匙串）自动创建私有 Secret Gist，同时同步 `jetbrowser-bookmarks.json` 与标准 `bookmarks.html`；
   - **GitHub 仓库文件模式**：支持读写 `.xbel`（兼容电脑 Chrome/Edge 的 **Floccus** 插件）与 `.html`，带时间戳与软删除墓碑防冲突合并及 5 秒防抖自动推送；
   - 支持巨魔无沙盒**只读拷贝解析 `/var/mobile/Library/Safari/Bookmarks.db`** 一键迁入本机 Safari 存量书签，以及本地 `.html` / `.xbel` / `.json` 导入导出。

4. **单手底部灵动悬浮地址栏与多空间隔离**
   - 默认单手底部胶囊地址栏：**横滑秒切标签 / 最右端左滑新建**、滚动自动收缩、输入态贴合软键盘顶部含剪贴板直达，支持设置切换回顶部经典模式；
   - 0 MB 内存原生 UIKit 起始页；
   - 4 空间抽屉：**默认共享 / 分身 1 & 2（独立持久化 `WKWebsiteDataStore`） / 无痕隐私（关闭即焚）**，支持固定标签、页内查找、历史记录、长按保存图片与 `WKDownload` 原生下载导出。

5. **轻量油猴引擎（`.user.js`）+ Loon 互补页面净化**
   - 支持 `==UserScript==` 头解析、`GM_addStyle` / `GM_getValue` / `GM_setValue` / `GM_deleteValue` / `GM_registerMenuCommand` / 跨域 `GM_xmlhttpRequest`、点击 `*.user.js` 一键安装、内置编辑器及 3 个预置开关脚本（解除禁止复制、移动端免跳 App 展开全文、强制允许双指缩放）；
   - 零内存开销 `WKContentRuleList` 折叠被 Loon `REJECT` 后的空白广告占位框 + 拦截非手势恶意 `window.open` 弹窗。

6. **4GB 内存闲置脱水休眠与 0 耗电 Jetsam 守卫**
   - 闲置 10/20/30/60 分钟自动休眠释放 `WebContent` 内存，保留阅读位置 `yRatio` 唤醒无感恢复；
   - 无后台静音音频保活，退后台仅短时拉起 `jetbrowserctl --bg-guard` 防白屏重载，待机 0% CPU 零耗电。

---

## 构建与验包

推送代码至 `main` 或打 `v*` 标签后，[`.github/workflows/build-jetbrowser.yml`](.github/workflows/build-jetbrowser.yml) 会在 `macos-latest` 自动完成：
1. 使用 `-miphoneos-version-min=15.0` / `-target arm64-apple-ios15.0` 编译 `jetbrowserctl` 与 `JetBrowser`；
2. 使用 `ldid` 注入 `src/entitlements-helper.plist` 与 `src/entitlements-app.plist` 签名打包 `JetBrowser.tipa`；
3. 执行 `python3 scripts/verify-jetbrowser.py --tipa src/JetBrowser.tipa` 全项校验通过后挂载 GitHub Release。
