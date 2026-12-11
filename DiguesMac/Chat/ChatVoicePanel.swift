import AVFAudio
import AppKit

/// AppKit sends dragged/up to the view that received the press, including outside its bounds.
final class ChatMicrophoneButton: NSButton {
    var beginHold: (() -> Bool)?
    var drag: ((CGSize, CGPoint?) -> Void)?
    var cancelHold: (() -> Void)?
    var overLock: ((CGPoint) -> Bool)?
    var lock: (() -> Void)?
    private var origin: CGPoint?
    private var previous: (CGPoint, TimeInterval)?
    private var velocity = CGPoint.zero

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window { NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window) }
        cancelPress()
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(
                self, selector: #selector(cancelPress), name: NSWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func cancelPress() {
        if origin != nil { cancelHold?() }
        origin = nil
        previous = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, beginHold?() == true else { super.mouseDown(with: event); return }
        origin = event.locationInWindow
        previous = (event.locationInWindow, event.timestamp)
        velocity = .zero
    }

    override func mouseDragged(with event: NSEvent) { track(event, released: false) }
    override func mouseUp(with event: NSEvent) { track(event, released: true) }

    private func track(_ event: NSEvent, released: Bool) {
        guard let origin, let previous else { return }
        let point = event.locationInWindow, dt = event.timestamp - previous.1
        let travel = CGSize(width: point.x - origin.x, height: origin.y - point.y)
        if dt > 0 && (point != previous.0 || dt > 0.1) {
            velocity = CGPoint(x: (point.x - previous.0.x) / dt, y: (previous.0.y - point.y) / dt)
        }
        self.previous = (point, event.timestamp)
        if released, overLock?(point) == true { lock?() } else { drag?(travel, released ? velocity : nil) }
        if released { self.origin = nil; self.previous = nil }
    }
}

final class ChatVoicePanel: NSView {
    let recorder: ChatVoiceRecorder
    private let time = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: String(localized: "Slide to cancel"))
    private let dot = NSView()
    private lazy var lockButton = chatButton("lock", String(localized: "Lock recording"), target: self, action: #selector(lock))
    private lazy var playButton = chatButton(
        "play.fill", String(localized: "Play voice message"), target: self, action: #selector(play))
    private let wave = ChatTrimWaveform()
    private var loop: ObservationLoop?
    var accent = NSColor.controlAccentColor { didSet { refresh() } }

    init(recorder: ChatVoiceRecorder) {
        self.recorder = recorder
        super.init(frame: .zero)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = NSColor.systemPink.cgColor
        time.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.lineBreakMode = .byTruncatingTail
        for child in [dot, time, hint, lockButton, playButton, wave] { addSubview(child) }
        wave.move = { [weak recorder] edge, value in recorder?.move(edge, to: value) }
        loop = ObservationLoop { [weak self] in self?.refresh() }
    }

    required init?(coder: NSCoder) { nil }

    func containsLock(_ point: CGPoint) -> Bool {
        !isHiddenOrHasHiddenAncestor && !lockButton.isHidden && lockButton.bounds.contains(lockButton.convert(point, from: nil))
    }

    private func refresh() {
        let phase = recorder.phase
        isHidden = !recorder.showsPanel
        guard !isHidden else { return }
        let preview = recorder.trim != nil
        let selected = recorder.trim?.selection ?? 0...0
        let file = recorder.trim?.playbackFile?.path
        let status = recorder.player.status(for: file)
        if preview {
            let total = selected.upperBound - selected.lowerBound
            let seconds = file != nil && file == recorder.player.path ? recorder.player.position : total
            time.stringValue = Duration.seconds(seconds).formatted(
                .time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1)))
            let title = status.playing ? String(localized: "Pause voice message") : String(localized: "Play voice message")
            playButton.image = NSImage(
                systemSymbolName: status.playing ? "pause.fill" : "play.fill", accessibilityDescription: title)
            playButton.setAccessibilityLabel(title)
            playButton.toolTip = title
            wave.show(trim: recorder.trim, peaks: recorder.envelope?.peaks ?? [], fraction: status.fraction, accent: accent)
        } else {
            time.stringValue = Duration.seconds(recorder.elapsed).formatted(
                .time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 2)))
            hint.stringValue =
                phase != .requesting
                ? String(localized: "Slide to cancel")
                // The microphone prompt can open behind other windows.
                : AVAudioApplication.shared.recordPermission == .undetermined
                    ? String(localized: "Waiting for permission…") : String(localized: "Connecting microphone…")
        }
        dot.isHidden = preview
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dot.alphaValue = 0.65 + 0.35 * cos(recorder.elapsed * 5)
            dot.layer?.setAffineTransform(CGAffineTransform(scaleX: 1 + 0.35 * recorder.level, y: 1 + 0.35 * recorder.level))
        }
        lockButton.isHidden = preview || phase == .locked || phase == .finishing
        lockButton.contentTintColor = accent
        hint.isHidden = preview || phase == .locked || phase == .finishing
        playButton.contentTintColor = accent
        playButton.isHidden = !preview
        playButton.isEnabled = phase == .preview
        wave.isHidden = !preview
        wave.isEditable = phase == .preview
        needsLayout = true
    }

    @objc private func play() { recorder.play() }
    @objc private func lock() { recorder.lock() }

    override func layout() {
        super.layout()
        let mid = bounds.midY, end = bounds.width
        let full = Duration.seconds(recorder.elapsed).formatted(
            .time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1)))
        let reserved = (full as NSString).size(withAttributes: [.font: time.font ?? NSFont.systemFont(ofSize: 13)]).width
        let labelWidth = ceil(max(reserved, time.intrinsicContentSize.width))
        let h = time.intrinsicContentSize.height
        dot.frame = CGRect(x: 12, y: mid - 4, width: 8, height: 8)
        let preview = !wave.isHidden
        time.frame = CGRect(x: preview ? end - 12 - labelWidth : 28, y: mid - h / 2, width: labelWidth, height: h)
        lockButton.frame = CGRect(x: end - 40, y: mid - 20, width: 36, height: 40)
        let gap = max(0, lockButton.frame.minX - time.frame.maxX - 8)
        hint.frame = CGRect(x: time.frame.maxX + 4, y: mid - h / 2, width: gap, height: h)
        playButton.frame = CGRect(x: 4, y: mid - 20, width: 36, height: 40)
        wave.frame = CGRect(x: 40, y: mid - 20, width: max(1, time.frame.minX - 44), height: 40)
    }

    isolated deinit { loop?.cancel() }
}

private final class ChatTrimWaveform: NSView {
    private let start = TrimHandle(), end = TrimHandle()
    private var peaks: [Float] = []
    private var seconds = 0.0, fraction = 0.0
    private var accent = NSColor.controlAccentColor
    var move: ((VoiceRecordingTrim.Edge, Double) -> Void)?
    var isEditable = true { didSet { start.isEnabled = isEditable; end.isEnabled = isEditable } }
    private var track: CGRect { bounds.insetBy(dx: 8, dy: 0) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        for (slider, edge) in [(start, VoiceRecordingTrim.Edge.start), (end, .end)] {
            addSubview(slider)
            slider.setAccessibilityLabel(edge == .start ? String(localized: "Trim start") : String(localized: "Trim end"))
            slider.changed = { [weak self] value in self?.move?(edge, value) }
            slider.secondsPerPoint = { [weak self] in
                guard let self else { return 0 }
                return seconds / max(1, track.width)
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(trim: VoiceRecordingTrim?, peaks: [Float], fraction: Double, accent: NSColor) {
        guard let trim else { return }
        seconds = trim.duration
        self.fraction = fraction
        self.peaks = peaks
        self.accent = accent
        for (slider, value) in [(start, trim.selection.lowerBound), (end, trim.selection.upperBound)] {
            slider.maxValue = seconds
            slider.doubleValue = value
            slider.tint = accent
        }
        needsLayout = true
        needsDisplay = true
    }

    private func x(_ value: Double) -> CGFloat { track.minX + value / max(0.001, seconds) * max(0, track.width) }

    override func layout() {
        super.layout()
        for slider in [start, end] {
            slider.frame = CGRect(x: x(slider.doubleValue) - 8, y: 0, width: 16, height: bounds.height)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === start || hit === end {
            let local = convert(point, from: superview)
            return abs(local.x - start.frame.midX) < abs(local.x - end.frame.midX) ? start : end
        }
        return hit
    }

    override func draw(_ dirtyRect: NSRect) {
        let left = x(start.doubleValue), right = x(end.doubleValue)
        let selected = CGRect(x: left, y: bounds.midY - 13, width: max(0, right - left), height: 26)
        accent.withAlphaComponent(0.1).setFill()
        selected.fill()
        let count = max(1, Int(track.width / 4))
        for bar in 0..<count {
            let peak = peaks[bar * peaks.count / count..<(bar + 1) * peaks.count / count].max() ?? 0
            let h = max(2, CGFloat(peak) * 18), x = track.minX + CGFloat(bar * 4)
            let inside = x >= left && x <= right
            let played = x <= left + (right - left) * fraction
            let color =
                inside ? accent.withAlphaComponent(played ? 1 : 0.55) : NSColor.secondaryLabelColor.withAlphaComponent(0.25)
            color.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: bounds.midY - h / 2, width: 2, height: h), xRadius: 1, yRadius: 1).fill()
        }
    }
}

private final class TrimHandle: NSSlider {
    var tint = NSColor.controlAccentColor
    var changed: ((Double) -> Void)?
    var secondsPerPoint: (() -> CGFloat)?
    private var press: (x: CGFloat, value: Double)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        target = self
        action = #selector(adjust)
        altIncrementValue = 0.1
    }
    required init?(coder: NSCoder) { nil }

    @objc private func adjust() { changed?(doubleValue) }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        press = (event.locationInWindow.x, doubleValue)
        window?.makeFirstResponder(self)
    }
    override func mouseDragged(with event: NSEvent) {
        guard isEnabled, let press else { return }
        changed?(press.value + (event.locationInWindow.x - press.x) * (secondsPerPoint?() ?? 0))
    }
    override func mouseUp(with event: NSEvent) { mouseDragged(with: event); press = nil }

    override func draw(_ dirtyRect: NSRect) {
        tint.setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.midX - 4, y: bounds.midY - 13, width: 8, height: 26), xRadius: 4, yRadius: 4)
            .fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.midX - 1, y: bounds.midY - 5, width: 2, height: 10), xRadius: 1, yRadius: 1)
            .fill()
    }
}
