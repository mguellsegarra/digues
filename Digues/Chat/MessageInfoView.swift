import Chatmail
import SwiftUI

/// Core's read receipt (`get_message_read_receipts`): who read a message and when, in Unix seconds.
struct MessageReadReceipt: Decodable, Sendable, Equatable {
    let contactId: Int
    let timestamp: Int64
}

/// The part of core's `get_message_info_object` Message Info shows.
struct MessageInfoObject: Decodable, Sendable {
    /// Unix seconds when the message disappears; nil or 0 when it doesn't.
    let ephemeralTimestamp: Int64?
}

/// The status row at the top of the message menu: read, sent, sending, received or not sent.
enum MessageStatusLine {
    enum Kind: Equatable { case sending, sent, read, received, failed }

    /// nil for info messages, which have no row.
    static func make(
        _ message: ChatMessage, isGroup: Bool, receipts: [MessageReadReceipt], readCount: Int? = nil, now: Date = .now,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> (kind: Kind, text: String)? {
        guard !message.isInfo else { return nil }
        if message.isFailed { return (.failed, String(localized: "Not sent")) }
        if !message.isOutgoing {
            let seconds = message.receivedTimestamp > 0 ? message.receivedTimestamp : message.timestamp
            let (day, time) = moment(seconds, now: now, calendar: calendar, locale: locale)
            return switch day {
            case .today: (.received, String(localized: "Received today at \(time)"))
            case .yesterday: (.received, String(localized: "Received yesterday at \(time)"))
            case .other(let date): (.received, String(localized: "Received \(date) at \(time)", comment: "The date has no time"))
            }
        }
        if message.state <= 20 { return (.sending, MessageDeliveryStatus.sending.label) }
        let totalReads = readCount ?? receipts.count
        if isGroup, totalReads > 0 { return (.read, String(localized: "Read by \(totalReads)")) }
        switch MessageDeliveryStatus(coreState: message.state) {
        case .read?:
            guard !isGroup, let read = receipts.map(\.timestamp).max() else { return (.read, MessageDeliveryStatus.read.label) }
            let (day, time) = moment(read, now: now, calendar: calendar, locale: locale)
            return switch day {
            case .today: (.read, String(localized: "Read today at \(time)"))
            case .yesterday: (.read, String(localized: "Read yesterday at \(time)"))
            case .other(let date): (.read, String(localized: "Read \(date) at \(time)", comment: "The date has no time"))
            }
        default:
            // Core only knows the relay took it; there is no delivery time.
            return (.sent, MessageDeliveryStatus.sent.label)
        }
    }

    private enum Day { case today, yesterday, other(String) }

    private static func moment(_ seconds: Int64, now: Date, calendar: Calendar, locale: Locale) -> (Day, String) {
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let base = Date.FormatStyle(
            date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let time = date.formatted(base.hour().minute())
        if calendar.isDate(date, inSameDayAs: now) { return (.today, time) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return (.yesterday, time)
        }
        let day = base.day().month(.abbreviated)
        return (.other(date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? day : day.year())), time)
    }
}

/// Message Info, from the menu's status row or a failed message's red mark: when it was sent, read or received, who
/// read it in a group, when it disappears, why it failed with Resend, and core's full report.
struct MessageInfoView: View {
    let message: ChatMessage
    /// Core's report (`get_message_info`), loaded before the screen is pushed like everything here.
    let details: String
    /// One-to-one: when the other person read it.
    var readAt: Int64?
    /// Groups and outgoing channels: total read receipts from core.
    var readCount: Int?
    /// Groups: who read it and when, first reader first.
    var readers: [Reader] = []
    var disappearsAt: Int64?
    @Environment(\.chatActions) private var actions
    @Environment(\.tabRouter) private var router
    @Environment(\.diguesTheme) private var theme

    struct Reader: Identifiable {
        let contact: PeerContact
        let timestamp: Int64
        var id: Int { contact.id }
    }

    var body: some View {
        List {
            Group {
                Section {
                    if !message.isOutgoing || message.state >= 26 {
                        SettingsValueRow(title: "Sent", value: Self.date(message.timestamp))
                    }
                    if let readAt {
                        SettingsValueRow(title: "delivery.read", value: Self.date(readAt))
                    }
                    if readers.isEmpty, let readCount, readCount > 0 {
                        SettingsValueRow(
                            title: LocalizedStringKey("Reads"),
                            value: readCount.formatted())
                    }
                    if !message.isOutgoing, message.receivedTimestamp > 0 {
                        SettingsValueRow(title: "Received", value: Self.date(message.receivedTimestamp))
                    }
                    if let disappearsAt {
                        SettingsValueRow(title: "Disappears", value: Self.date(disappearsAt))
                    }
                }
                if !readers.isEmpty {
                    Section {
                        ForEach(readers) { reader in
                            HStack(spacing: 12) {
                                AvatarView(
                                    id: reader.contact.id, name: reader.contact.displayName, coreColor: reader.contact.color,
                                    image: reader.contact.profileImage.flatMap {
                                        UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120)
                                    },
                                    size: 32)
                                Text(reader.contact.displayName)
                                    .font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(Self.date(reader.timestamp))
                                    .font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        if let readCount, readCount > 0 {
                            Text("Read by \(readCount)")
                        } else {
                            Text("Read By")
                        }
                    }
                }
                if message.isFailed {
                    Section {
                        if let error = message.error, !error.isEmpty {
                            Text(error).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                        }
                        Button("Resend") {
                            actions.resend(message)
                            router?.pop()
                        }
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                    } header: {
                        Text("Not Sent")
                    }
                }
                Section {
                    Text(details)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(theme.list.primaryText)
                        .textSelection(.enabled)
                } header: {
                    Text("Technical Details")
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Message Info")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Copy", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = details
                    DiguesHaptics.tap()
                }
            }
        }
    }

    private static func date(_ seconds: Int64) -> String {
        Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .shortened)
    }
}
