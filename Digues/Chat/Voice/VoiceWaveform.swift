import SwiftUI

struct VoiceWaveform: View {
    let peaks: [Float]
    let fraction: Double
    let color: Color
    let inactive: Color

    var body: some View {
        Canvas { context, size in
            let count = max(1, Int(size.width / 4))
            for bar in 0..<count {
                let start = bar * peaks.count / count
                let end = min(peaks.count, max(start + 1, (bar + 1) * peaks.count / count))
                let peak = peaks[start..<end].max() ?? 0
                let height = max(2, CGFloat(peak) * 18)
                let rect = CGRect(x: CGFloat(bar * 4), y: (size.height - height), width: 2, height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1),
                    with: .color(
                        rect.midX <= size.width * fraction ? color : inactive))
            }
        }
    }
}
