import AppKit

@MainActor
final class ChatComposerField: NSView {
    // Animate the measured values so AppKit lays out the editor and history inset at the same height on every frame.
    @objc dynamic private(set) var textSlot: CGFloat = 40 { didSet { onResize?() } }
    @objc dynamic private(set) var cardSpace: CGFloat = 0 { didSet { onResize?() } }
    @objc dynamic private(set) var noticeSpace: CGFloat = 0 { didSet { onResize?() } }
    @objc dynamic private(set) var sendSpace: CGFloat = 0 { didSet { onResize?() } }
    private var target = (text: CGFloat(40), card: CGFloat.zero, notice: CGFloat.zero, send: CGFloat.zero)
    var onResize: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 20
        animations = [
            #keyPath(textSlot): CABasicAnimation(), #keyPath(cardSpace): CABasicAnimation(),
            #keyPath(noticeSpace): CABasicAnimation(), #keyPath(sendSpace): CABasicAnimation(),
        ]
    }

    required init?(coder: NSCoder) { nil }

    func resize(text: CGFloat, card: CGFloat, notice: CGFloat, send: CGFloat, animated: Bool) {
        let next = (text, card, notice, send)
        let current = (textSlot, cardSpace, noticeSpace, sendSpace)
        guard next != target || (!animated && next != current) else { return }
        let previous = target
        target = next
        if animated || previous != current {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? 0.2 : 0
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                if text != previous.text || !animated { animator().textSlot = text }
                if card != previous.card || !animated { animator().cardSpace = card }
                if notice != previous.notice || !animated { animator().noticeSpace = notice }
                if send != previous.send || !animated { animator().sendSpace = send }
            }
        }
        if !animated {
            textSlot = text
            cardSpace = card
            noticeSpace = notice
            sendSpace = send
        }
    }
}
