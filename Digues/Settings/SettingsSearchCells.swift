// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI
import UIKit

/// Search result cell: 60pt icon column (30x30 squircle shown only on the first row of each category),
/// 17pt title, 13pt breadcrumb trail (`A → B`), grouped block card background,
/// and hairline separators inset to the text column between rows.
final class SettingsSearchResultCell: UITableViewCell {
    static let reuseId = "SettingsSearchResultCell"
    static let contentInset: CGFloat = 60

    private let iconImageView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .center
        view.isAccessibilityElement = false
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let topHairline = UIView()
    private let bottomHairline = UIView()
    private let highlightOverlay = UIView()

    private var showsTopHairline = false
    private var bottomHairlineInsetToText = false
    private var hasSubtitle = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        highlightOverlay.alpha = 0
        highlightOverlay.isUserInteractionEnabled = false

        contentView.addSubview(highlightOverlay)
        contentView.addSubview(topHairline)
        contentView.addSubview(bottomHairline)
        contentView.addSubview(iconImageView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(style:reuseIdentifier:)") }

    func configure(
        item: SettingsSearchItem,
        showIcon: Bool,
        isFirst: Bool,
        isLast: Bool,
        theme: DiguesTheme
    ) {
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let subtitle = item.formattedBreadcrumbs(isRTL: isRTL)
        hasSubtitle = !subtitle.isEmpty
        showsTopHairline = isFirst
        bottomHairlineInsetToText = !isLast

        let titleFont = ModernFont.activeFont(size: 17, weight: .regular, traits: traitCollection)
        let subtitleFont = ModernFont.activeFont(size: 13, weight: .regular, traits: traitCollection)

        titleLabel.font = titleFont
        titleLabel.text = item.title
        titleLabel.textColor = UIColor(theme.list.primaryText)
        titleLabel.textAlignment = isRTL ? .right : .left

        subtitleLabel.font = subtitleFont
        subtitleLabel.text = subtitle
        subtitleLabel.textColor = UIColor(theme.list.primaryText).withAlphaComponent(0.72)
        subtitleLabel.textAlignment = isRTL ? .right : .left
        subtitleLabel.isHidden = subtitle.isEmpty

        if showIcon {
            iconImageView.image = SettingsSearchIconCache.image(for: item.icon, scale: traitCollection.displayScale)
            iconImageView.isHidden = false
        } else {
            iconImageView.image = nil
            iconImageView.isHidden = true
        }

        backgroundColor = UIColor(theme.list.blockCardBackground)
        contentView.backgroundColor = UIColor(theme.list.blockCardBackground)
        highlightOverlay.backgroundColor = UIColor(theme.list.highlightedBackground)
        let separatorColor = UIColor(theme.list.separator)
        topHairline.backgroundColor = separatorColor
        bottomHairline.backgroundColor = separatorColor
        topHairline.isHidden = !showsTopHairline

        accessibilityLabel = subtitle.isEmpty ? item.title : "\(item.title), \(subtitle)"
        setNeedsLayout()
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let targetAlpha: CGFloat = highlighted ? 1 : 0
        if animated {
            UIView.animate(withDuration: highlighted ? 0.08 : 0.35) {
                self.highlightOverlay.alpha = targetAlpha
            }
        } else {
            highlightOverlay.alpha = targetAlpha
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let safe = safeAreaInsets
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let pixel = 1 / max(1, traitCollection.displayScale)

        highlightOverlay.frame = bounds
        topHairline.frame = CGRect(x: 0, y: 0, width: bounds.width, height: pixel)

        let leadingInset = (isRTL ? safe.right : safe.left) + Self.contentInset
        let trailingInset = (isRTL ? safe.left : safe.right) + 16
        let textWidth = max(0, bounds.width - leadingInset - trailingInset)

        let titleSize = titleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let subtitleSize =
            hasSubtitle
            ? subtitleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
            : .zero

        let iconSize = DiguesMetrics.List.settingsIconSize
        let iconX =
            isRTL
            ? bounds.width - safe.right - floor((Self.contentInset + iconSize) / 2)
            : safe.left + floor((Self.contentInset - iconSize) / 2)
        iconImageView.frame = CGRect(
            x: iconX,
            y: floor((bounds.height - iconSize) / 2),
            width: iconSize,
            height: iconSize
        )

        let textX = isRTL ? trailingInset : leadingInset
        if hasSubtitle {
            let totalTextHeight = titleSize.height + 1 + subtitleSize.height
            let titleY = floor((bounds.height - totalTextHeight) / 2)
            titleLabel.frame = CGRect(x: textX, y: titleY, width: textWidth, height: titleSize.height)
            subtitleLabel.frame = CGRect(
                x: textX, y: titleY + titleSize.height + 1, width: textWidth, height: subtitleSize.height)
        } else {
            let titleY = floor((bounds.height - titleSize.height) / 2)
            titleLabel.frame = CGRect(x: textX, y: titleY, width: textWidth, height: titleSize.height)
        }

        if bottomHairlineInsetToText {
            let insetX = isRTL ? 0 : leadingInset
            bottomHairline.frame = CGRect(
                x: insetX,
                y: bounds.height - pixel,
                width: max(0, bounds.width - leadingInset),
                height: pixel
            )
        } else {
            bottomHairline.frame = CGRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel)
        }
    }
}

/// Recent Settings search cell: 16pt leading inset, 17pt title, optional 13pt breadcrumb trail, plain background.
final class SettingsSearchRecentCell: UITableViewCell {
    static let reuseId = "SettingsSearchRecentCell"
    static let horizontalInset: CGFloat = 16

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let separatorView = UIView()
    private let highlightOverlay = UIView()
    private var hasSubtitle = false
    private var isLastRow = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        highlightOverlay.alpha = 0
        highlightOverlay.isUserInteractionEnabled = false

        contentView.addSubview(highlightOverlay)
        contentView.addSubview(separatorView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(style:reuseIdentifier:)") }

    func configure(item: SettingsSearchItem, isLast: Bool, theme: DiguesTheme) {
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let subtitle = item.formattedBreadcrumbs(isRTL: isRTL)
        hasSubtitle = !subtitle.isEmpty
        isLastRow = isLast

        titleLabel.font = ModernFont.activeFont(size: 17, weight: .regular, traits: traitCollection)
        titleLabel.text = item.title
        titleLabel.textColor = UIColor(theme.list.primaryText)
        titleLabel.textAlignment = isRTL ? .right : .left

        subtitleLabel.font = ModernFont.activeFont(size: 13, weight: .regular, traits: traitCollection)
        subtitleLabel.text = subtitle
        subtitleLabel.textColor = UIColor(theme.list.primaryText).withAlphaComponent(0.72)
        subtitleLabel.textAlignment = isRTL ? .right : .left
        subtitleLabel.isHidden = subtitle.isEmpty

        backgroundColor = UIColor(theme.list.plainBackground)
        contentView.backgroundColor = UIColor(theme.list.plainBackground)
        highlightOverlay.backgroundColor = UIColor(theme.list.highlightedBackground)
        separatorView.backgroundColor = UIColor(theme.list.separator)
        separatorView.isHidden = isLastRow

        accessibilityLabel = subtitle.isEmpty ? item.title : "\(item.title), \(subtitle)"
        setNeedsLayout()
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let targetAlpha: CGFloat = highlighted ? 1 : 0
        if animated {
            UIView.animate(withDuration: highlighted ? 0.08 : 0.35) {
                self.highlightOverlay.alpha = targetAlpha
            }
        } else {
            highlightOverlay.alpha = targetAlpha
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let safe = safeAreaInsets
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let pixel = 1 / max(1, traitCollection.displayScale)

        highlightOverlay.frame = bounds

        let left = safe.left + Self.horizontalInset
        let right = safe.right + Self.horizontalInset
        let leadingInset = isRTL ? right : left
        let textWidth = max(0, bounds.width - left - right)

        let titleSize = titleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let subtitleSize =
            hasSubtitle
            ? subtitleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
            : .zero

        if hasSubtitle {
            let totalTextHeight = titleSize.height + 1 + subtitleSize.height
            let titleY = floor((bounds.height - totalTextHeight) / 2)
            titleLabel.frame = CGRect(x: left, y: titleY, width: textWidth, height: titleSize.height)
            subtitleLabel.frame = CGRect(
                x: left, y: titleY + titleSize.height + 1, width: textWidth, height: subtitleSize.height)
        } else {
            let titleY = floor((bounds.height - titleSize.height) / 2)
            titleLabel.frame = CGRect(x: left, y: titleY, width: textWidth, height: titleSize.height)
        }

        let sepX = isRTL ? 0 : leadingInset
        separatorView.frame = CGRect(
            x: sepX,
            y: bounds.height - pixel,
            width: max(0, bounds.width - leadingInset),
            height: pixel
        )
    }
}

/// Section header for recent Settings searches (`RECENT` on the leading side, `Clear` on the trailing side).
final class SettingsSearchRecentHeaderView: UITableViewHeaderFooterView {
    static let reuseId = "SettingsSearchRecentHeaderView"

    private static var isMonospaced: Bool {
        ModernPalette.activeFontFamily == .monospaced
    }

    static func height(compatibleWith traits: UITraitCollection) -> CGFloat {
        let font = ModernFont.activeFont(size: 13, weight: isMonospaced ? .bold : .regular, traits: traits)
        return max(28, ceil(font.lineHeight) + 12)
    }

    var onClear: (() -> Void)?

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 1
        label.accessibilityTraits = .header
        return label
    }()

    private let clearButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle(String(localized: "Clear"), for: .normal)
        return button
    }()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        contentView.addSubview(titleLabel)
        contentView.addSubview(clearButton)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(reuseIdentifier:)") }

    func configure(theme: DiguesTheme, onClear: @escaping () -> Void) {
        self.onClear = onClear
        let isMono = Self.isMonospaced
        let headerFont = ModernFont.activeFont(size: 13, weight: isMono ? .bold : .regular, traits: traitCollection)
        let clearFont = ModernFont.activeFont(size: 13, weight: .regular, traits: traitCollection)
        let color = UIColor(theme.list.sectionHeaderText)

        let title = String(localized: "Recent").localizedUppercase
        if isMono {
            titleLabel.attributedText = NSAttributedString(
                string: title,
                attributes: [.font: headerFont, .foregroundColor: color, .kern: 0.6]
            )
        } else {
            titleLabel.attributedText = nil
            titleLabel.font = headerFont
            titleLabel.text = title
            titleLabel.textColor = color
        }

        clearButton.titleLabel?.font = clearFont
        clearButton.setTitleColor(color, for: .normal)

        var backgroundConfig = UIBackgroundConfiguration.clear()
        backgroundConfig.backgroundColor = UIColor(theme.list.plainBackground)
        backgroundConfiguration = backgroundConfig
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let safe = safeAreaInsets
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inset: CGFloat = 16

        let buttonSize = clearButton.sizeThatFits(bounds.size)
        let buttonTouchWidth = max(buttonSize.width + 16, 44)
        let maxTitleWidth = max(0, bounds.width - safe.left - safe.right - inset * 2 - buttonTouchWidth - 8)
        let titleSize = titleLabel.sizeThatFits(CGSize(width: maxTitleWidth, height: bounds.height))
        let clampedTitleWidth = min(titleSize.width, maxTitleWidth)

        if isRTL {
            titleLabel.frame = CGRect(
                x: bounds.width - safe.right - inset - clampedTitleWidth,
                y: floor((bounds.height - titleSize.height) / 2),
                width: clampedTitleWidth,
                height: titleSize.height
            )
            clearButton.frame = CGRect(
                x: safe.left + inset - 8,
                y: 0,
                width: buttonTouchWidth,
                height: bounds.height
            )
        } else {
            titleLabel.frame = CGRect(
                x: safe.left + inset,
                y: floor((bounds.height - titleSize.height) / 2),
                width: clampedTitleWidth,
                height: titleSize.height
            )
            clearButton.frame = CGRect(
                x: bounds.width - safe.right - inset - buttonTouchWidth + 8,
                y: 0,
                width: buttonTouchWidth,
                height: bounds.height
            )
        }
    }

    @objc private func clearTapped() {
        onClear?()
    }
}
