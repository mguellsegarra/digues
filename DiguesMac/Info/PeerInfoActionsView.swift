import AppKit

@MainActor
final class PeerInfoActionsView: NSStackView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

    func clear() {
        for view in arrangedSubviews { removeArrangedSubview(view); view.removeFromSuperview() }
    }

    func add(_ title: String, symbol: String, target: AnyObject, action: Selector) {
        if !arrangedSubviews.isEmpty {
            let divider = NSBox()
            divider.boxType = .separator
            addArrangedSubview(divider)
            divider.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        let button = NSButton(title: title, target: target, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.alignment = .left
        button.isBordered = false
        button.contentTintColor = .systemRed
        button.font = MacTypography.body
        let row = NSView()
        row.addSubview(button)
        button.translatesAutoresizingMaskIntoConstraints = false
        addArrangedSubview(row)
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalTo: widthAnchor),
            row.heightAnchor.constraint(equalToConstant: 40),
            button.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            button.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            button.topAnchor.constraint(equalTo: row.topAnchor),
            button.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
    }
}
