import Foundation
import Testing

@testable import Digues

struct CallBubbleTests {
    @Test func callInfoDecodesCoreStates() throws {
        let json = #"{"sdpOffer":"v=0","hasVideo":true,"state":{"kind":"Completed","duration":125}}"#
        let info = try JSONDecoder().decode(CallInfo.self, from: Data(json.utf8))
        #expect(info == CallInfo(hasVideo: true, state: .completed(seconds: 125)))
        let missed = #"{"sdpOffer":"","hasVideo":false,"state":{"kind":"Missed"}}"#
        #expect(try JSONDecoder().decode(CallInfo.self, from: Data(missed.utf8)).state == .missed)
    }

    static let titles: [(CallInfo.State, Bool, String, Bool)] = [
        (.completed(seconds: 60), false, "Incoming Call", true),
        (.completed(seconds: 60), true, "Outgoing Call", true),
        (.missed, false, "Missed Call", false),
        (.declined, false, "Missed Call", false),
        (.declined, true, "Cancelled Call", false),
        (.canceled, true, "Cancelled Call", false),
        (.alerting, true, "Outgoing Call", true),
    ]

    @Test(arguments: titles)
    func titleAndArrowFollowTheState(state: CallInfo.State, isOutgoing: Bool, title: String, isSuccessful: Bool) {
        let summary = CallBubbleRow.summary(CallInfo(hasVideo: false, state: state), isOutgoing: isOutgoing, fallback: "")
        #expect(summary.title == title)
        #expect(summary.isSuccessful == isSuccessful)
    }

    @Test func withoutCallInfoTheCoreTextNamesTheCall() {
        let summary = CallBubbleRow.summary(nil, isOutgoing: true, fallback: "Outgoing video call\n5 minutes")
        #expect(summary.title == "Outgoing video call")
    }

    @Test(arguments: [(0, false), (1, false), (2, true)])
    func onlyACallLongerThanASecondShowsItsDuration(seconds: Int, showsDuration: Bool) {
        let date = Date(timeIntervalSince1970: 0)
        let time = date.formatted(date: .omitted, time: .shortened)
        let subtitle = CallBubbleRow.subtitle(date: date, info: CallInfo(hasVideo: false, state: .completed(seconds: seconds)))
        #expect((subtitle != time) == showsDuration)
    }

    @Test func durationKeepsOnlyItsLargestUnit() {
        let date = Date(timeIntervalSince1970: 0)
        let subtitle = CallBubbleRow.subtitle(date: date, info: CallInfo(hasVideo: false, state: .completed(seconds: 125)))
        let twoMinutes = Duration.seconds(120).formatted(.units(allowed: [.minutes], width: .wide))
        #expect(subtitle.hasSuffix(twoMinutes))
    }

    @Test func ringbackIsASixSecondMonoWAV() {
        let wav = CallManager.ringbackTone
        #expect(wav.prefix(4) == Data("RIFF".utf8))
        #expect(wav.count == 44 + 16000 * 6 * 2)
    }
}
