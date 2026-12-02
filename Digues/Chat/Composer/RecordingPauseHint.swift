import SwiftUI

struct RecordingPauseHint: View {
    var body: some View {
        Text("Pause to trim or replay.")
            .font(DiguesFont(size: 14))
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(white: 0.1))
                    .overlay(alignment: .trailing) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color(white: 0.1))
                            .frame(width: 8, height: 8)
                            .rotationEffect(.degrees(45))
                            .offset(x: 3)
                    }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 240, alignment: .trailing)
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
