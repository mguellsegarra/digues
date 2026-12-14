import Chatmail
import ImageIO
import SwiftUI
import UIKit

/// Decodes and caches Base64 vCard photos off the main actor, keyed by profile, message, file path and index.
@MainActor
enum VCardAvatarCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    static func image(accountId: Int, messageId: Int, file: String, index: Int) -> UIImage? {
        cache.object(forKey: key(accountId: accountId, messageId: messageId, file: file, index: index))
    }

    static func load(
        base64: String, accountId: Int, messageId: Int, file: String, index: Int, maxPixelSize: CGFloat = 132
    ) async -> UIImage? {
        let cacheKey = key(accountId: accountId, messageId: messageId, file: file, index: index)
        if let hit = cache.object(forKey: cacheKey) { return hit }
        guard let decoded = await decode(base64: base64, maxPixelSize: maxPixelSize) else { return nil }
        cache.setObject(decoded, forKey: cacheKey)
        return decoded
    }

    private static func key(accountId: Int, messageId: Int, file: String, index: Int) -> NSString {
        "\(accountId)|\(messageId)|\(file)|\(index)" as NSString
    }

    @concurrent private nonisolated static func decode(base64: String, maxPixelSize: CGFloat) async -> UIImage? {
        // Ignore oversized payloads to avoid memory spikes from malformed vCards.
        guard base64.utf8.count <= 4_000_000,
            let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
        else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// Contact card bubble: 44pt avatar, name and address, timestamp, and inline actions below a divider.
struct VCardBubbleRow<Meta: View>: View {
    let message: ChatMessage
    let showsMeta: Bool
    @ViewBuilder let meta: Meta
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions
    @State private var avatar: UIImage?
    @State private var loadedKey: String?

    private var isOutgoing: Bool { message.isOutgoing }
    private var state: String { message.downloadState ?? "Done" }
    private var needsDownload: Bool { state == "Available" || state == "Failure" }
    private var vcard: VCardMessageData? { actions.vcard(message) }

    var body: some View {
        if needsDownload || state == "InProgress" {
            FileBubbleRow(message: message) { if showsMeta { meta } }
        } else if let vcard, let first = vcard.contacts.first {
            card(vcard: vcard, first: first)
        } else {
            FileBubbleRow(message: message) { if showsMeta { meta } }
        }
    }

    private func card(vcard: VCardMessageData, first: VCardContact) -> some View {
        let avatarKey = "\(actions.accountId)|\(message.id)|\(vcard.file)|0"
        let cached = VCardAvatarCache.image(accountId: actions.accountId, messageId: message.id, file: vcard.file, index: 0)
        let shownAvatar = loadedKey == avatarKey ? (avatar ?? cached) : cached
        let titleColor = isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.incomingAccentText
        let subtitleColor = (isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText).opacity(0.78)
        let accentColor = isOutgoing ? theme.bubbles.outgoingAccentControl : theme.bubbles.incomingAccentText
        let hasActions =
            vcard.contacts.count > 1 || vcard.firstStatus == .unknown
            || {
                if case .known = vcard.firstStatus { true } else { false }
            }()

        let canOpenHeader: Bool =
            if vcard.contacts.count > 1 {
                true
            } else {
                switch vcard.firstStatus {
                case .known, .unknown: true
                case .blocked, .own: false
                }
            }
        let headerContent = HStack(alignment: .center, spacing: 10) {
            AvatarView(
                id: first.addr.hashValue & Int.max, name: first.shownName, coreColor: first.color,
                image: shownAvatar, size: 40
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(first.shownName)
                    .font(DiguesFont(size: 15, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                if let line = subtitle(vcard: vcard, first: first) {
                    Text(line)
                        .font(DiguesFont(size: 13))
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: hasActions ? 0 : 8)
        }
        .contentShape(Rectangle())

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: hasActions ? 0 : 10) {
                if canOpenHeader {
                    Button {
                        if vcard.contacts.count > 1 {
                            actions.viewVCardContacts(message, vcard)
                        } else {
                            actions.openVCardProfile(message, vcard)
                        }
                    } label: {
                        headerContent
                    }
                    .buttonStyle(.pressDim)
                } else {
                    headerContent
                }
                if showsMeta, !hasActions {
                    meta.frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .frame(minHeight: 40)

            if hasActions {
                actionBar(vcard: vcard, accent: accentColor)
                    .padding(.top, 10)
                if showsMeta {
                    meta.frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 5)
                }
            }
        }
        .frame(minWidth: 220)
        .padding(.leading, 3)
        .task(id: avatarKey) {
            guard let base64 = first.profileImage, !base64.isEmpty else {
                avatar = nil
                loadedKey = avatarKey
                return
            }
            let image = await VCardAvatarCache.load(
                base64: base64, accountId: actions.accountId, messageId: message.id, file: vcard.file, index: 0)
            guard !Task.isCancelled else { return }
            avatar = image
            loadedKey = avatarKey
        }
    }

    private func subtitle(vcard: VCardMessageData, first: VCardContact) -> String? {
        if vcard.contacts.count == 1, vcard.firstStatus == .blocked {
            return String(localized: "Blocked contact")
        }
        let extra = vcard.contacts.count - 1
        if extra > 0 {
            let more = String(localized: "+\(extra) more")
            if let sub = first.subtitle { return "\(sub) · \(more)" }
            return more
        }
        return first.subtitle
    }

    @ViewBuilder
    private func actionBar(vcard: VCardMessageData, accent: Color) -> some View {
        let fill = accent.opacity(0.14)
        if vcard.contacts.count > 1 {
            Button {
                actions.viewVCardContacts(message, vcard)
            } label: {
                Text("View Contacts (\(vcard.contacts.count))")
                    .font(DiguesFont(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.pressDim)
        } else {
            switch vcard.firstStatus {
            case .unknown:
                HStack(spacing: 8) {
                    Button {
                        actions.addVCard(message, vcard)
                    } label: {
                        Text("Add Contact")
                            .font(DiguesFont(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.pressDim)

                    Button {
                        actions.messageVCard(message, vcard)
                    } label: {
                        Text("Message")
                            .font(DiguesFont(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.pressDim)
                }
            case .known:
                Button {
                    actions.messageVCard(message, vcard)
                } label: {
                    Text("Message")
                        .font(DiguesFont(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.pressDim)
            case .blocked, .own:
                EmptyView()
            }
        }
    }
}

/// Sheet for a vCard file containing multiple contacts: inspect every entry, import all, or message any imported contact.
struct VCardContactsSheet: View {
    let client: any CoreClient
    let accountId: Int
    let messageId: Int
    let vcard: VCardMessageData
    let onImported: () async -> Void
    let onOpenContact: (Int) -> Void
    let onOpenProfile: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    /// Resolved non-blocked contact id per entry index, so distinct identities sharing an address never collide.
    @State private var contactIds: [Int: Int] = [:]
    @State private var blockedIndices: Set<Int> = []
    @State private var isImporting = false
    @State private var error: String?
    @State private var avatars: [Int: UIImage] = [:]

    private struct Entry: Identifiable {
        let id: String
        let index: Int
        let contact: VCardContact
    }

    private var entries: [Entry] {
        vcard.contacts.enumerated().map { index, contact in
            Entry(id: "\(index)|\(contact.addr)|\(contact.displayName)", index: index, contact: contact)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries) { entry in
                        let index = entry.index
                        let contact = entry.contact
                        let rowHeader = HStack(spacing: 12) {
                            AvatarView(
                                id: contact.addr.hashValue & Int.max, name: contact.shownName, coreColor: contact.color,
                                image: avatars[index]
                                    ?? VCardAvatarCache.image(
                                        accountId: accountId, messageId: messageId, file: vcard.file, index: index),
                                size: DiguesMetrics.List.contactAvatarSize
                            )
                            .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(contact.shownName)
                                    .font(DiguesTypography.contactName)
                                    .foregroundStyle(theme.list.primaryText)
                                    .lineLimit(1)
                                if let sub = contact.subtitle {
                                    Text(sub)
                                        .font(DiguesTypography.contactSubtitle)
                                        .foregroundStyle(theme.list.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                        }
                        .contentShape(Rectangle())

                        HStack(spacing: 0) {
                            if !blockedIndices.contains(index), let contactId = contactIds[index], contactId > 9 {
                                Button {
                                    dismiss()
                                    onOpenProfile(contactId)
                                } label: {
                                    rowHeader
                                }
                                .buttonStyle(.plain)
                            } else {
                                rowHeader
                            }
                            if blockedIndices.contains(index) {
                                Text("Blocked contact")
                                    .font(DiguesTypography.contactSubtitle)
                                    .foregroundStyle(theme.list.secondaryText)
                            } else if let contactId = contactIds[index], contactId > 9 {
                                Button("Message") {
                                    dismiss()
                                    onOpenContact(contactId)
                                }
                                .font(DiguesFont(size: 14, weight: .semibold))
                                .foregroundStyle(theme.accent)
                                .buttonStyle(.plain)
                            }
                        }
                        .task(id: "\(vcard.file)|\(index)") {
                            guard let base64 = contact.profileImage, !base64.isEmpty else { return }
                            if let img = await VCardAvatarCache.load(
                                base64: base64, accountId: accountId, messageId: messageId, file: vcard.file, index: index)
                            {
                                avatars[index] = img
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .navigationTitle("Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add All") { Task { await importAll() } }
                        .disabled(isImporting)
                }
            }
            .task(id: vcard.file) { await resolveExisting() }
            .alert(
                "Couldn't Import Contacts",
                isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func resolveExisting() async {
        var resolved: [Int: Int] = [:]
        var blocked: Set<Int> = []
        for entry in entries {
            guard !Task.isCancelled else { return }
            // Keyed contacts need import_vcard to ensure the right identity is opened.
            guard entry.contact.key == nil else { continue }
            guard let resolution = try? await client.resolveChatAddress(entry.contact.addr, accountId: accountId) else {
                continue
            }
            switch resolution {
            case .known(let id) where id > 9: resolved[entry.index] = id
            case .blocked: blocked.insert(entry.index)
            default: break
            }
        }
        guard !Task.isCancelled else { return }
        for (idx, id) in resolved where contactIds[idx] == nil { contactIds[idx] = id }
        blockedIndices.formUnion(blocked)
    }

    private func importAll() async {
        guard !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let ids = try await client.importVCard(accountId: accountId, path: vcard.file)
            guard !ids.isEmpty else {
                error = String(localized: "No valid contacts found in this card.")
                return
            }
            // Verify each returned id via peerContact and match entries in order so same-address identities don't collide.
            var fetched: [(id: Int, contact: PeerContact)] = []
            for id in ids {
                if let contact = try? await client.peerContact(accountId: accountId, contactId: id) {
                    fetched.append((id, contact))
                }
            }
            var used = Set<Int>()
            var resolved = contactIds
            var blocked = blockedIndices
            for entry in entries {
                if let pos = fetched.indices.first(where: {
                    !used.contains($0) && fetched[$0].contact.address.caseInsensitiveCompare(entry.contact.addr) == .orderedSame
                }) {
                    used.insert(pos)
                    let item = fetched[pos]
                    if item.contact.isBlocked {
                        blocked.insert(entry.index)
                    } else if item.id > 9 {
                        resolved[entry.index] = item.id
                    }
                }
            }
            contactIds = resolved
            blockedIndices = blocked
            if ids.count < vcard.contacts.count {
                error = String(localized: "Some contacts couldn't be imported.")
            } else {
                DiguesHaptics.success()
            }
            await onImported()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
