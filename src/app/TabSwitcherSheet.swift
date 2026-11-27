import UIKit

final class TabCardCell: UICollectionViewCell {
    static let reuseID = "TabCardCell"

    var onTapClose: (() -> Void)?

    private let cardView = UIView()
    private let avatar = JBSquircleAvatarView(frame: .zero)
    private let titleLabel = UILabel()
    private let domainLabel = UILabel()
    private let pinIcon = UIImageView()
    private let statusPill = UIView()
    private let statusLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupCell()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupCell() {
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = .secondarySystemGroupedBackground
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        contentView.addSubview(cardView)

        cardView.addSubview(avatar)

        pinIcon.translatesAutoresizingMaskIntoConstraints = false
        pinIcon.image = UIImage(systemName: "pin.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        pinIcon.tintColor = .systemOrange
        pinIcon.isHidden = true
        cardView.addSubview(pinIcon)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(
            UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)),
            for: .normal
        )
        closeButton.tintColor = .tertiaryLabel
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        cardView.addSubview(closeButton)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 14, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        cardView.addSubview(titleLabel)

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        domainLabel.textColor = .secondaryLabel
        domainLabel.lineBreakMode = .byTruncatingTail
        cardView.addSubview(domainLabel)

        statusPill.translatesAutoresizingMaskIntoConstraints = false
        statusPill.layer.cornerRadius = 7
        statusPill.layer.cornerCurve = .continuous
        cardView.addSubview(statusPill)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        statusPill.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            avatar.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            avatar.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            avatar.widthAnchor.constraint(equalToConstant: 32),
            avatar.heightAnchor.constraint(equalToConstant: 32),

            closeButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            closeButton.widthAnchor.constraint(equalToConstant: 30),
            closeButton.heightAnchor.constraint(equalToConstant: 30),

            pinIcon.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            pinIcon.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),

            titleLabel.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            domainLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            domainLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            domainLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            statusPill.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            statusPill.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -11),

            statusLabel.topAnchor.constraint(equalTo: statusPill.topAnchor, constant: 3),
            statusLabel.bottomAnchor.constraint(equalTo: statusPill.bottomAnchor, constant: -3),
            statusLabel.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 7),
            statusLabel.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -7)
        ])
    }

    func configure(tab: TabItem, isSelected: Bool, isLiveLoaded: Bool) {
        let domain = tab.isStartPage ? "原生起始页" : JBURLHelper.displayDomain(tab.urlString)
        titleLabel.text = tab.title.isEmpty ? domain : tab.title
        domainLabel.text = domain
        pinIcon.isHidden = !tab.isPinned
        closeButton.isHidden = tab.isPinned

        if tab.isStartPage {
            avatar.configureWithSymbol(
                "sparkles",
                topColor: UIColor(red: 0.14, green: 0.52, blue: 0.96, alpha: 1.0),
                bottomColor: UIColor(red: 0.10, green: 0.72, blue: 0.90, alpha: 1.0),
                pointSize: 15
            )
            statusPill.backgroundColor = JBGlassPalette.pillBackground(for: .emerald)
            statusLabel.textColor = JBGlassPalette.foreground(for: .emerald)
            statusLabel.text = "0 MB 原生页"
        } else {
            avatar.configureWithTitle(titleLabel.text ?? "W", seedKey: domain, fontSize: 15)
            if tab.isHibernated || !isLiveLoaded {
                statusPill.backgroundColor = JBGlassPalette.pillBackground(for: .amber)
                statusLabel.textColor = JBGlassPalette.foreground(for: .amber)
                statusLabel.text = "已脱水 · 0 MB"
            } else {
                statusPill.backgroundColor = JBGlassPalette.pillBackground(for: .cobalt)
                statusLabel.textColor = JBGlassPalette.foreground(for: .cobalt)
                statusLabel.text = "活跃驻留"
            }
        }

        let accent: UIColor = tab.space.isIncognito ? .systemPurple : .systemBlue
        cardView.layer.borderWidth = isSelected ? 2.2 : (1.0 / UIScreen.main.scale)
        cardView.layer.borderColor = isSelected
            ? accent.cgColor
            : UIColor.separator.withAlphaComponent(0.30).cgColor
    }

    @objc private func closeTapped() {
        onTapClose?()
    }
}

// MARK: - Multi-Space & Incognito Two-Column Tab Switcher Sheet

final class TabSwitcherSheet: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var tabsProvider: ((BrowserSpace) -> [TabItem])?
    var selectedTabIdProvider: ((BrowserSpace) -> String?)?
    var isTabLiveProvider: ((String) -> Bool)?

    var onSwitchSpace: ((BrowserSpace) -> Void)?
    var onSelectTab: ((TabItem) -> Void)?
    var onCloseTab: ((String) -> Void)?
    var onTogglePinTab: ((String) -> Void)?
    var onDehydrateTab: ((String) -> Void)?
    var onDehydrateAllBackground: (() -> Void)?
    var onCloseAllUnpinnedInSpace: ((BrowserSpace) -> Void)?
    var onWipeIncognitoSpace: (() -> Void)?
    var onCreateNewTabInSpace: ((BrowserSpace) -> Void)?
    var onCloneTabToSpace: ((TabItem, BrowserSpace) -> Void)?

    private var activeSpace: BrowserSpace
    private var spaceItems: [TabItem] = []

    private let segmented = UISegmentedControl(items: BrowserSpace.allCases.map { $0.shortTitle })
    private let spaceHintLabel = UILabel()
    private let wipeIncognitoButton = UIButton(type: .system)
    private var collectionView: UICollectionView!

    init(initialSpace: BrowserSpace) {
        self.activeSpace = initialSpace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildLayout()
        reloadSpaceTabs()
    }

    private func buildLayout() {
        let headerStack = UIStackView()
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.axis = .vertical
        headerStack.spacing = 8
        view.addSubview(headerStack)

        let topTitleRow = UIStackView()
        topTitleRow.axis = .horizontal
        topTitleRow.alignment = .center

        let titleLbl = UILabel()
        titleLbl.text = "多空间标签管理"
        titleLbl.font = .systemFont(ofSize: 18, weight: .bold)

        var wipeCfg = UIButton.Configuration.filled()
        wipeCfg.title = "一键销毁无痕"
        wipeCfg.image = UIImage(systemName: "flame.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        wipeCfg.imagePadding = 4
        wipeCfg.baseBackgroundColor = .systemPurple
        wipeCfg.cornerStyle = .capsule
        wipeCfg.buttonSize = .mini
        wipeIncognitoButton.configuration = wipeCfg
        wipeIncognitoButton.addTarget(self, action: #selector(wipeIncognitoTapped), for: .touchUpInside)

        let doneBtn = UIButton(type: .system)
        doneBtn.setTitle("完成", for: .normal)
        doneBtn.titleLabel?.font = .systemFont(ofSize: 15.5, weight: .bold)
        doneBtn.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        topTitleRow.addArrangedSubview(titleLbl)
        topTitleRow.addArrangedSubview(UIView())
        topTitleRow.addArrangedSubview(wipeIncognitoButton)
        topTitleRow.setCustomSpacing(10, after: wipeIncognitoButton)
        topTitleRow.addArrangedSubview(doneBtn)
        headerStack.addArrangedSubview(topTitleRow)

        if let idx = BrowserSpace.allCases.firstIndex(of: activeSpace) {
            segmented.selectedSegmentIndex = idx
        }
        segmented.addTarget(self, action: #selector(spaceSegmentChanged), for: .valueChanged)
        headerStack.addArrangedSubview(segmented)

        spaceHintLabel.font = .systemFont(ofSize: 12, weight: .medium)
        spaceHintLabel.textColor = .secondaryLabel
        spaceHintLabel.numberOfLines = 2
        headerStack.addArrangedSubview(spaceHintLabel)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 6, left: 16, bottom: 16, right: 16)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(TabCardCell.self, forCellWithReuseIdentifier: TabCardCell.reuseID)
        view.addSubview(collectionView)

        // Bottom Toolbar
        let bottomBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)

        let dehydrateBtn = UIButton(type: .system)
        var dhCfg = UIButton.Configuration.tinted()
        dhCfg.title = "脱水省内存"
        dhCfg.image = UIImage(systemName: "moon.zzz.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        dhCfg.imagePadding = 5
        dhCfg.cornerStyle = .capsule
        dhCfg.buttonSize = .small
        dehydrateBtn.configuration = dhCfg
        dehydrateBtn.addTarget(self, action: #selector(dehydrateAllTapped), for: .touchUpInside)

        let newTabBtn = UIButton(type: .system)
        var newCfg = UIButton.Configuration.filled()
        newCfg.title = "新建标签"
        newCfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .bold))
        newCfg.imagePadding = 5
        newCfg.cornerStyle = .capsule
        newCfg.buttonSize = .medium
        newTabBtn.configuration = newCfg
        newTabBtn.addTarget(self, action: #selector(newTabTapped), for: .touchUpInside)

        let clearBtn = UIButton(type: .system)
        var clrCfg = UIButton.Configuration.plain()
        clrCfg.title = "清理非固定"
        clrCfg.baseForegroundColor = .systemRed
        clrCfg.buttonSize = .small
        clearBtn.configuration = clrCfg
        clearBtn.addTarget(self, action: #selector(closeUnpinnedTapped), for: .touchUpInside)

        let barStack = UIStackView(arrangedSubviews: [dehydrateBtn, UIView(), newTabBtn, UIView(), clearBtn])
        barStack.translatesAutoresizingMaskIntoConstraints = false
        barStack.axis = .horizontal
        barStack.alignment = .center
        bottomBar.contentView.addSubview(barStack)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            collectionView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            barStack.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor, constant: 10),
            barStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor, constant: 16),
            barStack.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor, constant: -16),
            barStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8)
        ])
    }

    func reloadSpaceTabs() {
        spaceItems = tabsProvider?(activeSpace) ?? []
        wipeIncognitoButton.isHidden = !activeSpace.isIncognito

        switch activeSpace {
        case .standard:
            spaceHintLabel.text = "默认空间：共享系统主存储与钥匙串自动填充（长按卡片可固定或脱水休眠）"
        case .persona1:
            spaceHintLabel.text = "分身空间 1：独立持久化 WKWebsiteDataStore 容器，支持同网站双开登录"
        case .persona2:
            spaceHintLabel.text = "分身空间 2：第二套物理隔离持久化存储空间，Cookie / IndexedDB 互不串号"
        case .incognito:
            spaceHintLabel.text = "无痕隐私空间：纯内存非持久沙盒，不写历史记录，点击右上角可瞬间销毁"
        }
        collectionView?.reloadData()
    }

    @objc private func spaceSegmentChanged() {
        let idx = segmented.selectedSegmentIndex
        guard idx >= 0 && idx < BrowserSpace.allCases.count else { return }
        activeSpace = BrowserSpace.allCases[idx]
        onSwitchSpace?(activeSpace)
        reloadSpaceTabs()
    }

    @objc private func newTabTapped() {
        onCreateNewTabInSpace?(activeSpace)
        dismiss(animated: true)
    }

    @objc private func dehydrateAllTapped() {
        onDehydrateAllBackground?()
        reloadSpaceTabs()
    }

    @objc private func closeUnpinnedTapped() {
        onCloseAllUnpinnedInSpace?(activeSpace)
        reloadSpaceTabs()
    }

    @objc private func wipeIncognitoTapped() {
        onWipeIncognitoSpace?()
        reloadSpaceTabs()
    }

    @objc private func doneTapped() {
        dismiss(animated: true)
    }

    // MARK: - UICollectionView

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        spaceItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: TabCardCell.reuseID, for: indexPath) as? TabCardCell else {
            return UICollectionViewCell()
        }
        let tab = spaceItems[indexPath.item]
        let selId = selectedTabIdProvider?(activeSpace)
        let isLive = isTabLiveProvider?(tab.id) ?? false
        cell.configure(tab: tab, isSelected: tab.id == selId, isLiveLoaded: isLive)
        cell.onTapClose = { [weak self] in
            self?.onCloseTab?(tab.id)
            self?.reloadSpaceTabs()
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let avail = collectionView.bounds.width - 16 * 2 - 12
        let colW = floor(max(130, avail / 2.0))
        return CGSize(width: colW, height: 146)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let tab = spaceItems[indexPath.item]
        onSelectTab?(tab)
        dismiss(animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let tab = spaceItems[indexPath.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIMenuElement] = []

            let pinTitle = tab.isPinned ? "取消固定常驻" : "固定为常驻标签"
            let pinIcon = tab.isPinned ? "pin.slash" : "pin.fill"
            actions.append(UIAction(title: pinTitle, image: UIImage(systemName: pinIcon)) { _ in
                self?.onTogglePinTab?(tab.id)
                self?.reloadSpaceTabs()
            })

            if !tab.isStartPage && !tab.isHibernated {
                actions.append(UIAction(title: "立即脱水休眠（省内存）", image: UIImage(systemName: "moon.zzz.fill")) { _ in
                    self?.onDehydrateTab?(tab.id)
                    self?.reloadSpaceTabs()
                })
            }

            if !tab.isStartPage {
                let otherSpaces = BrowserSpace.allCases.filter { $0 != tab.space }
                let spaceSubActions = otherSpaces.map { targetSpace in
                    UIAction(title: "在「\(targetSpace.displayName)」打开", image: UIImage(systemName: targetSpace.symbolName)) { _ in
                        self?.onCloneTabToSpace?(tab, targetSpace)
                        self?.dismiss(animated: true)
                    }
                }
                actions.append(UIMenu(title: "跨空间分身打开", image: UIImage(systemName: "person.2"), children: spaceSubActions))
            }

            actions.append(UIAction(title: "关闭此标签", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                self?.onCloseTab?(tab.id)
                self?.reloadSpaceTabs()
            })
            return UIMenu(title: tab.title, children: actions)
        }
    }
}
