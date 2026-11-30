import Foundation

/// Public chatmail relays, same curated list as Parla GTK (src/relay_picker.vala), from https://chatmail.at/relays.
/// The first entry is the default.
struct ChatmailRelay: Identifiable, Hashable {
    let domain: String
    let location: String
    var id: String { domain }

    /// `DCACCOUNT` link that core turns into a new chatmail address on this relay.
    var accountQR: String { "DCACCOUNT:https://\(domain)/new" }

    static let all: [ChatmailRelay] = [
        .init(domain: "nine.testrun.org", location: "Default"),
        .init(domain: "mehl.cloud", location: "German"),
        .init(domain: "mailchat.pl", location: "Poland"),
        .init(domain: "chatmail.woodpeckersnest.space", location: "Italy"),
        .init(domain: "chatmail.culturanerd.it", location: "Italy"),
        .init(domain: "chat.adminforge.de", location: "Falkenstein, Germany"),
        .init(domain: "chika.aangat.lahat.computer", location: "Santa Clara, USA"),
        .init(domain: "tarpit.fun", location: "Nuremberg, Germany"),
        .init(domain: "d.gaufr.es", location: "Roubaix, France"),
        .init(domain: "chtml.ca", location: "Quebec, Canada"),
        .init(domain: "chatmail.au", location: "Melbourne, Australia"),
        .init(domain: "e2ee.wang", location: "Johannesburg, South Africa"),
        .init(domain: "chat.privittytech.com", location: "Bangalore, India"),
        .init(domain: "e2ee.im", location: "Orastie, Romania"),
        .init(domain: "chatmail.email", location: "Warsaw, Poland"),
        .init(domain: "danneskjold.de", location: "Helsinki, Finland"),
        .init(domain: "chat.in-the.eu", location: "Falkenstein, Germany"),
        .init(domain: "chat.nuvon.app", location: "Prague, Czechia"),
        .init(domain: "nibblehole.com", location: "Zug, Switzerland"),
        .init(domain: "chat.zashm.org", location: "Lviv, Ukraine"),
        .init(domain: "chat.sus.fr", location: "Iceland/Japan/Kenya/South Africa"),
        .init(domain: "delta.thelab.uno", location: "Gravelines, France"),
        .init(domain: "chat.vim.wtf", location: "Frankfurt, Germany"),
        .init(domain: "uninterest.ing", location: "Elk Grove Village, USA"),
        .init(domain: "sweetfern.net", location: "Ashburn, USA"),
        .init(domain: "delta.disobey.net", location: "Roon, Netherlands"),
    ]
}
