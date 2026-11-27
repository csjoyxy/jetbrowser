import UIKit

final class BottomBarView: UIView {
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    var onAddressTap: (() -> Void)?
    var onReloadOrStop: (() -> Void)?
    var onTabsTap: (() -> Void)?
    var onTabsLongPress: (() -> Void)?
    var onMenuTap: (() -> Void)?
    var onSwipePreviousTab: (() -> Void)?
    var onSwipeNextOrNewTab: (() -> Void)?

    private let shadowWrap = UIView()
    private let glassCapsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let progressBar = UIProgressView(progressViewStyle: .bar)

    private let backBtn = UIButton(type: .system)
    private let addressControl = UIControl()
    private let statusIconView = UIImageView()
    private let domainLabel = UILabel()
    private let spaceTagLabel = UILabel()
    private let reloadBtn = UIButton(type: .system)
    private let tabsBtn = UIButton(type: .system)
    private let tabCountLabel = UILabel()
    private let menuBtn = UIButton(type: .system)

    private var capsuleHeightConstraint: NSLayoutConstraint!
    private var isCompactMode: Bool = false
    private var isCurrentlyLoading: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        shadowWrap.translatesAutoresizingMaskIntoConstraints = false
        shadowWrap.layer.shadowColor = UIColor.black.cgColor
        shadowWrap.layer.shadowOpacity = 0.16
        shadowWrap.layer.shadowRadius = 16
        shadowWrap.layer.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(shadowWrap)

        glassCapsule.translatesAutoresizingMaskIntoConstraints = false
        glassCapsule.layer.cornerRadius = 24
        glassCapsule.layer.cornerCurve = .continuous
        glassCapsule.clipsToBounds = true
        shadowWrap.addSubview(glassCapsule)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.progressTintColor = .systemBlue
        progressBar.trackTintColor = .clear
        progressBar.isHidden = true
        glassCapsule.contentView.addSubview(progressBar)

        let backCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        backBtn.translatesAutoresizingMaskIntoConstraints = false
        backBtn.setImage(UIImage(systemName: "chevron.backward", withConfiguration: backCfg), for: .normal)
        backBtn.tintColor = .label
        backBtn.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        let backLP = UILongPressGestureRecognizer(target: self, action: #selector(backLongPressed(_:)))
        backLP.minimumPressDuration = 0.4
        backBtn.addGestureRecognizer(backLP)

        addressControl.translatesAutoresizingMaskIntoConstraints = false
        addressControl.addTarget(self, action: #selector(addressTapped), for: .touchUpInside)

        statusIconView.translatesAutoresizingMaskIntoConstraints = false
        statusIconView.contentMode = .scaleAspectFit
        statusIconView.isUserInteractionEnabled = false

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        domainLabel.textColor = .label
        domainLabel.lineBreakMode = .byTruncatingMiddle
        domainLabel.textAlignment = .center
        domainLabel.isUserInteractionEnabled = false
        domainLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        spaceTagLabel.translatesAutoresizingMaskIntoConstraints = false
        spaceTagLabel.font = .systemFont(ofSize: 10, weight: .bold)
        spaceTagLabel.textColor = .white
        spaceTagLabel.backgroundColor = .systemPurple
        spaceTagLabel.layer.cornerRadius = 5
        spaceTagLabel.layer.cornerCurve = .continuous
        spaceTagLabel.clipsToBounds = true
        spaceTagLabel.isHidden = true
        spaceTagLabel.isUserInteractionEnabled = false
        spaceTagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let addrInner = UIStackView(arrangedSubviews: [statusIconView, domainLabel, spaceTagLabel])
        addrInner.translatesAutoresizingMaskIntoConstraints = false
        addrInner.axis = .horizontal
        addrInner.alignment = .center
        addrInner.spacing = 5
        addrInner.isUserInteractionEnabled = false
        addressControl.addSubview(addrInner)

        let reloadCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        reloadBtn.translatesAutoresizingMaskIntoConstraints = false
        reloadBtn.setImage(UIImage(systemName: "arrow.clockwise", withConfiguration: reloadCfg), for: .normal)
        reloadBtn.tintColor = .label
        reloadBtn.addTarget(self, action: #selector(reloadTapped), for: .touchUpInside)

        tabsBtn.translatesAutoresizingMaskIntoConstraints = false
        tabsBtn.addTarget(self, action: #selector(tabsTapped), for: .touchUpInside)
        let tabsLP = UILongPressGestureRecognizer(target: self, action: #selector(tabsLongPressed(_:)))
        tabsLP.minimumPressDuration = 0.42
        tabsBtn.addGestureRecognizer(tabsLP)

        tabCountLabel.translatesAutoresizingMaskIntoConstraints = false
        tabCountLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .bold)
        tabCountLabel.textColor = .label
        tabCountLabel.textAlignment = .center
        tabCountLabel.layer.cornerRadius = 6
        tabCountLabel.layer.cornerCurve = .continuous
        tabCountLabel.layer.borderWidth = 1.6
        tabCountLabel.layer.borderColor = UIColor.label.cgColor
        tabCountLabel.isUserInteractionEnabled = false
        tabsBtn.addSubview(tabCountLabel)

        let menuCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        menuBtn.translatesAutoresizingMaskIntoConstraints = false
        menuBtn.setImage(UIImage(systemName: "ellipsis", withConfiguration: menuCfg), for: .normal)
        menuBtn.tintColor = .label
        menuBtn.addTarget(self, action: #selector(menuTapped), for: .touchUpInside)

        let hStack = UIStackView(arrangedSubviews: [backBtn, addressControl, reloadBtn, tabsBtn, menuBtn])
        hStack.translatesAutoresizingMaskIntoConstraints = false
        hStack.axis = .horizontal
        hStack.alignment = .center
        hStack.spacing = 2
        glassCapsule.contentView.addSubview(hStack)

        capsuleHeightConstraint = glassCapsule.heightAnchor.constraint(equalToConstant: 48)

        NSLayoutConstraint.activate([
            shadowWrap.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            shadowWrap.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            shadowWrap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            shadowWrap.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            glassCapsule.topAnchor.constraint(equalTo: shadowWrap.topAnchor),
            glassCapsule.leadingAnchor.constraint(equalTo: shadowWrap.leadingAnchor),
            glassCapsule.trailingAnchor.constraint(equalTo: shadowWrap.trailingAnchor),
            glassCapsule.bottomAnchor.constraint(equalTo: shadowWrap.bottomAnchor),
            capsuleHeightConstraint,

            progressBar.leadingAnchor.constraint(equalTo: glassCapsule.contentView.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: glassCapsule.contentView.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: glassCapsule.contentView.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 2.2),

            hStack.leadingAnchor.constraint(equalTo: glassCapsule.contentView.leadingAnchor, constant: 6),
            hStack.trailingAnchor.constraint(equalTo: glassCapsule.contentView.trailingAnchor, constant: -6),
            hStack.centerYAnchor.constraint(equalTo: glassCapsule.contentView.centerYAnchor),

            backBtn.widthAnchor.constraint(equalToConstant: 36),
            backBtn.heightAnchor.constraint(equalToConstant: 36),

            addressControl.heightAnchor.constraint(equalToConstant: 38),
            statusIconView.widthAnchor.constraint(equalToConstant: 14),
            statusIconView.heightAnchor.constraint(equalToConstant: 14),
            addrInner.centerXAnchor.constraint(equalTo: addressControl.centerXAnchor),
            addrInner.centerYAnchor.constraint(equalTo: addressControl.centerYAnchor),
            addrInner.leadingAnchor.constraint(greaterThanOrEqualTo: addressControl.leadingAnchor, constant: 4),
            addrInner.trailingAnchor.constraint(lessThanOrEqualTo: addressControl.trailingAnchor, constant: -4),

            reloadBtn.widthAnchor.constraint(equalToConstant: 34),
            reloadBtn.heightAnchor.constraint(equalToConstant: 36),

            tabsBtn.widthAnchor.constraint(equalToConstant: 36),
            tabsBtn.heightAnchor.constraint(equalToConstant: 36),
            tabCountLabel.centerXAnchor.constraint(equalTo: tabsBtn.centerXAnchor),
            tabCountLabel.centerYAnchor.constraint(equalTo: tabsBtn.centerYAnchor),
            tabCountLabel.widthAnchor.constraint(equalToConstant: 21),
            tabCountLabel.heightAnchor.constraint(equalToConstant: 21),

            menuBtn.widthAnchor.constraint(equalToConstant: 36),
            menuBtn.heightAnchor.constraint(equalToConstant: 36)
        ])

        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeLeft))
        swipeLeft.direction = .left
        glassCapsule.addGestureRecognizer(swipeLeft)

        let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeRight))
        swipeRight.direction = .right
        glassCapsule.addGestureRecognizer(swipeRight)

        updateChromeColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shadowWrap.layer.shadowPath = UIBezierPath(
            roundedRect: shadowWrap.bounds,
            cornerRadius: isCompactMode ? 18 : 24
        ).cgPath
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateChromeColors()
    }

    func updateChromeColors() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        glassCapsule.layer.borderWidth = 1.0 / UIScreen.main.scale
        glassCapsule.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.16 : 0.72).cgColor
        tabCountLabel.layer.borderColor = UIColor.label.cgColor
    }

    func configure(
        urlString: String,
        space: BrowserSpace,
        tabCount: Int,
        canGoBack: Bool,
        isLoading: Bool,
        progress: Float,
        lockdownActive: Bool,
        purifierActive: Bool
    ) {
        isCurrentlyLoading = isLoading
        backBtn.isEnabled = canGoBack
        backBtn.alpha = canGoBack ? 1.0 : 0.32

        if urlString.isEmpty {
            domainLabel.text = "搜索或输入网址"
            domainLabel.textColor = .secondaryLabel
            statusIconView.image = UIImage(systemName: space.isIncognito ? "eye.slash.fill" : "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            statusIconView.tintColor = space.isIncognito ? .systemPurple : .systemBlue
        } else {
            domainLabel.text = JBURLHelper.displayHost(urlString)
            domainLabel.textColor = .label
            if space.isIncognito {
                statusIconView.image = UIImage(systemName: "eye.slash.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
                statusIconView.tintColor = .systemPurple
            } else if lockdownActive {
                statusIconView.image = UIImage(systemName: "exclamationmark.shield.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
                statusIconView.tintColor = .systemOrange
            } else if urlString.lowercased().hasPrefix("https://") {
                statusIconView.image = UIImage(systemName: purifierActive ? "lock.shield.fill" : "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
                statusIconView.tintColor = purifierActive ? .systemGreen : .secondaryLabel
            } else {
                statusIconView.image = UIImage(systemName: "globe", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
                statusIconView.tintColor = .secondaryLabel
            }
        }

        if space == .defaultSpace {
            spaceTagLabel.isHidden = true
        } else {
            spaceTagLabel.isHidden = false
            spaceTagLabel.text = " \(space.title) "
            spaceTagLabel.backgroundColor = space.isIncognito ? .systemPurple : .systemTeal
        }

        let rSym = isLoading ? "xmark" : "arrow.clockwise"
        reloadBtn.setImage(UIImage(systemName: rSym, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)), for: .normal)
        reloadBtn.isHidden = urlString.isEmpty || isCompactMode

        tabCountLabel.text = "\(max(1, tabCount))"
        progressBar.isHidden = !isLoading || progress <= 0.02 || progress >= 0.99
        progressBar.setProgress(progress, animated: true)
    }

    func setCompact(_ compact: Bool, animated: Bool) {
        guard isCompactMode != compact else { return }
        isCompactMode = compact
        let applyChanges = {
            self.capsuleHeightConstraint.constant = compact ? 36 : 48
            self.glassCapsule.layer.cornerRadius = compact ? 18 : 24
            self.backBtn.isHidden = compact
            self.reloadBtn.isHidden = compact
            self.tabsBtn.isHidden = compact
            self.menuBtn.isHidden = compact
            self.domainLabel.font = .systemFont(ofSize: compact ? 12.5 : 14, weight: .semibold)
            self.superview?.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut], animations: applyChanges)
        } else {
            applyChanges()
        }
    }

    @objc private func backTapped() { onBack?() }
    @objc private func backLongPressed(_ gr: UILongPressGestureRecognizer) {
        if gr.state == .began {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onForward?()
        }
    }
    @objc private func addressTapped() {
        if isCompactMode {
            setCompact(false, animated: true)
            return
        }
        onAddressTap?()
    }
    @objc private func reloadTapped() { onReloadOrStop?() }
    @objc private func tabsTapped() { onTabsTap?() }
    @objc private func tabsLongPressed(_ gr: UILongPressGestureRecognizer) {
        if gr.state == .began {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onTabsLongPress?()
        }
    }
    @objc private func menuTapped() { onMenuTap?() }
    @objc private func handleSwipeLeft() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSwipeNextOrNewTab?()
    }
    @objc private func handleSwipeRight() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSwipePreviousTab?()
    }
}

// MARK: - Keyboard-Docked Address & Search Suggestion Overlay

final class AddressInputOverlayView: UIView, UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate {
    var onSubmitInput: ((String) -> Void)?
    var onSelectEngine: ((SearchEngineKind) -> Void)?
    var onDismiss: (() -> Void)?

    private let dimView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let inputCard = UIView()
    private let textField = UITextField()
    private let clipboardChip = UIButton(type: .system)
    private let engineSegment = UISegmentedControl(items: ["Google", "Bing", "DDG", "百度"])
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var cardBottomConstraint: NSLayoutConstraint!

    private var clipboardURLString: String = ""
    private var allBookmarks: [BookmarkNode] = []
    private var allHistory: [HistoryEntry] = []
    private var suggestions: [(title: String, url: String, isBookmark: Bool)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        setupUI()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        dimView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dimView)

        let cancelBtn = UIButton(type: .system)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false
        cancelBtn.setTitle("取消", for: .normal)
        cancelBtn.titleLabel?.font = .systemFont(ofSize: 15.5, weight: .semibold)
        cancelBtn.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholder = "搜索或输入网址"
        textField.font = .systemFont(ofSize: 15.5, weight: .medium)
        textField.keyboardType = .webSearch
        textField.returnKeyType = .go
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.clearButtonMode = .whileEditing
        textField.delegate = self
        textField.addTarget(self, action: #selector(textChanged), for: .editingChanged)

        let fieldBox = UIView()
        fieldBox.translatesAutoresizingMaskIntoConstraints = false
        fieldBox.backgroundColor = .tertiarySystemFill
        fieldBox.layer.cornerRadius = 13
        fieldBox.layer.cornerCurve = .continuous
        fieldBox.addSubview(textField)

        let topInputRow = UIStackView(arrangedSubviews: [fieldBox, cancelBtn])
        topInputRow.translatesAutoresizingMaskIntoConstraints = false
        topInputRow.axis = .horizontal
        topInputRow.spacing = 10
        topInputRow.alignment = .center

        clipboardChip.translatesAutoresizingMaskIntoConstraints = false
        var clipCfg = UIButton.Configuration.tinted()
        clipCfg.cornerStyle = .capsule
        clipCfg.image = UIImage(systemName: "doc.on.clipboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        clipCfg.imagePadding = 6
        clipCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        clipboardChip.configuration = clipCfg
        clipboardChip.isHidden = true
        clipboardChip.addTarget(self, action: #selector(clipboardTapped), for: .touchUpInside)

        engineSegment.translatesAutoresizingMaskIntoConstraints = false
        engineSegment.addTarget(self, action: #selector(engineChanged), for: .valueChanged)

        inputCard.translatesAutoresizingMaskIntoConstraints = false
        inputCard.backgroundColor = .secondarySystemGroupedBackground
        inputCard.layer.cornerRadius = 18
        inputCard.layer.cornerCurve = .continuous
        inputCard.layer.shadowColor = UIColor.black.cgColor
        inputCard.layer.shadowOpacity = 0.12
        inputCard.layer.shadowRadius = 14
        inputCard.layer.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(inputCard)

        let cardStack = UIStackView(arrangedSubviews: [topInputRow, clipboardChip, engineSegment])
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        cardStack.axis = .vertical
        cardStack.spacing = 10
        inputCard.addSubview(cardStack)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.keyboardDismissMode = .interactive
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "SugCell")
        addSubview(tableView)

        cardBottomConstraint = inputCard.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -10)

        NSLayoutConstraint.activate([
            dimView.topAnchor.constraint(equalTo: topAnchor),
            dimView.leadingAnchor.constraint(equalTo: leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: trailingAnchor),
            dimView.bottomAnchor.constraint(equalTo: bottomAnchor),

            textField.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 12),
            textField.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -8),
            textField.topAnchor.constraint(equalTo: fieldBox.topAnchor, constant: 9),
            textField.bottomAnchor.constraint(equalTo: fieldBox.bottomAnchor, constant: -9),
            fieldBox.heightAnchor.constraint(equalToConstant: 42),

            inputCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            inputCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            cardBottomConstraint,

            cardStack.topAnchor.constraint(equalTo: inputCard.topAnchor, constant: 12),
            cardStack.leadingAnchor.constraint(equalTo: inputCard.leadingAnchor, constant: 12),
            cardStack.trailingAnchor.constraint(equalTo: inputCard.trailingAnchor, constant: -12),
            cardStack.bottomAnchor.constraint(equalTo: inputCard.bottomAnchor, constant: -12),

            tableView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
            tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: inputCard.topAnchor, constant: -8)
        ])
    }

    func present(
        initialURL: String,
        engine: SearchEngineKind,
        bookmarks: [BookmarkNode],
        history: [HistoryEntry]
    ) {
        allBookmarks = bookmarks.filter { $0.type == .bookmark }
        allHistory = history
        textField.text = initialURL

        switch engine {
        case .google: engineSegment.selectedSegmentIndex = 0
        case .bing: engineSegment.selectedSegmentIndex = 1
        case .duckduckgo: engineSegment.selectedSegmentIndex = 2
        case .baidu: engineSegment.selectedSegmentIndex = 3
        case .custom: engineSegment.selectedSegmentIndex = UISegmentedControl.noSegment
        }

        if let rawClip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           let clipURL = URL(string: JBURLHelper.normalize(rawClip)),
           let scheme = clipURL.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           rawClip.contains(".") {
            clipboardURLString = clipURL.absoluteString
            var cfg = clipboardChip.configuration
            cfg?.title = "粘贴并访问：\(JBURLHelper.displayHost(clipboardURLString))"
            clipboardChip.configuration = cfg
            clipboardChip.isHidden = false
        } else {
            clipboardURLString = ""
            clipboardChip.isHidden = true
        }

        rebuildSuggestions(query: "")
        isHidden = false
        alpha = 0
        UIView.animate(withDuration: 0.16) {
            self.alpha = 1
        }
        textField.becomeFirstResponder()
        if !initialURL.isEmpty {
            DispatchQueue.main.async {
                self.textField.selectAll(nil)
            }
        }
    }

    func hide() {
        textField.resignFirstResponder()
        isHidden = true
    }

    private func rebuildSuggestions(query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items: [(String, String, Bool)] = []
        var seen = Set<String>()

        for bm in allBookmarks {
            if q.isEmpty || bm.title.lowercased().contains(q) || bm.urlString.lowercased().contains(q) {
                if seen.insert(bm.urlString).inserted {
                    items.append((bm.title, bm.urlString, true))
                }
            }
            if items.count >= 12 { break }
        }
        for h in allHistory {
            if q.isEmpty || h.title.lowercased().contains(q) || h.urlString.lowercased().contains(q) {
                if seen.insert(h.urlString).inserted {
                    items.append((h.title, h.urlString, false))
                }
            }
            if items.count >= 20 { break }
        }
        suggestions = items
        tableView.reloadData()
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard !isHidden,
              let endFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
            return
        }
        let converted = convert(endFrame, from: nil)
        let overlap = max(0, bounds.height - converted.origin.y)
        let bottomOffset = max(10, overlap - safeAreaInsets.bottom + 8)
        cardBottomConstraint.constant = -bottomOffset
        let dur = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        UIView.animate(withDuration: dur) {
            self.layoutIfNeeded()
        }
    }

    @objc private func textChanged() {
        rebuildSuggestions(query: textField.text ?? "")
    }

    @objc private func clipboardTapped() {
        guard !clipboardURLString.isEmpty else { return }
        let target = clipboardURLString
        hide()
        onSubmitInput?(target)
    }

    @objc private func engineChanged() {
        let map: [SearchEngineKind] = [.google, .bing, .duckduckgo, .baidu]
        let idx = engineSegment.selectedSegmentIndex
        if idx >= 0 && idx < map.count {
            onSelectEngine?(map[idx])
        }
    }

    @objc private func dismissTapped() {
        hide()
        onDismiss?()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let q = textField.text ?? ""
        hide()
        onSubmitInput?(q)
        return true
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        suggestions.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SugCell", for: indexPath)
        let item = suggestions[indexPath.row]
        var cfg = cell.defaultContentConfiguration()
        cfg.text = item.title
        cfg.secondaryText = item.url
        cfg.secondaryTextProperties.color = .secondaryLabel
        cfg.secondaryTextProperties.numberOfLines = 1
        cfg.image = UIImage(systemName: item.isBookmark ? "bookmark.fill" : "clock")
        cfg.imageProperties.tintColor = item.isBookmark ? .systemBlue : .secondaryLabel
        cell.contentConfiguration = cfg
        cell.backgroundColor = .clear
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let target = suggestions[indexPath.row].url
        hide()
        onSubmitInput?(target)
    }
}
