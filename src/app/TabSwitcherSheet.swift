import UIKit

// MARK: - JetWeb Specular Single-Line Action Pill Control (Never Wraps Text)

private final class TabDockActionPill: UIControl {
    enum Style {
        case glassSecondary(JBGlassPalette.SemanticRole)
        case primaryAccent(isIncognito: Bool)
    }

    private let gradientLayer = CAGradientLayer()
    private let contentStack = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var currentStyle: Style

    init(
        symbol: String,
        title: String,
        style: Style,
        height: CGFloat = 40,
        horizontalPadding: CGFloat = 13,
        hugTightly: Bool = true
    ) {
        self.currentStyle = style
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = height * 0.5
        layer.cornerCurve = .continuous

        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        gradientLayer.cornerRadius = height * 0.5
        gradientLayer.cornerCurve = .continuous
        layer.insertSublayer(gradientLayer, at: 0)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byClipping
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .horizontal
        contentStack.alignment = .center
        contentStack.spacing = 5.5
        contentStack.isUserInteractionEnabled = false
        contentStack.addArrangedSubview(iconView)
        contentStack.addArrangedSubview(titleLabel)
        addSubview(contentStack)

        let hugPrio = UILayoutPriority(hugTightly ? 995 : 250)
        let centerLead = contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: horizontalPadding)
        let centerTrail = contentStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -horizontalPadding)
        let tightLead = contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding)
        tightLead.priority = hugPrio
        let tightTrail = contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding)
        tightTrail.priority = hugPrio

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            contentStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            centerLead,
            centerTrail,
            tightLead,
            tightTrail
        ])

        setSymbol(symbol, style: style)
        applyStyle(style)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setSymbol(_ symbol: String, style: Style) {
        let pt: CGFloat
        let wt: UIImage.SymbolWeight
        switch style {
        case .glassSecondary:
            pt = 12.0
            wt = .semibold
        case .primaryAccent:
            pt = 13.0
            wt = .bold
        }
        iconView.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: pt, weight: wt)
        )
    }

    func applyStyle(_ style: Style) {
        self.currentStyle = style
        switch style {
        case .glassSecondary(let role):
            gradientLayer.isHidden = true
            backgroundColor = JBGlassPalette.pillBackground(for: role)
            let fg = JBGlassPalette.foreground(for: role)
            iconView.tintColor = fg
            titleLabel.textColor = fg
            titleLabel.font = .systemFont(ofSize: 13.0, weight: .semibold)
            layer.borderWidth = 1.0 / UIScreen.main.scale
            layer.borderColor = JBGlassPalette.chipBorder(for: role).cgColor
            layer.shadowOpacity = 0

        case .primaryAccent(let isIncognito):
            gradientLayer.isHidden = false
            backgroundColor = .clear
            if isIncognito {
                gradientLayer.colors = [
                    UIColor(red: 0.58, green: 0.29, blue: 0.96, alpha: 1.0).cgColor,
                    UIColor(red: 0.43, green: 0.17, blue: 0.88, alpha: 1.0).cgColor
                ]
                layer.shadowColor = UIColor.systemPurple.cgColor
            } else {
                gradientLayer.colors = [
                    UIColor(red: 0.15, green: 0.50, blue: 0.98, alpha: 1.0).cgColor,
                    UIColor(red: 0.09, green: 0.35, blue: 0.92, alpha: 1.0).cgColor
                ]
                layer.shadowColor = UIColor.systemBlue.cgColor
            }
            iconView.tintColor = .white
            titleLabel.textColor = .white
            titleLabel.font = .systemFont(ofSize: 14.0, weight: .bold)
            layer.borderWidth = 1.0 / UIScreen.main.scale
            layer.borderColor = UIColor.white.withAlphaComponent(0.30).cgColor
            layer.shadowOpacity = 0.24
            layer.shadowRadius = 8
            layer.shadowOffset = CGSize(width: 0, height: 3)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        gradientLayer.cornerRadius = bounds.height * 0.5
        CATransaction.commit()
        layer.cornerRadius = bounds.height * 0.5
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyStyle(currentStyle)
    }

    override var isHighlighted: Bool {
        didSet {
            let targetTransform: CGAffineTransform = isHighlighted
                ? CGAffineTransform(scaleX: 0.95, y: 0.95)
                : .identity
            let targetAlpha: CGFloat = isHighlighted ? 0.86 : 1.0
            UIView.animate(
                withDuration: isHighlighted ? 0.10 : 0.24,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.5,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.transform = targetTransform
                self.alpha = targetAlpha
            }
        }
    }
}

// MARK: - Specular Glass Tab Card Cell

final class TabCardCell: UICollectionViewCell {
    static let reuseID = "TabCardCell"

    var onTapClose: (() -> Void)?

    private let shadowContainer = UIView()
    private let cardView = UIView()
    private let avatar = JBSquircleAvatarView(frame: .zero)
    private let titleLabel = UILabel()
    private let domainLabel = UILabel()
    private let pinBadge = UIView()
    private let pinIcon = UIImageView()
    private let statusPill = UIView()
    private let statusLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    private var lastIsSelected = false
    private var lastIsIncognito = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupCell()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupCell() {
        shadowContainer.translatesAutoresizingMaskIntoConstraints = false
        shadowContainer.backgroundColor = .clear
        shadowContainer.layer.shadowColor = UIColor.black.cgColor
        shadowContainer.layer.shadowRadius = 10
        shadowContainer.layer.shadowOffset = CGSize(width: 0, height: 4)
        contentView.addSubview(shadowContainer)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = UIColor { tc in
            tc.userInterfaceStyle == .dark
                ? UIColor(red: 0.10, green: 0.12, blue: 0.17, alpha: 0.94)
                : UIColor(white: 1.0, alpha: 0.96)
        }
        cardView.layer.cornerRadius = 20
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        shadowContainer.addSubview(cardView)

        cardView.addSubview(avatar)

        pinBadge.translatesAutoresizingMaskIntoConstraints = false
        pinBadge.backgroundColor = JBGlassPalette.pillBackground(for: .amber)
        pinBadge.layer.cornerRadius = 12
        pinBadge.layer.cornerCurve = .continuous
        pinBadge.layer.borderWidth = 1.0 / UIScreen.main.scale
        pinBadge.layer.borderColor = JBGlassPalette.chipBorder(for: .amber).cgColor
        pinBadge.isHidden = true
        cardView.addSubview(pinBadge)

        pinIcon.translatesAutoresizingMaskIntoConstraints = false
        pinIcon.image = UIImage(
            systemName: "pin.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        )
        pinIcon.tintColor = JBGlassPalette.foreground(for: .amber)
        pinBadge.addSubview(pinIcon)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.85)
        closeButton.layer.cornerRadius = 12
        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)),
            for: .normal
        )
        closeButton.tintColor = .secondaryLabel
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
        statusPill.layer.cornerRadius = 7.5
        statusPill.layer.cornerCurve = .continuous
        statusPill.layer.borderWidth = 1.0 / UIScreen.main.scale
        cardView.addSubview(statusPill)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        statusPill.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            shadowContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            shadowContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shadowContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            shadowContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            cardView.topAnchor.constraint(equalTo: shadowContainer.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: shadowContainer.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: shadowContainer.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: shadowContainer.bottomAnchor),

            avatar.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            avatar.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            avatar.widthAnchor.constraint(equalToConstant: 34),
            avatar.heightAnchor.constraint(equalToConstant: 34),

            closeButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 11),
            closeButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -11),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            pinBadge.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            pinBadge.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -11),
            pinBadge.widthAnchor.constraint(equalToConstant: 24),
            pinBadge.heightAnchor.constraint(equalToConstant: 24),

            pinIcon.centerXAnchor.constraint(equalTo: pinBadge.centerXAnchor),
            pinIcon.centerYAnchor.constraint(equalTo: pinBadge.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            domainLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3.5),
            domainLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            domainLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            statusPill.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            statusPill.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -11),

            statusLabel.topAnchor.constraint(equalTo: statusPill.topAnchor, constant: 3),
            statusLabel.bottomAnchor.constraint(equalTo: statusPill.bottomAnchor, constant: -3),
            statusLabel.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 7.5),
            statusLabel.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -7.5)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if shadowContainer.bounds.width > 0 {
            shadowContainer.layer.shadowPath = UIBezierPath(
                roundedRect: shadowContainer.bounds,
                cornerRadius: 20
            ).cgPath
        }
    }

    func configure(tab: TabItem, isSelected: Bool, isLiveLoaded: Bool) {
        self.lastIsSelected = isSelected
        self.lastIsIncognito = tab.space.isIncognito

        let domain = tab.isStartPage ? "原生起始页" : JBURLHelper.displayDomain(tab.urlString)
        titleLabel.text = tab.title.isEmpty ? domain : tab.title
        domainLabel.text = domain
        pinBadge.isHidden = !tab.isPinned
        closeButton.isHidden = tab.isPinned

        let statusRole: JBGlassPalette.SemanticRole
        if tab.isStartPage {
            avatar.configureWithSymbol(
                "sparkles",
                topColor: UIColor(red: 0.14, green: 0.52, blue: 0.96, alpha: 1.0),
                bottomColor: UIColor(red: 0.10, green: 0.72, blue: 0.90, alpha: 1.0),
                pointSize: 15
            )
            statusRole = .emerald
            statusLabel.text = "0 MB 原生页"
        } else {
            avatar.configureWithTitle(titleLabel.text ?? "W", seedKey: domain, fontSize: 15)
            if tab.isHibernated || !isLiveLoaded {
                statusRole = .amber
                statusLabel.text = "已脱水 · 0 MB"
            } else {
                statusRole = tab.space.isIncognito ? .purple : .cobalt
                statusLabel.text = "活跃驻留"
            }
        }

        statusPill.backgroundColor = JBGlassPalette.pillBackground(for: statusRole)
        statusLabel.textColor = JBGlassPalette.foreground(for: statusRole)
        statusPill.layer.borderColor = JBGlassPalette.chipBorder(for: statusRole).cgColor

        updateCardBorderAndShadow()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateCardBorderAndShadow()
    }

    private func updateCardBorderAndShadow() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let accent: UIColor = lastIsIncognito ? .systemPurple : .systemBlue
        if lastIsSelected {
            cardView.layer.borderWidth = 2.0
            cardView.layer.borderColor = accent.cgColor
            shadowContainer.layer.shadowColor = accent.cgColor
            shadowContainer.layer.shadowOpacity = isDark ? 0.28 : 0.16
        } else {
            cardView.layer.borderWidth = 1.0 / UIScreen.main.scale
            cardView.layer.borderColor = isDark
                ? UIColor.white.withAlphaComponent(0.11).cgColor
                : UIColor.black.withAlphaComponent(0.07).cgColor
            shadowContainer.layer.shadowColor = UIColor.black.cgColor
            shadowContainer.layer.shadowOpacity = isDark ? 0.24 : 0.05
        }
    }

    @objc private func closeTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapClose?()
    }
}

// MARK: - Multi-Space & Incognito Two-Column Tab Switcher Sheet (JetWeb Specular Glass Edition)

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

    private let ambientGlowLayer = CAGradientLayer()
    private let spaceAvatar = JBSquircleAvatarView(frame: .zero)
    private let countBadgeView = UIView()
    private let countBadgeLabel = UILabel()
    private let segmented = UISegmentedControl(items: BrowserSpace.allCases.map { $0.shortTitle })
    private let spaceHintLabel = UILabel()
    private var wipeIncognitoPill: TabDockActionPill!
    private var collectionView: UICollectionView!

    private let dockShadowWrap = UIView()
    private let dockBlurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private var dehydratePill: TabDockActionPill!
    private var newTabPill: TabDockActionPill!
    private var clearPill: TabDockActionPill!

    init(initialSpace: BrowserSpace) {
        self.activeSpace = initialSpace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { tc in
            tc.userInterfaceStyle == .dark
                ? UIColor(red: 0.055, green: 0.067, blue: 0.098, alpha: 1.0)
                : UIColor(red: 0.949, green: 0.961, blue: 0.984, alpha: 1.0)
        }
        setupAmbientGlow()
        buildLayout()
        reloadSpaceTabs()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sheetPresentationController?.preferredCornerRadius = 28
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientGlowLayer.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 180)
        CATransaction.commit()

        if dockShadowWrap.bounds.width > 0 {
            dockShadowWrap.layer.shadowPath = UIBezierPath(
                roundedRect: dockShadowWrap.bounds,
                cornerRadius: 29
            ).cgPath
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateDockSpecularBorder()
        updateSpaceThemeChrome()
    }

    private func setupAmbientGlow() {
        ambientGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        ambientGlowLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        view.layer.insertSublayer(ambientGlowLayer, at: 0)
    }

    private func buildLayout() {
        let headerStack = UIStackView()
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.axis = .vertical
        headerStack.spacing = 10
        view.addSubview(headerStack)

        // 1. Top Header Bar (Avatar + Title + Count Pill + Wipe Incognito + Circular Close)
        let topBar = UIView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(spaceAvatar)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "多空间标签管理"
        titleLabel.font = .systemFont(ofSize: 17.5, weight: .bold)
        titleLabel.textColor = .label
        topBar.addSubview(titleLabel)

        countBadgeView.translatesAutoresizingMaskIntoConstraints = false
        countBadgeView.layer.cornerRadius = 9
        countBadgeView.layer.cornerCurve = .continuous
        countBadgeView.layer.borderWidth = 1.0 / UIScreen.main.scale
        topBar.addSubview(countBadgeView)

        countBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        countBadgeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        countBadgeView.addSubview(countBadgeLabel)

        wipeIncognitoPill = TabDockActionPill(
            symbol: "flame.fill",
            title: "销毁无痕",
            style: .glassSecondary(.purple),
            height: 30,
            horizontalPadding: 10
        )
        wipeIncognitoPill.addTarget(self, action: #selector(wipeIncognitoTapped), for: .touchUpInside)
        topBar.addSubview(wipeIncognitoPill)

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.9)
        closeBtn.layer.cornerRadius = 15
        closeBtn.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)),
            for: .normal
        )
        closeBtn.tintColor = .secondaryLabel
        closeBtn.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        topBar.addSubview(closeBtn)

        NSLayoutConstraint.activate([
            topBar.heightAnchor.constraint(equalToConstant: 36),

            spaceAvatar.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            spaceAvatar.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            spaceAvatar.widthAnchor.constraint(equalToConstant: 34),
            spaceAvatar.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.leadingAnchor.constraint(equalTo: spaceAvatar.trailingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            countBadgeView.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 7),
            countBadgeView.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            countBadgeView.heightAnchor.constraint(equalToConstant: 19),

            countBadgeLabel.leadingAnchor.constraint(equalTo: countBadgeView.leadingAnchor, constant: 6.5),
            countBadgeLabel.trailingAnchor.constraint(equalTo: countBadgeView.trailingAnchor, constant: -6.5),
            countBadgeLabel.centerYAnchor.constraint(equalTo: countBadgeView.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            closeBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 30),
            closeBtn.heightAnchor.constraint(equalToConstant: 30),

            wipeIncognitoPill.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -8),
            wipeIncognitoPill.centerYAnchor.constraint(equalTo: topBar.centerYAnchor)
        ])
        headerStack.addArrangedSubview(topBar)

        // 2. Segmented Space Switcher + Caption
        if let idx = BrowserSpace.allCases.firstIndex(of: activeSpace) {
            segmented.selectedSegmentIndex = idx
        }
        segmented.addTarget(self, action: #selector(spaceSegmentChanged), for: .valueChanged)
        headerStack.addArrangedSubview(segmented)

        spaceHintLabel.font = .systemFont(ofSize: 12, weight: .medium)
        spaceHintLabel.textColor = .secondaryLabel
        spaceHintLabel.numberOfLines = 2
        headerStack.addArrangedSubview(spaceHintLabel)

        // 3. Two-Column Card Grid (scrolls cleanly underneath floating specular dock)
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 6, left: 16, bottom: 16, right: 16)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 104, right: 0)
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: 96, right: 0)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(TabCardCell.self, forCellWithReuseIdentifier: TabCardCell.reuseID)
        view.addSubview(collectionView)

        // 4. Floating Specular Frosted-Glass Bottom Action Dock (JetWeb Design Language)
        dockShadowWrap.translatesAutoresizingMaskIntoConstraints = false
        dockShadowWrap.backgroundColor = .clear
        dockShadowWrap.layer.shadowColor = UIColor.black.cgColor
        dockShadowWrap.layer.shadowOpacity = 0.14
        dockShadowWrap.layer.shadowRadius = 16
        dockShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 6)
        view.addSubview(dockShadowWrap)

        dockBlurView.translatesAutoresizingMaskIntoConstraints = false
        dockBlurView.layer.cornerRadius = 29
        dockBlurView.layer.cornerCurve = .continuous
        dockBlurView.clipsToBounds = true
        dockShadowWrap.addSubview(dockBlurView)

        dehydratePill = TabDockActionPill(
            symbol: "moon.zzz.fill",
            title: "脱水休眠",
            style: .glassSecondary(.indigo),
            height: 42,
            horizontalPadding: 13
        )
        dehydratePill.setContentHuggingPriority(.required, for: .horizontal)
        dehydratePill.addTarget(self, action: #selector(dehydrateAllTapped), for: .touchUpInside)

        newTabPill = TabDockActionPill(
            symbol: "plus",
            title: "新建标签",
            style: .primaryAccent(isIncognito: activeSpace.isIncognito),
            height: 42,
            horizontalPadding: 16,
            hugTightly: false
        )
        newTabPill.setContentHuggingPriority(.defaultLow, for: .horizontal)
        newTabPill.addTarget(self, action: #selector(newTabTapped), for: .touchUpInside)

        clearPill = TabDockActionPill(
            symbol: "trash",
            title: "关非固定",
            style: .glassSecondary(.crimson),
            height: 42,
            horizontalPadding: 13
        )
        clearPill.setContentHuggingPriority(.required, for: .horizontal)
        clearPill.addTarget(self, action: #selector(closeUnpinnedTapped), for: .touchUpInside)

        let dockStack = UIStackView(arrangedSubviews: [dehydratePill, newTabPill, clearPill])
        dockStack.translatesAutoresizingMaskIntoConstraints = false
        dockStack.axis = .horizontal
        dockStack.alignment = .center
        dockStack.distribution = .fill
        dockStack.spacing = 8
        dockBlurView.contentView.addSubview(dockStack)

        let dockLead = dockShadowWrap.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16)
        dockLead.priority = UILayoutPriority(999)
        let dockTrail = dockShadowWrap.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        dockTrail.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            collectionView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            dockShadowWrap.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dockLead,
            dockTrail,
            dockShadowWrap.widthAnchor.constraint(lessThanOrEqualToConstant: 430),
            dockShadowWrap.heightAnchor.constraint(equalToConstant: 58),
            dockShadowWrap.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),

            dockBlurView.topAnchor.constraint(equalTo: dockShadowWrap.topAnchor),
            dockBlurView.leadingAnchor.constraint(equalTo: dockShadowWrap.leadingAnchor),
            dockBlurView.trailingAnchor.constraint(equalTo: dockShadowWrap.trailingAnchor),
            dockBlurView.bottomAnchor.constraint(equalTo: dockShadowWrap.bottomAnchor),

            dockStack.leadingAnchor.constraint(equalTo: dockBlurView.contentView.leadingAnchor, constant: 8),
            dockStack.trailingAnchor.constraint(equalTo: dockBlurView.contentView.trailingAnchor, constant: -8),
            dockStack.centerYAnchor.constraint(equalTo: dockBlurView.contentView.centerYAnchor)
        ])

        updateDockSpecularBorder()
        updateSpaceThemeChrome()
    }

    private func updateDockSpecularBorder() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        dockBlurView.layer.borderWidth = 1.0 / UIScreen.main.scale
        dockBlurView.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.18 : 0.78).cgColor
    }

    private func updateSpaceThemeChrome() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let role: JBGlassPalette.SemanticRole
        let topGrad: UIColor
        let botGrad: UIColor

        switch activeSpace {
        case .standard:
            role = .cobalt
            topGrad = UIColor(red: 0.16, green: 0.50, blue: 0.98, alpha: 1.0)
            botGrad = UIColor(red: 0.12, green: 0.34, blue: 0.88, alpha: 1.0)
        case .persona1:
            role = .teal
            topGrad = UIColor(red: 0.08, green: 0.68, blue: 0.68, alpha: 1.0)
            botGrad = UIColor(red: 0.06, green: 0.46, blue: 0.72, alpha: 1.0)
        case .persona2:
            role = .indigo
            topGrad = UIColor(red: 0.38, green: 0.36, blue: 0.95, alpha: 1.0)
            botGrad = UIColor(red: 0.25, green: 0.22, blue: 0.82, alpha: 1.0)
        case .incognito:
            role = .purple
            topGrad = UIColor(red: 0.58, green: 0.29, blue: 0.96, alpha: 1.0)
            botGrad = UIColor(red: 0.40, green: 0.16, blue: 0.84, alpha: 1.0)
        }

        spaceAvatar.configureWithSymbol(activeSpace.symbolName, topColor: topGrad, bottomColor: botGrad, pointSize: 15)
        countBadgeView.backgroundColor = JBGlassPalette.pillBackground(for: role)
        countBadgeView.layer.borderColor = JBGlassPalette.chipBorder(for: role).cgColor
        countBadgeLabel.textColor = JBGlassPalette.foreground(for: role)

        ambientGlowLayer.colors = [
            topGrad.withAlphaComponent(isDark ? 0.16 : 0.09).cgColor,
            UIColor.clear.cgColor
        ]

        newTabPill?.applyStyle(.primaryAccent(isIncognito: activeSpace.isIncognito))
    }

    func reloadSpaceTabs() {
        spaceItems = tabsProvider?(activeSpace) ?? []
        wipeIncognitoPill?.isHidden = !activeSpace.isIncognito
        countBadgeLabel.text = "\(spaceItems.count) 标签"
        updateSpaceThemeChrome()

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
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        activeSpace = BrowserSpace.allCases[idx]
        onSwitchSpace?(activeSpace)
        reloadSpaceTabs()
    }

    @objc private func newTabTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onCreateNewTabInSpace?(activeSpace)
        dismiss(animated: true)
    }

    @objc private func dehydrateAllTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDehydrateAllBackground?()
        reloadSpaceTabs()
        JBToastBanner.show(
            in: view,
            message: "已将后台非活跃标签无损脱水，释放 WebKit 进程内存",
            symbol: "moon.zzz.fill",
            tint: .systemIndigo
        )
    }

    @objc private func closeUnpinnedTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let unpinnedCount = spaceItems.filter { !$0.isPinned }.count
        onCloseAllUnpinnedInSpace?(activeSpace)
        reloadSpaceTabs()
        JBToastBanner.show(
            in: view,
            message: unpinnedCount > 0 ? "已清理当前空间 \(unpinnedCount) 个非固定标签" : "当前空间没有可清理的非固定标签",
            symbol: "trash.fill",
            tint: .systemRed
        )
    }

    @objc private func wipeIncognitoTapped() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        onWipeIncognitoSpace?()
        reloadSpaceTabs()
        JBToastBanner.show(
            in: view,
            message: "已彻底销毁无痕空间内存沙盒与会话数据",
            symbol: "flame.fill",
            tint: .systemPurple
        )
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
        return CGSize(width: colW, height: 148)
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
