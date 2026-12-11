import AppKit
import Sparkle

/// Responder-chain actions wired by the main menu. Each action is validated via `validateMenuItem(_:)`.
@MainActor
@objc protocol DiguesMenuActions {
    @objc optional func showAbout(_ sender: Any?)
    @objc optional func openSettings(_ sender: Any?)
    @objc optional func showMainWindow(_ sender: Any?)
    @objc optional func openHelp(_ sender: Any?)
    @objc optional func showShortcuts(_ sender: Any?)
    @objc optional func toggleSyncPause(_ sender: Any?)

    @objc optional func newMessage(_ sender: Any?)
    @objc optional func newGroup(_ sender: Any?)
    @objc optional func newChannel(_ sender: Any?)
    @objc optional func showContacts(_ sender: Any?)
    @objc optional func newContact(_ sender: Any?)
    @objc optional func scanQRCode(_ sender: Any?)
    @objc optional func addContactFromQRImage(_ sender: Any?)

    @objc optional func findInChat(_ sender: Any?)
    @objc optional func quickSwitch(_ sender: Any?)
    @objc optional func toggleSidebarWidth(_ sender: Any?)
    @objc optional func searchAllChats(_ sender: Any?)

    @objc optional func selectNextChat(_ sender: Any?)
    @objc optional func selectPreviousChat(_ sender: Any?)
    @objc optional func jumpToChat(_ sender: Any?)
    @objc optional func openSavedMessages(_ sender: Any?)
    @objc optional func switchProfile(_ sender: Any?)
    @objc optional func toggleChatInfo(_ sender: Any?)
    @objc optional func toggleReadChat(_ sender: Any?)
    @objc optional func toggleMuteChat(_ sender: Any?)
    @objc optional func togglePinChat(_ sender: Any?)
    @objc optional func toggleArchiveChat(_ sender: Any?)
    @objc optional func deleteChat(_ sender: Any?)
}

/// The menu bar, built in code so every title is localized. Only items with working actions appear.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
        let bar = NSMenu()
        bar.addItem(submenu(appMenu()))
        bar.addItem(submenu(fileMenu()))
        bar.addItem(submenu(editMenu()))
        bar.addItem(submenu(chatMenu()))
        bar.addItem(submenu(viewMenu()))
        let window = windowMenu()
        bar.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = helpMenu()
        bar.addItem(submenu(help))
        NSApp.helpMenu = help
        return bar
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Digues")
        menu.addItem(
            withTitle: String(localized: "About Digues"),
            action: #selector(DiguesMenuActions.showAbout(_:)), keyEquivalent: "")
        let updates = menu.addItem(
            withTitle: String(localized: "Check for Updates…"),
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = Updates.controller
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Settings…"),
            action: #selector(DiguesMenuActions.openSettings(_:)), keyEquivalent: ",")
        menu.addItem(.separator())
        // Titled by validateMenuItem, which flips it to Go Online while offline.
        menu.addItem(
            withTitle: String(localized: "Go Offline"),
            action: #selector(DiguesMenuActions.toggleSyncPause(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        let services = NSMenuItem(title: String(localized: "Services"), action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: services.title)
        NSApp.servicesMenu = services.submenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Hide Digues"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = menu.addItem(
            withTitle: String(localized: "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(
            withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit Digues"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "File"))
        menu.addItem(
            withTitle: String(localized: "New Message…"),
            action: #selector(DiguesMenuActions.newMessage(_:)), keyEquivalent: "n")
        let group = menu.addItem(
            withTitle: String(localized: "New Group…"),
            action: #selector(DiguesMenuActions.newGroup(_:)), keyEquivalent: "N")
        group.keyEquivalentModifierMask = [.command, .shift]
        let channel = menu.addItem(
            withTitle: String(localized: "New Channel…"),
            action: #selector(DiguesMenuActions.newChannel(_:)), keyEquivalent: "n")
        channel.keyEquivalentModifierMask = [.command, .option]
        let contacts = menu.addItem(
            withTitle: String(localized: "Contacts…"),
            action: #selector(DiguesMenuActions.showContacts(_:)), keyEquivalent: "C")
        contacts.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "New Contact…"),
            action: #selector(DiguesMenuActions.newContact(_:)), keyEquivalent: "")
        menu.addItem(
            withTitle: String(localized: "Scan QR Code…"),
            action: #selector(DiguesMenuActions.scanQRCode(_:)), keyEquivalent: "")
        menu.addItem(
            withTitle: String(localized: "Add Contact from QR Image…"),
            action: #selector(DiguesMenuActions.addContactFromQRImage(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Close Window"),
            action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let plain = menu.addItem(
            withTitle: String(localized: "Paste and Match Style"), action: #selector(NSTextView.pasteAsPlainText(_:)),
            keyEquivalent: "v")
        plain.keyEquivalentModifierMask = [.command, .option, .shift]
        menu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Find in Chat"),
            action: #selector(DiguesMenuActions.findInChat(_:)), keyEquivalent: "f")
        menu.addItem(
            withTitle: String(localized: "Search All Chats"),
            action: #selector(DiguesMenuActions.searchAllChats(_:)), keyEquivalent: "f"
        ).keyEquivalentModifierMask = [.command, .shift]
        return menu
    }

    private static func chatMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Chat"))

        let next = menu.addItem(
            withTitle: String(localized: "Next Chat"),
            action: #selector(DiguesMenuActions.selectNextChat(_:)), keyEquivalent: "\t")
        next.keyEquivalentModifierMask = [.control]

        let previous = menu.addItem(
            withTitle: String(localized: "Previous Chat"),
            action: #selector(DiguesMenuActions.selectPreviousChat(_:)), keyEquivalent: "\t")
        previous.keyEquivalentModifierMask = [.control, .shift]

        let jumpMenu = NSMenu(title: String(localized: "Jump to Chat"))
        for index in 0..<9 {
            let item = jumpMenu.addItem(
                withTitle: String(localized: "Chat \(index + 1)"),
                action: #selector(DiguesMenuActions.jumpToChat(_:)),
                keyEquivalent: "\(index + 1)")
            item.keyEquivalentModifierMask = [.command]
            item.tag = index
        }
        menu.addItem(submenu(jumpMenu))
        menu.addItem(
            withTitle: String(localized: "Saved Messages"),
            action: #selector(DiguesMenuActions.openSavedMessages(_:)), keyEquivalent: "0")
        let profileMenu = NSMenu(title: String(localized: "Switch Profile"))
        for index in 0..<9 {
            let item = profileMenu.addItem(
                withTitle: String(localized: "Profile \(index + 1)"),
                action: #selector(DiguesMenuActions.switchProfile(_:)), keyEquivalent: "\(index + 1)")
            item.keyEquivalentModifierMask = [.control]
            item.tag = index
        }
        menu.addItem(submenu(profileMenu))
        menu.addItem(.separator())

        menu.addItem(
            withTitle: String(localized: "Chat Info"),
            action: #selector(DiguesMenuActions.toggleChatInfo(_:)), keyEquivalent: "i")
        menu.addItem(.separator())

        let read = menu.addItem(
            withTitle: String(localized: "Mark as Read"),
            action: #selector(DiguesMenuActions.toggleReadChat(_:)), keyEquivalent: "U")
        read.keyEquivalentModifierMask = [.command, .shift]

        let mute = menu.addItem(
            withTitle: String(localized: "Mute"),
            action: #selector(DiguesMenuActions.toggleMuteChat(_:)), keyEquivalent: "M")
        mute.keyEquivalentModifierMask = [.command, .shift]

        let pin = menu.addItem(
            withTitle: String(localized: "Pin"),
            action: #selector(DiguesMenuActions.togglePinChat(_:)), keyEquivalent: "P")
        pin.keyEquivalentModifierMask = [.command, .shift]

        menu.addItem(
            withTitle: String(localized: "Archive"),
            action: #selector(DiguesMenuActions.toggleArchiveChat(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(
            withTitle: String(localized: "Delete Chat…"),
            action: #selector(DiguesMenuActions.deleteChat(_:)), keyEquivalent: "")
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "View"))
        menu.addItem(
            withTitle: String(localized: "Jump to Chat"), action: #selector(DiguesMenuActions.quickSwitch(_:)), keyEquivalent: "k"
        )
        menu.addItem(
            withTitle: String(localized: "Collapse Sidebar"), action: #selector(DiguesMenuActions.toggleSidebarWidth(_:)),
            keyEquivalent: "")
        menu.addItem(.separator())
        let fullScreen = menu.addItem(
            withTitle: String(localized: "Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Window"))
        menu.addItem(
            withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Digues",
            action: #selector(DiguesMenuActions.showMainWindow(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: "")
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Help"))
        menu.addItem(
            withTitle: String(localized: "Digues Help"),
            action: #selector(DiguesMenuActions.openHelp(_:)), keyEquivalent: "")
        menu.addItem(
            withTitle: String(localized: "Keyboard Shortcuts"),
            action: #selector(DiguesMenuActions.showShortcuts(_:)), keyEquivalent: "/")
        return menu
    }
}
