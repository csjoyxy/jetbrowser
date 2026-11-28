# JetBrowser 项目全景技术交接手册（Project Handover Guide）

> **文档目标**：任何接手本项目的开发者或 AI Agent，无需阅读历史聊天记录，仅凭本手册即可 100% 掌握 `JetBrowser` 的架构设计、底层 iOS / TrollStore 私有机制、权限矩阵、编译发布流水线、工程红线与后续路线图，直接开展后续功能研发与维护。

---

## 一、项目名片与当前交付基线

| 维度 | 详细信息 |
| --- | --- |
| **项目名称** | `jetbrowser`（应用显示名：`JetBrowser`） |
| **代码仓库** | `https://github.com/csjoyxy/jetbrowser` |
| **兄弟参考仓库** | `https://github.com/csjoyxy/jetweb`（非重叠视口与镜面毛玻璃 UI 规范参考源） |
| **主程序 Bundle ID** | `com.lili.jetbrowser` |
| **Root 辅助工具 ID** | `com.lili.jetbrowser.ctl`（二进制名：`jetbrowserctl`，随包内嵌于 `JetBrowser.app/`） |
| **当前正式版本** | `v0.1.2`（`CFBundleShortVersionString = 0.1.2`，`JB_VERSION = "0.1.2"`，`CFBundleVersion = 8`） |
| **最低系统兼容红线** | **iOS 15.0+**（编译参数强制锁定 `-target arm64-apple-ios15.0` / `-miphoneos-version-min=15.0`） |
| **核心验证真机环境** | **iPhone 11 / iOS 16.4.1 (`20E252`) / 4GB RAM / TrollStore（巨魔免签常驻）** + Loon 网络分流去广告 |
| **安装包体积** | `~843 KB`（纯原生 Swift UIKit + SwiftUI + Objective-C/C 构建，零第三方臃肿依赖） |
| **正式版下载直链** | `https://github.com/csjoyxy/jetbrowser/releases/download/v0.1.2/JetBrowser.tipa` |

---

## 二、系统总体架构与进程拓扑

```mermaid
flowchart TB
    subgraph App["JetBrowser 主进程 (uid=501 mobile / TrollStore System App)"]
        Entry["AppMain.swift<br/>进程级 Lockdown 豁免 & 外部 http/https 路由入口"]
        VC["BrowserViewController.swift<br/>非重叠视口 + Safari 底栏手势 + 多空间标签生命周期"]
        UI["UIKit / SwiftUI 镜面毛玻璃界面层<br/>StartPageView / BottomBarView / TabSwitcherSheet / GlassPalette / BrowserSettingsView"]
        Engines["业务引擎层<br/>WebCompatEngine (ES2026) / BookmarkSyncEngine / UserscriptManager / DOMPurifier"]
        Bridge["JetBrowserBridge.h/.m (C/ObjC 底层桥接)<br/>CoreServices 默认浏览器 C SPI / DataVault 书签 / WebKit 私有反射"]
    end

    subgraph Spaces["四套物理隔离存储空间 (WKWebsiteDataStore)"]
        S0["默认空间 (.default)"]
        S1["分身空间 1 (UUID: A101...1111)"]
        S2["分身空间 2 (UUID: A101...2222)"]
        S3["无痕隐私 (.nonPersistent)"]
    end

    subgraph Helper["jetbrowserctl 短时 Root 助手 (uid=0, persona 99)"]
        Ctl["src/jetbrowserctl.c<br/>--bg-guard / --apply / --trim / --query / --copy-safari-db<br/>毫秒级执行完毕即退出，0% 后台常驻耗电"]
    end

    subgraph System["iOS 系统守护进程与内核"]
        LSD["lsd (LaunchServicesDaemon)<br/>_LSSetDefaultWebBrowser / _LSSetSchemeHandler"]
        DV["APFS DataVault (UF_DATAVAULT)<br/>/private/var/mobile/Library/Safari/Bookmarks.db"]
        XNU["XNU memorystatus_control<br/>Jetsam 水位与后台优先级保护"]
    end

    Entry --> VC
    VC --> UI
    VC --> Engines
    VC --> Bridge
    VC --> Spaces
    Bridge -->|"dlsym 直调底层同步 C 符号"| LSD
    Bridge -->|"com.apple.private.security.storage.Safari"| DV
    Bridge -->|"posix_spawn (uid=0)"| Ctl
    Ctl --> DV
    Ctl --> XNU
```

### 持久化落盘目录规范
由于应用具备 `no-sandbox` 特权，所有自有配置统一收敛在固定路径 **`/var/mobile/Library/JetBrowser/`**（即便覆盖安装或重装也可平滑保留配置）：
- `config.json`：全局设置、标签页列表（含脱水状态与滚动进度 `scrollYRatio`）、站点独立策略覆盖表（`SitePolicyOverride`）、自签证书信任指纹表；
- `bookmarks.json`：多级书签树 + 软删除墓碑表（`Tombstone`）+ GitHub Gist / Repo（Floccus `.xbel`）同步凭据与状态；
- `userscripts/`：油猴 `.user.js` 脚本元数据、源码与 `GM_setValue` KV 存储；
- `history.json`：最近浏览历史记录（上限自动裁剪）；
- `Downloads/`：网页原生下载文件落盘目录（支持通过系统文件选择器导出或分享）；
- `IsolatedStores/`：当系统私有自定义容器接口不可用时的多账号分身兜底目录；
- `jetbrowser.log`：256 KB 自动轮转运行日志（含默认浏览器底层同步面包屑 `[DEF_BROWSER_STEP]`）。

---

## 三、全量源码目录与模块职责字典

```text
jetbrowser/
├── .github/workflows/
│   └── build-jetbrowser.yml        # macOS GitHub Actions 自动编译、ldid 签名、verify 门禁与 Release/Pre-release 发布流水线
├── docs/
│   └── HANDOVER.md                 # 本项目全景技术交接手册（每次发版必须同步更新）
├── scripts/
│   └── verify-jetbrowser.py        # 严格发版门禁脚本：校验 Mach-O arm64、minos=15.0、签名 SuperBlob、权限一致性、URL Schemes
├── src/
│   ├── entitlements-app.plist      # 主程序 TrollStore / ldid 签名权限清单
│   ├── entitlements-helper.plist   # jetbrowserctl root 助手签名权限清单
│   ├── jetbrowserctl.c             # 纯 C 短时 root 助手（Jetsam 内存水位、进程查询、Safari DataVault 拷贝兜底）
│   └── app/
│       ├── Info.plist              # 应用元数据、http/https/jetbrowser URL Schemes、HTML DocumentTypes、外跳白名单
│       ├── Settings.bundle/
│       │   └── Root.plist          # 标准 Settings.bundle 声明文件
│       ├── JetBrowserBridge.h      # C/ObjC 桥接公开头文件（含全局唯一版本号宏 #define JB_VERSION）
│       ├── JetBrowserBridge.m      # 核心底层桥接：CoreServices 默认浏览器 C SPI、DataVault 书签、WebKit 私有开关、root 助手调度
│       ├── AppMain.swift           # @main 入口、UIApplicationDelegate、首个 WebView 前锁定模式豁免、外部链接唤起分发
│       ├── Models.swift            # 数据模型：四空间枚举、PopupPolicy 三态策略、搜索引擎、外部浏览器接力候选、配置持久化
│       ├── Logger.swift            # 线程安全 256KB 自动轮转日志器 JBLog()
│       ├── GlassPalette.swift      # JetWeb 同款镜面毛玻璃视觉引擎：语义色板、斜向高光边框、JBGlassSheetController 抽屉与悬浮横幅
│       ├── StartPageView.swift     # 0 MB WebContent 原生起始页：默认浏览器提示卡、个人收藏宫格、剪贴板直达、最近书签
│       ├── BottomBarView.swift     # 底部/顶部灵动悬浮地址栏（Safari 收缩态极窄域名条 + 横滑切标签 + 贴键盘 Omnibar + 页内查找）
│       ├── TabSwitcherSheet.swift  # 双列卡片多空间标签抽屉 + JetWeb 悬浮镜面毛玻璃操作坞（单行不折行 TabDockActionPill）
│       ├── BrowserViewController.swift # 浏览器主控制器：非重叠视口、Safari 手势、OAuth window.opener 子窗口、无损脱水、下载与证书处理
│       ├── BrowserSettingsView.swift   # SwiftUI 设置中心（iOS 15 兼容）：默认浏览器一键切换、书签同步、油猴工作台、历史、下载、日志
│       ├── WebCompatEngine.swift   # iOS 16.4 WebKit 软升级：ES2023~ES2026 标准库垫片、交互手势增强、深浅色输入框对比度修复
│       ├── BookmarkSyncEngine.swift# 书签树增量合并、GitHub Gist / Repo (.xbel/.html/.json) 双向同步、Safari 书签三重导入
│       ├── UserscriptManager.swift # 轻量油猴 .user.js 解析、GM_* API、免跨域原生代理 GM_xmlhttpRequest 与内置脚本库
│       ├── DOMPurifier.swift       # Loon 去广告互补 WKContentRuleList (css-display-none) + 4.0s 手势弹窗识别窗口
│       └── ErrorOverlayView.swift  # 网络异常与自签名 TLS 证书一键指纹豁免可视化覆盖页
└── README.md                       # 项目概览说明
```

---

## 四、四大核心底层机制深度拆解（接手必读）

### 4.1 免进系统设置 · 一键设为 iOS 系统全局默认浏览器（`JetBrowserBridge.m`）
这是巨魔（TrollStore）浏览器在 iOS 15/16 上最关键也最容易踩坑的机制：
1. **为什么不能去 iOS「系统设置」里选？**
   - TrollStore 安装的应用必须注册为 `ApplicationType = "System"`，否则设备注销（Respring）或重启后 CoreTrust 校验姿态会使其无法从桌面点击启动。
   - 而 iOS `Preferences.framework` 的 `+[PSSystemPolicyManager _shouldIncludeProxy:]` 硬编码隐藏了所有 `"System"` 类型第三方应用，所以系统设置根目录根本看不到 `JetBrowser`。
2. **为什么直接调 `[LSApplicationWorkspace setDefaultWebBrowserToApplicationRecord:completionHandler:]` 会失败？**
   - 逆向 `CoreServices.framework` 证实：该上层 Objective-C 方法只是 UI 包装器，内部先执行 `NSParameterAssert([record isWebBrowser])`。由于巨魔应用无 App Store 签名描述文件，`[record isWebBrowser]` 为 `0`，直接触发 `NSInternalInconsistencyException`；
   - 同时 `relaxApplicationTypeRequirements:` 在零售版 iOS 上被 `[_LSDefaults.sharedInstance isAppleInternal]` 拦截并直接返回 POSIX `ENOSYS (78)`。
3. **JetBrowser 的终极解决方案（已在 iOS 16.4.1 真机验证完美生效）**：
   - 在 `JetBrowserBridge.m` 的 `JBInvokeDefaultBrowserBindings` 中，绕开上层 UI 包装器，直接通过 `dlsym` 调用 `CoreServices.framework` 自 iOS 15/16 导出的两个底层同步 C 符号：
     - **`_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion(CFStringRef bundleID, CFStringRef version)`**
     - **`_LSSetSchemeHandler(CFStringRef scheme, CFStringRef bundleID, const LSVersionNumber *version)`**（配合导出常量 `kLSVersionNumberNull`）
   - 底层 `lsd`（`_LSDModifyClient`）只检查调用方进程的 XPC 权限 **`com.apple.private.launchservices.changedefaulthandlers`**（我们在 `entitlements-app.plist` 中配置了 `["*", "http", "https", "public.html", "public.xhtml"]`，命中 `_LSCheckEntitlementValueForSchemeOrTypeMatch` 通配分支），直接将 `http` 与 `https` 的 `LSHandlerPref`（Weak Binding，优先级高于 Safari 的 `Apple default`）持久化写入 `com.apple.launchservices.secure.plist` 并同步刷新 `_LSClearSchemaCaches`。
   - 探测当前默认浏览器使用与系统 `Settings.app` 完全一致的 `[[LSClaimBinding alloc] initWithURL:[NSURL URLWithString:@"https://example.com"] error:&err]`。

### 4.2 Safari 书签迁移与 XNU 内核 APFS `UF_DATAVAULT` 门禁（`JetBrowserBridge.m` + `jetbrowserctl.c`）
- 在 iOS 14.5 ~ 16.4.1+ 上，`/private/var/mobile/Library/Safari/` 目录带有内核级 APFS `UF_DATAVAULT` 标志。**哪怕进程是 `uid=0`（root）且拥有 `no-sandbox`，只要缺少 `com.apple.private.security.storage.Safari` 权限，内核 `apfs_vnop_lookup` 就会直接返回 `EPERM (Operation not permitted)`**。
- 因此 `entitlements-app.plist` 与 `entitlements-helper.plist` 均必须保留 `com.apple.private.security.storage.Safari = true`，并通过「① 主进程 POSIX 直拷 `.db` + `-wal` + `-shm` → ② `jetbrowserctl --copy-safari-db` root 兜底 → ③ `WebBookmarks.framework` 只读配置动态反射」三级降级保证 100% 读出本机 Safari 书签。

### 4.3 非重叠安全视口、原生 Safari 底栏手势与 OAuth `window.opener` 弹窗链路（`BrowserViewController.swift`）
1. **非重叠 Auto Layout 视口（严禁劫持 `WKWebView.scrollView`）**：
   - `webContainerView` 顶边贴齐 `view.safeAreaLayoutGuide.topAnchor`，底边严格约束到 `addressBar.topAnchor`（顶部地址栏模式下顶边接 `addressBar.bottomAnchor`、底边到底部边缘）。
   - **绝对禁止**设置 `webView.scrollView.delegate = self` 或强行覆写 `webView.scrollView.contentInset`——这会导致像 `Hermes`、`Google Antigravity` 这类使用 `100dvh` 局部滚动容器的现代 WebApp 内部上下滑动失灵或底部按钮被遮挡。
2. **并发手势驱动原生 Safari 底栏收缩/展开**：
   - 通过挂载在 `webContainerView` 上的 `UIPanGestureRecognizer`（`shouldRecognizeSimultaneouslyWith` 返回 `true`），绕开 `WKWebView` 滚动触发的 JS `touchcancel`，手指下滑时实时将 `BottomBarView` 收缩为贴底 `38pt` 极窄域名条（`setCompactMode`），上滑或点按迷你条即刻弹簧展开。
3. **OAuth 授权弹窗 `window.opener` 保活链路（`createChildPopupWebView`）**：
   - 当网页（如 `antigravity.google.com` 连接 Google Drive）调用 `window.open(...)` 时，WebKit 传入的 `configuration: WKWebViewConfiguration` 内部持有 `_relatedWebView` 弱引用指针。
   - **必须原样复用该 `configuration` 实例初始化子 `WKWebView` 并返回给 WebKit（且绝不可替换其 `websiteDataStore` 或 `processPool`，否则 WebKit 会抛异常或断开 `window.opener`）**。
   - 子窗口调用 `window.opener.postMessage(...)` 传递授权码后调用 `window.close()`，触发 `webViewDidClose(_:)`，通过 `popupOpenerTabIds` 自动关闭子弹窗并切回原父标签页；在子弹窗存活期间，`dehydrateTab` 自动豁免父标签页不被后台脱水销毁。

### 4.4 4GB 内存无损脱水与 `0%` 待机耗电 Jetsam 守护
- **冷启动 `0 MB` WebContent**：启动后恢复的历史标签默认标记 `isHibernated = true`，仅当前选中的非起始页标签实例化 `WKWebView`。
- **无损脱水与滚动位置恢复**：定时间隔（10/20/30/60 分钟）或收到系统 `didReceiveMemoryWarning` 时，记录 `scrollYRatio` 后彻底销毁后台标签 `WKWebView` 释放全部 `WebContent` / `GPU` 内存；切回时自动重建并在 `didFinish` 恢复滚动百分比。
- **0% 待机耗电**：绝不使用流氓静音音频保活；`applicationDidEnterBackground` 时仅调用一次毫秒级 `jetbrowserctl --bg-guard` 调整 XNU `memorystatus_control` Jetsam 优先级与内存上限后立即休眠。

---

## 五、签名权限矩阵参考（Entitlements Reference）

| Entitlement Key | 所在文件 | 作用说明（删改影响） |
| --- | --- | --- |
| `platform-application` | App & Helper | CoreTrust / XNU 平台特权应用标识 |
| `com.apple.developer.web-browser` | App | WebKit 默认浏览器特权（解锁 Service Worker、Lockdown 开关控制与浏览器身份） |
| `com.apple.private.launchservices.changedefaulthandlers` | App & Helper | **核心**：数组 `["*", "http", "https", "public.html", "public.xhtml"]`，授权 `_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion` / `_LSSetSchemeHandler` 修改默认处理器 |
| `com.apple.private.launchservices.changeurlschemehandler` | App & Helper | 辅助 URL Scheme 默认处理器修改权限 |
| `com.apple.private.launchservices.suppresscustomschemeprompt` | App | 跨 App 外跳（如拉起 Reynard / Chrome / Alook）免二次系统弹窗打扰 |
| `com.apple.private.security.no-sandbox` | App & Helper | 解除 App 沙盒，读写 `/var/mobile/Library/JetBrowser/` 持久化目录 |
| `com.apple.private.security.storage.Safari` | App & Helper | **核心**：穿透 XNU 内核 APFS `UF_DATAVAULT` 读取本机 Safari `Bookmarks.db` |
| `com.apple.private.webbookmarks.settings` / `offlinereadinglist` | App | `WebBookmarks.framework` 兜底读取 Safari 书签所需 XPC 权限 |
| `com.apple.security.iokit-user-client-class` | App | `AGXDeviceUserClient` + `IOSurfaceRootUserClient`：无沙盒环境下 Metal / CoreAnimation / WebKit GPU 渲染必需，缺失会导致黑屏或闪退 |
| `com.apple.private.persona-mgmt` | App | 允许主进程通过 `posix_spawnattr_set_persona_np(99, uid=0)` 按需拉起 `jetbrowserctl` |
| `com.apple.private.memorystatus` / `jetsam.modify-priority` | Helper | 允许 `jetbrowserctl` 调用内核 `memorystatus_control` 调整 WebKit 进程 Jetsam 水位 |

---

## 六、研发、测试分支验证与标准发版流程（CI/CD Playbook）

本项目无需本地 Mac 即可完成全流程构建与验包，全部由 GitHub Actions `.github/workflows/build-jetbrowser.yml` 在云端 `macos-latest` 上执行：

1. **分支测试先行（Pre-release 流程）**：
   - 从 `main` 切出功能/修复分支（如 `review/v0.1.3-xxx`），**未完成真机验证前严禁直接提交到 `main`**；
   - 推送带连字符 `-` 的测试标签（例如 `git tag -a v0.1.3-rc.1 -m "..." && git push origin v0.1.3-rc.1`）；
   - CI 会自动识别连字符标签并将该 GitHub Release 标记为 **`Pre-release` (`prerelease: true`)**，生成免登录公开直链 `https://github.com/csjoyxy/jetbrowser/releases/download/v0.1.3-rc.1/JetBrowser.tipa`，方便手机直接下载到 TrollStore 实测（注意：GitHub Actions `/artifacts/` 链接在手机未登录浏览器上会返回 `404`，务必给用户发 `/releases/download/...` 直链）。
2. **严格验包门禁（`scripts/verify-jetbrowser.py`）**：
   - 每次打包自动验证：ARM64 64-bit Mach-O 头、`LC_BUILD_VERSION` / `LC_VERSION_MIN_IPHONEOS` 严格等于 `15.0.0 (0x000F0000)`、`LC_CODE_SIGNATURE` SuperBlob 完整、`ldid -e` 导出的权限字典与 `src/entitlements-app.plist` / `src/entitlements-helper.plist` 逐字一致、`JB_VERSION == CFBundleShortVersionString`、`http/https/jetbrowser` URL Schemes 齐全。
3. **合入 `main` 与正式发版**：
   - 真机测试通过后，将分支 PR 合入 `main`；
   - 更新 `src/app/JetBrowserBridge.h`（`JB_VERSION`）、`src/app/Info.plist`（`CFBundleShortVersionString` 与递增 `CFBundleVersion`）、`README.md` 与 `docs/HANDOVER.md`；
   - 在 `main` 打正式标签（如 `v0.1.3`）推送，CI 自动发布正式版 Release。

---

## 七、绝对不可触碰的工程红线（Hard Redlines）

1. **iOS 15.0 最低兼容红线**：
   - 严禁修改 `-target arm64-apple-ios15.0` 或 `-miphoneos-version-min=15.0`；
   - SwiftUI 代码严禁未加 `if #available(iOS 16.0, *)` 直接使用 `NavigationStack`、`.scrollContentBackground`、`ShareLink` 等 iOS 16+ API；
   - `WKContentRuleListStore.default()` 在高版本 Xcode SDK 中返回可选值 `WKContentRuleListStore?`，必须安全解包；四参数 `evaluateJavaScript(_:in:in:completionHandler:)` 闭包类型为 `(Result<Any, any Error>) -> Void`。
2. **TrollStore `System` 注册态红线**：
   - 任何涉及 `LSApplicationWorkspace.registerApplicationDictionary:` 的回退逻辑，必须在 `@finally` 块中无条件恢复 `ApplicationType = @"System"` 且附带完整 `Entitlements` 与 `BundleContainer`，严禁让应用停留在 `"User"` 状态（否则设备一旦注销将无法打开 App）。
3. **NSXPCConnection 动态闭包签名红线**：
   - 调用任何底层带 XPC 回复闭包的私有方法时，ObjC block 参数签名必须与协议严格一致（如 `BOOL, NSError *`），**严禁**使用 `uintptr_t` 泛型闭包接收 XPC 回调或对原始寄存器做 `(__bridge id)` 强转（会触发 `NSXPCConnection` 签名校验断点或 ARC `objc_retain` 野指针闪退）。
4. **C / Objective-C 注释规范**：
   - C 与 Objective-C 源码文件统一使用 `//` 单行注释，保持代码整洁。

---

## 八、历史版本演进台账

- **`v0.1.2`（2026-11-28）**：
  1. **默认浏览器底层直连修复**：改用 `dlsym` 直调 `CoreServices` 底层同步 C 符号 `_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion` 与 `_LSSetSchemeHandler` + `changedefaulthandlers` 通配权限，彻底解决 iOS 16.4.1 TrollStore 下 `isWeb=0` 断言导致默认浏览器不生效的问题；
  2. **OAuth 跨窗口授权修复**：在 `createWebViewWith` 中复用 WebKit `_relatedWebView` 配置返回子 `WKWebView` 并在 `window.close()` 时回跳父标签，彻底解决 `antigravity.google.com` 连接 Google Drive 等 OAuth 弹窗一闪消失无反应的问题；
  3. **视口与 Safari 底栏重构**：对齐 `JetWeb` 非重叠安全视口，解决网页底部按钮遮挡、状态栏重叠与 `Hermes` 内部滚动卡死；采用并发 `UIPanGestureRecognizer` 实现原生 iOS Safari 底栏下滑缩为 `38pt` 迷你域名条 / 上滑展开，移除旧版右下角独立悬浮胶囊；
  4. **弹窗三态策略与 `JetWeb` 镜面毛玻璃 UI 升级**：新增弹窗「询问确认 / 自动静默拦截 / 允许全部」三态策略与站点白名单；移植 `JBGlassSheetController` 控制抽屉，重构 `TabSwitcherSheet` 悬浮镜面毛玻璃底栏胶囊（单行不折行 `脱水休眠` / `+ 新建标签` / `关非固定`）并以全高 `.large()` 抽屉展开；升级内置解除复制限制脚本至 `v1.0.1`。
- **`v0.1.1`（2026-11-28）**：解锁 XNU APFS `UF_DATAVAULT`（`com.apple.private.security.storage.Safari`）实现本机 Safari 书签导入；在起始页右上角新增常驻设置入口与默认浏览器面板；修复起始页安全区偏移与箭头拉伸。
- **`v0.1.0`（2026-11-27）**：完成六大核心模块从零构建与首发 `JetBrowser.tipa` 门禁验证。

---

## 九、下一阶段待办路线图（Next Maintainer Backlog — `v0.1.3+`）

### 优先级 P1：原生超轻量内置网页翻译引擎（已与项目负责人达成技术方案共识）
- **为什么不采用油猴翻译脚本**：沉浸式翻译等 `.user.js` 体积高达 `1.5~3 MB`，每个新标签都会重复解析拖慢 4GB 机型内存，且常被严格站点的 `Content-Security-Policy (connect-src)` 拦截跨域请求，悬浮球也容易遮挡移动端界面。
- **确定落地的原生内置架构（预计包体增量 `< 15 KB`，不点翻译时 `0 MB` 内存开销）**：
  1. **前端按需注入层（`< 4 KB` 微型 JS）**：仅当用户在底部工具面板点击「翻译此页」（或命中「自动翻译英文网页」开关）时注入，利用 `IntersectionObserver` 仅提取当前可视区域内的正文语义块（`<p>, <li>, <h1>-<h6>, <td>, <blockquote>`），自动跳过 `<pre>, <code>, .notranslate` 代码块；支持 **「双语对照」**（译文轻雅样式插入原文下方，不破坏 React/Vue 虚拟 DOM）与 **「仅显示译文」** 两种模式，再次点击一键还原。
  2. **原生免跨域请求层（Swift `URLSession`）**：通过 `WKScriptMessageHandler` 将可视段落批次发往 Swift 端并发请求，天然无视任何网页 CSP 限制：
     - **零配置默认引擎**：开箱即用免 Key 聚合翻译通道（Google / Microsoft Edge Web 翻译接口）；
     - **高阶自定义 AI 引擎**：在设置中可选填入任意 OpenAI 兼容接口（`Base URL` + `API Key` + `Model`），实现媲美人工精校的技术文档双语翻译。
