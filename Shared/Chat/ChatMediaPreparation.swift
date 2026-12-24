import Chatmail
import Foundation

extension ChatStore {
    /// Decodes what the rows' first frame needs (thumbnails, voice duration and waveform), so a row never appears
    /// with a placeholder that fills in a moment later. Cached entries return at once, so a warm reload costs nothing.
    /// Link previews come from the network and can't be waited for; they only start loading here.
    static func prepareMedia(_ messages: some Sequence<ChatMessage>, accountId: Int? = nil) async {
        var links: [URL] = []
        let cleans = UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            // Decode newest first so visible rows finish before a preload timeout.
            for message in messages.reversed() {
                // A single emoji drawn as a sticker warms like one, so it never shows the skeleton first.
                let emojiSticker =
                    message.file == nil && BubbleContentKind(message) == .emoji
                    ? StickerLibrary.shared.animatedEmojiPath(for: message.text) : nil
                guard let file = message.file ?? emojiSticker, message.downloadState ?? "Done" == "Done" else {
                    // Only plain text rows get a card; a picture still downloading doesn't.
                    if LinkPreviewStore.isEnabled, message.viewType == "Text", !message.text.isEmpty,
                        let url = MessageLinks.firstWebURL(
                            in: PastedLinkCleaner.cleanedReceived(message, enabled: cleans) ?? message.text),
                        !LinkPreviewStore.isWarm(url)
                    {
                        links.append(url)
                    }
                    continue
                }
                // At most four decodes at once.
                if running == 4 {
                    await group.next()
                    running -= 1
                }
                switch BubbleContentKind(message) {
                case .sticker where message.isLottieSticker, .emoji:
                    if LottieSticker.cached(file) == nil || LottieSticker.posterFrame(file) == nil {
                        group.addTask { await LottieSticker.prepareForChat(file) }
                        running += 1
                    }
                case .media, .sticker:
                    let isVideo = message.viewType == "Video"
                    let isSpoiler = message.isSpoiler
                    if BubbleImageCache.cached(file) == nil || (isSpoiler && SpoilerCoverCache.cached(file) == nil) {
                        group.addTask {
                            if isSpoiler { _ = await SpoilerCoverCache.load(file, isVideo: isVideo) }
                            _ = await BubbleImageCache.load(file, isVideo: isVideo)
                        }
                        running += 1
                    }
                case .voice:
                    let url = URL(fileURLWithPath: file)
                    if VoiceWaveforms.cached(url) == nil {
                        group.addTask { _ = try? await VoiceWaveforms.shared.envelope(url) }
                        running += 1
                    }
                case .file where message.viewType == "Webxdc" && StickerPackInstall.isPack(message.fileName):
                    if let accountId,
                        StickerPackInstall.shared.state(accountId: accountId, messageId: message.id) == nil
                    {
                        group.addTask {
                            await StickerPackInstall.shared.load(
                                accountId: accountId, chatId: message.chatId, messageId: message.id,
                                file: file, library: .shared)
                        }
                        running += 1
                    }
                case .text, .file, .call, .location:
                    break
                }
            }
        }
        guard !links.isEmpty, PowerSaving.shared.allows(.preloadMedia) else { return }
        // One at a time, newest first; the caller doesn't wait for the network.
        Task { [links] in
            // Turning received previews off stops the queue even while sending ones keep fetching allowed.
            for url in links.reversed() where LinkPreviewStore.isEnabled { _ = await LinkPreviewStore.load(url) }
        }
    }
}
