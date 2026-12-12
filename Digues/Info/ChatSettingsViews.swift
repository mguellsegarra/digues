import Chatmail
import SwiftUI

/// Disappearing messages for one chat: the choices and how a timer reads.
enum DisappearingTimer {
    /// Seconds: off, 5 minutes, 1 hour, 1 day, 1 week, 5 weeks, 1 year.
    static let choices = [0, 300, 3600, 86400, 604_800, 3_024_000, 31_536_000]

    /// "Off", or the time in its largest unit ("5 weeks"); a timer another client set to an odd value keeps two units.
    static func label(_ seconds: Int, locale: Locale = .current) -> String {
        guard seconds > 0 else { return String(localized: "Off") }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = choices.contains(seconds) ? 1 : 2
        formatter.allowedUnits = [.year, .weekOfMonth, .day, .hour, .minute, .second]
        return formatter.string(from: TimeInterval(seconds)) ?? ""
    }
}

/// Chat Info → Notifications: Default (sound + Lock Screen), Silent (Lock Screen without sound), or Muted.
struct ChatNotificationsView: View {
    let store: PeerInfoStore
    let chatStore: ChatStore
    @AppStorage(NotificationPreferences.silentChatsKey, store: NotificationPreferences.store) private var silentChats = ""
    @AppStorage(NotificationPreferences.playSoundKey, store: NotificationPreferences.store) private var playsSound = true
    @State private var saving = false
    @Environment(\.diguesTheme) private var theme

    private enum Mode: CaseIterable {
        case `default`, silent, muted

        var title: LocalizedStringKey {
            switch self {
            case .default: "Default"
            case .silent: "Silent"
            case .muted: "Muted"
            }
        }

        var detail: LocalizedStringKey {
            switch self {
            case .default: "Lock Screen with sound"
            case .silent: "Lock Screen without sound"
            case .muted: "No notifications"
            }
        }
    }

    private var isSilent: Bool {
        NotificationPreferences.silentChatKeys(from: silentChats)
            .contains(NotificationPreferences.silentChatKey(accountId: store.accountId, chatId: store.chatId))
    }

    private var current: Mode {
        if chatStore.chat?.isMuted == true { return .muted }
        return isSilent ? .silent : .default
    }

    var body: some View {
        List {
            Section {
                ForEach(Mode.allCases, id: \.self) { mode in
                    row(mode, selected: mode == current)
                }
            } footer: {
                if !playsSound {
                    Text("Notification sound is off in Settings. Incoming calls still ring.")
                } else {
                    Text("Silent notifications apply on this device only. Incoming calls still ring.")
                }
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ mode: Mode, selected: Bool) -> some View {
        Button {
            select(mode)
        } label: {
            HStack {
                SettingsRowText(mode.title, detail: mode.detail)
                Spacer(minLength: 8)
                // Always laid out, so choosing another row moves nothing.
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ mode: Mode) {
        guard mode != current, !saving else { return }
        switch mode {
        case .default:
            NotificationPreferences.setSilent(false, accountId: store.accountId, chatId: store.chatId)
            if chatStore.chat?.isMuted == true { setMuted(seconds: 0) }
        case .silent:
            NotificationPreferences.setSilent(true, accountId: store.accountId, chatId: store.chatId)
            if chatStore.chat?.isMuted == true { setMuted(seconds: 0) }
        case .muted:
            NotificationPreferences.setSilent(false, accountId: store.accountId, chatId: store.chatId)
            setMuted(seconds: nil)
        }
    }

    private func setMuted(seconds: Int64?) {
        saving = true
        Task {
            defer { saving = false }
            await store.setMuted(seconds: seconds)
            chatStore.reload()
        }
    }
}

/// Chat Info → Disappearing Messages.
struct DisappearingMessagesView: View {
    let store: PeerInfoStore
    /// Keeps the checkmark current when another member changes the timer.
    let events: EventDispatcher
    @State private var error: String?
    @State private var saving = false
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let current = store.ephemeralTimer ?? 0
        List {
            Section {
                ForEach(
                    DisappearingTimer.choices.contains(current)
                        ? DisappearingTimer.choices : DisappearingTimer.choices + [current], id: \.self
                ) {
                    row($0, selected: $0 == current)
                }
            } footer: {
                Text("New messages disappear for everyone in this chat after the chosen time")
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Disappearing Messages")
        .navigationBarTitleDisplayMode(.inline)
        .coreEvents(events) { [store] in store.handle($0) }
        .alert("Couldn't Save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func row(_ seconds: Int, selected: Bool) -> some View {
        Button {
            // One save at a time, so the last answer from core is the one shown.
            guard !selected, !saving else { return }
            saving = true
            Task {
                defer { saving = false }
                do { try await store.setEphemeralTimer(seconds) } catch { self.error = error.localizedDescription }
            }
        } label: {
            HStack {
                Text(DisappearingTimer.label(seconds)).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                Spacer()
                // Always laid out, so choosing another row moves nothing.
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Chat Info → Encryption: core's report with both fingerprints, to read and copy.
struct EncryptionInfoView: View {
    /// Core's report (`get_contact_encryption_info`), loaded before the screen is pushed.
    let details: String
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Text(details)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(theme.list.primaryText)
                .textSelection(.enabled)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Encryption")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Copy", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = details
                    DiguesHaptics.tap()
                }
            }
        }
    }
}
