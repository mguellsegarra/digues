import Chatmail
import Foundation
import Testing

@testable import Digues

struct ChatBottomBarTests {
    private func chat(request: Bool = false, canSend: Bool = true, device: Bool = false) throws -> ChatInfo {
        let json =
            ##"{"id":10,"name":"Bob","color":"#876492","chatType":"Single","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":\##(device),"isContactRequest":\##(request),"freshMessageCounter":1,"contactIds":[11],"canSend":\##(canSend)}"##
        return try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
    }

    @Test func aContactRequestShowsTheRequestBarInsteadOfTheComposer() throws {
        // Core can't send to a request, so the bar decides before canSend.
        let request = try chat(request: true, canSend: false)
        #expect(ChatBottomBar.kind(for: request, hasReadDraft: true, hasDraftError: false, isSearching: false) == .request)
        #expect(ChatBottomBar.kind(for: request, hasReadDraft: true, hasDraftError: false, isSearching: true) == .none)
    }

    @Test func anAcceptedChatShowsTheComposerInTheSameSlot() throws {
        let accepted = try chat()
        #expect(ChatBottomBar.kind(for: accepted, hasReadDraft: true, hasDraftError: false, isSearching: false) == .composer)
        #expect(ChatBottomBar.kind(for: accepted, hasReadDraft: false, hasDraftError: true, isSearching: false) == .draftError)
        #expect(ChatBottomBar.kind(for: accepted, hasReadDraft: false, hasDraftError: false, isSearching: false) == .none)
    }

    @Test func otherChatsKeepTheirBars() throws {
        #expect(ChatBottomBar.kind(for: nil, hasReadDraft: true, hasDraftError: false, isSearching: false) == .none)
        let device = try chat(canSend: false, device: true)
        #expect(ChatBottomBar.kind(for: device, hasReadDraft: true, hasDraftError: false, isSearching: false) == .deviceNotice)
        let readOnly = try chat(canSend: false)
        #expect(ChatBottomBar.kind(for: readOnly, hasReadDraft: true, hasDraftError: false, isSearching: false) == .none)
    }
}
