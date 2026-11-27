import UIKit

// MARK: - Floating Capsule Address Bar (Supports Bottom & Top Modes + Swipe Tab Switch + Scroll Collapse)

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
    /// direction: -1 = swipe right (previous tab), +1 = swipe left (next tab or create new at rightmost)
    var onSwipeAddressStep: ((Int) -> Void)?

    private let shadowWrap = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let fullRowStack = UIStackView()

    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)
    private let addressCapsule = UIControl()
    private let securityIcon = UIImageView()
    private let domainLabel = UILabel()
    private let reloadStopButton = UIButton(type: .system)
    private let progressView = UIProgressView(progressViewStyle: .bar)

    private let tabCountButton = UIButton(type: .system)
    private let tabCountLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    private let collapsedLabel = UILabel()
    private var heightConstraint: NSLayoutConstraint!

    private(set) var isCollapsed: Bool = false
    private var isLoadingPage: Bool = false
    private var didTriggerSwipeInGesture: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        shadowWrap.translatesAutoresizingMaskIntoConstraints = false
        shadowWrap.layer.shadowColor = UIColor.black.cgColor
        shadowWrap.layer.shadowOpacity = 0.14
        shadowWrap.layer.shadowRadius = 16
        shadowWrap.layer.shadowOffset = CGSize(width: 0, height: 5)
        addSubview(shadowWrap)

        blurView.translatesAutoresizingMaskIntoConstraints = false
        blurView.layer.cornerRadius = 24
        blurView.layer.cornerCurve = .continuous
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = 1.0 / UIScreen.main.scale
        blurView.layer.borderColor = UIColor.separator.withAlphaComponent(0.36).cgColor
        shadowWrap.addSubview(blurView)

        heightConstraint = blurView.heightAnchor.constraint(equalToConstant: 52)

        NSLayoutConstraint.activate([
            shadowWrap.topAnchor.constraint(equalTo: topAnchor),
            shadowWrap.leadingAnchor.constraint(equalTo: leadingAnchor),
            shadowWrap.trailingAnchor.constraint(equalTo: trailingAnchor),
            shadowWrap.bottomAnchor.constraint(equalTo: bottomAnchor),

            blurView.topAnchor.constraint(equalTo: shadowWrap.topAnchor),
            blurView.leadingAnchor.constraint(equalTo: shadowWrap.leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: shadowWrap.trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: shadowWrap.bottomAnchor),
            heightConstraint
        ])

        // Navigation buttons
        configureIconButton(backButton, symbol: "chevron.left", action: #selector(backTapped))
        configureIconButton(forwardButton, symbol: "chevron.right", action: #selector(forwardTapped))
        configureIconButton(moreButton, symbol: "ellipsis.circle", action: #selector(moreTapped))

        // Address Capsule
        addressCapsule.translatesAutoresizingMaskIntoConstraints = false
        addressCapsule.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.85)
        addressCapsule.layer.cornerRadius = 17
        addressCapsule.layer.cornerCurve = .continuous
        addressCapsule.clipsToBounds = true
        addressCapsule.addTarget(self, action: #selector(addressTapped), for: .touchUpInside)

        securityIcon.translatesAutoresizingMaskIntoConstraints = false
        securityIcon.contentMode = .scaleAspectFit
        securityIcon.tintColor = .secondaryLabel
        securityIcon.setContentHuggingPriority(.required, for: .horizontal)
        addressCapsule.addSubview(securityIcon)

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 14, weight: .semibold)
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

        NSLayoutConstraint.activate([
            addressCapsule.heightAnchor.constraint(equalToConstant: 36),

            securityIcon.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor, constant: 11),
            securityIcon.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            securityIcon.widthAnchor.constraint(equalToConstant: 14),
            securityIcon.heightAnchor.constraint(equalToConstant: 14),

            domainLabel.leadingAnchor.constraint(equalTo: securityIcon.trailingAnchor, constant: 6),
            domainLabel.trailingAnchor.constraint(equalTo: reloadStopButton.leadingAnchor, constant: -4),
            domainLabel.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),

            reloadStopButton.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor, constant: -6),
            reloadStopButton.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            reloadStopButton.widthAnchor.constraint(equalToConstant: 28),
            reloadStopButton.heightAnchor.constraint(equalToConstant: 28),

            progressView.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: addressCapsule.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])

        let swipePan = UIPanGestureRecognizer(target: self, action: #selector(handleCapsulePan(_:)))
        addressCapsule.addGestureRecognizer(swipePan)

        // Tab count squircle button + long-press quick menu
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
        badgeBox.layer.cornerRadius = 6
        badgeBox.layer.cornerCurve = .continuous
        badgeBox.layer.borderWidth = 1.6
        badgeBox.layer.borderColor = UIColor.label.cgColor
        badgeBox.isUserInteractionEnabled = false
        tabCountButton.addSubview(badgeBox)

        tabCountLabel.translatesAutoresizingMaskIntoConstraints = false
        tabCountLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        tabCountLabel.textColor = .label
        tabCountLabel.textAlignment = .center
        tabCountLabel.text = "1"
        badgeBox.addSubview(tabCountLabel)

        NSLayoutConstraint.activate([
            tabCountButton.widthAnchor.constraint(equalToConstant: 34),
            tabCountButton.heightAnchor.constraint(equalToConstant: 36),
            badgeBox.centerXAnchor.constraint(equalTo: tabCountButton.centerXAnchor),
            badgeBox.centerYAnchor.constraint(equalTo: tabCountButton.centerYAnchor),
            badgeBox.widthAnchor.constraint(equalToConstant: 20),
            badgeBox.heightAnchor.constraint(equalToConstant: 20),
            tabCountLabel.centerXAnchor.constraint(equalTo: badgeBox.centerXAnchor),
            tabCountLabel.centerYAnchor.constraint(equalTo: badgeBox.centerYAnchor)
        ])

        fullRowStack.translatesAutoresizingMaskIntoConstraints = false
        fullRowStack.axis = .horizontal
        fullRowStack.alignment = .center
        fullRowStack.spacing = 6
        fullRowStack.addArrangedSubview(backButton)
        fullRowStack.addArrangedSubview(forwardButton)
        fullRowStack.addArrangedSubview(addressCapsule)
        fullRowStack.addArrangedSubview(tabCountButton)
        fullRowStack.addArrangedSubview(moreButton)
        blurView.contentView.addSubview(fullRowStack)

        collapsedLabel.translatesAutoresizingMaskIntoConstraints = false
        collapsedLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        collapsedLabel.textColor = .secondaryLabel
        collapsedLabel.textAlignment = .center
        collapsedLabel.alpha = 0
        collapsedLabel.isUserInteractionEnabled = false
        blurView.contentView.addSubview(collapsedLabel)

        let expandTap = UITapGestureRecognizer(target: self, action: #selector(handleCollapsedTap))
        expandTap.cancelsTouchesInView = false
        blurView.contentView.addGestureRecognizer(expandTap)

        NSLayoutConstraint.activate([
            fullRowStack.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 8),
            fullRowStack.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -8),
            fullRowStack.centerYAnchor.constraint(equalTo: blurView.contentView.centerYAnchor),

            collapsedLabel.centerXAnchor.constraint(equalTo: blurView.contentView.centerXAnchor),
            collapsedLabel.centerYAnchor.constraint(equalTo: blurView.contentView.centerYAnchor),
            collapsedLabel.leadingAnchor.constraint(greaterThanOrEqualTo: blurView.contentView.leadingAnchor, constant: 16),
            collapsedLabel.trailingAnchor.constraint(lessThanOrEqualTo: blurView.contentView.trailingAnchor, constant: -16)
        ])

        updateReloadIcon(loading: false)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if let badgeBox = tabCountLabel.superview {
            badgeBox.layer.borderColor = UIColor.label.cgColor
        }
    }

    private func configureIconButton(_ btn: UIButton, symbol: String, action: Selector) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
        btn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        btn.tintColor = .label
        btn.widthAnchor.constraint(equalToConstant: 32).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
        btn.addTarget(self, action: action, for: .touchUpInside)
    }

    private func updateReloadIcon(loading: Bool) {
        let sym = loading ? "xmark" : "arrow.clockwise"
        let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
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
        backButton.alpha = canGoBack ? 1.0 : 0.35
        forwardButton.isEnabled = canGoForward
        forwardButton.alpha = canGoForward ? 1.0 : 0.35
        isLoadingPage = isLoading
        updateReloadIcon(loading: isLoading)

        let isStart = urlString.isEmpty
        reloadStopButton.isHidden = isStart
        let domain = isStart ? "搜索或输入网址" : JBURLHelper.displayDomain(urlString)
        domainLabel.text = domain
        domainLabel.textColor = isStart ? .secondaryLabel : .label
        collapsedLabel.text = isStart ? "JetBrowser" : domain

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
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

    func setCollapsed(_ collapsed: Bool, animated: Bool) {
        guard isCollapsed != collapsed else { return }
        isCollapsed = collapsed
        heightConstraint.constant = collapsed ? 26 : 52
        blurView.layer.cornerRadius = collapsed ? 13 : 24

        let updates = {
            self.fullRowStack.alpha = collapsed ? 0 : 1
            self.collapsedLabel.alpha = collapsed ? 1 : 0
            self.superview?.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: updates)
        } else {
            updates()
        }
    }

    @objc private func handleCollapsedTap() {
        if isCollapsed {
            setCollapsed(false, animated: true)
        }
    }

    @objc private func handleCapsulePan(_ pan: UIPanGestureRecognizer) {
        let tx = pan.translation(in: addressCapsule).x
        switch pan.state {
        case .began:
            didTriggerSwipeInGesture = false
        case .changed:
            let damped = max(-26, min(26, tx * 0.35))
            domainLabel.transform = CGAffineTransform(translationX: damped, y: 0)
            if !didTriggerSwipeInGesture && abs(tx) >= 46 {
                didTriggerSwipeInGesture = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                // Swipe left (tx < 0) -> next tab (+1); Swipe right (tx > 0) -> previous tab (-1)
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

    @objc private func backTapped() { onTapBack?() }
    @objc private func forwardTapped() { onTapForward?() }
    @objc private func addressTapped() {
        if isCollapsed {
            setCollapsed(false, animated: true)
            return
        }
        onTapAddress?()
    }
    @objc private func reloadStopTapped() { onTapReloadOrStop?() }
    @objc private func tabsTapped() { onTapTabs?() }
    @objc private func moreTapped() { onTapMore?() }
}

// MARK: - Find-in-Page Floating Bar

final class FindInPageBarView: UIView, UITextFieldDelegate {
    var onQueryChanged: ((String) -> Void)?
    var onNavigateMatch: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let textField = UITextField()
    private let countLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderWidth = 1.0 / UIScreen.main.scale
        blur.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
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
    private let inputDock = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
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

    private func buildUI() {
        dimBackdrop.translatesAutoresizingMaskIntoConstraints = false
        dimBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        dimBackdrop.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        addSubview(dimBackdrop)

        suggestionsCard.translatesAutoresizingMaskIntoConstraints = false
        suggestionsCard.layer.cornerRadius = 18
        suggestionsCard.layer.cornerCurve = .continuous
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
        inputDock.layer.cornerRadius = 20
        inputDock.layer.cornerCurve = .continuous
        inputDock.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        inputDock.clipsToBounds = true
        inputDock.layer.borderWidth = 1.0 / UIScreen.main.scale
        inputDock.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        addSubview(inputDock)

        // Token Helper Scroll Row
        let tokenScroll = UIScrollView()
        tokenScroll.showsHorizontalScrollIndicator = false
        tokenScroll.translatesAutoresizingMaskIntoConstraints = false
        let tokenStack = UIStackView()
        tokenStack.translatesAutoresizingMaskIntoConstraints = false
        tokenStack.axis = .horizontal
        tokenStack.spacing = 6

        // Engine Switcher Menu Button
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

        // Main Text Field + Cancel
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
