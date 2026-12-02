import AppKit
import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor
struct NotificationAvatarTests {
    @Test func aChatWithoutAPhotoGetsAnInitialsPicture() throws {
        let json =
            ##"{"id":10,"name":"Design Team","color":"#876492","chatType":"Group","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true,"isUnpromoted":false,"isProtected":false,"isEncrypted":true}"##
        let chat = try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
        let png = try #require(AppModel().initialsAvatar(chat))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide >= 120 && image.pixelsHigh == image.pixelsWide)
    }
}
