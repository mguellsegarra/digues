import Chatmail
import Foundation
import Testing

@testable import Digues

struct ICloudProfileTests {
    @Test func onlyPrivateKeysAreKeptWithTheDefaultOneLast() {
        let files = [
            (name: "private-key-default-AA.asc", text: "default"),
            (name: "public-key-default-AA.asc", text: "public"),
            (name: "private-key-7-BB.asc", text: "older"),
        ]
        #expect(ICloudProfile.ordered(files) == ["older", "default"])
    }

    @Test func aSavedProfileIsFoundByAnyCaseAndGoesWhenRemoved() throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        defer { ICloudProfile.remove("anna@example.org", service: service) }
        let saved = ICloudProfile.Saved(
            address: "Anna@example.org", name: "Anna", keys: ["key"],
            transports: [TransportLogin(addr: "Anna@example.org", password: "secret")])
        #expect(ICloudProfile.store(saved, service: service))
        #expect(ICloudProfile.isSaved("anna@EXAMPLE.org", service: service))
        let found = try #require(ICloudProfile.all(service: service).first)
        #expect(found.name == "Anna" && found.keys == ["key"] && found.transports.first?.password == "secret")
        ICloudProfile.remove("ANNA@example.org", service: service)
        #expect(ICloudProfile.all(service: service).isEmpty)
    }

    @Test func aRestoredProfileKeepsMessagesOnTheRelayForTheOtherDevice() async throws {
        let core = FakeChatCore()
        let saved = ICloudProfile.Saved(
            address: "anna@example.org", name: "Anna", keys: ["key"],
            transports: [TransportLogin(addr: "anna@example.org", password: "secret")])
        var confirmedFirst = false
        try await ICloudProfile.restore(saved, into: 1, client: core) { confirmedFirst = core.setup.isEmpty }
        #expect(confirmedFirst)  // the owner check runs before core gets anything
        #expect(core.setup == ["import_self_keys", "displayname=Anna", "bcc_self=1", "add_or_update_transport"])
    }
}
