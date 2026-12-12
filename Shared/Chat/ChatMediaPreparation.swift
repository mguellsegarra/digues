import Chatmail
import Foundation

extension ChatStore {
    /// Decodes what the rows' first frame needs (thumbnails, voice duration and waveform), so a row never appears
    /// with a placeholder that fills in a moment later. Cached entries return at once, so a warm reload costs nothing.
    /// Link previews come from the network and can't be waited for; they only start loading here.
    static func prepareMedia(_ messages: some Sequence<ChatMessage>) async {
        var links: [URL] = []
        let cleans = UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for message in messages {
                guard let file = message.file, message.downloadState ?? "Done" == "Done" else {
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
                #if os(iOS)
                    case .sticker where message.isLottieSticker:
                        if LottieSticker.cached(file) == nil {
                            group.addTask { _ = await LottieSticker.animation(file) }
                            running += 1
                        }
                #endif
                case .media, .sticker:
                    let isVideo = message.viewType == "Video"
                    if BubbleImageCache.cached(file) == nil {
                        group.addTask { _ = await BubbleImageCache.load(file, isVideo: isVideo) }
                        running += 1
                    }
                case .voice:
                    let url = URL(fileURLWithPath: file)
                    if VoiceWaveforms.cached(url) == nil {
                        group.addTask { _ = try? await VoiceWaveforms.shared.envelope(url) }
                        running += 1
                    }
                case .text, .file, .emoji, .call, .location:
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
