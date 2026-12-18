import SwiftUI

/// Glass toast card used for transient confirmations over bars.
struct ToastView<Icon: View>: View {
    let title: LocalizedStringKey?
    let subtitle: Text
    var subtitleLineLimit: Int? = nil
    @ViewBuilder let icon: () -> Icon
    @Environment(\.diguesTheme) private var theme

    init(title: LocalizedStringKey, subtitle: Text, subtitleLineLimit: Int? = nil, @ViewBuilder icon: @escaping () -> Icon) {
        self.title = title
        self.subtitle = subtitle
        self.subtitleLineLimit = subtitleLineLimit
        self.icon = icon
    }

    init(message: Text, lineLimit: Int? = 2, @ViewBuilder icon: @escaping () -> Icon) {
        self.title = nil
        self.subtitle = message
        self.subtitleLineLimit = lineLimit
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 12) {
            icon()
            VStack(alignment: .leading, spacing: 1) {
                if let title {
                    Text(title)
                        .font(DiguesFont(size: 15, weight: .semibold))
                }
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
