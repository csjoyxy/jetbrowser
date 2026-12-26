import Combine
import SwiftUI
import UIKit

final class BrowserSettingsBridgeModel: ObservableObject {
    @Published var config: BrowserConfig
    @Published var rootHelperOK: Bool = false
    @Published var unlockedWebKitCount: Int = 0
    @Published var systemLockdownOn: Bool = false
    @Published var bypassMarkerFound: Bool = false
    @Published var processExemptActive: Bool = true
    @Published var whitelistedDomains: [String] = []
    @Published var newWhitelistDomainInput: String = ""
    @Published var currentDefaultBrowserID: String = ""
    @Published var isSwitchingDefaultBrowser: Bool = false
    @Published var liveTabSummary: String = ""
    @Published var statusToast: String = ""
    @Published var isTestingTranslation: Bool = false

    var onApplyConfig: ((BrowserConfig) -> Void)?
    var onSyncWhitelistSiteOverride: ((String, Bool) -> Void)?
    var onLockdownWhitelistChanged: (() -> Void)?
    var onDefaultBrowserChanged: (() -> Void)?
    var onDehydrateAllBackground: (() -> Int)?
    var onDehydrateAllIncludingActive: (() -> Int)?
    var onRunKernelMemoryTrim: ((@escaping (String) -> Void) -> Void)?
    var tabCountForSpace: ((String) -> Int)?
    var onCreateCustomSpace: ((String, String?) -> SpaceProfile?)?
    var onRenameCustomSpace: ((String, String, String?) -> SpaceProfile?)?
    var onDeleteCustomSpace: ((String) -> Bool)?
    var onPurgePersonaSpace: ((String) -> Void)?
    var onSetSpaceAppMode: ((String, Bool) -> SpaceProfile?)?
    var onClearStandardCache: (() -> Void)?

    var isJetBrowserDefault: Bool {
        currentDefaultBrowserID.lowercased() == "com.lili.jetbrowser"
    }

    var currentDefaultBrowserDisplay: String {
        let lower = currentDefaultBrowserID.lowercased()
        if lower.isEmpty { return "正在读取…" }
        if lower == "com.lili.jetbrowser" { return "JetBrowser（已生效）" }
        if lower == "com.apple.mobilesafari" { return "系统原厂 Safari" }
        return currentDefaultBrowserID
    }

    var effectiveWebKitModeSummary: (text: String, color: Color) {
        let mode = JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy)
        if mode == JBLockdownPolicy.exempt {
            return ("全局关闭锁定 (全部满血 JIT)", .green)
        }
        if mode == JBLockdownPolicy.enforce {
            return ("强制全部锁定 (忽略白名单)", .red)
        }
        return ("默认锁定 · 例外放行 \(whitelistedDomains.count) 站", .orange)
    }

    private var cachedSystemDomains: Set<String> = []
    private var diagnosticsGeneration: UInt64 = 0
    private let diagnosticsGenLock = NSLock()
    private var mirroredDiagnosticsGen: UInt64 = 0
    private var debouncedTextCommitWorkItem: DispatchWorkItem?

    init(
        config: BrowserConfig,
        unlockedWebKitCount: Int,
        initialWhitelistedDomains: [String] = [],
        initialSystemLockdownOn: Bool = false,
        initialBypassMarkerFound: Bool = false
    ) {
        self.config = config
        self.unlockedWebKitCount = unlockedWebKitCount
        self.systemLockdownOn = initialSystemLockdownOn
        self.bypassMarkerFound = initialBypassMarkerFound
        self.processExemptActive = (JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy) == JBLockdownPolicy.exempt)
        self.cachedSystemDomains = Set(initialWhitelistedDomains.map { $0.lowercased() }.filter { !$0.isEmpty })
        self.whitelistedDomains = Self.mergedDomains(system: self.cachedSystemDomains, custom: config.effectiveCustomWhitelist)
        refreshSystemDiagnostics()
    }

    deinit {
        debouncedTextCommitWorkItem?.cancel()
    }

    private static func mergedDomains(system: Set<String>, custom: [String]) -> [String] {
        var merged = system
        for dom in custom {
            let norm = JBLockdownPolicy.normalizeDomainEntry(dom)
            if !norm.isEmpty {
                merged.insert(norm)
            }
        }
        return merged.sorted()
    }

    private func storeDiagnosticsGen(_ gen: UInt64) {
        diagnosticsGenLock.lock()
        mirroredDiagnosticsGen = gen
        diagnosticsGenLock.unlock()
    }

    private func snapshotDiagnosticsGen() -> UInt64 {
        diagnosticsGenLock.lock()
        let gen = mirroredDiagnosticsGen
        diagnosticsGenLock.unlock()
        return gen
    }

    func refreshSystemDiagnostics(reloadSystemDomains: Bool = true, forceRefresh: Bool = true, completion: (() -> Void)? = nil) {
        processExemptActive = (JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy) == JBLockdownPolicy.exempt)
        whitelistedDomains = Self.mergedDomains(system: cachedSystemDomains, custom: config.effectiveCustomWhitelist)

        diagnosticsGeneration &+= 1
        let gen = diagnosticsGeneration
        storeDiagnosticsGen(gen)

        BrowserViewController.lockdownIOQueue.async { [weak self] in
            guard let self = self,
                  JBQueueStaleGate.shouldExecuteLockdownRefresh(
                      queuedGen: gen,
                      currentGen: self.snapshotDiagnosticsGen()
                  ) else {
                return
            }
            let sysLockdown = JBBridgeIsSystemLockdownModeEnabled()
            let bypassMarker = JBBridgeIsLockdownBypassIgnored()
            let loadedSys: Set<String>?
            if reloadSystemDomains {
                let ldmStats = JBBridgeLoadLockdownWhitelistedDomainsWithOptions(forceRefresh)
                let cancelled = (ldmStats["cancelled"] as? NSNumber)?.boolValue ?? false
                if cancelled {
                    return
                }
                let syncedDomains = (ldmStats["domains"] as? [String]) ?? []
                let directDBs = (ldmStats["directDBs"] as? NSNumber)?.intValue ?? 0
                let stagedDBs = (ldmStats["stagedDBs"] as? NSNumber)?.intValue ?? 0
                let rootOnlyDBs = (ldmStats["rootOnlyDBs"] as? NSNumber)?.intValue ?? 0
                let rootOnlyDomains = (ldmStats["rootOnlyDomains"] as? NSNumber)?.intValue ?? 0
                let ldmMs = (ldmStats["ms"] as? NSNumber)?.intValue ?? 0
                let cacheHit = (ldmStats["cacheHit"] as? NSNumber)?.boolValue ?? false
                let reason = (ldmStats["reason"] as? String) ?? "unknown"
                let ageSec = (ldmStats["ageSec"] as? NSNumber)?.intValue ?? 0
                let cleaned = Set(syncedDomains.map { $0.lowercased() }.filter { !$0.isEmpty })
                let ldmLine = "source=settings cache=\(cacheHit ? "hit" : "miss") reason=\(reason) ageSec=\(ageSec) directDBs=\(directDBs) stagedDBs=\(stagedDBs) rootOnlyDBs=\(rootOnlyDBs) rootOnlyDomains=\(rootOnlyDomains) total=\(cleaned.count) ms=\(ldmMs)"
                if JBProbeLogPolicy.shouldLogLockdownProbeAtStandard(
                    cacheHit: cacheHit,
                    ms: ldmMs,
                    rootOnlyDBs: rootOnlyDBs,
                    dropGen: 0,
                    dropBg: 0
                ) {
                    JBLog("PROBE-LDM", ldmLine)
                } else {
                    JBLogVerbose("PROBE-LDM", ldmLine)
                }
                loadedSys = cleaned
            } else {
                loadedSys = nil
            }
            if let loadedSys = loadedSys {
                UserDefaults.standard.set(loadedSys.sorted(), forKey: BrowserViewController.cachedSystemLockdownDomainsKey)
            }
            let defID = JBBridgeCurrentDefaultBrowserBundleID()
            var code: Int32 = -1
            _ = JBBridgeRunJetBrowserCtl(["--probe"], &code)

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.diagnosticsGeneration == gen else { return }
                self.systemLockdownOn = sysLockdown
                self.bypassMarkerFound = bypassMarker
                if let loadedSys = loadedSys {
                    self.cachedSystemDomains = loadedSys
                }
                self.whitelistedDomains = Self.mergedDomains(
                    system: self.cachedSystemDomains,
                    custom: self.config.effectiveCustomWhitelist
                )
                self.currentDefaultBrowserID = defID
                self.rootHelperOK = (code == 0)
                completion?()
            }
        }
    }

    func addWhitelistDomain() {
        let domain = JBLockdownPolicy.normalizeDomainEntry(newWhitelistDomainInput)
        guard !domain.isEmpty else {
            statusToast = "请输入有效域名，例如 example.com"
            return
        }
        newWhitelistDomainInput = ""
        var custom = Set(config.effectiveCustomWhitelist.map { JBLockdownPolicy.normalizeDomainEntry($0) }.filter { !$0.isEmpty })
        custom.insert(domain)
        config.customLockdownWhitelist = Array(custom).sorted()
        cachedSystemDomains.insert(domain)

        var ov = config.siteOverrides[domain] ?? SitePolicyOverride()
        if ov.lockdownMode == JBLockdownPolicy.enforce {
            ov.lockdownMode = JBLockdownPolicy.inherit
            config.siteOverrides[domain] = ov.isDefault ? nil : ov
        }
        onSyncWhitelistSiteOverride?(domain, true)
        commitChange()
        statusToast = "已将 \(domain) 加入锁定模式例外白名单（正在后台同步安全模式数据库…）"

        BrowserViewController.lockdownIOQueue.async { [weak self] in
            let dbOK = JBBridgeSetDomainLockdownWhitelisted(domain, true)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.statusToast = dbOK
                    ? "已将 \(domain) 加入锁定模式例外白名单（已同步安全模式 App 数据库）"
                    : "已将 \(domain) 加入 JetBrowser 本地例外白名单"
                self.refreshSystemDiagnostics(reloadSystemDomains: true) { [weak self] in
                    self?.onLockdownWhitelistChanged?()
                }
            }
        }
    }

    func removeWhitelistDomain(_ domain: String) {
        let clean = JBLockdownPolicy.normalizeDomainEntry(domain)
        let target = clean.isEmpty ? domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : clean
        guard !target.isEmpty else { return }
        var custom = Set(config.effectiveCustomWhitelist.map { JBLockdownPolicy.normalizeDomainEntry($0) }.filter { !$0.isEmpty })
        custom.remove(target)
        custom.remove(domain.lowercased())
        config.customLockdownWhitelist = Array(custom).sorted()
        cachedSystemDomains.remove(target)
        cachedSystemDomains.remove("www." + target)
        cachedSystemDomains.remove(domain.lowercased())

        for key in [target, domain.lowercased()] {
            if var ov = config.siteOverrides[key], ov.lockdownMode == JBLockdownPolicy.exempt {
                ov.lockdownMode = JBLockdownPolicy.inherit
                config.siteOverrides[key] = ov.isDefault ? nil : ov
            }
            onSyncWhitelistSiteOverride?(key, false)
        }
        commitChange()
        statusToast = "已将 \(target) 移出白名单（恢复默认锁定模式防护）"

        BrowserViewController.lockdownIOQueue.async { [weak self] in
            _ = JBBridgeSetDomainLockdownWhitelisted(domain, false)
            if target != domain {
                _ = JBBridgeSetDomainLockdownWhitelisted(target, false)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.refreshSystemDiagnostics(reloadSystemDomains: true) { [weak self] in
                    self?.onLockdownWhitelistChanged?()
                }
            }
        }
    }

    func setSelfAppBypass(_ enabled: Bool) {
        bypassMarkerFound = enabled
        statusToast = enabled ? "正在写入容器白名单标记…" : "正在移除容器白名单标记…"
        BrowserViewController.lockdownIOQueue.async { [weak self] in
            let ok = JBBridgeSetSelfLockdownBypassIgnored(enabled)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if ok {
                    self.statusToast = enabled
                        ? "已写入 JetBrowser 应用白名单标记（与安全模式白名单 App 双向同步）"
                        : "已移除应用级白名单标记（恢复按网站白名单精准豁免）"
                } else {
                    self.bypassMarkerFound = !enabled
                    self.statusToast = "写入容器白名单标记失败，请检查容器权限"
                }
                self.refreshSystemDiagnostics(reloadSystemDomains: false) { [weak self] in
                    self?.onLockdownWhitelistChanged?()
                }
            }
        }
    }

    func switchDefaultBrowser(to bundleID: String) {
        guard !isSwitchingDefaultBrowser else { return }
        isSwitchingDefaultBrowser = true
        JBBridgeSetDefaultBrowser(bundleID) { [weak self] ok, activeID, detail in
            guard let self = self else { return }
            self.isSwitchingDefaultBrowser = false
            self.currentDefaultBrowserID = activeID
            self.statusToast = detail
            JBLog("DEFAULT_BROWSER", "target=\(bundleID) ok=\(ok) active=\(activeID) detail=\(detail)")
            self.onDefaultBrowserChanged?()
        }
    }

    func commitChange() {
        debouncedTextCommitWorkItem?.cancel()
        debouncedTextCommitWorkItem = nil
        processExemptActive = (JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy) == JBLockdownPolicy.exempt)
        whitelistedDomains = Self.mergedDomains(system: cachedSystemDomains, custom: config.effectiveCustomWhitelist)
        onApplyConfig?(config)
    }

    func commitTextChangeDebounced() {
        debouncedTextCommitWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.debouncedTextCommitWorkItem = nil
            self.onApplyConfig?(self.config)
        }
        debouncedTextCommitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func flushPendingTextCommit() {
        guard let work = debouncedTextCommitWorkItem else { return }
        work.cancel()
        debouncedTextCommitWorkItem = nil
        onApplyConfig?(config)
    }

    func testTranslationChannel() {
        guard !isTestingTranslation else { return }
        flushPendingTextCommit()
        isTestingTranslation = true
        statusToast = "正在测试「\(config.effectiveTranslateProvider.shortTitle)」连通性…"
        PageTranslationEngine.shared.probeConnectivity(config: config) { [weak self] result in
            guard let self = self else { return }
            self.isTestingTranslation = false
            switch result {
            case .success(let info):
                self.statusToast = "连通正常 (\(info.elapsedMS) ms)：\(info.translated)"
            case .failure(let err):
                self.statusToast = "翻译通道测试失败：\(err.localizedDescription)"
            }
        }
    }
}

// MARK: - 1. Global Settings & TrollStore Diagnostics Sheet

private struct IdentifiableShareURL: Identifiable {
    let id = UUID()
    let url: URL
}

private struct SettingsCategoryRow: View {
    let icon: String
    let tint: Color
    let title: String
    var detail: String = ""

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(tint)
            }
            Text(title)
                .font(.system(size: 15))
                .foregroundColor(.primary)
            Spacer()
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

struct BrowserSettingsSheetView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel
    var onOpenBookmarksHub: () -> Void
    var onOpenUserscriptsHub: () -> Void
    var onDismiss: () -> Void

    private var logLevelShortLabel: String {
        switch model.config.effectiveLogLevel {
        case .verbose: return "详细"
        case .standard: return "标准"
        case .off: return "关闭"
        }
    }

    var body: some View {
        NavigationView {
            Form {
                if !model.statusToast.isEmpty {
                    Section {
                        Text(model.statusToast)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.blue)
                    }
                }

                Section(header: Text("快捷入口")) {
                    NavigationLink(destination: DiagnosticLogDetailView()) {
                        SettingsCategoryRow(
                            icon: "doc.text.magnifyingglass",
                            tint: .purple,
                            title: "查看与导出运行日志",
                            detail: logLevelShortLabel
                        )
                    }

                    Button(action: onOpenBookmarksHub) {
                        HStack {
                            SettingsCategoryRow(
                                icon: "icloud.and.arrow.up",
                                tint: .teal,
                                title: "书签管理与 GitHub / Safari 同步"
                            )
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                    }

                    Button(action: onOpenUserscriptsHub) {
                        HStack {
                            SettingsCategoryRow(
                                icon: "curlybraces.square.fill",
                                tint: .orange,
                                title: "油猴脚本管理器 (.user.js)",
                                detail: "\(UserscriptManager.shared.scripts.filter { $0.isEnabled }.count) 个启用"
                            )
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(
                    header: Text("分类设置"),
                    footer: Text("JetBrowser v\(JBBridgeVersion()) (\(JBBridgeGitCommit()))")
                ) {
                    NavigationLink(destination: GeneralAndAppearanceSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "safari.fill",
                            tint: .blue,
                            title: "常规与外观",
                            detail: model.isJetBrowserDefault ? "默认浏览器" : model.config.searchEngine.displayName
                        )
                    }

                    NavigationLink(destination: SpacesManagementSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "person.2.circle.fill",
                            tint: .teal,
                            title: "多空间与分身管理",
                            detail: "\(model.config.customSpaces.count)/\(SpaceProfile.maxCustomSpaces)"
                        )
                    }

                    NavigationLink(destination: TranslationSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "character.bubble.fill",
                            tint: .teal,
                            title: "网页翻译引擎",
                            detail: model.config.effectiveTranslateProvider.shortTitle
                        )
                    }

                    NavigationLink(destination: EngineAndCompatSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "cpu.fill",
                            tint: .indigo,
                            title: "引擎与兼容",
                            detail: model.config.webCompatEnabled ? "兼容开" : "极简"
                        )
                    }

                    NavigationLink(destination: SecurityAndLockdownSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "lock.shield.fill",
                            tint: .orange,
                            title: "安全与净化",
                            detail: "\(model.whitelistedDomains.count) 站例外"
                        )
                    }

                    NavigationLink(destination: MemoryAndPowerSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "memorychip.fill",
                            tint: .green,
                            title: "内存与保活",
                            detail: "\(model.config.maxWebContentMB) MB"
                        )
                    }

                    NavigationLink(destination: StorageAndDiagnosticsSettingsView(model: model)) {
                        SettingsCategoryRow(
                            icon: "internaldrive.fill",
                            tint: .gray,
                            title: "存储与诊断日志",
                            detail: "日志 · 空间清理"
                        )
                    }
                }
            }
            .navigationTitle("JetBrowser 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        model.flushPendingTextCommit()
                        onDismiss()
                    }
                }
            }
            .onDisappear {
                model.flushPendingTextCommit()
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct GeneralAndAppearanceSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(
                header: Text("巨魔默认浏览器"),
                footer: Text("说明：TrollStore 安装的应用以 System 权限运行，iOS「系统设置」默认隐藏所有 System 应用。因此无需前往系统设置，可直接在上方一键写入 LaunchServices 默认浏览器绑定。")
            ) {
                HStack {
                    Text("当前系统默认浏览器")
                    Spacer()
                    Text(model.currentDefaultBrowserDisplay)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(model.isJetBrowserDefault ? .green : .secondary)
                }

                Button(action: {
                    model.switchDefaultBrowser(to: "com.lili.jetbrowser")
                }) {
                    HStack {
                        Image(systemName: model.isJetBrowserDefault ? "checkmark.seal.fill" : "safari.fill")
                            .foregroundColor(model.isJetBrowserDefault ? .green : .blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.isSwitchingDefaultBrowser
                                 ? "正在写入 LaunchServices 默认绑定…"
                                 : (model.isJetBrowserDefault ? "已设为系统默认浏览器（点击重新校验）" : "一键将 JetBrowser 设为系统默认浏览器"))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(.primary)
                            Text("免进系统设置，微信 / 短信 / 备忘录点击 http/https 链接直接拉起")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .disabled(model.isSwitchingDefaultBrowser)

                if model.isJetBrowserDefault {
                    Button(action: {
                        model.switchDefaultBrowser(to: "com.apple.mobilesafari")
                    }) {
                        Label("恢复系统原厂 Safari 为默认浏览器", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(model.isSwitchingDefaultBrowser)
                }
            }

            Section(
                header: Text("单手交互与搜索引擎"),
                footer: Text("可在长按地址栏菜单随时手动「收缩为极窄底栏」并锁定；开启随滚动收缩时，下滑网页自动收窄，点按极窄条即可恢复。")
            ) {
                Picker("地址栏布局", selection: $model.config.addressBarPosition) {
                    ForEach(AddressBarPosition.allCases, id: \.self) { pos in
                        Text(pos.displayName).tag(pos)
                    }
                }
                .onChange(of: model.config.addressBarPosition) { _ in model.commitChange() }

                if model.config.addressBarPosition == .bottom {
                    Toggle(isOn: $model.config.autoMinimizeBarOnScroll) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("随网页滚动自动收缩底栏")
                            Text("默认关闭，避免网页反复重排跳动与额外耗电")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .onChange(of: model.config.autoMinimizeBarOnScroll) { _ in model.commitChange() }
                }

                Picker("默认搜索引擎", selection: $model.config.searchEngine) {
                    ForEach(SearchEngine.allCases, id: \.self) { eng in
                        Text(eng.displayName).tag(eng)
                    }
                }
                .onChange(of: model.config.searchEngine) { _ in model.commitChange() }

                if model.config.searchEngine == .custom {
                    TextField("自定义模板（用 %s 代表关键词）", text: $model.config.customSearchTemplate)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .onChange(of: model.config.customSearchTemplate) { _ in model.commitTextChangeDebounced() }
                }

                Picker("外观模式", selection: $model.config.appearanceMode) {
                    Text("跟随系统").tag("system")
                    Text("始终浅色").tag("light")
                    Text("始终深色").tag("dark")
                }
                .onChange(of: model.config.appearanceMode) { _ in model.commitChange() }
            }

            Section(
                header: Text("应用模式"),
                footer: Text("开启后应用模式悬浮按钮显示为竖向双联微胶囊（上键直达标签页、下键打开控制中心）；关闭则收起为极简单球（单击标签页、长按控制中心）。")
            ) {
                Toggle(isOn: $model.config.isAppModeTabShortcutEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("悬浮按钮显示独立标签快捷键")
                        Text("无需长按，单击即可快速切换标签页")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .onChange(of: model.config.isAppModeTabShortcutEnabled) { _ in model.commitChange() }
            }
        }
        .navigationTitle("常规与外观")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            model.flushPendingTextCommit()
        }
    }
}

private struct TranslationSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(
                header: Text("原生超轻量网页翻译引擎"),
                footer: Text("不点翻译时 0 MB 内存开销：轻点地址栏右侧气泡图标即可一键翻译/还原网页，长按该图标可实时切换「双语对照」与「仅显示译文」。原生 URLSession 免受网页 CSP 跨域拦截，代码块与命令参数自动原样保留。")
            ) {
                Picker("翻译服务通道", selection: $model.config.effectiveTranslateProvider) {
                    ForEach(TranslateProvider.allCases, id: \.self) { prov in
                        Text(prov.displayName).tag(prov)
                    }
                }
                .onChange(of: model.config.effectiveTranslateProvider) { _ in model.commitChange() }

                Picker("默认显示样式", selection: $model.config.effectiveTranslateDisplayMode) {
                    ForEach(TranslateDisplayMode.allCases, id: \.self) { dm in
                        Text(dm.displayName).tag(dm)
                    }
                }
                .onChange(of: model.config.effectiveTranslateDisplayMode) { _ in model.commitChange() }

                Picker("目标翻译语言", selection: $model.config.effectiveTranslateTargetLang) {
                    ForEach(TranslateTargetLanguage.allCases, id: \.self) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .onChange(of: model.config.effectiveTranslateTargetLang) { _ in model.commitChange() }

                Toggle("自动检测并翻译外文网页", isOn: $model.config.isAutoTranslateEnabled)
                    .onChange(of: model.config.isAutoTranslateEnabled) { _ in model.commitChange() }

                if model.config.effectiveTranslateProvider == .openAICompatible {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Base URL")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        TextField(
                            "https://api.openai.com/v1",
                            text: Binding(
                                get: { model.config.translateOpenAIBaseURL ?? "https://api.openai.com/v1" },
                                set: { val in
                                    model.config.translateOpenAIBaseURL = val
                                    model.commitTextChangeDebounced()
                                }
                            )
                        )
                        .font(.system(size: 13.5, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Key（仅保存在本机沙盒外私有目录）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        SecureField(
                            "sk-...",
                            text: Binding(
                                get: { model.config.translateOpenAIKey ?? "" },
                                set: { val in
                                    model.config.translateOpenAIKey = val
                                    model.commitTextChangeDebounced()
                                }
                            )
                        )
                        .font(.system(size: 13.5, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("模型名称 (Model)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        TextField(
                            "gpt-4o-mini / deepseek-chat",
                            text: Binding(
                                get: { model.config.translateOpenAIModel ?? "gpt-4o-mini" },
                                set: { val in
                                    model.config.translateOpenAIModel = val
                                    model.commitTextChangeDebounced()
                                }
                            )
                        )
                        .font(.system(size: 13.5, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    }
                }

                Button(action: {
                    model.testTranslationChannel()
                }) {
                    HStack {
                        Image(systemName: model.isTestingTranslation ? "hourglass" : "bolt.horizontal.circle.fill")
                            .foregroundColor(.blue)
                        Text(model.isTestingTranslation ? "正在测试翻译通道…" : "一键测试当前翻译通道连通性")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .disabled(model.isTestingTranslation)
            }
        }
        .navigationTitle("网页翻译引擎")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            model.flushPendingTextCommit()
        }
    }
}

private struct EngineAndCompatSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(
                header: Text("WebKit 软内核满血升级（iOS 15/16 兼容引擎）"),
                footer: Text("在 .atDocumentStart 以 0 额外物理内存补齐 ES2023~ES2026 标准接口（Promise.withResolvers、ReadableStream 异步迭代、Set 集合运算、Iterator 辅助链、scheduler.postTask 等），消除现代站点白屏。")
            ) {
                Toggle("注入 ES2023~ES2026 标准兼容层", isOn: $model.config.webCompatEnabled)
                    .onChange(of: model.config.webCompatEnabled) { _ in model.commitChange() }

                if !model.config.webCompatEnabled && model.config.defaultUAMode != .nativeIOS16 {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("当前已伪装 Safari 18.4 UA 但关闭了 ES2023~2026 兼容层，iOS 15/16 访问现代站点极易白屏；建议保持开启兼容层，或切回原生 UA。")
                    }
                    .font(.caption)
                    .foregroundColor(.orange)
                }

                Toggle(isOn: $model.config.unlockExperimentalWebKit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("解锁 WebKit 隐藏现代实验特性")
                        Text("修改后需关闭并重开标签页，或重启 App 生效")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .onChange(of: model.config.unlockExperimentalWebKit) { _ in model.commitChange() }

                HStack {
                    Text("已解锁底层 WebKit 特性数")
                    Spacer()
                    Text("\(model.unlockedWebKitCount) 项")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                Picker("默认 User-Agent 伪装", selection: $model.config.defaultUAMode) {
                    ForEach(UAMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: model.config.defaultUAMode) { _ in model.commitChange() }
            }
        }
        .navigationTitle("引擎与兼容")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SecurityAndLockdownSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(
                header: Text("无痕隐私保护"),
                footer: Text("开启面容 ID 锁后，进入无痕空间、离开后再次切入或从后台返回均需验证面容 ID 或设备密码；缩略图打码不会抓取无痕页明文预览图；多任务打码会在切换后台瞬间遮蔽画面。")
            ) {
                Toggle(
                    isOn: Binding(
                        get: { model.config.isIncognitoLockEnabled },
                        set: { newValue in
                            guard newValue != model.config.isIncognitoLockEnabled else { return }
                            if newValue {
                                guard PrivacyLockManager.canEvaluateDeviceOwnerAuthentication() else {
                                    model.statusToast = "请先在 iOS 系统设置中开启面容 ID 或锁屏密码，再启用无痕空间锁"
                                    return
                                }
                                model.config.isIncognitoLockEnabled = true
                                model.statusToast = ""
                                model.commitChange()
                            } else {
                                PrivacyLockManager.shared.authenticateForDisablingLock { granted in
                                    if granted {
                                        model.config.isIncognitoLockEnabled = false
                                        model.statusToast = ""
                                        model.commitChange()
                                    } else {
                                        model.statusToast = "未通过身份验证，已保持无痕空间锁开启"
                                    }
                                }
                            }
                        }
                    )
                ) {
                    Text("无痕空间面容 ID / 密码锁")
                }

                Toggle("无痕标签缩略图打码", isOn: $model.config.isIncognitoThumbnailPrivacyEnabled)
                    .onChange(of: model.config.isIncognitoThumbnailPrivacyEnabled) { _ in model.commitChange() }

                Picker("退后台多任务画面打码", selection: $model.config.effectiveBackgroundPrivacyShieldMode) {
                    ForEach(BackgroundPrivacyShieldMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: model.config.effectiveBackgroundPrivacyShieldMode) { _ in model.commitChange() }
            }

            Section(
                header: Text("网页「锁定模式」防护与白名单联动"),
                footer: Text("默认对全部网站开启「锁定模式」防护（禁用高危 JIT / WebAssembly / WebGL）；仅当站点位于「安全模式白名单 App」网站库（PerSitePreferences.db）或下方例外白名单时才放行满血 JIT，且新增/移出会双向同步至安全模式数据库。")
            ) {
                Picker("全局锁定模式策略", selection: $model.config.lockdownGlobalPolicy) {
                    Text("默认全部锁定 · 仅白名单例外满血").tag(JBLockdownPolicy.auto)
                    Text("强制全部锁定（忽略所有白名单）").tag(JBLockdownPolicy.enforce)
                    Text("全局关闭锁定（全部满血 JIT）").tag(JBLockdownPolicy.exempt)
                }
                .onChange(of: model.config.lockdownGlobalPolicy) { _ in model.commitChange() }

                HStack {
                    Text("当前 WebKit 运行态")
                    Spacer()
                    let summary = model.effectiveWebKitModeSummary
                    Text(summary.text)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(summary.color)
                }

                HStack(spacing: 8) {
                    TextField("输入例外域名，如 google.com", text: $model.newWhitelistDomainInput)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .keyboardType(.URL)
                    Button("加入白名单") {
                        model.addWhitelistDomain()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.blue)
                    .disabled(model.newWhitelistDomainInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if model.whitelistedDomains.isEmpty {
                    HStack {
                        Text("锁定模式例外白名单")
                        Spacer()
                        Button {
                            model.refreshSystemDiagnostics(reloadSystemDomains: true) {
                                model.onLockdownWhitelistChanged?()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("点击扫描同步")
                                Image(systemName: "arrow.clockwise")
                            }
                            .font(.system(size: 13))
                            .foregroundColor(.blue)
                        }
                    }
                } else {
                    DisclosureGroup {
                        ForEach(model.whitelistedDomains, id: \.self) { dom in
                            HStack {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundColor(.green)
                                    .font(.system(size: 12))
                                Text(dom)
                                    .font(.system(size: 13, design: .monospaced))
                                Spacer()
                                Button {
                                    model.removeWhitelistDomain(dom)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundColor(.red)
                                        .font(.system(size: 16))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    } label: {
                        HStack {
                            Text("锁定模式例外白名单库")
                            Spacer()
                            Text("已放行 \(model.whitelistedDomains.count) 个域名")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.green)
                        }
                    }
                }

                HStack {
                    Text("iOS 系统级锁定模式状态")
                    Spacer()
                    Text(model.systemLockdownOn ? "系统已开启" : "系统未开启")
                        .foregroundColor(model.systemLockdownOn ? .orange : .secondary)
                }

                Toggle(
                    isOn: Binding(
                        get: { model.bypassMarkerFound },
                        set: { newVal in model.setSelfAppBypass(newVal) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("容器级标记同步 (cpmconfig_ignore)")
                        Text(model.bypassMarkerFound ? "已写入容器（与安全模式白名单 App 显示同步）" : "未写入容器")
                            .font(.system(size: 11.5))
                            .foregroundColor(model.bypassMarkerFound ? .green : .secondary)
                    }
                }
            }

            Section(
                header: Text("Loon 互补网页净化与弹窗控制"),
                footer: Text("绝不内置臃肿域名规则库；折叠广告被 Loon REJECT 后的空白占位框。新窗口弹窗默认「拦截时弹窗询问」，正常点击直接放行，可疑或延迟弹窗会弹出确认面板由您决定允许或始终信任。")
            ) {
                Toggle("折叠残留广告空白占位框", isOn: $model.config.domPurifierEnabled)
                    .onChange(of: model.config.domPurifierEnabled) { _ in model.commitChange() }

                Picker("新窗口弹窗策略", selection: $model.config.effectivePopupPolicy) {
                    ForEach(PopupPolicy.allCases, id: \.self) { pol in
                        Text(pol.displayName).tag(pol)
                    }
                }
                .onChange(of: model.config.effectivePopupPolicy) { _ in model.commitChange() }

                Picker("外部 App 链接跳转策略", selection: $model.config.effectiveUniversalLinkPolicy) {
                    ForEach(UniversalLinkPolicy.allCases, id: \.self) { pol in
                        Text(pol.displayName).tag(pol)
                    }
                }
                .onChange(of: model.config.effectiveUniversalLinkPolicy) { _ in model.commitChange() }

                Toggle("启用油猴脚本注入引擎", isOn: $model.config.userscriptsEnabled)
                    .onChange(of: model.config.userscriptsEnabled) { _ in model.commitChange() }
            }
        }
        .navigationTitle("安全与净化")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MemoryAndPowerSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(
                header: Text("4GB 内存闲置脱水与 0% 耗电 Jetsam 护航"),
                footer: Text("不使用后台静音音频，待机 0% 耗电；退后台仅通过短时 root 助手 jetbrowserctl --bg-guard 锁住 Jetsam 水位，防止切去微信再切回白屏重刷。")
            ) {
                HStack {
                    Text("Root 助手 (jetbrowserctl)")
                    Spacer()
                    Text(model.rootHelperOK ? "Persona(99/uid=0) 就绪" : "未激活（沙盒环境）")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(model.rootHelperOK ? .green : .secondary)
                }

                Picker("闲置标签自动无损脱水", selection: $model.config.idleDehydrateMinutes) {
                    Text("不自动脱水").tag(0)
                    Text("10 分钟未访问").tag(10)
                    Text("20 分钟未访问（4GB 推荐）").tag(20)
                    Text("30 分钟未访问").tag(30)
                    Text("60 分钟未访问").tag(60)
                }
                .onChange(of: model.config.idleDehydrateMinutes) { _ in model.commitChange() }

                Toggle("退后台 Jetsam 提档防杀护航", isOn: $model.config.jetsamBgGuardEnabled)
                    .onChange(of: model.config.jetsamBgGuardEnabled) { _ in model.commitChange() }

                Stepper(
                    "保护优先级档位：\(model.config.targetJetsamBand)",
                    value: $model.config.targetJetsamBand,
                    in: 70...92,
                    step: 2
                )
                .onChange(of: model.config.targetJetsamBand) { _ in model.commitChange() }

                Stepper(
                    "单网页软内存上限：\(model.config.maxWebContentMB) MB",
                    value: $model.config.maxWebContentMB,
                    in: 300...1200,
                    step: 50
                )
                .onChange(of: model.config.maxWebContentMB) { _ in model.commitChange() }

                Text("重度 AI 站点（如 Gemini、Antigravity 等）常驻约 800~1000 MB，建议调至 950~1050 MB 以防切后台失保。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button("立即脱水全部后台标签（保留滚动进度）") {
                    let count = model.onDehydrateAllBackground?() ?? 0
                    model.statusToast = "已无损脱水 \(count) 个后台标签，内存已释放"
                }

                Button("强制全量脱水释放内存（含当前活动页面）") {
                    let count = model.onDehydrateAllIncludingActive?() ?? 0
                    model.statusToast = "已强制脱水 \(count) 个标签（含当前页），当前 WebContent 已挂起归零"
                }
                .foregroundColor(.orange)

                Button("执行内核级无损内存回收 (jetbrowserctl --trim)") {
                    model.onRunKernelMemoryTrim? { summary in
                        model.statusToast = summary
                    }
                }
            }
        }
        .navigationTitle("内存与保活")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private enum SpaceEditorSheetMode: Identifiable {
    case create
    case edit(SpaceProfile)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let space): return "edit-\(space.id)"
        }
    }
}

private enum SpaceConfirmAction: Identifiable {
    case purge(SpaceProfile)
    case delete(SpaceProfile)

    var id: String {
        switch self {
        case .purge(let space): return "purge-\(space.id)"
        case .delete(let space): return "delete-\(space.id)"
        }
    }
}

private struct SpacesManagementSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel
    @State private var editorSheetMode: SpaceEditorSheetMode?
    @State private var pendingConfirm: SpaceConfirmAction?

    private var standardSpace: SpaceProfile {
        model.config.effectiveSpaces.first(where: { $0.isStandard }) ?? SpaceProfile.standardDefault()
    }

    private var incognitoSpace: SpaceProfile {
        model.config.effectiveSpaces.first(where: { $0.isIncognito }) ?? SpaceProfile.incognitoDefault()
    }

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(
                header: Text("新建分身"),
                footer: Text(
                    model.config.canCreateCustomSpace
                        ? "每个自定义分身拥有独立持久化容器（独立 Cookie / 登录态 / 缓存）；重命名或更换图标不会丢失登录态。"
                        : "已达自定义分身上限 \(SpaceProfile.maxCustomSpaces) 个，请先删除不需要的分身后再新建。"
                )
            ) {
                Button {
                    editorSheetMode = .create
                } label: {
                    HStack {
                        Label("新建自定义分身", systemImage: "plus.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("\(model.config.customSpaces.count)/\(SpaceProfile.maxCustomSpaces)")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(model.config.canCreateCustomSpace ? .secondary : .orange)
                    }
                }
                .disabled(!model.config.canCreateCustomSpace)
            }

            Section(header: Text("自定义分身（\(model.config.customSpaces.count)）")) {
                if model.config.customSpaces.isEmpty {
                    Text("暂无自定义分身，点击上方「新建自定义分身」即可创建独立登录空间。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                } else {
                    ForEach(model.config.customSpaces) { space in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Image(systemName: space.symbolName)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundColor(.teal)
                                    .frame(width: 26, height: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(space.displayName)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        if model.config.activeSpaceId == space.id {
                                            Text("当前")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundColor(.teal)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.teal.opacity(0.14))
                                                .cornerRadius(5)
                                        }
                                    }
                                    Text("独立持久化容器 · \(model.tabCountForSpace?(space.id) ?? 0) 个标签")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }

                            Toggle("应用模式（隐藏底栏）", isOn: Binding(
                                get: { space.appModeEnabled == true },
                                set: { val in
                                    _ = model.onSetSpaceAppMode?(space.id, val)
                                }
                            ))
                            .font(.system(size: 13.5))

                            HStack(spacing: 14) {
                                Button {
                                    editorSheetMode = .edit(space)
                                } label: {
                                    Label("重命名/改图标", systemImage: "pencil")
                                        .font(.system(size: 12.5, weight: .medium))
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    pendingConfirm = .purge(space)
                                } label: {
                                    Label("清空数据", systemImage: "arrow.counterclockwise")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.orange)
                                }
                                .buttonStyle(.borderless)

                                Spacer()

                                Button {
                                    pendingConfirm = .delete(space)
                                } label: {
                                    Label("删除分身", systemImage: "trash")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundColor(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section(
                header: Text("内置空间（不可删除）"),
                footer: Text("默认空间与无痕隐私为系统内置空间，始终保留且不支持删除。")
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: standardSpace.symbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.blue)
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(standardSpace.displayName)
                                .font(.system(size: 15, weight: .medium))
                            Text("主持久化空间 · \(model.tabCountForSpace?(standardSpace.id) ?? 0) 个标签")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("内置")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                    }

                    Toggle("应用模式（隐藏底栏）", isOn: Binding(
                        get: { standardSpace.appModeEnabled == true },
                        set: { val in
                            _ = model.onSetSpaceAppMode?(standardSpace.id, val)
                        }
                    ))
                    .font(.system(size: 13.5))
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: incognitoSpace.symbolName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.purple)
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(incognitoSpace.displayName)
                                .font(.system(size: 15, weight: .medium))
                            Text("纯内存无痕沙盒 · \(model.tabCountForSpace?(incognitoSpace.id) ?? 0) 个标签")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("内置")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                    }

                    Toggle("应用模式（隐藏底栏）", isOn: Binding(
                        get: { incognitoSpace.appModeEnabled == true },
                        set: { val in
                            _ = model.onSetSpaceAppMode?(incognitoSpace.id, val)
                        }
                    ))
                    .font(.system(size: 13.5))
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("多空间与分身管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editorSheetMode) { mode in
            SpaceProfileEditorSheet(
                mode: mode,
                nextDefaultIndex: model.config.customSpaces.count + 1,
                onSave: { rawName, chosenSymbol in
                    switch mode {
                    case .create:
                        if let created = model.onCreateCustomSpace?(rawName, chosenSymbol) {
                            model.statusToast = "已新建分身「\(created.displayName)」"
                        } else {
                            model.statusToast = "新建分身失败（可能已达 \(SpaceProfile.maxCustomSpaces) 个上限）"
                        }
                    case .edit(let existing):
                        if let updated = model.onRenameCustomSpace?(existing.id, rawName, chosenSymbol) {
                            model.statusToast = "已更新分身「\(updated.displayName)」（登录态零丢失）"
                        } else {
                            model.statusToast = "分身名称不能为空"
                        }
                    }
                    editorSheetMode = nil
                },
                onCancel: {
                    editorSheetMode = nil
                }
            )
        }
        .alert(item: $pendingConfirm) { action in
            switch action {
            case .purge(let space):
                return Alert(
                    title: Text("清空「\(space.displayName)」数据？"),
                    message: Text("将关闭该分身内全部标签，并清空其独立 Cookie 登录态与缓存数据；分身空间本身会保留。"),
                    primaryButton: .destructive(Text("清空数据")) {
                        model.onPurgePersonaSpace?(space.id)
                        model.statusToast = "已清空「\(space.displayName)」登录态与缓存"
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            case .delete(let space):
                return Alert(
                    title: Text("彻底删除分身「\(space.displayName)」？"),
                    message: Text("将彻底移除该分身的全部标签、独立 Cookie 登录态与缓存数据（底层存储将自动清理并支持重启自愈）。此操作不可撤销。"),
                    primaryButton: .destructive(Text("删除分身")) {
                        if model.onDeleteCustomSpace?(space.id) == true {
                            model.statusToast = "已删除分身「\(space.displayName)」并触发底层隔离存储清理"
                        } else {
                            model.statusToast = "无法删除该空间"
                        }
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
        }
    }
}

private struct SpaceProfileEditorSheet: View {
    let mode: SpaceEditorSheetMode
    let nextDefaultIndex: Int
    let onSave: (String, String) -> Void
    let onCancel: () -> Void

    @State private var nameInput: String
    @State private var selectedSymbol: String

    init(
        mode: SpaceEditorSheetMode,
        nextDefaultIndex: Int,
        onSave: @escaping (String, String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.mode = mode
        self.nextDefaultIndex = nextDefaultIndex
        self.onSave = onSave
        self.onCancel = onCancel
        switch mode {
        case .create:
            _nameInput = State(initialValue: "")
            _selectedSymbol = State(initialValue: SpaceProfile.defaultCustomSymbolName)
        case .edit(let space):
            _nameInput = State(initialValue: space.displayName)
            _selectedSymbol = State(initialValue: space.symbolName)
        }
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var collapsedInput: String {
        nameInput
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var exceedsMaxLength: Bool {
        collapsedInput.count > SpaceProfile.maxNameLength
    }

    private var normalizedPreview: String {
        if collapsedInput.isEmpty {
            return isEditing ? "" : "分身 \(nextDefaultIndex)"
        }
        return SpaceProfile.normalizeName(collapsedInput, fallback: "")
    }

    private var canSubmit: Bool {
        isEditing ? !collapsedInput.isEmpty : true
    }

    private var availableSymbols: [String] {
        var list = SpaceProfile.presetCustomSymbols
        if !selectedSymbol.isEmpty && !list.contains(selectedSymbol) {
            list.insert(selectedSymbol, at: 0)
        }
        return list
    }

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("分身名称"),
                    footer: Text(
                        exceedsMaxLength
                            ? "已超出 \(SpaceProfile.maxNameLength) 字上限，保存时将自动截断为「\(normalizedPreview)」。"
                            : (isEditing
                                ? "重命名仅修改显示名称与图标，底层隔离容器 UUID 绝对不变，100% 零掉登录。"
                                : "留空保存将默认命名为「分身 \(nextDefaultIndex)」，最多 \(SpaceProfile.maxNameLength) 字。")
                    )
                ) {
                    HStack {
                        TextField("分身 \(nextDefaultIndex)", text: $nameInput)
                            .disableAutocorrection(true)
                        Text("\(collapsedInput.count)/\(SpaceProfile.maxNameLength)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(exceedsMaxLength ? .orange : .secondary)
                    }
                }

                Section(header: Text("选择图标")) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5),
                        spacing: 12
                    ) {
                        ForEach(availableSymbols, id: \.self) { sym in
                            let isPicked = (selectedSymbol == sym)
                            Button {
                                selectedSymbol = sym
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isPicked ? Color.teal.opacity(0.20) : Color(UIColor.secondarySystemFill))
                                        .frame(height: 44)
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(isPicked ? Color.teal : Color.clear, lineWidth: 1.6)
                                        .frame(height: 44)
                                    Image(systemName: sym)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(isPicked ? .teal : .primary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle(isEditing ? "编辑分身" : "新建自定义分身")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        onCancel()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        onSave(nameInput, selectedSymbol)
                    }
                    .disabled(!canSubmit)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct StorageAndDiagnosticsSettingsView: View {
    @ObservedObject var model: BrowserSettingsBridgeModel

    var body: some View {
        Form {
            if !model.statusToast.isEmpty {
                Section {
                    Text(model.statusToast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                }
            }

            Section(header: Text("诊断日志与版本")) {
                NavigationLink(destination: DiagnosticLogDetailView()) {
                    Label("查看与导出运行日志 (jetbrowser.log)", systemImage: "doc.text.magnifyingglass")
                }

                Picker("诊断日志详细程度", selection: Binding(
                    get: { model.config.effectiveLogLevel },
                    set: { newLevel in
                        model.config.effectiveLogLevel = newLevel
                        JBLogger.shared.setLevel(newLevel)
                        model.commitChange()
                    }
                )) {
                    Text("详细诊断（初期推荐）").tag(JBLogLevel.verbose)
                    Text("标准精简").tag(JBLogLevel.standard)
                    Text("关闭日志").tag(JBLogLevel.off)
                }

                HStack {
                    Text("版本信息")
                    Spacer()
                    Text("v\(JBBridgeVersion()) (\(JBBridgeGitCommit()))")
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            Section(header: Text("多空间数据隔离与缓存清理")) {
                ForEach(model.config.customSpaces) { space in
                    Button("清空「\(space.displayName)」登录态与缓存", role: .destructive) {
                        model.onPurgePersonaSpace?(space.id)
                        model.statusToast = "\(space.displayName) 数据已清空"
                    }
                }
                Button("清理默认空间网页缓存（保留 Cookie 登录态）") {
                    model.onClearStandardCache?()
                    model.statusToast = "已清理网页离线与图片缓存"
                }
            }
        }
        .navigationTitle("存储与诊断日志")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct JBActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            var topVC = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
            while let presented = topVC?.presentedViewController, !presented.isBeingDismissed {
                topVC = presented
            }
            let anchorView = topVC?.view
            pop.sourceView = anchorView
            if let anchorView = anchorView {
                pop.sourceRect = CGRect(x: anchorView.bounds.midX, y: 64, width: 1, height: 1)
            }
            pop.permittedArrowDirections = []
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct DiagnosticLogDetailView: View {
    @State private var logText: String = "正在读取运行日志…"
    @State private var exportShareItem: IdentifiableShareURL? = nil
    @State private var didCopyFeedback: Bool = false

    var body: some View {
        ScrollView {
            Text(logText)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .navigationTitle("运行诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 14) {
                    Button("清空") {
                        JBLogger.shared.clearLogs {
                            logText = "(已清空)"
                        }
                    }
                    Button(didCopyFeedback ? "已复制" : "复制") {
                        UIPasteboard.general.string = logText
                        didCopyFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            didCopyFeedback = false
                        }
                    }
                    Button("导出") {
                        JBLogger.shared.exportLogFile { url in
                            if let url = url {
                                exportShareItem = IdentifiableShareURL(url: url)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            JBLogger.shared.readCombinedLogs { txt in
                logText = txt.isEmpty ? "(暂无日志)" : txt
            }
        }
        .sheet(item: $exportShareItem) { item in
            JBActivityShareSheet(items: [item.url])
        }
    }
}

// MARK: - 2. Bookmark Manager & GitHub / Floccus / Safari Sync Hub

struct BookmarkFolderPickerView: View {
    let bookmarkId: String
    var onMoved: (String) -> Void
    var onDismiss: () -> Void

    @State private var folderOptions: [BookmarkFolderOption] = []
    @State private var currentBookmark: BookmarkNode? = nil
    @State private var searchText: String = ""
    @State private var errorMessage: String = ""
    @State private var showCreateFolder: Bool = false
    @State private var newFolderTitle: String = ""
    @State private var newFolderParentKey: String = ""

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedSearch.isEmpty
    }

    private var filteredOptions: [BookmarkFolderOption] {
        guard isSearching else { return folderOptions }
        let q = trimmedSearch.lowercased()
        return folderOptions.filter {
            $0.title.lowercased().contains(q) || $0.fullPathDisplay.lowercased().contains(q)
        }
    }

    private var currentParentId: String? {
        currentBookmark?.parentId
    }

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("当前书签")) {
                    if let bm = currentBookmark {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bm.title)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(2)
                            Text(JBURLHelper.displayDomain(bm.urlString))
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Label(
                                "当前位置：\(BookmarkSyncEngine.shared.folderDisplayPath(forParentId: bm.parentId))",
                                systemImage: "folder"
                            )
                            .font(.system(size: 12))
                            .foregroundColor(.blue)
                            .lineLimit(2)
                        }
                        .padding(.vertical, 2)
                    } else {
                        Text("该书签已不存在")
                            .font(.system(size: 13.5))
                            .foregroundColor(.orange)
                    }
                }

                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.red)
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField("搜索文件夹…", text: $searchText)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        if !searchText.isEmpty {
                            Button(action: { searchText = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    if !showCreateFolder {
                        Button(action: {
                            errorMessage = ""
                            showCreateFolder = true
                        }) {
                            Label("新建文件夹并移入", systemImage: "folder.badge.plus")
                                .font(.system(size: 14.5, weight: .medium))
                        }
                    } else {
                        TextField("新文件夹名称", text: $newFolderTitle)
                        Picker("父目录", selection: $newFolderParentKey) {
                            Text("根目录").tag("")
                            ForEach(folderOptions.filter { $0.folderId != nil }) { opt in
                                Text(opt.fullPathDisplay).tag(opt.folderId ?? "")
                            }
                        }
                        HStack {
                            Button("创建并移入") {
                                createFolderAndMove()
                            }
                            .font(.system(size: 14.5, weight: .semibold))
                            .disabled(newFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Spacer()
                            Button("取消") {
                                newFolderTitle = ""
                                showCreateFolder = false
                            }
                            .foregroundColor(.secondary)
                        }
                    }
                }

                Section(
                    header: Text(
                        isSearching
                            ? "匹配文件夹（\(filteredOptions.count)）"
                            : "选择目标文件夹（\(folderOptions.count)）"
                    )
                ) {
                    if filteredOptions.isEmpty {
                        Text("未找到匹配的文件夹")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(filteredOptions) { opt in
                            let isCurrent = (opt.folderId == currentParentId)
                            let indent: CGFloat = isSearching ? 0 : CGFloat(min(max(0, opt.depth - 1), 5)) * 16
                            let parentSubtitle = isSearching ? parentPathDisplay(for: opt) : ""
                            Button(action: { selectFolder(opt) }) {
                                HStack(spacing: 10) {
                                    Image(systemName: opt.folderId == nil ? "tray.full.fill" : "folder.fill")
                                        .foregroundColor(opt.folderId == nil ? .indigo : .blue)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(opt.title)
                                            .font(.system(size: 14.5, weight: isCurrent ? .semibold : .regular))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        if !parentSubtitle.isEmpty {
                                            Text(parentSubtitle)
                                                .font(.system(size: 11.5))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text("\(opt.folderId == nil ? opt.directBookmarkCount : opt.totalDescendantCount)")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                    if isCurrent {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(.blue)
                                    }
                                }
                                .padding(.leading, indent)
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择存放文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消", action: onDismiss)
                }
            }
            .onAppear {
                reloadOptions()
            }
            .onReceive(NotificationCenter.default.publisher(for: .jbBookmarksDidChange)) { _ in
                reloadOptions()
            }
        }
        .navigationViewStyle(.stack)
    }

    private func parentPathDisplay(for opt: BookmarkFolderOption) -> String {
        guard opt.folderId != nil else { return "" }
        if opt.depth <= 1 { return "根目录" }
        let parts = opt.fullPathDisplay.components(separatedBy: " / ")
        if parts.count <= 1 { return "根目录" }
        return parts.dropLast().joined(separator: " / ")
    }

    private func reloadOptions() {
        let engine = BookmarkSyncEngine.shared
        currentBookmark = engine.node(byId: bookmarkId).flatMap { $0.kind == .bookmark ? $0 : nil }
        let opts = engine.folderOptionsSnapshot()
        folderOptions = opts
        if !newFolderParentKey.isEmpty && !opts.contains(where: { $0.folderId == newFolderParentKey }) {
            newFolderParentKey = ""
        }
    }

    private func selectFolder(_ opt: BookmarkFolderOption) {
        errorMessage = ""
        let res = BookmarkSyncEngine.shared.moveBookmark(id: bookmarkId, toParentId: opt.folderId)
        switch res {
        case .moved, .mergedIntoExisting:
            onMoved(opt.title)
        case .unchanged:
            onDismiss()
        case .invalidBookmark:
            reloadOptions()
            errorMessage = "该书签已不存在，无法移动"
        case .invalidTargetFolder:
            reloadOptions()
            errorMessage = "目标文件夹已不存在，已刷新列表，请重新选择"
        }
    }

    private func createFolderAndMove() {
        let trimmed = newFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请输入文件夹名称"
            return
        }
        errorMessage = ""
        let parentId: String? = newFolderParentKey.isEmpty ? nil : newFolderParentKey
        if let pid = parentId,
           BookmarkSyncEngine.shared.node(byId: pid)?.kind != .folder {
            reloadOptions()
            errorMessage = "所选父目录已不存在，已刷新列表，请重新选择"
            return
        }
        let created = BookmarkSyncEngine.shared.createFolder(title: trimmed, parentId: parentId)
        let res = BookmarkSyncEngine.shared.moveBookmark(id: bookmarkId, toParentId: created.id)
        switch res {
        case .moved, .mergedIntoExisting:
            newFolderTitle = ""
            showCreateFolder = false
            onMoved(created.title)
        case .unchanged:
            onDismiss()
        case .invalidBookmark:
            reloadOptions()
            errorMessage = "文件夹已创建，但原书签已不存在"
        case .invalidTargetFolder:
            reloadOptions()
            errorMessage = "移动失败，请重新选择目标文件夹"
        }
    }
}

private final class BookmarkHubDebouncers: ObservableObject {
    let searchDebouncer = JBActionDebouncer()
    let settingsDebouncer = JBActionDebouncer()
    var pendingSettingsSnapshot: GitHubSyncSettings? = nil

    deinit {
        searchDebouncer.cancel()
        settingsDebouncer.cancel()
    }
}

struct BookmarkHubSheetView: View {
    var onOpenURL: (String) -> Void
    var onRequestImportLocalFile: () -> Void
    var onRequestExportFile: (String, String) -> Void
    var onDismiss: () -> Void

    @StateObject private var debouncers = BookmarkHubDebouncers()

    @State private var currentFolderId: String? = nil
    @State private var folderTrail: [(id: String?, title: String)] = [(nil, "根目录")]
    @State private var items: [BookmarkNode] = []
    @State private var searchQuery: String = ""
    @State private var searchResults: [BookmarkNode] = []
    @State private var movingBookmark: BookmarkNode? = nil
    @State private var folderPendingDelete: BookmarkNode? = nil
    @State private var showDeleteFolderConfirm: Bool = false

    @State private var syncSettings: GitHubSyncSettings = BookmarkSyncEngine.shared.syncSettings
    @State private var isSyncing: Bool = BookmarkSyncEngine.shared.isSyncing
    @State private var keychainNotice: String = ""
    @State private var isImportingSafari: Bool = false
    @State private var bannerMessage: String = ""

    @State private var showAddBookmark = false
    @State private var newBMTitle = ""
    @State private var newBMURL = ""
    @State private var newBMFav = true

    @State private var showAddFolder = false
    @State private var newFolderTitle = ""

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearchingBookmarks: Bool {
        !trimmedSearchQuery.isEmpty
    }

    var body: some View {
        NavigationView {
            List {
                if !bannerMessage.isEmpty {
                    Section {
                        Text(bannerMessage)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.blue)
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField("搜索书签（标题 / 网址 / 文件夹）", text: $searchQuery)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        if !searchQuery.isEmpty {
                            Button(action: { searchQuery = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if isSearchingBookmarks {
                    Section(header: Text("搜索结果（\(searchResults.count)）")) {
                        if searchResults.isEmpty {
                            Text("未找到匹配的书签")
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(searchResults) { node in
                                bookmarkRow(node, showPathBadge: true)
                            }
                        }
                    }
                } else {
                    Section(header: Text("当前路径：\(folderTrail.map { $0.title }.joined(separator: " / "))")) {
                        if folderTrail.count > 1 {
                            Button(action: popFolder) {
                                Label("返回上一级文件夹", systemImage: "arrow.turn.up.left")
                            }
                        }

                        if items.isEmpty {
                            Text("此目录暂无书签")
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(items) { node in
                                if node.kind == .folder {
                                    let counts = BookmarkSyncEngine.shared.descendantCounts(ofFolderId: node.id)
                                    let itemCount = counts.bookmarks + counts.folders
                                    Button(action: { enterFolder(node) }) {
                                        HStack {
                                            Image(systemName: "folder.fill").foregroundColor(.blue)
                                            Text(node.title).foregroundColor(.primary)
                                            Spacer()
                                            Text("\(itemCount)")
                                                .font(.system(size: 12))
                                                .foregroundColor(.secondary)
                                            Image(systemName: "chevron.right").font(.system(size: 12)).foregroundColor(.secondary)
                                        }
                                    }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button {
                                            handleFolderDeleteTap(node)
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                        .tint(.red)
                                    }
                                } else {
                                    bookmarkRow(node, showPathBadge: false)
                                }
                            }
                        }

                        HStack(spacing: 16) {
                            Button(action: { showAddBookmark = true }) {
                                Label("新增书签", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            Spacer()
                            Button(action: { showAddFolder = true }) {
                                Label("新建文件夹", systemImage: "folder.badge.plus")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                if showAddBookmark {
                    Section(header: Text("新增书签")) {
                        TextField("书签标题", text: $newBMTitle)
                        TextField("网址 (https://...)", text: $newBMURL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        Toggle("固定到起始页个人收藏", isOn: $newBMFav)
                        HStack {
                            Button("保存书签") {
                                if BookmarkSyncEngine.shared.addOrUpdateBookmark(
                                    title: newBMTitle,
                                    urlString: newBMURL,
                                    parentId: currentFolderId,
                                    isFavorite: newBMFav
                                ) != nil {
                                    newBMTitle = ""
                                    newBMURL = ""
                                    showAddBookmark = false
                                    refreshList()
                                }
                            }
                            Spacer()
                            Button("取消") { showAddBookmark = false }
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if showAddFolder {
                    Section(header: Text("新建文件夹")) {
                        TextField("文件夹名称", text: $newFolderTitle)
                        HStack {
                            Button("创建") {
                                _ = BookmarkSyncEngine.shared.createFolder(title: newFolderTitle, parentId: currentFolderId)
                                newFolderTitle = ""
                                showAddFolder = false
                                refreshList()
                            }
                            Spacer()
                            Button("取消") { showAddFolder = false }
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(
                    header: Text("GitHub 双向书签云同步（兼容电脑 Floccus）"),
                    footer: Text("Gist 模式若留空 Gist ID，首次同步将自动创建私有 Secret Gist 并同时写入 jetbrowser-bookmarks.json 与标准 bookmarks.html；仓库模式支持 .xbel（Floccus 默认）与 .html 双向增量合并。")
                ) {
                    Toggle("启用 GitHub 云同步", isOn: $syncSettings.enabled)
                        .onChange(of: syncSettings.enabled) { _ in persistDiscreteSyncSettingChange() }

                    Picker("同步通道", selection: $syncSettings.mode) {
                        ForEach(GitHubSyncMode.allCases, id: \.self) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    .onChange(of: syncSettings.mode) { _ in persistDiscreteSyncSettingChange() }

                    SecureField("GitHub Token (需 gist 或 repo 权限)", text: $syncSettings.token)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .onChange(of: syncSettings.token) { _ in scheduleDebouncedSyncSettingsPersist() }

                    if syncSettings.mode == .gist {
                        TextField("Gist ID（留空则首次自动创建私有 Gist）", text: $syncSettings.gistId)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .onChange(of: syncSettings.gistId) { _ in scheduleDebouncedSyncSettingsPersist() }
                    } else {
                        TextField("仓库名 (owner/repo)", text: $syncSettings.repoFullName)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .onChange(of: syncSettings.repoFullName) { _ in scheduleDebouncedSyncSettingsPersist() }
                        TextField("分支 (默认 main)", text: $syncSettings.branch)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .onChange(of: syncSettings.branch) { _ in scheduleDebouncedSyncSettingsPersist() }
                        TextField("文件路径 (如 bookmarks.xbel 或 bookmarks.html)", text: $syncSettings.filePath)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .onChange(of: syncSettings.filePath) { _ in scheduleDebouncedSyncSettingsPersist() }
                    }

                    Toggle("启动静默拉取 & 改动 5 秒自动推送", isOn: $syncSettings.autoSyncEnabled)
                        .onChange(of: syncSettings.autoSyncEnabled) { _ in persistDiscreteSyncSettingChange() }

                    HStack {
                        Text("同步状态")
                        Spacer()
                        Text(isSyncing ? "正在同步…" : syncSettings.lastSyncSummary)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }

                    if !keychainNotice.isEmpty {
                        Text(keychainNotice)
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                    }

                    Button(action: triggerManualSync) {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(isSyncing ? "同步执行中…" : "立即双向同步")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isSyncing)
                }

                Section(header: Text("本机 Safari 一键迁移与本地导入导出")) {
                    Button(action: runSafariImport) {
                        Label(
                            isImportingSafari ? "正在导入本机 Safari 书签…" : "一键导入本机 Safari 书签 (Bookmarks.db)",
                            systemImage: "safari.fill"
                        )
                    }
                    .disabled(isImportingSafari)
                    Button(action: onRequestImportLocalFile) {
                        Label("从本地文件导入 (.html / .xbel / .json)", systemImage: "square.and.arrow.down")
                    }
                    Button(action: {
                        onRequestExportFile(BookmarkSyncEngine.shared.exportNetscapeHTML(), "jetbrowser-bookmarks.html")
                    }) {
                        Label("导出标准 HTML 书签文件", systemImage: "square.and.arrow.up")
                    }
                    Button(action: {
                        onRequestExportFile(BookmarkSyncEngine.shared.exportXBEL(), "bookmarks.xbel")
                    }) {
                        Label("导出 Floccus XBEL 书签文件", systemImage: "doc.badge.gearshape")
                    }
                }
            }
            .navigationTitle("书签与云同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        flushPendingSyncSettingsPersist(force: false)
                        onDismiss()
                    }
                }
            }
            .onAppear {
                refreshList()
            }
            .onDisappear {
                debouncers.searchDebouncer.cancel()
                flushPendingSyncSettingsPersist(force: false)
            }
            .onChange(of: searchQuery) { _ in
                scheduleSearchRefresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: .jbBookmarksDidChange)) { _ in
                refreshList()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                flushPendingSyncSettingsPersist(force: false)
            }
        }
        .navigationViewStyle(.stack)
        .sheet(item: $movingBookmark) { bm in
            BookmarkFolderPickerView(
                bookmarkId: bm.id,
                onMoved: { targetName in
                    movingBookmark = nil
                    bannerMessage = "已移动到「\(targetName)」"
                    refreshList()
                },
                onDismiss: {
                    movingBookmark = nil
                }
            )
        }
        .confirmationDialog(
            folderPendingDelete.map { "删除文件夹「\($0.title)」" } ?? "删除文件夹",
            isPresented: $showDeleteFolderConfirm,
            titleVisibility: .visible,
            presenting: folderPendingDelete
        ) { folder in
            let parentDisplay = BookmarkSyncEngine.shared.folderDisplayPath(forParentId: folder.parentId)
            Button("仅删文件夹（内容移回\(parentDisplay)）") {
                BookmarkSyncEngine.shared.deleteFolderPromotingChildren(id: folder.id)
                folderPendingDelete = nil
                bannerMessage = "已删除文件夹「\(folder.title)」，内容已移回\(parentDisplay)"
                refreshList()
            }
            Button("连同内部全部书签一并删除", role: .destructive) {
                BookmarkSyncEngine.shared.deleteNode(id: folder.id)
                folderPendingDelete = nil
                bannerMessage = "已删除文件夹「\(folder.title)」及内部全部内容"
                refreshList()
            }
            Button("取消", role: .cancel) {
                folderPendingDelete = nil
            }
        } message: { folder in
            let counts = BookmarkSyncEngine.shared.descendantCounts(ofFolderId: folder.id)
            if counts.folders > 0 {
                Text("该文件夹内包含 \(counts.folders) 个子文件夹和 \(counts.bookmarks) 条书签。")
            } else {
                Text("该文件夹内包含 \(counts.bookmarks) 条书签。")
            }
        }
    }

    @ViewBuilder
    private func bookmarkRow(_ node: BookmarkNode, showPathBadge: Bool) -> some View {
        HStack(spacing: 10) {
            Button(action: {
                onOpenURL(node.urlString)
            }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(node.urlString)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if showPathBadge {
                        Text("📁 \(BookmarkSyncEngine.shared.folderDisplayPath(forParentId: node.parentId))")
                            .font(.system(size: 11))
                            .foregroundColor(.blue)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button(action: {
                movingBookmark = node
            }) {
                Image(systemName: "folder")
                    .foregroundColor(.blue)
            }
            .buttonStyle(.plain)
            Button(action: {
                BookmarkSyncEngine.shared.toggleFavorite(id: node.id)
                refreshList()
            }) {
                Image(systemName: node.isFavorite ? "star.fill" : "star")
                    .foregroundColor(node.isFavorite ? .orange : .secondary)
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            Button {
                movingBookmark = node
            } label: {
                Label("移动到文件夹", systemImage: "folder.fill")
            }
            Button {
                BookmarkSyncEngine.shared.toggleFavorite(id: node.id)
                refreshList()
            } label: {
                Label(
                    node.isFavorite ? "取消个人收藏" : "加入个人收藏",
                    systemImage: node.isFavorite ? "star.slash" : "star.fill"
                )
            }
            Button(role: .destructive) {
                BookmarkSyncEngine.shared.deleteNode(id: node.id)
                refreshList()
            } label: {
                Label("删除书签", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                BookmarkSyncEngine.shared.deleteNode(id: node.id)
                refreshList()
            } label: {
                Label("删除", systemImage: "trash")
            }
            .tint(.red)
            Button {
                movingBookmark = node
            } label: {
                Label("移动", systemImage: "folder.fill")
            }
            .tint(.blue)
        }
    }

    private func handleFolderDeleteTap(_ folder: BookmarkNode) {
        let counts = BookmarkSyncEngine.shared.descendantCounts(ofFolderId: folder.id)
        if counts.folders == 0 && counts.bookmarks == 0 {
            BookmarkSyncEngine.shared.deleteNode(id: folder.id)
            refreshList()
        } else {
            folderPendingDelete = folder
            showDeleteFolderConfirm = true
        }
    }

    private func reconcileFolderTrail() {
        var validTrail: [(id: String?, title: String)] = [(nil, "根目录")]
        for entry in folderTrail.dropFirst() {
            guard let fid = entry.id,
                  let live = BookmarkSyncEngine.shared.node(byId: fid),
                  live.kind == .folder else {
                break
            }
            validTrail.append((live.id, live.title))
        }
        folderTrail = validTrail
        currentFolderId = validTrail.last?.id ?? nil
    }

    private func scheduleSearchRefresh() {
        let expectedQuery = trimmedSearchQuery
        if expectedQuery.isEmpty {
            debouncers.searchDebouncer.cancel()
            searchResults = []
            return
        }
        debouncers.searchDebouncer.schedule(delay: 0.12) {
            guard self.trimmedSearchQuery == expectedQuery else { return }
            self.searchResults = BookmarkSyncEngine.shared.searchBookmarks(expectedQuery)
        }
    }

    private func refreshSearchResults() {
        if isSearchingBookmarks {
            searchResults = BookmarkSyncEngine.shared.searchBookmarks(trimmedSearchQuery)
        } else {
            searchResults = []
        }
    }

    private func refreshList() {
        debouncers.searchDebouncer.cancel()
        BookmarkSyncEngine.shared.retryPendingTokenOperationsIfNeeded()
        reconcileFolderTrail()
        items = BookmarkSyncEngine.shared.children(of: currentFolderId)
        refreshSearchResults()
        let hasPendingEdit = debouncers.settingsDebouncer.hasPending || debouncers.pendingSettingsSnapshot != nil
        syncSettings = JBBookmarkSyncSettingsGuard.mergeExternalRefresh(
            editing: syncSettings,
            latestEngine: BookmarkSyncEngine.shared.syncSettings,
            hasPendingLocalEdit: hasPendingEdit
        )
        isSyncing = BookmarkSyncEngine.shared.isSyncing
        updateKeychainNotice()
    }

    private func updateKeychainNotice() {
        let engine = BookmarkSyncEngine.shared
        if engine.tokenMigrationPending {
            let codeText = engine.lastKeychainErrorStatus.map { " (OSStatus \($0))" } ?? ""
            keychainNotice = "Keychain 迁移暂未完成\(codeText)，原配置已保留，将在下次同步或重进页面时自动重试。"
        } else if let status = engine.lastKeychainErrorStatus {
            keychainNotice = "Keychain 访问异常 (OSStatus \(status))，原配置已保留，可稍后重试同步或重新保存 Token。"
        } else {
            keychainNotice = ""
        }
    }

    private func enterFolder(_ folder: BookmarkNode) {
        currentFolderId = folder.id
        folderTrail.append((folder.id, folder.title))
        refreshList()
    }

    private func popFolder() {
        guard folderTrail.count > 1 else { return }
        folderTrail.removeLast()
        currentFolderId = folderTrail.last?.id ?? nil
        refreshList()
    }

    private func scheduleDebouncedSyncSettingsPersist() {
        if JBBookmarkSyncSettingsGuard.isSameEditableFields(syncSettings, BookmarkSyncEngine.shared.syncSettings) {
            debouncers.settingsDebouncer.cancel()
            debouncers.pendingSettingsSnapshot = nil
            return
        }
        debouncers.pendingSettingsSnapshot = syncSettings
        debouncers.settingsDebouncer.schedule(delay: 0.6) {
            self.flushPendingSyncSettingsPersist(force: false)
        }
    }

    private func persistDiscreteSyncSettingChange() {
        debouncers.pendingSettingsSnapshot = syncSettings
        flushPendingSyncSettingsPersist(force: true)
    }

    private func flushPendingSyncSettingsPersist(force: Bool) {
        let hadPending = debouncers.settingsDebouncer.hasPending || debouncers.pendingSettingsSnapshot != nil
        let snapshot = debouncers.pendingSettingsSnapshot ?? syncSettings
        debouncers.pendingSettingsSnapshot = nil
        debouncers.settingsDebouncer.cancel()
        guard force || hadPending else { return }
        if force || !JBBookmarkSyncSettingsGuard.isSameEditableFields(snapshot, BookmarkSyncEngine.shared.syncSettings) {
            BookmarkSyncEngine.shared.updateSyncSettings(snapshot)
            syncSettings.lastSyncSummary = BookmarkSyncEngine.shared.syncSettings.lastSyncSummary
            syncSettings.lastSyncAt = BookmarkSyncEngine.shared.syncSettings.lastSyncAt
        }
        updateKeychainNotice()
    }

    private func triggerManualSync() {
        debouncers.pendingSettingsSnapshot = syncSettings
        flushPendingSyncSettingsPersist(force: true)
        isSyncing = true
        BookmarkSyncEngine.shared.syncNow { result in
            self.isSyncing = false
            self.syncSettings = JBBookmarkSyncSettingsGuard.mergeExternalRefresh(
                editing: self.syncSettings,
                latestEngine: BookmarkSyncEngine.shared.syncSettings,
                hasPendingLocalEdit: self.debouncers.settingsDebouncer.hasPending || self.debouncers.pendingSettingsSnapshot != nil
            )
            self.refreshList()
            switch result {
            case .success(let msg):
                self.bannerMessage = msg
            case .failure(let err):
                self.bannerMessage = "同步失败：\(err.localizedDescription)"
            }
        }
    }

    private func runSafariImport() {
        guard !isImportingSafari else { return }
        isImportingSafari = true
        bannerMessage = "正在后台读取本机 Safari 书签库…"
        BookmarkSyncEngine.shared.importSystemSafariBookmarksAsync { result in
            isImportingSafari = false
            switch result {
            case .success(let cnt):
                bannerMessage = "成功从系统 Safari 导入 \(cnt) 条书签（已去重合并）"
                refreshList()
            case .failure(let err):
                bannerMessage = err.localizedDescription
            }
        }
    }
}

// MARK: - 3. Userscript (.user.js) Studio & Manager Sheet

struct UserscriptHubSheetView: View {
    var onScriptsMutated: () -> Void
    var onDismiss: () -> Void

    @State private var scripts: [UserscriptItem] = UserscriptManager.shared.scripts
    @State private var remoteURLInput: String = ""
    @State private var isFetching: Bool = false
    @State private var statusBanner: String = ""
    @State private var editingScript: UserscriptItem?

    private static let starterTemplate = #"""
// ==UserScript==
// @name         自定义脚本
// @version      1.0.0
// @description  在此编写油猴脚本，支持 GM_addStyle / GM_getValue / GM_setValue / GM_xmlhttpRequest / GM_registerMenuCommand
// @match        *://*/*
// @run-at       document-end
// ==/UserScript==

console.log('Hello from JetBrowser Userscript!');
"""#

    var body: some View {
        NavigationView {
            List {
                if !statusBanner.isEmpty {
                    Section {
                        Text(statusBanner)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.blue)
                    }
                }

                Section(
                    header: Text("通过链接安装或更新 (.user.js)"),
                    footer: Text("浏览网页时点击 GreasyFork / GitHub Raw 的 *.user.js 链接也会自动弹窗一键安装。")
                ) {
                    TextField("粘贴 https://.../*.user.js 链接", text: $remoteURLInput)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    HStack {
                        Button(action: installFromURL) {
                            Label(isFetching ? "正在拉取脚本…" : "下载并安装", systemImage: "arrow.down.doc.fill")
                        }
                        .disabled(isFetching || remoteURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        Button(action: {
                            editingScript = UserscriptItem(
                                id: "",
                                name: "新建脚本",
                                code: UserscriptHubSheetView.starterTemplate
                            )
                        }) {
                            Label("新建代码脚本", systemImage: "plus.square.on.square")
                        }
                        .buttonStyle(.borderless)
                    }
                }

                Section(header: Text("内置实用脚本（可随时开关）")) {
                    ForEach(scripts.filter { $0.isBuiltIn }) { item in
                        scriptRow(item)
                    }
                }

                Section(header: Text("已安装自定义脚本")) {
                    let customs = scripts.filter { !$0.isBuiltIn }
                    if customs.isEmpty {
                        Text("暂无自定义脚本，可从上方粘贴链接或新建脚本")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(customs) { item in
                            scriptRow(item)
                        }
                        .onDelete { offsets in
                            let currentCustoms = scripts.filter { !$0.isBuiltIn }
                            for idx in offsets {
                                UserscriptManager.shared.deleteScript(id: currentCustoms[idx].id)
                            }
                            reload()
                            onScriptsMutated()
                        }
                    }
                }
            }
            .navigationTitle("油猴脚本管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成", action: onDismiss)
                }
            }
            .sheet(item: $editingScript) { item in
                UserscriptCodeEditorSheet(item: item) { savedCode in
                    _ = UserscriptManager.shared.upsertScript(
                        fromCode: savedCode,
                        existingId: item.id.isEmpty ? nil : item.id,
                        sourceURL: item.sourceURL
                    )
                    editingScript = nil
                    reload()
                    onScriptsMutated()
                    statusBanner = "脚本已保存并重新编译注入规则"
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func scriptRow(_ item: UserscriptItem) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: { editingScript = item }) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(.primary)
                        Text("v\(item.version)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                        if item.allFrames {
                            Text("含子帧")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.14))
                                .foregroundColor(.accentColor)
                                .cornerRadius(4)
                        }
                    }
                    if !item.summary.isEmpty {
                        Text(item.summary)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    Text("\(item.runAt.rawValue) · \(item.matches.joined(separator: ", "))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle("", isOn: Binding(
                get: { item.isEnabled },
                set: { newVal in
                    UserscriptManager.shared.setScriptEnabled(id: item.id, enabled: newVal)
                    reload()
                    onScriptsMutated()
                }
            ))
            .labelsHidden()
        }
    }

    private func reload() {
        scripts = UserscriptManager.shared.scripts
    }

    private func installFromURL() {
        let trimmed = remoteURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            statusBanner = "脚本 URL 格式无效"
            return
        }
        isFetching = true
        UserscriptManager.shared.fetchRemoteUserscript(from: url) { res in
            isFetching = false
            switch res {
            case .success(let fetched):
                let saved = UserscriptManager.shared.upsertScript(
                    fromCode: fetched.code,
                    sourceURL: fetched.sourceURL
                )
                remoteURLInput = ""
                reload()
                onScriptsMutated()
                statusBanner = "已安装「\(saved.name)」v\(saved.version)"
            case .failure(let err):
                statusBanner = err.localizedDescription
            }
        }
    }
}

private struct UserscriptCodeEditorSheet: View {
    let item: UserscriptItem
    let onSave: (String) -> Void
    @State private var draftCode: String
    @Environment(\.presentationMode) private var presentationMode

    init(item: UserscriptItem, onSave: @escaping (String) -> Void) {
        self.item = item
        self.onSave = onSave
        _draftCode = State(initialValue: item.code)
    }

    var body: some View {
        NavigationView {
            TextEditor(text: $draftCode)
                .font(.system(size: 12.5, design: .monospaced))
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .padding(8)
                .navigationTitle(item.id.isEmpty ? "新建油猴脚本" : item.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("取消") {
                            presentationMode.wrappedValue.dismiss()
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("保存") {
                            onSave(draftCode)
                        }
                    }
                }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - 4. History & Native Downloads Sheet

struct DownloadedFileEntry: Identifiable {
    let id: String
    let name: String
    let url: URL
    let sizeBytes: Int64
    let modifiedAt: Date
}

struct HistoryAndDownloadsSheetView: View {
    var initialTab: Int = 0
    var onOpenHistoryURL: (String) -> Void
    var onPreviewHTMLFile: ((URL) -> Void)? = nil
    var onShareDownloadedFile: (URL) -> Void
    var onDismiss: () -> Void

    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var selectedSegment: Int
    @State private var searchQuery: String = ""
    @State private var historyItems: [HistoryEntry] = HistoryStore.shared.entries
    @State private var downloads: [DownloadedFileEntry] = []
    @State private var selectedHTMLFile: DownloadedFileEntry? = nil
    @State private var showHTMLActionSheet: Bool = false

    private static func isPreviewableHTML(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "html" || ext == "htm" || ext == "xhtml"
    }

    init(
        initialTab: Int = 0,
        onOpenHistoryURL: @escaping (String) -> Void,
        onPreviewHTMLFile: ((URL) -> Void)? = nil,
        onShareDownloadedFile: @escaping (URL) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.initialTab = initialTab
        self.onOpenHistoryURL = onOpenHistoryURL
        self.onPreviewHTMLFile = onPreviewHTMLFile
        self.onShareDownloadedFile = onShareDownloadedFile
        self.onDismiss = onDismiss
        _selectedSegment = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationView {
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    Picker("视图", selection: $selectedSegment) {
                        Text("浏览历史").tag(0)
                        Text("下载文件").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                    if selectedSegment == 0 {
                        historyListView
                    } else {
                        downloadsListView
                    }
                }

                if let toastMsg = downloadManager.completionToastMessage, !toastMsg.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text(toastMsg)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.96))
                    .cornerRadius(16)
                    .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 4)
                    .padding(.top, 54)
                    .padding(.horizontal, 16)
                    .transition(.opacity)
                }
            }
            .navigationTitle(selectedSegment == 0 ? "浏览历史" : "下载管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if selectedSegment == 0 && !historyItems.isEmpty {
                        Button("清空历史") {
                            HistoryStore.shared.clearAll()
                            historyItems = []
                        }
                        .foregroundColor(.red)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成", action: onDismiss)
                }
            }
            .onAppear {
                historyItems = HistoryStore.shared.entries
                reloadDownloads()
            }
            .onChange(of: downloadManager.downloadsListVersion) { _ in
                reloadDownloads()
            }
            .onDisappear {
                downloadManager.clearCompletionToast()
            }
        }
        .navigationViewStyle(.stack)
        .confirmationDialog(
            selectedHTMLFile?.name ?? "本地 HTML 文件",
            isPresented: $showHTMLActionSheet,
            titleVisibility: .visible,
            presenting: selectedHTMLFile
        ) { file in
            Button("在浏览器中预览") {
                onPreviewHTMLFile?(file.url)
            }
            Button("导出 / 分享文件") {
                onShareDownloadedFile(file.url)
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var filteredHistory: [HistoryEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return historyItems }
        return historyItems.filter {
            $0.title.lowercased().contains(q) || $0.urlString.lowercased().contains(q)
        }
    }

    private var historyListView: some View {
        List {
            Section {
                TextField("搜索历史标题或网址…", text: $searchQuery)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
            }
            Section {
                if filteredHistory.isEmpty {
                    Text("暂无浏览历史记录")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(filteredHistory) { item in
                        Button(action: { onOpenHistoryURL(item.urlString) }) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(item.urlString)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let current = filteredHistory
                        for idx in offsets {
                            HistoryStore.shared.deleteEntry(id: current[idx].id)
                        }
                        historyItems = HistoryStore.shared.entries
                    }
                }
            }
        }
    }

    private var downloadsListView: some View {
        List {
            if !downloadManager.activeDownloads.isEmpty {
                Section(header: Text("正在下载 (\(downloadManager.activeDownloads.count))")) {
                    ForEach(downloadManager.activeDownloads) { item in
                        activeDownloadRow(item)
                    }
                }

                Section(
                    header: Text("已下载文件"),
                    footer: Text("下载文件同时保存在「文件 App → 我的 iPhone → JetBrowser → Downloads」，支持点击 HTML 文件直接预览或调用系统分享。")
                ) {
                    completedDownloadsRows
                }
            } else {
                Section(
                    footer: Text("下载文件同时保存在「文件 App → 我的 iPhone → JetBrowser → Downloads」，支持点击 HTML 文件直接预览或调用系统分享。")
                ) {
                    completedDownloadsRows
                }
            }
        }
    }

    @ViewBuilder
    private var completedDownloadsRows: some View {
        if downloads.isEmpty {
            Text("暂无已下载文件")
                .foregroundColor(.secondary)
        } else {
            ForEach(downloads) { file in
                let isHTML = Self.isPreviewableHTML(file.url)
                Button(action: {
                    if isHTML, onPreviewHTMLFile != nil {
                        selectedHTMLFile = file
                        showHTMLActionSheet = true
                    } else {
                        onShareDownloadedFile(file.url)
                    }
                }) {
                    HStack {
                        Image(systemName: isHTML ? "doc.richtext" : "doc.fill").foregroundColor(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file))
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: isHTML ? "safari" : "square.and.arrow.up")
                            .foregroundColor(.blue)
                    }
                }
            }
            .onDelete { offsets in
                for idx in offsets {
                    try? FileManager.default.removeItem(at: downloads[idx].url)
                }
                reloadDownloads()
            }
        }
    }

    @ViewBuilder
    private func activeDownloadRow(_ item: ActiveDownloadItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.filename)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                if item.expectedBytes > 0 {
                    ProgressView(value: min(1.0, max(0.0, item.progress ?? 0.0)))
                        .progressViewStyle(.linear)
                } else {
                    HStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("正在接收数据…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 8) {
                    Text(formattedProgressBytes(item))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        Text(formattedDownloadSpeed(item.bytesPerSecond))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if item.expectedBytes > 0, let p = item.progress {
                            Text("\(Int((p * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.blue)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(minWidth: 34, alignment: .trailing)
                        }
                    }
                    .layoutPriority(1)
                }
            }

            Button(action: {
                downloadManager.cancelDownload(id: item.id)
            }) {
                Text("取消")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.red.opacity(0.12))
                    .cornerRadius(8)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func formattedProgressBytes(_ item: ActiveDownloadItem) -> String {
        let received = ByteCountFormatter.string(fromByteCount: max(0, item.receivedBytes), countStyle: .file)
        if item.expectedBytes > 0 {
            let total = ByteCountFormatter.string(fromByteCount: item.expectedBytes, countStyle: .file)
            return "\(received) / \(total)"
        }
        return received
    }

    private func formattedDownloadSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "--" }
        let rounded = Int64(bytesPerSecond.rounded())
        if rounded < 1000 {
            return "\(max(1, rounded)) B/s"
        }
        return "\(ByteCountFormatter.string(fromByteCount: rounded, countStyle: .file))/s"
    }

    private func reloadDownloads() {
        let dir = URL(fileURLWithPath: JBStoragePaths.downloadsDir)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            downloads = []
            return
        }
        let activePaths = Set(downloadManager.activeDownloads.map {
            $0.destinationURL.standardizedFileURL.path
        })
        var items: [DownloadedFileEntry] = []
        for u in urls {
            if activePaths.contains(u.standardizedFileURL.path) {
                continue
            }
            if u.pathExtension.lowercased() == "wkdownload" {
                continue
            }
            let vals = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            items.append(DownloadedFileEntry(
                id: u.lastPathComponent,
                name: u.lastPathComponent,
                url: u,
                sizeBytes: Int64(vals?.fileSize ?? 0),
                modifiedAt: vals?.contentModificationDate ?? Date.distantPast
            ))
        }
        downloads = items.sorted { $0.modifiedAt > $1.modifiedAt }
    }
}
