import UIKit

// JB_STARTPAGE_GATE_CORE_START
struct JBStartPageBookmarkRenderGate {
    enum RevealAction: Equatable {
        case deferInitialLoad
        case reloadNow
        case skipUnchanged
    }

    private(set) var hasLoadedOnce: Bool = false
    private(set) var pendingDeferredLoad: Bool = false
    private(set) var needsReload: Bool = true
    private(set) var lastBookmarkVersion: UInt64 = 0
    private(set) var lastSyncStatusVersion: UInt64 = 0

    mutating func onDataNotification(isVisible: Bool) -> Bool {
        needsReload = true
        return isVisible
    }

    mutating func onReveal(
        deferInitialLoad: Bool,
        bookmarkVersion: UInt64?,
        syncStatusVersion: UInt64?
    ) -> RevealAction {
        if !hasLoadedOnce && deferInitialLoad {
            needsReload = true
            if pendingDeferredLoad {
                return .skipUnchanged
            }
            pendingDeferredLoad = true
            return .deferInitialLoad
        }
        if let bv = bookmarkVersion, let sv = syncStatusVersion,
           hasLoadedOnce, !needsReload,
           lastBookmarkVersion == bv, lastSyncStatusVersion == sv {
            return .skipUnchanged
        }
        return .reloadNow
    }

    mutating func onDeferredLoadFired(isVisible: Bool) -> Bool {
        pendingDeferredLoad = false
        guard isVisible else {
            needsReload = true
            return false
        }
        return true
    }

    mutating func shouldExecuteReload(bookmarkVersion: UInt64, syncStatusVersion: UInt64) -> Bool {
        if hasLoadedOnce, !needsReload,
           lastBookmarkVersion == bookmarkVersion,
           lastSyncStatusVersion == syncStatusVersion {
            return false
        }
        return true
    }

    mutating func markRendered(bookmarkVersion: UInt64, syncStatusVersion: UInt64) {
        hasLoadedOnce = true
        pendingDeferredLoad = false
        needsReload = false
        lastBookmarkVersion = bookmarkVersion
        lastSyncStatusVersion = syncStatusVersion
    }
}
// JB_STARTPAGE_GATE_CORE_END

final class StartPageView: UIView {
    var onOpenURLString: ((String) -> Void)?
    var onTapSearchBar: (() -> Void)?
    var onTapPasteAndGo: (() -> Void)?
    var onTapManageBookmarks: (() -> Void)?
    var onTapImportSafari: (() -> Void)?
    var onTapSyncGitHub: (() -> Void)?
    var onTapOpenSettings: (() -> Void)?
    var onTapSetDefaultBrowser: (() -> Void)?
    var onTapClearIncognito: (() -> Void)?
    var onLongPressBookmark: ((BookmarkNode, UIView) -> Void)?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Header Hero & Top Bar
    private let spaceChip = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let brandTitleLabel = UILabel()
    private let brandSubLabel = UILabel()
    private let searchTriggerButton = UIButton(type: .system)
    private let pasteGoButton = UIButton(type: .system)
    private let defaultBrowserCard = UIView()
    private let incognitoNoticeCard = UIView()

    // Favorites Grid
    private let favGridStack = UIStackView()

    // Recent Bookmarks & Sync Card
    private let recentListStack = UIStackView()
    private let syncStatusLabel = UILabel()

    private var currentSpace: SpaceProfile = SpaceProfile.standardDefault()
    private var bookmarkRenderGate = JBStartPageBookmarkRenderGate()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .systemGroupedBackground
        buildHierarchy()
        refreshDefaultBrowserBanner()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDataChanged),
            name: .jbBookmarksDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDataChanged),
            name: .jbBookmarkSyncStatusDidChange,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var mainScrollView: UIScrollView { scrollView }

    private func buildHierarchy() {
        let orbA = UIView()
        orbA.translatesAutoresizingMaskIntoConstraints = false
        orbA.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.08)
        orbA.layer.cornerRadius = 105
        orbA.isUserInteractionEnabled = false
        addSubview(orbA)

        let orbB = UIView()
        orbB.translatesAutoresizingMaskIntoConstraints = false
        orbB.backgroundColor = UIColor.systemIndigo.withAlphaComponent(0.07)
        orbB.layer.cornerRadius = 115
        orbB.isUserInteractionEnabled = false
        addSubview(orbB)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .onDrag
        addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 16
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            orbA.widthAnchor.constraint(equalToConstant: 210),
            orbA.heightAnchor.constraint(equalToConstant: 210),
            orbA.centerXAnchor.constraint(equalTo: centerXAnchor, constant: -85),
            orbA.topAnchor.constraint(equalTo: topAnchor, constant: -30),

            orbB.widthAnchor.constraint(equalToConstant: 230),
            orbB.heightAnchor.constraint(equalToConstant: 230),
            orbB.centerXAnchor.constraint(equalTo: centerXAnchor, constant: 90),
            orbB.topAnchor.constraint(equalTo: topAnchor, constant: 130),

            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32)
        ])

        // 0. Top Action Row: Space Chip (left) + Prominent In-App Settings Button (right)
        let topBarRow = UIStackView()
        topBarRow.axis = .horizontal
        topBarRow.alignment = .center

        var chipCfg = UIButton.Configuration.tinted()
        chipCfg.cornerStyle = .capsule
        chipCfg.buttonSize = .mini
        chipCfg.imagePadding = 5
        spaceChip.configuration = chipCfg
        spaceChip.isUserInteractionEnabled = false

        var setCfg = UIButton.Configuration.tinted()
        setCfg.title = "设置"
        setCfg.image = UIImage(systemName: "gearshape.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        setCfg.imagePadding = 5
        setCfg.cornerStyle = .capsule
        setCfg.buttonSize = .small
        settingsButton.configuration = setCfg
        settingsButton.addTarget(self, action: #selector(openSettingsTapped), for: .touchUpInside)

        topBarRow.addArrangedSubview(spaceChip)
        topBarRow.addArrangedSubview(UIView())
        topBarRow.addArrangedSubview(settingsButton)
        contentStack.addArrangedSubview(topBarRow)

        // 1. Hero Header
        let heroWrap = UIStackView()
        heroWrap.axis = .vertical
        heroWrap.alignment = .center
        heroWrap.spacing = 6

        brandTitleLabel.text = "JetBrowser"
        brandTitleLabel.font = .systemFont(ofSize: 27, weight: .heavy)
        brandTitleLabel.textColor = .label
        heroWrap.addArrangedSubview(brandTitleLabel)

        brandSubLabel.text = "0 MB 网页进程 · ES2026 软内核 · 巨魔默认浏览器"
        brandSubLabel.font = .systemFont(ofSize: 12, weight: .medium)
        brandSubLabel.textColor = .secondaryLabel
        heroWrap.addArrangedSubview(brandSubLabel)

        contentStack.addArrangedSubview(heroWrap)

        // 2. Search Trigger Pill + Optional Clipboard Go
        var searchCfg = UIButton.Configuration.plain()
        searchCfg.title = "搜索或输入网址"
        searchCfg.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        searchCfg.imagePadding = 8
        searchCfg.baseForegroundColor = .secondaryLabel
        searchCfg.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 16, bottom: 13, trailing: 16)
        searchTriggerButton.configuration = searchCfg
        searchTriggerButton.contentHorizontalAlignment = .leading
        searchTriggerButton.backgroundColor = .secondarySystemGroupedBackground
        searchTriggerButton.layer.cornerRadius = 17
        searchTriggerButton.layer.cornerCurve = .continuous
        searchTriggerButton.layer.borderWidth = 1.0 / UIScreen.main.scale
        searchTriggerButton.layer.borderColor = JBGlassPalette.specularBorderColor(isDark: traitCollection.userInterfaceStyle == .dark)
        searchTriggerButton.addTarget(self, action: #selector(searchBarTapped), for: .touchUpInside)
        contentStack.addArrangedSubview(searchTriggerButton)

        var pasteCfg = UIButton.Configuration.tinted()
        pasteCfg.title = "粘贴剪贴板链接并直达"
        pasteCfg.image = UIImage(systemName: "doc.on.clipboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        pasteCfg.imagePadding = 6
        pasteCfg.cornerStyle = .capsule
        pasteCfg.buttonSize = .small
        pasteGoButton.configuration = pasteCfg
        pasteGoButton.addTarget(self, action: #selector(pasteGoTapped), for: .touchUpInside)
        pasteGoButton.isHidden = true
        contentStack.addArrangedSubview(pasteGoButton)

        // 2b. One-Tap TrollStore Default Browser Card (auto-hidden once JetBrowser is active default browser)
        defaultBrowserCard.backgroundColor = JBGlassPalette.pillBackground(for: .cobalt)
        defaultBrowserCard.layer.cornerRadius = 16
        defaultBrowserCard.layer.cornerCurve = .continuous
        defaultBrowserCard.isHidden = true

        let defIcon = UIImageView(image: UIImage(
            systemName: "safari.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        ))
        defIcon.tintColor = .systemBlue
        defIcon.contentMode = .scaleAspectFit
        defIcon.setContentHuggingPriority(.required, for: .horizontal)
        defIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let defLbl = UILabel()
        defLbl.text = "免进系统设置：一键设为 iOS 默认浏览器"
        defLbl.font = .systemFont(ofSize: 12.5, weight: .semibold)
        defLbl.textColor = JBGlassPalette.foreground(for: .cobalt)
        defLbl.numberOfLines = 2

        var defBtnCfg = UIButton.Configuration.filled()
        defBtnCfg.title = "设为默认"
        defBtnCfg.cornerStyle = .capsule
        defBtnCfg.buttonSize = .mini
        let defBtn = UIButton(type: .system)
        defBtn.configuration = defBtnCfg
        defBtn.setContentHuggingPriority(.required, for: .horizontal)
        defBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        defBtn.addTarget(self, action: #selector(setDefaultBrowserTapped), for: .touchUpInside)

        let defRow = UIStackView(arrangedSubviews: [defIcon, defLbl, defBtn])
        defRow.axis = .horizontal
        defRow.alignment = .center
        defRow.spacing = 10
        defRow.translatesAutoresizingMaskIntoConstraints = false
        defaultBrowserCard.addSubview(defRow)
        NSLayoutConstraint.activate([
            defRow.topAnchor.constraint(equalTo: defaultBrowserCard.topAnchor, constant: 11),
            defRow.bottomAnchor.constraint(equalTo: defaultBrowserCard.bottomAnchor, constant: -11),
            defRow.leadingAnchor.constraint(equalTo: defaultBrowserCard.leadingAnchor, constant: 13),
            defRow.trailingAnchor.constraint(equalTo: defaultBrowserCard.trailingAnchor, constant: -13)
        ])
        contentStack.addArrangedSubview(defaultBrowserCard)

        // 3. Incognito Banner (shown only in .incognito)
        incognitoNoticeCard.backgroundColor = JBGlassPalette.pillBackground(for: .purple)
        incognitoNoticeCard.layer.cornerRadius = 16
        incognitoNoticeCard.layer.cornerCurve = .continuous
        incognitoNoticeCard.isHidden = true

        let incLabel = UILabel()
        incLabel.translatesAutoresizingMaskIntoConstraints = false
        incLabel.text = "无痕隐私空间：独立内存沙盒，不记录浏览历史，一键销毁全部 Cookie 与会话。"
        incLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        incLabel.textColor = JBGlassPalette.foreground(for: .purple)
        incLabel.numberOfLines = 0

        var wipeCfg = UIButton.Configuration.filled()
        wipeCfg.title = "销毁无痕数据"
        wipeCfg.image = UIImage(systemName: "flame.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        wipeCfg.imagePadding = 5
        wipeCfg.baseBackgroundColor = .systemPurple
        wipeCfg.cornerStyle = .capsule
        wipeCfg.buttonSize = .mini
        let wipeBtn = UIButton(type: .system)
        wipeBtn.configuration = wipeCfg
        wipeBtn.translatesAutoresizingMaskIntoConstraints = false
        wipeBtn.addTarget(self, action: #selector(clearIncognitoTapped), for: .touchUpInside)

        incognitoNoticeCard.addSubview(incLabel)
        incognitoNoticeCard.addSubview(wipeBtn)
        NSLayoutConstraint.activate([
            incLabel.topAnchor.constraint(equalTo: incognitoNoticeCard.topAnchor, constant: 12),
            incLabel.leadingAnchor.constraint(equalTo: incognitoNoticeCard.leadingAnchor, constant: 14),
            incLabel.trailingAnchor.constraint(equalTo: incognitoNoticeCard.trailingAnchor, constant: -14),
            wipeBtn.topAnchor.constraint(equalTo: incLabel.bottomAnchor, constant: 10),
            wipeBtn.leadingAnchor.constraint(equalTo: incognitoNoticeCard.leadingAnchor, constant: 14),
            wipeBtn.bottomAnchor.constraint(equalTo: incognitoNoticeCard.bottomAnchor, constant: -12)
        ])
        contentStack.addArrangedSubview(incognitoNoticeCard)

        // 4. Favorites Section
        let favHeader = makeSectionHeader(title: "个人收藏", actionTitle: "管理书签", selector: #selector(manageBookmarksTapped))
        contentStack.addArrangedSubview(favHeader)

        favGridStack.axis = .vertical
        favGridStack.spacing = 12
        contentStack.addArrangedSubview(favGridStack)

        // 5. Cloud Sync & Migration Quick Card
        let syncCard = UIView()
        syncCard.backgroundColor = .secondarySystemGroupedBackground
        syncCard.layer.cornerRadius = 18
        syncCard.layer.cornerCurve = .continuous

        let syncTopRow = UIStackView()
        syncTopRow.axis = .horizontal
        syncTopRow.alignment = .center
        syncTopRow.spacing = 8
        syncTopRow.translatesAutoresizingMaskIntoConstraints = false

        let syncIcon = UIImageView(image: UIImage(
            systemName: "icloud.and.arrow.up",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        ))
        syncIcon.tintColor = .systemBlue
        syncIcon.contentMode = .scaleAspectFit
        syncIcon.setContentHuggingPriority(.required, for: .horizontal)
        syncIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        syncStatusLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        syncStatusLabel.textColor = .secondaryLabel
        syncStatusLabel.numberOfLines = 2

        syncTopRow.addArrangedSubview(syncIcon)
        syncTopRow.addArrangedSubview(syncStatusLabel)

        var ghBtnCfg = UIButton.Configuration.tinted()
        ghBtnCfg.title = "GitHub 同步"
        ghBtnCfg.image = UIImage(systemName: "arrow.triangle.2.circlepath", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold))
        ghBtnCfg.imagePadding = 5
        ghBtnCfg.cornerStyle = .capsule
        ghBtnCfg.buttonSize = .small
        let ghBtn = UIButton(type: .system)
        ghBtn.configuration = ghBtnCfg
        ghBtn.addTarget(self, action: #selector(syncGitHubTapped), for: .touchUpInside)

        var safariBtnCfg = UIButton.Configuration.tinted()
        safariBtnCfg.title = "导入 Safari 书签"
        safariBtnCfg.image = UIImage(systemName: "safari", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold))
        safariBtnCfg.imagePadding = 5
        safariBtnCfg.cornerStyle = .capsule
        safariBtnCfg.buttonSize = .small
        let safariBtn = UIButton(type: .system)
        safariBtn.configuration = safariBtnCfg
        safariBtn.addTarget(self, action: #selector(importSafariTapped), for: .touchUpInside)

        let actionRow = UIStackView(arrangedSubviews: [ghBtn, safariBtn, UIView()])
        actionRow.axis = .horizontal
        actionRow.spacing = 8
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        syncCard.addSubview(syncTopRow)
        syncCard.addSubview(actionRow)
        NSLayoutConstraint.activate([
            syncTopRow.topAnchor.constraint(equalTo: syncCard.topAnchor, constant: 13),
            syncTopRow.leadingAnchor.constraint(equalTo: syncCard.leadingAnchor, constant: 14),
            syncTopRow.trailingAnchor.constraint(equalTo: syncCard.trailingAnchor, constant: -14),

            actionRow.topAnchor.constraint(equalTo: syncTopRow.bottomAnchor, constant: 10),
            actionRow.leadingAnchor.constraint(equalTo: syncCard.leadingAnchor, constant: 14),
            actionRow.trailingAnchor.constraint(equalTo: syncCard.trailingAnchor, constant: -14),
            actionRow.bottomAnchor.constraint(equalTo: syncCard.bottomAnchor, constant: -13)
        ])
        contentStack.addArrangedSubview(syncCard)

        // 6. Recent Synced Bookmarks
        let recHeader = makeSectionHeader(title: "最近书签", actionTitle: "全部", selector: #selector(manageBookmarksTapped))
        contentStack.addArrangedSubview(recHeader)

        recentListStack.axis = .vertical
        recentListStack.spacing = 1
        recentListStack.backgroundColor = .secondarySystemGroupedBackground
        recentListStack.layer.cornerRadius = 16
        recentListStack.layer.cornerCurve = .continuous
        recentListStack.clipsToBounds = true
        contentStack.addArrangedSubview(recentListStack)
    }

    private func makeSectionHeader(title: String, actionTitle: String, selector: Selector) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 15, weight: .bold)
        lbl.textColor = .label
        let btn = UIButton(type: .system)
        btn.setTitle(actionTitle, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        btn.addTarget(self, action: selector, for: .touchUpInside)
        row.addArrangedSubview(lbl)
        row.addArrangedSubview(UIView())
        row.addArrangedSubview(btn)
        return row
    }

    func updateSpace(_ space: SpaceProfile) {
        currentSpace = space
        var cfg = spaceChip.configuration ?? .tinted()
        cfg.title = space.displayName
        cfg.image = UIImage(
            systemName: space.symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        )
        cfg.baseForegroundColor = space.isIncognito ? .systemPurple : .systemBlue
        cfg.baseBackgroundColor = space.isIncognito ? .systemPurple : .systemBlue
        spaceChip.configuration = cfg
        incognitoNoticeCard.isHidden = !space.isIncognito
        refreshClipboardHint()
        refreshDefaultBrowserBanner()
    }

    func refreshClipboardHint() {
        // hasURLs or hasStrings metadata check does NOT read pasteboard text or trigger iOS 16 toast!
        let hasCandidate = UIPasteboard.general.hasURLs || UIPasteboard.general.hasStrings
        pasteGoButton.isHidden = !hasCandidate
    }

    func refreshDefaultBrowserBanner() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let activeID = JBBridgeCurrentDefaultBrowserBundleID().lowercased()
            let shouldShow = !activeID.isEmpty && (activeID != "com.lili.jetbrowser")
            DispatchQueue.main.async {
                self?.defaultBrowserCard.isHidden = !shouldShow
            }
        }
    }

    @objc private func handleDataChanged() {
        let visible = !isHidden && window != nil
        guard bookmarkRenderGate.onDataNotification(isVisible: visible) else { return }
        reloadBookmarks()
    }

    func reloadBookmarksIfNeeded(deferInitialLoad: Bool = false) {
        let versions: (UInt64, UInt64)? = bookmarkRenderGate.hasLoadedOnce
            ? (BookmarkSyncEngine.shared.bookmarkDataVersion, BookmarkSyncEngine.shared.syncStatusVersion)
            : nil
        switch bookmarkRenderGate.onReveal(
            deferInitialLoad: deferInitialLoad,
            bookmarkVersion: versions?.0,
            syncStatusVersion: versions?.1
        ) {
        case .skipUnchanged:
            return
        case .reloadNow:
            reloadBookmarks()
        case .deferInitialLoad:
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard self.bookmarkRenderGate.onDeferredLoadFired(isVisible: !self.isHidden) else { return }
                self.reloadBookmarks()
            }
        }
    }

    func reloadBookmarks() {
        let engine = BookmarkSyncEngine.shared
        let bmVer = engine.bookmarkDataVersion
        let syncVer = engine.syncStatusVersion
        guard bookmarkRenderGate.shouldExecuteReload(bookmarkVersion: bmVer, syncStatusVersion: syncVer) else {
            return
        }

        // Rebuild 4-column Favorites grid
        for sub in favGridStack.arrangedSubviews {
            favGridStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        let favs = Array(engine.favorites.prefix(12))
        let columns = 4
        if favs.isEmpty {
            let emptyLbl = UILabel()
            emptyLbl.text = "暂无快捷收藏，可将任意网页加入个人收藏或导入 Safari 书签"
            emptyLbl.font = .systemFont(ofSize: 12.5)
            emptyLbl.textColor = .secondaryLabel
            emptyLbl.textAlignment = .center
            emptyLbl.numberOfLines = 2
            favGridStack.addArrangedSubview(emptyLbl)
        } else {
            var idx = 0
            while idx < favs.count {
                let rowStack = UIStackView()
                rowStack.axis = .horizontal
                rowStack.distribution = .fillEqually
                rowStack.spacing = 10
                for col in 0..<columns {
                    if idx + col < favs.count {
                        rowStack.addArrangedSubview(makeFavoriteTile(favs[idx + col]))
                    } else {
                        rowStack.addArrangedSubview(UIView())
                    }
                }
                favGridStack.addArrangedSubview(rowStack)
                idx += columns
            }
        }

        // Sync status text
        let s = engine.syncSettings
        if engine.isSyncing {
            syncStatusLabel.text = "GitHub 云端正在同步书签…"
        } else if s.enabled && s.isConfigured {
            syncStatusLabel.text = "云同步（\(s.mode == .gist ? "Gist" : "仓库")）：\(s.lastSyncSummary)"
        } else {
            syncStatusLabel.text = "支持 GitHub Gist / 仓库双向云同步（兼容电脑端 Floccus 插件）"
        }

        // Recent Bookmarks list (up to 6)
        for sub in recentListStack.arrangedSubviews {
            recentListStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        let recents = Array(engine.allBookmarks.prefix(6))
        if recents.isEmpty {
            let emptyRow = UILabel()
            emptyRow.text = "  暂无书签记录"
            emptyRow.font = .systemFont(ofSize: 13)
            emptyRow.textColor = .secondaryLabel
            emptyRow.heightAnchor.constraint(equalToConstant: 44).isActive = true
            recentListStack.addArrangedSubview(emptyRow)
        } else {
            for bm in recents {
                recentListStack.addArrangedSubview(makeRecentRow(bm))
            }
        }
        bookmarkRenderGate.markRendered(bookmarkVersion: bmVer, syncStatusVersion: syncVer)
    }

    private func makeFavoriteTile(_ node: BookmarkNode) -> UIView {
        let wrap = UIControl()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.backgroundColor = .secondarySystemGroupedBackground
        wrap.layer.cornerRadius = 16
        wrap.layer.cornerCurve = .continuous

        let avatar = JBSquircleAvatarView(frame: .zero)
        avatar.configureWithTitle(node.title, seedKey: JBURLHelper.hostKey(node.urlString), fontSize: 18)
        avatar.isUserInteractionEnabled = false
        wrap.addSubview(avatar)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = node.title
        titleLbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLbl.textColor = .label
        titleLbl.textAlignment = .center
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isUserInteractionEnabled = false
        wrap.addSubview(titleLbl)

        NSLayoutConstraint.activate([
            wrap.heightAnchor.constraint(equalToConstant: 82),
            avatar.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 11),
            avatar.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),

            titleLbl.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 6),
            titleLbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 4),
            titleLbl.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -4)
        ])

        wrap.addAction(UIAction { [weak self] _ in
            self?.onOpenURLString?(node.urlString)
        }, for: .touchUpInside)

        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleTileLongPress(_:)))
        wrap.accessibilityIdentifier = node.id
        wrap.addGestureRecognizer(lp)
        return wrap
    }

    private func makeRecentRow(_ node: BookmarkNode) -> UIView {
        let btn = UIControl()
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.backgroundColor = .secondarySystemGroupedBackground

        let avatar = JBSquircleAvatarView(frame: .zero)
        avatar.configureWithTitle(node.title, seedKey: JBURLHelper.hostKey(node.urlString), fontSize: 13)
        avatar.isUserInteractionEnabled = false
        btn.addSubview(avatar)

        let tLbl = UILabel()
        tLbl.translatesAutoresizingMaskIntoConstraints = false
        tLbl.text = node.title
        tLbl.font = .systemFont(ofSize: 13.5, weight: .semibold)
        tLbl.textColor = .label
        tLbl.lineBreakMode = .byTruncatingTail
        tLbl.isUserInteractionEnabled = false

        let uLbl = UILabel()
        uLbl.translatesAutoresizingMaskIntoConstraints = false
        uLbl.text = JBURLHelper.displayDomain(node.urlString)
        uLbl.font = .systemFont(ofSize: 11.5)
        uLbl.textColor = .secondaryLabel
        uLbl.lineBreakMode = .byTruncatingTail
        uLbl.isUserInteractionEnabled = false

        let vStack = UIStackView(arrangedSubviews: [tLbl, uLbl])
        vStack.translatesAutoresizingMaskIntoConstraints = false
        vStack.axis = .vertical
        vStack.spacing = 1.5
        vStack.isUserInteractionEnabled = false
        btn.addSubview(vStack)

        let chev = UIImageView(image: UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ))
        chev.tintColor = .tertiaryLabel
        chev.contentMode = .scaleAspectFit
        chev.setContentHuggingPriority(.required, for: .horizontal)
        chev.setContentCompressionResistancePriority(.required, for: .horizontal)
        chev.translatesAutoresizingMaskIntoConstraints = false
        btn.addSubview(chev)

        NSLayoutConstraint.activate([
            btn.heightAnchor.constraint(equalToConstant: 52),
            avatar.leadingAnchor.constraint(equalTo: btn.leadingAnchor, constant: 13),
            avatar.centerYAnchor.constraint(equalTo: btn.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 30),
            avatar.heightAnchor.constraint(equalToConstant: 30),

            vStack.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            vStack.trailingAnchor.constraint(equalTo: chev.leadingAnchor, constant: -8),
            vStack.centerYAnchor.constraint(equalTo: btn.centerYAnchor),

            chev.widthAnchor.constraint(equalToConstant: 10),
            chev.heightAnchor.constraint(equalToConstant: 14),
            chev.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -14),
            chev.centerYAnchor.constraint(equalTo: btn.centerYAnchor)
        ])

        btn.addAction(UIAction { [weak self] _ in
            self?.onOpenURLString?(node.urlString)
        }, for: .touchUpInside)
        return btn
    }

    @objc private func handleTileLongPress(_ gr: UILongPressGestureRecognizer) {
        guard gr.state == .began,
              let view = gr.view,
              let nodeId = view.accessibilityIdentifier,
              let node = BookmarkSyncEngine.shared.node(byId: nodeId) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onLongPressBookmark?(node, view)
    }

    @objc private func searchBarTapped() { onTapSearchBar?() }
    @objc private func pasteGoTapped() { onTapPasteAndGo?() }
    @objc private func manageBookmarksTapped() { onTapManageBookmarks?() }
    @objc private func importSafariTapped() { onTapImportSafari?() }
    @objc private func syncGitHubTapped() { onTapSyncGitHub?() }
    @objc private func openSettingsTapped() { onTapOpenSettings?() }
    @objc private func setDefaultBrowserTapped() { onTapSetDefaultBrowser?() }
    @objc private func clearIncognitoTapped() { onTapClearIncognito?() }
}
