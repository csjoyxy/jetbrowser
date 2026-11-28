import UIKit

enum JBGlassPalette {
    enum SemanticRole {
        case cobalt
        case emerald
        case amber
        case purple
        case crimson
        case neutral
    }

    static func foreground(for role: SemanticRole) -> UIColor {
        UIColor { tc in
            let dark = (tc.userInterfaceStyle == .dark)
            switch role {
            case .cobalt:
                return dark
                    ? UIColor(red: 0.44, green: 0.76, blue: 1.00, alpha: 1.0)
                    : UIColor(red: 0.05, green: 0.36, blue: 0.84, alpha: 1.0)
            case .emerald:
                return dark
                    ? UIColor(red: 0.34, green: 0.92, blue: 0.56, alpha: 1.0)
                    : UIColor(red: 0.04, green: 0.46, blue: 0.22, alpha: 1.0)
            case .amber:
                return dark
                    ? UIColor(red: 1.00, green: 0.76, blue: 0.28, alpha: 1.0)
                    : UIColor(red: 0.72, green: 0.29, blue: 0.02, alpha: 1.0)
            case .purple:
                return dark
                    ? UIColor(red: 0.84, green: 0.62, blue: 1.00, alpha: 1.0)
                    : UIColor(red: 0.46, green: 0.18, blue: 0.76, alpha: 1.0)
            case .crimson:
                return dark
                    ? UIColor(red: 1.00, green: 0.46, blue: 0.48, alpha: 1.0)
                    : UIColor(red: 0.78, green: 0.14, blue: 0.20, alpha: 1.0)
            case .neutral:
                return dark
                    ? UIColor(white: 0.84, alpha: 1.0)
                    : UIColor(white: 0.25, alpha: 1.0)
            }
        }
    }

    static func pillBackground(for role: SemanticRole) -> UIColor {
        UIColor { tc in
            let dark = (tc.userInterfaceStyle == .dark)
            switch role {
            case .cobalt:
                return dark
                    ? UIColor(red: 0.10, green: 0.25, blue: 0.48, alpha: 0.76)
                    : UIColor(red: 0.90, green: 0.95, blue: 1.00, alpha: 0.94)
            case .emerald:
                return dark
                    ? UIColor(red: 0.08, green: 0.34, blue: 0.20, alpha: 0.76)
                    : UIColor(red: 0.90, green: 0.98, blue: 0.93, alpha: 0.94)
            case .amber:
                return dark
                    ? UIColor(red: 0.38, green: 0.23, blue: 0.05, alpha: 0.76)
                    : UIColor(red: 1.00, green: 0.95, blue: 0.88, alpha: 0.94)
            case .purple:
                return dark
                    ? UIColor(red: 0.30, green: 0.15, blue: 0.44, alpha: 0.78)
                    : UIColor(red: 0.95, green: 0.91, blue: 1.00, alpha: 0.94)
            case .crimson:
                return dark
                    ? UIColor(red: 0.40, green: 0.12, blue: 0.15, alpha: 0.78)
                    : UIColor(red: 1.00, green: 0.91, blue: 0.92, alpha: 0.94)
            case .neutral:
                return dark
                    ? UIColor(white: 0.22, alpha: 0.78)
                    : UIColor(white: 0.94, alpha: 0.92)
            }
        }
    }

    static let avatarGradients: [(top: UIColor, bottom: UIColor)] = [
        (UIColor(red: 0.12, green: 0.50, blue: 0.96, alpha: 1.0), UIColor(red: 0.08, green: 0.70, blue: 0.92, alpha: 1.0)),
        (UIColor(red: 0.08, green: 0.68, blue: 0.58, alpha: 1.0), UIColor(red: 0.06, green: 0.46, blue: 0.66, alpha: 1.0)),
        (UIColor(red: 0.48, green: 0.32, blue: 0.94, alpha: 1.0), UIColor(red: 0.72, green: 0.26, blue: 0.76, alpha: 1.0)),
        (UIColor(red: 0.95, green: 0.48, blue: 0.16, alpha: 1.0), UIColor(red: 0.88, green: 0.26, blue: 0.36, alpha: 1.0)),
        (UIColor(red: 0.18, green: 0.64, blue: 0.42, alpha: 1.0), UIColor(red: 0.10, green: 0.48, blue: 0.44, alpha: 1.0)),
        (UIColor(red: 0.22, green: 0.42, blue: 0.88, alpha: 1.0), UIColor(red: 0.34, green: 0.24, blue: 0.78, alpha: 1.0))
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
        layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor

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
        layer.cornerRadius = min(bounds.width, bounds.height) * 0.28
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

enum JBToastBanner {
    static func show(in hostView: UIView, message: String, symbol: String = "checkmark.circle.fill") {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderWidth = 1.0 / UIScreen.main.scale
        blur.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        blur.alpha = 0
        blur.transform = CGAffineTransform(translationX: 0, y: -14)
        blur.isUserInteractionEnabled = false

        let icon = UIImageView(image: UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        ))
        icon.tintColor = .systemBlue
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let lbl = UILabel()
        lbl.text = message
        lbl.font = .systemFont(ofSize: 13, weight: .semibold)
        lbl.textColor = .label
        lbl.numberOfLines = 2
        lbl.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [icon, lbl])
        stack.axis = .horizontal
        stack.spacing = 7
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)
        hostView.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.topAnchor, constant: 10),
            blur.centerXAnchor.constraint(equalTo: hostView.centerXAnchor),
            blur.leadingAnchor.constraint(greaterThanOrEqualTo: hostView.leadingAnchor, constant: 20),
            blur.trailingAnchor.constraint(lessThanOrEqualTo: hostView.trailingAnchor, constant: -20),

            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -14)
        ])

        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            blur.alpha = 1
            blur.transform = .identity
        }
        UIView.animate(withDuration: 0.24, delay: 2.1, options: [.curveEaseIn]) {
            blur.alpha = 0
            blur.transform = CGAffineTransform(translationX: 0, y: -10)
        } completion: { _ in
            blur.removeFromSuperview()
        }
    }
}
