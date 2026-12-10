import AppKit
import Chatmail

@MainActor
struct ChatBubbleVoice {
    struct Options: Equatable {
        var speed = 1.0
        var transcribe = false
        var state: VoiceTranscripts.State?
        var expanded = false

        init() {}

        @MainActor init(file: String, id: Int, speed: Double) {
            self.speed = speed
            transcribe = VoiceTranscripts.isAvailable
            let key = VoiceTranscripts.Key(file: URL(fileURLWithPath: file), messageID: id)
            state = VoiceTranscripts.shared.states[key]
            expanded = VoiceTranscripts.shared.expanded.contains(key)
        }

        var speedLabel: String { "\(speed.formatted())×" }
        var transcribeLabel: String {
            if state == .running { return String(localized: "Transcribing") }
            return expanded ? String(localized: "Hide transcription") : String(localized: "Transcribe voice message")
        }
        var transcript: (text: String, failed: Bool)? {
            guard expanded else { return nil }
            switch state {
            case .done(let text): return (text, false)
            case .failed(let reason): return (reason, true)
            default: return nil
            }
        }
    }

    let options: Options
    let bounds: CGRect, wave: CGRect
    private let play: CGRect, speed: CGRect, transcription: CGRect
    private let file: String?, duration: Double, messageID: Int
    private let ready: Bool, downloading: Bool
    private let active: NSColor, inactive: NSColor, secondary: NSColor, glyph: NSColor

    init(at point: CGPoint, width: CGFloat, message: ChatMessage, options: Options, theme: DiguesTheme, secondary: NSColor) {
        self.options = options
        messageID = message.id
        file = message.file
        duration = Double(message.duration ?? 0) / 1000
        ready = file != nil && (message.downloadState ?? "Done") == "Done"
        downloading = message.downloadState == "InProgress"
        active = NSColor(theme.voiceActive(outgoing: message.isOutgoing))
        inactive = NSColor(theme.voiceInactive(outgoing: message.isOutgoing))
        glyph =
            theme.preset == .night || (message.isOutgoing && theme.preset == .day)
            ? NSColor(message.isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill) : .white
        self.secondary = secondary
        let width = min(268, width)
        let stacked = ready && width < 168
        let reserved = ready ? 42 + (options.transcribe ? 32 : 0) : 0
        bounds = CGRect(x: point.x, y: point.y, width: width, height: stacked ? 70 : 40)
        play = CGRect(x: point.x, y: point.y + 2, width: 36, height: 36)
        wave = CGRect(x: play.maxX + 8, y: point.y + 2, width: max(1, width - 48 - (stacked ? 0 : CGFloat(reserved))), height: 18)
        let controlsX = max(point.x, bounds.maxX - CGFloat(reserved))
        speed = CGRect(x: controlsX, y: point.y + (stacked ? 42 : 5), width: 38, height: 28)
        transcription = CGRect(x: speed.maxX + 4, y: speed.minY, width: 28, height: 28)
    }

    var targets: [(CGRect, ChatRowAction)] {
        guard ready else { return downloading ? [] : [(bounds, .download)] }
        var targets: [(CGRect, ChatRowAction)] = [(play.union(wave), .voice), (speed, .voiceSpeed)]
        if options.transcribe { targets.append((transcription, .transcribe)) }
        return targets
    }

    func draw(envelope: VoiceEnvelope?, player: ChatVoicePlayer?) {
        let status = player?.status(for: file, messageID: messageID)
        active.setFill()
        NSBezierPath(ovalIn: play).fill()
        let symbol = ready ? (status?.playing == true ? "pause.fill" : "play.fill") : (downloading ? "ellipsis" : "arrow.down")
        icon(symbol, in: play, size: 15, color: glyph)
        let peaks = envelope?.peaks ?? []
        let count = max(1, Int(wave.width / 4))
        for bar in 0..<count {
            let start = bar * peaks.count / count
            let end = min(peaks.count, max(start + 1, (bar + 1) * peaks.count / count))
            let h = max(2, CGFloat(peaks[start..<end].max() ?? 0) * wave.height)
            let rect = CGRect(x: wave.minX + CGFloat(bar * 4), y: wave.maxY - h, width: 2, height: h)
            (rect.midX - wave.minX <= wave.width * (status?.fraction ?? 0) ? active : inactive).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        }
        let seconds =
            file != nil && player?.path == file && player?.messageID == messageID
            ? player?.position ?? 0 : (duration > 0 ? duration : envelope?.duration ?? 0)
        let stamp = BubbleFormat.duration(seconds: seconds) as NSString
        stamp.draw(
            at: CGPoint(x: wave.minX, y: wave.maxY + 3),
            withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: secondary])
        guard ready else { return }
        active.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: speed, xRadius: 9, yRadius: 9).fill()
        let label = options.speedLabel as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: active,
        ]
        let size = label.size(withAttributes: attributes)
        label.draw(at: CGPoint(x: speed.midX - size.width / 2, y: speed.midY - size.height / 2), withAttributes: attributes)
        if options.transcribe {
            active.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: transcription, xRadius: 9, yRadius: 9).fill()
            icon(
                options.state == .running ? "ellipsis" : options.expanded ? "chevron.up" : "text.bubble",
                in: transcription, size: 14, color: active)
        }
    }

    private func icon(_ name: String, in box: CGRect, size: CGFloat, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
            return
        }
        image.draw(
            in: CGRect(
                x: box.midX - image.size.width / 2, y: box.midY - image.size.height / 2, width: image.size.width,
                height: image.size.height),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
