import SwiftUI

struct RecordingBlob: View {
    nonisolated static let restingWaveRadius: CGFloat = 69
    nonisolated static let buttonRadius: CGFloat = 49.5

    let level: CGFloat
    let time: Double
    let bottomRoom: CGFloat?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var displayedLevel: CGFloat = 0
    @State private var waveTime: Double = 0

    var body: some View {
        let tint = theme.composer.sendButtonBackground
        let animates = !reducesMotion && PowerSaving.shared.allows(.interfaceEffects)
        let centerDiameter = 2 * Self.buttonRadius
        let entry = min(1, max(0, time / 0.35))
        let presence = 0.75 + 0.25 * entry * entry * (3 - 2 * entry)
        let restingDiameter = 2 * Self.restingWaveRadius
        let outerDiameter = (restingDiameter + (centerDiameter * 2.618 - restingDiameter) * displayedLevel) * presence

        ZStack {
            if animates {
                wave(diameter: outerDiameter, phase: waveTime, tint: tint.opacity(0.15), glassOpacity: 0.35)
                wave(
                    diameter: sqrt(centerDiameter * outerDiameter),
                    phase: 7 - waveTime * 0.87, tint: tint.opacity(0.30), glassOpacity: 0.55)
            }
            Color.clear
                .frame(width: centerDiameter, height: centerDiameter)
                .glassEffect(.clear.tint(tint.opacity(0.35)), in: Circle())
                .overlay { Circle().fill(tint.opacity(colorScheme == .dark ? 0.82 : 0.685)) }
        }
        .frame(width: 280, height: 280)
        .onChange(of: time) { previous, current in
            guard animates else { return }
            let delta = max(0, current - previous)
            let gain = 1 - exp(-delta / 0.16)
            withAnimation(.linear(duration: min(delta, 0.05))) {
                displayedLevel += (min(1, max(0, level)) - displayedLevel) * gain
                waveTime += delta * (0.9 + 3.1 * displayedLevel)
            }
        }
        .accessibilityHidden(true)
    }

    private func wave(diameter: CGFloat, phase: Double, tint: Color, glassOpacity: Double) -> some View {
        let contour = RecordingWave(phase: phase)
        return Color.clear
            .frame(width: diameter, height: diameter)
            .glassEffect(.clear, in: contour)
            .opacity(glassOpacity)
            .overlay { contour.fill(tint) }
            .offset(y: bottomRoom.map { min(0, $0 - diameter / 2) } ?? 0)
    }
}

private struct RecordingWave: Shape {
    var phase: Double
    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let points = (0..<8).map { index in
            let angle = Double(index) * .pi / 4
            let drift = phase * (1.7 + 0.35 * cos(2 * angle)) + Double(index) * 2.4
            let bend = angle + 0.065 * sin(drift + phase)
            let length = radius * (0.95 + 0.04 * sin(drift) + 0.01 * cos(1.3 * phase - angle))
            return SIMD2(rect.midX + cos(bend) * length, rect.midY + sin(bend) * length)
        }
        func point(_ vector: SIMD2<Double>) -> CGPoint { CGPoint(x: vector.x, y: vector.y) }
        return Path { path in
            path.move(to: point(points[0]))
            for i in points.indices {
                let a = points[i]
                let b = points[(i + 1) % 8]
                let outgoing = a + (b - points[(i + 7) % 8]) / 6
                let incoming = b - (points[(i + 2) % 8] - a) / 6
                path.addCurve(to: point(b), control1: point(outgoing), control2: point(incoming))
            }
            path.closeSubpath()
        }
    }
}
