import Chatmail
import Foundation
import Photos
import Testing
import UniformTypeIdentifiers

@testable import Digues

struct AttachmentsMediaTests {
    @Test func viewtypeFollowsFileTypeUnlessSentAsFile() {
        #expect(AttachmentExport.viewtype(for: .jpeg, asFile: false) == "Image")
        #expect(AttachmentExport.viewtype(for: .heic, asFile: false) == "Image")
        #expect(AttachmentExport.viewtype(for: .gif, asFile: false) == "Gif")
        #expect(AttachmentExport.viewtype(for: .mpeg4Movie, asFile: false) == "Video")
        #expect(AttachmentExport.viewtype(for: .quickTimeMovie, asFile: false) == "Video")
        #expect(AttachmentExport.viewtype(for: .pdf, asFile: false) == "File")
        #expect(AttachmentExport.viewtype(for: nil, asFile: false) == "File")
        #expect(AttachmentExport.viewtype(for: .jpeg, asFile: true) == "File")
    }

    @Test func renamedKeepsTheBaseName() {
        #expect(AttachmentExport.renamed("IMG_0001.HEIC", to: "jpg") == "IMG_0001.jpg")
        #expect(AttachmentExport.renamed("clip.mov", to: "mp4") == "clip.mp4")
        #expect(AttachmentExport.renamed("", to: "jpg") == "file.jpg")
    }

    @Test func privateCopiesNeverCollide() throws {
        let a = try AttachmentExport.privateURL(filename: "same.jpg")
        let b = try AttachmentExport.privateURL(filename: "same.jpg")
        #expect(a != b)
        #expect(a.lastPathComponent == "same.jpg")
    }

    @Test func galleryDateIsRelativeForTodayAndYesterday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Madrid"))
        let locale = Locale(identifier: "en_GB")
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 18)))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 14, minute: 5)))
        let yesterday = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 9, minute: 30)))
        let older = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 9)))
        // The clock and date text come from the system formatter; only the relative wording is ours.
        let time = { (date: Date) in
            date.formatted(
                Date.FormatStyle(
                    date: .omitted, time: .shortened, locale: locale,
                    calendar: calendar, timeZone: calendar.timeZone))
        }
        let day = older.formatted(
            Date.FormatStyle(
                date: .numeric, time: .omitted, locale: locale, calendar: calendar,
                timeZone: calendar.timeZone))
        #expect(MediaViewerFormat.date(today, now: now, calendar: calendar, locale: locale) == "today at \(time(today))")
        #expect(
            MediaViewerFormat.date(yesterday, now: now, calendar: calendar, locale: locale) == "yesterday at \(time(yesterday))")
        #expect(MediaViewerFormat.date(older, now: now, calendar: calendar, locale: locale) == day)
        #expect(!day.contains("at"))
    }

    @Test func videoFitsMediumPreset() {
        #expect(VideoCompressor.outputSize(for: CGSize(width: 1920, height: 1080)) == CGSize(width: 848, height: 478))
        #expect(VideoCompressor.outputSize(for: CGSize(width: 1080, height: 1920)) == CGSize(width: 478, height: 848))
        #expect(VideoCompressor.outputSize(for: CGSize(width: 640, height: 480)) == CGSize(width: 640, height: 480))
        #expect(VideoCompressor.outputSize(for: CGSize(width: 0, height: 0)) == CGSize(width: 2, height: 2))
    }

    @Test func videoDurationSkipsValuesIntCannotHold() {
        #expect(BubbleImageCache.wholeSeconds(65.6) == 66)
        #expect(BubbleImageCache.wholeSeconds(0) == 0)
        for seconds in [Double.nan, .infinity, -.infinity, -3, 1e300] {
            #expect(BubbleImageCache.wholeSeconds(seconds) == nil)
        }
    }

    @Test func photoRequestResumesOnce() async throws {
        let value = try await photoRequest(.default()) { finish in
            finish(.success(1))
            finish(.success(2))
            return PHInvalidImageRequestID
        }
        #expect(value == 1)
    }

    @Test func cancelledPhotoRequestEndsWithoutACallback() async {
        let task = Task {
            try await photoRequest(.default()) { (_: @escaping @Sendable (Result<Int, any Error>) -> Void) in
                PHInvalidImageRequestID
            }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test @MainActor func playersOutsideTheWindowAreReleased() throws {
        func video(_ id: Int) throws -> ChatMessage {
            let json: [String: Any] = [
                "id": id, "chatId": 1, "fromId": 1, "text": "", "state": 20, "file": "/tmp/\(id).mp4",
                "timestamp": 0, "sortTimestamp": 0, "receivedTimestamp": 0,
                "sender": ["id": 1, "displayName": "", "address": "", "color": "#000000"],
                "viewType": "Video", "dimensionsWidth": 0, "dimensionsHeight": 0, "isInfo": false, "systemMessageType": "Unknown",
            ]
            return try JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let cache = PlaybackCache()
        try cache.keep([video(1), video(2)])
        weak let first = cache.players[1]
        let second = cache.players[2]
        try cache.keep([video(2), video(3)])
        #expect(first == nil)
        #expect(cache.players[2] === second)
        #expect(cache.players.keys.sorted() == [2, 3])
    }

    @Test func scrubberTimes() {
        #expect(BubbleFormat.duration(seconds: 0) == "0:00")
        #expect(BubbleFormat.duration(seconds: 65.9) == "1:05")
        #expect(BubbleFormat.duration(seconds: 3725) == "1:02:05")
        #expect(BubbleFormat.duration(seconds: .nan) == "0:00")
        #expect(BubbleFormat.duration(seconds: -4.0) == "0:00")
        #expect(BubbleFormat.duration(seconds: 1e300) == "277777:46:40")  // clamped, never traps
    }

    @Test func scrubberShowsRemainingTime() {
        // abs(floor(time - duration)): 2.3 s into 5 s shows 0:03, the end shows 0:00.
        #expect(BubbleFormat.duration(seconds: VideoScrubber.remaining(time: 2.3, duration: 5)) == "0:03")
        #expect(BubbleFormat.duration(seconds: VideoScrubber.remaining(time: 5, duration: 5)) == "0:00")
        #expect(BubbleFormat.duration(seconds: VideoScrubber.remaining(time: 0, duration: 3725)) == "1:02:05")
    }

    @Test func scrubberTrackInsetWidensOnlyForLongTimes() {
        #expect(VideoScrubber.trackInset("0:05") == 58)
        let long = VideoScrubber.trackInset("1:02:05")
        #expect(long > 58 && long <= 100)
    }
}
