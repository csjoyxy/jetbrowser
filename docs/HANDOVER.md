# JetBrowser 工作交接文档（当前版本：`v0.1.1`）

> 更新日期：2026-11-28
> 仓库：`https://github.com/csjoyxy/jetbrowser`
> 当前发版提交：`2f9d3a7`（Tag: `v0.1.1`，Release Actions Run: `46088580008`）
> Bundle ID：`com.lili.jetbrowser`（Root 提档与 DataVault 助手：`com.lili.jetbrowser.ctl`）
> 目标环境：iOS 15.0+（核心主力真机：**iPhone 11 / iOS 16.4.1 / 4GB RAM / TrollStore**，编译目标 `-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）
> 兄弟参考底座：`https://github.com/csjoyxy/jetweb`

---

## 一、项目定位与核心架构速览

**JetBrowser**（`com.lili.jetbrowser`）是专为 iOS 15/16+ 巨魔（TrollStore）老设备打造的超轻量（`~777 KB`）、零待机耗电、支持**免进系统设置应用内一键注册为 iOS 系统全局默认浏览器**的现代主力浏览器。

### 核心模块清单
| 文件路径 | 核心职责 |
| --- | --- |
| `src/app/AppMain.swift` | `@main` 入口、首个 `WKWebView` 创建前完成进程级锁定模式豁免、接管系统默认浏览器 `http/https/jetbrowser` URL 与 `NSUserActivityTypeBrowsingWeb` 唤起 |
| `src/app/BrowserViewController.swift` | 浏览器主控：四空间多标签管理、闲置标签无损脱水与滚动进度 `scrollYRatio` 恢复、`didReceiveMemoryWarning` LRU 自救、退后台 `0%` 耗电 `jetbrowserctl --bg-guard` 护航、原生文件下载与长按保存图片 |
| `src/app/BottomBarView.swift` | 单手底部灵动悬浮胶囊地址栏（支持切回顶部）、横滑胶囊秒切/新建标签、下滑自动收缩迷你胶囊、贴合软键盘顶部的 Omnibar 搜索建议栏与页内查找栏 |
| `src/app/StartPageView.swift` | 零内存原生 UIKit 起始页（未访问网页不拉起 `WebContent` 进程）、顶栏常驻「设置」按钮、免进系统设置「一键设为默认浏览器」状态横幅、个人收藏四列宫格、剪贴板链接直达、Safari 导入与 GitHub 云同步卡片 |
| `src/app/TabSwitcherSheet.swift` | 双列卡片标签抽屉 + 顶部四空间切换（默认 / 分身 1 / 分身 2 / 无痕隐私一键销毁）、常驻固定标签（Pinned Tabs）与跨空间分身打开 |
| `src/app/WebCompatEngine.swift` | iOS 16.4 WebKit 软内核升级引擎：`.atDocumentStart` 零额外内存注入 ES2023~ES2026 标准库垫片 + 智能 `Safari 18.4` / 桌面 Mac / 原生 iOS UA 切换 |
| `src/app/BookmarkSyncEngine.swift` | 多级书签树 + `Tombstone` 软删除时间戳增量合并、GitHub Secret Gist 与 GitHub 仓库（`.xbel` / `.html` / `.json`，深度兼容电脑 Floccus）双向同步、APFS DataVault 解锁 + `jetbrowserctl --copy-safari-db` + `WebBookmarks.framework` 三重通道一键迁移 Safari 书签 |
| `src/app/UserscriptManager.swift` | 轻量 `.user.js` 油猴脚本引擎：`==UserScript==` 解析、`GM_*` 与免跨域原生代理 `GM_xmlhttpRequest`（带一次性会话令牌防网页伪造）、`*.user.js` 链接拦截一键安装、内置编辑器与 3 款实用脚本 |
| `src/app/DOMPurifier.swift` | Loon 去广告互补净化：原生零内存 `WKContentRuleList`（`css-display-none`）折叠被 `REJECT` 后的空白广告框 + 手势门控恶意 `window.open` 弹窗拦截 |
| `src/app/BrowserSettingsView.swift` | SwiftUI（iOS 15.0 原生兼容）全局设置页（内置 LaunchServices 默认浏览器实时状态与一键切换/恢复原厂 Safari）、书签与云同步中心、油猴脚本工作台、浏览历史与下载文件管理器、运行诊断日志查看器 |
| `src/app/GlassPalette.swift` / `ErrorOverlayView.swift` / `Logger.swift` / `Models.swift` | WCAG AA 毛玻璃语义调色盘、圆角徽标与悬浮提示条、自签名证书信任错误页、256KB 轮转诊断日志、配置与历史记录持久化 |
| `src/app/JetBrowserBridge.h` / `.m` | C/ObjC 桥接：`posix_spawn` root persona(99) 拉起 `jetbrowserctl`、Safari DataVault 书签库暂存与 `WebBookmarks.framework` 动态读取、`CoreServices`（`LSClaimBinding` / `LSApplicationWorkspace`）默认浏览器直连读写与原子态切换、WebKit 隐藏特性安全反射解锁、三层独立 `WKWebsiteDataStore`、`LockdownBypass` 联动 |
| `src/jetbrowserctl.c` | 纯 C 短时 root 助手（`--probe` / `--copy-safari-db` / `--query` / `--trim` / `--apply` / `--bg-guard`），任务完成即退，零常驻守护耗电 |
| `src/entitlements-app.plist` / `src/entitlements-helper.plist` / `src/app/Info.plist` / `src/app/Settings.bundle/Root.plist` | 系统默认浏览器特权、Safari APFS DataVault（`com.apple.private.security.storage.Safari`）、LaunchServices 默认处理器修改特权、无沙盒容器管理与 `Settings.bundle` |
| `scripts/verify-jetbrowser.py` / `.github/workflows/build-jetbrowser.yml` | GitHub Actions 自动编译打包与 Mach-O `arm64` / `minos=15.0` / 签名权限 / Safari DataVault 权限 / `Settings.bundle` / 默认浏览器协议严格门禁 |

---

## 二、版本演进记录

### `v0.1.1`（2026-11-28）—— 巨魔真机三大核心问题根因修复与交互升级
针对 iPhone 11（iOS 16.4.1 / TrollStore）真机实测反馈的三项问题完成底层根因修复：
1. **修复「巨魔安装无法读取 Safari 书签」**：
   - **根因**：iOS 14.5~16.4+ 中 `/private/var/mobile/Library/Safari/` 受 XNU 内核 APFS **DataVault（`UF_DATAVAULT`）** 保护，仅靠 `no-sandbox` 或 `uid=0` 仍会被 `apfs_vnop_lookup` 返回 `EPERM`，必须持有 `com.apple.private.security.storage.Safari` 权限。
   - **方案**：在 `entitlements-app.plist` 与 `entitlements-helper.plist` 注入 `com.apple.private.security.storage.Safari`、`com.apple.private.security.storage-exempt.heritable`、`com.apple.private.webbookmarks.settings` 等 DataVault 特权；实现三重读取通道（① `JBBridgeStageSafariBookmarksDB` POSIX `open(O_RDONLY)` 多路径暂存拷贝含 `-wal/-shm` → ② `jetbrowserctl --copy-safari-db` root 拷贝兜底 → ③ `JBBridgeReadSafariBookmarksViaFramework` 动态调用 `WebBookmarks.framework` `WBCollectionConfiguration` + `WebBookmarkCollection` 兜底）。
2. **修复「巨魔安装没有设置选项」与「无法设置默认浏览器」**：
   - **根因**：TrollStore 安装的应用注册为 `ApplicationType = "System"`（维持重启/注销后 CoreTrust 免签可启动所必需），而 iOS `Settings.app`（`Preferences.framework` 的 `+[PSSystemPolicyManager _shouldIncludeProxy:]`）硬编码过滤掉了所有 `"System"` 应用，导致系统设置列表中不显示 `JetBrowser`，用户无法进入系统设置修改默认浏览器。
   - **方案**：
     - **应用内一键设为系统默认浏览器**：补充 `com.apple.private.canModifyAppLinkPermissions`、`com.apple.private.coreservices.lsuseractivityd.LSAlwaysPick`、`com.apple.lsapplicationworkspace.rebuildappdatabases` 特权，在 `JetBrowserBridge.m` 实现 `JBBridgeCurrentDefaultBrowserBundleID`（`LSClaimBinding` 实时探测）与 `JBBridgeSetDefaultBrowser`（直接调用 `LSApplicationWorkspace` `setDefaultWebBrowserToApplicationRecord:completionHandler:` + `setDefaultURLHandlerForScheme:to:completion:` + `LSSetDefaultHandlerForURLScheme`，并在 `lsd` 校验 `User` 类型时自动执行毫秒级 `User -> 绑定 -> 恢复 System` 原子安全切换，确保注销后依然 100% 可启动），同时提供**一键恢复系统原厂 Safari 为默认浏览器**按钮；
     - **起始页显式设置入口 + 内置 `Settings.bundle`**：在 `StartPageView` 右上角新增常驻 **「设置」** 胶囊按钮，并在未设为默认浏览器时展示一键横幅；同时随包附带 `Settings.bundle/Root.plist`。
3. **修复真机截图 `IMG_2838.png` 发现的两处 UI 布局瑕疵**：
   - 为 `StartPageView.makeRecentRow` 的 `chevron.right` 补充固定宽高（`10×14`）与 `.required` 水平抗拉伸优先级，消除箭头横向拉长变形；
   - 将 `StartPageView.scrollView.contentInsetAdjustmentBehavior` 设为 `.never`，消除顶部 `"JetBrowser"` 标题被安全区重复偏移裁切的问题。

### `v0.1.0`（2026-11-27）—— 全新从零构建首发版
- 完成六大核心模块首发构建与 `JetBrowser.tipa` 门禁验证发布（Commit: `ef322a3`，Run: `46039336659`）。

---

## 三、交付产物与门禁校验信息（`v0.1.1`）

- **GitHub Release 页面**：`https://github.com/csjoyxy/jetbrowser/releases/tag/v0.1.1`
- **`JetBrowser.tipa` 下载直链**：`https://github.com/csjoyxy/jetbrowser/releases/download/v0.1.1/JetBrowser.tipa`
- **安装包大小 / SHA-256**：`795,619 bytes`（`~777.0 KB`） / `33d0e9d6d00c7491dd71fdb1ad0e13f71b18d77b22c1d35d2534a25516950235`
- **验包门禁状态**：`scripts/verify-jetbrowser.py` 全项 `STATUS: VERIFIED`（零 C/ObjC/Swift 编译警告，Mach-O ARM64、`MinimumOSVersion == 15.0`、`http/https/jetbrowser` URL Schemes、`Settings.bundle/Root.plist`、`LC_CODE_SIGNATURE`、`com.apple.private.security.storage.Safari == True`、`entitlements-app.plist` 与 `entitlements-helper.plist` 100% 一致、`JB_VERSION == CFBundleShortVersionString == 0.1.1`）

---

## 四、关键红线与后续迭代注意事项（必读）

1. **严守 iOS 15.0+ 编译与 Xcode 26 SDK 兼容红线**：
   - 编译参数固定 `-target arm64-apple-ios15.0` 与 `-miphoneos-version-min=15.0`；
   - `WKContentRuleListStore.default()` 在新版 SDK 中导入为可选类型 `WKContentRuleListStore?`，必须安全解包；
   - 四参数 `webView.evaluateJavaScript(_:in:in:completionHandler:)` 的闭包签名为 `(Result<Any, any Error>) -> Void`；`WKWebsiteDataStore.removeData(ofTypes:modifiedSince:completionHandler:)` 的闭包不可传 `nil`（传 `{}`）；
   - 严禁未加 `#available` 直接调用 `NavigationStack` 等 iOS 16+ 专属 SwiftUI API；涉及私有 WebKit / CoreServices / WebBookmarks SPI 一律通过 `NSClassFromString` / `NSSelectorFromString` / `JBPrivateDynamicObject` + `@try/@catch` 封装在 `JetBrowserBridge.m`。
2. **严守 TrollStore `System` 注册态安全红线**：
   - 任何涉及 `registerApplicationDictionary:` 的调用必须保留完整 `Entitlements` 与 `Container` 字典，且必须在 `@finally` 中无条件恢复 `ApplicationType = @"System"`，严禁让应用停留在 `"User"` 状态导致设备注销（Respring）后无法启动。
3. **严守 `scripts/verify-jetbrowser.py` 验包门禁与交接规范**：
   - 每次升级版本号时，**必须同步更新** `src/app/JetBrowserBridge.h` 的 `#define JB_VERSION` 与 `src/app/Info.plist` 的 `CFBundleShortVersionString`；
   - C / ObjC 源码中统一使用 `//` 单行注释；
   - **每发布一个新版本，必须同步更新 `docs/HANDOVER.md` 并向用户输出当期完整工作交接文档**。
