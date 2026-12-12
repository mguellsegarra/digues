import Chatmail
import Foundation

/// One contact parsed from a vCard file by core's `parse_vcard`.
struct VCardContact: Decodable, Sendable, Equatable {
    let addr: String
    let displayName: String
    let key: String?
    /// Profile photo encoded as Base64, when present in the vCard.
    let profileImage: String?
    /// Hex colour string from core (e.g. `#3b82f6`).
    let color: String
    let timestamp: Int64?

    var shownName: String { displayName.isEmpty ? addr : displayName }
    var subtitle: String? { addr.isEmpty || addr == shownName ? nil : addr }
}

/// How the first contact of a vCard relates to the active profile.
enum VCardContactStatus: Equatable, Sendable {
    case unknown
    case known(Int)
    case blocked
    case own
}

/// Parsed vCard payload cached on a message so the bubble's first frame needs no async read.
struct VCardMessageData: Equatable, Sendable {
    let file: String
    let contacts: [VCardContact]
    let firstStatus: VCardContactStatus
}

extension CoreClient {
    func makeVCard(accountId: Int, contactIds: [Int]) async throws -> String {
        try await request("make_vcard", [accountId, contactIds], as: String.self)
    }

    func parseVCard(path: String) async throws -> [VCardContact] {
        try await request("parse_vcard", [path], as: [VCardContact].self)
    }

    func importVCard(accountId: Int, path: String) async throws -> [Int] {
        try await request("import_vcard", [accountId, path], as: [Int].self)
    }
}
