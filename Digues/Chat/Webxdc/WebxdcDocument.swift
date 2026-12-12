import Chatmail
import Foundation

/// A document handed to the app by iOS. Only read it after the user picks a recipient.
struct WebxdcDocument: Identifiable {
    let id = UUID()
    let url: URL

    private let inbox: URL

    init?(_ url: URL, inbox: URL = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)) {
        guard url.isFileURL, url.pathExtension.lowercased() == "xdc" else { return nil }
        self.url = url
        self.inbox = inbox
    }

    func send(client: any CoreClient, accountId: Int, chatId: Int) async throws -> PendingChat {
        let copy = try await AttachmentExport.copyDocument(url, validate: validate)
        do {
            try Task.checkCancellation()
            let messageId = try await client.sendMsg(
                accountId: accountId, chatId: chatId,
                data: MessageData(viewtype: "Webxdc", file: copy.url.path, filename: copy.filename))
            await AttachmentExport.discard([copy])
            return PendingChat(accountId: accountId, chatId: chatId, webxdc: PendingWebxdc(messageId: messageId, href: nil))
        } catch {
            await AttachmentExport.discard([copy])
            throw error
        }
    }

    private nonisolated func validate(_ url: URL) throws {
        let files = FileManager.default
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        func inside(_ folder: URL) -> Bool {
            path.hasPrefix(folder.resolvingSymlinksInPath().standardizedFileURL.path + "/")
        }
        let group = files.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, group.map(inside) != true,
            !inside(URL(filePath: NSHomeDirectory())) || inside(inbox)
        else { throw CocoaError(.fileReadNoPermission) }
    }
}
