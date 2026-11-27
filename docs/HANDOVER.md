# JetBrowser 工作交接文档（当前版本：`v0.1.0`）

> 更新日期：2026-11-27
> 仓库：`https://github.com/csjoyxy/jetbrowser`
> 主分支首发构建提交：`ef322a3`（Tag: `v0.1.0`，Release Actions Run: `46039336659`）
> Bundle ID：`com.lili.jetbrowser`（Root 提档助手：`com.lili.jetbrowser.ctl`）
> 目标环境：iOS 15.0+（核心主力真机：**iPhone 11 / iOS 16.4.1 / 4GB RAM / TrollStore**，编译目标 `-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）
> 兄弟参考底座：`https://github.com/csjoyxy/jetweb`（继承 `v0.2.1` 已在 iOS 16.4.1 真机验证通过的 POSIX persona 提权、三层持久化隔离容器、锁定模式豁免联动与 XNU Jetsam 护航技术）

---

## 一、项目定位与核心架构速览

**JetBrowser**（`com.lili.jetbrowser`）是专为 iOS 15/16+ 巨魔老设备打造的超轻量（~1 MB）、零待机耗电、可注册为 **iOS 系统全局默认浏览器** 的现代主力浏览器。

### 核心模块清单
| 文件路径 | 核心职责 |
| --- | --- |
| `src/app/AppMain.swift` | `@main` 入口、首个 `WKWebView` 创建前完成进程级锁定模式豁免、接管系统默认浏览器 `http/https/jetbrowser` URL 与 `NSUserActivityTypeBrowsingWeb` 唤起 |
| `src/app/BrowserViewController.swift` | 浏览器主控：四空间多标签管理、闲置标签无损脱水与滚动进度 `scrollYRatio` 恢复、`didReceiveMemoryWarning` LRU 自救、退后台 `0%` 耗电 `jetbrowserctl --bg-guard` 护航、原生文件下载与长按保存图片 |
| `src/app/BottomBarView.swift` | 单手底部灵动悬浮胶囊地址栏（支持切回顶部）、横滑胶囊秒切/新建标签、下滑自动收缩迷你胶囊、贴合软键盘顶部的 Omnibar 搜索建议栏与页内查找栏 |
| `src/app/StartPageView.swift` | 零内存原生 UIKit 起始页（未访问网页不拉起 `WebContent` 进程）、个人收藏四列宫格、剪贴板链接直达、Safari 导入与 GitHub 云同步卡片 |
| `src/app/TabSwitcherSheet.swift` | 双列卡片标签抽屉 + 顶部四空间切换（默认 / 分身 1 / 分身 2 / 无痕隐私一键销毁）、常驻固定标签（Pinned Tabs）与跨空间分身打开 |
| `src/app/WebCompatEngine.swift` | iOS 16.4 WebKit 软内核升级引擎：`.atDocumentStart` 零额外内存注入 ES2023~ES2026 标准库垫片 + 智能 `Safari 18.4` / 桌面 Mac / 原生 iOS UA 切换 |
| `src/app/BookmarkSyncEngine.swift` | 多级书签树 + `Tombstone` 软删除时间戳增量合并、GitHub Secret Gist 与 GitHub 仓库（`.xbel` / `.html` / `.json`，深度兼容电脑 Floccus）双向同步、只读拷贝解析 `/var/mobile/Library/Safari/Bookmarks.db`（含 WAL）一键迁移 |
| `src/app/UserscriptManager.swift` | 轻量 `.user.js` 油猴脚本引擎：`==UserScript==` 解析、`GM_*` 与免跨域原生代理 `GM_xmlhttpRequest`（带一次性会话令牌防网页伪造）、`*.user.js` 链接拦截一键安装、内置编辑器与 3 款实用脚本 |
| `src/app/DOMPurifier.swift` | Loon 去广告互补净化：原生零内存 `WKContentRuleList`（`css-display-none`）折叠被 `REJECT` 后的空白广告框 + 手势门控恶意 `window.open` 弹窗拦截 |
| `src/app/BrowserSettingsView.swift` | SwiftUI（iOS 15.0 原生兼容）全局设置页、书签与云同步中心、油猴脚本工作台、浏览历史与下载文件管理器、运行诊断日志查看器 |
| `src/app/GlassPalette.swift` / `ErrorOverlayView.swift` / `Logger.swift` / `Models.swift` | WCAG AA 毛玻璃语义调色盘、圆角徽标与悬浮提示条、自签名证书信任错误页、256KB 轮转诊断日志、配置与历史记录持久化 |
| `src/app/JetBrowserBridge.h` / `.m` | C/ObjC 桥接：`posix_spawn` root persona(99) 拉起 `jetbrowserctl`、WebKit 隐藏现代实验特性安全反射解锁、三层独立 `WKWebsiteDataStore`、`LockdownBypass` 容器白名单检测与 Darwin 热通知、`LSApplicationWorkspace` 直拉原厂 Safari |
| `src/jetbrowserctl.c` | 纯 C 短时 root 助手（`--probe` / `--query` / `--trim` / `--apply` / `--bg-guard`），任务完成即退，零常驻守护耗电 |
| `src/entitlements-app.plist` / `src/entitlements-helper.plist` / `src/app/Info.plist` | 系统默认浏览器特权、无沙盒容器管理、GPU IOKit 客户端与外部浏览器协议白名单 |
| `scripts/verify-jetbrowser.py` / `.github/workflows/build-jetbrowser.yml` | GitHub Actions 自动编译打包与 Mach-O `arm64` / `minos=15.0` / 签名权限 / 默认浏览器协议严格门禁 |

---

## 二、版本演进与 `v0.1.0` 首发交付内容

### `v0.1.0`（2026-11-27）—— 全新从零构建首发版
1. **系统默认浏览器与锁定模式满血豁免**：
   - 完整配置 `com.apple.developer.web-browser` 与 `http` / `https` / `jetbrowser` URL Schemes 及 `NSUserActivityTypeBrowsingWeb`；
   - 默认在进程启动早期豁免锁定模式（满血启用 JIT / WebAssembly / WebGL / 网页图标字体），同时支持 `LockdownBypass` 白名单自动联动与单站点高危强制锁定隔离；
   - 内置外部浏览器接力菜单，精准对接 `Reynard`（`reynard://open?url=...`）及系统原厂 `MobileSafari`（通过 `LSApplicationWorkspace` 指定 `com.apple.mobilesafari` 打开，避免默认浏览器自回环）。
2. **ES2023 ~ ES2026 软内核升级与实验特性解锁**：
   - 全量实现并经自动化单测校验 `Promise.withResolvers`、`Promise.try`、`ReadableStream` 异步迭代器、`scheduler.postTask/yield`、`requestIdleCallback`、`Object/Map.groupBy`、`URL.parse/canParse`、`AbortSignal.any/timeout`、`Set.prototype` 七大集合方法、`Iterator` 原型链十一大惰性方法、`Array.prototype` 不可变方法、`RegExp.escape`、`Error.isError`、`Uint8Array` Base64/Hex 编解码；
   - 安全反射开启 `WKPreferences` 内置现代特性，默认伪装 `Safari 18.4` 移动端 UA。
3. **GitHub Gist / 仓库（Floccus）双向书签同步与 Safari 书签迁移**：
   - 支持 Gist 自动建库双格式输出（`jetbrowser-bookmarks.json` + `bookmarks.html`）与 GitHub 仓库 `.xbel` / `.html` / `.json` 双向增量同步；
   - 支持巨魔无沙盒只读复制 `/var/mobile/Library/Safari/Bookmarks.db`（含 `-wal`/`-shm`）到临时目录安全解析导入。
4. **单手底部胶囊 UI、四空间分身、油猴脚本、Loon 互补净化与 4GB 内存脱水守护**：
   - 完成底部/顶部可切换胶囊地址栏、横滑切标签、零内存原生起始页、双列多空间标签抽屉、`.user.js` 引擎、Loon 互补 `WKContentRuleList` 以及闲置无损脱水 + `jetbrowserctl --bg-guard` 零耗电后台防杀。

---

## 三、交付产物与门禁校验信息（`v0.1.0`）

- **GitHub Release 页面**：`https://github.com/csjoyxy/jetbrowser/releases/tag/v0.1.0`
- **`JetBrowser.tipa` 下载直链**：`https://github.com/csjoyxy/jetbrowser/releases/download/v0.1.0/JetBrowser.tipa`
- **安装包大小 / SHA-256**：`772,600 bytes`（`~754.5 KB`） / `2f0ad5b0d79c7f97a473c8b784aa06aaae0501c494c6fa3b3de4ccabfeea4c28`
- **验包门禁状态**：`scripts/verify-jetbrowser.py` 全项 `STATUS: VERIFIED`（Mach-O ARM64、`MinimumOSVersion == 15.0`、`http/https/jetbrowser` URL Schemes、`LC_CODE_SIGNATURE`、`entitlements-app.plist` 与 `entitlements-helper.plist` 100% 一致、`JB_VERSION == CFBundleShortVersionString == 0.1.0`）

---

## 四、关键红线与后续迭代注意事项（必读）

1. **严守 iOS 15.0+ 编译与 Xcode 26 SDK 兼容红线**：
   - 编译参数固定 `-target arm64-apple-ios15.0` 与 `-miphoneos-version-min=15.0`；
   - `WKContentRuleListStore.default()` 在新版 SDK 中导入为可选类型 `WKContentRuleListStore?`，必须安全解包；
   - 四参数 `webView.evaluateJavaScript(_:in:in:completionHandler:)` 的闭包签名为 `(Result<Any, any Error>) -> Void`；`WKWebsiteDataStore.removeData(ofTypes:modifiedSince:completionHandler:)` 的闭包不可传 `nil`（传 `{}`）；
   - 严禁未加 `#available` 直接调用 `NavigationStack` 等 iOS 16+ 专属 SwiftUI API；涉及私有 WebKit / CoreServices SPI 一律通过 `NSClassFromString` / `NSSelectorFromString` + `@try/@catch` 封装在 `JetBrowserBridge.m`。
2. **严守 `scripts/verify-jetbrowser.py` 验包门禁**：
   - 每次升级版本号时，**必须同步更新** `src/app/JetBrowserBridge.h` 的 `#define JB_VERSION` 与 `src/app/Info.plist` 的 `CFBundleShortVersionString`；
   - C / ObjC 源码中统一使用 `//` 单行注释，避免在块注释内书写路径通配符。
3. **发版与交接规范**：
   - 先推送 `main` 验证 GitHub Actions 编译与 `verify-jetbrowser.py` 全绿，再推送 `vX.Y.Z` tag 自动挂载 `JetBrowser.tipa` 到 GitHub Release；
   - **每发布一个新版本，必须同步更新 `docs/HANDOVER.md` 并向用户输出当期完整工作交接文档**。
