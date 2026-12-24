import Chatmail
import SwiftUI

/// A received message as it arrived, before its links lost their tracking: removed parts highlighted, links tappable.
struct OriginalMessageSheet: View {
    let message: ChatMessage
    @Environment(\.dismiss) private var dismiss
    /// RootView's handler, read before this sheet replaces it: invites and fingerprints go to the app.
    @Environment(\.openURL) private var appOpenURL
    @Environment(\.diguesTheme) private var theme
    @State private var textHeight: CGFloat
    @State private var sheetHeight: CGFloat

    init(message: ChatMessage) {
        self.message = message
        // Opens near its final height; the measurements below settle the last points.
        let width = (UIApplication.shared.activeWindow?.bounds.width ?? 390) - 64
        let font = DiguesSystemFont.uiFont(size: DiguesTypography.messageBody().size)
        let text =
            (message.text as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                attributes: [.font: font], context: nil
            ).height.rounded(.up) + 32
        _textHeight = State(initialValue: text)
        // Padding, header, note and buttons around the text card.
        _sheetHeight = State(initialValue: min(text, 320) + 186)
    }

    /// Every link cleaning changed, in message order, each once.
    private var links: [URL] {
        var seen: Set<URL> = []
        let code = PastedLinkCleaner.codeRanges(message.text)
        return MessageLinks.matches(in: message.text).compactMap { match in
            guard !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                let range = Range(match.range, in: message.text)
            else { return nil }
            let link = String(message.text[range])
            let changed = PastedLinkCleaner.clean(link, filter: TrackingFilterStore.shared.filter) != link
            return changed && seen.insert(match.url).inserted ? match.url : nil
        }
    }

    private var original: AttributedString {
        var text = AttributedString(message.text)
        for match in MessageLinks.matches(in: message.text) where MessageLinks.isAllowedExternal(match.url) {
            guard let range = Range(match.range, in: message.text),
                let target = Range(range, in: text)
            else { continue }
            text[target].link = match.url
            text[target].foregroundColor = theme.accent
        }
        for range in PastedLinkCleaner.removedRanges(in: message.text, filter: TrackingFilterStore.shared.filter) {
            guard let target = Range(range, in: text) else { continue }
            text[target].backgroundColor = theme.accent.opacity(0.16)
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Text("Original Message").font(DiguesTypography.navTitle).foregroundStyle(theme.list.primaryText)
                HStack {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                        .labelStyle(.iconOnly).font(.body.weight(.semibold)).foregroundStyle(theme.list.primaryText)
                        .frame(width: 44, height: 44).contentShape(.circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                    Spacer()
                }
            }
            .padding(.bottom, 8)
            ScrollView {
                Text(original)
                    .font(DiguesTypography.messageBody())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        textHeight = $0
                    }
            }
            // As tall as the text up to a limit, so a short message leaves no gap and a long one scrolls.
            .frame(height: min(textHeight, 320))
            .scrollBounceBehavior(.basedOnSize)
            .background(theme.list.blockCardBackground, in: .rect(cornerRadius: 20))
            Text("Highlighted parts were removed on this device")
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.list.secondaryText)
                .padding(.horizontal, 16)
            HStack(spacing: 12) {
                Button {
                    MessageMarkup.copy(message.text)
                    dismiss()
                } label: {
                    capsule(Label("Copy", systemImage: "doc.on.doc"))
                }
                openButton
            }
            .buttonStyle(.pressDim)
            .padding(.top, 8)
        }
        .padding(16)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            sheetHeight = $0
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.list.blocksBackground)
        .environment(\.openURL, OpenURLAction { open($0) })
        .presentationDetents([.height(sheetHeight)])
    }

    private func capsule(_ label: Label<Text, Image>) -> some View {
        label.font(DiguesTypography.compactButton).foregroundStyle(theme.accent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(theme.list.blockCardBackground, in: .capsule)
    }

    /// One link opens directly; with several, the button lists them.
    @ViewBuilder private var openButton: some View {
        let label = capsule(Label("Open", systemImage: links.count > 1 ? "chevron.up.chevron.down" : "arrow.up.right"))
        if links.count > 1 {
            Menu {
                ForEach(links, id: \.self) { url in
                    Button {
                        _ = open(url)
                    } label: {
                        Text(verbatim: url.host() ?? url.absoluteString)
                        Text(verbatim: url.absoluteString)
                    }
                }
            } label: {
                label
            }
            .menuOrder(.fixed)
        } else if let url = links.first {
            Button {
                _ = open(url)
            } label: {
                label
            }
        }
    }

    /// The browser opens over the sheet: presenting from a sheet that is closing would fail.
    private func open(_ url: URL) -> OpenURLAction.Result {
        if DeepLink(url) != nil {
            // The app's handler may open a chat or a prompt, which this sheet would cover.
            dismiss()
            appOpenURL(url)
        } else if ["http", "https"].contains(url.scheme?.lowercased()) {
            SystemActions.openWeb(url)
        } else if MessageLinks.isAllowedExternal(url) {
            UIApplication.shared.open(url)
        } else {
            return .discarded
        }
        return .handled
    }
}
