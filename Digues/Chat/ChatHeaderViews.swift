import Chatmail
import SwiftUI

/// Reusable avatar renderer for chat header variants.
struct ChatHeaderAvatarView: View {
    let chat: ChatInfo?
    let seed: ChatListItem?
    let size: CGFloat

    var body: some View {
        if let chat {
            render(
                id: chat.id, name: chat.name, coreColor: chat.avatarContactColor, image: chat.profileImage,
                device: chat.isDeviceChat, saved: chat.isSelfTalk)
        } else if let seed {
            render(
                id: seed.id, name: seed.name, coreColor: seed.avatarContactColor, image: seed.avatarPath,
                device: seed.isDeviceTalk, saved: seed.isSelfTalk)
        }
    }

    @ViewBuilder
    private func render(id: Int, name: String, coreColor: String?, image: String?, device: Bool, saved: Bool) -> some View {
        if device {
            AvatarView(style: .deviceMessages, size: size)
        } else if saved {
            AvatarView(style: .savedMessages, size: size)
        } else {
            AvatarView(
                id: id, name: name, coreColor: coreColor,
                image: image.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: size)
        }
    }
}

/// Top bar toolbar for a chat conversation, adapting to the user's chosen `ChatHeaderStyle` and trailing actions.
struct ChatHeaderToolbar: ToolbarContent {
    let chat: ChatInfo?
    let seed: ChatListItem?
    let subtitle: String?
    let isDeviceChat: Bool
    let isSelfChat: Bool
    let isContactRequest: Bool
    let canCall: Bool
    let callActive: Bool
    let panelLift: CGFloat
    let panelPull: PanelPull
    let panelFade: Animation?
    let tabRouter: TabRouter?
    let onOpenInfo: (Bool) -> Void
    let onOpenSearch: () -> Void
    let onStartCall: (Bool) -> Void
    let onSetMuted: (Int64?) -> Void

    @Environment(\.diguesTheme) private var theme

    private var settings: ChatHeaderSettings { ChatHeaderSettings.shared }
    private var resolvedActions: [ChatHeaderAction] {
        settings.resolvedActions(
            canCall: canCall,
            canSearch: !isDeviceChat,
            canMute: !isDeviceChat && !isSelfChat && !isContactRequest
        )
    }

    var body: some ToolbarContent {
        switch settings.style {
        case .centered:
            // Transparent hit target inside the navigation bar so taps on the overlapping 56pt avatar arrive reliably.
            ToolbarItem(placement: .principal) {
                Button {
                    onOpenInfo(true)
                } label: {
                    Color.clear.frame(width: 56, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(panelLift == 0)
                .accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
            trailingActionsToolbar
        case .capsule:
            ToolbarItem(placement: .topBarLeading) {
                ChatCapsuleHeaderView(
                    chat: chat,
                    seed: seed,
                    subtitle: subtitle,
                    isDeviceChat: isDeviceChat,
                    hasTwoTrailingActions: resolvedActions.count >= 2,
                    tabRouter: tabRouter,
                    onOpenInfo: { onOpenInfo(false) },
                    onOpenSearch: onOpenSearch
                )
                .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
            .sharedBackgroundVisibility(.hidden)
            trailingActionsToolbar
        case .classic:
            ToolbarItem(placement: .principal) {
                ChatClassicTitleView(
                    chat: chat,
                    seed: seed,
                    subtitle: subtitle,
                    isDeviceChat: isDeviceChat,
                    tabRouter: tabRouter,
                    onOpenInfo: { onOpenInfo(false) },
                    onOpenSearch: onOpenSearch
                )
                .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                ChatClassicAvatarButton(
                    chat: chat,
                    seed: seed,
                    tabRouter: tabRouter,
                    onOpenInfo: { onOpenInfo(true) }
                )
                .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    @ToolbarContentBuilder
    private var trailingActionsToolbar: some ToolbarContent {
        if !resolvedActions.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ForEach(resolvedActions) { action in
                    actionButton(action)
                        .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
                }
            }
        }
    }

    @ViewBuilder
    private func actionButton(_ action: ChatHeaderAction) -> some View {
        switch action {
        case .audioCall, .videoCall:
            let video = action == .videoCall
            Button {
                DiguesHaptics.tap()
                onStartCall(video)
            } label: {
                Image(systemName: video ? "video" : "phone")
                    .foregroundStyle(theme.chrome.navBarPrimaryText)
            }
            .disabled(callActive || chat == nil)
            .accessibilityLabel(video ? "Video Call" : "Call")
        case .search:
            Button {
                DiguesHaptics.tap()
                onOpenSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.chrome.navBarPrimaryText)
            }
            .accessibilityLabel("Search")
        case .mute:
            if chat?.isMuted ?? seed?.isMuted ?? false {
                Button {
                    DiguesHaptics.tap()
                    onSetMuted(0)
                } label: {
                    Image(systemName: "bell.slash")
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                }
                .accessibilityLabel("Unmute")
            } else {
                Menu {
                    Button("Mute for 1 Hour", systemImage: "clock") { onSetMuted(3600) }
                    Button("Mute for 8 Hours", systemImage: "moon") { onSetMuted(8 * 3600) }
                    Button("Mute for 2 Days", systemImage: "calendar") { onSetMuted(2 * 86400) }
                    Button("Mute Forever", systemImage: "bell.slash") { onSetMuted(nil) }
                } label: {
                    Image(systemName: "bell")
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                }
                .accessibilityLabel("Mute")
            }
        }
    }
}

/// Centered Messages-style chat header: 56pt portrait overlapping the top edge of a 48pt floating glass title pill.
struct ChatCenteredHeaderView: View {
    /// Portion of the centered header that extends below the standard 44pt navigation bar.
    static let extraHeight: CGFloat = 48

    let chat: ChatInfo?
    let seed: ChatListItem?
    let subtitle: String?
    let isDeviceChat: Bool
    let isHiddenForSelection: Bool
    let panelLift: CGFloat
    let panelPull: PanelPull
    let panelFade: Animation?
    let tabRouter: TabRouter?
    let onOpenInfo: (Bool) -> Void
    let onOpenSearch: () -> Void

    @Environment(\.diguesTheme) private var theme

    private var interactive: Bool {
        panelLift == 0 && !isHiddenForSelection
    }

    var body: some View {
        VStack(spacing: -6) {
            Button {
                onOpenInfo(true)
            } label: {
                ChatHeaderAvatarView(chat: chat, seed: seed, size: 56)
                    .clipShape(Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
                    .contentShape(Circle())
                    // ProfileArrival insets avatar rect by 3pt (for Classic 38pt-in-44pt); outset here to match 56pt.
                    .background { ProfileZoomSource(router: tabRouter, kind: .avatar).padding(-3) }
                    .opacity(tabRouter?.profileSources.inFlight == true ? 0 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile")
            .zIndex(1)

            // Fixed-chrome 48pt pill: fonts capped at default size so two lines never clip at AX5.
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    Text(chat?.name ?? seed?.name ?? "")
                        .font(DiguesSystemFont.font(size: 16, weight: .semibold))
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .lineLimit(1)
                    if isDeviceChat {
                        VerifiedBadgeView(kind: .deviceSystem, size: 15)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(DiguesSystemFont.font(size: 12, weight: .medium))
                        .foregroundStyle(theme.chrome.navBarSecondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .frame(maxWidth: 220)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 110, minHeight: 48, maxHeight: 48)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .diguesGlass(.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
            .background { ProfileZoomSource(router: tabRouter, kind: .title) }
            .opacity(tabRouter?.profileSources.inFlight != true ? 1 : 0)
            .gesture(
                LongPressGesture().exclusively(before: TapGesture()).onEnded { value in
                    switch value {
                    case .first: onOpenSearch()
                    case .second: onOpenInfo(false)
                    }
                }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpenInfo(false) }
            .accessibilityAction(named: "Search") { onOpenSearch() }
            .accessibilityHint("Opens the profile")
        }
        .padding(.horizontal, 16)
        .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
        .opacity(isHiddenForSelection ? 0 : 1)
        .allowsHitTesting(interactive)
        .accessibilityHidden(!interactive)
    }
}

/// Compact leading glass capsule header with 32pt avatar, title and subtitle.
private struct ChatCapsuleHeaderView: View {
    let chat: ChatInfo?
    let seed: ChatListItem?
    let subtitle: String?
    let isDeviceChat: Bool
    let hasTwoTrailingActions: Bool
    let tabRouter: TabRouter?
    let onOpenInfo: () -> Void
    let onOpenSearch: () -> Void

    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ChatHeaderAvatarView(chat: chat, seed: seed, size: 32)
                .background { ProfileZoomSource(router: tabRouter, kind: .avatar).padding(-3) }
                .opacity(tabRouter?.profileSources.inFlight == true ? 0 : 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(chat?.name ?? seed?.name ?? "")
                        .font(DiguesTypography.navTitle)
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .lineLimit(1)
                    if isDeviceChat {
                        VerifiedBadgeView(kind: .deviceSystem, size: 15)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(DiguesTypography.navSubtitle)
                        .foregroundStyle(theme.chrome.navBarSecondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: hasTwoTrailingActions ? 156 : 190, alignment: .leading)
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .frame(height: 44)
        .fixedSize()
        .contentShape(Capsule())
        .diguesGlassPill(.panel, interactive: true)
        .background { ProfileZoomSource(router: tabRouter, kind: .title) }
        .opacity(tabRouter?.profileSources.inFlight != true ? 1 : 0)
        .gesture(
            LongPressGesture().exclusively(before: TapGesture()).onEnded { value in
                switch value {
                case .first: onOpenSearch()
                case .second: onOpenInfo()
                }
            }
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpenInfo() }
        .accessibilityAction(named: "Search") { onOpenSearch() }
        .accessibilityHint("Opens the profile")
    }
}

/// Classic centered title capsule placed in `.principal`.
private struct ChatClassicTitleView: View {
    let chat: ChatInfo?
    let seed: ChatListItem?
    let subtitle: String?
    let isDeviceChat: Bool
    let tabRouter: TabRouter?
    let onOpenInfo: () -> Void
    let onOpenSearch: () -> Void

    @Environment(\.diguesTheme) private var theme

    var body: some View {
        FlexibleMinWidthLayout(preferredMinWidth: 150) {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(chat?.name ?? seed?.name ?? "")
                        .font(DiguesTypography.navTitle)
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .lineLimit(1)
                    if isDeviceChat {
                        VerifiedBadgeView(kind: .deviceSystem, size: 15)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(DiguesTypography.navSubtitle)
                        .foregroundStyle(theme.chrome.navBarSecondaryText)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .contentShape(Capsule())
        .diguesGlassPill(.panel, interactive: true)
        .background { ProfileZoomSource(router: tabRouter, kind: .title) }
        .opacity(tabRouter?.profileSources.inFlight != true ? 1 : 0)
        .gesture(
            LongPressGesture().exclusively(before: TapGesture()).onEnded { value in
                switch value {
                case .first: onOpenSearch()
                case .second: onOpenInfo()
                }
            }
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpenInfo() }
        .accessibilityAction(named: "Search") { onOpenSearch() }
        .accessibilityHint("Opens the profile")
    }
}

/// Classic trailing circular avatar button (38pt avatar inside 44pt glass circle).
private struct ChatClassicAvatarButton: View {
    let chat: ChatInfo?
    let seed: ChatListItem?
    let tabRouter: TabRouter?
    let onOpenInfo: () -> Void

    var body: some View {
        Button(action: onOpenInfo) {
            ChatHeaderAvatarView(chat: chat, seed: seed, size: 38)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .background { ProfileZoomSource(router: tabRouter, kind: .avatar) }
                .opacity(tabRouter?.profileSources.inFlight == true ? 0 : 1)
                .diguesGlassCircle(.panel, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile")
    }
}
