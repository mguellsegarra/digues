import SwiftUI

/// Confirmation shown above the composer after a sticker pack is added or updated, or one sticker is kept.
struct StickerPackToast: Equatable, Identifiable {
    enum Kind: Equatable {
        case added
        case updated
        /// One sticker kept in a local pack; the toast shows that sticker's file.
        case sticker(file: String)
    }

    let id = UUID()
    let accountId: Int
    let messageId: Int
    let title: String
    let hasAnimatedCover: Bool
    let kind: Kind

    var heading: LocalizedStringKey {
        switch kind {
        case .added: "Stickers Added"
        case .updated: "Stickers Updated"
        case .sticker: "Sticker Added"
        }
    }

    var announcement: String {
        switch kind {
        case .added: String(localized: "Stickers Added, \(title)")
        case .updated: String(localized: "Stickers Updated, \(title)")
        case .sticker: String(localized: "Sticker Added, \(title)")
        }
    }

    static func sticker(file: String, pack: String, accountId: Int, messageId: Int) -> Self {
        Self(accountId: accountId, messageId: messageId, title: pack, hasAnimatedCover: false, kind: .sticker(file: file))
    }

    static func make(
        outcome: StickerPackInstall.Outcome, accountId: Int, messageId: Int, displayTitle: String?
    ) -> Self? {
        switch outcome {
        case .added(let pack):
            Self(
                accountId: accountId, messageId: messageId, title: displayTitle ?? pack.name,
                hasAnimatedCover: pack.cover != nil, kind: .added)
        case .updated(let pack):
            Self(
                accountId: accountId, messageId: messageId, title: displayTitle ?? pack.name,
                hasAnimatedCover: pack.cover != nil, kind: .updated)
        case .failed:
            nil
        }
    }
}

/// Glass toast with the pack's thumbnail on the left and its title on the right; tap dismisses it.
struct StickerPackToastView: View {
    let toast: StickerPackToast
    let onDismiss: () -> Void

    var body: some View {
        ToastView(
            title: toast.heading,
            subtitle: Text(verbatim: toast.title),
            subtitleLineLimit: 1
        ) {
            thumbnail
                .frame(width: 34, height: 34)
        }
        .padding(.horizontal, DiguesMetrics.Navigation.horizontalInset)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var thumbnail: some View {
        if case .sticker(let file) = toast.kind {
            StickerThumbnail(path: file)
        } else {
            packThumbnail
        }
    }

    @ViewBuilder private var packThumbnail: some View {
        let cover = StickerPackInstall.coverKey(accountId: toast.accountId, messageId: toast.messageId)
        if toast.hasAnimatedCover, LottieSticker.cached(cover) != nil {
            LottieStickerView(path: cover, motion: .grid)
        } else if let icon = WebxdcStore.shared.icon(accountId: toast.accountId, messageId: toast.messageId) {
            Image(uiImage: icon).resizable().scaledToFit()
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
        }
    }
}
