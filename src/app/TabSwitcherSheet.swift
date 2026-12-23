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

// MARK: - Safari-Style Portrait Webpage Preview Tab Card Cell

final class TabCardCell: UICollectionViewCell, UIGestureRecognizerDelegate {
    static let reuseID = "TabCardCell"

    var onTapClose: (() -> Void)?
    var onTapQuickDehydrate: (() -> Void)?

    private let shadowContainer = UIView()
    private let cardView = UIView()

    // Top Safari Title Strip
    private let topStrip = UIView()
    private let miniAvatar = JBSquircleAvatarView(frame: .zero)
    private let titleLabel = UILabel()
    private let lockBadge = UIImageView()
    private let pinBadge = UIImageView()
    private let closeButton = UIButton(type: .system)
    private var titleTrailingToRightAction: NSLayoutConstraint!
    private var titleTrailingToLockBadge: NSLayoutConstraint!

    // Webpage Preview Viewport (Top-Aligned Retina Thumbnail or Clean Fallback Poster)
    let previewViewport = UIView()
    private let previewImageView = UIImageView()
    private var previewHeightConstraint: NSLayoutConstraint?

    private let placeholderStack = UIStackView()
    private let placeholderAvatar = JBSquircleAvatarView(frame: .zero)
    private let placeholderDomainLabel = UILabel()

    // Floating Frosted Memory Status Badge + 1-Tap Quick Dehydrate Button
    private let statusBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let quickDehydrateButton = UIButton(type: .system)
    private var statusBlurMaxTrailingToQuickDehydrate: NSLayoutConstraint!

    private static let defaultPreviewBackgroundColor = UIColor { tc in
        tc.userInterfaceStyle == .dark
            ? UIColor(red: 0.08, green: 0.095, blue: 0.135, alpha: 1.0)
            : UIColor(red: 0.935, green: 0.948, blue: 0.975, alpha: 1.0)
    }

    private var lastIsSelected = false
    private var lastIsIncognito = false
    private var isIncognitoPreviewMasked = false
    private var isPinnedCard = false
    private var isDismissingBySwipe = false
    private var swipePanRecognizer: UIPanGestureRecognizer!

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
        shadowContainer.layer.shadowRadius = 11
        shadowContainer.layer.shadowOffset = CGSize(width: 0, height: 4)
        contentView.addSubview(shadowContainer)

        let swipePan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipePan(_:)))
        swipePan.delegate = self
        swipePan.cancelsTouchesInView = true
        contentView.addGestureRecognizer(swipePan)
        swipePanRecognizer = swipePan

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = UIColor { tc in
            tc.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 0.96)
                : UIColor(white: 1.0, alpha: 0.98)
        }
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        shadowContainer.addSubview(cardView)

        topStrip.translatesAutoresizingMaskIntoConstraints = false
        topStrip.backgroundColor = UIColor { tc in
            tc.userInterfaceStyle == .dark
                ? UIColor(red: 0.13, green: 0.15, blue: 0.21, alpha: 1.0)
                : UIColor(red: 0.965, green: 0.972, blue: 0.988, alpha: 1.0)
        }
        cardView.addSubview(topStrip)

        topStrip.addSubview(miniAvatar)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        topStrip.addSubview(titleLabel)

        lockBadge.translatesAutoresizingMaskIntoConstraints = false
        lockBadge.image = UIImage(
            systemName: "lock.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        )
        lockBadge.tintColor = .systemTeal
        lockBadge.contentMode = .scaleAspectFit
        lockBadge.isHidden = true
        topStrip.addSubview(lockBadge)

        pinBadge.translatesAutoresizingMaskIntoConstraints = false
        pinBadge.image = UIImage(
            systemName: "pin.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        )
        pinBadge.tintColor = .systemOrange
        pinBadge.contentMode = .scaleAspectFit
        pinBadge.isHidden = true
        topStrip.addSubview(pinBadge)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.9)
        closeButton.layer.cornerRadius = 10.5
        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)),
            for: .normal
        )
        closeButton.tintColor = .secondaryLabel
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        topStrip.addSubview(closeButton)

        previewViewport.translatesAutoresizingMaskIntoConstraints = false
        previewViewport.clipsToBounds = true
        previewViewport.backgroundColor = Self.defaultPreviewBackgroundColor
        cardView.addSubview(previewViewport)

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.contentMode = .scaleAspectFill
        previewImageView.clipsToBounds = true
        previewViewport.addSubview(previewImageView)

        placeholderAvatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholderAvatar.widthAnchor.constraint(equalToConstant: 42),
            placeholderAvatar.heightAnchor.constraint(equalToConstant: 42)
        ])

        placeholderDomainLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderDomainLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        placeholderDomainLabel.textColor = .secondaryLabel
        placeholderDomainLabel.textAlignment = .center
        placeholderDomainLabel.numberOfLines = 2

        placeholderStack.translatesAutoresizingMaskIntoConstraints = false
        placeholderStack.axis = .vertical
        placeholderStack.alignment = .center
        placeholderStack.spacing = 8
        placeholderStack.isUserInteractionEnabled = false
        placeholderStack.addArrangedSubview(placeholderAvatar)
        placeholderStack.addArrangedSubview(placeholderDomainLabel)
        previewViewport.addSubview(placeholderStack)

        statusBlur.translatesAutoresizingMaskIntoConstraints = false
        statusBlur.layer.cornerRadius = 9
        statusBlur.layer.cornerCurve = .continuous
        statusBlur.clipsToBounds = true
        statusBlur.isUserInteractionEnabled = false
        previewViewport.addSubview(statusBlur)

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = 3
        statusBlur.contentView.addSubview(statusDot)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        statusLabel.textColor = .label
        statusLabel.lineBreakMode = .byTruncatingTail
        statusBlur.contentView.addSubview(statusLabel)

        quickDehydrateButton.translatesAutoresizingMaskIntoConstraints = false
        quickDehydrateButton.backgroundColor = UIColor.systemIndigo.withAlphaComponent(0.86)
        quickDehydrateButton.layer.cornerRadius = 11
        quickDehydrateButton.layer.cornerCurve = .continuous
        quickDehydrateButton.setImage(
            UIImage(systemName: "moon.zzz.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)),
            for: .normal
        )
        quickDehydrateButton.tintColor = .white
        quickDehydrateButton.addTarget(self, action: #selector(quickDehydrateTapped), for: .touchUpInside)
        previewViewport.addSubview(quickDehydrateButton)

        let sep = UIView()
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.backgroundColor = UIColor.separator.withAlphaComponent(0.28)
        cardView.addSubview(sep)
        let hairline = 1.0 / UIScreen.main.scale

        let initialImgH = previewImageView.heightAnchor.constraint(equalTo: previewViewport.heightAnchor)
        previewHeightConstraint = initialImgH
        titleTrailingToRightAction = titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4)
        titleTrailingToLockBadge = titleLabel.trailingAnchor.constraint(equalTo: lockBadge.leadingAnchor, constant: -4)
        statusBlurMaxTrailingToQuickDehydrate = statusBlur.trailingAnchor.constraint(lessThanOrEqualTo: quickDehydrateButton.leadingAnchor, constant: -6)

        NSLayoutConstraint.activate([
            shadowContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            shadowContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shadowContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            shadowContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            cardView.topAnchor.constraint(equalTo: shadowContainer.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: shadowContainer.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: shadowContainer.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: shadowContainer.bottomAnchor),

            topStrip.topAnchor.constraint(equalTo: cardView.topAnchor),
            topStrip.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            topStrip.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            topStrip.heightAnchor.constraint(equalToConstant: 31),

            miniAvatar.leadingAnchor.constraint(equalTo: topStrip.leadingAnchor, constant: 8),
            miniAvatar.centerYAnchor.constraint(equalTo: topStrip.centerYAnchor),
            miniAvatar.widthAnchor.constraint(equalToConstant: 18),
            miniAvatar.heightAnchor.constraint(equalToConstant: 18),

            closeButton.trailingAnchor.constraint(equalTo: topStrip.trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: topStrip.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 21),
            closeButton.heightAnchor.constraint(equalToConstant: 21),

            pinBadge.trailingAnchor.constraint(equalTo: topStrip.trailingAnchor, constant: -8),
            pinBadge.centerYAnchor.constraint(equalTo: topStrip.centerYAnchor),
            pinBadge.widthAnchor.constraint(equalToConstant: 15),
            pinBadge.heightAnchor.constraint(equalToConstant: 15),

            lockBadge.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
            lockBadge.centerYAnchor.constraint(equalTo: topStrip.centerYAnchor),
            lockBadge.widthAnchor.constraint(equalToConstant: 14),
            lockBadge.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: miniAvatar.trailingAnchor, constant: 5.5),
            titleTrailingToRightAction,
            titleLabel.centerYAnchor.constraint(equalTo: topStrip.centerYAnchor),

            sep.topAnchor.constraint(equalTo: topStrip.bottomAnchor),
            sep.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            sep.heightAnchor.constraint(equalToConstant: hairline),

            previewViewport.topAnchor.constraint(equalTo: sep.bottomAnchor),
            previewViewport.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            previewViewport.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            previewViewport.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            previewImageView.topAnchor.constraint(equalTo: previewViewport.topAnchor),
            previewImageView.leadingAnchor.constraint(equalTo: previewViewport.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: previewViewport.trailingAnchor),
            initialImgH,

            placeholderStack.centerXAnchor.constraint(equalTo: previewViewport.centerXAnchor),
            placeholderStack.centerYAnchor.constraint(equalTo: previewViewport.centerYAnchor, constant: -6),
            placeholderStack.leadingAnchor.constraint(greaterThanOrEqualTo: previewViewport.leadingAnchor, constant: 10),
            placeholderStack.trailingAnchor.constraint(lessThanOrEqualTo: previewViewport.trailingAnchor, constant: -10),

            statusBlur.leadingAnchor.constraint(equalTo: previewViewport.leadingAnchor, constant: 7),
            statusBlur.trailingAnchor.constraint(lessThanOrEqualTo: previewViewport.trailingAnchor, constant: -7),
            statusBlurMaxTrailingToQuickDehydrate,
            statusBlur.bottomAnchor.constraint(equalTo: previewViewport.bottomAnchor, constant: -7),
            statusBlur.heightAnchor.constraint(equalToConstant: 20),

            statusDot.leadingAnchor.constraint(equalTo: statusBlur.contentView.leadingAnchor, constant: 6.5),
            statusDot.centerYAnchor.constraint(equalTo: statusBlur.contentView.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 4.5),
            statusLabel.trailingAnchor.constraint(equalTo: statusBlur.contentView.trailingAnchor, constant: -7),
            statusLabel.centerYAnchor.constraint(equalTo: statusBlur.contentView.centerYAnchor),

            quickDehydrateButton.trailingAnchor.constraint(equalTo: previewViewport.trailingAnchor, constant: -7),
            quickDehydrateButton.bottomAnchor.constraint(equalTo: previewViewport.bottomAnchor, constant: -6.5),
            quickDehydrateButton.widthAnchor.constraint(equalToConstant: 26),
            quickDehydrateButton.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    private var representedTabId: String = ""
    private var lastIsDimmedPreview: Bool = false

    override func prepareForReuse() {
        super.prepareForReuse()
        representedTabId = ""
        lastIsDimmedPreview = false
        isIncognitoPreviewMasked = false
        isDismissingBySwipe = false
        previewViewport.backgroundColor = Self.defaultPreviewBackgroundColor
        previewImageView.image = nil
        previewImageView.isHidden = true
        placeholderStack.isHidden = false
        shadowContainer.layer.removeAllAnimations()
        shadowContainer.transform = .identity
        shadowContainer.alpha = 1.0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if shadowContainer.bounds.width > 0 {
            shadowContainer.layer.shadowPath = UIBezierPath(
                roundedRect: shadowContainer.bounds,
                cornerRadius: 18
            ).cgPath
        }
    }

    func configure(
        tab: TabItem,
        isSelected: Bool,
        isLiveLoaded: Bool,
        memoryMB: Int?,
        snapshot: UIImage?,
        maskIncognitoPreview: Bool = false
    ) {
        self.representedTabId = tab.id
        self.lastIsSelected = isSelected
        self.lastIsIncognito = tab.isIncognitoSpace
        self.isPinnedCard = tab.isPinned
        self.lastIsDimmedPreview = (tab.isHibernated || !isLiveLoaded)
        self.isDismissingBySwipe = false
        let shouldMaskIncognito = maskIncognitoPreview && tab.isIncognitoSpace && !tab.isStartPage
        self.isIncognitoPreviewMasked = shouldMaskIncognito
        shadowContainer.transform = .identity
        shadowContainer.alpha = 1.0

        let domain = tab.isStartPage ? "起始页" : JBURLHelper.displayDomain(tab.urlString)
        let displayTitle = tab.displayTitle
        titleLabel.text = displayTitle
        let showLock = !tab.isStartPage && tab.keepAliveLocked
        lockBadge.isHidden = !showLock
        titleTrailingToRightAction.isActive = !showLock
        titleTrailingToLockBadge.isActive = showLock
        pinBadge.isHidden = !tab.isPinned
        closeButton.isHidden = tab.isPinned

        if tab.isStartPage {
            miniAvatar.configureWithSymbol(
                "sparkles",
                topColor: UIColor(red: 0.14, green: 0.52, blue: 0.96, alpha: 1.0),
                bottomColor: UIColor(red: 0.10, green: 0.72, blue: 0.90, alpha: 1.0),
                pointSize: 10
            )
            placeholderAvatar.configureWithSymbol(
                "sparkles",
                topColor: UIColor(red: 0.14, green: 0.52, blue: 0.96, alpha: 1.0),
                bottomColor: UIColor(red: 0.10, green: 0.72, blue: 0.90, alpha: 1.0),
                pointSize: 18
            )
            placeholderDomainLabel.text = "0 MB 原生起始页"
            statusDot.backgroundColor = .systemGreen
            statusLabel.text = "0 MB 原生"
            quickDehydrateButton.isHidden = true
        } else {
            miniAvatar.configureWithTitle(displayTitle, seedKey: domain, fontSize: 10)
            if shouldMaskIncognito {
                placeholderAvatar.configureWithSymbol(
                    "eye.slash.fill",
                    topColor: UIColor.systemPurple,
                    bottomColor: UIColor(red: 0.42, green: 0.24, blue: 0.78, alpha: 1.0),
                    pointSize: 18
                )
                placeholderDomainLabel.text = domain.isEmpty ? "无痕隐私标签" : domain
            } else {
                placeholderAvatar.configureWithTitle(displayTitle, seedKey: domain, fontSize: 18)
                placeholderDomainLabel.text = domain
            }
            if tab.isHibernated || !isLiveLoaded {
                statusDot.backgroundColor = .systemOrange
                statusLabel.text = "待机 · 0 MB"
                quickDehydrateButton.isHidden = true
            } else {
                statusDot.backgroundColor = tab.isIncognitoSpace ? .systemPurple : .systemBlue
                if let mb = memoryMB, mb > 0 {
                    statusLabel.text = "活跃 · \(mb) MB"
                } else {
                    statusLabel.text = "活跃"
                }
                quickDehydrateButton.isHidden = false
            }
        }
        statusBlurMaxTrailingToQuickDehydrate.isActive = !quickDehydrateButton.isHidden

        if shouldMaskIncognito {
            previewViewport.backgroundColor = UIColor.systemPurple.withAlphaComponent(0.10)
            applyPreviewSnapshot(nil, isStartPage: false, isDimmed: lastIsDimmedPreview)
        } else {
            previewViewport.backgroundColor = Self.defaultPreviewBackgroundColor
            applyPreviewSnapshot(snapshot, isStartPage: tab.isStartPage, isDimmed: lastIsDimmedPreview)
        }

        updateCardBorderAndShadow()
    }

    func applyAsyncSnapshot(_ snapshot: UIImage?, forTabId tabId: String) {
        guard !isIncognitoPreviewMasked, representedTabId == tabId, let snap = snapshot, snap.size.width > 1 else { return }
        applyPreviewSnapshot(snap, isStartPage: false, isDimmed: lastIsDimmedPreview)
    }

    private func applyPreviewSnapshot(_ snapshot: UIImage?, isStartPage: Bool, isDimmed: Bool) {
        if let snap = snapshot, !isStartPage, snap.size.width > 1 {
            previewImageView.image = snap
            previewImageView.isHidden = false
            placeholderStack.isHidden = true
            previewImageView.alpha = isDimmed ? 0.86 : 1.0

            let ratio = max(1.0, min(2.4, snap.size.height / snap.size.width))
            if let old = previewHeightConstraint {
                old.isActive = false
            }
            let hc = previewImageView.heightAnchor.constraint(equalTo: previewViewport.widthAnchor, multiplier: ratio)
            hc.isActive = true
            previewHeightConstraint = hc
        } else {
            previewImageView.image = nil
            previewImageView.isHidden = true
            placeholderStack.isHidden = false
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateCardBorderAndShadow()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipePanRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        guard !isDismissingBySwipe else { return false }
        let vel = swipePanRecognizer.velocity(in: contentView)
        return vel.x < 0 && abs(vel.x) > abs(vel.y) * 1.25
    }

    @objc private func handleSwipePan(_ pan: UIPanGestureRecognizer) {
        guard !isDismissingBySwipe else { return }
        let rawDx = pan.translation(in: contentView).x
        let dx = min(0.0, rawDx)
        let cardWidth = max(120.0, contentView.bounds.width)

        switch pan.state {
        case .began, .changed:
            if isPinnedCard {
                let damped = dx * 0.25
                shadowContainer.transform = CGAffineTransform(translationX: damped, y: 0)
            } else {
                shadowContainer.transform = CGAffineTransform(translationX: dx, y: 0)
                let progress = min(1.0, abs(dx) / cardWidth)
                shadowContainer.alpha = max(0.32, 1.0 - progress * 0.65)
            }
        case .ended, .cancelled, .failed:
            if isPinnedCard {
                if pan.state == .ended && abs(dx) > 24 {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                }
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    usingSpringWithDamping: 0.78,
                    initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.shadowContainer.transform = .identity
                    self.shadowContainer.alpha = 1.0
                }
                return
            }

            let vx = pan.velocity(in: contentView).x
            let shouldClose = (pan.state == .ended) && (dx < -cardWidth * 0.32 || vx < -550)
            if shouldClose {
                isDismissingBySwipe = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                UIView.animate(
                    withDuration: 0.18,
                    delay: 0,
                    options: [.curveEaseOut]
                ) {
                    self.shadowContainer.transform = CGAffineTransform(translationX: -cardWidth * 1.15, y: 0)
                    self.shadowContainer.alpha = 0.0
                } completion: { _ in
                    self.onTapClose?()
                }
            } else {
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    usingSpringWithDamping: 0.82,
                    initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.shadowContainer.transform = .identity
                    self.shadowContainer.alpha = 1.0
                }
            }
        default:
            break
        }
    }

    private func updateCardBorderAndShadow() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let accent: UIColor = lastIsIncognito ? .systemPurple : .systemBlue
        if lastIsSelected {
            cardView.layer.borderWidth = 2.4
            cardView.layer.borderColor = accent.cgColor
            shadowContainer.layer.shadowColor = accent.cgColor
            shadowContainer.layer.shadowOpacity = isDark ? 0.34 : 0.20
        } else {
            cardView.layer.borderWidth = 1.0 / UIScreen.main.scale
            cardView.layer.borderColor = isDark
                ? UIColor.white.withAlphaComponent(0.12).cgColor
                : UIColor.black.withAlphaComponent(0.08).cgColor
            shadowContainer.layer.shadowColor = UIColor.black.cgColor
            shadowContainer.layer.shadowOpacity = isDark ? 0.26 : 0.07
        }
    }

    @objc private func closeTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapClose?()
    }

    @objc private func quickDehydrateTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onTapQuickDehydrate?()
    }
}

// MARK: - Safari-Style Hero Zoom-Out / Zoom-In Transition Animator

private final class SafariTabZoomAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
        super.init()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        isPresenting ? 0.34 : 0.30
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView

        if isPresenting {
            guard let switcher = transitionContext.viewController(forKey: .to) as? TabSwitcherSheet else {
                transitionContext.completeTransition(false)
                return
            }
            switcher.view.frame = container.bounds
            container.addSubview(switcher.view)
            switcher.prepareForZoomPresentation()

            let targetTabId = switcher.zoomTargetTabId
            let sourceInfo = switcher.sourceViewportProvider?()
            let cardRect = targetTabId.flatMap { switcher.cardPreviewRectInWindow(forTabId: $0) }

            guard let src = sourceInfo,
                  let snapView = src.snapshotView,
                  let destRect = cardRect,
                  src.frameInWindow.width > 20,
                  destRect.width > 20 else {
                switcher.view.alpha = 0
                switcher.view.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
                UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                    switcher.view.alpha = 1
                    switcher.view.transform = .identity
                } completion: { _ in
                    transitionContext.completeTransition(true)
                }
                return
            }

            if let tid = targetTabId {
                switcher.setCellHidden(true, forTabId: tid)
            }

            let startRect = container.convert(src.frameInWindow, from: nil)
            let endRect = container.convert(destRect, from: nil)

            let heroWrap = UIView(frame: startRect)
            heroWrap.clipsToBounds = true
            heroWrap.layer.cornerRadius = 0
            heroWrap.layer.cornerCurve = .continuous
            heroWrap.layer.shadowColor = UIColor.black.cgColor
            heroWrap.layer.shadowOpacity = 0.22
            heroWrap.layer.shadowRadius = 16

            snapView.frame = heroWrap.bounds
            snapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            heroWrap.addSubview(snapView)
            container.addSubview(heroWrap)

            switcher.view.alpha = 0

            UIView.animate(
                withDuration: transitionDuration(using: transitionContext),
                delay: 0,
                usingSpringWithDamping: 0.86,
                initialSpringVelocity: 0.4,
                options: [.curveEaseInOut, .allowUserInteraction]
            ) {
                switcher.view.alpha = 1
                heroWrap.frame = endRect
                heroWrap.layer.cornerRadius = 15
            } completion: { _ in
                if let tid = targetTabId {
                    switcher.setCellHidden(false, forTabId: tid)
                }
                heroWrap.removeFromSuperview()
                transitionContext.completeTransition(true)
            }
        } else {
            guard let switcher = transitionContext.viewController(forKey: .from) as? TabSwitcherSheet else {
                transitionContext.completeTransition(false)
                return
            }

            let targetTabId = switcher.zoomTargetTabId
            let cardRect = targetTabId.flatMap { switcher.cardPreviewRectInWindow(forTabId: $0) }
            let destInfo = switcher.sourceViewportProvider?()

            guard let srcCardRect = cardRect,
                  let dest = destInfo,
                  let snapView = dest.snapshotView,
                  srcCardRect.width > 20,
                  dest.frameInWindow.width > 20 else {
                UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseIn]) {
                    switcher.view.alpha = 0
                    switcher.view.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
                } completion: { _ in
                    switcher.view.removeFromSuperview()
                    transitionContext.completeTransition(true)
                }
                return
            }

            if let tid = targetTabId {
                switcher.setCellHidden(true, forTabId: tid)
            }

            let startRect = container.convert(srcCardRect, from: nil)
            let endRect = container.convert(dest.frameInWindow, from: nil)

            let heroWrap = UIView(frame: startRect)
            heroWrap.clipsToBounds = true
            heroWrap.layer.cornerRadius = 15
            heroWrap.layer.cornerCurve = .continuous
            heroWrap.layer.shadowColor = UIColor.black.cgColor
            heroWrap.layer.shadowOpacity = 0.20
            heroWrap.layer.shadowRadius = 14

            snapView.frame = heroWrap.bounds
            snapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            heroWrap.addSubview(snapView)
            container.addSubview(heroWrap)

            UIView.animate(
                withDuration: transitionDuration(using: transitionContext),
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.45,
                options: [.curveEaseInOut, .allowUserInteraction]
            ) {
                switcher.view.alpha = 0
                heroWrap.frame = endRect
                heroWrap.layer.cornerRadius = 0
            } completion: { _ in
                heroWrap.removeFromSuperview()
                switcher.view.removeFromSuperview()
                transitionContext.completeTransition(true)
            }
        }
    }
}

// MARK: - Horizontal Scrollable Space Capsule Pill (iOS 15.0+ UIKit)

private final class SpaceCapsulePillView: UIControl {
    let space: SpaceProfile
    private var role: JBGlassPalette.SemanticRole
    private var isSelectedPill: Bool

    var onSelect: ((SpaceProfile) -> Void)?
    var onRequestRename: ((SpaceProfile) -> Void)?
    var onRequestDelete: ((SpaceProfile) -> Void)?

    private let iconView = UIImageView()
    private let titleLabel = UILabel()

    init(space: SpaceProfile, role: JBGlassPalette.SemanticRole, isSelected: Bool) {
        self.space = space
        self.role = role
        self.isSelectedPill = isSelected
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        clipsToBounds = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        let symCfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        iconView.image = UIImage(systemName: space.symbolName, withConfiguration: symCfg)
            ?? UIImage(systemName: SpaceProfile.defaultCustomSymbolName, withConfiguration: symCfg)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = space.isStandard ? "默认" : (space.isIncognito ? "无痕" : space.displayName)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 5
        stack.isUserInteractionEnabled = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            widthAnchor.constraint(lessThanOrEqualToConstant: 180),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        if space.isCustom {
            let interaction = UIContextMenuInteraction(delegate: self)
            addInteraction(interaction)
        }
        applyVisualState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(role: JBGlassPalette.SemanticRole, isSelected: Bool) {
        self.role = role
        self.isSelectedPill = isSelected
        applyVisualState()
    }

    private func applyVisualState() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        if isSelectedPill {
            let accentFg = JBGlassPalette.foreground(for: role)
            backgroundColor = JBGlassPalette.pillBackground(for: role)
            layer.borderWidth = 1.2
            layer.borderColor = accentFg.withAlphaComponent(isDark ? 0.55 : 0.45).cgColor
            iconView.tintColor = accentFg
            titleLabel.textColor = accentFg
            titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
        } else {
            backgroundColor = UIColor.secondarySystemFill.withAlphaComponent(isDark ? 0.72 : 0.82)
            layer.borderWidth = 1.0 / UIScreen.main.scale
            layer.borderColor = UIColor.separator.withAlphaComponent(isDark ? 0.35 : 0.25).cgColor
            iconView.tintColor = .secondaryLabel
            titleLabel.textColor = .secondaryLabel
            titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyVisualState()
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.96, y: 0.96)
                    : .identity
                self.alpha = self.isHighlighted ? 0.85 : 1.0
            }
        }
    }

    @objc private func handleTap() {
        onSelect?(space)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard space.isCustom else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self = self else { return UIMenu(title: "", children: []) }
            let renameAction = UIAction(title: "重命名分身", image: UIImage(systemName: "pencil")) { [weak self] _ in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    self.onRequestRename?(self.space)
                }
            }
            let deleteAction = UIAction(
                title: "删除分身",
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { [weak self] _ in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    self.onRequestDelete?(self.space)
                }
            }
            return UIMenu(title: self.space.displayName, children: [renameAction, deleteAction])
        }
    }
}

// MARK: - Multi-Space & Incognito Safari-Style Preview Tab Switcher

final class TabSwitcherSheet: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout,
    UIViewControllerTransitioningDelegate
{
    var spacesProvider: (() -> [SpaceProfile])?
    var canCreateCustomSpaceProvider: (() -> Bool)?
    var tabsProvider: ((String) -> [TabItem])?
    var selectedTabIdProvider: ((String) -> String?)?
    var isTabLiveProvider: ((String) -> Bool)?
    var tabMemoryMBProvider: ((String) -> Int?)?
    var snapshotProvider: ((TabItem) -> UIImage?)?
    var asyncSnapshotLoader: ((TabItem, @escaping (UIImage?) -> Void) -> Void)?
    var sourceViewportProvider: (() -> (frameInWindow: CGRect, snapshotView: UIView?))?
    var incognitoThumbnailPrivacyProvider: (() -> Bool)?

    var onSwitchSpace: ((String) -> Void)?
    var onRequestSpaceSwitch: ((String, @escaping (Bool) -> Void) -> Void)?
    var onSelectTab: ((TabItem) -> Void)?
    var onCloseTab: ((String) -> Void)?
    var onTogglePinTab: ((String) -> Void)?
    var onToggleBackgroundLockTab: ((String) -> Void)?
    var onRenameTab: ((String) -> Void)?
    var onDehydrateTab: ((String) -> Void)?
    var onDehydrateAllTabs: (() -> Void)?
    var onCloseAllUnpinnedInSpace: ((String) -> Void)?
    var onWipeIncognitoSpace: (() -> Void)?
    var onCreateNewTabInSpace: ((String) -> Void)?
    var onCloneTabToSpace: ((TabItem, String) -> Void)?
    var onRequestCloneTabToSpace: ((TabItem, String, @escaping (Bool) -> Void) -> Void)?
    var onCreateCustomSpace: ((String) -> SpaceProfile?)?
    var onRenameCustomSpace: ((String, String) -> SpaceProfile?)?
    var onDeleteCustomSpace: ((String) -> Bool)?

    private var spaces: [SpaceProfile]
    private(set) var activeSpaceId: String
    private var activeSpace: SpaceProfile {
        spaces.first(where: { $0.id == activeSpaceId }) ?? spaces.first ?? SpaceProfile.standardDefault()
    }
    private var spaceItems: [TabItem] = []
    private var spaceLiveTabIds: Set<String> = []
    private var spaceMemoryMBByTabId: [String: Int] = [:]
    private(set) var zoomTargetTabId: String?

    private let backdropBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let ambientGlowLayer = CAGradientLayer()
    private let spaceAvatar = JBSquircleAvatarView(frame: .zero)
    private let countBadgeView = UIView()
    private let countBadgeLabel = UILabel()
    private let spaceScrollView = UIScrollView()
    private let spaceStackView = UIStackView()
    private var spacePillViews: [SpaceCapsulePillView] = []
    private var addSpacePillButton: UIButton?
    private var didInitialSpaceBarScroll = false
    private let spaceHintLabel = UILabel()
    private var wipeIncognitoPill: TabDockActionPill!
    private var collectionView: UICollectionView!

    private let dockShadowWrap = UIView()
    private let dockBlurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private var dehydratePill: TabDockActionPill!
    private var newTabPill: TabDockActionPill!
    private var clearPill: TabDockActionPill!

    init(spaces: [SpaceProfile], initialSpaceId: String) {
        let resolvedSpaces = spaces.isEmpty ? SpaceProfile.defaultSpaces() : spaces
        self.spaces = resolvedSpaces
        self.activeSpaceId = resolvedSpaces.contains(where: { $0.id == initialSpaceId })
            ? initialSpaceId
            : (resolvedSpaces.first?.id ?? SpaceProfile.standardID)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        transitioningDelegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        backdropBlur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdropBlur)
        NSLayoutConstraint.activate([
            backdropBlur.topAnchor.constraint(equalTo: view.topAnchor),
            backdropBlur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropBlur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropBlur.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        setupAmbientGlow()
        buildLayout()
        reloadSpaceTabs()
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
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

        if !didInitialSpaceBarScroll && spaceScrollView.bounds.width > 0 {
            didInitialSpaceBarScroll = true
            scrollActiveSpacePillIntoView(animated: false)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateDockSpecularBorder()
        updateSpaceThemeChrome()
    }

    // MARK: - Safari Zoom Helpers

    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        SafariTabZoomAnimator(isPresenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        SafariTabZoomAnimator(isPresenting: false)
    }

    func prepareForZoomPresentation() {
        view.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        if let selId = selectedTabIdProvider?(activeSpaceId),
           let idx = spaceItems.firstIndex(where: { $0.id == selId }) {
            zoomTargetTabId = selId
            let ip = IndexPath(item: idx, section: 0)
            if !collectionView.indexPathsForVisibleItems.contains(ip) {
                collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: false)
                collectionView.layoutIfNeeded()
            }
        }
    }

    func cardPreviewRectInWindow(forTabId id: String) -> CGRect? {
        guard let idx = spaceItems.firstIndex(where: { $0.id == id }) else { return nil }
        let ip = IndexPath(item: idx, section: 0)
        if let cell = collectionView.cellForItem(at: ip) as? TabCardCell {
            return cell.previewViewport.convert(cell.previewViewport.bounds, to: nil)
        }
        guard let attrs = collectionView.layoutAttributesForItem(at: ip) else { return nil }
        var cardFrame = attrs.frame
        cardFrame.origin.y += 31
        cardFrame.size.height = max(40, cardFrame.size.height - 31)
        return collectionView.convert(cardFrame, to: nil)
    }

    func setCellHidden(_ hidden: Bool, forTabId id: String) {
        guard let idx = spaceItems.firstIndex(where: { $0.id == id }),
              let cell = collectionView.cellForItem(at: IndexPath(item: idx, section: 0)) else {
            return
        }
        cell.alpha = hidden ? 0.0 : 1.0
    }

    private func setupAmbientGlow() {
        ambientGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        ambientGlowLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        backdropBlur.contentView.layer.insertSublayer(ambientGlowLayer, at: 0)
    }

    private func buildLayout() {
        let headerStack = UIStackView()
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.axis = .vertical
        headerStack.spacing = 9
        view.addSubview(headerStack)

        // 1. Top Header Bar
        let topBar = UIView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(spaceAvatar)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "标签页总览（最新置顶）"
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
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
        closeBtn.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.92)
        closeBtn.layer.cornerRadius = 15
        closeBtn.setTitle("完成", for: .normal)
        closeBtn.titleLabel?.font = .systemFont(ofSize: 13, weight: .bold)
        closeBtn.tintColor = .label
        closeBtn.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        topBar.addSubview(closeBtn)

        NSLayoutConstraint.activate([
            topBar.heightAnchor.constraint(equalToConstant: 36),

            spaceAvatar.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            spaceAvatar.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            spaceAvatar.widthAnchor.constraint(equalToConstant: 32),
            spaceAvatar.heightAnchor.constraint(equalToConstant: 32),

            titleLabel.leadingAnchor.constraint(equalTo: spaceAvatar.trailingAnchor, constant: 9),
            titleLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            countBadgeView.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            countBadgeView.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            countBadgeView.heightAnchor.constraint(equalToConstant: 19),

            countBadgeLabel.leadingAnchor.constraint(equalTo: countBadgeView.leadingAnchor, constant: 6.5),
            countBadgeLabel.trailingAnchor.constraint(equalTo: countBadgeView.trailingAnchor, constant: -6.5),
            countBadgeLabel.centerYAnchor.constraint(equalTo: countBadgeView.centerYAnchor),

            closeBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            closeBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            closeBtn.widthAnchor.constraint(equalToConstant: 52),
            closeBtn.heightAnchor.constraint(equalToConstant: 30),

            wipeIncognitoPill.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -8),
            wipeIncognitoPill.centerYAnchor.constraint(equalTo: topBar.centerYAnchor)
        ])
        headerStack.addArrangedSubview(topBar)

        // 2. Horizontal Scrollable Space Capsule Bar + Caption (supports up to 14 dynamic spaces cleanly)
        spaceScrollView.translatesAutoresizingMaskIntoConstraints = false
        spaceScrollView.showsHorizontalScrollIndicator = false
        spaceScrollView.showsVerticalScrollIndicator = false
        spaceScrollView.alwaysBounceHorizontal = true
        spaceScrollView.clipsToBounds = true

        spaceStackView.translatesAutoresizingMaskIntoConstraints = false
        spaceStackView.axis = .horizontal
        spaceStackView.alignment = .center
        spaceStackView.spacing = 8
        spaceScrollView.addSubview(spaceStackView)

        NSLayoutConstraint.activate([
            spaceScrollView.heightAnchor.constraint(equalToConstant: 36),
            spaceStackView.leadingAnchor.constraint(equalTo: spaceScrollView.contentLayoutGuide.leadingAnchor),
            spaceStackView.trailingAnchor.constraint(equalTo: spaceScrollView.contentLayoutGuide.trailingAnchor),
            spaceStackView.topAnchor.constraint(equalTo: spaceScrollView.contentLayoutGuide.topAnchor),
            spaceStackView.bottomAnchor.constraint(equalTo: spaceScrollView.contentLayoutGuide.bottomAnchor),
            spaceStackView.heightAnchor.constraint(equalTo: spaceScrollView.frameLayoutGuide.heightAnchor)
        ])
        rebuildSpacePills()
        headerStack.addArrangedSubview(spaceScrollView)

        spaceHintLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        spaceHintLabel.textColor = .secondaryLabel
        spaceHintLabel.numberOfLines = 1
        headerStack.addArrangedSubview(spaceHintLabel)

        // 3. Safari Two-Column Portrait Preview Grid (Newest Tabs First at Top!)
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 14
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

        // 4. Floating Specular Frosted-Glass Bottom Action Dock
        dockShadowWrap.translatesAutoresizingMaskIntoConstraints = false
        dockShadowWrap.backgroundColor = .clear
        dockShadowWrap.layer.shadowColor = UIColor.black.cgColor
        dockShadowWrap.layer.shadowOpacity = 0.16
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
            title: "全量脱水",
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
            title: "清普通页",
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
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            collectionView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 6),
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

    private func spaceThemeSpec(for space: SpaceProfile) -> (role: JBGlassPalette.SemanticRole, topGrad: UIColor, botGrad: UIColor) {
        switch space.kind {
        case .standard:
            return (
                .cobalt,
                UIColor(red: 0.16, green: 0.50, blue: 0.98, alpha: 1.0),
                UIColor(red: 0.12, green: 0.34, blue: 0.88, alpha: 1.0)
            )
        case .incognito:
            return (
                .purple,
                UIColor(red: 0.58, green: 0.29, blue: 0.96, alpha: 1.0),
                UIColor(red: 0.40, green: 0.16, blue: 0.84, alpha: 1.0)
            )
        case .custom:
            if space.id == SpaceProfile.legacyPersona1ID {
                return (
                    .teal,
                    UIColor(red: 0.08, green: 0.68, blue: 0.68, alpha: 1.0),
                    UIColor(red: 0.06, green: 0.46, blue: 0.72, alpha: 1.0)
                )
            } else if space.id == SpaceProfile.legacyPersona2ID {
                return (
                    .indigo,
                    UIColor(red: 0.38, green: 0.36, blue: 0.95, alpha: 1.0),
                    UIColor(red: 0.25, green: 0.22, blue: 0.82, alpha: 1.0)
                )
            } else {
                let customIndex = spaces.filter { $0.isCustom }.firstIndex(where: { $0.id == space.id }) ?? 0
                let palette: [(JBGlassPalette.SemanticRole, UIColor, UIColor)] = [
                    (.teal, UIColor(red: 0.08, green: 0.68, blue: 0.68, alpha: 1.0), UIColor(red: 0.06, green: 0.46, blue: 0.72, alpha: 1.0)),
                    (.indigo, UIColor(red: 0.38, green: 0.36, blue: 0.95, alpha: 1.0), UIColor(red: 0.25, green: 0.22, blue: 0.82, alpha: 1.0)),
                    (.emerald, UIColor(red: 0.10, green: 0.68, blue: 0.45, alpha: 1.0), UIColor(red: 0.05, green: 0.48, blue: 0.36, alpha: 1.0)),
                    (.amber, UIColor(red: 0.95, green: 0.58, blue: 0.14, alpha: 1.0), UIColor(red: 0.84, green: 0.38, blue: 0.10, alpha: 1.0))
                ]
                return palette[customIndex % palette.count]
            }
        }
    }

    private func rebuildSpacePills() {
        for arranged in spaceStackView.arrangedSubviews {
            spaceStackView.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        spacePillViews.removeAll()

        for space in spaces {
            let role = spaceThemeSpec(for: space).role
            let pill = SpaceCapsulePillView(space: space, role: role, isSelected: space.id == activeSpaceId)
            pill.onSelect = { [weak self] selected in
                self?.handleSelectSpacePill(selected)
            }
            pill.onRequestRename = { [weak self] target in
                self?.presentRenameSpaceAlert(for: target)
            }
            pill.onRequestDelete = { [weak self] target in
                self?.presentDeleteSpaceConfirm(for: target)
            }
            spacePillViews.append(pill)
            spaceStackView.addArrangedSubview(pill)
        }

        let canCreate = canCreateCustomSpaceProvider?() ?? (spaces.filter { $0.isCustom }.count < SpaceProfile.maxCustomSpaces)
        let addBtn = UIButton(type: .system)
        addBtn.translatesAutoresizingMaskIntoConstraints = false
        let symCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        addBtn.setImage(UIImage(systemName: "plus", withConfiguration: symCfg), for: .normal)
        addBtn.tintColor = canCreate ? .label : .tertiaryLabel
        addBtn.backgroundColor = UIColor.secondarySystemFill.withAlphaComponent(canCreate ? 0.88 : 0.45)
        addBtn.layer.cornerRadius = 16
        addBtn.layer.cornerCurve = .continuous
        addBtn.layer.borderWidth = 1.0 / UIScreen.main.scale
        addBtn.layer.borderColor = UIColor.separator.withAlphaComponent(0.32).cgColor
        addBtn.accessibilityLabel = "新建自定义分身"
        addBtn.addTarget(self, action: #selector(addSpacePillTapped), for: .touchUpInside)
        NSLayoutConstraint.activate([
            addBtn.widthAnchor.constraint(equalToConstant: 32),
            addBtn.heightAnchor.constraint(equalToConstant: 32)
        ])
        addSpacePillButton = addBtn
        spaceStackView.addArrangedSubview(addBtn)
    }

    private func updateSpacePillSelectionStates() {
        for pill in spacePillViews {
            let role = spaceThemeSpec(for: pill.space).role
            pill.update(role: role, isSelected: pill.space.id == activeSpaceId)
        }
    }

    private func scrollActiveSpacePillIntoView(animated: Bool) {
        spaceScrollView.layoutIfNeeded()
        guard let pill = spacePillViews.first(where: { $0.space.id == activeSpaceId }) else { return }
        let targetRect = pill.frame.insetBy(dx: -16, dy: 0)
        spaceScrollView.scrollRectToVisible(targetRect, animated: animated)
    }

    private func refreshSpacesFromHost(targetSpaceId: String? = nil, notifyHostSwitch: Bool = false, animatedScroll: Bool = true) {
        if let latest = spacesProvider?(), !latest.isEmpty {
            spaces = latest
        }
        if let wanted = targetSpaceId, spaces.contains(where: { $0.id == wanted }) {
            activeSpaceId = wanted
        } else if !spaces.contains(where: { $0.id == activeSpaceId }) {
            activeSpaceId = spaces.first?.id ?? SpaceProfile.standardID
        }
        rebuildSpacePills()
        if notifyHostSwitch {
            onSwitchSpace?(activeSpaceId)
        }
        reloadSpaceTabs()
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
        scrollActiveSpacePillIntoView(animated: animatedScroll)
    }

    private func updateSpaceThemeChrome() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let space = activeSpace
        let theme = spaceThemeSpec(for: space)
        let role = theme.role
        let topGrad = theme.topGrad
        let botGrad = theme.botGrad

        spaceAvatar.configureWithSymbol(space.symbolName, topColor: topGrad, bottomColor: botGrad, pointSize: 14)
        countBadgeView.backgroundColor = JBGlassPalette.pillBackground(for: role)
        countBadgeView.layer.borderColor = JBGlassPalette.chipBorder(for: role).cgColor
        countBadgeLabel.textColor = JBGlassPalette.foreground(for: role)

        ambientGlowLayer.colors = [
            topGrad.withAlphaComponent(isDark ? 0.20 : 0.11).cgColor,
            UIColor.clear.cgColor
        ]

        newTabPill?.applyStyle(.primaryAccent(isIncognito: space.isIncognito))
        updateSpacePillSelectionStates()
    }

    func reloadSpaceTabs() {
        // Reverse order so the newest opened/created tabs ALWAYS sit at the very top of the grid!
        let space = activeSpace
        let raw = tabsProvider?(activeSpaceId) ?? []
        spaceItems = Array(raw.reversed())

        // On-demand single-pass memory sample (kernel proc_pid_rusage only; zero IPC / zero Timer)
        var liveIds = Set<String>()
        var sampledMem: [String: Int] = [:]
        for tab in spaceItems where !tab.isStartPage {
            let isLive = isTabLiveProvider?(tab.id) ?? false
            if isLive {
                liveIds.insert(tab.id)
                if let mb = tabMemoryMBProvider?(tab.id), mb > 0 {
                    sampledMem[tab.id] = mb
                }
            }
        }
        spaceLiveTabIds = liveIds
        spaceMemoryMBByTabId = sampledMem

        wipeIncognitoPill?.isHidden = !space.isIncognito
        countBadgeLabel.text = "\(spaceItems.count)"
        updateSpaceThemeChrome()

        switch space.kind {
        case .standard:
            spaceHintLabel.text = "最新标签置顶 · 点卡片右下角月亮或底部「全量脱水」可强制清空内存"
        case .incognito:
            spaceHintLabel.text = "无痕隐私空间：纯内存非持久沙盒，点右上角一键彻底销毁"
        case .custom:
            if space.id == SpaceProfile.legacyPersona1ID && space.displayName == "分身空间 1" {
                spaceHintLabel.text = "分身空间 1：独立持久化容器，长按分身胶囊可重命名或删除"
            } else if space.id == SpaceProfile.legacyPersona2ID && space.displayName == "分身空间 2" {
                spaceHintLabel.text = "分身空间 2：第二套物理隔离存储，长按分身胶囊可重命名或删除"
            } else {
                spaceHintLabel.text = "\(space.displayName)：独立持久化容器，长按分身胶囊可重命名或删除"
            }
        }
        collectionView?.reloadData()
    }

    func forceSwitchToSpace(_ spaceId: String) {
        let resolvedId = spaces.contains(where: { $0.id == spaceId })
            ? spaceId
            : (spaces.first?.id ?? SpaceProfile.standardID)
        activeSpaceId = resolvedId
        reloadSpaceTabs()
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
        scrollActiveSpacePillIntoView(animated: false)
    }

    private func handleSelectSpacePill(_ space: SpaceProfile) {
        guard space.id != activeSpaceId else {
            scrollActiveSpacePillIntoView(animated: true)
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let onRequestSpaceSwitch = onRequestSpaceSwitch {
            onRequestSpaceSwitch(space.id) { [weak self] granted in
                guard let self = self, granted else { return }
                self.activeSpaceId = space.id
                self.reloadSpaceTabs()
                self.zoomTargetTabId = self.selectedTabIdProvider?(self.activeSpaceId)
                self.scrollActiveSpacePillIntoView(animated: true)
            }
        } else {
            activeSpaceId = space.id
            onSwitchSpace?(activeSpaceId)
            reloadSpaceTabs()
            zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
            scrollActiveSpacePillIntoView(animated: true)
        }
    }

    @objc private func addSpacePillTapped() {
        let canCreate = canCreateCustomSpaceProvider?() ?? (spaces.filter { $0.isCustom }.count < SpaceProfile.maxCustomSpaces)
        guard canCreate else {
            JBToastBanner.show(
                in: view,
                message: "已达自定义分身上限（\(SpaceProfile.maxCustomSpaces) 个）",
                symbol: "exclamationmark.triangle.fill",
                tint: .systemOrange
            )
            return
        }
        guard presentedViewController == nil else { return }

        let nextIndex = spaces.filter { $0.isCustom }.count + 1
        let alert = UIAlertController(
            title: "新建分身空间",
            message: "输入名称（最多 \(SpaceProfile.maxNameLength) 字，留空默认「分身 \(nextIndex)」），独立 Cookie 与登录态",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "分身 \(nextIndex)"
            tf.clearButtonMode = .whileEditing
            tf.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "新建并切入", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = alert?.textFields?.first?.text ?? ""
            if let created = self.onCreateCustomSpace?(raw) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.refreshSpacesFromHost(targetSpaceId: created.id, notifyHostSwitch: true, animatedScroll: true)
                JBToastBanner.show(
                    in: self.view,
                    message: "已新建分身「\(created.displayName)」",
                    symbol: created.symbolName,
                    tint: .systemTeal
                )
            } else {
                JBToastBanner.show(
                    in: self.view,
                    message: "新建失败（可能已达 \(SpaceProfile.maxCustomSpaces) 个上限）",
                    symbol: "exclamationmark.triangle.fill",
                    tint: .systemOrange
                )
            }
        })
        present(alert, animated: true)
    }

    private func presentRenameSpaceAlert(for space: SpaceProfile) {
        guard space.isCustom, presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: "重命名分身",
            message: "最多 \(SpaceProfile.maxNameLength) 字，底层隔离容器不变、零掉登录",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = space.displayName
            tf.text = space.displayName
            tf.clearButtonMode = .whileEditing
            tf.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let raw = alert?.textFields?.first?.text ?? ""
            let cleaned = SpaceProfile.normalizeName(raw, fallback: "")
            guard !cleaned.isEmpty else {
                JBToastBanner.show(
                    in: self.view,
                    message: "分身名称不能为空",
                    symbol: "exclamationmark.triangle.fill",
                    tint: .systemOrange
                )
                return
            }
            if let updated = self.onRenameCustomSpace?(space.id, raw) {
                self.refreshSpacesFromHost(targetSpaceId: self.activeSpaceId, notifyHostSwitch: false, animatedScroll: false)
                JBToastBanner.show(
                    in: self.view,
                    message: "已重命名为「\(updated.displayName)」",
                    symbol: "pencil",
                    tint: .systemBlue
                )
            }
        })
        present(alert, animated: true)
    }

    private func presentDeleteSpaceConfirm(for space: SpaceProfile) {
        guard space.isDeletable, presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: "删除分身「\(space.displayName)」？",
            message: "将彻底移除该分身全部标签、独立 Cookie 登录态与缓存数据，此操作不可撤销。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "彻底删除", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            let wasViewingDeleted = (self.activeSpaceId == space.id)
            if self.onDeleteCustomSpace?(space.id) == true {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                let nextTarget = wasViewingDeleted ? SpaceProfile.standardID : self.activeSpaceId
                self.refreshSpacesFromHost(targetSpaceId: nextTarget, notifyHostSwitch: false, animatedScroll: true)
                JBToastBanner.show(
                    in: self.view,
                    message: "已删除分身「\(space.displayName)」",
                    symbol: "trash.fill",
                    tint: .systemRed
                )
            }
        })
        present(alert, animated: true)
    }

    @objc private func newTabTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onCreateNewTabInSpace?(activeSpaceId)
        reloadSpaceTabs()
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
        collectionView.layoutIfNeeded()
        dismiss(animated: true)
    }

    @objc private func dehydrateAllTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onDehydrateAllTabs?()
        reloadSpaceTabs()
    }

    @objc private func closeUnpinnedTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let closableCount = spaceItems.filter { !$0.isPinned && !$0.keepAliveLocked }.count
        onCloseAllUnpinnedInSpace?(activeSpaceId)
        reloadSpaceTabs()
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
        JBToastBanner.show(
            in: view,
            message: closableCount > 0 ? "已清理当前空间 \(closableCount) 个普通标签（已保留固定/锁定）" : "当前空间没有可清理的普通标签",
            symbol: "trash.fill",
            tint: .systemRed
        )
    }

    @objc private func wipeIncognitoTapped() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        onWipeIncognitoSpace?()
        reloadSpaceTabs()
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
        JBToastBanner.show(
            in: view,
            message: "已彻底销毁无痕空间内存沙盒与会话数据",
            symbol: "flame.fill",
            tint: .systemPurple
        )
    }

    @objc private func doneTapped() {
        zoomTargetTabId = selectedTabIdProvider?(activeSpaceId)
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
        let selId = selectedTabIdProvider?(activeSpaceId)
        let isLive = spaceLiveTabIds.contains(tab.id)
        let memMB = isLive ? spaceMemoryMBByTabId[tab.id] : nil
        let maskIncog = (incognitoThumbnailPrivacyProvider?() ?? true) && tab.isIncognitoSpace && !tab.isStartPage
        let snap = maskIncog ? nil : snapshotProvider?(tab)
        cell.configure(
            tab: tab,
            isSelected: tab.id == selId,
            isLiveLoaded: isLive,
            memoryMB: memMB,
            snapshot: snap,
            maskIncognitoPreview: maskIncog
        )
        if snap == nil && !tab.isStartPage && !maskIncog {
            let targetTabId = tab.id
            asyncSnapshotLoader?(tab) { [weak cell] decoded in
                cell?.applyAsyncSnapshot(decoded, forTabId: targetTabId)
            }
        }
        cell.onTapClose = { [weak self] in
            guard let self = self else { return }
            self.onCloseTab?(tab.id)
            self.reloadSpaceTabs()
            self.zoomTargetTabId = self.selectedTabIdProvider?(self.activeSpaceId)
        }
        cell.onTapQuickDehydrate = { [weak self] in
            guard let self = self else { return }
            self.onDehydrateTab?(tab.id)
            self.reloadSpaceTabs()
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
        let colH = min(244, max(196, floor(colW * 1.28)))
        return CGSize(width: colW, height: colH)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let tab = spaceItems[indexPath.item]
        zoomTargetTabId = tab.id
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

            if !tab.isStartPage {
                let lockTitle = tab.keepAliveLocked ? "取消后台锁定" : "后台锁定（防杀保活）"
                let lockIcon = tab.keepAliveLocked ? "lock.open" : "lock.fill"
                actions.append(UIAction(title: lockTitle, image: UIImage(systemName: lockIcon)) { _ in
                    self?.onToggleBackgroundLockTab?(tab.id)
                    self?.reloadSpaceTabs()
                })
            }

            if !tab.isStartPage {
                actions.append(UIAction(title: "重命名", image: UIImage(systemName: "pencil")) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.onRenameTab?(tab.id)
                    }
                })
            }

            if !tab.isStartPage {
                let otherSpaces = (self?.spaces ?? SpaceProfile.defaultSpaces()).filter { $0.id != tab.spaceId }
                let spaceSubActions = otherSpaces.map { targetSpace in
                    UIAction(title: "在「\(targetSpace.displayName)」打开", image: UIImage(systemName: targetSpace.symbolName)) { [weak self] _ in
                        guard let self = self else { return }
                        if let onRequestCloneTabToSpace = self.onRequestCloneTabToSpace {
                            onRequestCloneTabToSpace(tab, targetSpace.id) { [weak self] granted in
                                guard let self = self, granted else { return }
                                self.zoomTargetTabId = self.selectedTabIdProvider?(targetSpace.id)
                                self.dismiss(animated: true)
                            }
                        } else {
                            self.onCloneTabToSpace?(tab, targetSpace.id)
                            self.zoomTargetTabId = self.selectedTabIdProvider?(targetSpace.id)
                            self.dismiss(animated: true)
                        }
                    }
                }
                actions.append(UIMenu(title: "跨空间分身打开", image: UIImage(systemName: "person.2"), children: spaceSubActions))
            }

            actions.append(UIAction(title: "关闭此标签", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                guard let self = self else { return }
                self.onCloseTab?(tab.id)
                self.reloadSpaceTabs()
                self.zoomTargetTabId = self.selectedTabIdProvider?(self.activeSpaceId)
            })
            return UIMenu(title: Self.compactMenuTitle(for: tab), children: actions)
        }
    }

    private static func compactMenuTitle(for tab: TabItem) -> String {
        let collapsed = tab.displayTitle
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackDomain = JBURLHelper.displayDomain(tab.urlString)
        let raw = collapsed.isEmpty ? (fallbackDomain.isEmpty ? "标签页" : fallbackDomain) : collapsed
        if raw.count > 24 {
            return String(raw.prefix(24)) + "…"
        }
        return raw
    }
}
