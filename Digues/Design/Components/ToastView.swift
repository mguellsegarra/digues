import SwiftUI

/// Glass toast card used for transient confirmations over bars.
struct ToastView<Icon: View>: View {
    let title: LocalizedStringKey
    let subtitle: Text
    var subtitleLineLimit: Int? = nil
    @ViewBuilder let icon: () -> Icon
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            icon()
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DiguesFont(size: 15, weight: .semibold))
                subtitle
                    .font(DiguesFont(size: 15))
                    .lineLimit(subtitleLineLimit)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(theme.chrome.navBarPrimaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .diguesGlassCard(.panel, cornerRadius: 22)
    }
}
