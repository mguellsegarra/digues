import Chatmail
import Foundation

#if canImport(UIKit)
    import UIKit
#endif

struct SettingsProfile {
    var name: String
    /// The primary address; the rest of the relays are counted on the Relays row.
    var address: String
    /// nil when the relays couldn't be listed.
    var relayCount: Int?
    /// nil when core couldn't be read, so saving never mistakes that for an empty bio.
    var bio: String?
    var avatarPath: String?
    #if canImport(UIKit)
        var avatar: UIImage?
    #endif
    var color: String?

    /// "Digues 0.2.0 (11, 4dce2bd)"; the commit comes from the Stamp Commit build phase.
    static let versionLine: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = [info["CFBundleVersion"], info["DiguesCommit"]]
            .compactMap { $0 as? String }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return build.isEmpty ? "Digues \(version)" : "Digues \(version) (\(build))"
    }()

    static func load(_ client: any CoreClient, accountId: Int) async -> Self {
        async let name = client.getConfig(accountId: accountId, key: "displayname")
        async let bio = client.getConfig(accountId: accountId, key: "selfstatus")
        async let transports = client.listTransports(accountId: accountId)
        async let ownContact = client.getContact(accountId: accountId, contactId: 1)
        let contact = try? await ownContact
        // A failed read stays nil so it is never saved back as empty.
        let readBio: String? = try? await bio ?? ""
        let path = contact?.profileImage
        #if canImport(UIKit)
            let avatar = path.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }
            return Self(
                name: (try? await name) ?? "",
                address: contact?.address ?? "",
                relayCount: (try? await transports)?.count,
                bio: readBio,
                avatarPath: path,
                avatar: avatar,
                color: contact?.color)
        #else
            return Self(
                name: (try? await name) ?? "",
                address: contact?.address ?? "",
                relayCount: (try? await transports)?.count,
                bio: readBio,
                avatarPath: path,
                color: contact?.color)
        #endif
    }

    /// Computes only the profile config keys that changed since the last successful read.
    /// When `originalBio` is nil (bio failed to load), bio is only written if the user entered a non-empty value.
    nonisolated static func changedConfig(
        originalName: String,
        originalBio: String?,
        draftName: String,
        draftBio: String
    ) -> [String: String?] {
        var changes: [String: String?] = [:]
        if draftName != originalName {
            changes["displayname"] = draftName.trimmingCharacters(in: .whitespaces)
        }
        if let originalBio {
            if draftBio != originalBio {
                changes["selfstatus"] = draftBio.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            let trimmed = draftBio.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                changes["selfstatus"] = trimmed
            }
        }
        return changes
    }
}
