// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI
import UIKit

/// UIKit Liquid Glass search bar for Settings Search: 44pt interactive glass capsule with magnifying glass,
/// text field, clear button, and a 44x44pt circular glass close button (`X`) on the trailing side.
final class SettingsSearchBarView: UIView, UITextFieldDelegate {
    static let fieldHeight: CGFloat = 44
    static let sideInset: CGFloat = 16
    static let buttonSpacing: CGFloat = 8
    static let barVerticalPadding: CGFloat = 6

    var onTextChanged: ((String) -> Void)?
    var onCancel: (() -> Void)?

    private let glassContainer: UIVisualEffectView = {
        let effect = UIGlassContainerEffect()
        effect.spacing = SettingsSearchBarView.buttonSpacing
        return UIVisualEffectView(effect: effect)
    }()

    private let pillGlassView: UIVisualEffectView = {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        let view = UIVisualEffectView(effect: effect)
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = SettingsSearchBarView.fieldHeight / 2
        view.clipsToBounds = true
        return view
    }()

    private let closeGlassView: UIVisualEffectView = {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        let view = UIVisualEffectView(effect: effect)
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = SettingsSearchBarView.fieldHeight / 2
        view.clipsToBounds = true
        return view
    }()

    private let magnifierImageView: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        let view = UIImageView(image: UIImage(systemName: "magnifyingglass", withConfiguration: config))
        view.contentMode = .center
        view.isAccessibilityElement = false
        return view
    }()

    let textField: UITextField = {
        let field = UITextField()
        field.font = .systemFont(ofSize: 17, weight: .regular)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .search
        field.enablesReturnKeyAutomatically = false
        field.clearButtonMode = .never
        field.accessibilityLabel = String(localized: "Search")
        return field
    }()

    private let clearButton: UIButton = {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        button.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: config), for: .normal)
        button.accessibilityLabel = String(localized: "Clear Search")
        button.isHidden = true
        return button
    }()

    private let closeButton: UIButton = {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        button.setImage(UIImage(systemName: "xmark", withConfiguration: config), for: .normal)
        button.accessibilityLabel = String(localized: "Cancel Search")
        return button
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(glassContainer)
        glassContainer.contentView.addSubview(pillGlassView)
        glassContainer.contentView.addSubview(closeGlassView)

        pillGlassView.contentView.addSubview(magnifierImageView)
        pillGlassView.contentView.addSubview(textField)
        pillGlassView.contentView.addSubview(clearButton)
        closeGlassView.contentView.addSubview(closeButton)

        textField.delegate = self
        textField.addTarget(self, action: #selector(textDidChange), for: .editingChanged)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func apply(theme: DiguesTheme) {
        let placeholderColor = UIColor(theme.chrome.searchPlaceholder)
        let primaryColor = UIColor(theme.chrome.navBarPrimaryText)
        let accentColor = UIColor(theme.accent)

        let pillEffect = UIGlassEffect(style: .regular)
        pillEffect.isInteractive = true
        pillEffect.tintColor = theme.chrome.glassPanelTint.map { UIColor($0) }
        pillGlassView.effect = pillEffect

        let closeEffect = UIGlassEffect(style: .regular)
        closeEffect.isInteractive = true
        closeEffect.tintColor = theme.chrome.glassPanelTint.map { UIColor($0) }
        closeGlassView.effect = closeEffect

        let searchFont = ModernFont.activeFont(size: 17, weight: .regular)
        magnifierImageView.tintColor = placeholderColor
        textField.font = searchFont
        textField.textColor = primaryColor
        textField.tintColor = accentColor
        textField.attributedPlaceholder = NSAttributedString(
            string: String(localized: "Search"),
            attributes: [
                .font: searchFont,
                .foregroundColor: placeholderColor,
            ]
        )
        clearButton.tintColor = placeholderColor
        closeButton.tintColor = primaryColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let safe = safeAreaInsets
        let height = Self.fieldHeight
        let y = bounds.height - height - Self.barVerticalPadding
        let left = Self.sideInset + safe.left
        let right = Self.sideInset + safe.right
        let totalWidth = max(0, bounds.width - left - right)

        glassContainer.frame = CGRect(x: left, y: y, width: totalWidth, height: height)

        let closeSize = height
        let pillWidth = max(0, totalWidth - closeSize - Self.buttonSpacing)
        if isRTL {
            closeGlassView.frame = CGRect(x: 0, y: 0, width: closeSize, height: closeSize)
            pillGlassView.frame = CGRect(x: closeSize + Self.buttonSpacing, y: 0, width: pillWidth, height: height)
        } else {
            pillGlassView.frame = CGRect(x: 0, y: 0, width: pillWidth, height: height)
            closeGlassView.frame = CGRect(x: pillWidth + Self.buttonSpacing, y: 0, width: closeSize, height: closeSize)
        }
        closeButton.frame = closeGlassView.contentView.bounds

        let iconLeading: CGFloat = 12
        let iconWidth: CGFloat = 20
        let iconTextGap: CGFloat = 6
        let clearWidth: CGFloat = clearButton.isHidden ? 12 : height
        let textLeading = iconLeading + iconWidth + iconTextGap
        let textWidth = max(0, pillWidth - textLeading - clearWidth)

        if isRTL {
            magnifierImageView.frame = CGRect(x: pillWidth - iconLeading - iconWidth, y: 0, width: iconWidth, height: height)
            clearButton.frame = CGRect(x: 0, y: 0, width: height, height: height)
            textField.frame = CGRect(x: clearWidth, y: 0, width: textWidth, height: height)
            textField.textAlignment = .right
        } else {
            magnifierImageView.frame = CGRect(x: iconLeading, y: 0, width: iconWidth, height: height)
            clearButton.frame = CGRect(x: pillWidth - height, y: 0, width: height, height: height)
            textField.frame = CGRect(x: textLeading, y: 0, width: textWidth, height: height)
            textField.textAlignment = .left
        }
    }

    func prepareForEntrance() {
        let sign: CGFloat = effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        pillGlassView.alpha = 0
        pillGlassView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        closeGlassView.alpha = 0
        closeGlassView.transform = CGAffineTransform(translationX: sign * 18, y: 0).scaledBy(x: 0.8, y: 0.8)
    }

    func animateEntrance() {
        pillGlassView.alpha = 1
        pillGlassView.transform = .identity
        closeGlassView.alpha = 1
        closeGlassView.transform = .identity
    }

    func animateExit() {
        let sign: CGFloat = effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        pillGlassView.alpha = 0
        pillGlassView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        closeGlassView.alpha = 0
        closeGlassView.transform = CGAffineTransform(translationX: sign * 18, y: 0).scaledBy(x: 0.8, y: 0.8)
    }

    func focusField() {
        textField.becomeFirstResponder()
    }

    func dismissKeyboard() {
        textField.resignFirstResponder()
    }

    @objc private func textDidChange() {
        let text = textField.text ?? ""
        updateClearButtonVisibility(text: text)
        onTextChanged?(text)
    }

    @objc private func clearTapped() {
        textField.text = ""
        updateClearButtonVisibility(text: "")
        onTextChanged?("")
        textField.becomeFirstResponder()
    }

    @objc private func closeTapped() {
        onCancel?()
    }

    private func updateClearButtonVisibility(text: String) {
        let shouldHide = text.isEmpty
        if clearButton.isHidden != shouldHide {
            clearButton.isHidden = shouldHide
            setNeedsLayout()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}
