import Chatmail
import SwiftUI
import UIKit

/// The share sheet: chats in a grid of avatars, a search field above them, and a caption with Send once a chat is picked.
struct ShareView: View {
    @Bindable var model: ShareModel
    let cancel: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4)

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(model.profiles.count > 1 ? "" : String(localized: "Share"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: cancel)
                    }
                    if model.profiles.count > 1 {
                        ToolbarItem(placement: .principal) { profileMenu }
                    }
                }
        }
        .tint(.digues)
        .alert(
            "Couldn’t Send",
            isPresented: Binding {
                model.sendError != nil
            } set: {
                if !$0 { model.sendError = nil }
            }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.sendError ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Can’t Share", systemImage: "exclamationmark.bubble")
            } description: {
                Text(message)
            }
        case .ready, .sending, .sent:
            if let invite = model.invite {
                inviteView(invite).overlay {
                    if model.phase != .ready { progress }
                }
            } else {
                chats
            }
        }
    }

    private func inviteView(_ invite: ShareModel.Invite) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            Text(invite.title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Spacer(minLength: 24)
            Button(action: model.join) {
                Text(invite.action).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .disabled(model.phase != .ready)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: 500, maxHeight: .infinity)
    }

    private var chats: some View {
        grid
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !model.selected.isEmpty { composer }
            }
            .overlay {
                if model.phase != .ready { progress }
            }
    }

    private var grid: some View {
        ScrollView {
            if model.chats.isEmpty, !model.query.isEmpty {
                Text("No Results").foregroundStyle(.secondary).padding(.top, 40)
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(model.chats) { chat in
                    ChatCell(chat: chat, isSelected: model.selected.contains(chat.id)) {
                        withAnimation(.snappy(duration: 0.2)) { model.toggle(chat.id) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always))
        .disabled(model.phase != .ready)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Add a caption...", text: $model.comment, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.fill.tertiary, in: .rect(cornerRadius: 20))
            Button(action: model.send) {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .frame(width: 40, height: 40)
                    .background(Color.digues, in: .circle)
                    .foregroundStyle(.white)
                    .overlay(alignment: .topTrailing) {
                        if model.selected.count > 1 { badge }
                    }
            }
            .accessibilityLabel(Text("Send"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .disabled(model.phase != .ready)
    }

    private var badge: some View {
        Text(model.selected.count, format: .number)
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Color.digues)
            .frame(minWidth: 18, minHeight: 18)
            .background(.white, in: .capsule)
            .offset(x: 6, y: -6)
    }

    private var progress: some View {
        VStack(spacing: 12) {
            if model.phase == .sent {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Color.digues)
                    .transition(.scale.combined(with: .opacity))
                Text("Sent")
            } else {
                ProgressView().controlSize(.large)
                Text("Sending")
            }
        }
        .font(.headline)
        .frame(width: 140, height: 120)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .animation(.snappy, value: model.phase)
    }

    private var profileMenu: some View {
        Menu {
            Picker(
                "Profile",
                selection: Binding {
                    model.accountId ?? 0
                } set: {
                    model.select(profile: $0)
                }
            ) {
                ForEach(model.profiles) { profile in
                    Text(verbatim: profile.name).tag(profile.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: model.profile?.name ?? "").font(.headline).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.primary)
        }
    }
}

private struct ChatCell: View {
    let chat: ChatListItem
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ChatAvatar(chat: chat)
                    .frame(width: 60, height: 60)
                    .scaleEffect(isSelected ? 0.84 : 1)
                    .overlay {
                        Circle().strokeBorder(Color.digues, lineWidth: 2).opacity(isSelected ? 1 : 0)
                            .frame(width: 66, height: 66)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.digues)
                                .font(.title3)
                                .background(Circle().fill(Color(uiColor: .systemBackground)).padding(-2))
                                .transition(.scale)
                        }
                    }
                    .frame(width: 66, height: 66)
                Text(verbatim: chat.name)
                    .font(.caption)
                    .foregroundStyle(isSelected ? Color.digues : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The chat's picture, or its initials on the colour core gives it.
private struct ChatAvatar: View {
    let chat: ChatListItem
    @State private var image: UIImage?
    @State private var imagePath: String?

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .top, endPoint: .bottom))
            if chat.isSelfTalk {
                Image(systemName: "bookmark.fill").font(.title2).foregroundStyle(.white)
            } else {
                Text(verbatim: initials).font(.title3.weight(.semibold)).foregroundStyle(.white)
            }
            if let image, imagePath == chat.avatarPath {
                Image(uiImage: image).resizable().scaledToFill().clipShape(.circle)
            }
        }
        .task(id: chat.avatarPath) {
            let path = chat.avatarPath
            let loaded = await Self.load(path)
            guard !Task.isCancelled else { return }
            (image, imagePath) = (loaded, path)
        }
    }

    private var initials: String {
        let words = chat.name.split(separator: " ").prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    private var color: Color {
        let hex = chat.color.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return .gray }
        return Color(
            red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    @concurrent private static func load(_ path: String?) async -> UIImage? {
        guard let path else { return nil }
        return UIImage(contentsOfFile: path)?.preparingThumbnail(of: CGSize(width: 180, height: 180))
    }
}

extension Color {
    /// The app's accent: an extension doesn't get the app's global tint.
    static let digues = Color("AccentColor")
}
