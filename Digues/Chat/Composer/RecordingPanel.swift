import SwiftUI

struct RecordingPanel: View {
    let recording: VoiceRecording
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }
    @State private var envelope: VoiceEnvelope?

    var body: some View {
        HStack(spacing: 8) {
            if recording.phase == .preview || recording.phase == .sending {
                Button {
                    recording.discard()
                } label: {
                    Image(systemName: "trash").foregroundStyle(.red)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Discard voice message")
                VoicePlayerRow(
                    file: recording.file, envelope: envelope, duration: recording.elapsed,
                    tint: theme.accent, secondary: .secondary, buttonDiameter: 34
                )
                .task(id: recording.file) {
                    if let file = recording.file { envelope = try? await VoiceWaveforms.shared.envelope(file) }
                }
            } else {
                ZStack {
                    HStack(spacing: 8) {
                        Circle().fill(Color(hex: 0xFF2D55))
                            .frame(width: 10, height: 10)
                            .opacity(reduceMotion ? 1 : 0.65 + 0.35 * cos(recording.elapsed * 5))
                        Text(
                            String(
                                format: "%@,%02d", BubbleFormat.duration(seconds: recording.elapsed),
                                Int(recording.elapsed * 100) % 100)
                        )
                        // 15pt camera face: proportional glyphs, fixed-width digits (not SF Mono).
                        .font(.system(size: 15).monospacedDigit())
                    }
                    .padding(.leading, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if recording.phase == .locked {
                        Button("Cancel") { recording.discard() }
                            .font(.system(size: 16))
                            .foregroundStyle(theme.accent)
                            .frame(minHeight: 40)
                            .offset(x: 15)
                            .transition(.offset(y: 22).combined(with: .scale(scale: 0.25)).combined(with: .opacity))
                    } else {
                        cancelHint
                            .offset(x: 15 + recording.slide.width * 0.35)
                            .opacity(max(0, 1 + recording.slide.width / 90))
                    }
                }
            }
        }
        .frame(minHeight: 40)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: recording.phase == .locked)
        .buttonStyle(.plain)
    }

    private var cancelHint: some View {
        let hint = HStack(spacing: 6) {
            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
            Text("Slide to cancel").font(.system(size: 17))
        }
        return hint.foregroundStyle(.secondary).overlay {
            if !reduceMotion {
                GeometryReader { geometry in
                    let phase = recording.elapsed.truncatingRemainder(dividingBy: 2) / 2
                    LinearGradient(
                        colors: [.clear, theme.composer.inputText.opacity(0.7), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: 32)
                    .offset(x: -32 + (geometry.size.width + 32) * phase)
                }.mask(hint)
            }
        }
    }
}

struct RecordingLock: View {
    var distance: CGFloat
    private var progress: CGFloat { min(1, abs(distance) / 105) }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 16))
            Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold)).opacity(1 - progress)
        }
        .frame(width: 40, height: 72 - 32 * progress)
        .diguesGlassPill()
        .offset(y: -122 + 16 * progress)
        .accessibilityHidden(true)
    }
}

struct RecordingBlob: View {
    let level: CGFloat
    let time: Double
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let core = 220 * 0.45 / 2
            let color = theme.composer.sendButtonBackground
            if !reduceMotion {
                let outer = 110 * 0.627 + (core * 2.618 - 110 * 0.627) * level
                for (radius, phase, opacity) in [(outer, time, 0.35), (sqrt(core * outer), -time, 0.55)] {
                    var path = Path()
                    for segment in 0...96 {
                        let angle = Double(segment) * .pi / 48
                        let wave = 1 + 0.035 * sin(3 * angle + phase) + 0.015 * sin(5 * angle - 2 * phase)
                        let point = CGPoint(
                            x: center.x + cos(angle) * radius * wave,
                            y: center.y + sin(angle) * radius * wave)
                        if segment == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    path.closeSubpath()
                    context.fill(path, with: .color(color.opacity(opacity)))
                }
            }
            context.fill(
                Path(
                    ellipseIn: CGRect(
                        x: center.x - core, y: center.y - core,
                        width: core * 2, height: core * 2)), with: .color(color))
        }
        .frame(width: 280, height: 280)
        .accessibilityHidden(true)
    }
}
