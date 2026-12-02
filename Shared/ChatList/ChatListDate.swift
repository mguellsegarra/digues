import Chatmail
import Foundation

enum ChatListDate {
    /// Time today, weekday within the last week, day/month this year, day/month/year before.
    /// Format styles are cached by the system, so a row render allocates no formatter.
    static func format(_ date: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(
                Date.FormatStyle(
                    date: .omitted, time: .shortened, locale: locale,
                    calendar: calendar, timeZone: calendar.timeZone))
        }
        let startOfToday = calendar.startOfDay(for: now)
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day, days < 7,
            days > 0
        {
            return date.formatted(style.weekday(.abbreviated))
        }
        let dayMonth = style.day(.twoDigits).month(.twoDigits)
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(sameYear ? dayMonth : dayMonth.year(.twoDigits))
    }
}

extension ChatListItem {
    var lastUpdatedDate: Date? { lastUpdated.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
}

extension MessageDeliveryStatus {
    /// Maps core message states (DC_STATE_OUT_*) to checkmarks. Incoming states map to nil.
    init?(coreState: Int) {
        switch coreState {
        case 20: self = .sending
        case 24: self = .failed
        case 26: self = .delivered
        case 28: self = .read
        default: return nil
        }
    }
}
