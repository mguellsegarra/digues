import Sparkle

/// Release builds check the appcast in Info.plist once a day; Debug builds and tests never start the updater.
@MainActor
enum Updates {
    static let controller = SPUStandardUpdaterController(
        startingUpdater: isRelease, updaterDelegate: nil, userDriverDelegate: nil)

    private static var isRelease: Bool {
        #if DEBUG
            false
        #else
            true
        #endif
    }
}
