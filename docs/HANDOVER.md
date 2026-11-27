# JetBrowser 工作交接文档（当前版本：`v0.1.0`）

> 更新日期：2026-11-28
> 仓库：`https://github.com/csjoyxy/jetbrowser`
> 目标环境：iOS 15.0+（核心主力真机：**iPhone 11 / iOS 16.4.1 / 4GB RAM**，TrollStore 安装，编译目标 `-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`）

---

## 一、项目定位与核心架构速览

**JetBrowser**（`com.lili.jetbrowser`）是面向 iOS 15/16+ TrollStore 设备的超轻量现代主力默认浏览器，复用了 [`csjoyxy/jetweb`](https://github.com/csjoyxy/jetweb) 经真机验证的底层桥接与 Jetsam 保活机制，并扩展了完整浏览器能力栈。

### 核心模块职责
| 文件路径 | 核心职责 |
| --- | --- |
| `src/app/AppMain.swift` | `@main` 入口，接管冷/热启动 `http`、`https`、`jetbrowser` URL Schemes |
| `src/app/Models.swift` | `BrowserTab`、`BrowserSpace`（默认/分身 1/分身 2/无痕）、`SearchEngineKind`、`BrowserConfig` 持久化、`JBKeychain` 令牌加密存取、`ProcStatus` 与 `MemoryTrimSummary` |
| `src/app/Logger.swift` | `JBLogger` 滚动诊断日志（`/var/mobile/Library/JetBrowser/jetbrowser.log`，256KB 自动轮转）与 URL 脱敏 |
| `src/app/WebCompatEngine.swift` | iOS 16.4 WebKit 软内核升级引擎（ES2023–ES2026 标准库垫片、Safari 18.4 / Mac / iOS 16.4 UA 切换、`scrollRatio` 阅读位置追踪与恢复、输入框对比度修正、JS 报错采集与内存清理） |
| `src/app/BookmarkSyncEngine.swift` | 多级书签树 + 软删除墓碑防冲突合并、GitHub Secret Gist (`json`+`html`) 与仓库 (`xbel`+`html` 兼容 Floccus) 双向同步、5 秒防抖自动推送、Safari `Bookmarks.db` 安全只读拷贝迁入 |
| `src/app/UserscriptManager.swift` | `==UserScript==` 头解析、URL 匹配、同步缓存 `GM_getValue`/`setValue`/`deleteValue`、`GM_addStyle`、`GM_registerMenuCommand`、`URLSession` 代理 `GM_xmlhttpRequest` 及 3 个预置开关脚本 |
| `src/app/DOMPurifier.swift` | 与 Loon 互补的零内存 `WKContentRuleList` (`css-display-none`) 占位框折叠 + 非用户手势 `window.open` 弹窗拦截 |
| `src/app/GlassPalette.swift` | 高对比度 WCAG AA 毛玻璃语义调色盘 `JBGlassPalette` 与控制中心底部菜单 `JBGlassSheetController` |
| `src/app/BottomBarView.swift` | 单手底部悬浮胶囊地址栏（支持顶部切换、横滑切标签/新建、滚动收缩）与贴合软键盘的 `AddressInputOverlayView` |
| `src/app/StartPageView.swift` | 零内存纯 UIKit 原生起始页（0 MB 网页进程占用，展示快捷收藏宫格与最近同步书签） |
| `src/app/TabSwitcherSheet.swift` | 4 空间双列卡片抽屉（默认 / 分身 1 / 分身 2 / 无痕一键焚毁、固定标签、休眠 `0 MB` / 实时内存展示） |
| `src/app/ErrorOverlayView.swift` | 自签名证书与加载失败毛玻璃提示遮罩 |
| `src/app/BrowserSettingsView.swift` | SwiftUI 设置中心、书签管理与云同步面板、油猴脚本编辑器、历史与下载管理、Jetsam 面板与诊断日志查看器 |
| `src/app/BrowserViewController.swift` | 浏览器主控制器：懒加载 `WKWebView` 池（4GB 设备并发上限控制）、45s 离屏省显存、10–60 分钟闲置自动休眠保留 `yRatio`、`didReceiveMemoryWarning` 自救、0 耗电退后台 `--bg-guard`、页内查找、`WKDownloadDelegate` 下载与外部浏览器接力 |
| `src/app/JetBrowserBridge.h` / `.m` | C/ObjC 桥接：`posix_spawn` persona(99) 拉起 `jetbrowserctl`、WebKit PID 读取、三层隔离 `WKWebsiteDataStore`、`LockdownBypass` 容器检测与 Darwin 热同步、`WKPreferences` 隐藏现代特性安全反射解锁、`LSApplicationWorkspace` 直拉系统 Safari |
| `src/jetbrowserctl.c` | 纯 C 短时 root 助手（`--probe` / `--query` / `--trim` / `--apply` / `--bg-guard`），执行完毕即退出、零常驻耗电 |
| `src/entitlements-app.plist` / `src/entitlements-helper.plist` | TrollStore 主程序（含 `com.apple.developer.web-browser`）与 root 助手权限清单 |
| `scripts/verify-jetbrowser.py` & `.github/workflows/build-jetbrowser.yml` | `macos-latest` 自动编译、签名打 `.tipa`、Mach-O/ARM64/`MinimumOSVersion==15.0`/URL Schemes/权限一致性门禁与 Tag Release 发布 |

---

## 二、`v0.1.0` 交付清单与验证状态

### 1. 本次已完成并验证的离线门禁（Linux 开发环境）
- **JavaScript 软内核与脚本沙盒测试（Node.js VM 模拟剥离高版本原生 API 的 iOS 16.4 WebKit 环境）**：
  - 10 份注入脚本语法解析全部通过；
  - `requestIdleCallback`、`scheduler.postTask`/`yield`、`ReadableStream[Symbol.asyncIterator]`、`Promise.withResolvers`/`try`、`Object/Map.groupBy`、`URL.parse`/`canParse`、`AbortSignal.any`/`timeout`、`Set` 集合运算、`Iterator` 辅助方法、`Array` 不可变方法、`RegExp.escape`、`Error.isError`、`Uint8Array` Base64/Hex 全部通过 spec 断言；
  - 油猴 `GM_*` 同步存储/菜单/URL 匹配与非手势 `window.open` 弹窗拦截通过测试。
- **工程静态与验包门禁预检（Python 3）**：
  - `Info.plist` 版本一致性（`JB_VERSION == CFBundleShortVersionString == 0.1.0`）、`MinimumOSVersion == 15.0`、URL Schemes (`http`/`https`/`jetbrowser`)、无后台音频模式校验全部通过；
  - `entitlements-app.plist`（含 `com.apple.developer.web-browser`）与 `entitlements-helper.plist` 完整校验；
  - 8 张应用图标、`build-jetbrowser.yml` 全量 14 个 Swift 文件索引、`jetbrowserctl.c` 字符串前缀长度与注释安全、`DOMPurifier` JSON 规则及 `verify-jetbrowser.py` Mach-O ARM64/`LC_BUILD_VERSION`/`LC_CODE_SIGNATURE` 解析全部通过。

### 2. 远程 CI 构建与 Release 状态
- **构建产物（待推送 GitHub 触发 `macos-latest` Actions 后更新实测值）**：
  - GitHub Release 页面：`https://github.com/csjoyxy/jetbrowser/releases/tag/v0.1.0`（待推送 `main` 与 `v0.1.0` tag 生成）
  - 验包门禁命令：`python3 scripts/verify-jetbrowser.py --tipa src/JetBrowser.tipa`

---

## 三、关键红线与后续接力开发注意事项（必读）

1. **严守 iOS 15.0+ 编译与运行时兼容红线**：
   - 编译参数固定为 `-target arm64-apple-ios15.0` 与 `-miphoneos-version-min=15.0`；
   - SwiftUI / UIKit 禁止无保护调用 iOS 16+ 专属 API（如 `NavigationStack`、`scrollContentBackground` 等）；高版本或私有 WebKit 特性必须经过 `@try/@catch` + `respondsToSelector:` 安全反射封装在 `JetBrowserBridge.m`。
2. **严守 `scripts/verify-jetbrowser.py` 验包门禁**：
   - 每次升版本号时，**必须同步修改** `src/app/JetBrowserBridge.h` 的 `#define JB_VERSION` 与 `src/app/Info.plist` 的 `CFBundleShortVersionString`；
   - 严禁在 `Info.plist` 中加入 `UIBackgroundModes: audio`（保持退后台 0% CPU 零耗电）；
   - C 代码注释中切勿在 `/* ... */` 块注释内包含 `/*/` 路径通配符（统一使用 `//` 单行注释）。
3. **发版与交接规范**：
   - 每次先推送 `main` 观察 GitHub Actions 编译与 `verify-jetbrowser.py` 输出 `STATUS: VERIFIED`，再推送 `vX.Y.Z` 标签触发 GitHub Release 自动挂载 `JetBrowser.tipa`；
   - 每发布一个新版本，同步更新本交接文档（`docs/HANDOVER.md`）记录 Commit SHA、Actions Run ID、`JetBrowser.tipa` 大小及 SHA-256。

---

## 四、真机首次安装后验证建议（iPhone 11 / iOS 16.4.1 / TrollStore）

1. **设为默认浏览器**：TrollStore 安装后前往「iOS 设置 → JetBrowser → 默认浏览器 App」选择 `JetBrowser`，在微信或备忘录点击链接确认自动拉起新标签页。
2. **锁定模式联动与软内核**：打开常见 React/Next.js/AI 流式站点与 WebGL 测试页，确认字体、Canvas 与异步流渲染无白屏报错；在设置页确认 WebKit 隐藏特性已激活。
3. **书签迁入与云同步**：在「书签管理」先试「一键只读导入本机 Safari 书签库」，再填入 GitHub PAT 测试 Gist 自动创建或仓库 `.xbel` 与 Floccus 双向同步。
4. **单手底栏与 4GB 内存护航**：横滑底部地址胶囊切换/新建标签；切至微信停留数分钟后切回，验证当前标签无白屏重载、后台标签按需休眠唤醒并准确恢复 `scrollYRatio`。
