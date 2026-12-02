import SwiftUI

struct RecordingTrimPreview: View {
    let recording: VoiceRecording

    var body: some View {
        if let trim = recording.trim {
            RecordingTrimPlayer(recording: recording, trim: trim)
                .id(trim.source)
        }
    }
}

private struct RecordingTrimPlayer: View {
    let recording: VoiceRecording
    let trim: VoiceRecordingTrim
    @Environment(\.diguesTheme) private var theme
    @State private var envelope: VoiceEnvelope?
    @State private var playbackRequested = false
    @State private var pendingSeek: Double?
    @State private var dragTarget: DragTarget?
    @State private var dragOrigin = 0.0

    private enum DragTarget { case start, end, position }
    private let playback = VoicePlayback.shared
    private var selected: Bool { trim.playbackFile != nil && playback.url == trim.playbackFile }
    private var playing: Bool { selected && playback.playing }
    private var duration: Double { trim.selection.upperBound - trim.selection.lowerBound }
    private var position: Double { pendingSeek ?? (selected ? playback.position : 0) }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                playbackRequested.toggle()
            } label: {
                Group {
                    if playbackRequested, trim.playbackFile == nil {
                        ProgressView().controlSize(.small).tint(theme.composer.sendButtonIcon)
                    } else {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .offset(x: playing ? 0 : 1)
                    }
                }
                .foregroundStyle(theme.composer.sendButtonIcon)
                .frame(width: 32, height: 32)
                .background(theme.accent, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(playing ? Text("Pause voice message") : Text("Play voice message"))
            waveform
            Text(time(trim.duration)).hidden()
                .overlay(alignment: .trailing) {
                    Text(time(selected || pendingSeek != nil ? min(duration, position) : duration))
                }
                .font(DiguesFont(size: 12, monospacedDigit: true))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .task(id: trim.source) {
            let loaded = try? await VoiceWaveforms.shared.envelope(trim.source)
            if !Task.isCancelled { envelope = loaded }
        }
        .task(id: playbackRequested) {
            guard playbackRequested else { return }
            defer { if !Task.isCancelled { playbackRequested = false } }
            do {
                let url = try await trim.audioFile()
                guard !Task.isCancelled, recording.phase == .preview, recording.trim === trim, trim.playbackFile == url else {
                    return
                }
                if let pendingSeek {
                    try playback.seek(pendingSeek / duration, in: url, messageID: nil)
                    self.pendingSeek = nil
                }
                try playback.toggle(url, messageID: nil)
            } catch {
                if !Task.isCancelled, !(error is CancellationError), recording.phase == .preview {
                    recording.error = error.localizedDescription
                }
            }
        }
        .onChange(of: trim.selection) {
            pendingSeek = nil
            playbackRequested = false
        }
    }

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1)))
    }

    private var waveform: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 6
            let width = max(1, geometry.size.width - 2 * inset)
            let start = inset + width * trim.selection.lowerBound / trim.duration
            let end = inset + width * trim.selection.upperBound / trim.duration
            let tint = theme.accent
            ZStack(alignment: .leading) {
                VoiceWaveform(peaks: envelope?.peaks ?? [], fraction: 0, color: tint, inactive: .secondary.opacity(0.25))
                    .frame(width: width, height: 18)
                    .offset(x: inset)
                    .accessibilityElement()
                    .accessibilityLabel("Voice message position")
                    .accessibilityValue(time(position))
                    .accessibilityAdjustableAction { direction in
                        seek(to: trim.selection.lowerBound + position + (direction == .increment ? 1 : -1))
                    }
                VoiceWaveform(
                    peaks: envelope?.peaks ?? [], fraction: (trim.selection.lowerBound + position) / trim.duration,
                    color: tint, inactive: tint.opacity(0.55)
                )
                .frame(width: width, height: 18)
                .offset(x: inset)
                .frame(width: geometry.size.width, alignment: .leading)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: end - start).offset(x: start)
                }
                .accessibilityHidden(true)
                handle(.start, x: start)
                handle(.end, x: end)
            }
            .frame(width: geometry.size.width, height: 44, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let x = drag.startLocation.x
                    if dragTarget == nil {
                        let nearerStart = abs(x - start) <= abs(x - end)
                        if min(abs(x - start), abs(x - end)) <= 22 {
                            dragTarget = nearerStart ? .start : .end
                            dragOrigin = nearerStart ? trim.selection.lowerBound : trim.selection.upperBound
                        } else {
                            dragTarget = .position
                        }
                    }
                    let delta = drag.translation.width / width * trim.duration
                    switch dragTarget {
                    case .start: trim.move(.start, to: dragOrigin + delta)
                    case .end: trim.move(.end, to: dragOrigin + delta)
                    case .position: seek(to: (drag.location.x - inset) / width * trim.duration)
                    case nil: break
                    }
                }.onEnded { _ in dragTarget = nil })
        }
        .frame(height: 44)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
    }

    private func handle(_ edge: VoiceRecordingTrim.Edge, x: CGFloat) -> some View {
        let start = edge == .start
        let seconds = start ? trim.selection.lowerBound : trim.selection.upperBound
        return Capsule()
            .fill(theme.accent)
            .frame(width: 8, height: 26)
            .overlay { Capsule().fill(theme.composer.sendButtonIcon).frame(width: 2, height: 10) }
            .frame(width: 44, height: 44)
            .offset(x: x - 22)
            .accessibilityElement()
            .accessibilityLabel(start ? Text("Trim start") : Text("Trim end"))
            .accessibilityValue(time(seconds))
            .accessibilityAdjustableAction { direction in
                trim.move(edge, to: seconds + (direction == .increment ? 0.1 : -0.1))
            }
    }

    private func seek(to seconds: Double) {
        let offset = max(0, min(duration, seconds - trim.selection.lowerBound))
        guard let url = trim.playbackFile else {
            pendingSeek = offset
            return
        }
        do { try playback.seek(offset / duration, in: url, messageID: nil) } catch {
            recording.error = error.localizedDescription
        }
    }
}
