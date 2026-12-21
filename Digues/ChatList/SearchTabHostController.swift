import Chatmail
import SwiftUI
import UIKit

/// Hosts Digues chat search inside a native `UISearchTab` so the iOS 26/27 tab bar shows
/// the detached floating search circle and morphs it into a bottom search field above the keyboard.
@MainActor
final class SearchTabHostController: UIViewController, UISearchResultsUpdating, UISearchBarDelegate,
    UISearchControllerDelegate
{
    let router: TabRouter
    let search: ChatListSearch
    let searchController = UISearchController(searchResultsController: nil)
    private let session: CoreSession
    private let chats: ChatListStore
    private let contacts: ContactsStore
    private let model: AppModel
    private var openingTask: Task<Void, Never>?
    private var openingGeneration = 0
    private var contentHost: UIViewController?

    init(
        session: CoreSession,
        chats: ChatListStore,
        contacts: ContactsStore,
        model: AppModel,
        router: TabRouter
    ) {
        self.session = session
        self.chats = chats
        self.contacts = contacts
        self.model = model
        self.router = router
        self.search = ChatListSearch(client: session.client, accountId: chats.accountId)
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Search")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(session:chats:contacts:model:router:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "Search")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.hidesSearchBarWhenScrolling = false
        searchController.searchResultsUpdater = self
        searchController.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.automaticallyShowsCancelButton = true
        searchController.searchBar.delegate = self
        searchController.searchBar.placeholder = String(localized: "Search")
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.autocorrectionType = .no
        navigationItem.searchController = searchController
        definesPresentationContext = true

        let root = SearchTabRootView(
            session: session,
            chats: chats,
            search: search,
            open: { [weak self] route in self?.open(route) }
        )
        let host = router.host(root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        contentHost = host
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        openingGeneration += 1
        openingTask?.cancel()
        openingTask = nil
    }

    // MARK: UISearchResultsUpdating & UISearchBarDelegate

    func updateSearchResults(for searchController: UISearchController) {
        let next = searchController.searchBar.text ?? ""
        if search.query != next {
            openingGeneration += 1
            openingTask?.cancel()
            search.query = next
        }
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        openingGeneration += 1
        openingTask?.cancel()
        search.query = ""
        search.scope = .all
    }

    // MARK: Routing

    private func open(_ route: ChatListRoute) {
        switch route {
        case .chat(let id):
            guard openingTask == nil else { return }
            searchController.searchBar.resignFirstResponder()
            openingGeneration += 1
            let generation = openingGeneration
            openingTask = Task { [weak self] in
                guard let self else { return }
                defer { if openingGeneration == generation { openingTask = nil } }
                await router.openChat(id, session: session, accountId: chats.accountId, seed: chats.item(id))
            }
        case .search(let item, let messageId):
            guard openingTask == nil else { return }
            if let messageId, !search.hits.contains(where: { $0.id == messageId && $0.chat.id == item.id }) {
                return
            }
            search.remember(item)
            searchController.searchBar.resignFirstResponder()
            openingGeneration += 1
            let generation = openingGeneration
            openingTask = Task { [weak self] in
                guard let self else { return }
                defer { if openingGeneration == generation { openingTask = nil } }
                await router.openChat(
                    item.id, session: session, accountId: chats.accountId, seed: item, messageId: messageId)
            }
        case .contact(let contact):
            guard openingTask == nil, search.contacts.contains(where: { $0.id == contact.id }) else { return }
            openPeerChat { [contacts] in try await contacts.chatId(for: contact) }
        case .address(let address):
            guard openingTask == nil, search.newAddress == address else { return }
            openPeerChat { [contacts] in try await contacts.chatId(forAddress: address) }
        case .archive:
            break
        }
    }

    private func openPeerChat(_ chatId: @escaping () async throws -> Int?) {
        searchController.searchBar.resignFirstResponder()
        openingGeneration += 1
        let generation = openingGeneration
        openingTask = Task { [weak self] in
            guard let self else { return }
            defer { if openingGeneration == generation { openingTask = nil } }
            do {
                guard let id = try await chatId() else { return }
                guard !Task.isCancelled, case .ready(let activeAccount) = model.phase, activeAccount == chats.accountId else {
                    return
                }
                search.remember(id)
                await router.openChat(id, session: session, accountId: chats.accountId, seed: chats.item(id))
            } catch {
                guard !Task.isCancelled else { return }
                model.linkPrompt = LinkPrompt(title: String(localized: "Search"), message: error.localizedDescription)
            }
        }
    }
}

private struct SearchTabRootView: View {
    let session: CoreSession
    let chats: ChatListStore
    let search: ChatListSearch
    let open: (ChatListRoute) -> Void

    var body: some View {
        ChatListSearchResults(search: search, home: chats, usesBottomSearchBar: true, open: open)
            .coreEvents(session.events) { [search] in search.handle($0) }
            .task(id: search.revision) {
                if search.term.isEmpty { await search.loadRecentItems() }
            }
            .onAppear {
                if search.finished { search.restart() }
            }
    }
}
