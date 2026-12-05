import UIKit

final class ErrorOverlayView: UIView {
    var failedURLString: String = ""
    var onRetry: (() -> Void)?
    var onOpenExternal: (() -> Void)?
    var onGoStartPage: (() -> Void)?

    private let shadowWrap = UIView()
    private let glassCard = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let medallion = JBSquircleAvatarView(frame: .zero)
    private let titleLabel = UILabel()
    private let urlPill = UIView()
    private let urlLabel = UILabel()
    private let detailLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let externalButton = UIButton(type: .system)
    private let startButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .secondarySystemBackground
        isHidden = true

        shadowWrap.translatesAutoresizingMaskIntoConstraints = false
        shadowWrap.layer.shadowColor = UIColor.black.cgColor
        shadowWrap.layer.shadowOpacity = 0.10
        shadowWrap.layer.shadowRadius = 20
        shadowWrap.layer.shadowOffset = CGSize(width: 0, height: 8)
        addSubview(shadowWrap)

        glassCard.translatesAutoresizingMaskIntoConstraints = false
        glassCard.layer.cornerRadius = 24
        glassCard.layer.cornerCurve = .continuous
        glassCard.clipsToBounds = true
        glassCard.layer.borderWidth = 1.0 / UIScreen.main.scale
        glassCard.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        shadowWrap.addSubview(glassCard)

        medallion.configureWithSymbol(
            "wifi.exclamationmark",
            topColor: UIColor(red: 0.16, green: 0.48, blue: 0.94, alpha: 1.0),
            bottomColor: UIColor(red: 0.28, green: 0.30, blue: 0.86, alpha: 1.0),
            pointSize: 23
        )
        glassCard.contentView.addSubview(medallion)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        glassCard.contentView.addSubview(titleLabel)

        urlPill.translatesAutoresizingMaskIntoConstraints = false
        urlPill.backgroundColor = UIColor.tertiarySystemFill
        urlPill.layer.cornerRadius = 8
        urlPill.layer.cornerCurve = .continuous
        glassCard.contentView.addSubview(urlPill)

        urlLabel.translatesAutoresizingMaskIntoConstraints = false
        urlLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
        urlLabel.textColor = .secondaryLabel
        urlLabel.textAlignment = .center
        urlLabel.numberOfLines = 2
        urlLabel.lineBreakMode = .byTruncatingMiddle
        urlPill.addSubview(urlLabel)

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        glassCard.contentView.addSubview(detailLabel)

        var retryCfg = UIButton.Configuration.filled()
        retryCfg.title = "重新加载"
        retryCfg.image = UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        retryCfg.imagePadding = 6
        retryCfg.cornerStyle = .capsule
        retryCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        retryButton.configuration = retryCfg
        retryButton.titleLabel?.adjustsFontSizeToFitWidth = true
        retryButton.titleLabel?.minimumScaleFactor = 0.8
        retryButton.titleLabel?.lineBreakMode = .byTruncatingTail
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        var extCfg = UIButton.Configuration.tinted()
        extCfg.title = "外部打开"
        extCfg.image = UIImage(systemName: "safari", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        extCfg.imagePadding = 6
        extCfg.cornerStyle = .capsule
        extCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        externalButton.configuration = extCfg
        externalButton.titleLabel?.adjustsFontSizeToFitWidth = true
        externalButton.titleLabel?.minimumScaleFactor = 0.8
        externalButton.titleLabel?.lineBreakMode = .byTruncatingTail
        externalButton.addTarget(self, action: #selector(externalTapped), for: .touchUpInside)

        var startCfg = UIButton.Configuration.plain()
        startCfg.title = "返回起始页"
        startButton.configuration = startCfg
        startButton.addTarget(self, action: #selector(startTapped), for: .touchUpInside)

        let rowBtns = UIStackView(arrangedSubviews: [retryButton, externalButton])
        rowBtns.translatesAutoresizingMaskIntoConstraints = false
        rowBtns.axis = .horizontal
        rowBtns.distribution = .fillEqually
        rowBtns.spacing = 10
        rowBtns.alignment = .fill

        let vStack = UIStackView(arrangedSubviews: [rowBtns, startButton])
        vStack.translatesAutoresizingMaskIntoConstraints = false
        vStack.axis = .vertical
        vStack.spacing = 8
        vStack.alignment = .center
        glassCard.contentView.addSubview(vStack)

        NSLayoutConstraint.activate([
            shadowWrap.centerXAnchor.constraint(equalTo: centerXAnchor),
            shadowWrap.centerYAnchor.constraint(equalTo: centerYAnchor),
            shadowWrap.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 22),
            shadowWrap.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -22),
            shadowWrap.widthAnchor.constraint(lessThanOrEqualToConstant: 390),

            glassCard.topAnchor.constraint(equalTo: shadowWrap.topAnchor),
            glassCard.leadingAnchor.constraint(equalTo: shadowWrap.leadingAnchor),
            glassCard.trailingAnchor.constraint(equalTo: shadowWrap.trailingAnchor),
            glassCard.bottomAnchor.constraint(equalTo: shadowWrap.bottomAnchor),

            medallion.topAnchor.constraint(equalTo: glassCard.contentView.topAnchor, constant: 24),
            medallion.centerXAnchor.constraint(equalTo: glassCard.contentView.centerXAnchor),
            medallion.widthAnchor.constraint(equalToConstant: 54),
            medallion.heightAnchor.constraint(equalToConstant: 54),

            titleLabel.topAnchor.constraint(equalTo: medallion.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: glassCard.contentView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: glassCard.contentView.trailingAnchor, constant: -20),

            urlPill.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            urlPill.centerXAnchor.constraint(equalTo: glassCard.contentView.centerXAnchor),
            urlPill.leadingAnchor.constraint(greaterThanOrEqualTo: glassCard.contentView.leadingAnchor, constant: 18),
            urlPill.trailingAnchor.constraint(lessThanOrEqualTo: glassCard.contentView.trailingAnchor, constant: -18),

            urlLabel.topAnchor.constraint(equalTo: urlPill.topAnchor, constant: 5),
            urlLabel.bottomAnchor.constraint(equalTo: urlPill.bottomAnchor, constant: -5),
            urlLabel.leadingAnchor.constraint(equalTo: urlPill.leadingAnchor, constant: 10),
            urlLabel.trailingAnchor.constraint(equalTo: urlPill.trailingAnchor, constant: -10),

            detailLabel.topAnchor.constraint(equalTo: urlPill.bottomAnchor, constant: 12),
            detailLabel.leadingAnchor.constraint(equalTo: glassCard.contentView.leadingAnchor, constant: 20),
            detailLabel.trailingAnchor.constraint(equalTo: glassCard.contentView.trailingAnchor, constant: -20),

            vStack.topAnchor.constraint(equalTo: detailLabel.bottomAnchor, constant: 20),
            vStack.leadingAnchor.constraint(equalTo: glassCard.contentView.leadingAnchor, constant: 16),
            vStack.trailingAnchor.constraint(equalTo: glassCard.contentView.trailingAnchor, constant: -16),
            rowBtns.widthAnchor.constraint(equalTo: vStack.widthAnchor),
            vStack.bottomAnchor.constraint(equalTo: glassCard.contentView.bottomAnchor, constant: -18)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func isSSLError(_ error: NSError?) -> Bool {
        guard let error = error, error.domain == NSURLErrorDomain else { return false }
        switch error.code {
        case NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid,
             NSURLErrorSecureConnectionFailed,
             NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired:
            return true
        default:
            return false
        }
    }

    func configure(error: NSError?, failedURL: String) {
        failedURLString = failedURL
        let isSSL = ErrorOverlayView.isSSLError(error)
        if isSSL {
            medallion.configureWithSymbol(
                "exclamationmark.shield.fill",
                topColor: UIColor(red: 0.96, green: 0.56, blue: 0.14, alpha: 1.0),
                bottomColor: UIColor(red: 0.88, green: 0.30, blue: 0.22, alpha: 1.0),
                pointSize: 23
            )
            titleLabel.text = "安全连接 / 证书校验失败"
        } else {
            medallion.configureWithSymbol(
                "wifi.exclamationmark",
                topColor: UIColor(red: 0.16, green: 0.48, blue: 0.94, alpha: 1.0),
                bottomColor: UIColor(red: 0.28, green: 0.30, blue: 0.86, alpha: 1.0),
                pointSize: 23
            )
            titleLabel.text = "无法打开此页面"
        }
        urlLabel.text = failedURL.isEmpty ? "未知网址" : failedURL
        if let error = error {
            let hint = isSSL ? "\n提示：自建内网服务可点「重新加载」并在弹窗中按指纹信任证书。" : ""
            detailLabel.text = "\(error.localizedDescription)\n(\(error.domain) \(error.code))\(hint)"
        } else {
            detailLabel.text = "网络连接中断或目标站点无响应。"
        }
    }

    @objc private func retryTapped() { onRetry?() }
    @objc private func externalTapped() { onOpenExternal?() }
    @objc private func startTapped() { onGoStartPage?() }
}
