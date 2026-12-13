import Testing

@testable import Digues

struct MediaFlightTurnsTests {
    @Test func rowsTakeTheirTurnsInSendOrderEvenWhenOneWontFly() {
        var turns = Turns<String>()
        turns.load(["a", nil, "c"], now: 0)
        #expect(turns.take(1, for: "row1", now: 0.1) == ["a"])
        // The item core sent as a file takes its turn without a picture, so the next row keeps its own.
        #expect(turns.take(1, for: "row2", now: 0.2) == [nil])
        #expect(turns.take(1, for: "row3", now: 0.3) == ["c"])
        #expect(!turns.waiting(now: 0.3))
    }

    @Test func anAlbumTakesOneTurnPerPictureAndLaterPicturesJoinIt() {
        var turns = Turns<String>()
        turns.load(["a", "b", "c"], now: 0)
        #expect(turns.take(2, for: "album", now: 0.1) == ["a", "b"])
        #expect(turns.owns("album", now: 0.5))
        #expect(!turns.owns("other", now: 0.5))
        #expect(turns.take(5, for: "album", now: 0.5) == ["c"])
    }

    @Test func turnsExpireTwoSecondsAfterTheLastOneWasTaken() {
        var turns = Turns<String>()
        turns.load(["a", "b"], now: 0)
        #expect(turns.take(1, for: "row", now: 1.5) == ["a"])
        #expect(turns.owns("row", now: 3.4))
        #expect(!turns.owns("row", now: 3.6))
        #expect(turns.take(1, for: "late", now: 3.6).isEmpty)
    }
}
