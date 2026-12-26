import Chatmail
import SwiftUI

struct VoiceMessageView: View {
    let message: ChatMessage
    var constrainedWidth: CGFloat
    var showsTimestamp = true
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions
    @State private var envelope: VoiceEnvelope?
    private let transcripts = VoiceTranscripts.shared

    init(
        message: ChatMessage,
        constrainedWidth: CGFloat = DiguesMetrics.Bubble.maxWidth(for: 390) - 21 - DiguesMetrics.Bubble.tailProtrusion,
        showsTimestamp: Bool = true
    ) {
        self.message = message
        self.constrainedWidth = constrainedWidth
        self.showsTimestamp = showsTimestamp
        _envelope = State(initialValue: message.file.flatMap { VoiceWaveforms.cached(URL(fileURLWithPath: $0)) })
    }

    private var url: URL? { message.file.map { URL(fileURLWithPath: $0) } }
    private var transcriptKey: VoiceTranscripts.Key? { url.map { .init(file: $0, messageID: message.id) } }
    private var duration: Double {
        if let ms = message.duration, ms > 0 { return Double(ms) / 1000 }
        return envelope?.duration ?? 0
    }

    var body: some View {
        let activeTint = theme.voiceActive(outgoing: message.isOutgoing)
        let usesCutoutGlyph =
            theme.preset == .night
            || (message.isOutgoing && theme.preset == .day)
            || (theme.preset == .nightBlue && DiguesTheme.textColor(over: [activeTint]) == .black)
        VStack(alignment: .trailing, spacing: 0) {
            VoicePlayerRow(
                file: url, messageID: message.id, sender: message.voiceSenderName, envelope: envelope, duration: duration,
                tint: activeTint,
                glyph: usesCutoutGlyph
                    ? (message.isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill) : .white,
                secondary: message.isOutgoing ? theme.bubbles.outgoingSecondaryText : theme.bubbles.incomingSecondaryText,
                inactive: theme.voiceInactive(outgoing: message.isOutgoing),
                waveformTrailing: canTranscribe ? 34 : 0,
                requestDownload: { actions.download(message) }
            )
            .frame(height: 38)
            .overlay(alignment: .topTrailing) {
                if canTranscribe, let key = transcriptKey {
                    // 30pt button at (boundingWidth - 27, -6).
                    TranscribeButton(
                        state: transcripts.states[key],
                        expanded: transcripts.expanded.contains(key),
                        colors: message.isOutgoing ? theme.bubbles.outgoingReaction : theme.bubbles.incomingReaction
                    ) {
                        transcripts.toggle(key)
                    }
                    .offset(x: 3, y: -6)
                }
            }
            if let transcript {
                Text(transcript.text)
                    .font(DiguesTypography.messageBody())
                    .foregroundStyle(
                        transcript.failed
                            ? secondaryColor : message.isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText
                    )
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 2)
                    // The transcript starts 50pt down; the bubble keeps its height, the date runs into the bottom inset.
                    .padding(.top, 12)
                if showsTimestamp && message.text.isEmpty && (message.reactions?.reactions.isEmpty ?? true) {
                    BubbleTimestampView(
                        date: message.date, isOutgoing: message.isOutgoing, isEdited: message.isEdited ?? false,
                        status: message.state == 24 ? nil : MessageDeliveryStatus(coreState: message.state),
                        isSaved: actions.saveLink(message)?.savedMessageId != nil
                    )
                    .fixedSize()
                    .padding(.top, 4)
                    .padding(.bottom, -11)
                }
            } else if showsTimestamp && message.text.isEmpty && (message.reactions?.reactions.isEmpty ?? true) {
                // 10pt of overlap is measured, then the status is placed relative to
                // the play control's bottom + 8pt, rather than the duration baseline.
                BubbleTimestampView(
                    date: message.date, isOutgoing: message.isOutgoing, isEdited: message.isEdited ?? false,
                    status: message.state == 24 ? nil : MessageDeliveryStatus(coreState: message.state),
                    isSaved: actions.saveLink(message)?.savedMessageId != nil
                )
                .fixedSize()
                // Align the trailing timestamp 11pt from the bubble edge.
                .offset(x: 1, y: 9)
                .padding(.top, -10)
            }
        }
        .frame(width: width)
        .task(id: url) {
            guard let url else { envelope = nil; return }
            if let cached = VoiceWaveforms.cached(url) { envelope = cached; return }
            let value = try? await VoiceWaveforms.shared.envelope(url)
            if !Task.isCancelled { envelope = value }
        }
    }

    private var width: CGFloat {
        let minimum = min(120, constrainedWidth)
        let maximum = max(minimum, constrainedWidth - 36)
        let base = minimum + (maximum - minimum) * min(1, max(0, (duration - 2) / 28))
        return canTranscribe ? min(constrainedWidth, base + 38) : base
    }

    private var canTranscribe: Bool { message.viewType == "Voice" && VoiceTranscripts.isAvailable }

    private var secondaryColor: Color {
        message.isOutgoing ? theme.bubbles.outgoingSecondaryText : theme.bubbles.incomingSecondaryText
    }

    private var transcript: (text: String, failed: Bool)? {
        guard let key = transcriptKey, transcripts.expanded.contains(key) else { return nil }
        switch transcripts.states[key] {
        case .done(let text): return (text, false)
        case .failed(let reason): return (reason, true)
        case .running, nil: return nil
        }
    }

}

struct VoicePlayerRow: View {
    let file: URL?
    var messageID: Int?
    /// Who the playback bar names, also when the bar is shown over another chat.
    var sender: String?
    let envelope: VoiceEnvelope?
    let duration: Double
    let tint: Color
    var glyph: Color = .white
    let secondary: Color
    var buttonDiameter: CGFloat = 44
    var inactive: Color?
    var waveformTrailing: CGFloat = 0
    var requestDownload: () -> Void = {}
    private let playback = VoicePlayback.shared
    @State private var scrubbing = false
    @State private var failed = false

    private var selected: Bool { file != nil && playback.url == file && playback.messageID == messageID }
    private var current: Double { selected ? playback.position : 0 }
    private var total: Double { selected ? playback.duration : duration }

    var body: some View {
        HStack(spacing: 9) {
            Button {
                if let file {
                    do { try playback.toggle(file, messageID: messageID, sender: sender) } catch { failed = true }
                } else {
                    requestDownload()
                }
            } label: {
                Image(systemName: file == nil ? "arrow.down" : selected && playback.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .offset(x: file != nil && !(selected && playback.playing) ? 1 : 0)
                    .foregroundStyle(glyph)
                    .frame(width: buttonDiameter, height: buttonDiameter)
                    .background(tint, in: Circle())
            }
            .padding(.leading, 3)
            .buttonStyle(.plain)
            .accessibilityLabel(
                file == nil
                    ? "Download voice message" : selected && playback.playing ? "Pause voice message" : "Play voice message")

            VStack(alignment: .leading, spacing: 3) {
                GeometryReader { geometry in
                    VoiceWaveform(
                        peaks: envelope?.peaks ?? [], fraction: total > 0 ? current / total : 0, color: tint,
                        inactive: inactive ?? tint.opacity(0.42)
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { drag in
                            guard file != nil else { return }
                            let fraction = max(0, min(1, drag.location.x / max(1, geometry.size.width)))
                            if !scrubbing {
                                DiguesHaptics.resetScrubEdge(progress: fraction)
                                DiguesHaptics.tap()
                                scrubbing = true
                            } else {
                                DiguesHaptics.scrubEdge(progress: fraction)
                            }
                            seek(fraction)
                        }.onEnded { _ in scrubbing = false })
                }
                .padding(.leading, 1)
                .padding(.trailing, 3 + waveformTrailing)
                .frame(height: 18)
                .accessibilityElement()
                .accessibilityLabel("Voice message position")
                .accessibilityValue(BubbleFormat.duration(seconds: current))
                .accessibilityAdjustableAction { direction in
                    guard total > 0 else { return }
                    seek((current + (direction == .increment ? 5 : -5)) / total)
                }
                Text(BubbleFormat.duration(seconds: selected ? current : total))
                    .font(DiguesSystemFont.font(size: 11, monospacedDigit: true))
                    .foregroundStyle(secondary)
            }
            .frame(height: 36, alignment: .top)
        }
        .alert("Couldn't play this voice message", isPresented: $failed) { Button("OK") {} }
    }

    private func seek(_ fraction: Double) {
        guard let file else { return }
        do { try playback.seek(fraction, in: file, messageID: messageID, sender: sender) } catch { failed = true }
    }
}

/// Transcribe toggle: 30pt rounded square in the bubble's reaction colours.
private struct TranscribeButton: View {
    let state: VoiceTranscripts.State?
    let expanded: Bool
    let colors: DiguesTheme.BubbleColors.ReactionColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if state == .running {
                    ProgressView().controlSize(.small).tint(colors.activeBackground)
                } else if expanded {
                    Image(systemName: "chevron.up").font(.system(size: 13, weight: .semibold))
                } else {
                    HStack(spacing: 0) {
                        Image(systemName: "arrow.right").font(.system(size: 8, weight: .bold))
                        Text(verbatim: "A").font(DiguesSystemFont.font(size: 15, weight: .semibold))
                    }
                }
            }
            .foregroundStyle(colors.activeBackground)
            .frame(width: 30, height: 30)
            .background(colors.inactiveBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == .running ? "Transcribing" : expanded ? "Hide transcription" : "Transcribe voice message")
    }
}
