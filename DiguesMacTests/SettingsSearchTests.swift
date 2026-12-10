import Foundation
import Testing

@testable import Digues

struct SettingsSearchTests {
    @Test func aKeywordAndSectionFindTheExactControl() {
        let results = SettingsSearch.rows(for: "  BACKUP   password ")
        #expect(
            results == [
                .heading(SettingsSection.backup.title), .destination(.backup, String(localized: "Passphrase (optional)")),
            ])
        #expect(SettingsSearch.rows(for: " ").contains(.destination(.backup, nil)))
        #expect(SettingsSearch.rows(for: "zzzzzz").isEmpty)
    }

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

    @Test func highQualityKeepsMoreOfALargeVideoWithoutUpscalingSmallClips() {
        let size = CGSize(width: 1920, height: 1080)
        #expect(VideoCompressor.outputSize(for: size).width == 848)
        #expect(VideoCompressor.outputSize(for: size, quality: .high) == size)
        let small = CGSize(width: 320, height: 240)
        #expect(VideoCompressor.outputSize(for: small, quality: .high) == small)
    }
}
