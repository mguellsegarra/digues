import Chatmail
import CoreGraphics
import Observation

/// Bridge between the horizontal folder pager and the UIKit folder tab bar.
/// `selectedTab` triggers SwiftUI updates only when the active folder changes; 120fps swipe progress is pushed
/// directly through `onProgress` to the UIKit tab bar with zero SwiftUI diffing per frame.
@MainActor @Observable
final class ChatFolderPagerState {
    var selectedTab: ChatFolderTabId = .allChats
    var programmaticSelection = 0
    @ObservationIgnored var currentProgress: CGFloat = 0
    @ObservationIgnored var isSettling = false
    @ObservationIgnored var onProgress: ((_ progress: CGFloat, _ isInteractive: Bool) -> Void)?

    func select(_ tab: ChatFolderTabId, tabs: [ChatFolderTabId]) {
        selectedTab = tab
        programmaticSelection += 1
    }

    func publishProgress(_ progress: CGFloat, isInteractive: Bool) {
        currentProgress = progress
        onProgress?(progress, isInteractive)
    }

    func syncSelection(tabs: [ChatFolderTabId]) {
        guard !tabs.contains(selectedTab) else { return }
        selectedTab = tabs.first ?? .allChats
        publishProgress(0, isInteractive: false)
    }
}
