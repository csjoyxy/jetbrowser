import UIKit

final class TabSwitcherSheet: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onSelectTab: ((BrowserTab) -> Void)?
    var onCloseTab: ((BrowserTab) -> Void)?
    var onNewTab: ((BrowserSpace) -> Void)?
    var onSwitchSpace: ((BrowserSpace) -> Void)?
    var onTogglePin: ((BrowserTab) -> Void)?
    var onToggleHibernate: ((BrowserTab) -> Void)?
    var onMoveTabToSpace: ((BrowserTab, BrowserSpace) -> Void)?
    var onHibernateBackgroundTabs: ((BrowserSpace) -> Void)?
    var onClearIncognito: (() -> Void)?

    private var config: BrowserConfig
    private var runtime: JBRuntimeState
    private var displayedSpace: BrowserSpace

    private let headerGlass = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let spaceSegment = UISegmentedControl(items: BrowserSpace.allCases.map(\.title))
    private let spaceHintLabel = UILabel()
    private var collectionView: UICollectionView!
    private let bottomGlass = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let actionBtn = UIButton(type: .system)

    private var spaceTabs: [BrowserTab] {
        config.tabs(in: displayedSpace)
    }

    init(config: BrowserConfig, runtime: JBRuntimeState) {
        self.config = config
        self.runtime = runtime
        self.displayedSpace = config.activeSpace
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        setupUI()
        refreshData()
    }

    private func setupUI() {
        headerGlass.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerGlass)

        if let idx = BrowserSpace.allCases.firstIndex(of: displayedSpace) {
            spaceSegment.selectedSegmentIndex = idx
        }
        spaceSegment.translatesAutoresizingMaskIntoConstraints = false
        spaceSegment.addTarget(self, action: #selector(spaceChanged), for: .valueChanged)
        headerGlass.contentView.addSubview(spaceSegment)

        spaceHintLabel.translatesAutoresizingMaskIntoConstraints = false
        spaceHintLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        spaceHintLabel.textColor = .secondaryLabel
        spaceHintLabel.textAlignment = .center
        headerGlass.contentView.addSubview(spaceHintLabel)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 14, left: 14, bottom: 18, right: 14)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(TabCardCell.self, forCellWithReuseIdentifier: "TabCardCell")
        view.addSubview(collectionView)

        bottomGlass.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomGlass)

        let newBtn = UIButton(type: .system)
        var newCfg = UIButton.Configuration.filled()
        newCfg.title = "新建标签"
        newCfg.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        newCfg.imagePadding = 5
        newCfg.cornerStyle = .capsule
        newCfg.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16)
        newBtn.configuration = newCfg
        newBtn.addTarget(self, action: #selector(newTabTapped), for: .touchUpInside)

        actionBtn.addTarget(self, action: #selector(secondaryActionTapped), for: .touchUpInside)

        let doneBtn = UIButton(type: .system)
        doneBtn.setTitle("完成", for: .normal)
        doneBtn.titleLabel?.font = .systemFont(ofSize: 15.5, weight: .bold)
        doneBtn.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        let bottomRow = UIStackView(arrangedSubviews: [actionBtn, UIView(), newBtn, UIView(), doneBtn])
        bottomRow.translatesAutoresizingMaskIntoConstraints = false
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomGlass.contentView.addSubview(bottomRow)

        NSLayoutConstraint.activate([
            headerGlass.topAnchor.constraint(equalTo: view.topAnchor),
            headerGlass.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            spaceSegment.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            spaceSegment.leadingAnchor.constraint(equalTo: headerGlass.contentView.leadingAnchor, constant: 16),
            spaceSegment.trailingAnchor.constraint(equalTo: headerGlass.contentView.trailingAnchor, constant: -16),

            spaceHintLabel.topAnchor.constraint(equalTo: spaceSegment.bottomAnchor, constant: 7),
            spaceHintLabel.leadingAnchor.constraint(equalTo: headerGlass.contentView.leadingAnchor, constant: 16),
            spaceHintLabel.trailingAnchor.constraint(equalTo: headerGlass.contentView.trailingAnchor, constant: -16),
            spaceHintLabel.bottomAnchor.constraint(equalTo: headerGlass.contentView.bottomAnchor, constant: -10),

            collectionView.topAnchor.constraint(equalTo: headerGlass.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomGlass.topAnchor),

            bottomGlass.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomGlass.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            bottomRow.topAnchor.constraint(equalTo: bottomGlass.contentView.topAnchor, constant: 10),
            bottomRow.leadingAnchor.constraint(equalTo: bottomGlass.contentView.leadingAnchor, constant: 16),
            bottomRow.trailingAnchor.constraint(equalTo: bottomGlass.contentView.trailingAnchor, constant: -16),
            bottomRow.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8)
        ])
    }

    func refreshData() {
        switch displayedSpace {
        case .defaultSpace:
            spaceHintLabel.text = "默认共享空间 · \(spaceTabs.count) 个标签"
            actionBtn.setTitle("休眠后台", for: .normal)
            actionBtn.tintColor = .systemIndigo
        case .profile1:
            spaceHintLabel.text = "分身空间 1（独立 Cookie 与本地存储）· \(spaceTabs.count) 个标签"
            actionBtn.setTitle("休眠后台", for: .normal)
            actionBtn.tintColor = .systemIndigo
        case .profile2:
            spaceHintLabel.text = "分身空间 2（独立 Cookie 与本地存储）· \(spaceTabs.count) 个标签"
            actionBtn.setTitle("休眠后台", for: .normal)
            actionBtn.tintColor = .systemIndigo
        case .incognito:
            spaceHintLabel.text = "无痕隐私空间（不写历史与会话，关闭即焚）· \(spaceTabs.count) 个标签"
            actionBtn.setTitle("清空无痕", for: .normal)
            actionBtn.tintColor = .systemRed
        }
        actionBtn.titleLabel?.font = .systemFont(ofSize: 14.5, weight: .semibold)
        collectionView.reloadData()
    }

    @objc private func spaceChanged() {
        let idx = spaceSegment.selectedSegmentIndex
        guard idx >= 0 && idx < BrowserSpace.allCases.count else { return }
        displayedSpace = BrowserSpace.allCases[idx]
        onSwitchSpace?(displayedSpace)
        refreshData()
    }

    @objc private func newTabTapped() {
        onNewTab?(displayedSpace)
        dismiss(animated: true)
    }

    @objc private func secondaryActionTapped() {
        if displayedSpace.isIncognito {
            onClearIncognito?()
        } else {
            onHibernateBackgroundTabs?(displayedSpace)
        }
        refreshData()
    }

    @objc private func doneTapped() {
        dismiss(animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        spaceTabs.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "TabCardCell", for: indexPath) as! TabCardCell
        let tab = spaceTabs[indexPath.item]
        let isSelected = (config.activeSpace == displayedSpace && config.selectedTabId == tab.id)
        let pid = runtime.webPIDsByTabId[tab.id] ?? 0
        let memMB = (pid > 0) ? (runtime.liveStatuses[pid]?.footprintMB ?? 0) : 0
        cell.configure(tab: tab, selected: isSelected, memMB: memMB)
        cell.onClose = { [weak self] in
            self?.onCloseTab?(tab)
            self?.refreshData()
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let totalW = collectionView.bounds.width - 14 - 14 - 12
        let w = floor(max(130, totalW / 2.0))
        return CGSize(width: w, height: 150)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let tab = spaceTabs[indexPath.item]
        onSelectTab?(tab)
        dismiss(animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let tab = spaceTabs[indexPath.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIAction] = []
            actions.append(UIAction(
                title: tab.isPinned ? "取消固定常驻" : "固定常驻标签 (防自动休眠)",
                image: UIImage(systemName: tab.isPinned ? "pin.slash" : "pin.fill")
            ) { _ in
                self?.onTogglePin?(tab)
                self?.refreshData()
            })
            if !tab.isStartPage {
                actions.append(UIAction(
                    title: tab.isHibernated ? "唤醒并打开" : "休眠释放内存 (保留位置)",
                    image: UIImage(systemName: tab.isHibernated ? "bolt.fill" : "moon.zzz.fill")
                ) { _ in
                    self?.onToggleHibernate?(tab)
                    self?.refreshData()
                })
            }
            let spaceMenus = BrowserSpace.allCases.filter { $0 != tab.space }.map { targetSpace in
                UIAction(title: "移动到「\(targetSpace.fullTitle)」", image: UIImage(systemName: targetSpace.symbolName)) { _ in
                    self?.onMoveTabToSpace?(tab, targetSpace)
                    self?.refreshData()
                }
            }
            if !spaceMenus.isEmpty {
                actions.append(contentsOf: spaceMenus)
            }
            actions.append(UIAction(
                title: "关闭此标签",
                image: UIImage(systemName: "xmark"),
                attributes: .destructive
            ) { _ in
                self?.onCloseTab?(tab)
                self?.refreshData()
            })
            return UIMenu(title: tab.title, children: actions)
        }
    }
}

private final class TabCardCell: UICollectionViewCell {
    var onClose: (() -> Void)?

    private let cardView = UIView()
    private let avatar = JBSquircleAvatarView(frame: .zero)
    private let titleLabel = UILabel()
    private let urlLabel = UILabel()
    private let badgeLabel = UILabel()
    private let closeBtn = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = .secondarySystemGroupedBackground
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        contentView.addSubview(cardView)

        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)), for: .normal)
        closeBtn.tintColor = .tertiaryLabel
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        cardView.addSubview(closeBtn)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 14.5, weight: .bold)
        titleLabel.numberOfLines = 2
        cardView.addSubview(titleLabel)

        urlLabel.translatesAutoresizingMaskIntoConstraints = false
        urlLabel.font = .systemFont(ofSize: 11.5)
        urlLabel.textColor = .secondaryLabel
        urlLabel.lineBreakMode = .byTruncatingMiddle
        cardView.addSubview(urlLabel)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        badgeLabel.textAlignment = .left
        cardView.addSubview(badgeLabel)

        cardView.addSubview(avatar)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            avatar.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            avatar.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            avatar.widthAnchor.constraint(equalToConstant: 32),
            avatar.heightAnchor.constraint(equalToConstant: 32),

            closeBtn.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            closeBtn.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            closeBtn.widthAnchor.constraint(equalToConstant: 28),
            closeBtn.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            urlLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            urlLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            urlLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            badgeLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            badgeLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            badgeLabel.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(tab: BrowserTab, selected: Bool, memMB: Int) {
        if tab.isStartPage {
            avatar.configureWithSymbol(
                tab.space.symbolName,
                topColor: UIColor(red: 0.16, green: 0.50, blue: 0.98, alpha: 1.0),
                bottomColor: UIColor(red: 0.08, green: 0.72, blue: 0.72, alpha: 1.0),
                pointSize: 15
            )
            titleLabel.text = "起始页"
            urlLabel.text = "原生零内存 · 待访问"
        } else {
            avatar.configureWithTitle(tab.title, fontSize: 14)
            titleLabel.text = tab.title
            urlLabel.text = JBURLHelper.displayHost(tab.urlString)
        }

        var badgeParts: [String] = []
        if tab.isPinned { badgeParts.append("📌 固定") }
        if tab.isStartPage {
            badgeParts.append("0 MB")
            badgeLabel.textColor = .systemGreen
        } else if tab.isHibernated {
            badgeParts.append("🌙 休眠 · 0 MB")
            badgeLabel.textColor = .systemIndigo
        } else if memMB > 0 {
            badgeParts.append("\(memMB) MB")
            badgeLabel.textColor = memMB > 450 ? .systemOrange : .systemGreen
        } else {
            badgeParts.append("就绪")
            badgeLabel.textColor = .secondaryLabel
        }
        badgeLabel.text = badgeParts.joined(separator: " · ")

        cardView.layer.borderWidth = selected ? 2.2 : (1.0 / UIScreen.main.scale)
        cardView.layer.borderColor = selected
            ? (tab.space.isIncognito ? UIColor.systemPurple.cgColor : UIColor.systemBlue.cgColor)
            : UIColor.separator.withAlphaComponent(0.3).cgColor
    }

    @objc private func closeTapped() {
        onClose?()
    }
}
