import Foundation
import Observation

@MainActor @Observable
final class ComposerLinkPreview {
    private(set) var displayedURL: URL?
    private(set) var preview: LinkPreview?
    private(set) var dismissedURL: URL?
    private var requestedURL: URL?
    @ObservationIgnored private var loading: Task<Void, Never>?

    func update(_ url: URL?, cached: @MainActor (URL) -> LinkPreview? = LinkPreviewStore.warm) {
        guard url != requestedURL else { return }
        requestedURL = url
        loading?.cancel()
        displayedURL = nil
        preview = nil
        guard let url, url != dismissedURL else { return }
        if let hit = cached(url), hit.imageFile != nil {
            displayedURL = url
            preview = hit
            return
        }
        loading = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            self?.displayedURL = url
            self?.preview = nil
            let loaded = await LinkPreviewStore.load(url)
            guard !Task.isCancelled, let self, requestedURL == url else { return }
            preview = loaded?.imageFile == nil ? nil : loaded
            displayedURL = preview == nil ? nil : url
        }
    }

    func dismiss() {
        guard let shown = displayedURL else { return }
        dismissedURL = shown
        loading?.cancel()
        displayedURL = nil
        preview = nil
    }

    func reset(dismissed: URL? = nil) {
        update(nil)
        dismissedURL = dismissed
    }

    isolated deinit { loading?.cancel() }
}
