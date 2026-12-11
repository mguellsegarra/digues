import AppKit
import CoreLocation

extension ChatViewController {
    func shareLocation() {
        guard presentedViewControllers?.isEmpty != false, view.window != nil else { return }
        let sheet = ChatLocationSharingController(store: store) { [weak self] coordinate in
            guard let self, store.chat?.canSend == true else { return false }
            let reply = composer.buffer?.reply
            let fragment = composer.buffer?.replyFragment
            let sent = await store.sendLocation(
                latitude: coordinate.latitude, longitude: coordinate.longitude, quoting: reply, fragment: fragment)
            if sent, let reply, composer.buffer?.reply?.id == reply.id, composer.buffer?.replyFragment == fragment {
                composer.buffer?.setReply(nil)
            }
            if sent { composer.onSend?() }
            return sent
        }
        presentAsSheet(sheet)
    }
}

@MainActor
private final class ChatLocationSharingController: NSViewController {
    private let store: ChatStore
    private let sendPlace: (CLLocationCoordinate2D) async -> Bool
    private let sharing = LocationSharing.shared
    private let duration = NSPopUpButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private lazy var current = NSButton(
        title: String(localized: "Send My Current Location"), target: self, action: #selector(send))
    private lazy var live = NSButton(title: "", target: self, action: #selector(startLive))
    private var loop: ObservationLoop?
    private var operation: Task<Void, Never>?
    private var feedback: String?

    init(store: ChatStore, sendPlace: @escaping (CLLocationCoordinate2D) async -> Bool) {
        self.store = store
        self.sendPlace = sendPlace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 440, height: 204))
        let title = NSTextField(labelWithString: String(localized: "Location"))
        title.font = MacTypography.header
        let close = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(closeSheet))
        close.keyEquivalent = "\u{1b}"
        duration.addItems(withTitles: [
            String(localized: "15 minutes"), String(localized: "1 hour"), String(localized: "8 hours"),
        ])
        for (item, seconds) in zip(duration.itemArray, [900, 3600, 28_800]) { item.tag = seconds }
        duration.setAccessibilityLabel(String(localized: "Share your live location for"))
        let liveRow = NSStackView(views: [live, duration])
        liveRow.spacing = 8
        status.font = MacTypography.chatListDate
        status.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, current, liveRow, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(16, after: title)
        for child in [stack, close] { child.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(child) }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),
            close.topAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: 8),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            close.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])
        view = root
        loop = ObservationLoop { [weak self] in self?.update() }
    }

    private var until: Date? { sharing.until(accountId: store.accountId, chatId: store.chatId) }

    private func update() {
        let end = until
        let canSend = store.chat?.canSend == true
        current.isEnabled = operation == nil && canSend
        live.isEnabled = operation == nil && (canSend || end != nil)
        live.title = end == nil ? String(localized: "Share My Live Location") : String(localized: "Stop Sharing Live Location")
        live.action = end == nil ? #selector(startLive) : #selector(stopLive)
        duration.isHidden = end != nil
        duration.isEnabled = live.isEnabled
        status.stringValue =
            feedback ?? end.map { String(localized: "Until \($0.formatted(date: .omitted, time: .shortened))") }
            ?? String(localized: "Chat members see where you are until the time runs out or you stop.")
    }

    @objc private func send() {
        perform { [self] in
            let fix = try await locate()
            return await sendPlace(fix.coordinate)
        }
    }

    @objc private func startLive() {
        guard until == nil, let seconds = duration.selectedItem?.tag else { update(); return }
        perform { [self] in
            _ = try await locate()
            guard store.chat?.canSend == true, until == nil else { return false }
            try await sharing.start(accountId: store.accountId, chatId: store.chatId, for: TimeInterval(seconds))
            return true
        }
    }

    @objc private func stopLive() {
        guard until != nil else { update(); return }
        perform { [self] in
            try await sharing.stop(accountId: store.accountId, chatId: store.chatId)
            return true
        }
    }

    private func locate() async throws -> CLLocation {
        feedback = String(localized: "Locating…")
        update()
        let fix = try await Self.currentLocation { [weak self] waiting in
            guard let self else { return }
            // The location prompt can open behind other windows.
            feedback = waiting ? String(localized: "Waiting for permission…") : String(localized: "Locating…")
            update()
        }
        try Task.checkCancellation()
        return fix
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Bool) {
        guard operation == nil else { return }
        feedback = nil
        operation = Task { [weak self] in
            guard let self else { return }
            defer { operation = nil; update() }
            do {
                let sent = try await action()
                guard !Task.isCancelled else { return }
                if sent { closeSheet() } else { feedback = store.error ?? String(localized: "Couldn't share location") }
            } catch let error as CLError where error.code == .denied {
                feedback = String(localized: "Location access is off")
            } catch is CLError {
                if !Task.isCancelled { feedback = String(localized: "Location unavailable") }
            } catch {
                if !Task.isCancelled { feedback = error.localizedDescription }
            }
        }
        update()
    }

    /// Gives up after a minute so the sheet never stays on "Locating…"; the permission prompt counts toward it.
    private static func currentLocation(waiting: @escaping @MainActor @Sendable (Bool) -> Void) async throws -> CLLocation {
        try await withThrowingTaskGroup(of: CLLocation.self) { group in
            group.addTask { try await firstFix(waiting: waiting) }
            group.addTask {
                try await Task.sleep(for: .seconds(60))
                throw CLError(.locationUnknown)
            }
            defer { group.cancelAll() }
            guard let fix = try await group.next() else { throw CLError(.locationUnknown) }
            return fix
        }
    }

    private static func firstFix(waiting: @MainActor (Bool) -> Void) async throws -> CLLocation {
        var asking = false
        for try await update in CLLocationUpdate.liveUpdates() {
            try Task.checkCancellation()
            if update.authorizationRequestInProgress != asking {
                asking.toggle()
                waiting(asking)
            }
            if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                throw CLError(.denied)
            }
            // "Unavailable" is often only the first answer; the caller's timeout decides when to give up.
            if let fix = update.location, fix.horizontalAccuracy >= 0, abs(fix.timestamp.timeIntervalSinceNow) < 60 { return fix }
        }
        throw CLError(.locationUnknown)
    }

    @objc private func closeSheet() {
        operation?.cancel()
        presentingViewController?.dismiss(self)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        operation?.cancel()
    }

    isolated deinit { loop?.cancel(); operation?.cancel() }
}
