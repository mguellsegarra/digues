import Foundation
import Testing

@testable import Digues

struct MessageKeyComparisonTests {
    private let first = "1234 5678 90ab cdef 1234\n5678 90ab cdef 1234 5678"
    private let second = "fedc 9876 5432 10fe dcba\n9876 5432 10fe dcba 9876"

    @Test func parsesTwoFingerprintsFromCoreInfo() {
        let info = """
            End-to-end encryption available.

            Fingerprints:

            alice@example.org (verified):
            \(first)

            You (self):
            \(second)

            Relays:
            alice@example.org
            """
        let parsed = MessageKeyComparison.readFingerprints(info)
        #expect(parsed == [first.uppercased(), second.uppercased()])
    }

    @Test func parsesFingerprintsWithoutAddressInHeader() {
        let info = """
            Messages are end-to-end encrypted.
            Fingerprints:

            Me:
            \(first)

            Multi Relay Peer:
            \(second)

            Relays:
            alice@example.org
            """
        let parsed = MessageKeyComparison.readFingerprints(info)
        #expect(parsed == [first.uppercased(), second.uppercased()])
    }

    @Test func parsesV6Fingerprints() {
        let v6First = "1234 5678 90ab cdef 1234\n5678 90ab cdef 1234 5678\n90ab cdef 1234 5678 90ab\ncdef"
        let v6Second = "fedc 9876 5432 10fe dcba\n9876 5432 10fe dcba 9876\n5432 10fe dcba 9876 5432\n10fe"
        let info = """
            alice@example.org (verified):
            \(v6First)

            You (self):
            \(v6Second)
            """
        let parsed = MessageKeyComparison.readFingerprints(info)
        #expect(parsed == [v6First.uppercased(), v6Second.uppercased()])
    }

    @Test func failsClosedOnInvalidFingerprintCountsOrDuplicates() {
        let one = """
            alice@example.org (verified):
            \(first)
            """
        #expect(MessageKeyComparison.readFingerprints(one).isEmpty)

        let third = "aaaa bbbb cccc dddd eeee\n1111 2222 3333 4444 5555"
        let three = """
            alice@example.org (verified):
            \(first)

            bob@example.org (verified):
            \(second)

            You (self):
            \(third)
            """
        #expect(MessageKeyComparison.readFingerprints(three).isEmpty)

        let identical = """
            alice@example.org (verified):
            \(first)

            You (self):
            \(first.uppercased())
            """
        #expect(MessageKeyComparison.readFingerprints(identical).isEmpty)

        let oversized = String(repeating: "a", count: 65537)
        #expect(MessageKeyComparison.readFingerprints(oversized).isEmpty)
    }

    @Test func emojiCodeIsOrderIndependentAndMatchesProtocolVector() {
        let a = first.uppercased()
        let b = second.uppercased()
        let expected = "🌻 ⌛ 💡 🎈 🥕\n🥁 🐢 🐸 🍒 🎾"
        #expect(MessageKeyComparison.emojiCode(a, b) == expected)
        #expect(MessageKeyComparison.emojiCode(b, a) == expected)
    }
}
