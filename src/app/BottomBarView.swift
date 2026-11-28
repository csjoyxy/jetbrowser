import UIKit

// MARK: - JetWeb-Style Specular Frosted Glass Dock Bar (Bottom & Top Modes + Swipe Tab Switch + One-Tap Hide)

final class BottomBarView: UIView {
    var onTapBack: (() -> Void)?
    var onTapForward: (() -> Void)?
    var onTapAddress: (() -> Void)?
    var onTapReloadOrStop: (() -> Void)?
    var onTapTabs: (() -> Void)?
    var onQuickNewTab: (() -> Void)?
    var onQuickNewIncognitoTab: (() -> Void)?
    var onQuickCloseCurrentTab: (() -> Void)?
    var onTapMore: (() -> Void)?
    var onTapHideBar: (() -> Void)?
    var onUserInteracted: (() -> Void)?
    /// direction: -1 = swipe right (previous tab), +1 = swipe left (next tab or create new at rightmost)
    var onSwipeAddressStep: ((Int) -> Void)?

    private let ambientTintView = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let edgeHighlight = UIView()
    private let barRow = UIView()

    private let navCapsule = UIView()
    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)

    private let addressCapsule = UIControl()
    private let securityIcon = UIImageView()
    private let domainLabel = UILabel()
    private let reloadStopButton = UIButton(type: .system)
    private let progressView = UIProgressView(progressViewStyle: .bar)

    private let toolsCapsule = UIView()
    private let tabCountButton = UIButton(type: .system)
    private let tabCountLabel = UILabel()
    private let moreButton = UIButton(type: .system)
    private let hideBarButton = UIButton(type: .system)

    private var edgeHighlightPositionConstraint: NSLayoutConstraint?
    private var rowPinConstraints: [NSLayoutConstraint] = []
    private var didTriggerSwipeInGesture: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setupViews()
        updateSpecularMaterials()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        ambientTintView.translatesAutoresizingMaskIntoConstraints = false
        ambientTintView.isUserInteractionEnabled = false
        addSubview(ambientTintView)

        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        edgeHighlight.translatesAutoresizingMaskIntoConstraints = false
        edgeHighlight.isUserInteractionEnabled = false
        blurView.contentView.addSubview(edgeHighlight)

        barRow.translatesAutoresizingMaskIntoConstraints = false
        blurView.contentView.addSubview(barRow)

        let hairline = 1.0 / UIScreen.main.scale

        NSLayoutConstraint.activate([
            ambientTintView.topAnchor.constraint(equalTo: topAnchor),
            ambientTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            ambientTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            ambientTintView.bottomAnchor.constraint(equalTo: bottomAnchor),

            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            edgeHighlight.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor),
            edgeHighlight.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor),
            edgeHighlight.heightAnchor.constraint(equalToConstant: hairline),

            barRow.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 10),
            barRow.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -10),
            barRow.heightAnchor.constraint(equalToConstant: 44)
        ])

        // 1. Left Navigation Capsule (< >)
        navCapsule.translatesAutoresizingMaskIntoConstraints = false
        navCapsule.layer.cornerRadius = 19
        navCapsule.layer.cornerCurve = .continuous
        barRow.addSubview(navCapsule)

        configureIconButton(backButton, symbol: "chevron.left", pointSize: 14.5, width: 31, action: #selector(backTapped))
        configureIconButton(forwardButton, symbol: "chevron.right", pointSize: 14.5, width: 31, action: #selector(forwardTapped))

        let navStack = UIStackView(arrangedSubviews: [backButton, forwardButton])
        navStack.translatesAutoresizingMaskIntoConstraints = false
        navStack.axis = .horizontal
        navStack.alignment = .center
        navStack.spacing = 0
        navCapsule.addSubview(navStack)

        // 2. Center Specular Address Capsule (with Horizontal Swipe Tab Switch)
        addressCapsule.translatesAutoresizingMaskIntoConstraints = false
        addressCapsule.layer.cornerRadius = 19
        addressCapsule.layer.cornerCurve = .continuous
        addressCapsule.clipsToBounds = true
        addressCapsule.addTarget(self, action: #selector(addressTapped), for: .touchUpInside)
        barRow.addSubview(addressCapsule)

        securityIcon.translatesAutoresizingMaskIntoConstraints = false
        securityIcon.contentMode = .scaleAspectFit
        securityIcon.tintColor = .secondaryLabel
        securityIcon.setContentHuggingPriority(.required, for: .horizontal)
        addressCapsule.addSubview(securityIcon)

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        domainLabel.textColor = .label
        domainLabel.textAlignment = .center
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.isUserInteractionEnabled = false
        addressCapsule.addSubview(domainLabel)

        reloadStopButton.translatesAutoresizingMaskIntoConstraints = false
        reloadStopButton.tintColor = .secondaryLabel
        reloadStopButton.addTarget(self, action: #selector(reloadStopTapped), for: .touchUpInside)
        addressCapsule.addSubview(reloadStopButton)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        progressView.progressTintColor = .systemBlue
        progressView.isHidden = true
        addressCapsule.addSubview(progressView)

        let swipePan = UIPanGestureRecognizer(target: self, action: #selector(handleCapsulePan(_:)))
        addressCapsule.addGestureRecognizer(swipePan)

        // 3. Right Tools Capsule ([N]  •••  ⌄)
        toolsCapsule.translatesAutoresizingMaskIntoConstraints = false
        toolsCapsule.layer.cornerRadius = 19
        toolsCapsule.layer.cornerCurve = .continuous
        barRow.addSubview(toolsCapsule)

        tabCountButton.translatesAutoresizingMaskIntoConstraints = false
        tabCountButton.addTarget(self, action: #selector(tabsTapped), for: .touchUpInside)
        tabCountButton.showsMenuAsPrimaryAction = false
        tabCountButton.menu = UIMenu(title: "标签快捷操作", children: [
            UIAction(title: "新建标签页", image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.onQuickNewTab?()
            },
            UIAction(title: "新建无痕标签", image: UIImage(systemName: "eye.slash")) { [weak self] _ in
                self?.onQuickNewIncognitoTab?()
            },
            UIAction(title: "关闭当前标签", image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                self?.onQuickCloseCurrentTab?()
            }
        ])

        let badgeBox = UIView()
        badgeBox.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.layer.cornerRadius = 5.5
        badgeBox.layer.cornerCurve = .continuous
        badgeBox.layer.borderWidth = 1.5
        badgeBox.layer.borderColor = UIColor.label.cgColor
        badgeBox.isUserInteractionEnabled = false
        tabCountButton.addSubview(badgeBox)

        tabCountLabel.translatesAutoresizingMaskIntoConstraints = false
        tabCountLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        tabCountLabel.textColor = .label
        tabCountLabel.textAlignment = .center
        tabCountLabel.text = "1"
        badgeBox.addSubview(tabCountLabel)

        configureIconButton(moreButton, symbol: "slider.horizontal.3", pointSize: 14, width: 32, action: #selector(moreTapped))
        configureIconButton(hideBarButton, symbol: "chevron.down", pointSize: 13.5, width: 30, action: #selector(hideBarTapped))

        let rightStack = UIStackView(arrangedSubviews: [tabCountButton, moreButton, hideBarButton])
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 1
        toolsCapsule.addSubview(rightStack)

        NSLayoutConstraint.activate([
            navCapsule.leadingAnchor.constraint(equalTo: barRow.leadingAnchor),
            navCapsule.centerYAnchor.constraint(equalTo: barRow.centerYAnchor),
            navCapsule.heightAnchor.constraint(equalToConstant: 38),

            navStack.leadingAnchor.constraint(equalTo: navCapsule.leadingAnchor, constant: 2),
            navStack.trailingAnchor.constraint(equalTo: navCapsule.trailingAnchor, constant: -2),
            navStack.centerYAnchor.constraint(equalTo: navCapsule.centerYAnchor),

            toolsCapsule.trailingAnchor.constraint(equalTo: barRow.trailingAnchor),
            toolsCapsule.centerYAnchor.constraint(equalTo: barRow.centerYAnchor),
            toolsCapsule.heightAnchor.constraint(equalToConstant: 38),

            rightStack.leadingAnchor.constraint(equalTo: toolsCapsule.leadingAnchor, constant: 3),
            rightStack.trailingAnchor.constraint(equalTo: toolsCapsule.trailingAnchor, constant: -3),
            rightStack.centerYAnchor.constraint(equalTo: toolsCapsule.centerYAnchor),

            tabCountButton.widthAnchor.constraint(equalToConstant: 31),
            tabCountButton.heightAnchor.constraint(equalToConstant: 36),
            badgeBox.centerXAnchor.constraint(equalTo: tabCountButton.centerXAnchor),
            badgeBox.centerYAnchor.constraint(equalTo: tabCountButton.centerYAnchor),
            badgeBox.widthAnchor.constraint(equalToConstant: 19),
            badgeBox.heightAnchor.constraint(equalToConstant: 19),
            tabCountLabel.centerXAnchor.constraint(equalTo: badgeBox.centerXAnchor),
            tabCountLabel.centerYAnchor.constraint(equalTo: badgeBox.centerYAnchor),

            addressCapsule.leadingAnchor.constraint(equalTo: navCapsule.trailingAnchor, constant: 7),
            addressCapsule.trailingAnchor.constraint(equalTo: toolsCapsule.leadingAnchor, constant: -7),
            addressCapsule.centerYAnchor.constraint(equalTo: barRow.centerYAnchor),
            addressCapsule.heightAnchor.constraint(equalToConstant: 38),

            securityIcon.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor, constant: 10),
            securityIcon.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            securityIcon.widthAnchor.constraint(equalToConstant: 13),
            securityIcon.heightAnchor.constraint(equalToConstant: 13),

            domainLabel.leadingAnchor.constraint(equalTo: securityIcon.trailingAnchor, constant: 5),
            domainLabel.trailingAnchor.constraint(equalTo: reloadStopButton.leadingAnchor, constant: -3),
            domainLabel.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),

            reloadStopButton.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor, constant: -5),
            reloadStopButton.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            reloadStopButton.widthAnchor.constraint(equalToConstant: 26),
            reloadStopButton.heightAnchor.constraint(equalToConstant: 26),

            progressView.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: addressCapsule.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])

        updateReloadIcon(loading: false)
    }

    func configureDockEdge(position: AddressBarPosition, safeAreaGuide: UILayoutGuide) {
        NSLayoutConstraint.deactivate(rowPinConstraints)
        edgeHighlightPositionConstraint?.isActive = false

        if position == .bottom {
            let hl = edgeHighlight.topAnchor.constraint(equalTo: blurView.contentView.topAnchor)
            edgeHighlightPositionConstraint = hl
            rowPinConstraints = [
                hl,
                barRow.topAnchor.constraint(equalTo: blurView.contentView.topAnchor, constant: 5),
                barRow.bottomAnchor.constraint(equalTo: safeAreaGuide.bottomAnchor, constant: -2)
            ]
            let cfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            hideBarButton.setImage(UIImage(systemName: "chevron.down", withConfiguration: cfg), for: .normal)
        } else {
            let hl = edgeHighlight.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor)
            edgeHighlightPositionConstraint = hl
            rowPinConstraints = [
                hl,
                barRow.topAnchor.constraint(equalTo: safeAreaGuide.topAnchor, constant: 2),
                barRow.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor, constant: -5)
            ]
            let cfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            hideBarButton.setImage(UIImage(systemName: "chevron.up", withConfiguration: cfg), for: .normal)
        }
        NSLayoutConstraint.activate(rowPinConstraints)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateSpecularMaterials()
    }

    func updateSpecularMaterials() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        let hairline = 1.0 / UIScreen.main.scale

        ambientTintView.backgroundColor = isDark
            ? UIColor(red: 0.08, green: 0.10, blue: 0.18, alpha: 0.48)
            : UIColor(red: 0.91, green: 0.94, blue: 0.99, alpha: 0.68)
        edgeHighlight.backgroundColor = isDark
            ? UIColor.white.withAlphaComponent(0.14)
            : UIColor.white.withAlphaComponent(0.78)

        let capsuleFill = isDark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.white.withAlphaComponent(0.72)
        let capsuleBorder = (isDark
            ? UIColor.white.withAlphaComponent(0.12)
            : UIColor.white.withAlphaComponent(0.75)).cgColor

        for cap in [navCapsule, toolsCapsule] {
            cap.backgroundColor = capsuleFill
            cap.layer.borderWidth = hairline
            cap.layer.borderColor = capsuleBorder
        }

        addressCapsule.backgroundColor = isDark
            ? UIColor.white.withAlphaComponent(0.07)
            : UIColor.black.withAlphaComponent(0.045)
        addressCapsule.layer.borderWidth = hairline
        addressCapsule.layer.borderColor = (isDark
            ? UIColor.white.withAlphaComponent(0.11)
            : UIColor.white.withAlphaComponent(0.68)).cgColor

        if let badgeBox = tabCountLabel.superview {
            badgeBox.layer.borderColor = UIColor.label.cgColor
        }
    }

    private func configureIconButton(_ btn: UIButton, symbol: String, pointSize: CGFloat, width: CGFloat, action: Selector) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        btn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        btn.tintColor = .label
        btn.widthAnchor.constraint(equalToConstant: width).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        btn.addTarget(self, action: action, for: .touchUpInside)
    }

    private func updateReloadIcon(loading: Bool) {
        let sym = loading ? "xmark" : "arrow.clockwise"
        let cfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
        reloadStopButton.setImage(UIImage(systemName: sym, withConfiguration: cfg), for: .normal)
    }

    func updateState(
        urlString: String,
        space: BrowserSpace,
        canGoBack: Bool,
        canGoForward: Bool,
        isLoading: Bool,
        progress: Double,
        tabCount: Int
    ) {
        backButton.isEnabled = canGoBack
        backButton.alpha = canGoBack ? 1.0 : 0.34
        forwardButton.isEnabled = canGoForward
        forwardButton.alpha = canGoForward ? 1.0 : 0.34
        updateReloadIcon(loading: isLoading)

        let isStart = urlString.isEmpty
        reloadStopButton.isHidden = isStart
        hideBarButton.isHidden = isStart
        let domain = isStart ? "搜索或输入网址" : JBURLHelper.displayDomain(urlString)
        domainLabel.text = domain
        domainLabel.textColor = isStart ? .secondaryLabel : .label

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if space.isIncognito {
            securityIcon.image = UIImage(systemName: "eye.slash.fill", withConfiguration: iconCfg)
            securityIcon.tintColor = .systemPurple
        } else if isStart {
            securityIcon.image = UIImage(systemName: "magnifyingglass", withConfiguration: iconCfg)
            securityIcon.tintColor = .secondaryLabel
        } else if urlString.lowercased().hasPrefix("https://") {
            securityIcon.image = UIImage(systemName: "lock.fill", withConfiguration: iconCfg)
            securityIcon.tintColor = JBGlassPalette.foreground(for: .emerald)
        } else {
            securityIcon.image = UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration: iconCfg)
            securityIcon.tintColor = .systemOrange
        }

        if isLoading && progress < 0.99 {
            progressView.isHidden = false
            progressView.setProgress(Float(max(0.06, progress)), animated: true)
        } else {
            progressView.isHidden = true
            progressView.setProgress(0, animated: false)
        }

        tabCountLabel.text = tabCount > 99 ? "99" : "\(max(1, tabCount))"
        if let badgeBox = tabCountLabel.superview {
            badgeBox.layer.borderColor = (space.isIncognito ? UIColor.systemPurple : UIColor.label).cgColor
        }
        tabCountLabel.textColor = space.isIncognito ? .systemPurple : .label
    }

    @objc private func handleCapsulePan(_ pan: UIPanGestureRecognizer) {
        let tx = pan.translation(in: addressCapsule).x
        switch pan.state {
        case .began:
            didTriggerSwipeInGesture = false
            onUserInteracted?()
        case .changed:
            let damped = max(-26, min(26, tx * 0.35))
            domainLabel.transform = CGAffineTransform(translationX: damped, y: 0)
            if !didTriggerSwipeInGesture && abs(tx) >= 46 {
                didTriggerSwipeInGesture = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onSwipeAddressStep?(tx < 0 ? 1 : -1)
            }
        case .ended, .cancelled, .failed:
            UIView.animate(withDuration: 0.18) {
                self.domainLabel.transform = .identity
            }
        default:
            break
        }
    }

    @objc private func backTapped() {
        onUserInteracted?()
        onTapBack?()
    }
    @objc private func forwardTapped() {
        onUserInteracted?()
        onTapForward?()
    }
    @objc private func addressTapped() {
        onUserInteracted?()
        onTapAddress?()
    }
    @objc private func reloadStopTapped() {
        onUserInteracted?()
        onTapReloadOrStop?()
    }
    @objc private func tabsTapped() {
        onUserInteracted?()
        onTapTabs?()
    }
    @objc private func moreTapped() {
        onUserInteracted?()
        onTapMore?()
    }
    @objc private func hideBarTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapHideBar?()
    }
}

// MARK: - JetWeb Draggable Translucent Floating Glass Pill (Shown When Address Bar Auto-Hides)

final class FloatingBrowserIslandView: UIView {
    var onTapExpand: (() -> Void)?
    var onLongPressMenu: (() -> Void)?
    var onDragDelta: ((CGPoint) -> Void)?
    var onDragEnded: (() -> Void)?

    private let pillBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let dotView = UIView()
    private let titleLabel = UILabel()
    private let expandIcon = UIImageView()
    private var idleFadeWorkItem: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 5)

        pillBlur.translatesAutoresizingMaskIntoConstraints = false
        pillBlur.layer.cornerRadius = 18
        pillBlur.layer.cornerCurve = .continuous
        pillBlur.clipsToBounds = true
        addSubview(pillBlur)

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.layer.cornerRadius = 3.5
        dotView.backgroundColor = .systemGreen
        dotView.isUserInteractionEnabled = false

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.text = "展开底栏"

        expandIcon.translatesAutoresizingMaskIntoConstraints = false
        expandIcon.image = UIImage(
            systemName: "chevron.up",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        )
        expandIcon.tintColor = .secondaryLabel
        expandIcon.contentMode = .scaleAspectFit
        expandIcon.setContentHuggingPriority(.required, for: .horizontal)
        expandIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [dotView, titleLabel, expandIcon])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.isUserInteractionEnabled = false
        pillBlur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            widthAnchor.constraint(lessThanOrEqualToConstant: 176),

            pillBlur.topAnchor.constraint(equalTo: topAnchor),
            pillBlur.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillBlur.trailingAnchor.constraint(equalTo: trailingAnchor),
            pillBlur.bottomAnchor.constraint(equalTo: bottomAnchor),

            dotView.widthAnchor.constraint(equalToConstant: 7),
            dotView.heightAnchor.constraint(equalToConstant: 7),

            stack.leadingAnchor.constraint(equalTo: pillBlur.contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: pillBlur.contentView.trailingAnchor, constant: -11),
            stack.centerYAnchor.constraint(equalTo: pillBlur.contentView.centerYAnchor)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        pillBlur.addGestureRecognizer(tap)

        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        lp.minimumPressDuration = 0.38
        pillBlur.addGestureRecognizer(lp)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pillBlur.addGestureRecognizer(pan)

        updateSpecularBorder()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 18).cgPath
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateSpecularBorder()
    }

    func updateSpecularBorder() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        pillBlur.layer.borderWidth = 1.0 / UIScreen.main.scale
        pillBlur.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.20 : 0.76).cgColor
    }

    func updateInfo(domain: String, tabCount: Int, isIncognito: Bool, isBottomMode: Bool) {
        let shortHost = domain.isEmpty ? "底栏" : domain
        titleLabel.text = "\(shortHost) · \(max(1, tabCount))"
        dotView.backgroundColor = isIncognito ? .systemPurple : .systemGreen
        let sym = isBottomMode ? "chevron.up" : "chevron.down"
        expandIcon.image = UIImage(
            systemName: sym,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        )
    }

    func pulseAndScheduleIdleDim() {
        idleFadeWorkItem?.cancel()
        UIView.animate(withDuration: 0.16) {
            self.alpha = 0.96
        }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.35) {
                self?.alpha = 0.68
            }
        }
        idleFadeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    @objc private func handleTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapExpand?()
    }

    @objc private func handleLongPress(_ gr: UILongPressGestureRecognizer) {
        if gr.state == .began {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            pulseAndScheduleIdleDim()
            onLongPressMenu?()
        }
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: superview)
        pan.setTranslation(.zero, in: superview)
        switch pan.state {
        case .began:
            idleFadeWorkItem?.cancel()
            alpha = 1.0
        case .changed:
            onDragDelta?(delta)
        case .ended, .cancelled, .failed:
            onDragEnded?()
            pulseAndScheduleIdleDim()
        default:
            break
        }
    }
}

// MARK: - Find-in-Page Floating Bar

final class FindInPageBarView: UIView, UITextFieldDelegate {
    var onQueryChanged: ((String) -> Void)?
    var onNavigateMatch: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let textField = UITextField()
    private let countLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        let isDark = (traitCollection.userInterfaceStyle == .dark)
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderWidth = 1.0 / UIScreen.main.scale
        blur.layer.borderColor = JBGlassPalette.specularBorderColor(isDark: isDark)
        addSubview(blur)

        textField.placeholder = "页内查找关键词…"
        textField.font = .systemFont(ofSize: 14)
        textField.returnKeyType = .search
        textField.clearButtonMode = .whileEditing
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.delegate = self
        textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        countLabel.textColor = .secondaryLabel
        countLabel.text = "0/0"
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        let prevBtn = UIButton(type: .system)
        prevBtn.setImage(UIImage(systemName: "chevron.up"), for: .normal)
        prevBtn.addTarget(self, action: #selector(prevTapped), for: .touchUpInside)
        prevBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true

        let nextBtn = UIButton(type: .system)
        nextBtn.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        nextBtn.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)
        nextBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true

        let doneBtn = UIButton(type: .system)
        doneBtn.setTitle("完成", for: .normal)
        doneBtn.titleLabel?.font = .systemFont(ofSize: 13.5, weight: .semibold)
        doneBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        doneBtn.setContentHuggingPriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [textField, countLabel, prevBtn, nextBtn, doneBtn])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        blur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        blur.layer.borderColor = JBGlassPalette.specularBorderColor(isDark: traitCollection.userInterfaceStyle == .dark)
    }

    func activate() {
        isHidden = false
        textField.becomeFirstResponder()
    }

    func deactivate() {
        textField.resignFirstResponder()
        textField.text = ""
        countLabel.text = "0/0"
        isHidden = true
    }

    func updateCount(current: Int, total: Int) {
        countLabel.text = total > 0 ? "\(current)/\(total)" : "0/0"
    }

    @objc private func editingChanged() {
        onQueryChanged?(textField.text ?? "")
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onNavigateMatch?(true)
        return false
    }

    @objc private func prevTapped() { onNavigateMatch?(false) }
    @objc private func nextTapped() { onNavigateMatch?(true) }
    @objc private func closeTapped() { onClose?() }
}

// MARK: - Keyboard-Docked Omnibar URL & Search Input Overlay

final class AddressOmnibarOverlay: UIView, UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate {
    var onSubmitInput: ((String) -> Void)?
    var onSelectEngine: ((SearchEngine) -> Void)?
    var onCancel: (() -> Void)?

    private struct SuggestionItem {
        let title: String
        let subtitle: String
        let urlOrQuery: String
        let symbol: String
    }

    private let dimBackdrop = UIControl()
    private let suggestionsCard = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let inputDock = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let engineButton = UIButton(type: .system)
    private let textField = UITextField()
    private var dockBottomConstraint: NSLayoutConstraint!
    private var suggestionsHeightConstraint: NSLayoutConstraint!

    private var currentEngine: SearchEngine = .google
    private var suggestions: [SuggestionItem] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        buildUI()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let spec = JBGlassPalette.specularBorderColor(isDark: traitCollection.userInterfaceStyle == .dark)
        inputDock.layer.borderColor = spec
        suggestionsCard.layer.borderColor = spec
    }

    private func buildUI() {
        dimBackdrop.translatesAutoresizingMaskIntoConstraints = false
        dimBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.30)
        dimBackdrop.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        addSubview(dimBackdrop)

        let spec = JBGlassPalette.specularBorderColor(isDark: traitCollection.userInterfaceStyle == .dark)

        suggestionsCard.translatesAutoresizingMaskIntoConstraints = false
        suggestionsCard.layer.cornerRadius = 20
        suggestionsCard.layer.cornerCurve = .continuous
        suggestionsCard.layer.borderWidth = 1.0 / UIScreen.main.scale
        suggestionsCard.layer.borderColor = spec
        suggestionsCard.clipsToBounds = true
        addSubview(suggestionsCard)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 50
        tableView.keyboardDismissMode = .none
        suggestionsCard.contentView.addSubview(tableView)

        inputDock.translatesAutoresizingMaskIntoConstraints = false
        inputDock.layer.cornerRadius = 22
        inputDock.layer.cornerCurve = .continuous
        inputDock.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        inputDock.clipsToBounds = true
        inputDock.layer.borderWidth = 1.0 / UIScreen.main.scale
        inputDock.layer.borderColor = spec
        addSubview(inputDock)

        let tokenScroll = UIScrollView()
        tokenScroll.showsHorizontalScrollIndicator = false
        tokenScroll.translatesAutoresizingMaskIntoConstraints = false
        let tokenStack = UIStackView()
        tokenStack.translatesAutoresizingMaskIntoConstraints = false
        tokenStack.axis = .horizontal
        tokenStack.spacing = 6

        var engCfg = UIButton.Configuration.tinted()
        engCfg.cornerStyle = .capsule
        engCfg.buttonSize = .mini
        engCfg.imagePadding = 4
        engineButton.configuration = engCfg
        engineButton.showsMenuAsPrimaryAction = true
        tokenStack.addArrangedSubview(engineButton)

        let pasteChip = makeQuickTokenButton(title: "粘贴直达", symbol: "doc.on.clipboard") { [weak self] in
            if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                self?.onSubmitInput?(str)
            }
        }
        tokenStack.addArrangedSubview(pasteChip)

        for tok in ["https://", "www.", ".com", ".cn", "/", ":"] {
            tokenStack.addArrangedSubview(makeQuickTokenButton(title: tok, symbol: nil) { [weak self] in
                self?.insertToken(tok)
            })
        }

        tokenScroll.addSubview(tokenStack)
        NSLayoutConstraint.activate([
            tokenScroll.heightAnchor.constraint(equalToConstant: 30),
            tokenStack.topAnchor.constraint(equalTo: tokenScroll.contentLayoutGuide.topAnchor),
            tokenStack.bottomAnchor.constraint(equalTo: tokenScroll.contentLayoutGuide.bottomAnchor),
            tokenStack.leadingAnchor.constraint(equalTo: tokenScroll.contentLayoutGuide.leadingAnchor, constant: 12),
            tokenStack.trailingAnchor.constraint(equalTo: tokenScroll.contentLayoutGuide.trailingAnchor, constant: -12),
            tokenStack.centerYAnchor.constraint(equalTo: tokenScroll.frameLayoutGuide.centerYAnchor)
        ])

        let fieldWrap = UIView()
        fieldWrap.backgroundColor = .tertiarySystemFill
        fieldWrap.layer.cornerRadius = 14
        fieldWrap.layer.cornerCurve = .continuous
        fieldWrap.translatesAutoresizingMaskIntoConstraints = false

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholder = "输入网址或搜索词"
        textField.font = .systemFont(ofSize: 15.5, weight: .medium)
        textField.clearButtonMode = .whileEditing
        textField.returnKeyType = .go
        textField.keyboardType = .webSearch
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.smartDashesType = .no
        textField.smartQuotesType = .no
        textField.delegate = self
        textField.addTarget(self, action: #selector(textDidChange), for: .editingChanged)
        fieldWrap.addSubview(textField)

        NSLayoutConstraint.activate([
            fieldWrap.heightAnchor.constraint(equalToConstant: 40),
            textField.leadingAnchor.constraint(equalTo: fieldWrap.leadingAnchor, constant: 12),
            textField.trailingAnchor.constraint(equalTo: fieldWrap.trailingAnchor, constant: -8),
            textField.centerYAnchor.constraint(equalTo: fieldWrap.centerYAnchor)
        ])

        let cancelBtn = UIButton(type: .system)
        cancelBtn.setTitle("取消", for: .normal)
        cancelBtn.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        cancelBtn.setContentHuggingPriority(.required, for: .horizontal)
        cancelBtn.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)

        let inputRow = UIStackView(arrangedSubviews: [fieldWrap, cancelBtn])
        inputRow.axis = .horizontal
        inputRow.spacing = 10
        inputRow.alignment = .center
        inputRow.translatesAutoresizingMaskIntoConstraints = false

        inputDock.contentView.addSubview(tokenScroll)
        inputDock.contentView.addSubview(inputRow)

        dockBottomConstraint = inputDock.bottomAnchor.constraint(equalTo: bottomAnchor)
        suggestionsHeightConstraint = suggestionsCard.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            dimBackdrop.topAnchor.constraint(equalTo: topAnchor),
            dimBackdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            dimBackdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            dimBackdrop.bottomAnchor.constraint(equalTo: bottomAnchor),

            inputDock.leadingAnchor.constraint(equalTo: leadingAnchor),
            inputDock.trailingAnchor.constraint(equalTo: trailingAnchor),
            dockBottomConstraint,

            tokenScroll.topAnchor.constraint(equalTo: inputDock.contentView.topAnchor, constant: 8),
            tokenScroll.leadingAnchor.constraint(equalTo: inputDock.contentView.leadingAnchor),
            tokenScroll.trailingAnchor.constraint(equalTo: inputDock.contentView.trailingAnchor),

            inputRow.topAnchor.constraint(equalTo: tokenScroll.bottomAnchor, constant: 7),
            inputRow.leadingAnchor.constraint(equalTo: inputDock.contentView.leadingAnchor, constant: 12),
            inputRow.trailingAnchor.constraint(equalTo: inputDock.contentView.trailingAnchor, constant: -14),
            inputRow.bottomAnchor.constraint(equalTo: inputDock.contentView.bottomAnchor, constant: -10),

            suggestionsCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            suggestionsCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            suggestionsCard.bottomAnchor.constraint(equalTo: inputDock.topAnchor, constant: -8),
            suggestionsCard.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor, constant: 8),
            suggestionsHeightConstraint,

            tableView.topAnchor.constraint(equalTo: suggestionsCard.contentView.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: suggestionsCard.contentView.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: suggestionsCard.contentView.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: suggestionsCard.contentView.bottomAnchor)
        ])
    }

    private func makeQuickTokenButton(title: String, symbol: String?, handler: @escaping () -> Void) -> UIButton {
        var cfg = UIButton.Configuration.gray()
        cfg.title = title
        if let symbol = symbol {
            cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
            cfg.imagePadding = 4
        }
        cfg.cornerStyle = .capsule
        cfg.buttonSize = .mini
        let btn = UIButton(type: .system)
        btn.configuration = cfg
        btn.addAction(UIAction { _ in handler() }, for: .touchUpInside)
        return btn
    }

    private func rebuildEngineMenu() {
        var cfg = engineButton.configuration ?? .tinted()
        cfg.title = currentEngine.displayName
        cfg.image = UIImage(systemName: currentEngine.symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
        engineButton.configuration = cfg

        let actions = SearchEngine.allCases.map { eng in
            UIAction(
                title: eng.displayName,
                image: UIImage(systemName: eng.symbolName),
                state: (eng == currentEngine) ? .on : .off
            ) { [weak self] _ in
                self?.currentEngine = eng
                self?.rebuildEngineMenu()
                self?.onSelectEngine?(eng)
            }
        }
        engineButton.menu = UIMenu(title: "切换搜索引擎", children: actions)
    }

    func presentOmnibar(initialURL: String, engine: SearchEngine) {
        currentEngine = engine
        rebuildEngineMenu()
        textField.text = initialURL
        isHidden = false
        alpha = 0
        reloadSuggestions(for: initialURL)
        UIView.animate(withDuration: 0.18) {
            self.alpha = 1
        }
        textField.becomeFirstResponder()
        if !initialURL.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.textField.selectAll(nil)
            }
        }
    }

    func dismissOmnibar() {
        textField.resignFirstResponder()
        UIView.animate(withDuration: 0.16, animations: {
            self.alpha = 0
        }, completion: { _ in
            self.isHidden = true
        })
    }

    private func insertToken(_ token: String) {
        textField.insertText(token)
        reloadSuggestions(for: textField.text ?? "")
    }

    @objc private func textDidChange() {
        reloadSuggestions(for: textField.text ?? "")
    }

    private func reloadSuggestions(for query: String) {
        var items: [SuggestionItem] = []
        let bms = BookmarkSyncEngine.shared.search(query, limit: 4)
        for bm in bms {
            items.append(SuggestionItem(
                title: bm.title,
                subtitle: bm.urlString,
                urlOrQuery: bm.urlString,
                symbol: bm.isFavorite ? "star.fill" : "bookmark.fill"
            ))
        }
        let hist = HistoryStore.shared.search(query, limit: 4)
        for h in hist where !items.contains(where: { $0.urlOrQuery == h.urlString }) {
            items.append(SuggestionItem(
                title: h.title,
                subtitle: h.urlString,
                urlOrQuery: h.urlString,
                symbol: "clock"
            ))
        }
        suggestions = Array(items.prefix(6))
        tableView.reloadData()
        suggestionsHeightConstraint.constant = CGFloat(suggestions.count) * 50.0
        suggestionsCard.isHidden = suggestions.isEmpty
    }

    @objc private func handleKeyboardFrame(_ note: Notification) {
        guard let info = note.userInfo,
              let endVal = info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return }
        let endFrameInView = convert(endVal.cgRectValue, from: nil)
        let overlap = max(0, bounds.maxY - endFrameInView.minY)
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        dockBottomConstraint.constant = -overlap
        UIView.animate(withDuration: duration) {
            self.layoutIfNeeded()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let raw = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return false }
        onSubmitInput?(raw)
        return true
    }

    @objc private func cancelTapped() {
        onCancel?()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        suggestions.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let reuse = "SuggestCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuse)
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: reuse)
        let item = suggestions[indexPath.row]
        cell.backgroundColor = .clear
        cell.imageView?.image = UIImage(systemName: item.symbol)
        cell.imageView?.tintColor = (item.symbol == "star.fill") ? .systemOrange : .systemBlue
        cell.textLabel?.text = item.title
        cell.textLabel?.font = .systemFont(ofSize: 13.5, weight: .semibold)
        cell.detailTextLabel?.text = item.subtitle
        cell.detailTextLabel?.font = .systemFont(ofSize: 11.5)
        cell.detailTextLabel?.textColor = .secondaryLabel
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = suggestions[indexPath.row]
        onSubmitInput?(item.urlOrQuery)
    }
}
