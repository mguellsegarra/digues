import AppKit

@MainActor
final class SettingsForm: NSStackView {
    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 12
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }

    func page() -> NSView {
        let page = NSView()
        page.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: page.topAnchor, constant: 24),
            leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 28),
            trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -28),
            bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor, constant: -24),
        ])
        return page
    }

    func heading(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .preferredFont(forTextStyle: .headline)
        if let last = arrangedSubviews.last { setCustomSpacing(24, after: last) }
        addArrangedSubview(label)
    }

    func note(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.preferredMaxLayoutWidth = 540
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabelColor
        addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    func addRow(_ title: String, _ control: NSControl) {
        control.setAccessibilityLabel(title)
        let row = NSStackView(views: [NSTextField(labelWithString: title), control])
        row.spacing = 16
        addArrangedSubview(row)
        if control is NSTextField { control.widthAnchor.constraint(equalToConstant: 220).isActive = true }
    }
}
