import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Share & Document Picker Bridges

struct ShareActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.permittedArrowDirections = []
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct DocumentImportPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPicked: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: (URL) -> Void
        init(onPicked: @escaping (URL) -> Void) { self.onPicked = onPicked }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPicked(u) }
        }
    }
}

// MARK: - Root Settings View

struct BrowserSettingsView: View {
    @ObservedObject var config: BrowserConfig
    @ObservedObject var runtime: JBRuntimeState
    @ObservedObject var bookmarks: BookmarkSyncEngine
    @ObservedObject var userscripts: UserscriptManager
    var onClose: () -> Void

    @State private var showingClearAllAlert = false

    private let hostPid: Int32 = getpid()

    var body: some View {
        NavigationView {
            List {
                layoutAndSearchSection
                bookmarksAndScriptsSection
                compatAndLockdownSection
                memoryAndJetsamSection
                diagnosticsSection
            }
            .listStyle(InsetGroupedListStyle())
            .navigationTitle("JetBrowser 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { onClose() }
                        .font(.body.weight(.semibold))
                }
            }
            .alert(isPresented: $showingClearAllAlert) {
                Alert(
                    title: Text("清理全部浏览数据与登录态？"),
                    message: Text("将清除默认空间及分身空间 1/2 的全部 Cookie、LocalStorage 与缓存，但不会删除书签与油猴脚本。"),
                    primaryButton: .destructive(Text("确认清理")) {
                        runtime.onClearAllWebsiteData?()
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear {
            runtime.onApplyProtectionNow?()
        }
    }

    private var layoutAndSearchSection: some View {
        Section(
            header: Text("界面布局与搜索"),
            footer: Text("默认使用单手底部灵动悬浮地址栏，横滑地址栏即可秒切相邻标签；也可随时切换为顶部经典地址栏。")
        ) {
            Picker("地址栏位置", selection: Binding(
                get: { config.addressBarPosition },
                set: { val in
                    config.addressBarPosition = val
                    config.save()
                    runtime.onAddressBarLayoutChanged?()
                }
            )) {
                ForEach(AddressBarPosition.allCases) { pos in
                    Text(pos.displayName).tag(pos)
                }
            }

            Picker("默认搜索引擎", selection: Binding(
                get: { config.searchEngine },
                set: { val in
                    config.searchEngine = val
                    config.save()
                }
            )) {
                ForEach(SearchEngineKind.allCases) { eng in
                    Text(eng.title).tag(eng)
                }
            }

            if config.searchEngine == .custom {
                TextField("搜索模板 URL（用 %s 代表关键词）", text: Binding(
                    get: { config.customSearchTemplate },
                    set: { val in
                        config.customSearchTemplate = val
                        config.save()
                    }
                ))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            }

            Picker("外观主题", selection: Binding(
                get: { JBAppearanceHelper.normalizeGlobal(config.appearanceMode) },
                set: { val in
                    config.appearanceMode = val
                    config.save()
                    runtime.onAppearanceChanged?()
                }
            )) {
                Text("跟随系统").tag(JBConstants.appearanceSystem)
                Text("强制浅色").tag(JBConstants.appearanceLight)
                Text("强制深色").tag(JBConstants.appearanceDark)
            }
        }
    }

    private var bookmarksAndScriptsSection: some View {
        Section(header: Text("书签云同步、油猴与历史下载")) {
            NavigationLink(destination: BookmarkManagerView(config: config, runtime: runtime, bookmarks: bookmarks, onOpenURL: { url in
                runtime.onOpenURLInNewTab?(url)
                onClose()
            })) {
                HStack {
                    Label("书签管理与 GitHub 云同步", systemImage: "bookmark.fill")
                    Spacer()
                    Text("\(bookmarks.nodes.filter { $0.type == .bookmark }.count) 条")
                        .foregroundColor(.secondary)
                }
            }

            NavigationLink(destination: UserscriptsManagerView(runtime: runtime, userscripts: userscripts)) {
                HStack {
                    Label("油猴脚本与 Loon 互补净化", systemImage: "terminal")
                    Spacer()
                    Text("\(userscripts.scripts.filter { $0.enabled }.count) 启用")
                        .foregroundColor(.secondary)
                }
            }

            Toggle("Loon 互补网页除癣（零内存折叠残留广告框）", isOn: Binding(
                get: { config.domPurifierEnabled },
                set: { val in
                    config.domPurifierEnabled = val
                    config.save()
                    runtime.onPurifierPolicyChanged?()
                }
            ))

            Toggle("默认拦截非手势恶意弹窗", isOn: Binding(
                get: { config.blockUnrequestedPopups },
                set: { val in
                    config.blockUnrequestedPopups = val
                    config.save()
                    runtime.onPurifierPolicyChanged?()
                }
            ))

            NavigationLink(destination: HistoryAndDownloadsView(config: config, onOpenURL: { url in
                runtime.onOpenURLInNewTab?(url)
                onClose()
            })) {
                HStack {
                    Label("浏览历史与文件下载", systemImage: "clock")
                    Spacer()
                    Text("\(config.history.count) 历史 · \(config.downloads.count) 下载")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var compatAndLockdownSection: some View {
        let globalLocked = config.effectiveGlobalLockdownEnabled(
            systemLockdownEnabled: runtime.systemLockdownEnabled,
            bypassIgnored: runtime.lockdownBypassDetected
        )
        return Section(
            header: Text("iOS 16.4 软内核升级与锁定模式豁免"),
            footer: Text("软内核升级以 0 额外内存注入 ES2023–ES2026 标准垫片并解锁 WebKit 现代开关。锁定模式支持实时联动 LockdownBypass 白名单热切换。")
        ) {
            Picker("默认 User-Agent 伪装", selection: Binding(
                get: { config.defaultUAMode },
                set: { val in
                    config.defaultUAMode = val
                    config.save()
                    runtime.onUAPolicyChanged?()
                }
            )) {
                ForEach(UserAgentMode.allCases) { ua in
                    Text(ua.displayName).tag(ua)
                }
            }

            NavigationLink(destination: NativeUAFallbackHostsView(config: config, runtime: runtime)) {
                HStack {
                    Text("回退原生 iOS 16.4 UA 域名")
                    Spacer()
                    Text(config.nativeUAFallbackHosts.isEmpty ? "无" : "\(config.nativeUAFallbackHosts.count) 个")
                        .foregroundColor(.secondary)
                }
            }

            Toggle("解锁 WebKit 隐藏现代特性（Subgrid / OffscreenCanvas）", isOn: Binding(
                get: { config.unlockWebKitFeatures },
                set: { val in
                    config.unlockWebKitFeatures = val
                    config.save()
                }
            ))

            if !runtime.unlockedWebKitFeatures.isEmpty {
                Text("已激活 WebKit 隐藏特性 \(runtime.unlockedWebKitFeatures.count) 项")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Picker("锁定模式全局策略", selection: Binding(
                get: { JBLockdownHelper.normalizeGlobal(config.lockdownPolicy) },
                set: { val in
                    config.lockdownPolicy = JBLockdownHelper.normalizeGlobal(val)
                    config.save()
                    runtime.onLockdownPolicyChanged?()
                }
            )) {
                Text("始终豁免（满血 JIT / Wasm / 字体）").tag(JBConstants.lockdownExempt)
                Text("自动联动 LockdownBypass 白名单").tag(JBConstants.lockdownAuto)
                Text("强制开启锁定模式").tag(JBConstants.lockdownEnforce)
            }

            HStack {
                Text("锁定模式状态")
                Spacer()
                Text(globalLocked ? "锁定防护中" : "已豁免满血运行")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(globalLocked ? .orange : .green)
            }

            NavigationLink(destination: TrustedCertsView(config: config, runtime: runtime)) {
                HStack {
                    Text("已信任的自签名证书")
                    Spacer()
                    Text(config.trustedCerts.isEmpty ? "无" : "\(config.trustedCerts.count) 个")
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var memoryAndJetsamSection: some View {
        let hostMem = runtime.liveStatuses[hostPid]?.footprintMB ?? 0
        let totalWebMem = runtime.webPIDsByTabId.values.reduce(0) { acc, pid in
            acc + max(0, runtime.liveStatuses[pid]?.footprintMB ?? 0)
        }
        return Section(
            header: Text("4GB 内存护航与自动脱水休眠"),
            footer: Text("不使用后台静音音频保活，退后台零耗电；仅短时拉起 jetbrowserctl --bg-guard 防止切去微信再切回时白屏重载。")
        ) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("主进程 \(hostMem) MB · 网页 \(totalWebMem) MB")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    Text(runtime.helperBannerText.isEmpty ? "待机 0% CPU · 休眠标签完整保留 yRatio 位置" : runtime.helperBannerText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    runtime.onTrimMemoryNow?()
                } label: {
                    Text(runtime.isTrimmingMemory ? "瘦身中" : "无损瘦身")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.blue.opacity(0.14))
                        .foregroundColor(.blue)
                        .clipShape(Capsule())
                }
                .disabled(runtime.isTrimmingMemory)
                .buttonStyle(PlainButtonStyle())
            }

            Picker("闲置标签自动休眠（清零内存）", selection: Binding(
                get: { config.idleHibernateMinutes },
                set: { val in
                    config.idleHibernateMinutes = val
                    config.save()
                    runtime.onMemoryPolicyChanged?()
                }
            )) {
                Text("关闭").tag(0)
                Text("10 分钟").tag(10)
                Text("20 分钟").tag(20)
                Text("30 分钟（推荐）").tag(30)
                Text("60 分钟").tag(60)
            }

            Picker("闲置后台标签离屏省显存", selection: Binding(
                get: { config.idleDetachSeconds },
                set: { val in
                    config.idleDetachSeconds = val
                    config.save()
                    runtime.onMemoryPolicyChanged?()
                }
            )) {
                Text("关闭").tag(0)
                Text("30 秒").tag(30)
                Text("45 秒（推荐）").tag(45)
                Text("90 秒").tag(90)
                Text("180 秒").tag(180)
            }

            Picker("后台保护档位 / 单页上限", selection: Binding(
                get: { config.maxMemoryMB },
                set: { val in
                    config.maxMemoryMB = val
                    config.save()
                    runtime.onApplyProtectionNow?()
                }
            )) {
                Text("300 MB（激进省内存）").tag(300)
                Text("450 MB（4GB 设备推荐）").tag(450)
                Text("600 MB").tag(600)
                Text("800 MB").tag(800)
            }

            Toggle("超水位 / 内存告警自动脱水与休眠自救", isOn: Binding(
                get: { config.autoMemoryTrimEnabled },
                set: { val in
                    config.autoMemoryTrimEnabled = val
                    config.autoHibernateOnCriticalMemory = val
                    config.save()
                    runtime.onMemoryPolicyChanged?()
                }
            ))
        }
    }

    private var diagnosticsSection: some View {
        Section(
            header: Text("诊断、默认浏览器与数据"),
            footer: Text("JetBrowser v\(JBBridgeVersion()) (\(JBBridgeGitCommit())) · com.lili.jetbrowser · 安装后可在 iOS「设置 → JetBrowser → 默认浏览器 App」设为默认。")
        ) {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            } label: {
                Label("前往 iOS 设置设为系统默认浏览器", systemImage: "safari.fill")
            }

            NavigationLink(destination: DiagnosticLogView(config: config, runtime: runtime)) {
                HStack {
                    Label("运行与诊断日志", systemImage: "doc.text.magnifyingglass")
                    Spacer()
                    Text(config.debugLoggingEnabled ? "记录中" : "已关闭")
                        .foregroundColor(config.debugLoggingEnabled ? .green : .secondary)
                }
            }

            Button {
                showingClearAllAlert = true
            } label: {
                Text("清理全部网页缓存与登录态")
                    .foregroundColor(.red)
            }
        }
    }
}

// MARK: - Standalone Sheet Wrappers

struct BookmarkManagerSheet: View {
    @ObservedObject var config: BrowserConfig
    @ObservedObject var runtime: JBRuntimeState
    @ObservedObject var bookmarks: BookmarkSyncEngine
    var onOpenURL: (String) -> Void
    var onClose: () -> Void

    var body: some View {
        NavigationView {
            BookmarkManagerView(config: config, runtime: runtime, bookmarks: bookmarks, onOpenURL: { u in
                onOpenURL(u)
                onClose()
            })
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { onClose() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

struct UserscriptsSheet: View {
    @ObservedObject var runtime: JBRuntimeState
    @ObservedObject var userscripts: UserscriptManager
    var onClose: () -> Void

    var body: some View {
        NavigationView {
            UserscriptsManagerView(runtime: runtime, userscripts: userscripts)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("完成") { onClose() }
                    }
                }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

struct HistoryDownloadsSheet: View {
    @ObservedObject var config: BrowserConfig
    var onOpenURL: (String) -> Void
    var onClose: () -> Void

    var body: some View {
        NavigationView {
            HistoryAndDownloadsView(config: config, onOpenURL: { u in
                onOpenURL(u)
                onClose()
            })
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { onClose() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - Bookmark Manager & GitHub Sync (Gist / Repo XBEL & HTML / Safari Migration)

struct BookmarkManagerView: View {
    @ObservedObject var config: BrowserConfig
    @ObservedObject var runtime: JBRuntimeState
    @ObservedObject var bookmarks: BookmarkSyncEngine
    var parentFolderId: String = ""
    var folderTitle: String = "书签与云同步"
    var onOpenURL: (String) -> Void

    @State private var patToken: String = JBKeychain.loadToken()
    @State private var syncAlertMessage: String?
    @State private var showingNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var showingImportPicker = false
    @State private var shareFileURL: URL?

    private var children: [BookmarkNode] {
        bookmarks.children(of: parentFolderId)
    }

    var body: some View {
        List {
            if parentFolderId.isEmpty {
                cloudSyncSection
                migrationSection
            }

            Section(
                header: Text(parentFolderId.isEmpty ? "根目录书签 (\(children.count))" : "目录内容 (\(children.count))"),
                footer: Text("点击星标可固定到起始页宫格；左滑可删除，增删改 5 秒后防抖自动云推送。")
            ) {
                if children.isEmpty {
                    Text("此目录暂无书签")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(children) { node in
                        if node.type == .folder {
                            NavigationLink(destination: BookmarkManagerView(
                                config: config,
                                runtime: runtime,
                                bookmarks: bookmarks,
                                parentFolderId: node.id,
                                folderTitle: node.title,
                                onOpenURL: onOpenURL
                            )) {
                                Label(node.title, systemImage: "folder.fill")
                                    .foregroundColor(.primary)
                            }
                        } else {
                            HStack(spacing: 10) {
                                Button {
                                    onOpenURL(node.urlString)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(node.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text(node.urlString)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(PlainButtonStyle())

                                Spacer()

                                Button {
                                    bookmarks.toggleFavorite(id: node.id, config: config)
                                } label: {
                                    Image(systemName: node.isFavorite ? "star.fill" : "star")
                                        .foregroundColor(node.isFavorite ? .orange : .secondary)
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                    }
                    .onDelete { offsets in
                        let current = children
                        for idx in offsets where idx < current.count {
                            bookmarks.deleteNode(id: current[idx].id, config: config)
                        }
                    }
                }
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle(folderTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    newFolderName = ""
                    showingNewFolderSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }
        }
        .sheet(isPresented: $showingNewFolderSheet) {
            NavigationView {
                Form {
                    TextField("文件夹名称", text: $newFolderName)
                }
                .navigationTitle("新建书签文件夹")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("取消") { showingNewFolderSheet = false }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("创建") {
                            _ = bookmarks.addFolder(title: newFolderName, parentId: parentFolderId, config: config)
                            showingNewFolderSheet = false
                        }
                        .font(.body.weight(.semibold))
                    }
                }
            }
            .navigationViewStyle(StackNavigationViewStyle())
        }
        .sheet(isPresented: $showingImportPicker) {
            DocumentImportPicker(types: [.html, .json, .xml, .data]) { url in
                let res = bookmarks.importFile(at: url, config: config)
                syncAlertMessage = res.1
            }
        }
        .sheet(isPresented: Binding(get: { shareFileURL != nil }, set: { if !$0 { shareFileURL = nil } })) {
            if let u = shareFileURL {
                ShareActivitySheet(items: [u])
            }
        }
        .alert(isPresented: Binding(get: { syncAlertMessage != nil }, set: { if !$0 { syncAlertMessage = nil } })) {
            Alert(title: Text("书签与同步"), message: Text(syncAlertMessage ?? ""), dismissButton: .default(Text("好")))
        }
    }

    private var cloudSyncSection: some View {
        Section(
            header: Text("GitHub 双向书签云同步（兼容 Floccus）"),
            footer: Text("Token 加密存于系统钥匙串。Gist 模式未填 ID 时首次同步会自动创建私有 Secret Gist；仓库模式支持读写 Floccus 的 .xbel / .html 文件。")
        ) {
            Toggle("启用 GitHub 云同步", isOn: Binding(
                get: { config.bookmarkSync.enabled },
                set: { val in
                    config.bookmarkSync.enabled = val
                    config.save()
                }
            ))

            SecureField("GitHub PAT Token（需 gist 或 repo 权限）", text: $patToken)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

            Button("保存 Token 到钥匙串") {
                JBKeychain.saveToken(patToken)
                syncAlertMessage = patToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "已从钥匙串清除 GitHub Token。"
                    : "GitHub Token 已加密保存到系统钥匙串。"
            }

            Picker("同步模式", selection: Binding(
                get: { config.bookmarkSync.mode },
                set: { val in
                    config.bookmarkSync.mode = val
                    config.save()
                }
            )) {
                ForEach(BookmarkSyncMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }

            if config.bookmarkSync.mode == .gist {
                TextField("Gist ID（留空则首次同步自动创建私有 Gist）", text: Binding(
                    get: { config.bookmarkSync.gistId },
                    set: { val in
                        config.bookmarkSync.gistId = val
                        config.save()
                    }
                ))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            } else {
                TextField("仓库 Owner（如 csjoyxy）", text: Binding(
                    get: { config.bookmarkSync.repoOwner },
                    set: { val in
                        config.bookmarkSync.repoOwner = val
                        config.save()
                    }
                ))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

                TextField("仓库名 Repo（如 my-bookmarks）", text: Binding(
                    get: { config.bookmarkSync.repoName },
                    set: { val in
                        config.bookmarkSync.repoName = val
                        config.save()
                    }
                ))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

                TextField("分支（默认 main）", text: Binding(
                    get: { config.bookmarkSync.repoBranch },
                    set: { val in
                        config.bookmarkSync.repoBranch = val
                        config.save()
                    }
                ))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

                TextField("文件路径（如 bookmarks.xbel）", text: Binding(
                    get: { config.bookmarkSync.repoFilePath },
                    set: { val in
                        config.bookmarkSync.repoFilePath = val
                        config.save()
                    }
                ))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

                Picker("文件格式", selection: Binding(
                    get: { config.bookmarkSync.repoFormat },
                    set: { val in
                        config.bookmarkSync.repoFormat = val
                        config.save()
                    }
                )) {
                    ForEach(RepoBookmarkFormat.allCases) { fmt in
                        Text(fmt.title).tag(fmt)
                    }
                }
            }

            Toggle("启动静默拉取 & 修改 5 秒自动推送", isOn: Binding(
                get: { config.bookmarkSync.autoSyncEnabled },
                set: { val in
                    config.bookmarkSync.autoSyncEnabled = val
                    config.save()
                }
            ))

            Button {
                JBKeychain.saveToken(patToken)
                bookmarks.syncNow(config: config, silent: false) { _, msg in
                    syncAlertMessage = msg
                }
            } label: {
                HStack {
                    Label(bookmarks.isSyncing ? "同步中…" : "立即双向同步", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    Text(config.bookmarkSync.lastSyncMessage.isEmpty ? bookmarks.statusText : config.bookmarkSync.lastSyncMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .disabled(bookmarks.isSyncing)
        }
    }

    private var migrationSection: some View {
        Section(header: Text("本机 Safari 迁移与导入导出")) {
            Button {
                let res = bookmarks.importFromSystemSafariDatabase(config: config)
                syncAlertMessage = res.message
            } label: {
                Label("一键只读导入本机 Safari 书签库", systemImage: "safari.fill")
            }

            Button {
                showingImportPicker = true
            } label: {
                Label("导入本地 .html / .xbel / .json 文件", systemImage: "square.and.arrow.down")
            }

            Button {
                shareFileURL = bookmarks.exportToTemporaryFile(format: "html")
            } label: {
                Label("导出 Netscape 书签 (.html)", systemImage: "square.and.arrow.up")
            }

            Button {
                shareFileURL = bookmarks.exportToTemporaryFile(format: "xbel")
            } label: {
                Label("导出 Floccus 书签 (.xbel)", systemImage: "square.and.arrow.up")
            }
        }
    }
}

// MARK: - Userscript Manager & Code Editor

struct UserscriptsManagerView: View {
    @ObservedObject var runtime: JBRuntimeState
    @ObservedObject var userscripts: UserscriptManager

    @State private var installURLInput: String = ""
    @State private var statusAlert: String?
    @State private var editingScript: UserscriptItem?
    @State private var showingNewScriptEditor = false

    var body: some View {
        List {
            Section(
                header: Text("从 URL 安装或更新 (.user.js)"),
                footer: Text("也可在浏览 GreasyFork / GitHub Raw 时直接点击 *.user.js 链接自动弹窗一键安装。")
            ) {
                HStack {
                    TextField("粘贴 .user.js 脚本直链 URL", text: $installURLInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    Button("安装") {
                        let u = installURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !u.isEmpty else { return }
                        userscripts.installFromURL(u) { res in
                            switch res {
                            case .success(let item):
                                installURLInput = ""
                                runtime.onUserscriptsChanged?()
                                statusAlert = "已安装脚本「\(item.name)」(v\(item.version))"
                            case .failure(let err):
                                statusAlert = "安装失败：\(err.localizedDescription)"
                            }
                        }
                    }
                    .disabled(installURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section(header: Text("已安装脚本 (\(userscripts.scripts.count))")) {
                ForEach(userscripts.scripts) { item in
                    HStack(spacing: 10) {
                        Button {
                            editingScript = item
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                    Text("v\(item.version)")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Text(item.description.isEmpty ? (item.matches.first ?? "*://*/*") : item.description)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                                Text("时机: \(item.runAt.displayName)")
                                    .font(.caption2)
                                    .foregroundColor(.blue)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { item.enabled },
                            set: { _ in
                                userscripts.toggleEnabled(id: item.id)
                                runtime.onUserscriptsChanged?()
                            }
                        ))
                        .labelsHidden()
                    }
                }
                .onDelete { offsets in
                    for idx in offsets where idx < userscripts.scripts.count {
                        userscripts.deleteScript(id: userscripts.scripts[idx].id)
                    }
                    runtime.onUserscriptsChanged?()
                }
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("油猴脚本管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showingNewScriptEditor = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(item: $editingScript) { item in
            UserscriptEditorSheet(existing: item, userscripts: userscripts) {
                runtime.onUserscriptsChanged?()
            }
        }
        .sheet(isPresented: $showingNewScriptEditor) {
            UserscriptEditorSheet(existing: nil, userscripts: userscripts) {
                runtime.onUserscriptsChanged?()
            }
        }
        .alert(isPresented: Binding(get: { statusAlert != nil }, set: { if !$0 { statusAlert = nil } })) {
            Alert(title: Text("油猴脚本"), message: Text(statusAlert ?? ""), dismissButton: .default(Text("好")))
        }
    }
}

struct UserscriptEditorSheet: View {
    let existing: UserscriptItem?
    @ObservedObject var userscripts: UserscriptManager
    var onSaved: () -> Void
    @Environment(\.presentationMode) private var presentationMode

    @State private var codeText: String = ""
    @State private var updateMessage: String?

    private static let defaultTemplate = """
// ==UserScript==
// @name         我的自定义脚本
// @namespace    jetbrowser.custom
// @version      1.0.0
// @description  自定义网页增强脚本
// @match        *://*/*
// @run-at       document-end
// @grant        GM_addStyle
// ==/UserScript==

(function() {
  'use strict';
  // 在此处编写代码
})();
"""

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if let ex = existing, !ex.updateURL.isEmpty {
                    HStack {
                        Text("来源: \(ex.updateURL)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("检查更新") {
                            userscripts.installFromURL(ex.updateURL) { res in
                                switch res {
                                case .success(let updated):
                                    codeText = updated.code
                                    onSaved()
                                    updateMessage = "已更新至 v\(updated.version)"
                                case .failure(let err):
                                    updateMessage = "更新失败: \(err.localizedDescription)"
                                }
                            }
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(UIColor.secondarySystemBackground))
                }

                TextEditor(text: $codeText)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .padding(8)
            }
            .navigationTitle(existing?.name ?? "新建油猴脚本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        _ = userscripts.upsertScript(code: codeText, existingId: existing?.id)
                        onSaved()
                        presentationMode.wrappedValue.dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
            .onAppear {
                codeText = existing?.code ?? UserscriptEditorSheet.defaultTemplate
            }
            .alert(isPresented: Binding(get: { updateMessage != nil }, set: { if !$0 { updateMessage = nil } })) {
                Alert(title: Text("提示"), message: Text(updateMessage ?? ""), dismissButton: .default(Text("好")))
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

// MARK: - History & Downloads View

struct HistoryAndDownloadsView: View {
    @ObservedObject var config: BrowserConfig
    var onOpenURL: (String) -> Void

    @State private var tabIndex: Int = 0
    @State private var shareFileURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tabIndex) {
                Text("浏览历史 (\(config.history.count))").tag(0)
                Text("文件下载 (\(config.downloads.count))").tag(1)
            }
            .pickerStyle(SegmentedPickerStyle())
            .padding(12)

            if tabIndex == 0 {
                List {
                    if config.history.isEmpty {
                        Text("暂无浏览历史（无痕空间不会记录历史）")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(config.history) { entry in
                            Button {
                                onOpenURL(entry.urlString)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text(entry.urlString)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .onDelete { offsets in
                            config.history.remove(atOffsets: offsets)
                            config.saveHistory()
                        }
                    }
                }
                .listStyle(InsetGroupedListStyle())
            } else {
                List {
                    if config.downloads.isEmpty {
                        Text("暂无下载文件")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(config.downloads) { dl in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(dl.filename)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(formatBytes(dl.byteCount)) · \(dl.status)")
                                        .font(.caption)
                                        .foregroundColor(dl.status == "已完成" ? .green : .secondary)
                                }
                                Spacer()
                                if FileManager.default.fileExists(atPath: dl.localPath) {
                                    Button("导出") {
                                        shareFileURL = URL(fileURLWithPath: dl.localPath)
                                    }
                                    .font(.caption.weight(.bold))
                                }
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets where idx < config.downloads.count {
                                try? FileManager.default.removeItem(atPath: config.downloads[idx].localPath)
                            }
                            config.downloads.remove(atOffsets: offsets)
                            config.saveDownloads()
                        }
                    }
                }
                .listStyle(InsetGroupedListStyle())
            }
        }
        .navigationTitle(tabIndex == 0 ? "浏览历史" : "下载管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if tabIndex == 0 && !config.history.isEmpty {
                    Button("清空") { config.clearHistory() }
                        .foregroundColor(.red)
                }
            }
        }
        .sheet(isPresented: Binding(get: { shareFileURL != nil }, set: { if !$0 { shareFileURL = nil } })) {
            if let u = shareFileURL {
                ShareActivitySheet(items: [u])
            }
        }
    }

    private func formatBytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, n), countStyle: .file)
    }
}

// MARK: - Native UA Fallback Hosts & Trusted Certs & Diagnostic Logs

struct NativeUAFallbackHostsView: View {
    @ObservedObject var config: BrowserConfig
    @ObservedObject var runtime: JBRuntimeState
    @State private var hostInput: String = ""

    var body: some View {
        List {
            Section(header: Text("添加需要回退原生 iOS 16.4 UA 的域名")) {
                HStack {
                    TextField("例如 example.com", text: $hostInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    Button("添加") {
                        let clean = hostInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        guard !clean.isEmpty, !config.nativeUAFallbackHosts.contains(clean) else { return }
                        config.nativeUAFallbackHosts.append(clean)
                        config.save()
                        hostInput = ""
                        runtime.onUAPolicyChanged?()
                    }
                }
            }

            Section(header: Text("已配置域名 (\(config.nativeUAFallbackHosts.count))")) {
                if config.nativeUAFallbackHosts.isEmpty {
                    Text("暂无例外域名，全部站点默认使用现代 Safari 18.4 UA。")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(config.nativeUAFallbackHosts, id: \.self) { host in
                        Text(host)
                    }
                    .onDelete { offsets in
                        config.nativeUAFallbackHosts.remove(atOffsets: offsets)
                        config.save()
                        runtime.onUAPolicyChanged?()
                    }
                }
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("原生 UA 回退域名")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TrustedCertsView: View {
    @ObservedObject var config: BrowserConfig
    @ObservedObject var runtime: JBRuntimeState

    private var sortedHosts: [String] { config.trustedCerts.keys.sorted() }

    var body: some View {
        List {
            if sortedHosts.isEmpty {
                Text("暂无已信任的自签名证书。")
                    .foregroundColor(.secondary)
            } else {
                ForEach(sortedHosts, id: \.self) { host in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(host).font(.body.weight(.medium))
                        Text("SHA-256: \(JBURLHelper.shortFingerprint(config.trustedCerts[host] ?? ""))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
                .onDelete { offsets in
                    let hosts = sortedHosts
                    for i in offsets where i < hosts.count {
                        config.trustedCerts.removeValue(forKey: hosts[i])
                    }
                    config.save()
                    runtime.onUpdateTrustedCerts?()
                }
            }
        }
        .listStyle(InsetGroupedListStyle())
        .navigationTitle("已信任自签名证书")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DiagnosticLogView: View {
    @ObservedObject var config: BrowserConfig
    @ObservedObject var runtime: JBRuntimeState

    @State private var rawLogText: String = ""
    @State private var copiedFeedback: Bool = false
    @State private var shareURL: URL?

    private var lines: [String] {
        rawLogText.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }

    private var headerText: String {
        runtime.buildDiagnosticHeader?() ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Toggle("记录运行与调试日志", isOn: Binding(
                    get: { config.debugLoggingEnabled },
                    set: { val in
                        config.debugLoggingEnabled = val
                        config.save()
                        JBLogger.shared.setEnabled(val)
                    }
                ))

                HStack(spacing: 10) {
                    Button {
                        let full = headerText + "\n\n" + rawLogText
                        UIPasteboard.general.string = full
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedFeedback = false }
                    } label: {
                        Label(copiedFeedback ? "已复制" : "复制诊断报告", systemImage: copiedFeedback ? "checkmark.circle.fill" : "doc.on.doc")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.blue.opacity(0.14))
                            .foregroundColor(.blue)
                            .cornerRadius(8)
                    }

                    Button {
                        let full = headerText + "\n\n" + rawLogText
                        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jetbrowser-diag.log")
                        try? full.data(using: .utf8)?.write(to: tmp, options: [.atomic])
                        shareURL = tmp
                    } label: {
                        Label("导出", systemImage: "square.and.arrow.up")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color(UIColor.tertiarySystemFill))
                            .cornerRadius(8)
                    }

                    Button {
                        runtime.onRefreshLiveStatus?()
                        JBLogger.shared.readCombinedLogs { txt in rawLogText = txt }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .padding(8)
                            .background(Color(UIColor.tertiarySystemFill))
                            .cornerRadius(8)
                    }

                    Button {
                        JBLogger.shared.clearLogs {
                            JBLogger.shared.readCombinedLogs { txt in rawLogText = txt }
                        }
                    } label: {
                        Image(systemName: "trash")
                            .padding(8)
                            .background(Color.red.opacity(0.12))
                            .foregroundColor(.red)
                            .cornerRadius(8)
                    }
                }
            }
            .padding(12)
            .background(Color(UIColor.secondarySystemGroupedBackground))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if !headerText.isEmpty {
                        Text(headerText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(UIColor.secondarySystemBackground))
                            .cornerRadius(8)
                    }
                    if lines.isEmpty {
                        Text("暂无匹配日志")
                            .foregroundColor(.secondary)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
            }
        }
        .navigationTitle("运行与诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            runtime.onRefreshLiveStatus?()
            JBLogger.shared.readCombinedLogs { txt in rawLogText = txt }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let u = shareURL { ShareActivitySheet(items: [u]) }
        }
    }
}
