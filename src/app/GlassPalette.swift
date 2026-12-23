import UIKit

// MARK: - JetWeb-Aligned High-Contrast Adaptive Glass Palette & Squircle Avatar

enum JBGlassPalette {
    enum SemanticRole {
        case cobalt
        case emerald
        case amber
        case teal
        case indigo
        case purple
        case crimson
        case neutral
    }

    static func role(for tint: UIColor) -> SemanticRole {
        if tint == .systemGreen { return .emerald }
        if tint == .systemOrange || tint == .systemYellow { return .amber }
        if tint == .systemTeal || tint == .systemCyan { return .teal }
        if tint == .systemIndigo { return .indigo }
        if tint == .systemPurple { return .purple }
        if tint == .systemRed || tint == .systemPink { return .crimson }
        if tint == .secondaryLabel || tint == .tertiaryLabel { return .neutral }
        return .cobalt
    }

    static func foreground(for role: SemanticRole) -> UIColor {
        UIColor { tc in
            let dark = (tc.userInterfaceStyle == .dark)
            switch role {
            case .cobalt:
                return dark
                    ? UIColor(red: 0.46, green: 0.75, blue: 1.00, alpha: 1.0)
                    : UIColor(red: 0.06, green: 0.35, blue: 0.83, alpha: 1.0)
            case .emerald:
                return dark
                    ? UIColor(red: 0.34, green: 0.93, blue: 0.56, alpha: 1.0)
                    : UIColor(red: 0.04, green: 0.45, blue: 0.21, alpha: 1.0)
            case .amber:
                return dark
                    ? UIColor(red: 1.00, green: 0.76, blue: 0.27, alpha: 1.0)
                    : UIColor(red: 0.72, green: 0.28, blue: 0.02, alpha: 1.0)
            case .teal:
                return dark
                    ? UIColor(red: 0.36, green: 0.88, blue: 0.92, alpha: 1.0)
                    : UIColor(red: 0.03, green: 0.41, blue: 0.50, alpha: 1.0)
            case .indigo:
                return dark
                    ? UIColor(red: 0.70, green: 0.66, blue: 1.00, alpha: 1.0)
                    : UIColor(red: 0.27, green: 0.20, blue: 0.76, alpha: 1.0)
            case .purple:
                return dark
                    ? UIColor(red: 0.84, green: 0.61, blue: 1.00, alpha: 1.0)
                    : UIColor(red: 0.47, green: 0.18, blue: 0.75, alpha: 1.0)
            case .crimson:
                return dark
                    ? UIColor(red: 1.00, green: 0.46, blue: 0.48, alpha: 1.0)
                    : UIColor(red: 0.78, green: 0.14, blue: 0.20, alpha: 1.0)
            case .neutral:
                return dark
                    ? UIColor(white: 0.83, alpha: 1.0)
                    : UIColor(white: 0.26, alpha: 1.0)
            }
        }
    }

    static func pillBackground(for role: SemanticRole) -> UIColor {
        UIColor { tc in
            let dark = (tc.userInterfaceStyle == .dark)
            switch role {
            case .cobalt:
                return dark
                    ? UIColor(red: 0.10, green: 0.25, blue: 0.48, alpha: 0.74)
                    : UIColor(red: 0.91, green: 0.95, blue: 1.00, alpha: 0.93)
            case .emerald:
                return dark
                    ? UIColor(red: 0.08, green: 0.34, blue: 0.19, alpha: 0.74)
                    : UIColor(red: 0.90, green: 0.98, blue: 0.93, alpha: 0.93)
            case .amber:
                return dark
                    ? UIColor(red: 0.38, green: 0.22, blue: 0.05, alpha: 0.75)
                    : UIColor(red: 1.00, green: 0.95, blue: 0.88, alpha: 0.94)
            case .teal:
                return dark
                    ? UIColor(red: 0.07, green: 0.31, blue: 0.36, alpha: 0.74)
                    : UIColor(red: 0.90, green: 0.97, blue: 0.99, alpha: 0.93)
            case .indigo:
                return dark
                    ? UIColor(red: 0.20, green: 0.17, blue: 0.46, alpha: 0.74)
                    : UIColor(red: 0.93, green: 0.92, blue: 1.00, alpha: 0.93)
            case .purple:
                return dark
                    ? UIColor(red: 0.30, green: 0.15, blue: 0.44, alpha: 0.75)
                    : UIColor(red: 0.96, green: 0.91, blue: 1.00, alpha: 0.93)
            case .crimson:
                return dark
                    ? UIColor(red: 0.40, green: 0.12, blue: 0.15, alpha: 0.76)
                    : UIColor(red: 1.00, green: 0.91, blue: 0.92, alpha: 0.94)
            case .neutral:
                return dark
                    ? UIColor(white: 0.22, alpha: 0.76)
                    : UIColor(white: 0.95, alpha: 0.91)
            }
        }
    }

    static func chipFill(for role: SemanticRole) -> UIColor {
        pillBackground(for: role)
    }

    static func chipBorder(for role: SemanticRole) -> UIColor {
        foreground(for: role).withAlphaComponent(0.24)
    }

    static func specularBorderColor(isDark: Bool) -> CGColor {
        UIColor.white.withAlphaComponent(isDark ? 0.14 : 0.70).cgColor
    }

    static let avatarGradients: [(top: UIColor, bottom: UIColor)] = [
        (UIColor(red: 0.18, green: 0.49, blue: 0.96, alpha: 1.0), UIColor(red: 0.30, green: 0.28, blue: 0.90, alpha: 1.0)),
        (UIColor(red: 0.08, green: 0.68, blue: 0.62, alpha: 1.0), UIColor(red: 0.06, green: 0.48, blue: 0.68, alpha: 1.0)),
        (UIColor(red: 0.53, green: 0.33, blue: 0.96, alpha: 1.0), UIColor(red: 0.76, green: 0.24, blue: 0.72, alpha: 1.0)),
        (UIColor(red: 0.95, green: 0.50, blue: 0.16, alpha: 1.0), UIColor(red: 0.90, green: 0.27, blue: 0.36, alpha: 1.0)),
        (UIColor(red: 0.14, green: 0.62, blue: 0.92, alpha: 1.0), UIColor(red: 0.16, green: 0.38, blue: 0.86, alpha: 1.0)),
        (UIColor(red: 0.20, green: 0.72, blue: 0.42, alpha: 1.0), UIColor(red: 0.09, green: 0.52, blue: 0.46, alpha: 1.0))
    ]

    static func gradientPair(for key: String) -> (top: UIColor, bottom: UIColor) {
        var hash: UInt32 = 5381
        for b in key.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt32(b)
        }
        return avatarGradients[Int(hash % UInt32(avatarGradients.count))]
    }

    static func initialCharacter(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ch = trimmed.first else { return "J" }
        return String(ch).uppercased()
    }
}

final class JBSquircleAvatarView: UIView {
    private let gradLayer = CAGradientLayer()
    private let label = UILabel()
    private let iconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerCurve = .continuous
        clipsToBounds = true

        gradLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        gradLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        layer.addSublayer(gradLayer)

        layer.borderWidth = 1.0 / UIScreen.main.scale
        layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor

        label.translatesAutoresizingMaskIntoConstraints = false
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        iconView.isHidden = true
        addSubview(iconView)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradLayer.frame = bounds
        CATransaction.commit()
        layer.cornerRadius = min(bounds.width, bounds.height) * 0.29
    }

    func configureWithTitle(_ title: String, seedKey: String? = nil, fontSize: CGFloat = 17) {
        let pair = JBGlassPalette.gradientPair(for: seedKey ?? title)
        gradLayer.colors = [pair.top.cgColor, pair.bottom.cgColor]
        label.font = .systemFont(ofSize: fontSize, weight: .bold)
        label.text = JBGlassPalette.initialCharacter(for: title)
        label.isHidden = false
        iconView.isHidden = true
    }

    func configureWithSymbol(_ symbol: String, topColor: UIColor, bottomColor: UIColor, pointSize: CGFloat = 17) {
        gradLayer.colors = [topColor.cgColor, bottomColor.cgColor]
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        iconView.image = UIImage(systemName: symbol, withConfiguration: cfg)
        iconView.isHidden = false
        label.isHidden = true
    }
}

// MARK: - JetWeb Specular Spring Glass Toast Banner

@objc private final class JBToastHandle: NSObject {
    weak var hostView: UIView?
    weak var wrap: UIView?
    var action: (() -> Void)?
    var dismissWorkItem: DispatchWorkItem?
    private var didInvokeAction = false
    private var didDismiss = false

    init(hostView: UIView, wrap: UIView, action: (() -> Void)?) {
        self.hostView = hostView
        self.wrap = wrap
        self.action = action
    }

    @objc func handleActionTap() {
        guard !didInvokeAction && !didDismiss else { return }
        didInvokeAction = true
        let cb = action
        action = nil
        dismiss(animated: true, duration: 0.16)
        cb?()
    }

    func dismiss(animated: Bool, duration: TimeInterval = 0.22) {
        guard !didDismiss else { return }
        didDismiss = true
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        action = nil
        if let host = hostView, JBToastBanner.activeHandles.object(forKey: host) === self {
            JBToastBanner.activeHandles.removeObject(forKey: host)
        }
        guard let wrap = wrap else { return }
        self.wrap = nil
        if animated {
            wrap.isUserInteractionEnabled = false
            UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn]) {
                wrap.alpha = 0
                wrap.transform = CGAffineTransform(translationX: 0, y: -12)
            } completion: { _ in
                wrap.removeFromSuperview()
            }
        } else {
            wrap.layer.removeAllAnimations()
            wrap.removeFromSuperview()
        }
    }
}

enum JBToastBanner {
    fileprivate static let activeHandles = NSMapTable<UIView, JBToastHandle>.weakToStrongObjects()

    static func dismissActive(in hostView: UIView, animated: Bool = false) {
        if let existing = activeHandles.object(forKey: hostView) {
            existing.dismiss(animated: animated)
        }
    }

    static func show(
        in hostView: UIView,
        message: String,
        symbol: String = "checkmark.circle.fill",
        tint: UIColor = .systemBlue,
        duration: TimeInterval = 2.3,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        dismissActive(in: hostView, animated: false)

        let cleanActionTitle = actionTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAction = !(cleanActionTitle?.isEmpty ?? true) && (action != nil)

        let wrap = UIView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.layer.shadowColor = UIColor.black.cgColor
        wrap.layer.shadowOpacity = 0.16
        wrap.layer.shadowRadius = 14
        wrap.layer.shadowOffset = CGSize(width: 0, height: 5)
        wrap.alpha = 0
        wrap.transform = CGAffineTransform(translationX: 0, y: -16)
        wrap.isUserInteractionEnabled = hasAction

        let isDark = (hostView.traitCollection.userInterfaceStyle == .dark)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderWidth = 1.0 / UIScreen.main.scale
        blur.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.20 : 0.75).cgColor
        blur.isUserInteractionEnabled = hasAction
        wrap.addSubview(blur)

        let roleFg = JBGlassPalette.foreground(for: JBGlassPalette.role(for: tint))

        let icon = UIImageView(image: UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)
        ))
        icon.tintColor = roleFg
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.isUserInteractionEnabled = false
        icon.translatesAutoresizingMaskIntoConstraints = false

        let lbl = UILabel()
        lbl.text = message
        lbl.font = .systemFont(ofSize: 12.5, weight: .semibold)
        lbl.textColor = .label
        lbl.numberOfLines = 2
        lbl.isUserInteractionEnabled = false
        lbl.translatesAutoresizingMaskIntoConstraints = false
        if hasAction {
            lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let stack = UIStackView(arrangedSubviews: [icon, lbl])
        stack.axis = .horizontal
        stack.spacing = 7
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)
        hostView.addSubview(wrap)

        let handle = JBToastHandle(hostView: hostView, wrap: wrap, action: hasAction ? action : nil)
        activeHandles.setObject(handle, forKey: hostView)

        if hasAction, let titleText = cleanActionTitle {
            let divider = UIView()
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.backgroundColor = UIColor.separator.withAlphaComponent(isDark ? 0.55 : 0.45)
            divider.isUserInteractionEnabled = false
            divider.setContentHuggingPriority(.required, for: .horizontal)
            divider.setContentCompressionResistancePriority(.required, for: .horizontal)

            let btn = UIButton(type: .system)
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.setTitle(titleText, for: .normal)
            btn.setTitleColor(roleFg, for: .normal)
            btn.tintColor = roleFg
            btn.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .bold)
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.addTarget(handle, action: #selector(JBToastHandle.handleActionTap), for: .touchUpInside)

            stack.addArrangedSubview(divider)
            stack.addArrangedSubview(btn)

            NSLayoutConstraint.activate([
                divider.widthAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),
                divider.heightAnchor.constraint(equalToConstant: 16),
                btn.heightAnchor.constraint(greaterThanOrEqualToConstant: 28)
            ])
        }

        NSLayoutConstraint.activate([
            wrap.topAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.topAnchor, constant: 8),
            wrap.centerXAnchor.constraint(equalTo: hostView.centerXAnchor),
            wrap.leadingAnchor.constraint(greaterThanOrEqualTo: hostView.leadingAnchor, constant: 16),
            wrap.trailingAnchor.constraint(lessThanOrEqualTo: hostView.trailingAnchor, constant: -16),

            blur.topAnchor.constraint(equalTo: wrap.topAnchor),
            blur.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),

            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -14)
        ])

        UIView.animate(
            withDuration: 0.26,
            delay: 0,
            usingSpringWithDamping: 0.84,
            initialSpringVelocity: 0.5,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            wrap.alpha = 1
            wrap.transform = .identity
        }

        let workItem = DispatchWorkItem { [weak handle] in
            handle?.dismiss(animated: true)
        }
        handle.dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, duration), execute: workItem)
    }
}

// MARK: - JetWeb Control-Center Frosted Glass Sheet System

struct JBGlassChipItem {
    let symbol: String
    let text: String
    let tint: UIColor
}

struct JBGlassTileItem {
    let symbol: String
    let title: String
    var subtitle: String = ""
    var tint: UIColor = .systemBlue
    var isActive: Bool = false
    var isEnabled: Bool = true
    let action: () -> Void
}

struct JBGlassRowItem {
    let symbol: String
    var tint: UIColor = .systemBlue
    let title: String
    var subtitle: String = ""
    var trailingText: String = ""
    var isSelected: Bool = false
    var isDestructive: Bool = false
    var showsChevron: Bool = false
    var isEnabled: Bool = true
    var toggleState: Bool? = nil
    var dismissesSheet: Bool = true
    var opensSecondaryPage: Bool = false
    let action: () -> Void
}

struct JBGlassQuickToolItem {
    let symbol: String
    let title: String
    var tint: UIColor = .systemBlue
    let action: () -> Void
}

struct JBGlassSecondaryPage {
    let title: String
    var subtitle: String = ""
    let sectionsProvider: () -> [[JBGlassRowItem]]
}

private final class JBGlassTileControl: UIControl {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subLabel = UILabel()
    private var tapAction: (() -> Void)?
    private var itemRole: JBGlassPalette.SemanticRole = .cobalt
    private var itemActive: Bool = false

    init(item: JBGlassTileItem, fixedHeight: CGFloat, onInvoke: @escaping (@escaping () -> Void) -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        isEnabled = item.isEnabled
        isUserInteractionEnabled = item.isEnabled
        itemRole = JBGlassPalette.role(for: item.tint)
        itemActive = item.isActive
        tapAction = { onInvoke(item.action) }

        let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(systemName: item.symbol, withConfiguration: cfg)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = item.title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false

        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.text = item.subtitle
        subLabel.font = .systemFont(ofSize: 10, weight: .medium)
        subLabel.textAlignment = .center
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.isHidden = item.subtitle.isEmpty
        subLabel.isUserInteractionEnabled = false

        let vStack = UIStackView(arrangedSubviews: [iconView, titleLabel, subLabel])
        vStack.translatesAutoresizingMaskIntoConstraints = false
        vStack.axis = .vertical
        vStack.alignment = .center
        vStack.spacing = 4
        vStack.setCustomSpacing(1.5, after: titleLabel)
        vStack.isUserInteractionEnabled = false
        addSubview(vStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: fixedHeight),
            iconView.heightAnchor.constraint(equalToConstant: 21),
            vStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            vStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            vStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ])

        applyVisualState()
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
                self.alpha = self.isEnabled ? (self.isHighlighted ? 0.78 : 1.0) : 0.38
            }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyVisualState()
    }

    private func applyVisualState() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        layer.borderWidth = 1.0 / UIScreen.main.scale

        if itemActive {
            let fg = JBGlassPalette.foreground(for: itemRole)
            backgroundColor = JBGlassPalette.chipFill(for: itemRole)
            layer.borderColor = JBGlassPalette.chipBorder(for: itemRole).cgColor
            iconView.tintColor = fg
            titleLabel.textColor = fg
            subLabel.textColor = fg.withAlphaComponent(0.85)
        } else {
            backgroundColor = UIColor.secondarySystemGroupedBackground.withAlphaComponent(isDark ? 0.56 : 0.80)
            layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.09 : 0.68).cgColor
            iconView.tintColor = .label
            titleLabel.textColor = .label
            subLabel.textColor = .secondaryLabel
        }
        alpha = isEnabled ? 1.0 : 0.38
    }

    @objc private func handleTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        tapAction?()
    }
}

private final class JBGlassRowControl: UIControl {
    private let item: JBGlassRowItem
    private let invokeHandler: (JBGlassRowItem) -> Void
    private var switchControl: UISwitch?

    init(item: JBGlassRowItem, showBottomSeparator: Bool, onInvoke: @escaping (JBGlassRowItem) -> Void) {
        self.item = item
        self.invokeHandler = onInvoke
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isEnabled = item.isEnabled
        isUserInteractionEnabled = item.isEnabled
        alpha = item.isEnabled ? 1.0 : 0.42

        let badge = UIView()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.layer.cornerRadius = 8
        badge.layer.cornerCurve = .continuous
        let role = JBGlassPalette.role(for: item.tint)
        let fgColor: UIColor = item.isDestructive ? .systemRed : JBGlassPalette.foreground(for: role)
        badge.backgroundColor = item.isDestructive
            ? UIColor.systemRed.withAlphaComponent(0.14)
            : JBGlassPalette.chipFill(for: role)
        badge.isUserInteractionEnabled = false
        addSubview(badge)

        let iconView = UIImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        iconView.image = UIImage(systemName: item.symbol, withConfiguration: cfg)
        iconView.tintColor = fgColor
        iconView.contentMode = .scaleAspectFit
        badge.addSubview(iconView)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = item.title
        titleLabel.font = .systemFont(ofSize: 14.5, weight: item.isSelected ? .semibold : .medium)
        titleLabel.textColor = item.isDestructive ? .systemRed : .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let rightStack = UIStackView()
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 6
        rightStack.isUserInteractionEnabled = (item.toggleState != nil)
        addSubview(rightStack)

        if !item.trailingText.isEmpty {
            let trail = UILabel()
            trail.text = item.trailingText
            trail.font = .systemFont(ofSize: 12.5, weight: .medium)
            trail.textColor = .secondaryLabel
            trail.isUserInteractionEnabled = false
            trail.setContentHuggingPriority(.required, for: .horizontal)
            trail.setContentCompressionResistancePriority(.required, for: .horizontal)
            rightStack.addArrangedSubview(trail)
        }

        if let toggleVal = item.toggleState {
            let sw = UISwitch()
            sw.isOn = toggleVal
            sw.isEnabled = item.isEnabled
            sw.onTintColor = item.tint
            sw.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            sw.addTarget(self, action: #selector(handleSwitchChanged), for: .valueChanged)
            sw.setContentHuggingPriority(.required, for: .horizontal)
            sw.setContentCompressionResistancePriority(.required, for: .horizontal)
            rightStack.addArrangedSubview(sw)
            switchControl = sw
        } else if item.isSelected {
            let check = UIImageView(
                image: UIImage(
                    systemName: "checkmark.circle.fill",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
                )
            )
            check.tintColor = .systemBlue
            check.contentMode = .scaleAspectFit
            check.isUserInteractionEnabled = false
            check.setContentHuggingPriority(.required, for: .horizontal)
            check.setContentCompressionResistancePriority(.required, for: .horizontal)
            rightStack.addArrangedSubview(check)
        } else if item.showsChevron || item.opensSecondaryPage {
            let chev = UIImageView(
                image: UIImage(
                    systemName: "chevron.right",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
                )
            )
            chev.tintColor = .tertiaryLabel
            chev.contentMode = .scaleAspectFit
            chev.isUserInteractionEnabled = false
            chev.setContentHuggingPriority(.required, for: .horizontal)
            chev.setContentCompressionResistancePriority(.required, for: .horizontal)
            rightStack.addArrangedSubview(chev)
        }

        let textLeadAnchor: NSLayoutXAxisAnchor
        if item.subtitle.isEmpty {
            addSubview(titleLabel)
            textLeadAnchor = titleLabel.leadingAnchor
        } else {
            let subtitleLabel = UILabel()
            subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
            subtitleLabel.text = item.subtitle
            subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
            subtitleLabel.textColor = .secondaryLabel
            subtitleLabel.numberOfLines = 1
            subtitleLabel.lineBreakMode = .byTruncatingTail
            subtitleLabel.isUserInteractionEnabled = false
            subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
            textStack.translatesAutoresizingMaskIntoConstraints = false
            textStack.axis = .vertical
            textStack.alignment = .leading
            textStack.spacing = 1.5
            textStack.isUserInteractionEnabled = false
            textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addSubview(textStack)
            textLeadAnchor = textStack.leadingAnchor

            NSLayoutConstraint.activate([
                textStack.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 11),
                textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8)
            ])
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: item.subtitle.isEmpty ? 46 : 54),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 29),
            badge.heightAnchor.constraint(equalToConstant: 29),

            iconView.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: badge.centerYAnchor),

            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        if item.subtitle.isEmpty {
            NSLayoutConstraint.activate([
                titleLabel.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 11),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8)
            ])
        }

        if showBottomSeparator {
            let sep = UIView()
            sep.translatesAutoresizingMaskIntoConstraints = false
            sep.backgroundColor = UIColor.separator.withAlphaComponent(0.36)
            sep.isUserInteractionEnabled = false
            addSubview(sep)
            NSLayoutConstraint.activate([
                sep.leadingAnchor.constraint(equalTo: textLeadAnchor),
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
            backgroundColor = isHighlighted ? UIColor.tertiarySystemFill.withAlphaComponent(0.65) : .clear
        }
    }

    @objc private func handleTap() {
        UISelectionFeedbackGenerator().selectionChanged()
        if let sw = switchControl {
            sw.setOn(!sw.isOn, animated: true)
        }
        invokeHandler(item)
    }

    @objc private func handleSwitchChanged() {
        UISelectionFeedbackGenerator().selectionChanged()
        invokeHandler(item)
    }
}

private final class JBGlassQuickToolControl: UIControl {
    private let tapAction: () -> Void

    init(item: JBGlassQuickToolItem, onInvoke: @escaping (@escaping () -> Void) -> Void) {
        self.tapAction = { onInvoke(item.action) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let role = JBGlassPalette.role(for: item.tint)
        let fg = JBGlassPalette.foreground(for: role)

        let iconView = UIImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(
            systemName: item.symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
        )
        iconView.tintColor = fg
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = item.title
        lbl.font = .systemFont(ofSize: 11, weight: .medium)
        lbl.textColor = .label
        lbl.textAlignment = .center
        lbl.lineBreakMode = .byTruncatingTail
        lbl.isUserInteractionEnabled = false

        let vStack = UIStackView(arrangedSubviews: [iconView, lbl])
        vStack.translatesAutoresizingMaskIntoConstraints = false
        vStack.axis = .vertical
        vStack.alignment = .center
        vStack.spacing = 4
        vStack.isUserInteractionEnabled = false
        addSubview(vStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 19),
            vStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            vStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            vStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        ])

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.alpha = self.isHighlighted ? 0.55 : 1.0
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity
            }
        }
    }

    @objc private func handleTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        tapAction()
    }
}

final class JBGlassSheetController: UIViewController {
    enum HeaderIcon {
        case siteTitle(String, seedKey: String? = nil)
        case symbol(name: String, top: UIColor, bottom: UIColor)
    }

    private let headerIcon: HeaderIcon
    private let sheetTitle: String
    private let sheetSubtitle: String
    private let chips: [JBGlassChipItem]
    private let tiles: [JBGlassTileItem]
    private let quickTools: [JBGlassQuickToolItem]
    private let sections: [[JBGlassRowItem]]
    private let primaryChipsProvider: (() -> [JBGlassChipItem])?
    private let primarySectionsProvider: (() -> [[JBGlassRowItem]])?
    private let secondaryPage: JBGlassSecondaryPage?
    private let showsBackOnSecondary: Bool
    private let onCancel: (() -> Void)?

    private var isShowingSecondary: Bool

    private let dimView = UIView()
    private let shadowWrap = UIView()
    private let glassCard = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let headerHostView = UIView()
    private let scrollView = UIScrollView()
    private let bodyStack = UIStackView()
    private var cardBottomConstraint: NSLayoutConstraint!
    private var didAnimateIn = false
    private var isDismissingSheet = false

    init(
        icon: HeaderIcon,
        title: String,
        subtitle: String = "",
        chips: [JBGlassChipItem] = [],
        tiles: [JBGlassTileItem] = [],
        quickTools: [JBGlassQuickToolItem] = [],
        sections: [[JBGlassRowItem]],
        primaryChipsProvider: (() -> [JBGlassChipItem])? = nil,
        primarySectionsProvider: (() -> [[JBGlassRowItem]])? = nil,
        secondaryPage: JBGlassSecondaryPage? = nil,
        startAtSecondary: Bool = false,
        onCancel: (() -> Void)? = nil
    ) {
        self.headerIcon = icon
        self.sheetTitle = title
        self.sheetSubtitle = subtitle
        self.chips = chips
        self.tiles = tiles
        self.quickTools = quickTools
        self.sections = sections
        self.primaryChipsProvider = primaryChipsProvider
        self.primarySectionsProvider = primarySectionsProvider
        self.secondaryPage = secondaryPage
        let openSecondary = startAtSecondary && (secondaryPage != nil)
        self.isShowingSecondary = openSecondary
        self.showsBackOnSecondary = !openSecondary
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        dimView.translatesAutoresizingMaskIntoConstraints = false
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        dimView.alpha = 0
        let tapDim = UITapGestureRecognizer(target: self, action: #selector(dismissTapped))
        dimView.addGestureRecognizer(tapDim)
        view.addSubview(dimView)

        shadowWrap.translatesAutoresizingMaskIntoConstraints = false
        shadowWrap.backgroundColor = .clear
        shadowWrap.layer.shadowColor = UIColor.black.cgColor
        shadowWrap.layer.shadowOpacity = 0.22
        shadowWrap.layer.shadowRadius = 26
        shadowWrap.layer.shadowOffset = CGSize(width: 0, height: 10)
        shadowWrap.transform = CGAffineTransform(translationX: 0, y: 420)
        view.addSubview(shadowWrap)

        glassCard.translatesAutoresizingMaskIntoConstraints = false
        glassCard.layer.cornerRadius = 26
        glassCard.layer.cornerCurve = .continuous
        glassCard.clipsToBounds = true
        shadowWrap.addSubview(glassCard)

        let grabber = UIView()
        grabber.translatesAutoresizingMaskIntoConstraints = false
        grabber.backgroundColor = UIColor.tertiaryLabel.withAlphaComponent(0.55)
        grabber.layer.cornerRadius = 2.25
        glassCard.contentView.addSubview(grabber)

        headerHostView.translatesAutoresizingMaskIntoConstraints = false
        glassCard.contentView.addSubview(headerHostView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        glassCard.contentView.addSubview(scrollView)

        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.axis = .vertical
        bodyStack.spacing = 10
        scrollView.addSubview(bodyStack)

        let contentHeightConstraint = scrollView.heightAnchor.constraint(equalTo: bodyStack.heightAnchor)
        contentHeightConstraint.priority = UILayoutPriority(995)

        let compactSheetConstraint = shadowWrap.heightAnchor.constraint(equalToConstant: 0)
        compactSheetConstraint.priority = UILayoutPriority(50)

        cardBottomConstraint = shadowWrap.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        let lead = shadowWrap.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12)
        lead.priority = UILayoutPriority(999)
        let trail = shadowWrap.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12)
        trail.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            dimView.topAnchor.constraint(equalTo: view.topAnchor),
            dimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            shadowWrap.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            lead,
            trail,
            shadowWrap.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            shadowWrap.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            cardBottomConstraint,
            compactSheetConstraint,

            glassCard.topAnchor.constraint(equalTo: shadowWrap.topAnchor),
            glassCard.leadingAnchor.constraint(equalTo: shadowWrap.leadingAnchor),
            glassCard.trailingAnchor.constraint(equalTo: shadowWrap.trailingAnchor),
            glassCard.bottomAnchor.constraint(equalTo: shadowWrap.bottomAnchor),

            grabber.topAnchor.constraint(equalTo: glassCard.contentView.topAnchor, constant: 8),
            grabber.centerXAnchor.constraint(equalTo: glassCard.contentView.centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 36),
            grabber.heightAnchor.constraint(equalToConstant: 4.5),

            headerHostView.topAnchor.constraint(equalTo: grabber.bottomAnchor, constant: 10),
            headerHostView.leadingAnchor.constraint(equalTo: glassCard.contentView.leadingAnchor, constant: 16),
            headerHostView.trailingAnchor.constraint(equalTo: glassCard.contentView.trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: headerHostView.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: glassCard.contentView.leadingAnchor, constant: 13),
            scrollView.trailingAnchor.constraint(equalTo: glassCard.contentView.trailingAnchor, constant: -13),
            scrollView.bottomAnchor.constraint(equalTo: glassCard.contentView.bottomAnchor, constant: -13),
            contentHeightConstraint,

            bodyStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            bodyStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            bodyStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleCardPan(_:)))
        glassCard.addGestureRecognizer(pan)

        rebuildContent(animated: false)
        updateSpecularBorder()
    }

    private func rebuildContent(animated: Bool) {
        headerHostView.subviews.forEach { $0.removeFromSuperview() }
        let hdr = buildHeaderView()
        headerHostView.addSubview(hdr)
        NSLayoutConstraint.activate([
            hdr.topAnchor.constraint(equalTo: headerHostView.topAnchor),
            hdr.leadingAnchor.constraint(equalTo: headerHostView.leadingAnchor),
            hdr.trailingAnchor.constraint(equalTo: headerHostView.trailingAnchor),
            hdr.bottomAnchor.constraint(equalTo: headerHostView.bottomAnchor)
        ])

        bodyStack.arrangedSubviews.forEach { v in
            bodyStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let isDark = (traitCollection.userInterfaceStyle == .dark)
        if !isShowingSecondary {
            if !tiles.isEmpty {
                let hasSub = tiles.contains { !$0.subtitle.isEmpty }
                let tileH: CGFloat = hasSub ? 66 : 62
                let tileRow = UIStackView()
                tileRow.translatesAutoresizingMaskIntoConstraints = false
                tileRow.axis = .horizontal
                tileRow.distribution = .fillEqually
                tileRow.alignment = .fill
                tileRow.spacing = 8
                tileRow.heightAnchor.constraint(equalToConstant: tileH).isActive = true
                for t in tiles {
                    let ctrl = JBGlassTileControl(item: t, fixedHeight: tileH) { [weak self] action in
                        self?.dismissAndInvoke(action)
                    }
                    tileRow.addArrangedSubview(ctrl)
                }
                bodyStack.addArrangedSubview(tileRow)
            }

            let activeSections = (primarySectionsProvider?() ?? sections).filter { !$0.isEmpty }
            for group in activeSections {
                bodyStack.addArrangedSubview(makeSectionCard(group: group, isDark: isDark))
            }

            if !quickTools.isEmpty {
                let quickCard = UIView()
                quickCard.translatesAutoresizingMaskIntoConstraints = false
                quickCard.backgroundColor = UIColor.secondarySystemGroupedBackground.withAlphaComponent(isDark ? 0.56 : 0.80)
                quickCard.layer.cornerRadius = 16
                quickCard.layer.cornerCurve = .continuous
                quickCard.layer.borderWidth = 1.0 / UIScreen.main.scale
                quickCard.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.09 : 0.68).cgColor
                quickCard.clipsToBounds = true

                let qStack = UIStackView()
                qStack.translatesAutoresizingMaskIntoConstraints = false
                qStack.axis = .horizontal
                qStack.distribution = .fillEqually
                qStack.alignment = .fill
                qStack.spacing = 2
                for qt in quickTools {
                    let ctrl = JBGlassQuickToolControl(item: qt) { [weak self] action in
                        self?.dismissAndInvoke(action)
                    }
                    qStack.addArrangedSubview(ctrl)
                }
                quickCard.addSubview(qStack)
                NSLayoutConstraint.activate([
                    qStack.topAnchor.constraint(equalTo: quickCard.topAnchor),
                    qStack.leadingAnchor.constraint(equalTo: quickCard.leadingAnchor, constant: 4),
                    qStack.trailingAnchor.constraint(equalTo: quickCard.trailingAnchor, constant: -4),
                    qStack.bottomAnchor.constraint(equalTo: quickCard.bottomAnchor)
                ])
                bodyStack.addArrangedSubview(quickCard)
            }
        } else if let sec = secondaryPage {
            let secSections = sec.sectionsProvider().filter { !$0.isEmpty }
            for group in secSections {
                bodyStack.addArrangedSubview(makeSectionCard(group: group, isDark: isDark))
            }
        }

        scrollView.setContentOffset(.zero, animated: false)
        if animated {
            headerHostView.alpha = 0.25
            scrollView.alpha = 0.25
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.headerHostView.alpha = 1.0
                self.scrollView.alpha = 1.0
                self.view.layoutIfNeeded()
            }
        }
    }

    private func makeSectionCard(group: [JBGlassRowItem], isDark: Bool) -> UIView {
        let groupCard = UIView()
        groupCard.translatesAutoresizingMaskIntoConstraints = false
        groupCard.backgroundColor = UIColor.secondarySystemGroupedBackground.withAlphaComponent(isDark ? 0.56 : 0.80)
        groupCard.layer.cornerRadius = 16
        groupCard.layer.cornerCurve = .continuous
        groupCard.layer.borderWidth = 1.0 / UIScreen.main.scale
        groupCard.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.09 : 0.68).cgColor
        groupCard.clipsToBounds = true

        let rowsStack = UIStackView()
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.axis = .vertical
        rowsStack.spacing = 0
        for (idx, rowItem) in group.enumerated() {
            let rowCtrl = JBGlassRowControl(
                item: rowItem,
                showBottomSeparator: idx < (group.count - 1)
            ) { [weak self] invoked in
                guard let self = self else { return }
                if invoked.opensSecondaryPage, self.secondaryPage != nil {
                    invoked.action()
                    self.isShowingSecondary = true
                    self.rebuildContent(animated: true)
                    return
                }
                if invoked.dismissesSheet {
                    self.dismissAndInvoke(invoked.action)
                } else {
                    invoked.action()
                    if self.isShowingSecondary {
                        self.rebuildContent(animated: false)
                    }
                }
            }
            rowsStack.addArrangedSubview(rowCtrl)
        }
        groupCard.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            rowsStack.topAnchor.constraint(equalTo: groupCard.topAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: groupCard.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: groupCard.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: groupCard.bottomAnchor)
        ])
        return groupCard
    }

    @objc private func backToPrimaryTapped() {
        guard isShowingSecondary else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isShowingSecondary = false
        rebuildContent(animated: true)
    }

    private func buildHeaderView() -> UIView {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let closeBtn = UIButton(type: .system)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.9)
        closeBtn.layer.cornerRadius = 14
        let xCfg = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
        closeBtn.setImage(UIImage(systemName: "xmark", withConfiguration: xCfg), for: .normal)
        closeBtn.tintColor = .secondaryLabel
        closeBtn.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        container.addSubview(closeBtn)

        let textStack = UIStackView()
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 4
        container.addSubview(textStack)

        let titleLbl = UILabel()
        titleLbl.font = .systemFont(ofSize: 16.5, weight: .bold)
        titleLbl.textColor = .label
        titleLbl.lineBreakMode = .byTruncatingTail
        textStack.addArrangedSubview(titleLbl)

        if isShowingSecondary, let sec = secondaryPage {
            titleLbl.text = sec.title
            if !sec.subtitle.isEmpty {
                let subLbl = UILabel()
                subLbl.text = sec.subtitle
                subLbl.font = .systemFont(ofSize: 12, weight: .regular)
                subLbl.textColor = .secondaryLabel
                subLbl.lineBreakMode = .byTruncatingMiddle
                textStack.addArrangedSubview(subLbl)
            }

            let leadingAnchorView: UIView
            if showsBackOnSecondary {
                let backBtn = UIButton(type: .system)
                backBtn.translatesAutoresizingMaskIntoConstraints = false
                backBtn.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.9)
                backBtn.layer.cornerRadius = 14
                backBtn.setImage(
                    UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)),
                    for: .normal
                )
                backBtn.setTitle(" 返回", for: .normal)
                backBtn.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
                backBtn.tintColor = .label
                backBtn.contentEdgeInsets = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 12)
                backBtn.addTarget(self, action: #selector(backToPrimaryTapped), for: .touchUpInside)
                container.addSubview(backBtn)
                NSLayoutConstraint.activate([
                    backBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    backBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    backBtn.heightAnchor.constraint(equalToConstant: 28)
                ])
                leadingAnchorView = backBtn
            } else {
                let avatar = JBSquircleAvatarView(frame: .zero)
                switch headerIcon {
                case .siteTitle(let t, let seed):
                    avatar.configureWithTitle(t, seedKey: seed, fontSize: 17)
                case .symbol(let name, let top, let bottom):
                    avatar.configureWithSymbol(name, topColor: top, bottomColor: bottom, pointSize: 17)
                }
                container.addSubview(avatar)
                NSLayoutConstraint.activate([
                    avatar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    avatar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    avatar.widthAnchor.constraint(equalToConstant: 38),
                    avatar.heightAnchor.constraint(equalToConstant: 38)
                ])
                leadingAnchorView = avatar
            }

            NSLayoutConstraint.activate([
                closeBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                closeBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                closeBtn.widthAnchor.constraint(equalToConstant: 28),
                closeBtn.heightAnchor.constraint(equalToConstant: 28),

                textStack.leadingAnchor.constraint(equalTo: leadingAnchorView.trailingAnchor, constant: 10),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: closeBtn.leadingAnchor, constant: -8),
                textStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 1),
                textStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -1),
                container.heightAnchor.constraint(greaterThanOrEqualToConstant: 42)
            ])
        } else {
            let avatar = JBSquircleAvatarView(frame: .zero)
            switch headerIcon {
            case .siteTitle(let t, let seed):
                avatar.configureWithTitle(t, seedKey: seed, fontSize: 17)
            case .symbol(let name, let top, let bottom):
                avatar.configureWithSymbol(name, topColor: top, bottomColor: bottom, pointSize: 17)
            }
            container.addSubview(avatar)

            titleLbl.text = sheetTitle
            if !sheetSubtitle.isEmpty {
                let subLbl = UILabel()
                subLbl.text = sheetSubtitle
                subLbl.font = .systemFont(ofSize: 12, weight: .regular)
                subLbl.textColor = .secondaryLabel
                subLbl.lineBreakMode = .byTruncatingMiddle
                subLbl.widthAnchor.constraint(lessThanOrEqualToConstant: 310).isActive = true
                textStack.addArrangedSubview(subLbl)
            }

            let activeChips = primaryChipsProvider?() ?? chips
            if !activeChips.isEmpty {
                let chipRow = UIStackView()
                chipRow.axis = .horizontal
                chipRow.spacing = 5.5
                chipRow.alignment = .center
                for ch in activeChips {
                    chipRow.addArrangedSubview(makeChipView(ch))
                }
                textStack.addArrangedSubview(chipRow)
            }

            NSLayoutConstraint.activate([
                avatar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                avatar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                avatar.widthAnchor.constraint(equalToConstant: 38),
                avatar.heightAnchor.constraint(equalToConstant: 38),

                closeBtn.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                closeBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                closeBtn.widthAnchor.constraint(equalToConstant: 28),
                closeBtn.heightAnchor.constraint(equalToConstant: 28),

                textStack.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 11),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: closeBtn.leadingAnchor, constant: -8),
                textStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 1),
                textStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -1),
                container.heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
            ])
        }

        return container
    }

    private func makeChipView(_ chip: JBGlassChipItem) -> UIView {
        let role = JBGlassPalette.role(for: chip.tint)
        let fgColor = JBGlassPalette.foreground(for: role)

        let pill = UIView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.backgroundColor = JBGlassPalette.chipFill(for: role)
        pill.layer.cornerRadius = 7
        pill.layer.cornerCurve = .continuous
        pill.layer.borderWidth = 1.0 / UIScreen.main.scale
        pill.layer.borderColor = JBGlassPalette.chipBorder(for: role).cgColor

        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        let cfg = UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
        iv.image = UIImage(systemName: chip.symbol, withConfiguration: cfg)
        iv.tintColor = fgColor
        iv.contentMode = .scaleAspectFit
        iv.setContentHuggingPriority(.required, for: .horizontal)

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = chip.text
        lbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        lbl.textColor = fgColor
        lbl.setContentCompressionResistancePriority(.required, for: .horizontal)

        pill.addSubview(iv)
        pill.addSubview(lbl)

        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: 21),
            iv.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6.5),
            iv.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            lbl.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 3.5),
            lbl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -7),
            lbl.centerYAnchor.constraint(equalTo: pill.centerYAnchor)
        ])
        return pill
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAnimateIn else { return }
        didAnimateIn = true
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.85,
            initialSpringVelocity: 0.6,
            options: [.allowUserInteraction, .curveEaseOut]
        ) {
            self.dimView.alpha = 1.0
            self.shadowWrap.transform = .identity
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if shadowWrap.bounds.width > 0 {
            shadowWrap.layer.shadowPath = UIBezierPath(
                roundedRect: shadowWrap.bounds,
                cornerRadius: 26
            ).cgPath
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateSpecularBorder()
    }

    private func updateSpecularBorder() {
        let isDark = (traitCollection.userInterfaceStyle == .dark)
        glassCard.layer.borderWidth = 1.0 / UIScreen.main.scale
        glassCard.layer.borderColor = UIColor.white.withAlphaComponent(isDark ? 0.18 : 0.68).cgColor
    }

    @objc private func handleCardPan(_ pan: UIPanGestureRecognizer) {
        let dy = pan.translation(in: view).y
        switch pan.state {
        case .changed:
            if dy > 0 {
                shadowWrap.transform = CGAffineTransform(translationX: 0, y: dy)
                let progress = min(1.0, dy / 260.0)
                dimView.alpha = 1.0 - (progress * 0.65)
            } else {
                shadowWrap.transform = CGAffineTransform(translationX: 0, y: dy * 0.18)
            }
        case .ended, .cancelled:
            let vy = pan.velocity(in: view).y
            if dy > 105 || vy > 850 {
                dismissAndInvoke(onCancel)
            } else {
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    usingSpringWithDamping: 0.86,
                    initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction]
                ) {
                    self.shadowWrap.transform = .identity
                    self.dimView.alpha = 1.0
                }
            }
        default:
            break
        }
    }

    @objc private func dismissTapped() {
        dismissAndInvoke(onCancel)
    }

    private func dismissAndInvoke(_ action: (() -> Void)?) {
        guard !isDismissingSheet else { return }
        isDismissingSheet = true
        UIView.animate(
            withDuration: 0.19,
            delay: 0,
            options: [.curveEaseIn]
        ) {
            self.dimView.alpha = 0
            self.shadowWrap.transform = CGAffineTransform(translationX: 0, y: self.shadowWrap.bounds.height + 40)
        } completion: { _ in
            self.dismiss(animated: false) {
                action?()
            }
        }
    }
}
