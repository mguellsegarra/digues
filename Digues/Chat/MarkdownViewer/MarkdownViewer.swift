import Chatmail
import SwiftUI
import UIKit

/// Presents the full-screen native Markdown viewer without adding modifiers to `ChatScreenContent.body`.
@MainActor enum MarkdownViewerPresenter {
    private static var loadTask: Task<Void, Never>?
    private static weak var activeHost: MarkdownViewerHostController?
    private static var isPresenting = false

    /// Loads a `.md` file off the main actor and presents the viewer; calls `onFallback` if unreadable or over the cap.
    static func presentFile(
        url: URL, title: String, theme: DiguesTheme, onFallback: @escaping () -> Void
    ) {
        guard activeHost == nil, !isPresenting else { return }
        loadTask?.cancel()
        loadTask = Task {
            let parsed: MarkdownDocument? = await loadAndParse(url: url)
            guard !Task.isCancelled else { return }
            guard let document = parsed else {
                onFallback()
                return
            }
            present(
                document: document, title: title, fileURL: url, theme: theme, onQuickLook: onFallback)
        }
    }

    /// Parses and presents a chat message's text in the full-screen Markdown viewer.
    static func presentMessage(text: String, title: String, theme: DiguesTheme) {
        guard activeHost == nil, !isPresenting else { return }
        loadTask?.cancel()
        loadTask = Task {
            let document = await parseText(text)
            guard !Task.isCancelled else { return }
            present(document: document, title: title, fileURL: nil, theme: theme, onQuickLook: nil)
        }
    }

    @concurrent private static func loadAndParse(url: URL) async -> MarkdownDocument? {
        guard let text = await MarkdownDocument.loadFile(at: url) else { return nil }
        return MarkdownDocument.parse(text)
    }

    @concurrent private static func parseText(_ text: String) async -> MarkdownDocument {
        MarkdownDocument.parse(text)
    }

    private static func present(
        document: MarkdownDocument, title: String, fileURL: URL?, theme: DiguesTheme, onQuickLook: (() -> Void)?
    ) {
        guard activeHost == nil, !isPresenting else { return }
        guard let top = UIApplication.shared.topViewController else { return }
        if top is MarkdownViewerHostController { return }
        UIApplication.shared.dismissKeyboard()

        let controller = MarkdownViewerHostController(
            document: document, title: title, fileURL: fileURL, theme: theme, onQuickLook: onQuickLook)
        controller.modalPresentationStyle = .fullScreen
        controller.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        activeHost = controller
        isPresenting = true
        top.present(controller, animated: true) {
            isPresenting = false
        }
    }
}

/// Hosting wrapper so `MarkdownViewerPresenter` can detect an already-presented viewer and dismiss cleanly.
private final class MarkdownViewerHostController: UIHostingController<AnyView> {
    init(
        document: MarkdownDocument, title: String, fileURL: URL?, theme: DiguesTheme, onQuickLook: (() -> Void)?
    ) {
        super.init(rootView: AnyView(EmptyView()))
        rootView = AnyView(
            MarkdownViewerView(
                document: document,
                title: title,
                fileURL: fileURL,
                onDismiss: { [weak self] in self?.dismiss(animated: true) },
                onQuickLook: onQuickLook.map { fallback in
                    { [weak self] in
                        self?.dismiss(animated: true) { fallback() }
                    }
                }
            )
            .environment(\.diguesTheme, theme)
        )
        view.backgroundColor = UIColor(theme.list.plainBackground)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Main Viewer

private struct MarkdownViewerView: View {
    let document: MarkdownDocument
    let title: String
    let fileURL: URL?
    let onDismiss: () -> Void
    let onQuickLook: (() -> Void)?

    @Environment(\.diguesTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsRaw = false
    @State private var copiedDocument = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var showsOutline = false
    @State private var isSearching = false
    @State private var searchQuery = ""
    @State private var scrollTargetId: Int?
    @State private var revealedSpoilers = false
    @State private var pendingExternalURL: URL?
    @FocusState private var searchFocused: Bool

    private var baseSize: CGFloat { DiguesTypography.messageBody().pointSize(for: dynamicTypeSize) }
    private var textColor: Color { theme.list.primaryText }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if showsRaw {
                            rawContent
                        } else {
                            renderedContent
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(theme.list.plainBackground)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if isSearching {
                        searchBar
                    }
                }
                .onChange(of: scrollTargetId) { _, target in
                    guard let target else { return }
                    Task { @MainActor in
                        await Task.yield()
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(target, anchor: .top)
                        }
                        scrollTargetId = nil
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
        }
        .environment(\.openURL, OpenURLAction { handleURL($0) })
        .sheet(isPresented: $showsOutline) {
            MarkdownOutlineSheet(headings: document.headings) { headingId in
                showsOutline = false
                if showsRaw { showsRaw = false }
                scrollTargetId = headingId
            }
            .environment(\.diguesTheme, theme)
            .presentationDetents([.medium, .large])
        }
        .alert(
            Text("Open Link?"),
            isPresented: Binding(
                get: { pendingExternalURL != nil },
                set: { if !$0 { pendingExternalURL = nil } }
            ),
            presenting: pendingExternalURL
        ) { url in
            Button("Open") { openExternalURL(url) }
            Button("Cancel", role: .cancel) {}
        } message: { url in
            Text(verbatim: url.absoluteString)
        }
        .onDisappear { copyResetTask?.cancel() }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.list.secondaryText)
                TextField("Find in Document", text: $searchQuery)
                    .font(DiguesSystemFont.font(size: 15))
                    .foregroundStyle(textColor)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(theme.list.secondaryText)
                    }
                    .accessibilityLabel(Text("Clear"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(theme.chrome.searchInputFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button("Done") {
                searchFocused = false
                searchQuery = ""
                withAnimation(.easeInOut(duration: 0.18)) { isSearching = false }
            }
            .font(DiguesSystemFont.font(size: 15, weight: .semibold))
            .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(theme.list.plainBackground)
        .onAppear { searchFocused = true }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark", role: .close, action: onDismiss)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                copyText(document.source)
            } label: {
                Image(systemName: copiedDocument ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(copiedDocument ? Text("Copied") : Text("Copy Markdown"))

            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showsRaw.toggle() }
            } label: {
                Image(systemName: showsRaw ? "doc.richtext" : "doc.plaintext")
            }
            .accessibilityLabel(showsRaw ? Text("Show Formatted") : Text("Show Raw Markdown"))

            Menu {
                if document.headings.count >= 2 {
                    Button {
                        showsOutline = true
                    } label: {
                        Label("Outline", systemImage: "list.bullet.indent")
                    }
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { isSearching = true }
                } label: {
                    Label("Find in Document", systemImage: "magnifyingglass")
                }
                Divider()
                Button {
                    copyText(document.source)
                } label: {
                    Label("Copy Markdown", systemImage: "doc.on.doc")
                }
                Button {
                    copyText(document.plainText)
                } label: {
                    Label("Copy Plain Text", systemImage: "text.alignleft")
                }
                Divider()
                Button {
                    shareDocument()
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                if let onQuickLook {
                    Button {
                        onQuickLook()
                    } label: {
                        Label("Open in Quick Look", systemImage: "eye")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(Text("More Options"))
        }
    }

    private var renderedContent: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if !document.frontmatter.isEmpty {
                MarkdownFrontmatterCard(entries: document.frontmatter)
                    .padding(.bottom, 4)
            }
            ForEach(Array(document.blocks.enumerated()), id: \.element.id) { index, block in
                MarkdownBlockView(
                    block: block,
                    isFirst: index == 0 && document.frontmatter.isEmpty,
                    baseSize: baseSize,
                    searchQuery: searchQuery,
                    revealedSpoilers: $revealedSpoilers
                )
                .id(block.id)
            }
        }
    }

    private var rawContent: some View {
        let attributed = AttributedString(document.source).markingSearch(searchQuery)
        return Group {
            if searchQuery.isEmpty {
                Text(document.source)
            } else {
                attributed.textRenderer(SearchMatchRenderer(isDark: theme.isDark))
            }
        }
        .font(.system(size: max(13, (baseSize * 0.86).rounded()), design: .monospaced))
        .foregroundStyle(textColor)
        .lineSpacing(4)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func handleURL(_ url: URL) -> OpenURLAction.Result {
        if let action = MessageTextAction(url) {
            switch action {
            case .copy(let text):
                copyText(text)
                return .handled
            case .confirm(let target):
                pendingExternalURL = target
                return .handled
            case .mention, .command:
                return .discarded
            }
        }
        if openExternalURL(url) { return .handled }
        return .discarded
    }

    @discardableResult
    private func openExternalURL(_ url: URL) -> Bool {
        if ["http", "https"].contains(url.scheme?.lowercased()) {
            SystemActions.openWeb(url)
            return true
        }
        if MessageLinks.isAllowedExternal(url) {
            UIApplication.shared.open(url)
            return true
        }
        return false
    }

    private func copyText(_ text: String) {
        UIPasteboard.general.string = text
        DiguesHaptics.tap()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
        withAnimation(.easeOut(duration: 0.15)) { copiedDocument = true }
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            withAnimation(.easeOut(duration: 0.25)) { copiedDocument = false }
        }
    }

    private func shareDocument() {
        let items: [Any]
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            items = [fileURL]
        } else {
            items = [document.source]
        }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        guard let presenter = UIApplication.shared.topViewController else { return }
        activity.popoverPresentationController?.sourceView = presenter.view
        presenter.present(activity, animated: true)
    }
}

// MARK: - Block Views

private struct MarkdownBlockView: View {
    let block: MarkdownDocument.Block
    let isFirst: Bool
    let baseSize: CGFloat
    let searchQuery: String
    @Binding var revealedSpoilers: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    private var textColor: Color { theme.list.primaryText }

    var body: some View {
        switch block {
        case .heading(_, let level, let inline):
            MarkdownHeadingView(
                level: level,
                inline: inline,
                isFirst: isFirst,
                baseSize: baseSize,
                searchQuery: searchQuery,
                revealedSpoilers: $revealedSpoilers)
        case .paragraph(_, let inline):
            MarkdownInlineText(
                inline: inline,
                baseSize: baseSize,
                textColor: textColor,
                linkColor: theme.accent,
                searchQuery: searchQuery,
                revealed: $revealedSpoilers
            )
            .textSelection(.enabled)
        case .quote(_, let inline):
            MarkdownInlineText(
                inline: inline,
                baseSize: max(14, baseSize - 0.5),
                textColor: textColor.opacity(0.9),
                linkColor: theme.accent,
                searchQuery: searchQuery,
                revealed: $revealedSpoilers
            )
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.accent.opacity(theme.isDark ? 0.12 : 0.07))
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(theme.accent)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                    .padding(.leading, 4)
            }
        case .code(_, let language, let code, let highlights):
            MarkdownCodeCard(
                language: language, code: code, highlights: highlights, baseSize: baseSize, searchQuery: searchQuery)
        case .table(_, let table):
            MarkdownTableCard(
                table: table, baseSize: baseSize, searchQuery: searchQuery, revealedSpoilers: $revealedSpoilers)
        case .divider:
            textColor.opacity(0.16)
                .frame(height: hairline)
                .padding(.vertical, 6)
                .accessibilityHidden(true)
        case .list(_, let items):
            MarkdownListCard(
                items: items, baseSize: baseSize, searchQuery: searchQuery, revealedSpoilers: $revealedSpoilers)
        }
    }
}

private struct MarkdownHeadingView: View {
    let level: Int
    let inline: MessageMarkup.Inline
    let isFirst: Bool
    let baseSize: CGFloat
    let searchQuery: String
    @Binding var revealedSpoilers: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    private var fontSize: CGFloat {
        switch level {
        case 1: (baseSize * 1.6).rounded()
        case 2: (baseSize * 1.35).rounded()
        case 3: (baseSize * 1.16).rounded()
        case 4: (baseSize * 1.04).rounded()
        default: baseSize
        }
    }

    private var weight: Font.Weight { level <= 2 ? .bold : .semibold }
    private var topPadding: CGFloat {
        guard !isFirst else { return 0 }
        return level <= 2 ? 16 : 10
    }
    private var foreground: Color { level >= 5 ? theme.list.secondaryText : theme.list.primaryText }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MarkdownInlineText(
                inline: inline,
                baseSize: fontSize,
                weight: weight,
                textColor: foreground,
                linkColor: theme.accent,
                searchQuery: searchQuery,
                revealed: $revealedSpoilers
            )
            .textSelection(.enabled)
            if level <= 2 {
                theme.list.primaryText.opacity(0.12)
                    .frame(height: hairline)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, topPadding)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Code block card with a language header, one-tap Copy button, horizontal scroll, and syntax highlighting.
private struct MarkdownCodeCard: View {
    let language: String?
    let code: String
    let highlights: Bool
    let baseSize: CGFloat
    let searchQuery: String
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var codeFontSize: CGFloat { max(12.5, (baseSize * 0.84).rounded()) }
    private var surface: Color { theme.isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.04) }
    private var headerSurface: Color { theme.isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03) }
    private var border: Color { theme.list.primaryText.opacity(0.12) }

    private var displayLanguage: String {
        guard let language, !language.isEmpty else { return String(localized: "Code") }
        let lower = language.lowercased()
        switch lower {
        case "js": return "JavaScript"
        case "ts": return "TypeScript"
        case "tsx": return "TSX"
        case "jsx": return "JSX"
        case "py": return "Python"
        case "rb": return "Ruby"
        case "sh", "zsh": return "Shell"
        case "yml": return "YAML"
        case "json", "html", "css", "sql", "xml", "yaml", "toml", "csv", "http", "php", "objc":
            return lower.uppercased()
        default:
            return language.prefix(1).uppercased() + language.dropFirst()
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(displayLanguage)
                    .font(DiguesSystemFont.font(size: 12, weight: .semibold))
                    .foregroundStyle(theme.list.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(action: copy) {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(copied ? "Copied" : "Copy")
                            .font(DiguesSystemFont.font(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(copied ? theme.accent : theme.list.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(copied ? theme.accent.opacity(0.14) : theme.list.primaryText.opacity(0.06))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressDim)
                .accessibilityLabel(copied ? Text("Copied") : Text("Copy Code"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(headerSurface)

            border.frame(height: hairline)

            ScrollView(.horizontal, showsIndicators: true) {
                highlighted.markingSearch(searchQuery)
                    .textRenderer(SearchMatchRenderer(isDark: theme.isDark))
                    .font(.system(size: codeFontSize, design: .monospaced))
                    .foregroundStyle(theme.list.primaryText)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(minWidth: 0, alignment: .leading)
            }
        }
        .background(surface)
        .clipShape(shape)
        .overlay { shape.strokeBorder(border, lineWidth: hairline) }
        .onDisappear { resetTask?.cancel() }
    }

    private func copy() {
        UIPasteboard.general.string = code
        DiguesHaptics.tap()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            withAnimation(.easeOut(duration: 0.25)) { copied = false }
        }
    }

    private var highlighted: AttributedString {
        var string = AttributedString(code)
        guard highlights else { return string }
        let palette = theme.isDark ? CodeHighlighter.Palette.dark : .light
        for (range, token) in CodeHighlighter.tokens(in: code, language: language) {
            guard let swiftRange = Range(range, in: code),
                let lower = AttributedString.Index(swiftRange.lowerBound, within: string),
                let upper = AttributedString.Index(swiftRange.upperBound, within: string)
            else { continue }
            string[lower..<upper].foregroundColor = palette.colors[token]
            if token == .comment {
                string[lower..<upper].font = .system(size: codeFontSize, design: .monospaced).italic()
            }
        }
        return string
    }
}

/// Horizontally scrollable Markdown table with one-tap TSV copy and full-screen zoom viewer.
private struct MarkdownTableCard: View {
    let table: MessageMarkup.Table
    let baseSize: CGFloat
    let searchQuery: String
    @Binding var revealedSpoilers: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.openURL) private var openURL
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var surface: Color { theme.isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.03) }
    private var border: Color { theme.list.primaryText.opacity(0.14) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(table.rows.count) rows")
                    .font(DiguesSystemFont.font(size: 12, weight: .semibold))
                    .foregroundStyle(theme.list.secondaryText)
                Spacer(minLength: 8)
                Button(action: copyTable) {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(copied ? "Copied" : "Copy")
                            .font(DiguesSystemFont.font(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(copied ? theme.accent : theme.list.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(copied ? theme.accent.opacity(0.14) : theme.list.primaryText.opacity(0.06))
                    )
                }
                .buttonStyle(.pressDim)
                .accessibilityLabel(copied ? Text("Copied") : Text("Copy Table"))

                Button {
                    MessageTableViewer.present(table, base: baseSize, theme: theme, openURL: openURL)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.list.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(theme.list.primaryText.opacity(0.06)))
                }
                .buttonStyle(.pressDim)
                .accessibilityLabel(Text("Show Table"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(surface)

            border.frame(height: hairline)

            ScrollView(.horizontal, showsIndicators: true) {
                MessageTableView(
                    table: table,
                    base: baseSize,
                    textColor: theme.list.primaryText,
                    linkColor: theme.accent,
                    revealed: $revealedSpoilers,
                    expands: false
                )
                .environment(\.historySearchQuery, searchQuery)
                .padding(10)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(border, lineWidth: hairline) }
        .onDisappear { resetTask?.cancel() }
    }

    private func copyTable() {
        UIPasteboard.general.string =
            ([table.header] + table.rows).map { $0.map(\.text).joined(separator: "\t") }.joined(separator: "\n")
        DiguesHaptics.tap()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            withAnimation(.easeOut(duration: 0.25)) { copied = false }
        }
    }
}

/// Lists with crisp hanging indents and native SF Symbol checkboxes for task lists.
private struct MarkdownListCard: View {
    private struct Row: Identifiable {
        let id: Int
        let item: MessageMarkup.ListItem
        let indent: CGFloat
        let marker: CGFloat
        let gap: CGFloat
    }

    let items: [MessageMarkup.ListItem]
    let baseSize: CGFloat
    let searchQuery: String
    @Binding var revealedSpoilers: Bool
    @Environment(\.diguesTheme) private var theme

    private var rows: [Row] {
        let layout = MessageListView.layout(items, base: baseSize)
        return zip(items, layout).enumerated().map { index, pair in
            Row(id: index, item: pair.0, indent: pair.1.indent, marker: pair.1.marker, gap: pair.1.gap)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: max(8, row.gap)) {
                    markerView(row.item.marker, width: row.marker)
                    MarkdownInlineText(
                        inline: row.item.content,
                        baseSize: baseSize,
                        textColor: theme.list.primaryText,
                        linkColor: theme.accent,
                        searchQuery: searchQuery,
                        revealed: $revealedSpoilers
                    )
                    .textSelection(.enabled)
                }
                .padding(.leading, row.indent)
            }
        }
    }

    @ViewBuilder private func markerView(_ marker: MessageMarkup.ListItem.Marker, width: CGFloat) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•")
                .font(DiguesSystemFont.font(size: baseSize, weight: .semibold))
                .foregroundStyle(theme.list.secondaryText)
                .frame(width: max(width, 14), alignment: .leading)
                .accessibilityHidden(true)
        case .ordered(let number):
            Text(verbatim: "\(number).")
                .font(DiguesSystemFont.font(size: baseSize, monospacedDigit: true))
                .foregroundStyle(theme.list.secondaryText)
                .frame(width: max(width, 20), alignment: .trailing)
        case .task(let checked):
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.system(size: max(14, baseSize - 1), weight: .medium))
                .foregroundStyle(checked ? theme.accent : theme.list.secondaryText)
                .frame(width: max(width, 18), alignment: .leading)
                .accessibilityLabel(checked ? Text("Completed") : Text("Not completed"))
        }
    }
}

private struct MarkdownFrontmatterCard: View {
    let entries: [MarkdownDocument.FrontmatterEntry]
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: entry.key)
                        .font(DiguesSystemFont.font(size: 13, weight: .semibold))
                        .foregroundStyle(theme.list.secondaryText)
                    Text(verbatim: entry.value)
                        .font(DiguesSystemFont.font(size: 13))
                        .foregroundStyle(theme.list.primaryText)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(theme.isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.03))
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.list.primaryText.opacity(0.1), lineWidth: hairline) }
    }
}

// MARK: - Inline Text

/// Inline formatted Markdown text for the reader: styled spans, inline code tint, hidden spoilers, confirmed links, and search highlights.
private struct MarkdownInlineText: View {
    let inline: MessageMarkup.Inline
    let baseSize: CGFloat
    var weight: Font.Weight = .regular
    let textColor: Color
    let linkColor: Color
    let searchQuery: String
    @Binding var revealed: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    var body: some View {
        let content = renderedText()
            .font(Font.system(size: baseSize, weight: weight))
            .foregroundStyle(textColor)
            .lineSpacing(4.5)
            .fixedSize(horizontal: false, vertical: true)
        if inline.hasSpoiler {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: revealed || reduceMotion)) { timeline in
                content.textRenderer(
                    SpoilerRenderer(
                        progress: revealed ? 1 : 0,
                        time: timeline.date.timeIntervalSinceReferenceDate,
                        dust: textColor,
                        search: searchQuery.isEmpty ? nil : SearchMatchRenderer(isDark: theme.isDark)))
            }
            .gesture(
                TapGesture().onEnded {
                    withAnimation(.easeOut(duration: 0.4)) { revealed = true }
                }, isEnabled: !revealed
            )
            .accessibilityAction(named: "Reveal Spoiler") { revealed = true }
        } else if !searchQuery.isEmpty {
            content.textRenderer(SearchMatchRenderer(isDark: theme.isDark))
        } else {
            content
        }
    }

    private func renderedText() -> Text {
        let source = inline.text as NSString
        guard inline.hasSpoiler else {
            let styled = inline.runs.reduce(into: AttributedString()) { result, run in
                result += piece(run, source: source, hidden: false)
            }
            return searchQuery.isEmpty ? Text(styled) : styled.markingSearch(searchQuery)
        }
        let hiding = !revealed
        return inline.runs.reduce(Text(verbatim: "")) { result, run in
            let isSpoiler = run.style.contains(.spoiler)
            let styled = piece(run, source: source, hidden: isSpoiler && hiding)
            let text = isSpoiler && hiding ? Text(styled) : styled.markingSearch(searchQuery)
            return Text("\(result)\(isSpoiler ? text.customAttribute(SpoilerMark()) : text)")
        }
    }

    private func piece(_ run: MessageMarkup.Run, source: NSString, hidden: Bool) -> AttributedString {
        let raw = source.substring(with: run.range)
        var piece = AttributedString(raw)
        let isBold = run.style.contains(.bold) || weight == .bold || weight == .semibold
        let resolvedWeight: Font.Weight = run.style.contains(.bold) ? .bold : weight
        if run.style.contains(.code) {
            var font = Font.system(size: max(12, (baseSize * 0.88).rounded()), weight: resolvedWeight, design: .monospaced)
            if run.style.contains(.italic) { font = font.italic() }
            piece.font = font
            piece.backgroundColor = textColor.opacity(theme.isDark ? 0.14 : 0.08)
        } else if !run.style.isEmpty {
            var font = Font.system(
                size: baseSize,
                weight: isBold && run.style.contains(.italic) ? .semibold : resolvedWeight)
            if run.style.contains(.italic) { font = font.italic() }
            piece.font = font
        }
        if run.style.contains(.strike) { piece.strikethroughStyle = .single }
        guard !hidden else { return piece }
        if let link = run.link, !run.style.contains(.code) {
            piece.link = run.hidesURL ? MessageTextAction.url(confirming: link) : link
            piece.foregroundColor = linkColor
            piece.underlineStyle = .single
        }
        return piece
    }
}

// MARK: - Outline Sheet

private struct MarkdownOutlineSheet: View {
    let headings: [MarkdownDocument.Heading]
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    private var minLevel: Int { headings.map(\.level).min() ?? 1 }

    var body: some View {
        NavigationStack {
            List {
                ForEach(headings) { heading in
                    Button {
                        onSelect(heading.id)
                    } label: {
                        Text(verbatim: heading.plainTitle)
                            .font(
                                DiguesSystemFont.font(
                                    size: heading.level <= minLevel ? 16 : 15,
                                    weight: heading.level <= minLevel ? .semibold : .regular)
                            )
                            .foregroundStyle(
                                heading.level <= minLevel + 1 ? theme.list.primaryText : theme.list.secondaryText
                            )
                            .padding(.leading, CGFloat(max(0, heading.level - minLevel)) * 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .listRowBackground(theme.list.blockCardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .navigationTitle("Outline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
        }
    }
}
