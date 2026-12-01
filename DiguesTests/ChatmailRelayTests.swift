import Testing

@testable import Digues

struct ChatmailRelayTests {
    @Test func countsContactsPerRelayDomain() {
        let counts = ChatmailRelay.domainCounts(of: [
            "a@Nine.Testrun.org", "b@nine.testrun.org", "c@chat.example", "broken", "@x", "d@",
        ])
        #expect(counts == ["nine.testrun.org": 2, "chat.example": 1])
    }
}
