import Chatmail
import SwiftUI

struct ChatSearchResults: View {
    let client: any CoreClient
    let accountId: Int
    let search: ChatSearch
    let insets: EdgeInsets
    let select: (Int) -> Void
    @Environment(\.diguesTheme) private var theme
    @State private var position: ScrollPosition

    init(client: any CoreClient, accountId: Int, search: ChatSearch, insets: EdgeInsets, select: @escaping (Int) -> Void) {
        self.client = client
        self.accountId = accountId
        self.search = search
        self.insets = insets
        self.select = select
        _position = State(
            initialValue: search.listScrollY > 0 ? ScrollPosition(y: search.listScrollY) : ScrollPosition(edge: .top))
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(search.listMessages) { message in
                    Button {
                        if let index = search.ids.firstIndex(of: message.id) { select(index) }
                    } label: {
                        row(message)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(search.selected == message.id ? .isSelected : [])
                    .overlay(alignment: .bottom) {
                        Divider().padding(.leading, DiguesMetrics.ChatList.separatorLeadingInset)
                    }
                }
                if let error = search.pageError {
                    VStack(spacing: 8) {
                        Text(error).font(DiguesTypography.listSectionFooter)
                        Button("Retry", action: search.retryPage)
                    }
                    .frame(maxWidth: .infinity)
                } else if search.isCurrent, search.cursor < search.ids.count, search.listReady {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .task(id: Page(start: search.cursor, retry: search.pageRetry)) {
                            await search.loadPage(client, accountId: accountId)
                        }
                }
            }
        }
        .contentMargins(.top, insets.top, for: .scrollContent)
        .contentMargins(.bottom, insets.bottom, for: .scrollContent)
        .contentMargins(.leading, insets.leading, for: .scrollContent)
        .contentMargins(.trailing, insets.trailing, for: .scrollContent)
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentOffset.y + $0.contentInsets.top
        } action: { _, y in
            if search.showsList { search.listScrollY = max(0, y) }
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if search.isCurrent, search.ids.isEmpty, search.error == nil {
                ContentUnavailableView.search(text: search.filter.query)
            }
        }
        .background { theme.list.plainBackground.ignoresSafeArea() }
        .task(id: Page(start: search.cursor, retry: search.pageRetry)) {
            if !search.listReady { await search.loadPage(client, accountId: accountId) }
        }
    }

    private func row(_ message: ChatMessage) -> some View {
        let name = message.overrideSenderName ?? message.sender.displayName
        let shown =
            PastedLinkCleaner.cleanedReceived(message, enabled: UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey))
            ?? message.text
        let fallback =
            BubbleContentKind(message) == .media
            ? (message.kindName ?? message.fileName ?? "")
            : (message.stickerSummary() ?? message.fileName ?? message.kindName ?? "")
        let text = shown.isEmpty ? fallback : shown
        return ChatListRowLayout(
            avatar: {
                AvatarView(
                    id: message.fromId, name: name, coreColor: message.sender.color,
                    image: message.sender.profileImage.flatMap {
                        UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300)
                    }, size: DiguesMetrics.ChatList.avatarSize)
            },
            title: {
                Text(message.isOutgoing ? String(localized: "You") : name)
                    .lineLimit(1).font(DiguesTypography.chatListTitle)
                    .foregroundStyle(theme.chatList.titleText)
            },
            accessory: {
                HStack(spacing: 0) {
                    if message.isOutgoing, let status = MessageDeliveryStatus(coreState: message.state) {
                        CheckmarksView(status: status, context: .chatList)
                    }
                    Text(ChatListDate.format(message.date)).font(DiguesTypography.chatListTimestamp)
                        .foregroundStyle(theme.chatList.timestampText)
                }
            },
            preview: {
                Text(MessageSearch.snippet(text, query: search.resolved?.query ?? "", highlight: theme.chatList.titleText))
                    .font(DiguesTypography.chatListPreview).foregroundStyle(theme.chatList.previewText).lineLimit(2)
            }, badge: { EmptyView() })
    }

    private struct Page: Equatable { let start: Int; let retry: Int }

}

extension EnvironmentValues {
    @Entry var historySearchQuery = ""
}

extension AttributedString {
    func markingSearch(_ query: String) -> Text {
        guard !query.isEmpty, let first = range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return Text(self)
        }
        var result = Text(AttributedString(self[..<first.lowerBound]))
        var rest = self[first.lowerBound...]
        var match: Range<AttributedString.Index>? = first
        while let range = match, !range.isEmpty {
            let leading = Text(AttributedString(rest[..<range.lowerBound]))
            let hit = Text(AttributedString(rest[range])).customAttribute(SearchMatchMark())
            result = Text("\(result)\(leading)\(hit)")
            rest = self[range.upperBound...]
            match = rest.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
        }
        return Text("\(result)\(Text(AttributedString(rest)))")
    }
}

private struct SearchMatchMark: TextAttribute {}

struct SearchMatchRenderer: TextRenderer {
    let isDark: Bool

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            drawBackground(for: line, in: &context)
            context.draw(line)
        }
    }

    /// Adjacent font or link runs are part of the same mark, including when a match wraps to a second line.
    func drawBackground(for line: Text.Layout.Line, in context: inout GraphicsContext) {
        var bounds = CGRect.null
        var path = Path()
        func finish() {
            if !bounds.isNull {
                path.addRoundedRect(in: bounds.insetBy(dx: -1.5, dy: 0), cornerSize: CGSize(width: 4, height: 4))
                bounds = .null
            }
        }
        for run in line {
            if run[SearchMatchMark.self] != nil {
                bounds = bounds.union(run.typographicBounds.rect)
            } else {
                finish()
            }
        }
        finish()
        if !path.isEmpty { context.fill(path, with: .color(Color(hex: isDark ? 0xf5c038 : 0xffe438))) }
    }
}

struct ChatSearchPanel: View {
    let client: any CoreClient
    let accountId: Int
    let chatId: Int
    let isGroup: Bool
    let knownMembers: [PeerContact]
    let search: ChatSearch
    let sideInset: CGFloat
    let closeToKeyboard: Bool
    let jump: (Int) -> Void
    let openDay: (Int) -> Void
    let retry: () -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsMembers = false
    @State private var showsCalendar = false
    @State private var date = Date()
    @State private var requestedDate: Date?
    @State private var dateError: String?
    @State private var listOrigin: Int?

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                Button {
                    showsCalendar = true
                } label: {
                    calendarIcon
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle().inset(by: -2))
                }
                .accessibilityLabel("Jump to Date")
                if isGroup, search.filter.isEmpty {
                    Button {
                        showsMembers = true
                    } label: {
                        Image(systemName: "person.crop.circle.badge.magnifyingglass")
                            .font(.system(size: 21))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle().inset(by: -2))
                    }
                    .accessibilityLabel("Search by Sender")
                }
                if !search.filter.isEmpty {
                    resultsLabel
                }
            }
            .frame(minHeight: 40)
            .diguesGlassPill(.panel)
            Spacer(minLength: 0)
            if !search.filter.isEmpty, search.showsList || !search.ids.isEmpty {
                Button(action: toggleList) {
                    Text(search.showsList ? "Show as Chat" : "Show as List")
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .diguesGlassPill(.panel, interactive: true)
                        .contentShape(Capsule().inset(by: -2))
                }
                .disabled(!search.isCurrent && !search.showsList)
            }
        }
        .buttonStyle(.plain)
        .font(DiguesTypography.chatListPreview)
        .foregroundStyle(theme.chrome.navBarPrimaryText)
        .frame(minHeight: 44)
        .padding(.horizontal, sideInset)
        .padding(.bottom, closeToKeyboard ? 6 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: closeToKeyboard)
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: search.showsList)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: search.index)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: search.ids.count)
        .sheet(isPresented: $showsMembers) {
            ChatSearchSenders(client: client, accountId: accountId, chatId: chatId, initial: knownMembers) { sender in
                search.sender = sender
                showsMembers = false
            }
        }
        .sheet(isPresented: $showsCalendar) {
            NavigationStack {
                DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal)
                    .navigationTitle("Jump to Date").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showsCalendar = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Go") {
                                showsCalendar = false
                                requestedDate = Calendar.current.startOfDay(for: date)
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: search.filter) { requestedDate = nil }
        .task(id: requestedDate) {
            guard let date = requestedDate else { return }
            do {
                let id = try await ChatSearch.firstMessage(client, accountId: accountId, chatId: chatId, onOrAfter: date)
                guard !Task.isCancelled, requestedDate == date else { return }
                if let id { openDay(id) }
                requestedDate = nil
            } catch {
                guard !Task.isCancelled, requestedDate == date else { return }
                dateError = error.localizedDescription
                requestedDate = nil
            }
        }
        .alert("Search", isPresented: Binding(get: { dateError != nil }, set: { if !$0 { dateError = nil } })) {
            Button("OK") { dateError = nil }
        } message: {
            Text(dateError ?? "")
        }
    }

    private var calendarIcon: some View {
        Path { path in
            path.move(to: CGPoint(x: 14.5, y: 24))
            path.addLine(to: CGPoint(x: 10.5, y: 24))
            path.addQuadCurve(to: CGPoint(x: 6, y: 19.5), control: CGPoint(x: 6, y: 24))
            path.addLine(to: CGPoint(x: 6, y: 11.5))
            path.addQuadCurve(to: CGPoint(x: 10.5, y: 7), control: CGPoint(x: 6, y: 7))
            path.addLine(to: CGPoint(x: 19.5, y: 7))
            path.addQuadCurve(to: CGPoint(x: 24, y: 11.5), control: CGPoint(x: 24, y: 7))
            path.addLine(to: CGPoint(x: 24, y: 14.5))
            for x in [11.0, 19.0] {
                path.move(to: CGPoint(x: x, y: 5.2))
                path.addLine(to: CGPoint(x: x, y: 8.8))
            }
            path.move(to: CGPoint(x: 9, y: 12))
            path.addLine(to: CGPoint(x: 21, y: 12))
            path.addEllipse(in: CGRect(x: 16, y: 16, width: 8, height: 8))
            path.move(to: CGPoint(x: 23, y: 23))
            path.addLine(to: CGPoint(x: 26.3, y: 26.3))
        }
        .stroke(style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
        .frame(width: 30, height: 30)
    }

    @ViewBuilder private var resultsLabel: some View {
        if let error = search.error {
            Text(error).font(DiguesTypography.listSectionFooter).lineLimit(2)
            Button("Retry", action: retry).padding(.horizontal, 8)
        } else if search.resolved != nil {
            Group {
                if search.ids.isEmpty {
                    Text("No Results")
                } else if search.showsList {
                    Button(action: toggleList) { Text("\(search.ids.count) messages") }
                } else {
                    Text("\(search.index + 1) of \(search.ids.count)")
                }
            }
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(theme.chrome.navBarSecondaryText)
            .padding(.trailing, 8)
        }
    }

    private func toggleList() {
        if search.showsList {
            if search.selected != listOrigin, let id = search.choose(search.index) {
                jump(id)
            } else {
                search.showsList = false
            }
        } else {
            listOrigin = search.selected
            search.showsList = true
        }
    }

}

private struct ChatSearchSenders: View {
    let client: any CoreClient
    let accountId: Int
    let chatId: Int
    let initial: [PeerContact]
    let select: (PeerContact) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: [PeerContact]?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            List(loaded ?? initial) { contact in
                Button {
                    select(contact)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(
                            id: contact.id, name: contact.displayName, coreColor: contact.color,
                            image: contact.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                            size: 40)
                        Text(contact.id == 1 ? String(localized: "You") : contact.displayName)
                            .font(DiguesTypography.contactName)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .listStyle(.plain)
            .overlay {
                if let error {
                    VStack {
                        Text(error); Button("Retry") { retry += 1 }
                    }
                } else if loaded == nil && initial.isEmpty {
                    ProgressView()
                }
            }
            .navigationTitle("Search by Sender")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task(id: retry) {
            do {
                let members = try await client.chatMembers(accountId: accountId, chatId: chatId)
                guard !Task.isCancelled else { return }
                loaded = members
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                if initial.isEmpty { self.error = error.localizedDescription }
            }
        }
    }
}

struct ChatSearchArrows: View {
    let sideInset: CGFloat
    let search: ChatSearch
    let select: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            arrow(down: false, label: "Older result", index: search.index + 1)
            arrow(down: true, label: "Newer result", index: search.index - 1)
        }
        .padding(.trailing, sideInset - 2)
        .padding(.bottom, 10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: sideInset)
    }

    private func arrow(down: Bool, label: LocalizedStringKey, index: Int) -> some View {
        let enabled = search.isCurrent && search.ids.indices.contains(index)
        return Button {
            select(index)
        } label: {
            Image(uiImage: ComposerExpandButton.chevronImage(down: down))
                .renderingMode(.template)
                .foregroundStyle(.primary.opacity(enabled ? 1 : 0.5))
                .frame(width: 40, height: 40)
                .diguesGlassCircle(.panel, interactive: enabled)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}
