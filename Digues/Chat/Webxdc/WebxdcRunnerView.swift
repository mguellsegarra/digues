import SwiftUI

/// What the runner's chrome shows; the controller updates it as core or the page changes things.
@MainActor @Observable final class WebxdcRunnerModel {
    var info: WebxdcInfo?
    var icon: UIImage?
    var headerBackground: Color?
    var headerForeground: Color?
    var preview: UIImage?
    var isLoaded = false
    let fallbackTitle: String
    let chatName: String

    init(info: WebxdcInfo?, icon: UIImage?, fallbackTitle: String, chatName: String) {
        self.info = info
        self.icon = icon
        self.fallbackTitle = fallbackTitle
        self.chatName = chatName
    }

    var title: String { info?.title ?? fallbackTitle }
}

/// Close, the app's name over its chat, and the more menu, on the sheet's own background.
struct WebxdcHeader: View {
    let model: WebxdcRunnerModel
    let minimize: () -> Void
    let close: () -> Void
    let reload: () -> Void
    let openSource: (URL) -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(model.title).font(DiguesTypography.navTitle).foregroundStyle(
                    model.headerForeground ?? theme.list.primaryText)
                Text(model.chatName).font(DiguesFont(size: 12)).foregroundStyle(
                    model.headerForeground?.opacity(0.7) ?? theme.list.secondaryText)
            }
            .lineLimit(1)
            .padding(.horizontal, 64)
            HStack {
                glass("xmark", label: "Close", action: close)
                Spacer()
                Menu {
                    Button("Minimize", systemImage: "chevron.down", action: minimize)
                    Button("Reload", systemImage: "arrow.clockwise", action: reload)
                    // The manifest is the sender's: only a web page, never another app's or Digues's own scheme.
                    if let url = model.info?.sourceCodeUrl.flatMap(URL.init(string:)),
                        url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http", url.host() != nil
                    {
                        Button("Source code", systemImage: "chevron.left.forwardslash.chevron.right") { openSource(url) }
                    }
                } label: {
                    icon("ellipsis")
                }
                .accessibilityLabel("More")
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 60)
        .background(model.headerBackground ?? theme.list.plainBackground)
    }

    private func glass(_ name: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(name) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(model.headerForeground ?? theme.list.primaryText)
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// Covers the page until it has painted, so the sheet never shows a blank or half-drawn web view.
struct WebxdcSplash: View {
    let model: WebxdcRunnerModel
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            WebxdcIcon(image: model.icon, name: model.title, size: 88)
            Text(model.title).font(DiguesFont(size: 20, weight: .semibold)).foregroundStyle(theme.list.primaryText).lineLimit(1)
            ProgressView().padding(.top, 4)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.list.plainBackground)
    }
}

/// An app icon: the rounded square the app ships, or its first letter until the icon is known.
struct WebxdcIcon: View {
    let image: UIImage?
    let name: String
    let size: CGFloat
    var isOutgoing = false
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
        let placeholderTint = isOutgoing ? Color.white : theme.list.secondaryText
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(String(name.first.map { String($0).uppercased() } ?? "")).font(
                    DiguesSystemFont.font(size: size * 0.45, weight: .semibold)
                )
                .foregroundStyle(placeholderTint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(placeholderTint.opacity(isOutgoing ? 0.22 : 0.15))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

/// The navigation stack ends above the minimized app, leaving its title reachable across chats and tabs.
struct WebxdcMinimizedBar: View {
    let runner: WebxdcViewController
    let dock: WebxdcDock
    @Environment(\.diguesTheme) private var theme

    @State private var confirmsClose = false

    var body: some View {
        ZStack(alignment: .leading) {
            Button {
                dock.expand()
            } label: {
                Text(
                    verbatim: dock.minimized.count == 1
                        ? runner.model.title : "\(runner.model.title)  +\(dock.minimized.count - 1)"
                )
                .font(DiguesTypography.navButtonPrimary)
                .lineLimit(1)
                .padding(.horizontal, 56)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Rectangle())
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10).onEnded { drag in
                    if drag.translation.height < -10, abs(drag.translation.width) < -drag.translation.height {
                        dock.expand()
                    }
                })
            Button {
                if dock.minimized.count > 1 { confirmsClose = true } else { dock.close(runner) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.chrome.navBarPrimaryText)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 25, topTrailingRadius: 25)
                .fill(theme.chrome.navBarBackground)
                .ignoresSafeArea(edges: .bottom)
        }
        .diguesAlert(isPresented: $confirmsClose) {
            [
                .cancel(),
                DiguesAlertAction("Close", style: .defaultDestructive) { dock.reset() },
            ]
        }
        .padding(.top, 6)
        .background(Color.black.ignoresSafeArea(edges: .bottom))
    }
}

struct WebxdcCards: View {
    let dock: WebxdcDock
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
                .onTapGesture { dock.showsCards = false }
            ScrollView {
                VStack(spacing: -72) {
                    ForEach(dock.minimized, id: \.self) { runner in
                        ZStack(alignment: .topLeading) {
                            Button {
                                dock.present(runner)
                            } label: {
                                VStack(spacing: 0) {
                                    HStack {
                                        WebxdcIcon(image: runner.model.icon, name: runner.model.title, size: 20)
                                        Text(runner.model.title).font(DiguesTypography.navButtonPrimary).lineLimit(1)
                                    }
                                    .padding(.horizontal, 56).frame(maxWidth: .infinity, minHeight: 56)
                                    Group {
                                        if let preview = runner.model.preview {
                                            Image(uiImage: preview).resizable().scaledToFill()
                                        } else {
                                            WebxdcIcon(image: runner.model.icon, name: runner.model.title, size: 64)
                                        }
                                    }
                                    .frame(maxWidth: .infinity).frame(height: 180, alignment: .top).clipped()
                                }
                            }
                            Button {
                                dock.close(runner)
                            } label: {
                                Image(systemName: "xmark").frame(width: 56, height: 56)
                            }
                            .accessibilityLabel("Close")
                        }
                        .buttonStyle(.plain)
                        .background(theme.list.plainBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 25))
                        .rotation3DEffect(.degrees(-8), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.35)
                        .shadow(radius: 6, y: -2)
                        .simultaneousGesture(
                            DragGesture().onEnded { value in
                                if value.translation.width < -80, -value.translation.width > abs(value.translation.height) {
                                    dock.close(runner)
                                }
                            })
                    }
                }
                .padding(16)
            }
            .safeAreaInset(edge: .bottom) {
                Button("Cancel") { dock.showsCards = false }.buttonStyle(.borderedProminent)
            }
        }
        .accessibilityAddTraits(.isModal)
    }
}

extension WebxdcStore {
    @concurrent static func decodeIcon(_ data: Data) async -> UIImage? {
        await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 240, height: 240))
    }
}
