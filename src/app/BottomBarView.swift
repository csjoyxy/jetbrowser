import Combine
import UIKit

// MARK: - Safari-Interactive Specular Frosted Glass Dock Bar (Expandable & Ultra-Slim Mini Domain Strip)

enum BottomBarMenuTarget {
    case back
    case forward
    case address
    case translate
    case reloadStop
    case tabs
}

final class BottomBarView: UIView {
    var onTapBack: (() -> Void)?
    var onTapForward: (() -> Void)?
    var onTapAddress: (() -> Void)?
    var onTapSiteSettings: (() -> Void)?
    var onLongPressSiteSettings: (() -> Void)?
    var onTapTranslate: (() -> Void)?
    var onTapDownloads: (() -> Void)?
    var onSelectTranslateMode: ((TranslateDisplayMode) -> Void)?
    var onRestoreOriginal: (() -> Void)?
    var onToggleTranslateProvider: (() -> Void)?
    var onTapReloadOrStop: (() -> Void)?
    var onTapTabs: (() -> Void)?
    var onQuickNewTab: (() -> Void)?
    var onQuickNewIncognitoTab: (() -> Void)?
    var onQuickDehydrateCurrentTab: (() -> Void)?
    var onQuickCloseCurrentTab: (() -> Void)?
    var onTapMore: (() -> Void)?
    var onLongPressMore: (() -> Void)?
    var onRequestMinimize: (() -> Void)?
    var onRequestExpand: (() -> Void)?
    /// direction: -1 = swipe right (previous tab), +1 = swipe left (next tab or create new at rightmost)
    var onSwipeAddressStep: ((Int) -> Void)?

    private(set) var isMinimized: Bool = false

    private let ambientTintView = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let edgeHighlight = UIView()

    // Full Expanded Row
    private let barRow = UIView()
    private let navCapsule = UIView()
    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)

    private let addressCapsule = UIControl()
    private let siteSettingsButton = UIButton(type: .system)
    private let securityIcon = UIImageView()
    private let domainLabel = UILabel()
    private let translateButton = UIButton(type: .system)
    private let reloadStopButton = UIButton(type: .system)
    private let capsuleTrailingStack = UIStackView()
    private let progressView = UIProgressView(progressViewStyle: .bar)

    private let toolsCapsule = UIView()
    private let tabCountButton = UIButton(type: .system)
    private let tabCountLabel = UILabel()
    private let moreButton = UIButton(type: .system)

    // Safari Collapsed Ultra-Slim Bottom Strip (20pt above Home Indicator — tap or swipe up to expand)
    private let miniStripControl = UIControl()
    private let miniSecurityIcon = UIImageView()
    private let miniDomainLabel = UILabel()
    private let miniProgressView = UIProgressView(progressViewStyle: .bar)

    private var rowPinConstraints: [NSLayoutConstraint] = []
    private var currentPosition: AddressBarPosition = .bottom
    private weak var currentSafeAreaGuide: UILayoutGuide?
    private var minimizedTapGesture: UITapGestureRecognizer!
    private var didTriggerSwipeInGesture: Bool = false
    private struct RenderedBarState: Equatable {
        let urlString: String
        let space: SpaceProfile
        let canGoBack: Bool
        let canGoForward: Bool
        let isLoading: Bool
        let tabCount: Int
        let isPageTranslated: Bool
        let isLockdownActive: Bool
        let hasCustomSitePolicy: Bool
        let hasActiveDownloads: Bool
    }

    private struct TrailingButtonState: Equatable {
        let hasActiveDownloads: Bool
        let isStartPage: Bool
        let isTranslated: Bool
    }

    private var hasActiveDownloads: Bool = DownloadManager.shared.hasActiveDownloads
    private var lastIsStartPage: Bool = true
    private var lastIsTranslated: Bool = false
    private var lastRenderedState: RenderedBarState?
    private var lastTrailingButtonState: TrailingButtonState?
    private var lastReloadLoadingState: Bool?
    private var lastProgressVisible: Bool = false
    private var lastProgressValue: Float = 0
    private var downloadStateCancellable: AnyCancellable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
        setupViews()
        updateSpecularMaterials()
        bindDownloadState()
    }

    private func bindDownloadState() {
        downloadStateCancellable = DownloadManager.shared.$hasActiveDownloads
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in
                guard let self = self else { return }
                self.hasActiveDownloads = active
                self.applyTrailingButtonAppearance()
            }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        ambientTintView.translatesAutoresizingMaskIntoConstraints = false
        ambientTintView.isUserInteractionEnabled = false
        addSubview(ambientTintView)

        blurView.translatesAutoresizingMaskIntoConstraints = false
        blurView.clipsToBounds = true
        addSubview(blurView)

        edgeHighlight.translatesAutoresizingMaskIntoConstraints = false
        edgeHighlight.isUserInteractionEnabled = false
        blurView.contentView.addSubview(edgeHighlight)

        barRow.translatesAutoresizingMaskIntoConstraints = false
        blurView.contentView.addSubview(barRow)

        miniStripControl.translatesAutoresizingMaskIntoConstraints = false
        miniStripControl.alpha = 0
        miniStripControl.isUserInteractionEnabled = false
        miniStripControl.addTarget(self, action: #selector(miniStripTapped), for: .touchUpInside)
        blurView.contentView.addSubview(miniStripControl)

        minimizedTapGesture = UITapGestureRecognizer(target: self, action: #selector(miniStripTapped))
        minimizedTapGesture.isEnabled = false
        addGestureRecognizer(minimizedTapGesture)

        let miniSwipeUp = UISwipeGestureRecognizer(target: self, action: #selector(miniStripTapped))
        miniSwipeUp.direction = .up
        addGestureRecognizer(miniSwipeUp)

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

            edgeHighlight.leadingAnchor.constraint(equalTo: leadingAnchor),
            edgeHighlight.trailingAnchor.constraint(equalTo: trailingAnchor),
            edgeHighlight.heightAnchor.constraint(equalToConstant: hairline),

            barRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            barRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            barRow.heightAnchor.constraint(equalToConstant: 44),

            miniStripControl.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            miniStripControl.leadingAnchor.constraint(equalTo: leadingAnchor),
            miniStripControl.trailingAnchor.constraint(equalTo: trailingAnchor),
            miniStripControl.heightAnchor.constraint(equalToConstant: 20)
        ])

        // Mini Strip Subviews (Safari-style centered tiny lock + domain)
        miniSecurityIcon.translatesAutoresizingMaskIntoConstraints = false
        miniSecurityIcon.contentMode = .scaleAspectFit
        miniSecurityIcon.tintColor = .secondaryLabel
        miniSecurityIcon.isUserInteractionEnabled = false

        miniDomainLabel.translatesAutoresizingMaskIntoConstraints = false
        miniDomainLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        miniDomainLabel.textColor = .secondaryLabel
        miniDomainLabel.lineBreakMode = .byTruncatingTail
        miniDomainLabel.isUserInteractionEnabled = false

        let miniStack = UIStackView(arrangedSubviews: [miniSecurityIcon, miniDomainLabel])
        miniStack.translatesAutoresizingMaskIntoConstraints = false
        miniStack.axis = .horizontal
        miniStack.alignment = .center
        miniStack.spacing = 4
        miniStack.isUserInteractionEnabled = false
        miniStripControl.addSubview(miniStack)

        miniProgressView.translatesAutoresizingMaskIntoConstraints = false
        miniProgressView.trackTintColor = .clear
        miniProgressView.progressTintColor = .systemBlue
        miniProgressView.isHidden = true
        miniProgressView.isUserInteractionEnabled = false
        miniStripControl.addSubview(miniProgressView)

        NSLayoutConstraint.activate([
            miniSecurityIcon.widthAnchor.constraint(equalToConstant: 10),
            miniSecurityIcon.heightAnchor.constraint(equalToConstant: 10),
            miniStack.centerXAnchor.constraint(equalTo: miniStripControl.centerXAnchor),
            miniStack.centerYAnchor.constraint(equalTo: miniStripControl.centerYAnchor),
            miniStack.leadingAnchor.constraint(greaterThanOrEqualTo: miniStripControl.leadingAnchor, constant: 24),
            miniStack.trailingAnchor.constraint(lessThanOrEqualTo: miniStripControl.trailingAnchor, constant: -24),

            miniProgressView.topAnchor.constraint(equalTo: miniStripControl.topAnchor),
            miniProgressView.leadingAnchor.constraint(equalTo: miniStripControl.leadingAnchor),
            miniProgressView.trailingAnchor.constraint(equalTo: miniStripControl.trailingAnchor),
            miniProgressView.heightAnchor.constraint(equalToConstant: 1.5)
        ])

        // 1. Left Navigation Capsule (< >)
        navCapsule.translatesAutoresizingMaskIntoConstraints = false
        navCapsule.layer.cornerRadius = 19
        navCapsule.layer.cornerCurve = .continuous
        barRow.addSubview(navCapsule)

        configureIconButton(backButton, symbol: "chevron.left", pointSize: 14.5, width: 32, action: #selector(backTapped))
        configureIconButton(forwardButton, symbol: "chevron.right", pointSize: 14.5, width: 32, action: #selector(forwardTapped))

        let navStack = UIStackView(arrangedSubviews: [backButton, forwardButton])
        navStack.translatesAutoresizingMaskIntoConstraints = false
        navStack.axis = .horizontal
        navStack.alignment = .center
        navStack.spacing = 0
        navCapsule.addSubview(navStack)

        // 2. Center Specular Address Capsule (Horizontal Swipe Tab Switch + Vertical Swipe Down Collapse)
        addressCapsule.translatesAutoresizingMaskIntoConstraints = false
        addressCapsule.layer.cornerRadius = 19
        addressCapsule.layer.cornerCurve = .continuous
        addressCapsule.clipsToBounds = true
        addressCapsule.addTarget(self, action: #selector(addressTapped), for: .touchUpInside)
        barRow.addSubview(addressCapsule)

        siteSettingsButton.translatesAutoresizingMaskIntoConstraints = false
        siteSettingsButton.tintColor = .secondaryLabel
        siteSettingsButton.setImage(
            UIImage(
                systemName: "slider.horizontal.3",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            ),
            for: .normal
        )
        siteSettingsButton.isHidden = true
        siteSettingsButton.addTarget(self, action: #selector(siteSettingsTapped), for: .touchUpInside)
        addressCapsule.addSubview(siteSettingsButton)

        securityIcon.translatesAutoresizingMaskIntoConstraints = false
        securityIcon.contentMode = .scaleAspectFit
        securityIcon.tintColor = .secondaryLabel
        securityIcon.isUserInteractionEnabled = false
        securityIcon.setContentHuggingPriority(.required, for: .horizontal)
        addressCapsule.addSubview(securityIcon)

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        domainLabel.textColor = .label
        domainLabel.textAlignment = .center
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.isUserInteractionEnabled = false
        addressCapsule.addSubview(domainLabel)

        translateButton.translatesAutoresizingMaskIntoConstraints = false
        translateButton.tintColor = .secondaryLabel
        translateButton.showsMenuAsPrimaryAction = false
        translateButton.addTarget(self, action: #selector(translateTapped), for: .touchUpInside)

        reloadStopButton.translatesAutoresizingMaskIntoConstraints = false
        reloadStopButton.tintColor = .secondaryLabel
        reloadStopButton.addTarget(self, action: #selector(reloadStopTapped), for: .touchUpInside)

        capsuleTrailingStack.translatesAutoresizingMaskIntoConstraints = false
        capsuleTrailingStack.axis = .horizontal
        capsuleTrailingStack.alignment = .center
        capsuleTrailingStack.spacing = 1
        capsuleTrailingStack.addArrangedSubview(translateButton)
        capsuleTrailingStack.addArrangedSubview(reloadStopButton)
        addressCapsule.addSubview(capsuleTrailingStack)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        progressView.progressTintColor = .systemBlue
        progressView.isHidden = true
        addressCapsule.addSubview(progressView)

        let swipePan = UIPanGestureRecognizer(target: self, action: #selector(handleCapsulePan(_:)))
        addressCapsule.addGestureRecognizer(swipePan)

        // 3. Right Tools Capsule ([N]  Control-Center)
        toolsCapsule.translatesAutoresizingMaskIntoConstraints = false
        toolsCapsule.layer.cornerRadius = 19
        toolsCapsule.layer.cornerCurve = .continuous
        barRow.addSubview(toolsCapsule)

        tabCountButton.translatesAutoresizingMaskIntoConstraints = false
        tabCountButton.addTarget(self, action: #selector(tabsTapped), for: .touchUpInside)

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

        configureIconButton(moreButton, symbol: "slider.horizontal.3", pointSize: 14.5, width: 34, action: #selector(moreTapped))

        let rightStack = UIStackView(arrangedSubviews: [tabCountButton, moreButton])
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 2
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

            tabCountButton.widthAnchor.constraint(equalToConstant: 32),
            tabCountButton.heightAnchor.constraint(equalToConstant: 36),
            badgeBox.centerXAnchor.constraint(equalTo: tabCountButton.centerXAnchor),
            badgeBox.centerYAnchor.constraint(equalTo: tabCountButton.centerYAnchor),
            badgeBox.widthAnchor.constraint(equalToConstant: 19),
            badgeBox.heightAnchor.constraint(equalToConstant: 19),
            tabCountLabel.centerXAnchor.constraint(equalTo: badgeBox.centerXAnchor),
            tabCountLabel.centerYAnchor.constraint(equalTo: badgeBox.centerYAnchor),

            addressCapsule.leadingAnchor.constraint(equalTo: navCapsule.trailingAnchor, constant: 8),
            addressCapsule.trailingAnchor.constraint(equalTo: toolsCapsule.leadingAnchor, constant: -8),
            addressCapsule.centerYAnchor.constraint(equalTo: barRow.centerYAnchor),
            addressCapsule.heightAnchor.constraint(equalToConstant: 38),

            siteSettingsButton.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor, constant: 2),
            siteSettingsButton.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            siteSettingsButton.widthAnchor.constraint(equalToConstant: 34),
            siteSettingsButton.heightAnchor.constraint(equalToConstant: 36),

            securityIcon.centerXAnchor.constraint(equalTo: siteSettingsButton.centerXAnchor),
            securityIcon.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            securityIcon.widthAnchor.constraint(equalToConstant: 13),
            securityIcon.heightAnchor.constraint(equalToConstant: 13),

            domainLabel.leadingAnchor.constraint(equalTo: siteSettingsButton.trailingAnchor, constant: 1),
            domainLabel.trailingAnchor.constraint(equalTo: capsuleTrailingStack.leadingAnchor, constant: -3),
            domainLabel.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),

            capsuleTrailingStack.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor, constant: -5),
            capsuleTrailingStack.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            translateButton.widthAnchor.constraint(equalToConstant: 25),
            translateButton.heightAnchor.constraint(equalToConstant: 28),
            reloadStopButton.widthAnchor.constraint(equalToConstant: 25),
            reloadStopButton.heightAnchor.constraint(equalToConstant: 28),

            progressView.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: addressCapsule.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])

        updateReloadIcon(loading: false)
        applyTrailingButtonAppearance()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        if let guide = currentSafeAreaGuide, currentPosition == .bottom {
            configureLayout(position: currentPosition, minimized: isMinimized, safeAreaGuide: guide)
        }
    }

    func configureLayout(position: AddressBarPosition, minimized: Bool, safeAreaGuide: UILayoutGuide) {
        currentPosition = position
        currentSafeAreaGuide = safeAreaGuide
        let effectiveMin = (position == .bottom) && minimized
        isMinimized = effectiveMin

        NSLayoutConstraint.deactivate(rowPinConstraints)

        if position == .bottom {
            // Keep the 20pt mini strip (topAnchor + 2 ... +22) strictly above safeAreaGuide.bottomAnchor
            // so webContainerView.bottomAnchor == addressBar.topAnchor never overlaps page bottom fixed inputs.
            let targetHeightAboveSafeArea: CGFloat = effectiveMin ? 24 : 51

            rowPinConstraints = [
                edgeHighlight.topAnchor.constraint(equalTo: topAnchor),
                topAnchor.constraint(equalTo: safeAreaGuide.bottomAnchor, constant: -targetHeightAboveSafeArea),
                barRow.topAnchor.constraint(equalTo: topAnchor, constant: effectiveMin ? 0 : 5)
            ]
        } else {
            rowPinConstraints = [
                edgeHighlight.bottomAnchor.constraint(equalTo: bottomAnchor),
                bottomAnchor.constraint(equalTo: safeAreaGuide.topAnchor, constant: 51),
                barRow.topAnchor.constraint(equalTo: safeAreaGuide.topAnchor, constant: 2)
            ]
        }
        NSLayoutConstraint.activate(rowPinConstraints)

        barRow.isHidden = effectiveMin
        barRow.alpha = effectiveMin ? 0.0 : 1.0
        barRow.isUserInteractionEnabled = !effectiveMin
        miniStripControl.isHidden = !effectiveMin
        miniStripControl.alpha = effectiveMin ? 1.0 : 0.0
        miniStripControl.isUserInteractionEnabled = effectiveMin
        minimizedTapGesture.isEnabled = effectiveMin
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
            let isIncog = lastRenderedState?.space.isIncognito ?? false
            badgeBox.layer.borderColor = (isIncog ? UIColor.systemPurple : UIColor.label).cgColor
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
        guard lastReloadLoadingState != loading else { return }
        lastReloadLoadingState = loading
        let sym = loading ? "xmark" : "arrow.clockwise"
        let cfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
        reloadStopButton.setImage(UIImage(systemName: sym, withConfiguration: cfg), for: .normal)
    }

    private func applyTrailingButtonAppearance() {
        let next = TrailingButtonState(
            hasActiveDownloads: hasActiveDownloads,
            isStartPage: lastIsStartPage,
            isTranslated: lastIsTranslated
        )
        guard lastTrailingButtonState != next else { return }
        lastTrailingButtonState = next
        if hasActiveDownloads {
            let cfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            translateButton.setImage(UIImage(systemName: "arrow.down.circle.fill", withConfiguration: cfg), for: .normal)
            translateButton.tintColor = .systemBlue
            translateButton.accessibilityLabel = "打开下载管理"
            translateButton.isHidden = false
        } else {
            let sym = lastIsTranslated ? "character.bubble.fill" : "character.bubble"
            let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            translateButton.setImage(UIImage(systemName: sym, withConfiguration: cfg), for: .normal)
            translateButton.tintColor = lastIsTranslated ? .systemBlue : .secondaryLabel
            translateButton.accessibilityLabel = "网页翻译"
            translateButton.isHidden = lastIsStartPage
        }
    }

    func updateState(
        urlString: String,
        space: SpaceProfile,
        canGoBack: Bool,
        canGoForward: Bool,
        isLoading: Bool,
        progress: Double,
        tabCount: Int,
        isPageTranslated: Bool = false,
        translateMode: TranslateDisplayMode = .bilingual,
        translateProvider: TranslateProvider = .freeAggregator,
        isLockdownActive: Bool = true,
        hasCustomSitePolicy: Bool = false,
        hasActiveDownloads: Bool = DownloadManager.shared.hasActiveDownloads
    ) {
        updateProgress(isLoading: isLoading, progress: progress)

        let nextState = RenderedBarState(
            urlString: urlString,
            space: space,
            canGoBack: canGoBack,
            canGoForward: canGoForward,
            isLoading: isLoading,
            tabCount: tabCount,
            isPageTranslated: isPageTranslated,
            isLockdownActive: isLockdownActive,
            hasCustomSitePolicy: hasCustomSitePolicy,
            hasActiveDownloads: hasActiveDownloads
        )
        guard nextState != lastRenderedState else { return }
        lastRenderedState = nextState

        backButton.isEnabled = canGoBack
        backButton.alpha = canGoBack ? 1.0 : 0.34
        forwardButton.isEnabled = canGoForward
        forwardButton.alpha = canGoForward ? 1.0 : 0.34
        updateReloadIcon(loading: isLoading)

        let isStart = urlString.isEmpty
        let lowerURL = urlString.lowercased()
        let isHTTPPage = !isStart && (lowerURL.hasPrefix("https://") || lowerURL.hasPrefix("http://"))
        lastIsStartPage = isStart
        lastIsTranslated = isPageTranslated
        self.hasActiveDownloads = hasActiveDownloads
        applyTrailingButtonAppearance()

        reloadStopButton.isHidden = isStart
        siteSettingsButton.isHidden = !isHTTPPage
        securityIcon.isHidden = isHTTPPage
        if isHTTPPage {
            siteSettingsButton.tintColor = hasCustomSitePolicy ? .systemBlue : .secondaryLabel
        }

        let domain = isStart ? "搜索或输入网址" : JBURLHelper.displayDomain(urlString)
        domainLabel.text = domain
        domainLabel.textColor = isStart ? .secondaryLabel : .label
        miniDomainLabel.text = domain

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let miniIconCfg = UIImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        if space.isIncognito {
            securityIcon.image = UIImage(systemName: "eye.slash.fill", withConfiguration: iconCfg)
            securityIcon.tintColor = .systemPurple
            miniSecurityIcon.image = UIImage(systemName: "eye.slash.fill", withConfiguration: miniIconCfg)
            miniSecurityIcon.tintColor = .systemPurple
        } else if isStart {
            securityIcon.image = UIImage(systemName: "magnifyingglass", withConfiguration: iconCfg)
            securityIcon.tintColor = .secondaryLabel
            miniSecurityIcon.image = UIImage(systemName: "magnifyingglass", withConfiguration: miniIconCfg)
            miniSecurityIcon.tintColor = .secondaryLabel
        } else if lowerURL.hasPrefix("https://") {
            let sym = isLockdownActive ? "lock.shield.fill" : "lock.fill"
            let fg = JBGlassPalette.foreground(for: isLockdownActive ? .cobalt : .emerald)
            securityIcon.image = UIImage(systemName: sym, withConfiguration: iconCfg)
            securityIcon.tintColor = fg
            miniSecurityIcon.image = UIImage(systemName: sym, withConfiguration: miniIconCfg)
            miniSecurityIcon.tintColor = .secondaryLabel
        } else if lowerURL.hasPrefix("file://") {
            securityIcon.image = UIImage(systemName: "doc.text.fill", withConfiguration: iconCfg)
            securityIcon.tintColor = .systemBlue
            miniSecurityIcon.image = UIImage(systemName: "doc.text.fill", withConfiguration: miniIconCfg)
            miniSecurityIcon.tintColor = .secondaryLabel
        } else {
            securityIcon.image = UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration: iconCfg)
            securityIcon.tintColor = .systemOrange
            miniSecurityIcon.image = UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration: miniIconCfg)
            miniSecurityIcon.tintColor = .systemOrange
        }

        tabCountLabel.text = tabCount > 99 ? "99" : "\(max(1, tabCount))"
        if let badgeBox = tabCountLabel.superview {
            badgeBox.layer.borderColor = (space.isIncognito ? UIColor.systemPurple : UIColor.label).cgColor
        }
        tabCountLabel.textColor = space.isIncognito ? .systemPurple : .label
    }

    func updateProgress(isLoading: Bool, progress: Double) {
        if isLoading && progress < 0.99 {
            let p = Float(max(0.06, progress))
            if lastProgressVisible && abs(p - lastProgressValue) < 0.005 {
                return
            }
            lastProgressVisible = true
            lastProgressValue = p
            progressView.isHidden = false
            progressView.setProgress(p, animated: true)
            miniProgressView.isHidden = false
            miniProgressView.setProgress(p, animated: true)
        } else {
            guard lastProgressVisible else { return }
            lastProgressVisible = false
            lastProgressValue = 0
            progressView.isHidden = true
            progressView.setProgress(0, animated: false)
            miniProgressView.isHidden = true
            miniProgressView.setProgress(0, animated: false)
        }
    }

    @objc private func handleCapsulePan(_ pan: UIPanGestureRecognizer) {
        let tr = pan.translation(in: addressCapsule)
        switch pan.state {
        case .began:
            didTriggerSwipeInGesture = false
        case .changed:
            if !didTriggerSwipeInGesture && tr.y >= 22 && abs(tr.y) > abs(tr.x) * 1.25 {
                didTriggerSwipeInGesture = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onRequestMinimize?()
                return
            }
            let damped = max(-26, min(26, tr.x * 0.35))
            domainLabel.transform = CGAffineTransform(translationX: damped, y: 0)
            if !didTriggerSwipeInGesture && abs(tr.x) >= 46 && abs(tr.x) > abs(tr.y) {
                didTriggerSwipeInGesture = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onSwipeAddressStep?(tr.x < 0 ? 1 : -1)
            }
        case .ended, .cancelled, .failed:
            UIView.animate(withDuration: 0.18) {
                self.domainLabel.transform = .identity
            }
        default:
            break
        }
    }

    @objc private func miniStripTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onRequestExpand?()
    }

    func attachContextMenus(delegate: UIContextMenuInteractionDelegate) {
        let targets: [UIView] = [backButton, forwardButton, addressCapsule, translateButton, reloadStopButton, tabCountButton]
        for target in targets {
            target.interactions.filter { $0 is UIContextMenuInteraction }.forEach { target.removeInteraction($0) }
            target.addInteraction(UIContextMenuInteraction(delegate: delegate))
        }
        let hasMoreLP = moreButton.gestureRecognizers?.contains(where: { $0 is UILongPressGestureRecognizer }) ?? false
        if !hasMoreLP {
            let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleMoreLongPress(_:)))
            lp.minimumPressDuration = 0.35
            moreButton.addGestureRecognizer(lp)
        }
        let hasSiteLP = siteSettingsButton.gestureRecognizers?.contains(where: { $0 is UILongPressGestureRecognizer }) ?? false
        if !hasSiteLP {
            let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleSiteSettingsLongPress(_:)))
            lp.minimumPressDuration = 0.35
            siteSettingsButton.addGestureRecognizer(lp)
        }
    }

    func contextMenuTarget(for interaction: UIContextMenuInteraction) -> BottomBarMenuTarget? {
        guard let v = interaction.view else { return nil }
        if v === backButton { return .back }
        if v === forwardButton { return .forward }
        if v === addressCapsule { return .address }
        if v === translateButton { return .translate }
        if v === reloadStopButton { return .reloadStop }
        if v === tabCountButton { return .tabs }
        return nil
    }

    @objc private func handleMoreLongPress(_ lp: UILongPressGestureRecognizer) {
        guard lp.state == .began else { return }
        moreButton.cancelTracking(with: nil)
        onLongPressMore?()
    }

    @objc private func handleSiteSettingsLongPress(_ lp: UILongPressGestureRecognizer) {
        guard lp.state == .began else { return }
        siteSettingsButton.cancelTracking(with: nil)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onLongPressSiteSettings?()
    }

    @objc private func backTapped() { onTapBack?() }
    @objc private func forwardTapped() { onTapForward?() }
    @objc private func addressTapped() { onTapAddress?() }
    @objc private func siteSettingsTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapSiteSettings?()
    }
    @objc private func translateTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if DownloadManager.shared.hasActiveDownloads {
            onTapDownloads?()
        } else {
            onTapTranslate?()
        }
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
    var onVisibilityChanged: ((Bool) -> Void)?

    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let textField = UITextField()
    private let countLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        let isDark = (traitCollection.userInterfaceStyle == .dark)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = isDark ? 0.28 : 0.12
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 3)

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
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        countLabel.textColor = .secondaryLabel
        countLabel.text = "0/0"
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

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
        doneBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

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
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        blur.layer.borderColor = JBGlassPalette.specularBorderColor(isDark: isDark)
        layer.shadowOpacity = isDark ? 0.28 : 0.12
    }

    func activate() {
        isHidden = false
        onVisibilityChanged?(true)
        textField.becomeFirstResponder()
    }

    func deactivate() {
        textField.resignFirstResponder()
        textField.text = ""
        countLabel.text = "0/0"
        isHidden = true
        onVisibilityChanged?(false)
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
    var onVisibilityChanged: ((Bool) -> Void)?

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
        onVisibilityChanged?(true)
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
        }, completion: { [weak self] _ in
            guard let self = self else { return }
            if self.alpha < 0.05 {
                self.isHidden = true
                self.onVisibilityChanged?(false)
            }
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

// MARK: - Immersive App Mode Floating Action Button (v0.2.0)

final class AppModeFloatingButton: UIView {
    static let buttonWidth: CGFloat = 42.0
    static let buttonSize: CGFloat = 42.0
    static let compactHeight: CGFloat = 42.0
    static let dualHeight: CGFloat = 80.0
    let restingAlpha: CGFloat = 0.76

    var onTapTabSwitcher: (() -> Void)?
    var onTapControlCenter: (() -> Void)?
    var onLongPressControlCenter: (() -> Void)?
    var onDidReposition: ((String, Double) -> Void)?

    private(set) var showsTabShortcut: Bool = true
    private(set) var isDragging: Bool = false

    var currentSize: CGSize {
        CGSize(width: Self.buttonWidth, height: showsTabShortcut ? Self.dualHeight : Self.compactHeight)
    }

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let tabSegmentView = UIView()
    private let upperHighlightView = UIView()
    private let tabBadgeBox = UIView()
    private let tabCountLabel = UILabel()
    private let dividerView = UIView()
    private let controlSegmentView = UIView()
    private let lowerHighlightView = UIView()
    private let controlIconView = UIImageView()
    private let badgeDot = UIView()

    private var dualModeConstraints: [NSLayoutConstraint] = []
    private var compactModeConstraints: [NSLayoutConstraint] = []
    private var longPressGesture: UILongPressGestureRecognizer!

    private var panStartOrigin: CGPoint = .zero
    private var currentTabCount: Int = 1
    private var isIncognitoStyle: Bool = false
    private var lastIsTranslated: Bool = false
    private var hasActiveDownload: Bool = DownloadManager.shared.hasActiveDownloads
    private var downloadStateCancellable: AnyCancellable?

    override init(frame: CGRect) {
        let initialSize = CGSize(width: Self.buttonWidth, height: Self.dualHeight)
        let initialFrame = CGRect(
            x: frame.origin.x,
            y: frame.origin.y,
            width: initialSize.width,
            height: initialSize.height
        )
        super.init(frame: initialFrame)
        setupView()
        bindDownloadState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView() {
        backgroundColor = .clear
        clipsToBounds = false
        alpha = restingAlpha

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)

        let hairline = 1.0 / UIScreen.main.scale

        blurView.translatesAutoresizingMaskIntoConstraints = false
        blurView.layer.cornerRadius = Self.buttonWidth / 2.0
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = hairline
        blurView.isUserInteractionEnabled = false
        addSubview(blurView)

        // Upper segment (or sole segment in compact mode): Tab Switcher badge
        tabSegmentView.translatesAutoresizingMaskIntoConstraints = false
        tabSegmentView.isUserInteractionEnabled = false
        blurView.contentView.addSubview(tabSegmentView)

        upperHighlightView.translatesAutoresizingMaskIntoConstraints = false
        upperHighlightView.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        upperHighlightView.alpha = 0
        upperHighlightView.isUserInteractionEnabled = false
        tabSegmentView.addSubview(upperHighlightView)

        tabBadgeBox.translatesAutoresizingMaskIntoConstraints = false
        tabBadgeBox.layer.cornerRadius = 5.5
        tabBadgeBox.layer.cornerCurve = .continuous
        tabBadgeBox.layer.borderWidth = 1.5
        tabBadgeBox.isUserInteractionEnabled = false
        tabSegmentView.addSubview(tabBadgeBox)

        tabCountLabel.translatesAutoresizingMaskIntoConstraints = false
        tabCountLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        tabCountLabel.textAlignment = .center
        tabCountLabel.text = "1"
        tabCountLabel.isUserInteractionEnabled = false
        tabBadgeBox.addSubview(tabCountLabel)

        // Lower segment (dual mode only): Control Center
        controlSegmentView.translatesAutoresizingMaskIntoConstraints = false
        controlSegmentView.isUserInteractionEnabled = false
        blurView.contentView.addSubview(controlSegmentView)

        lowerHighlightView.translatesAutoresizingMaskIntoConstraints = false
        lowerHighlightView.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        lowerHighlightView.alpha = 0
        lowerHighlightView.isUserInteractionEnabled = false
        controlSegmentView.addSubview(lowerHighlightView)

        controlIconView.translatesAutoresizingMaskIntoConstraints = false
        controlIconView.contentMode = .scaleAspectFit
        controlIconView.tintColor = .label
        controlIconView.isUserInteractionEnabled = false
        controlIconView.image = UIImage(
            systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        controlSegmentView.addSubview(controlIconView)

        // Hairline divider between upper and lower segments (dual mode only)
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.isUserInteractionEnabled = false
        blurView.contentView.addSubview(dividerView)

        // Status indicator dot (download > translation > hidden)
        badgeDot.translatesAutoresizingMaskIntoConstraints = false
        badgeDot.layer.cornerRadius = 3.0
        badgeDot.clipsToBounds = true
        badgeDot.isHidden = true
        badgeDot.isUserInteractionEnabled = false
        addSubview(badgeDot)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            upperHighlightView.topAnchor.constraint(equalTo: tabSegmentView.topAnchor),
            upperHighlightView.leadingAnchor.constraint(equalTo: tabSegmentView.leadingAnchor),
            upperHighlightView.trailingAnchor.constraint(equalTo: tabSegmentView.trailingAnchor),
            upperHighlightView.bottomAnchor.constraint(equalTo: tabSegmentView.bottomAnchor),

            tabBadgeBox.centerXAnchor.constraint(equalTo: tabSegmentView.centerXAnchor),
            tabBadgeBox.centerYAnchor.constraint(equalTo: tabSegmentView.centerYAnchor),
            tabBadgeBox.widthAnchor.constraint(equalToConstant: 19),
            tabBadgeBox.heightAnchor.constraint(equalToConstant: 19),

            tabCountLabel.centerXAnchor.constraint(equalTo: tabBadgeBox.centerXAnchor),
            tabCountLabel.centerYAnchor.constraint(equalTo: tabBadgeBox.centerYAnchor),

            lowerHighlightView.topAnchor.constraint(equalTo: controlSegmentView.topAnchor),
            lowerHighlightView.leadingAnchor.constraint(equalTo: controlSegmentView.leadingAnchor),
            lowerHighlightView.trailingAnchor.constraint(equalTo: controlSegmentView.trailingAnchor),
            lowerHighlightView.bottomAnchor.constraint(equalTo: controlSegmentView.bottomAnchor),

            controlIconView.centerXAnchor.constraint(equalTo: controlSegmentView.centerXAnchor),
            controlIconView.centerYAnchor.constraint(equalTo: controlSegmentView.centerYAnchor),
            controlIconView.widthAnchor.constraint(equalToConstant: 20),
            controlIconView.heightAnchor.constraint(equalToConstant: 20),

            badgeDot.widthAnchor.constraint(equalToConstant: 6),
            badgeDot.heightAnchor.constraint(equalToConstant: 6)
        ])

        dualModeConstraints = [
            tabSegmentView.topAnchor.constraint(equalTo: blurView.contentView.topAnchor),
            tabSegmentView.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor),
            tabSegmentView.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor),
            tabSegmentView.heightAnchor.constraint(equalToConstant: 40),

            dividerView.topAnchor.constraint(equalTo: tabSegmentView.bottomAnchor),
            dividerView.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 8),
            dividerView.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -8),
            dividerView.heightAnchor.constraint(equalToConstant: hairline),

            controlSegmentView.topAnchor.constraint(equalTo: tabSegmentView.bottomAnchor),
            controlSegmentView.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor),
            controlSegmentView.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor),
            controlSegmentView.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor),

            badgeDot.topAnchor.constraint(equalTo: controlSegmentView.topAnchor, constant: 6),
            badgeDot.trailingAnchor.constraint(equalTo: controlSegmentView.trailingAnchor, constant: -6)
        ]

        compactModeConstraints = [
            tabSegmentView.topAnchor.constraint(equalTo: blurView.contentView.topAnchor),
            tabSegmentView.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor),
            tabSegmentView.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor),
            tabSegmentView.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor),

            badgeDot.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            badgeDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ]

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let lpGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        lpGesture.minimumPressDuration = 0.35
        self.longPressGesture = lpGesture
        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))

        tapGesture.require(toFail: panGesture)
        tapGesture.require(toFail: lpGesture)

        addGestureRecognizer(tapGesture)
        addGestureRecognizer(lpGesture)
        addGestureRecognizer(panGesture)

        isAccessibilityElement = true
        accessibilityTraits = .button

        applyLayoutMode()
        updateTabCount(1, isIncognito: false)
        updateAppearanceForTraitCollection()
        applyBadgeAppearance()
    }

    private func applyLayoutMode() {
        NSLayoutConstraint.deactivate(dualModeConstraints)
        NSLayoutConstraint.deactivate(compactModeConstraints)
        if showsTabShortcut {
            NSLayoutConstraint.activate(dualModeConstraints)
        } else {
            NSLayoutConstraint.activate(compactModeConstraints)
        }
        dividerView.isHidden = !showsTabShortcut
        controlSegmentView.isHidden = !showsTabShortcut
        longPressGesture.isEnabled = !showsTabShortcut
        clearSegmentHighlights(animated: false)
        updateAccessibility()
    }

    private func updateAccessibility() {
        if showsTabShortcut {
            accessibilityLabel = "应用模式快捷按钮，当前 \(currentTabCount) 个标签"
            accessibilityHint = "轻点上半区切换标签页，轻点下半区打开控制中心，拖动调整位置"
        } else {
            accessibilityLabel = "应用模式标签页按钮，当前 \(currentTabCount) 个标签"
            accessibilityHint = "轻点切换标签页，长按打开控制中心，拖动调整位置"
        }
    }

    func setShowsTabShortcut(_ enabled: Bool) {
        guard showsTabShortcut != enabled else { return }
        showsTabShortcut = enabled
        frame.size = currentSize
        applyLayoutMode()
        layoutIfNeeded()
    }

    func updateTabCount(_ count: Int, isIncognito: Bool = false) {
        let safeCount = max(1, count)
        currentTabCount = safeCount
        isIncognitoStyle = isIncognito
        tabCountLabel.text = safeCount > 99 ? "99" : "\(safeCount)"
        let tint: UIColor = isIncognito ? .systemPurple : .label
        tabCountLabel.textColor = tint
        tabBadgeBox.layer.borderColor = tint.resolvedColor(with: traitCollection).cgColor
        updateAccessibility()
    }

    private func bindDownloadState() {
        downloadStateCancellable = DownloadManager.shared.$hasActiveDownloads
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] active in
                guard let self = self else { return }
                self.hasActiveDownload = active
                self.applyBadgeAppearance()
            }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateAppearanceForTraitCollection()
    }

    private func updateAppearanceForTraitCollection() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        blurView.layer.borderColor = JBGlassPalette.specularBorderColor(isDark: isDark)
        layer.shadowOpacity = isDark ? 0.36 : 0.16
        dividerView.backgroundColor = isDark
            ? UIColor.white.withAlphaComponent(0.18)
            : UIColor.black.withAlphaComponent(0.12)
        let badgeColor: UIColor = isIncognitoStyle ? .systemPurple : .label
        tabBadgeBox.layer.borderColor = badgeColor.resolvedColor(with: traitCollection).cgColor
        tabCountLabel.textColor = badgeColor
    }

    private func clearSegmentHighlights(animated: Bool) {
        let reset = {
            self.upperHighlightView.alpha = 0
            self.lowerHighlightView.alpha = 0
        }
        if animated {
            UIView.animate(withDuration: 0.16, animations: reset)
        } else {
            reset()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        alpha = 1.0
        if !showsTabShortcut {
            upperHighlightView.alpha = 1.0
            lowerHighlightView.alpha = 0
        } else if let touch = touches.first {
            let y = touch.location(in: self).y
            if y < bounds.height * 0.5 {
                upperHighlightView.alpha = 1.0
                lowerHighlightView.alpha = 0
            } else {
                upperHighlightView.alpha = 0
                lowerHighlightView.alpha = 1.0
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        clearSegmentHighlights(animated: true)
        if !isDragging && !isHidden {
            UIView.animate(withDuration: 0.18) {
                self.alpha = self.restingAlpha
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        clearSegmentHighlights(animated: true)
        if !isDragging && !isHidden {
            UIView.animate(withDuration: 0.18) {
                self.alpha = self.restingAlpha
            }
        }
    }

    @objc private func handleTap(_ gr: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if !showsTabShortcut {
            onTapTabSwitcher?()
            return
        }
        let y = gr.location(in: self).y
        if y < bounds.height * 0.5 {
            onTapTabSwitcher?()
        } else {
            onTapControlCenter?()
        }
    }

    @objc private func handleLongPress(_ gr: UILongPressGestureRecognizer) {
        guard !showsTabShortcut, gr.state == .began, !isDragging else { return }
        clearSegmentHighlights(animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onLongPressControlCenter?()
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let container = superview else { return }
        let bounds = container.bounds
        let insets = container.safeAreaInsets
        let curSize = currentSize
        let w = curSize.width
        let h = curSize.height
        let minX = insets.left + 8.0
        let maxX = max(minX, bounds.width - insets.right - 8.0 - w)
        let minY = insets.top + 60.0
        let maxY = max(minY, bounds.height - insets.bottom - 16.0 - h)

        switch pan.state {
        case .began:
            isDragging = true
            panStartOrigin = frame.origin
            alpha = 1.0
            clearSegmentHighlights(animated: false)
        case .changed:
            let tr = pan.translation(in: container)
            let nx = min(maxX, max(minX, panStartOrigin.x + tr.x))
            let ny = min(maxY, max(minY, panStartOrigin.y + tr.y))
            frame = CGRect(x: nx, y: ny, width: w, height: h)
        case .ended, .cancelled, .failed:
            isDragging = false
            clearSegmentHighlights(animated: false)
            let edge = (frame.midX < bounds.width / 2.0) ? "left" : "right"
            let span = maxY - minY
            let rawRatio = span > 0.5 ? Double((frame.origin.y - minY) / span) : 0.74
            let layout = BrowserConfig.computeClampedFabLayout(
                containerWidth: Double(bounds.width),
                safeTop: Double(insets.top),
                safeBottom: Double(bounds.height - insets.bottom),
                safeLeft: Double(insets.left),
                safeRight: Double(insets.right),
                buttonWidth: Double(w),
                buttonHeight: Double(h),
                edge: edge,
                yRatio: rawRatio
            )
            let targetFrame = CGRect(x: layout.x, y: layout.y, width: Double(w), height: Double(h))
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                usingSpringWithDamping: 0.82,
                initialSpringVelocity: 0.4,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
            ) {
                self.frame = targetFrame
                self.alpha = self.restingAlpha
            }
            onDidReposition?(edge, layout.clampedRatio)
        default:
            break
        }
    }

    func updatePosition(in containerView: UIView, edge: String, yRatio: Double, animated: Bool) {
        guard !isDragging else { return }
        let bounds = containerView.bounds
        guard bounds.width > 40, bounds.height > 40 else { return }
        let insets = containerView.safeAreaInsets
        let curSize = currentSize
        let w = curSize.width
        let h = curSize.height
        let layout = BrowserConfig.computeClampedFabLayout(
            containerWidth: Double(bounds.width),
            safeTop: Double(insets.top),
            safeBottom: Double(bounds.height - insets.bottom),
            safeLeft: Double(insets.left),
            safeRight: Double(insets.right),
            buttonWidth: Double(w),
            buttonHeight: Double(h),
            edge: edge,
            yRatio: yRatio
        )
        let targetFrame = CGRect(x: layout.x, y: layout.y, width: Double(w), height: Double(h))
        if animated {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
            ) {
                self.frame = targetFrame
            }
        } else {
            self.frame = targetFrame
        }
    }

    func updateBadge(isTranslated: Bool, hasActiveDownload: Bool) {
        lastIsTranslated = isTranslated
        self.hasActiveDownload = hasActiveDownload
        applyBadgeAppearance()
    }

    private func applyBadgeAppearance() {
        if hasActiveDownload {
            badgeDot.backgroundColor = .systemBlue
            badgeDot.isHidden = false
        } else if lastIsTranslated {
            badgeDot.backgroundColor = .systemTeal
            badgeDot.isHidden = false
        } else {
            badgeDot.isHidden = true
        }
    }
}
