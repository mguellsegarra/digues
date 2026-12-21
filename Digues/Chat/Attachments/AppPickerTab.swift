import Chatmail
import SwiftUI

/// App tab of the attachment sheet: search, the apps already used in this profile, and the catalogue by category.
/// Tapping an app opens a card that names the chat before anything is sent.
struct AppPickerTab: View {
    let accountId: Int
    let chatName: String
    /// The apps this profile sent; nil until the sheet has loaded them.
    let recent: [ChatMessage]?
    let fetch: AppCatalogue.Fetch
    let isSending: Bool
    let onPick: (Pick) -> Void

    enum Pick {
        case download(URL)
        case file(OutgoingAttachment)
        case downloadPoll(URL, PollDraft)
        case filePoll(OutgoingAttachment, PollDraft)
    }

    private enum Category: Hashable { case all, tools, games }

    /// What the send card shows: a catalogue entry or an app already on the device.
    private enum Choice: Identifiable {
        case catalogue(AppCatalogue.App)
        case recent(ChatMessage)
        var id: String {
            switch self {
            case .catalogue(let app): "c-\(app.id)"
            case .recent(let message): "r-\(message.id)"
            }
        }
    }

    @Environment(\.diguesTheme) private var theme
    @State private var catalogue = AppCatalogue.shared
    @State private var query = ""
    @State private var category = Category.all
    @State private var chosen: Choice?
    @State private var pollChoice: Choice?

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private var shownApps: [AppCatalogue.App] {
        (catalogue.apps ?? []).filter { app in
            switch category {
            case .all: true
            case .tools: !app.isGame
            case .games: app.isGame
            }
        }
        .filter {
            trimmedQuery.isEmpty || $0.name.localizedStandardContains(trimmedQuery)
                || $0.summary.localizedStandardContains(trimmedQuery)
        }
    }

    var body: some View {
        List {
            Section {
                TextField("Search apps", text: $query)
                    .font(DiguesFont(size: 17))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .listRowBackground(theme.list.blockCardBackground)
            if trimmedQuery.isEmpty, let recent, !recent.isEmpty {
                Section {
                    recentStrip(recent)
                } header: {
                    Text("Recently Used").diguesSectionHeaderStyle()
                }
                .listRowBackground(theme.list.blockCardBackground)
            }
            Section {
                catalogueRows
            } header: {
                Picker("Category", selection: $category) {
                    Text("All").tag(Category.all)
                    Text("Tools").tag(Category.tools)
                    Text("Games").tag(Category.games)
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .padding(.bottom, 8)
                .listRowInsets(EdgeInsets())
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .disabled(isSending)
        .overlay { if isSending { ProgressView().controlSize(.large) } }
        .task { await catalogue.load(using: fetch) }
        .sheet(item: $chosen) { choice in
            AppSendCard(accountId: accountId, chatName: chatName, choice: choice, fetch: fetch) {
                chosen = nil
                send(choice)
            }
        }
        .sheet(item: $pollChoice) { choice in
            PollCreatorSheet(chatName: chatName, isSending: isSending) { draft in
                pollChoice = nil
                sendPoll(choice, draft: draft)
            }
        }
    }

    @ViewBuilder private var catalogueRows: some View {
        if catalogue.apps == nil || (catalogue.apps?.isEmpty == true && catalogue.failed) {
            if catalogue.failed {
                VStack(spacing: 12) {
                    Text("Couldn't load apps").foregroundStyle(theme.list.secondaryText)
                    if catalogue.source != .digues, let host = AppCatalogue.base?.host() {
                        Text(verbatim: host).font(DiguesFont(size: 13)).foregroundStyle(theme.list.secondaryText)
                    }
                    Button("Retry") { Task { await catalogue.load(using: fetch) } }
                    if catalogue.source != .digues {
                        Button("Use Default Catalog") {
                            catalogue.use(.digues)
                            Task { await catalogue.load(using: fetch) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        } else {
            ForEach(shownApps) { app in
                Button {
                    if app.appId == PollSchema.appId {
                        pollChoice = .catalogue(app)
                    } else {
                        chosen = .catalogue(app)
                    }
                } label: {
                    CatalogueAppRow(app: app, fetch: fetch)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentStrip(_ messages: [ChatMessage]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(messages) { message in
                    Button {
                        let info = WebxdcStore.shared.info(accountId: accountId, messageId: message.id)
                        if PollSchema.isDiguesPoll(info) {
                            pollChoice = .recent(message)
                        } else {
                            chosen = .recent(message)
                        }
                    } label: {
                        RecentAppTile(accountId: accountId, message: message)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func send(_ choice: Choice) {
        switch choice {
        case .catalogue(let app):
            if let url = app.fileURL { onPick(.download(url)) }
        case .recent(let message):
            guard let file = message.file else { return }
            let url = URL(fileURLWithPath: file)
            onPick(.file(OutgoingAttachment(url: url, viewtype: "Webxdc", filename: message.fileName ?? url.lastPathComponent)))
        }
    }

    private func sendPoll(_ choice: Choice, draft: PollDraft) {
        switch choice {
        case .catalogue(let app):
            if let url = app.fileURL { onPick(.downloadPoll(url, draft)) }
        case .recent(let message):
            guard let file = message.file else { return }
            let url = URL(fileURLWithPath: file)
            let item = OutgoingAttachment(url: url, viewtype: "Webxdc", filename: message.fileName ?? url.lastPathComponent)
            onPick(.filePoll(item, draft))
        }
    }

    /// Downloads a catalogue app into a private copy the send can take over.
    @concurrent static func download(_ url: URL, using fetch: AppCatalogue.Fetch) async throws -> OutgoingAttachment {
        let data = try await fetch(url, AppCatalogue.maxAppBytes)
        let target = try AttachmentExport.privateURL(filename: url.lastPathComponent)
        try data.write(to: target)
        return OutgoingAttachment(url: target, viewtype: "Webxdc", filename: url.lastPathComponent)
    }

    /// Icon, name, tagline and size, and the button that names the chat.
    private struct AppSendCard: View {
        let accountId: Int
        let chatName: String
        let choice: Choice
        let fetch: AppCatalogue.Fetch
        let send: () -> Void
        @Environment(\.diguesTheme) private var theme

        var body: some View {
            VStack(spacing: 16) {
                switch choice {
                case .catalogue(let app):
                    CatalogueIcon(app: app, size: 72, fetch: fetch)
                    header(app.name, subtitle: app.summary)
                    if let size = app.size {
                        Text(size, format: .byteCount(style: .file))
                            .font(DiguesFont(size: 13))
                            .foregroundStyle(theme.list.secondaryText)
                    }
                    if !app.details.isEmpty {
                        Text(verbatim: app.details)
                            .font(DiguesFont(size: 15))
                            .foregroundStyle(theme.list.primaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(6)
                    }
                case .recent(let message):
                    let name =
                        WebxdcStore.shared.info(accountId: accountId, messageId: message.id)?.name ?? message.fileName ?? ""
                    WebxdcIcon(image: WebxdcStore.shared.icon(accountId: accountId, messageId: message.id), name: name, size: 72)
                    header(name, subtitle: "")
                }
                Spacer(minLength: 0)
                Button(action: send) {
                    Text("Send to \(chatName)").lineLimit(1)
                }
                .buttonStyle(.primary)
            }
            .padding(24)
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }

        private func header(_ name: String, subtitle: String) -> some View {
            VStack(spacing: 4) {
                Text(verbatim: name).font(DiguesFont(size: 20, weight: .semibold)).foregroundStyle(theme.list.primaryText)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle).font(DiguesFont(size: 15)).foregroundStyle(theme.list.secondaryText)
                }
            }
            .multilineTextAlignment(.center)
        }
    }
}

struct CatalogueIcon: View {
    let app: AppCatalogue.App
    let size: CGFloat
    let fetch: AppCatalogue.Fetch
    var catalogue = AppCatalogue.shared

    var body: some View {
        Group {
            if let image = app.iconURL.flatMap(catalogue.icon(for:)) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                WebxdcIcon(image: nil, name: app.name, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .accessibilityHidden(true)
        .task(id: app.iconURL) { if let url = app.iconURL { await catalogue.loadIcon(url, using: fetch) } }
    }
}

struct CatalogueAppRow: View {
    let app: AppCatalogue.App
    let fetch: AppCatalogue.Fetch
    var catalogue = AppCatalogue.shared
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            CatalogueIcon(app: app, size: 44, fetch: fetch, catalogue: catalogue)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.name).font(DiguesFont(size: 17)).foregroundStyle(theme.list.primaryText)
                if !app.summary.isEmpty {
                    Text(verbatim: app.summary).font(DiguesFont(size: 14)).foregroundStyle(theme.list.secondaryText)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

private struct RecentAppTile: View {
    let accountId: Int
    let message: ChatMessage
    @Environment(\.diguesTheme) private var theme

    private var name: String {
        WebxdcStore.shared.info(accountId: accountId, messageId: message.id)?.name ?? message.fileName ?? ""
    }

    var body: some View {
        VStack(spacing: 6) {
            WebxdcIcon(image: WebxdcStore.shared.icon(accountId: accountId, messageId: message.id), name: name, size: 56)
            Text(verbatim: name)
                .font(DiguesFont(size: 12))
                .foregroundStyle(theme.list.primaryText)
                .lineLimit(1)
        }
        .frame(width: 72)
        .contentShape(Rectangle())
        .task(id: message.id) { await WebxdcStore.shared.load(accountId: accountId, messageId: message.id) }
    }
}
