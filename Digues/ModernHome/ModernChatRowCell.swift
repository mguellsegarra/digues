import Chatmail
import SwiftUI
import UIKit

private final class GradientAvatarView: UIView {
    let gradientLayer = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.cornerCurve = .circular
        layer.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
        gradientLayer.frame = bounds
    }
}

/// Pure UIKit chat list cell for New Design Home: divider-free rows with 60pt avatars, Inter typography,
/// inline media thumbnails, delivery checkmarks, status indicators, folder dots, and combined VoiceOver label.
final class ModernChatRowCell: UICollectionViewListCell {
    struct Model: Equatable {
        let id: String
        let chatId: Int?
        let title: String
        let preview: String
        let isActionPreview: Bool
        let timestamp: String
        let deliveryStatus: MessageDeliveryStatus?
        let unreadCount: Int
        let isMuted: Bool
        let isSilent: Bool
        let isPinned: Bool
        let isDraft: Bool
        let isArchivedRow: Bool
        let isSelfTalk: Bool
        let isDeviceTalk: Bool
        let isContactRequest: Bool
        let avatarPath: String?
        let avatarColor: String?
        let avatarSeedId: Int
        let mediaPreview: ChatListMediaPreview?
        let folderTagColors: [UIColor]
    }

    private let avatarContainer = GradientAvatarView()
    private let avatarImageView = UIImageView()
    private let avatarInitials = UILabel()
    private let titleLabel = UILabel()
    private let folderDotsStack = UIStackView()
    private let verifiedIcon = UIImageView()
    private let requestBadge = UILabel()
    private let muteIcon = UIImageView()
    private let statusIcon = UIImageView()
    private let pinIcon = UIImageView()
    private let timeLabel = UILabel()
    private let mediaThumbView = UIImageView()
    private let mediaPlayIcon = UIImageView()
    private let previewLabel = UILabel()
    private let unreadBadge = UILabel()
    private let unreadContainer = UIView()
    private let previewRow = UIStackView()
    private let textStack = UIStackView()

    private var loadedAvatarPath: String?
    private var loadedMediaPath: String?
    private var mediaTask: Task<Void, Never>?
    private var lastModel: Model?
    private var currentTheme = DiguesTheme.classic

    private static let horizontalInset: CGFloat = 16
    private static let avatarToTextGap: CGFloat = 14
    private static let sentCheckmarkImage: UIImage = renderStatusIcon(style: .sent)
    private static let deliveredCheckmarkImage: UIImage = renderStatusIcon(style: .delivered)
    private static let readCheckmarkImage: UIImage = renderStatusIcon(style: .read)

    private enum StatusIconStyle {
        case sent
        case delivered
        case read
    }

    private static func renderStatusIcon(style: StatusIconStyle) -> UIImage {
        let size = CGSize(width: 18, height: 12)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let cy: CGFloat = 6
            let leftCenter = CGPoint(x: 6, y: cy)
            let rightCenter = CGPoint(x: 12, y: cy)

            func strokeCircle(center: CGPoint, radius: CGFloat, lineWidth: CGFloat) {
                cg.setStrokeColor(UIColor.black.cgColor)
                cg.setLineWidth(lineWidth)
                cg.strokeEllipse(
                    in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }

            func fillCircle(center: CGPoint, radius: CGFloat) {
                cg.fillEllipse(
                    in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }

            func drawCheckmark(center: CGPoint, radius: CGFloat, lineWidth: CGFloat) {
                cg.setLineWidth(lineWidth)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.beginPath()
                cg.move(to: CGPoint(x: center.x - radius * 0.44, y: center.y + radius * 0.05))
                cg.addLine(to: CGPoint(x: center.x - radius * 0.12, y: center.y + radius * 0.36))
                cg.addLine(to: CGPoint(x: center.x + radius * 0.46, y: center.y - radius * 0.30))
                cg.strokePath()
            }

            switch style {
            case .sent:
                let strokeWidth: CGFloat = 1.25
                let radius: CGFloat = 6 - strokeWidth / 2 - 0.2
                strokeCircle(center: rightCenter, radius: radius, lineWidth: strokeWidth)
                cg.setStrokeColor(UIColor.black.cgColor)
                drawCheckmark(center: rightCenter, radius: 5.0, lineWidth: strokeWidth)

            case .delivered:
                let strokeWidth: CGFloat = 1.25
                let radius: CGFloat = 6 - strokeWidth / 2 - 0.2
                let outerRadius = radius + strokeWidth / 2
                strokeCircle(center: leftCenter, radius: radius, lineWidth: strokeWidth)
                cg.setStrokeColor(UIColor.black.cgColor)
                drawCheckmark(center: leftCenter, radius: 5.0, lineWidth: strokeWidth)

                cg.setBlendMode(.clear)
                fillCircle(center: rightCenter, radius: outerRadius + 0.75)

                cg.setBlendMode(.normal)
                strokeCircle(center: rightCenter, radius: radius, lineWidth: strokeWidth)
                cg.setStrokeColor(UIColor.black.cgColor)
                drawCheckmark(center: rightCenter, radius: 5.0, lineWidth: strokeWidth)

            case .read:
                let radius: CGFloat = 5.7
                let checkWidth: CGFloat = 1.35
                cg.setFillColor(UIColor.black.cgColor)
                fillCircle(center: leftCenter, radius: radius)

                cg.setBlendMode(.clear)
                drawCheckmark(center: leftCenter, radius: 5.6, lineWidth: checkWidth)
                fillCircle(center: rightCenter, radius: radius + 0.8)

                cg.setBlendMode(.normal)
                cg.setFillColor(UIColor.black.cgColor)
                fillCircle(center: rightCenter, radius: radius)

                cg.setBlendMode(.clear)
                drawCheckmark(center: rightCenter, radius: 5.6, lineWidth: checkWidth)
            }
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
            (self: Self, _) in
            self.applyTheme(self.currentTheme)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        mediaTask?.cancel()
        mediaTask = nil
    }

    private func setupViews() {
        backgroundConfiguration = .clear()
        isAccessibilityElement = true
        accessibilityTraits = .button

        avatarContainer.translatesAutoresizingMaskIntoConstraints = false

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true

        avatarInitials.translatesAutoresizingMaskIntoConstraints = false
        avatarInitials.textAlignment = .center
        avatarInitials.textColor = .white

        avatarContainer.addSubview(avatarInitials)
        avatarContainer.addSubview(avatarImageView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        folderDotsStack.translatesAutoresizingMaskIntoConstraints = false
        folderDotsStack.axis = .horizontal
        folderDotsStack.alignment = .center
        folderDotsStack.spacing = 4
        folderDotsStack.setContentHuggingPriority(.required, for: .horizontal)
        folderDotsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        verifiedIcon.translatesAutoresizingMaskIntoConstraints = false
        verifiedIcon.contentMode = .scaleAspectFit
        verifiedIcon.image = UIImage(
            systemName: "checkmark.seal.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        verifiedIcon.setContentHuggingPriority(.required, for: .horizontal)
        verifiedIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        requestBadge.translatesAutoresizingMaskIntoConstraints = false
        requestBadge.text = String(localized: "Request")
        requestBadge.textAlignment = .center
        requestBadge.layer.cornerRadius = 8
        requestBadge.clipsToBounds = true
        requestBadge.setContentHuggingPriority(.required, for: .horizontal)
        requestBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        muteIcon.translatesAutoresizingMaskIntoConstraints = false
        muteIcon.contentMode = .scaleAspectFit
        muteIcon.setContentHuggingPriority(.required, for: .horizontal)
        muteIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        statusIcon.contentMode = .scaleAspectFit
        statusIcon.setContentHuggingPriority(.required, for: .horizontal)
        statusIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        pinIcon.translatesAutoresizingMaskIntoConstraints = false
        pinIcon.contentMode = .scaleAspectFit
        pinIcon.image = UIImage(
            systemName: "pin.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        pinIcon.setContentHuggingPriority(.required, for: .horizontal)
        pinIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.numberOfLines = 1
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        mediaThumbView.translatesAutoresizingMaskIntoConstraints = false
        mediaThumbView.contentMode = .scaleAspectFill
        mediaThumbView.layer.cornerRadius = 3
        mediaThumbView.clipsToBounds = true
        mediaThumbView.setContentHuggingPriority(.required, for: .horizontal)
        mediaThumbView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mediaThumbView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        mediaPlayIcon.translatesAutoresizingMaskIntoConstraints = false
        mediaPlayIcon.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold))
        mediaPlayIcon.tintColor = .white
        mediaThumbView.addSubview(mediaPlayIcon)

        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.numberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        unreadContainer.translatesAutoresizingMaskIntoConstraints = false
        unreadContainer.layer.cornerRadius = 10
        unreadContainer.clipsToBounds = true
        unreadContainer.setContentHuggingPriority(.required, for: .horizontal)
        unreadContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        unreadBadge.translatesAutoresizingMaskIntoConstraints = false
        unreadBadge.textAlignment = .center
        unreadBadge.setContentHuggingPriority(.required, for: .horizontal)
        unreadBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        unreadContainer.addSubview(unreadBadge)

        let topRow = UIStackView(arrangedSubviews: [
            titleLabel, folderDotsStack, verifiedIcon, requestBadge, muteIcon, UIView(), statusIcon, pinIcon, timeLabel,
        ])
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 5

        previewRow.addArrangedSubview(mediaThumbView)
        previewRow.addArrangedSubview(previewLabel)
        previewRow.translatesAutoresizingMaskIntoConstraints = false
        previewRow.axis = .horizontal
        previewRow.alignment = .center
        previewRow.spacing = 6
        previewRow.setContentHuggingPriority(.defaultLow, for: .horizontal)
        previewRow.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let bottomRow = UIStackView(arrangedSubviews: [previewRow, unreadContainer])
        bottomRow.translatesAutoresizingMaskIntoConstraints = false
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomRow.spacing = 10

        textStack.addArrangedSubview(topRow)
        textStack.addArrangedSubview(bottomRow)
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 6

        contentView.addSubview(avatarContainer)
        contentView.addSubview(textStack)

        let mediaThumbWidth = mediaThumbView.widthAnchor.constraint(equalToConstant: 18)
        mediaThumbWidth.priority = UILayoutPriority(999)
        let mediaThumbHeight = mediaThumbView.heightAnchor.constraint(equalToConstant: 18)
        mediaThumbHeight.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            avatarContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            avatarContainer.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 11),
            avatarContainer.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -11),
            avatarContainer.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatarContainer.widthAnchor.constraint(equalToConstant: 60),
            avatarContainer.heightAnchor.constraint(equalToConstant: 60),

            avatarImageView.topAnchor.constraint(equalTo: avatarContainer.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarContainer.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarContainer.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarContainer.trailingAnchor),

            avatarInitials.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarInitials.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),

            mediaThumbWidth,
            mediaThumbHeight,
            mediaPlayIcon.centerXAnchor.constraint(equalTo: mediaThumbView.centerXAnchor),
            mediaPlayIcon.centerYAnchor.constraint(equalTo: mediaThumbView.centerYAnchor),

            requestBadge.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
            requestBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),

            textStack.leadingAnchor.constraint(equalTo: avatarContainer.trailingAnchor, constant: Self.avatarToTextGap),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            textStack.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 11),
            textStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -11),

            unreadContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
            unreadContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            unreadBadge.leadingAnchor.constraint(equalTo: unreadContainer.leadingAnchor, constant: 6),
            unreadBadge.trailingAnchor.constraint(equalTo: unreadContainer.trailingAnchor, constant: -6),
            unreadBadge.centerYAnchor.constraint(equalTo: unreadContainer.centerYAnchor),
        ])

        applyFonts(italicPreview: false)
    }

    func applyTheme(_ theme: DiguesTheme) {
        currentTheme = theme
        applyFonts(italicPreview: lastModel?.isActionPreview == true)
        if let model = lastModel {
            applyPreviewText(model, theme: theme)
            configureFolderDots(model.folderTagColors)
            configureAvatarGradient(model, theme: theme)
            applyColors(model, theme: theme)
        }
    }

    func configure(_ model: Model, theme: DiguesTheme) {
        lastModel = model
        currentTheme = theme
        applyFonts(italicPreview: model.isActionPreview)

        titleLabel.text = model.title
        timeLabel.text = model.timestamp
        timeLabel.isHidden = model.timestamp.isEmpty
        verifiedIcon.isHidden = !model.isDeviceTalk
        requestBadge.isHidden = !model.isContactRequest
        pinIcon.isHidden = !model.isPinned

        if model.isMuted, !model.isArchivedRow {
            muteIcon.isHidden = false
            muteIcon.image = UIImage(
                systemName: "bell.slash.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        } else if model.isSilent, !model.isArchivedRow {
            muteIcon.isHidden = false
            muteIcon.image = UIImage(
                systemName: "speaker.slash.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        } else {
            muteIcon.isHidden = true
        }

        if let status = model.deliveryStatus {
            statusIcon.isHidden = false
            switch status {
            case .sending:
                statusIcon.image = UIImage(
                    systemName: "clock",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
            case .sent:
                statusIcon.image = Self.sentCheckmarkImage
            case .delivered:
                statusIcon.image = Self.deliveredCheckmarkImage
            case .read:
                statusIcon.image = Self.readCheckmarkImage
            case .failed:
                statusIcon.image = UIImage(
                    systemName: "exclamationmark.circle.fill",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
            }
        } else {
            statusIcon.isHidden = true
            statusIcon.image = nil
        }

        applyPreviewText(model, theme: theme)

        unreadContainer.isHidden = model.unreadCount <= 0
        if model.unreadCount > 0 {
            unreadBadge.text = model.unreadCount > 999 ? "999+" : "\(model.unreadCount)"
        }

        configureFolderDots(model.folderTagColors)
        configureMediaThumb(model.isDraft ? nil : model.mediaPreview, theme: theme)
        configureAvatar(model, theme: theme)
        applyColors(model, theme: theme)
        accessibilityLabel = Self.makeAccessibilityLabel(for: model)
    }

    private func applyPreviewText(_ model: Model, theme: DiguesTheme) {
        let secondary = UIColor(theme.chatList.previewText)
        if model.isDraft {
            let prefix = NSMutableAttributedString(
                string: String(localized: "Draft") + ": ",
                attributes: [.foregroundColor: UIColor(theme.chatList.draftText)])
            prefix.append(
                NSAttributedString(
                    string: model.preview,
                    attributes: [.foregroundColor: secondary]))
            previewLabel.attributedText = prefix
        } else {
            previewLabel.attributedText = nil
            previewLabel.text = model.preview
            previewLabel.textColor = secondary
        }
    }

    private func configureFolderDots(_ colors: [UIColor]) {
        for view in folderDotsStack.arrangedSubviews {
            folderDotsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let visible = colors.prefix(3)
        folderDotsStack.isHidden = visible.isEmpty
        for color in visible {
            let dot = UIView()
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.backgroundColor = color
            dot.layer.cornerRadius = 3.5
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            folderDotsStack.addArrangedSubview(dot)
        }
    }

    private func configureMediaThumb(_ media: ChatListMediaPreview?, theme: DiguesTheme) {
        mediaTask?.cancel()
        mediaTask = nil
        guard let media else {
            loadedMediaPath = nil
            mediaThumbView.image = nil
            mediaThumbView.isHidden = true
            mediaPlayIcon.isHidden = true
            return
        }
        mediaThumbView.isHidden = false
        mediaPlayIcon.isHidden = !media.showsPlayIcon
        if let warm = ChatListThumbnailCache.cached(media.file) {
            loadedMediaPath = media.file
            mediaThumbView.image = UIImage(cgImage: warm.image)
            mediaThumbView.backgroundColor = .clear
            return
        }
        if loadedMediaPath != media.file {
            loadedMediaPath = media.file
            mediaThumbView.image = nil
            mediaThumbView.backgroundColor = UIColor(theme.chatList.previewText).withAlphaComponent(0.12)
        }
        let targetFile = media.file
        let isVideo = media.isVideo
        mediaTask = Task { [weak self] in
            let entry = await ChatListThumbnailCache.load(targetFile, isVideo: isVideo)
            guard !Task.isCancelled, let self, self.loadedMediaPath == targetFile else { return }
            if let entry {
                self.mediaThumbView.image = UIImage(cgImage: entry.image)
                self.mediaThumbView.backgroundColor = .clear
            }
        }
    }

    private func configureAvatarGradient(_ model: Model, theme: DiguesTheme) {
        if model.isArchivedRow || model.isSelfTalk || model.isDeviceTalk {
            let fill = UIColor(theme.accentFill).resolvedColor(with: traitCollection)
            let top = Self.lightened(fill, by: 0.14)
            avatarContainer.gradientLayer.colors = [top.cgColor, fill.cgColor]
        } else {
            let pair = DiguesAvatarPalette.gradient(for: model.avatarSeedId, coreColor: model.avatarColor)
            avatarContainer.gradientLayer.colors = [UIColor(pair.top).cgColor, UIColor(pair.bottom).cgColor]
        }
        avatarContainer.gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        avatarContainer.gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
    }

    private func configureAvatar(_ model: Model, theme: DiguesTheme) {
        configureAvatarGradient(model, theme: theme)

        if model.isArchivedRow {
            loadedAvatarPath = nil
            avatarImageView.image = UIImage(
                systemName: "archivebox.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium))
            avatarImageView.contentMode = .center
            avatarImageView.tintColor = .white
            avatarImageView.isHidden = false
            avatarInitials.isHidden = true
            return
        }

        if model.isSelfTalk {
            loadedAvatarPath = nil
            avatarImageView.image = UIImage(
                systemName: "bookmark.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium))
            avatarImageView.contentMode = .center
            avatarImageView.tintColor = .white
            avatarImageView.isHidden = false
            avatarInitials.isHidden = true
            return
        }

        if model.isDeviceTalk {
            loadedAvatarPath = nil
            avatarImageView.image = UIImage(
                systemName: "iphone",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 23, weight: .medium))
            avatarImageView.contentMode = .center
            avatarImageView.tintColor = .white
            avatarImageView.isHidden = false
            avatarInitials.isHidden = true
            return
        }

        avatarImageView.contentMode = .scaleAspectFill
        if let path = model.avatarPath, !path.isEmpty {
            if loadedAvatarPath != path {
                loadedAvatarPath = path
                avatarImageView.image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 180)
            }
            let hasImage = avatarImageView.image != nil
            avatarImageView.isHidden = !hasImage
            avatarInitials.isHidden = hasImage
        } else {
            loadedAvatarPath = nil
            avatarImageView.image = nil
            avatarImageView.isHidden = true
            avatarInitials.isHidden = false
        }
        avatarInitials.text = DiguesAvatarPalette.initials(for: model.title)
    }

    private static func lightened(_ color: UIColor, by amount: CGFloat) -> UIColor {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return color }
        return UIColor(
            red: min(1, r + (1 - r) * amount),
            green: min(1, g + (1 - g) * amount),
            blue: min(1, b + (1 - b) * amount),
            alpha: a)
    }

    private func applyFonts(italicPreview: Bool) {
        let titleSize = DiguesTypography.scaled(17, compatibleWith: traitCollection)
        let previewSize = DiguesTypography.scaled(15, compatibleWith: traitCollection)
        let timeSize = DiguesTypography.scaled(13.5, compatibleWith: traitCollection)
        titleLabel.font = DiguesInterFont.uiFont(size: titleSize, weight: .medium)
        previewLabel.font = DiguesInterFont.uiFont(size: previewSize, weight: .regular, italic: italicPreview)
        timeLabel.font = DiguesInterFont.uiFont(size: timeSize, weight: .regular)
        unreadBadge.font = DiguesInterFont.uiFont(size: 12, weight: .semibold, monospacedDigit: true)
        requestBadge.font = DiguesInterFont.uiFont(size: 11, weight: .semibold)
        avatarInitials.font = DiguesInterFont.uiFont(size: 21, weight: .semibold)
    }

    private func applyColors(_ model: Model, theme: DiguesTheme) {
        let accent = UIColor(theme.accent)
        let accentFill = UIColor(theme.accentFill)
        let muted = UIColor(theme.chatList.mutedIcon)

        titleLabel.textColor = UIColor(theme.chatList.titleText)
        timeLabel.textColor = UIColor(theme.chatList.timestampText)
        muteIcon.tintColor = muted
        pinIcon.tintColor = UIColor(theme.chatList.pinnedIcon)
        verifiedIcon.tintColor = accent
        requestBadge.textColor = accent
        requestBadge.backgroundColor = accent.resolvedColor(with: traitCollection).withAlphaComponent(0.14)
        if let status = model.deliveryStatus {
            statusIcon.tintColor = status.modernTintColor(theme: theme)
        }
        if model.isMuted {
            unreadContainer.backgroundColor = UIColor(theme.chatList.unreadBadgeMutedBackground)
            unreadBadge.textColor = UIColor(theme.chatList.previewText)
        } else {
            unreadContainer.backgroundColor = accentFill
            unreadBadge.textColor = .white
        }
    }

    static func makeAccessibilityLabel(for model: Model) -> String {
        var parts: [String] = [model.title]
        if model.isContactRequest {
            parts.append(String(localized: "Request"))
        }
        if model.isMuted, !model.isArchivedRow {
            parts.append(String(localized: "Muted"))
        } else if model.isSilent, !model.isArchivedRow {
            parts.append(String(localized: "Silent"))
        }
        if model.isPinned {
            parts.append(String(localized: "Pinned"))
        }
        if model.isDraft {
            parts.append(String(localized: "Draft") + ": " + model.preview)
        } else if !model.preview.isEmpty {
            parts.append(model.preview)
        }
        if let status = model.deliveryStatus {
            parts.append(status.modernAccessibilityLabel)
        }
        if !model.timestamp.isEmpty {
            parts.append(model.timestamp)
        }
        if model.unreadCount > 0 {
            parts.append(String(localized: "\(model.unreadCount) unread messages"))
        }
        return parts.joined(separator: ", ")
    }

    static func makeModel(
        for row: ChatListStore.Row,
        accountId: Int?,
        selfName: String?,
        folderTagColors: [UIColor] = [],
        mediaPreview: ChatListMediaPreview?
    ) -> Model {
        switch row {
        case .archive(let unread, let names):
            let preview = names.isEmpty ? String(localized: "Archived chats") : names.joined(separator: ", ")
            return Model(
                id: row.id,
                chatId: nil,
                title: String(localized: "Archived Chats"),
                preview: preview,
                isActionPreview: false,
                timestamp: "",
                deliveryStatus: nil,
                unreadCount: unread,
                isMuted: true,
                isSilent: false,
                isPinned: false,
                isDraft: false,
                isArchivedRow: true,
                isSelfTalk: false,
                isDeviceTalk: false,
                isContactRequest: false,
                avatarPath: nil,
                avatarColor: nil,
                avatarSeedId: 0,
                mediaPreview: nil,
                folderTagColors: []
            )
        case .chat(let item):
            let isDraft = item.summaryStatus == 19
            let isOutgoing = (20...28).contains(item.summaryStatus)
            let cleans = !isOutgoing && UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
            let cleanedText = MessageMarkup.summaryPreview(
                PastedLinkCleaner.cleanedShown(item.summaryText2, enabled: cleans) ?? item.summaryText2)
            let senderName =
                isOutgoing ? (selfName ?? item.summaryText1) : (item.summaryText1.isEmpty ? item.name : item.summaryText1)
            let action = isDraft ? nil : MessageMarkup.actionPreview(item.summaryText2, by: senderName)
            let preview: String
            if let action {
                preview = action
            } else if isDraft {
                preview = item.summaryText2
            } else if !item.summaryText1.isEmpty, item.chatType == "Group", item.summaryText1 != selfName {
                preview = "\(item.summaryText1): \(cleanedText)"
            } else {
                preview = cleanedText
            }
            let rawStatus = MessageDeliveryStatus(coreState: item.summaryStatus)
            let status = (rawStatus != nil && (!item.isSelfTalk || rawStatus == .sending)) ? rawStatus : nil
            let isSilent: Bool =
                if let accountId, !item.isMuted, !item.isSelfTalk, !item.isDeviceTalk {
                    NotificationPreferences.isSilent(accountId: accountId, chatId: item.id)
                } else {
                    false
                }
            let timestamp = item.lastUpdatedDate.map { ChatListDate.format($0) } ?? ""
            return Model(
                id: row.id,
                chatId: item.id,
                title: item.displayName,
                preview: preview,
                isActionPreview: action != nil,
                timestamp: timestamp,
                deliveryStatus: status,
                unreadCount: item.freshMessageCounter,
                isMuted: item.isMuted,
                isSilent: isSilent,
                isPinned: item.isPinned,
                isDraft: isDraft,
                isArchivedRow: false,
                isSelfTalk: item.isSelfTalk,
                isDeviceTalk: item.isDeviceTalk,
                isContactRequest: item.isContactRequest,
                avatarPath: item.avatarPath,
                avatarColor: item.avatarContactColor,
                avatarSeedId: item.id,
                mediaPreview: mediaPreview,
                folderTagColors: folderTagColors
            )
        }
    }
}

extension MessageDeliveryStatus {
    fileprivate var modernAccessibilityLabel: String {
        switch self {
        case .sending: String(localized: "Sending")
        case .sent, .delivered: String(localized: "Sent")
        case .read: String(localized: "delivery.read", defaultValue: "Read", comment: "Message status: it was read")
        case .failed: String(localized: "Not Sent")
        }
    }

    @MainActor
    fileprivate func modernTintColor(theme: DiguesTheme) -> UIColor {
        switch self {
        case .sending, .sent, .delivered: UIColor(theme.chatList.timestampText)
        case .read: UIColor(theme.accent)
        case .failed: .systemRed
        }
    }
}
