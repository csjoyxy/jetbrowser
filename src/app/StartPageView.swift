import UIKit

final class StartPageView: UIView {
    var onOpenURL: ((String) -> Void)?
    var onTapSearch: (() -> Void)?
    var onOpenBookmarks: (() -> Void)?
    var onOpenUserscripts: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onUnfavoriteBookmark: ((BookmarkNode) -> Void)?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let spacePill = UIView()
    private let spaceIcon = UIImageView()
    private let spaceLabel = UILabel()
    private let searchBtn = UIControl()
    private let favGridStack = UIStackView()
    private let recentListStack = UIStackView()
    private let recentHeaderLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .systemGroupedBackground
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        let orbTop = UIView()
        orbTop.translatesAutoresizingMaskIntoConstraints = false
        orbTop.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.08)
        orbTop.layer.cornerRadius = 120
        orbTop.isUserInteractionEnabled = false
        addSubview(orbTop)

        let orbBottom = UIView()
        orbBottom.translatesAutoresizingMaskIntoConstraints = false
        orbBottom.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.07)
        orbBottom.layer.cornerRadius = 130
        orbBottom.isUserInteractionEnabled = false
        addSubview(orbBottom)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 18
        scrollView.addSubview(contentStack)

        // Header: Brand + Current Space Pill + Zero Memory Tag
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 10

        let logoAvatar = JBSquircleAvatarView(frame: .zero)
        logoAvatar.configureWithSymbol(
            "safari.fill",
            topColor: UIColor(red: 0.12, green: 0.46, blue: 0.96, alpha: 1.0),
            bottomColor: UIColor(red: 0.08, green: 0.72, blue: 0.76, alpha: 1.0),
            pointSize: 19
        )
        NSLayoutConstraint.activate([
            logoAvatar.widthAnchor.constraint(equalToConstant: 40),
            logoAvatar.heightAnchor.constraint(equalToConstant: 40)
        ])

        let titleCol = UIStackView()
        titleCol.axis = .vertical
        titleCol.spacing = 2
        let brandLbl = UILabel()
        brandLbl.text = "JetBrowser"
        brandLbl.font = .systemFont(ofSize: 22, weight: .bold)
        let subLbl = UILabel()
        subLbl.text = "原生零内存起始页 · 0 MB 网页占用"
        subLbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        subLbl.textColor = .secondaryLabel
        titleCol.addArrangedSubview(brandLbl)
        titleCol.addArrangedSubview(subLbl)

        spacePill.translatesAutoresizingMaskIntoConstraints = false
        spacePill.layer.cornerRadius = 11
        spacePill.layer.cornerCurve = .continuous
        spacePill.layer.borderWidth = 1.0 / UIScreen.main.scale

        spaceIcon.translatesAutoresizingMaskIntoConstraints = false
        spaceIcon.contentMode = .scaleAspectFit
        spaceLabel.translatesAutoresizingMaskIntoConstraints = false
        spaceLabel.font = .systemFont(ofSize: 11.5, weight: .bold)
        let spStack = UIStackView(arrangedSubviews: [spaceIcon, spaceLabel])
        spStack.translatesAutoresizingMaskIntoConstraints = false
        spStack.axis = .horizontal
        spStack.spacing = 4
        spStack.alignment = .center
        spacePill.addSubview(spStack)
        NSLayoutConstraint.activate([
            spaceIcon.widthAnchor.constraint(equalToConstant: 13),
            spaceIcon.heightAnchor.constraint(equalToConstant: 13),
            spStack.topAnchor.constraint(equalTo: spacePill.topAnchor, constant: 5),
            spStack.bottomAnchor.constraint(equalTo: spacePill.bottomAnchor, constant: -5),
            spStack.leadingAnchor.constraint(equalTo: spacePill.leadingAnchor, constant: 9),
            spStack.trailingAnchor.constraint(equalTo: spacePill.trailingAnchor, constant: -9)
        ])

        headerRow.addArrangedSubview(logoAvatar)
        headerRow.addArrangedSubview(titleCol)
        headerRow.addArrangedSubview(UIView())
        headerRow.addArrangedSubview(spacePill)
        contentStack.addArrangedSubview(headerRow)

        // Quick Search Bar Entry
        searchBtn.translatesAutoresizingMaskIntoConstraints = false
        searchBtn.backgroundColor = .secondarySystemGroupedBackground
        searchBtn.layer.cornerRadius = 16
        searchBtn.layer.cornerCurve = .continuous
        searchBtn.layer.borderWidth = 1.0 / UIScreen.main.scale
        searchBtn.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        searchBtn.addTarget(self, action: #selector(searchTapped), for: .touchUpInside)

        let searchIcon = UIImageView(image: UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
        searchIcon.tintColor = .systemBlue
        let searchTitle = UILabel()
        searchTitle.text = "搜索或输入网址…"
        searchTitle.font = .systemFont(ofSize: 15, weight: .medium)
        searchTitle.textColor = .secondaryLabel
        let searchRow = UIStackView(arrangedSubviews: [searchIcon, searchTitle, UIView()])
        searchRow.translatesAutoresizingMaskIntoConstraints = false
        searchRow.axis = .horizontal
        searchRow.spacing = 10
        searchRow.alignment = .center
        searchRow.isUserInteractionEnabled = false
        searchBtn.addSubview(searchRow)
        NSLayoutConstraint.activate([
            searchBtn.heightAnchor.constraint(equalToConstant: 48),
            searchRow.leadingAnchor.constraint(equalTo: searchBtn.leadingAnchor, constant: 15),
            searchRow.trailingAnchor.constraint(equalTo: searchBtn.trailingAnchor, constant: -15),
            searchRow.centerYAnchor.constraint(equalTo: searchBtn.centerYAnchor)
        ])
        contentStack.addArrangedSubview(searchBtn)

        // Favorites Grid Section
        let favHeader = UILabel()
        favHeader.text = "常用收藏"
        favHeader.font = .systemFont(ofSize: 14, weight: .bold)
        favHeader.textColor = .secondaryLabel
        contentStack.addArrangedSubview(favHeader)

        favGridStack.axis = .vertical
        favGridStack.spacing = 14
        contentStack.addArrangedSubview(favGridStack)

        // Quick Utility Chips Row
        let toolsRow = UIStackView()
        toolsRow.axis = .horizontal
        toolsRow.distribution = .fillEqually
        toolsRow.spacing = 9
        toolsRow.addArrangedSubview(makeQuickTile(symbol: "bookmark.fill", title: "书签同步", tint: .systemBlue, action: #selector(bookmarksTapped)))
        toolsRow.addArrangedSubview(makeQuickTile(symbol: "terminal", title: "油猴脚本", tint: .systemPurple, action: #selector(scriptsTapped)))
        toolsRow.addArrangedSubview(makeQuickTile(symbol: "clock", title: "历史下载", tint: .systemTeal, action: #selector(historyTapped)))
        toolsRow.addArrangedSubview(makeQuickTile(symbol: "slider.horizontal.3", title: "浏览器设置", tint: .systemIndigo, action: #selector(settingsTapped)))
        contentStack.addArrangedSubview(toolsRow)

        // Recent Bookmarks Section
        recentHeaderLabel.text = "最近同步书签"
        recentHeaderLabel.font = .systemFont(ofSize: 14, weight: .bold)
        recentHeaderLabel.textColor = .secondaryLabel
        contentStack.addArrangedSubview(recentHeaderLabel)

        recentListStack.axis = .vertical
        recentListStack.spacing = 0
        recentListStack.backgroundColor = .secondarySystemGroupedBackground
        recentListStack.layer.cornerRadius = 16
        recentListStack.layer.cornerCurve = .continuous
        recentListStack.clipsToBounds = true
        contentStack.addArrangedSubview(recentListStack)

        NSLayoutConstraint.activate([
            orbTop.widthAnchor.constraint(equalToConstant: 240),
            orbTop.heightAnchor.constraint(equalToConstant: 240),
            orbTop.topAnchor.constraint(equalTo: topAnchor, constant: -60),
            orbTop.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -60),

            orbBottom.widthAnchor.constraint(equalToConstant: 260),
            orbBottom.heightAnchor.constraint(equalToConstant: 260),
            orbBottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 60),
            orbBottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 70),

            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 22),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 18),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -18),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -36),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -36)
        ])
    }

    private func makeQuickTile(symbol: String, title: String, tint: UIColor, action: Selector) -> UIControl {
        let ctrl = UIControl()
        ctrl.backgroundColor = .secondarySystemGroupedBackground
        ctrl.layer.cornerRadius = 14
        ctrl.layer.cornerCurve = .continuous
        ctrl.addTarget(self, action: action, for: .touchUpInside)

        let role = JBGlassPalette.role(for: tint)
        let iv = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
        iv.tintColor = JBGlassPalette.foreground(for: role)
        iv.contentMode = .scaleAspectFit
        iv.isUserInteractionEnabled = false

        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 11.5, weight: .semibold)
        lbl.textColor = .label
        lbl.textAlignment = .center
        lbl.isUserInteractionEnabled = false

        let st = UIStackView(arrangedSubviews: [iv, lbl])
        st.translatesAutoresizingMaskIntoConstraints = false
        st.axis = .vertical
        st.alignment = .center
        st.spacing = 5
        st.isUserInteractionEnabled = false
        ctrl.addSubview(st)
        NSLayoutConstraint.activate([
            ctrl.heightAnchor.constraint(equalToConstant: 64),
            st.centerXAnchor.constraint(equalTo: ctrl.centerXAnchor),
            st.centerYAnchor.constraint(equalTo: ctrl.centerYAnchor)
        ])
        return ctrl
    }

    func refresh(space: BrowserSpace, favorites: [BookmarkNode], recentBookmarks: [BookmarkNode]) {
        let tint: UIColor
        switch space {
        case .defaultSpace: tint = .systemBlue
        case .profile1: tint = .systemTeal
        case .profile2: tint = .systemIndigo
        case .incognito: tint = .systemPurple
        }
        let role = JBGlassPalette.role(for: tint)
        let fg = JBGlassPalette.foreground(for: role)
        spacePill.backgroundColor = JBGlassPalette.chipFill(for: role)
        spacePill.layer.borderColor = JBGlassPalette.chipBorder(for: role).cgColor
        spaceIcon.image = UIImage(systemName: space.symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        spaceIcon.tintColor = fg
        spaceLabel.text = space.fullTitle
        spaceLabel.textColor = fg

        for v in favGridStack.arrangedSubviews {
            favGridStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let displayFavs = Array(favorites.prefix(12))
        if displayFavs.isEmpty {
            let emptyFav = UILabel()
            emptyFav.text = "暂无起始页收藏，可在浏览任意网页时点击菜单「收藏到起始页」或从 Safari 导入书签。"
            emptyFav.font = .systemFont(ofSize: 12.5)
            emptyFav.textColor = .secondaryLabel
            emptyFav.numberOfLines = 0
            favGridStack.addArrangedSubview(emptyFav)
        } else {
            let columns = 4
            var idx = 0
            while idx < displayFavs.count {
                let row = UIStackView()
                row.axis = .horizontal
                row.distribution = .fillEqually
                row.spacing = 10
                for c in 0..<columns {
                    let pos = idx + c
                    if pos < displayFavs.count {
                        row.addArrangedSubview(makeFavoriteTile(displayFavs[pos]))
                    } else {
                        row.addArrangedSubview(UIView())
                    }
                }
                favGridStack.addArrangedSubview(row)
                idx += columns
            }
        }

        for v in recentListStack.arrangedSubviews {
            recentListStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let recents = Array(recentBookmarks.prefix(6))
        recentHeaderLabel.isHidden = recents.isEmpty
        recentListStack.isHidden = recents.isEmpty
        for (i, node) in recents.enumerated() {
            recentListStack.addArrangedSubview(makeRecentRow(node, showSep: i < recents.count - 1))
        }
    }

    private func makeFavoriteTile(_ node: BookmarkNode) -> UIView {
        let btn = StartFavButton(node: node)
        btn.onTap = { [weak self] n in
            self?.onOpenURL?(n.urlString)
        }
        btn.onLongPress = { [weak self] n in
            self?.onUnfavoriteBookmark?(n)
        }
        return btn
    }

    private func makeRecentRow(_ node: BookmarkNode, showSep: Bool) -> UIView {
        let row = StartRecentRow(node: node, showSep: showSep)
        row.onTap = { [weak self] n in
            self?.onOpenURL?(n.urlString)
        }
        return row
    }

    @objc private func searchTapped() { onTapSearch?() }
    @objc private func bookmarksTapped() { onOpenBookmarks?() }
    @objc private func scriptsTapped() { onOpenUserscripts?() }
    @objc private func historyTapped() { onOpenHistory?() }
    @objc private func settingsTapped() { onOpenSettings?() }
}

private final class StartFavButton: UIControl {
    let node: BookmarkNode
    var onTap: ((BookmarkNode) -> Void)?
    var onLongPress: ((BookmarkNode) -> Void)?

    init(node: BookmarkNode) {
        self.node = node
        super.init(frame: .zero)

        let avatar = JBSquircleAvatarView(frame: .zero)
        avatar.configureWithTitle(node.title, fontSize: 19)
        avatar.isUserInteractionEnabled = false

        let lbl = UILabel()
        lbl.text = node.title
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = .label
        lbl.textAlignment = .center
        lbl.lineBreakMode = .byTruncatingTail
        lbl.isUserInteractionEnabled = false

        let stack = UIStackView(arrangedSubviews: [avatar, lbl])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 6
        stack.isUserInteractionEnabled = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 52),
            avatar.heightAnchor.constraint(equalToConstant: 52),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLP(_:)))
        lp.minimumPressDuration = 0.45
        addGestureRecognizer(lp)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
                self.alpha = self.isHighlighted ? 0.78 : 1.0
            }
        }
    }

    @objc private func handleTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTap?(node)
    }

    @objc private func handleLP(_ gr: UILongPressGestureRecognizer) {
        if gr.state == .began {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onLongPress?(node)
        }
    }
}

private final class StartRecentRow: UIControl {
    let node: BookmarkNode
    var onTap: ((BookmarkNode) -> Void)?

    init(node: BookmarkNode, showSep: Bool) {
        self.node = node
        super.init(frame: .zero)

        let avatar = JBSquircleAvatarView(frame: .zero)
        avatar.configureWithTitle(node.title, fontSize: 13)
        avatar.isUserInteractionEnabled = false

        let titleLbl = UILabel()
        titleLbl.text = node.title
        titleLbl.font = .systemFont(ofSize: 14.5, weight: .semibold)
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isUserInteractionEnabled = false

        let hostLbl = UILabel()
        hostLbl.text = JBURLHelper.displayHost(node.urlString)
        hostLbl.font = .systemFont(ofSize: 11.5)
        hostLbl.textColor = .secondaryLabel
        hostLbl.lineBreakMode = .byTruncatingTail
        hostLbl.isUserInteractionEnabled = false

        let textCol = UIStackView(arrangedSubviews: [titleLbl, hostLbl])
        textCol.translatesAutoresizingMaskIntoConstraints = false
        textCol.axis = .vertical
        textCol.spacing = 2
        textCol.isUserInteractionEnabled = false

        addSubview(avatar)
        addSubview(textCol)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 54),
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 32),
            avatar.heightAnchor.constraint(equalToConstant: 32),

            textCol.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 11),
            textCol.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            textCol.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        if showSep {
            let sep = UIView()
            sep.translatesAutoresizingMaskIntoConstraints = false
            sep.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
            sep.isUserInteractionEnabled = false
            addSubview(sep)
            NSLayoutConstraint.activate([
                sep.leadingAnchor.constraint(equalTo: textCol.leadingAnchor),
                sep.trailingAnchor.constraint(equalTo: trailingAnchor),
                sep.bottomAnchor.constraint(equalTo: bottomAnchor),
                sep.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale)
            ])
        }

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? UIColor.tertiarySystemFill.withAlphaComponent(0.6) : .clear
        }
    }

    @objc private func handleTap() {
        onTap?(node)
    }
}
