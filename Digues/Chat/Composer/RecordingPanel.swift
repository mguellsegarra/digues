import SwiftUI

struct RecordingPanel: View {
    let recording: VoiceRecording
    let dictation: VoiceDictation
    let keyboardPresented: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    var body: some View {
        let transcribing = dictation.phase == .transcribing
        let isDictation = recording.purpose == .dictation
        let isLocked = recording.phase == .locked
        HStack(spacing: 8) {
            if transcribing {
                transcribingStatus
            } else if recording.phase == .preview || recording.phase == .sending {
                Button {
                    recording.discard()
                } label: {
                    Image(systemName: "trash").foregroundStyle(.red)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Discard voice message")
                RecordingTrimPreview(recording: recording)
            } else {
                let travel = max(0, -recording.slide.width - 8)
                let nudge = travel == 0 && !reduceMotion ? 3 - 3 * cos(.pi * recording.elapsed) : 0
                RecordingStatusLayout(slide: isLocked ? 0 : nudge - travel / 2) {
                    if isDictation {
                        DictationWaveform(levels: recording.levels, color: theme.composer.inputText)
                            .frame(width: 88, height: 22)
                            .padding(.leading, 16)
                            .accessibilityHidden(true)
                    } else {
                        HStack(spacing: keyboardPresented ? 7 : 25) {
                            Circle().fill(Color(hex: 0xFF2D55))
                                .frame(width: 10, height: 10)
                                .opacity(reduceMotion ? 1 : 0.65 + 0.35 * cos(recording.elapsed * 5))
                            Text(
                                String(
                                    format: "%@,%02d", BubbleFormat.duration(seconds: recording.elapsed),
                                    Int(recording.elapsed * 100) % 100)
                            )
                            // 15pt camera face: proportional glyphs, fixed-width digits (not SF Mono).
                            .font(DiguesFont(size: 15, monospacedDigit: true))
                        }
                        .padding(.leading, 16)
                    }
                    ZStack {
                        if isLocked {
                            Button("Cancel") { recording.discard() }
                                .font(DiguesFont(size: 17))
                                .foregroundStyle(theme.accent)
                                .frame(minHeight: 40)
                                .transition(.offset(y: 22).combined(with: .scale(scale: 0.25)).combined(with: .opacity))
                        } else {
                            cancelHint
                                .opacity(max(0, min(1, (100 - travel) / 20)))
                                .transition(.offset(x: 160).combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .frame(minHeight: 40)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isLocked)
        .buttonStyle(.plain)
    }

    private var transcribingStatus: some View {
        HStack(spacing: 10) {
            if reduceMotion {
                DictationWaveform(levels: dictation.levels, color: theme.composer.inputText)
                    .frame(width: 48, height: 20)
                    .opacity(0.65)
                    .accessibilityHidden(true)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                    DictationWaveform(
                        levels: dictation.levels, color: theme.composer.inputText,
                        accent: theme.accent, shimmerPhase: CGFloat(cycle * 1.4 - 0.2)
                    )
                    .frame(width: 48, height: 20)
                }
                .accessibilityHidden(true)
            }
            Text("Transcribing…")
                .font(DiguesFont(size: 15))
                .foregroundStyle(theme.composer.inputText.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 40)
    }

    private var cancelHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left").font(.system(size: 17, weight: .regular))
            Text("Slide to cancel").font(DiguesFont(size: 14))
        }.foregroundStyle(theme.composer.inputText)
    }
}

/// Center the action on the screen while leaving room for the localized timer and the recording wave.
private struct RecordingStatusLayout: Layout {
    let slide: CGFloat
    private let micSlot = DiguesMetrics.Composer.buttonSize + DiguesMetrics.Composer.elementGap

    private func actionProposal(width: CGFloat, timer: CGSize) -> ProposedViewSize {
        let waveOverlap = RecordingBlob.restingWaveRadius - micSlot + DiguesMetrics.Composer.buttonSize / 2
        return ProposedViewSize(width: max(1, width - waveOverlap - timer.width - 8), height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let timer = subviews[0].sizeThatFits(.unspecified)
        let width = proposal.width ?? timer.width + subviews[1].sizeThatFits(.unspecified).width + micSlot
        let action = subviews[1].sizeThatFits(actionProposal(width: width, timer: timer))
        return CGSize(width: width, height: max(40, timer.height, action.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let timer = subviews[0].sizeThatFits(.unspecified)
        let space = actionProposal(width: bounds.width, timer: timer)
        let action = subviews[1].sizeThatFits(space)
        let leading = bounds.minX + timer.width + 8
        let centered = bounds.midX + micSlot / 2 + slide - action.width / 2
        let x = min(max(leading, centered), leading + (space.width ?? action.width) - action.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: space)
    }
}

struct RecordingMicrophone: View {
    let recording: VoiceRecording
    let dictation: VoiceDictation
    let keyboardPresented: Bool
    let mode: TranscriptionSettings.ComposerVoiceMode
    let canToggleMode: Bool
    let toggleMode: () -> Void
    let complete: () -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    var body: some View {
        let locked = recording.phase == .locked
        let live = locked || recording.phase == .holding
        let transcribing = dictation.phase == .transcribing
        let isDictation = recording.purpose == .dictation
        let slide = recording.slide
        let animates = !reduceMotion
        let scale = max(0.4, 1 + slide.width / 300)
        // The system keyboard draws over the app. Clear its edge only until the finger has moved the wave clear.
        let radius: CGFloat = animates ? RecordingBlob.restingWaveRadius : RecordingBlob.buttonRadius
        let keyboardClearance = keyboardPresented ? min(0, 28 - radius * scale) : 0
        let lift = min(slide.height, keyboardClearance)
        let bottomRoom = keyboardPresented ? (28 - lift) / scale : nil
        let entrance: Animation? = animates ? .spring(response: 0.5, dampingFraction: 0.55) : nil
        let exit: Animation? = animates ? .easeOut(duration: 0.18) : nil

        ZStack {
            if live {
                ZStack {
                    RecordingBlob(level: recording.level, time: recording.elapsed, bottomRoom: bottomRoom)
                    let glyph = locked ? (isDictation ? "checkmark" : "paperplane.fill") : (isDictation ? "waveform" : "mic")
                    let font: Font =
                        locked && isDictation
                        ? .system(size: 24, weight: .semibold)
                        : .system(size: locked ? 26 : 24, weight: isDictation ? .medium : .regular)
                    Image(systemName: glyph)
                        .contentTransition(.symbolEffect(.replace))
                        .font(font)
                        .foregroundStyle(theme.composer.sendButtonIcon)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .scaleEffect(scale)
                .offset(x: slide.width * scale, y: lift)
                .animation(animates ? .easeOut(duration: 0.12) : nil, value: slide)
                .zIndex(1)
                .transition(
                    animates
                        ? .offset(y: -lift).combined(with: .scale(scale: 0.2)).combined(with: .opacity)
                        : .identity)

                if !(locked && isDictation) {
                    RecordingLock(distance: slide.height, locked: locked) { recording.finish() }
                        .offset(y: keyboardClearance)
                        .transition(animates ? .offset(y: locked ? 36 : 100).combined(with: .opacity) : .identity)
                }
            } else if transcribing {
                ZStack {
                    Circle().fill(theme.composer.sendButtonBackground)
                    ProgressView().tint(theme.composer.sendButtonIcon)
                }
                .frame(width: 40, height: 40)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("Transcribing…")
            } else {
                ComposerMicrophoneGlyph(
                    mode: mode, color: theme.composer.inputText,
                    glassTint: theme.chrome.glassPanelTint, reduceMotion: reduceMotion
                )
                .accessibilityHidden(true)
            }

            if locked {
                Button(action: complete) {
                    Color.clear.frame(width: 100, height: 100).contentShape(Circle())
                }
                .accessibilityLabel(isDictation ? "Insert dictated text" : "Send voice message")
                .offset(y: lift)
            } else if !transcribing {
                MicrophoneTouch(
                    mode: mode, canToggleMode: canToggleMode,
                    began: { touchMode in
                        if touchMode == .dictation { dictation.discardFailed() }
                        recording.press(purpose: touchMode == .dictation ? .dictation : .voiceNote, skipArmingDelay: true)
                    },
                    moved: recording.move,
                    ended: { if recording.lift(distance: $0, velocity: $1) { complete() } },
                    cancelled: recording.cancelTouch,
                    tapped: toggleMode,
                    accessibleStart: { touchMode in
                        if touchMode == .dictation { dictation.discardFailed() }
                        recording.press(purpose: touchMode == .dictation ? .dictation : .voiceNote, accessible: true)
                    }
                )
                .frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .frame(width: 40, height: 40)
        .animation(live ? entrance : exit, value: live)
        .animation(animates ? .easeOut(duration: 0.2) : nil, value: locked)
    }
}

private struct RecordingLock: View {
    let distance: CGFloat
    let locked: Bool
    let stop: () -> Void

    var body: some View {
        let progress = locked ? 1 : min(1, -distance / 105)
        ZStack {
            Capsule()
                .fill(.clear)
                .frame(width: 40, height: 72 - 32 * progress)
                .diguesGlassPill()
            ZStack(alignment: .bottom) {
                Path { path in
                    let drop = 4 * progress
                    path.move(to: CGPoint(x: 3, y: 12))
                    path.addLine(to: CGPoint(x: 3, y: 6 + drop))
                    path.addArc(
                        center: CGPoint(x: 8, y: 6 + drop), radius: 5, startAngle: .degrees(180), endAngle: .zero,
                        clockwise: false)
                    path.addLine(to: CGPoint(x: 13, y: 9 + drop))
                }
                .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                RoundedRectangle(cornerRadius: 2.5)
                    .stroke(lineWidth: 1.5)
                    .frame(height: 13)
            }
            .frame(width: 16, height: 24)
            .opacity(min(1, (1 - progress) * 4))
            .offset(y: -12 * (1 - progress))
            HStack(spacing: 4) {
                Capsule().frame(width: 6, height: 17)
                Capsule().frame(width: 6, height: 17)
            }
            .scaleEffect(0.6 + 0.4 * progress)
            .opacity(max(0, (progress - 0.7) / 0.3))
            Image(systemName: "chevron.up")
                .font(.system(size: 12, weight: .semibold))
                .offset(y: 19 - 24 * progress)
                .opacity(max(0, 1 - progress * 1.6))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .overlay {
            if locked {
                Button(action: stop) {
                    Color.clear.frame(width: 44, height: 44).contentShape(Circle())
                }
                .composerTouchArea()
                .accessibilityLabel("Stop and preview")
                .accessibilityHint("Pause to trim or replay.")
            }
        }
        .overlay(alignment: .leading) {
            if locked {
                RecordingPauseHint()
                    .frame(width: 0, alignment: .trailing)
                    .offset(x: -12)
                    .transition(.opacity)
            }
        }
        .offset(y: -122 + 20 * progress)
    }
}
