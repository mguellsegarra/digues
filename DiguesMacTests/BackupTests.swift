import Foundation
import Testing

@testable import Digues

struct BackupTests {
    @Test(arguments: [BackupOperation.export(7), .restore(.ready(accountId: 7))])
    func backupPickerCannotStartAgainstAnotherProfileOrDuringSetup(action: BackupOperation) {
        let original = AppModel.Phase.ready(accountId: 7)
        #expect(action.canStart(in: original, settingUp: false))
        #expect(!action.canStart(in: .ready(accountId: 8), settingUp: false))
        #expect(!action.canStart(in: original, settingUp: true))
    }

    @Test func welcomeRestoreCannotReplaceAProfileActivatedAfterThePickerOpened() {
        let onboarding = BackupOperation.restore(.onboarding)
        #expect(onboarding.canStart(in: .onboarding, settingUp: false))
        #expect(!onboarding.canStart(in: .ready(accountId: 7), settingUp: false))
    }

    @Test func launchSweepsUnfinishedArchivesAndTheStoresOfProcessesThatAreGone() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: "BackupTests-\(UUID().uuidString)")
        defer { try? files.removeItem(at: directory) }
        let archive = directory.appending(path: "Digues-backup/\(UUID().uuidString)")
        let gone = directory.appending(path: "digues-temp-\(pid_t.max - 1)")
        let running = directory.appending(path: "digues-temp-\(getpid())")
        let unrelated = directory.appending(path: "digues-temp-notes")
        for folder in [archive, gone, running, unrelated] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        await BackupSettingsViewController.sweepLeftovers(in: directory)

        let left = try files.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(left == [running, unrelated].map(\.lastPathComponent).sorted())
    }
}
