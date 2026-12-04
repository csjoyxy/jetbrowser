# JetBrowser 项目交接文档 (`HANDOVER.md`)

> 本文档内容全部基于仓库实际文件、Git 历史与当前开发会话整理；未实机验证或无法确认的项均明确标注「未确认」。

---

## 1. 项目是什么

- **一句话目标**：专为 **iOS 15.0 / 16.4+ TrollStore（巨魔）设备**（主力验证机型：iPhone 11 / iOS 16.4.1 / 4GB RAM）打造的超轻量（~1 MB）、零待机耗电、支持应用内一键切换全局默认浏览器与安全模式联动防护的现代主力浏览器（Bundle ID：`com.lili.jetbrowser`，短时按需 Root 助手：`com.lili.jetbrowser.ctl`）。
- **当前状态**：
  - 线上最新正式版：**`v0.1.3`**（`main` 分支 `834614f`，PR #2 已合入）。
  - 当前开发版本：**`v0.1.4`**（`review/v0.1.4-native-translate` 分支 / PR #3）；已发布 Pre-release `v0.1.4-rc.1` 与 `v0.1.4-rc.2`，但 `v0.1.4-rc.2` 实机启动闪退（命中与 PR #4 相同的两段式域名崩溃 Bug），本地工作区已完成闪退修复补丁、准备提交并发布 `v0.1.4-rc.3`。
- **最后活动时间**：`2026-12-04 02:08 PST`（`2026-12-04T10:08Z`）；最近一次已推送提交为 `9784889`（`2026-12-04 05:25:34 +0000`）。

---

## 2. 仓库状态

- **当前分支**：`review/v0.1.4-native-translate`（关联 PR #3，目标合入 `main`）
- **最新提交哈希（写入本文档前）**：`9784889bc945e426264d110d43f93195676395b7`（短哈希 `9784889`）
- **未推送提交**：写入本文档前 `git log @{u}..HEAD` 为空；本文档提交后将产生 1 个本地未推送提交（需随后续修复一并推送）。
- **未提交改动（工作区保留中，针对 `v0.1.4-rc.3` 闪退修复）**：
  - `M src/app/Models.swift`：修复 `JBLockdownPolicy.isHostWhitelisted` 两段式域名越界崩溃（`guard labels.count >= 2` → `guard labels.count > 2`，移植自 PR #4 `fcae3b6`）。
  - `?? scripts/test-lockdown-whitelist.sh`：新增 `isHostWhitelisted` 独立回归测试脚本（移植自 PR #4）。
  - `M .github/workflows/build-jetbrowser.yml`：在 macOS CI 中接入 `bash scripts/test-lockdown-whitelist.sh` 回归测试步骤。
  - `M src/app/JetBrowserBridge.m`：
    1. 为 `WKProcessPool` 增加 `@interface WKProcessPool (JBPrivateInit)`，将 `_initWithConfiguration:` 改为 ARC 安全调用，消除裸 `objc_msgSend` init 家族所有权风险。
    2. `JBReadLockdownDomainsFromSQLite` 读取 `PerSitePreferences.db` 时同时存入去 `www.` 后的域名，确保与 `JBURLHelper.hostKey` 匹配。
  - `M src/app/Info.plist`：`CFBundleVersion` 从 `12` 递增至 `13`。
- **外部挂起 PR**：
  - PR #3 (`review/v0.1.4-native-translate` → `main`)：`OPEN`，包含 `v0.1.4-rc.1` 与 `v0.1.4-rc.2` 全部功能。
  - PR #4 (`review/v0.1.4-rc.2-lockdown-fix` → `main`)：`OPEN`，其他模型基于 `v0.1.4-rc.1` 提交的 2-label 域名启动闪退修复（核心修复已合入本地工作区，待验证后可关闭 PR #4）。

---

## 3. 已完成（做完并验证过的功能）

1. **`v0.1.0` ~ `v0.1.2` 基础架构、TrollStore 默认浏览器直连、OAuth 弹窗与 JetWeb 视口重构**（已合入 `main`：`a70120d`）
   - 验证方式：macOS CI 编译 + `scripts/verify-jetbrowser.py` 验包 + 实机安装使用（正式版 `v0.1.2` 已发布）。
2. **`v0.1.3` 现代 CSS 软内核升级引擎 + `lockdown-whitelist-ios` 双向联动**（已合入 `main`：`834614f`，PR #2）
   - 包含 Tailwind v4 CSS Nesting、`@scope`、`light-dark()` 五通道转译，WebKit `Enabled` 后缀特性解锁，以及 `cpmconfig_ignore` / `PerSitePreferences.db` 联动。
   - 验证方式：macOS CI 编译 + `scripts/verify-jetbrowser.py` 验包 + 已发布 `v0.1.3` 正式版（Latest Release）。
3. **`v0.1.4-rc.1` 原生超轻量内置网页翻译引擎**（提交 `99bb7a8`，`src/app/PageTranslationEngine.swift`）
   - `IntersectionObserver` 可视区增量提取、双语对照/仅译文/原文切换、免费三通道聚合 + OpenAI 兼容 LLM、零 `innerHTML`。
   - 验证方式：本地 `node --check` 校验内嵌 JS 语法 + GitHub Actions macOS CI run `47234790024` 编译验包通过（产物 `JetBrowser.tipa`，`970,420 bytes`）。实机表现：未确认（曾因 2-label 崩溃阻断启动）。
4. **`v0.1.4-rc.2` 5 项体验优化与修复**（提交 `9784889`）
   - BFCache 页面返回缓存（持久化 `URLCache.shared` 16MB/96MB + 共享 BFCache `WKProcessPool` + 退后台改用 `JBBridgeReleaseMallocPressure`）。
   - 冷启动首次打开掉登录/刷新即登录修复（`HTTPCookieStorage.shared.cookieAcceptPolicy = .always` + `performCookieSafeLoad` `httpCookieStore.getAllCookies` IPC 同步栅栏，0.35s 超时兜底）。
   - 默认全站开启锁定模式（`.auto` 默认锁定，仅白名单例外满血）+ `jetbrowserctl --stage-safari-ldm` / `--set-safari-ldm` 双向同步 `PerSitePreferences.db` + 设置页与控制中心内置白名单增删。
   - Safari 风格缩放预览标签管理（`TabSwitcherSheet.swift` 最新置顶、`TabSnapshotStore` 竖屏缩略图、`SafariTabZoomAnimator` 缩放转场）。
   - 强制 0 MB 立即脱水（含当前活动页 `DehydratedStandbyView` 0 MB 待机 + `JBBridgeForceCloseAndReapWebView` / `jetbrowserctl --reap-webcontent` 同步回收进程）。
   - 验证方式：本地 Python/Node 静态检查通过 + GitHub Actions macOS CI run `47273777505`（Tag）和 `47273775013`（Branch）编译与 `verify-jetbrowser.py` 验包全部通过（产物 `JetBrowser.tipa`，`1,033,962 bytes`，SHA-256 `481c318367011ad5d90f5e23d2c66840db193d9f7cbd47a7fc3dc559f32d9173`）。**实机验证失败**：启动即闪退（见第 4、6 节）。
5. **独立私有交接仓库 `csjoyxy/project-handovers`**（外部仓库，提交 `6aea6f3`）
   - 验证方式：`git push -u origin main` 与 `gh repo view` 通过（注：内含的是 `v0.1.3` 时期的交接文档，尚未更新 `v0.1.4`）。

---

## 4. 进行中

- **停在哪一步**：正在修复 `v0.1.4-rc.2` 实机启动闪退并准备发布 **`v0.1.4-rc.3`**。
  - 已完成定位：对比 PR #4 (`fcae3b6`) 确认 `v0.1.4-rc.2` 漏合了 `JBLockdownPolicy.isHostWhitelisted` 的 2-label 域名崩溃修复；同时审计发现 `JBSharedBFCacheProcessPool` 使用裸 `objc_msgSend` 调用 `_initWithConfiguration:` 存在 ARC 所有权隐患，以及 `PerSitePreferences.db` 带 `www.` 域名匹配缺口。
  - 本地已改好 `Models.swift`、`scripts/test-lockdown-whitelist.sh`、`.github/workflows/build-jetbrowser.yml`、`JetBrowserBridge.m`、`Info.plist`（build 13）。
- **为什么停**：正在检查 `src/jetbrowserctl.c` 中 `--set-safari-ldm` 删除 SQL 是否需兼容 `www.` 前缀时，收到用户要求先撰写并提交 `HANDOVER.md`，因此尚未执行本地静态回归检查、未提交修复代码、未打 `v0.1.4-rc.3` 标签、也未在实机复测闪退是否彻底消除。

---

## 5. 关键决策及理由（不要推翻重议）

1. **最低系统版本固定 `iOS 15.0`**：`Info.plist` (`MinimumOSVersion = 15.0`)、`-target arm64-apple-ios15.0`、`-miphoneos-version-min=15.0` 由 `scripts/verify-jetbrowser.py` 强制门禁检查。**禁止使用 iOS 16+ 专属 SwiftUI API**（`NavigationStack`、`scrollContentBackground`、`ShareLink` 等）。
2. **默认浏览器切换直连 `CoreServices` C SPI**：必须保留 `_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion` 与 `_LSSetSchemeHandler`，不可回退到会触发崩溃的 `_LSDModifyService` 或 `PSSystemPolicyForApp`（见历史提交 `f04e615`、`9af0cac`）。
3. **默认全局锁定模式策略为 `.auto`（默认全站锁定 · 仅白名单例外满血）**：用户明确要求所有网站默认处于锁定模式，除非在「安全模式白名单 App」（`PerSitePreferences.db`）或 JetBrowser 内置白名单中添加例外；`shouldEnforceLockdown` 在 `.auto` 下不再因系统锁定开关关闭或存在 `cpmconfig_ignore` 而跳过锁定。
4. **退后台禁止清空 `URLCache.shared`**：`handleDidEnterBackground()` 必须调用 `JBBridgeReleaseMallocPressure()` 而非 `JBBridgeReleaseHostMemory()`，以保活前进/后退页面缓存；`JBBridgeReleaseHostMemory()` 仅用于 `handleMemoryWarning()` 和显式强制脱水。
5. **弹窗 `WKWebView` 不覆盖 `processPool`**：`buildWebView` 仅在 `inheritedConfiguration == nil` 时调用 `JBBridgeAttachSharedBFCacheProcessPool(wkConfig)`，确保 OAuth 弹窗保留 `_relatedWebView` 与 `window.opener`。
6. **预发布测试包必须走 GitHub Pre-release（带连字符 tag，如 `v0.1.4-rc.3`）**：CI 根据 `contains(github.ref_name, '-')` 自动标记为 Pre-release 并附上 `JetBrowser.tipa` 公开直链；严禁向用户发送需要登录的 `/artifacts/` 链接。

---

## 6. 已知问题与坑、不能碰的地方

- **已知核心 Bug（本地已修但未提交/未发版）**：
  - `src/app/Models.swift` 的 `JBLockdownPolicy.isHostWhitelisted` 原代码为 `guard labels.count >= 2` 后执行 `for start in 1...(labels.count - 2)`；当 `host` 为两段式域名（如 `google.com`、`github.com`）且不在白名单时，构造 `1...0` 触发 Swift 运行时 `EXC_BREAKPOINT` 立即闪退。`v0.1.4-rc.2` 因将默认策略改为 `.auto` 且去掉了 `systemLockdownEnabled` 拦截，导致该 Bug 命中面扩大为几乎必现。
- **尚未确认的潜在崩溃点**：
  - `v0.1.4-rc.2` 改动量较大（`+2018 / -305`），除上述 2-label 崩溃外，冷启动路径新增了 `JBBridgeAttachSharedBFCacheProcessPool`（本地已改 ARC 安全 init）、`JBBridgeRunJetBrowserCtl(@[@"--stage-safari-ldm", ...])` 等。如果打完 `v0.1.4-rc.3` 实机仍闪退，需向用户索取 iOS `.ips` 崩溃日志定位准确栈帧（目前无实机 `.ips` 日志，是否还存在其他启动崩溃：**未确认**）。
- **严禁触碰的规则与约束**：
  - **C / ObjC 文件禁止出现 `/* ... */` 块注释**（`src/jetbrowserctl.c`、`src/app/JetBrowserBridge.h`、`src/app/JetBrowserBridge.m` 统一使用 `//` 行注释）。
  - **版本一致性门禁**：`src/app/JetBrowserBridge.h` 中的 `JB_VERSION` 必须与 `src/app/Info.plist` 中的 `CFBundleShortVersionString` 严格一致，否则 `scripts/verify-jetbrowser.py` 直接失败。
  - **Entitlements 严禁随意改动**：`src/entitlements-app.plist` 与 `src/entitlements-helper.plist` 由 `scripts/verify-jetbrowser.py` 逐项比对 `ldid -e` 输出。
  - **新增 `.swift` 文件必须同步加入 `.github/workflows/build-jetbrowser.yml` 的 `swiftc` 参数列表**（本项目无 `.xcodeproj`，纯 CLI 编译）。
  - **严禁在翻译引擎等前端注入脚本中使用 `innerHTML`**（需保持 TrustedTypes 安全）。
  - **禁止劫持 `WKWebView.scrollView.delegate` 或强改 `contentInset`**（会破坏 Hermes 等 SPA 内滚）。

---

## 7. 怎么跑（以仓库脚本为准）

> Linux 开发机无 iOS SDK / `swiftc`，完整 `.tipa` 编译与 `ldid` 签名由 GitHub Actions `macos-latest` 执行；本地可跑回归测试与静态检查。

- **本地运行白名单回归测试（需 `swiftc` 或 `docker`）**：
  ```bash
  bash scripts/test-lockdown-whitelist.sh
  ```
- **macOS 本地编译与打包（与 `.github/workflows/build-jetbrowser.yml` 一致）**：
  ```bash
  # 1. 编译 root helper 并签名
  cd src
  xcrun -sdk iphoneos clang -arch arm64 -O2 -Wall -miphoneos-version-min=15.0 jetbrowserctl.c -lsqlite3 -o jetbrowserctl
  ldid -Sentitlements-helper.plist jetbrowserctl

  # 2. 编译 ObjC Bridge + Swift App 并签名（Swift 文件列表见 .github/workflows/build-jetbrowser.yml L56-L70）
  SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
  xcrun -sdk iphoneos clang -arch arm64 -O2 -Wall -fobjc-arc -miphoneos-version-min=15.0 -DJB_COMMIT=\"$(git rev-parse --short=7 HEAD)\" -c app/JetBrowserBridge.m -o JetBrowserBridge.o
  xcrun -sdk iphoneos swiftc -target arm64-apple-ios15.0 -sdk "$SDK_PATH" -O -import-objc-header app/JetBrowserBridge.h JetBrowserBridge.o app/*.swift -Xlinker -rpath -Xlinker /usr/lib/swift -lsqlite3 -framework UIKit -framework SwiftUI -framework Foundation -framework CoreFoundation -framework WebKit -framework Security -framework CoreGraphics -framework QuartzCore -framework UniformTypeIdentifiers -o JetBrowser
  ldid -Sentitlements-app.plist JetBrowser

  # 3. 打包并验包
  mkdir -p Payload/JetBrowser.app && cp app/Info.plist app/Icon-*.png JetBrowser jetbrowserctl Payload/JetBrowser.app/ && cp -R app/Settings.bundle Payload/JetBrowser.app/
  chmod 755 Payload/JetBrowser.app/JetBrowser Payload/JetBrowser.app/jetbrowserctl
  zip -qr JetBrowser.tipa Payload
  python3 ../scripts/verify-jetbrowser.py --tipa JetBrowser.tipa
  ```
- **CI 发布 Pre-release / 正式版**：
  - 推送分支触发 CI 编译验包；推送带连字符的 tag（如 `v0.1.4-rc.3`）自动发布 GitHub Pre-release；合入 `main` 后推送正式 tag（如 `v0.1.4`）自动发布正式 Release。

---

## 8. 凭据与外部服务（仅写名称与位置，不含密钥）

- **GitHub CLI / Git 凭据**：由开发环境内置 GitHub 插件托管，token 占位文件位于 `/opt/antigravity/tokens`（由代理在请求 `github.com` 时交换，不可打印或外传）。
- **GitHub Actions CI**：`.github/workflows/build-jetbrowser.yml` 使用默认 `GITHUB_TOKEN`（`permissions: contents: write`）执行 Release 附件上传，无额外自定义 Repository Secrets（是否配置了其他 Secrets：未确认）。
- **App 内外部服务配置（全部在设备本地运行时由用户配置，不入库）**：
  - GitHub 书签云同步 Token（Secret Gist / Repo）：存放在设备端浏览器本地配置（`BrowserConfig`）。
  - 网页翻译通道：免费三通道聚合接口（无需密钥）及可选 OpenAI 兼容 API（Base URL / API Key / Model 由用户在设备端设置页填写，存放在设备本地配置）。
- **外部关联仓库**：
  - `csjoyxy/jetbrowser`（本仓库）
  - `csjoyxy/project-handovers`（私有交接文档仓库）
  - `csjoyxy/lockdown-whitelist-ios`（系统安全模式白名单联动目标 App，共享 Safari `PerSitePreferences.db` 与容器 `cpmconfig_ignore`）

---

## 9. 下一步（接手者先做的 3 件事）

1. **跑通本地验证并提交 `v0.1.4-rc.3` 闪退修复**：
   - 运行 `bash scripts/test-lockdown-whitelist.sh`（若无 `swiftc` 且 Docker 镜像拉取受限，可在 push 后由 macOS CI 的同名步骤直接验证），并复跑静态检查（`JB_VERSION == 0.1.4`、`CFBundleVersion == 13`、零 `/*` 注释、零 `innerHTML`、零 iOS 16+ SwiftUI API）。
   - 检查 `src/jetbrowserctl.c` 的 `--set-safari-ldm` 删除逻辑是否需要同时清理 `www.<domain>` 变体（可选小补丁），然后提交当前工作区改动到 `review/v0.1.4-native-translate`。
2. **打 `v0.1.4-rc.3` Tag 推送并等待 macOS CI 发布 Pre-release**：
   - 推送分支与 `v0.1.4-rc.3` 标签，用 `gh run watch` 确认 `Regression test (JBLockdownPolicy.isHostWhitelisted)`、编译、`verify-jetbrowser.py` 及 Release 上传全部通过，把 `https://github.com/csjoyxy/jetbrowser/releases/download/v0.1.4-rc.3/JetBrowser.tipa` 发给用户做实机验证。
3. **根据实机结果收尾合并**：
   - 若 `v0.1.4-rc.3` 实机启动正常且 5 项功能 + 翻译均验收通过：关闭已重复的 PR #4，将 PR #3 合入 `main`，更新 `README.md` 后打 `v0.1.4` 正式版标签（并视需要同步更新私有仓库 `csjoyxy/project-handovers`）；若仍闪退，向用户收集 iOS 崩溃日志 `.ips` 精准排查。
