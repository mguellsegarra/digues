// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import Foundation

/// The names one notification is drawn and donated with.
///
/// On iOS a communication notification draws the sender's name in place of `title` and hides `subtitle`,
/// so when several profiles are present the receiving profile travels in both `title` and `displayedSenderName`.
/// The interaction donated to the system keeps `donatedSenderName` alone so suggestions stay clean.
struct NotificationNames: Equatable, Sendable {
    let title: String?
    let displayedSenderName: String?
    let donatedSenderName: String?

    init(title: String?, senderName: String?, recipientAccountName: String?) {
        let trimmedAccount = recipientAccountName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = (title?.isEmpty ?? true) ? nil : (trimmedAccount?.isEmpty == true ? nil : trimmedAccount)

        func decorated(_ name: String, account: String?) -> String {
            guard let account, !name.isEmpty else { return name }
            let isRightToLeft = Self.firstLetterIsRightToLeft(name) ?? Self.firstLetterIsRightToLeft(account) ?? false
            return name + (isRightToLeft ? " ← \(account)" : " → \(account)")
        }

        self.title = title.map { decorated($0, account: account) }
        self.displayedSenderName = senderName.map { decorated($0, account: account) }
        self.donatedSenderName = senderName
    }

    /// Whether the first letter of `string` belongs to a right-to-left script, or nil when it has no letter
    /// (UAX #9 P2: skips digits, punctuation and emoji; leading directional marks decide outright).
    static func firstLetterIsRightToLeft(_ string: String) -> Bool? {
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 0x200F, 0x061C:
                return true
            case 0x200E:
                return false
            default:
                break
            }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                switch scalar.value {
                case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
                    return true
                default:
                    return false
                }
            default:
                continue
            }
        }
        return nil
    }
}
