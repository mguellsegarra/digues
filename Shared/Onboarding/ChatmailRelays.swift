import Foundation

/// Public chatmail relays, led by Digues's own push-capable relay followed by the curated list from https://chatmail.at/relays.
/// The first entry is the default.
struct ChatmailRelay: Identifiable, Hashable {
    let domain: String
    let location: String
    var id: String { domain }

    /// `DCACCOUNT` link that core turns into a new chatmail address on this relay.
    var accountQR: String { "DCACCOUNT:https://\(domain)/new" }

    static let pushDomain = "chat.digues.me"
    static let maxRelays = 5

    static let all: [ChatmailRelay] = [
        .init(
            domain: pushDomain,
            location: String(localized: "relay.location.default", defaultValue: "Default", comment: "Where a relay server is")),
        .init(domain: "nine.testrun.org", location: String(localized: "Germany", comment: "Where a relay server is")),
        .init(domain: "mehl.cloud", location: String(localized: "Germany", comment: "Where a relay server is")),
        .init(domain: "mailchat.pl", location: String(localized: "Poland", comment: "Where a relay server is")),
        .init(domain: "chatmail.woodpeckersnest.space", location: String(localized: "Italy", comment: "Where a relay server is")),
        .init(domain: "chatmail.culturanerd.it", location: String(localized: "Italy", comment: "Where a relay server is")),
        .init(
            domain: "chat.adminforge.de", location: String(localized: "Falkenstein, Germany", comment: "Where a relay server is")),
        .init(
            domain: "chika.aangat.lahat.computer",
            location: String(localized: "Santa Clara, USA", comment: "Where a relay server is")),
        .init(domain: "tarpit.fun", location: String(localized: "Nuremberg, Germany", comment: "Where a relay server is")),
        .init(domain: "d.gaufr.es", location: String(localized: "Roubaix, France", comment: "Where a relay server is")),
        .init(domain: "chtml.ca", location: String(localized: "Quebec, Canada", comment: "Where a relay server is")),
        .init(domain: "chatmail.au", location: String(localized: "Melbourne, Australia", comment: "Where a relay server is")),
        .init(domain: "e2ee.wang", location: String(localized: "Johannesburg, South Africa", comment: "Where a relay server is")),
        .init(
            domain: "chat.privittytech.com", location: String(localized: "Bangalore, India", comment: "Where a relay server is")),
        .init(domain: "e2ee.im", location: String(localized: "Orastie, Romania", comment: "Where a relay server is")),
        .init(domain: "chatmail.email", location: String(localized: "Warsaw, Poland", comment: "Where a relay server is")),
        .init(domain: "danneskjold.de", location: String(localized: "Helsinki, Finland", comment: "Where a relay server is")),
        .init(domain: "chat.in-the.eu", location: String(localized: "Falkenstein, Germany", comment: "Where a relay server is")),
        .init(domain: "chat.nuvon.app", location: String(localized: "Prague, Czechia", comment: "Where a relay server is")),
        .init(domain: "nibblehole.com", location: String(localized: "Zug, Switzerland", comment: "Where a relay server is")),
        .init(domain: "chat.zashm.org", location: String(localized: "Lviv, Ukraine", comment: "Where a relay server is")),
        .init(
            domain: "chat.sus.fr",
            location: String(localized: "Iceland/Japan/Kenya/South Africa", comment: "Where a relay server is")),
        .init(domain: "delta.thelab.uno", location: String(localized: "Gravelines, France", comment: "Where a relay server is")),
        .init(domain: "chat.vim.wtf", location: String(localized: "Frankfurt, Germany", comment: "Where a relay server is")),
        .init(
            domain: "uninterest.ing", location: String(localized: "Elk Grove Village, USA", comment: "Where a relay server is")),
        .init(domain: "sweetfern.net", location: String(localized: "Ashburn, USA", comment: "Where a relay server is")),
        .init(domain: "delta.disobey.net", location: String(localized: "Roon, Netherlands", comment: "Where a relay server is")),
    ]
}

extension ChatmailRelay {
    enum PushRelayState: Equatable, Sendable {
        case notNeeded
        case canAdd
        case full
    }

    /// Domains known to be chatmail relays (curated list plus core's built-in candidates), so classic email
    /// accounts and unknown custom servers aren't prompted to add the push relay.
    nonisolated static let knownChatmailDomains: Set<String> = Set(all.map(\.domain)).union([
        "c2.testrun.org", "testrun.org", "chatmail.cat",
    ])

    /// Whether a profile with these relay addresses needs `pushDomain` added to receive iOS push notifications.
    nonisolated static func pushRelayState(for addresses: [String]) -> PushRelayState {
        guard !addresses.isEmpty else { return .notNeeded }
        let domains = domainCounts(of: addresses)
        guard !domains.keys.contains(pushDomain) else { return .notNeeded }
        guard domains.keys.contains(where: { knownChatmailDomains.contains($0) }) else { return .notNeeded }
        return addresses.count >= maxRelays ? .full : .canAdd
    }

    /// Relay domains from contact addresses with how many contacts use each, like Parla GTK's "Discover from Contacts".
    nonisolated static func domainCounts(of addresses: [String]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for address in addresses {
            guard let at = address.lastIndex(of: "@") else { continue }
            let domain = address[address.index(after: at)...].trimmingCharacters(in: .whitespaces).lowercased()
            guard at > address.startIndex, !domain.isEmpty else { continue }
            counts[domain, default: 0] += 1
        }
        return counts
    }
}
