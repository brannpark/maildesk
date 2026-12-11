import Combine
import Foundation
import MailDeskDomain

/// A row in the sidebar: an account, or one of the selected account's Gmail folders.
public enum SidebarItem: Hashable {
    case account(UUID)
    case mailbox(String)
}

/// Mail-style sidebar: every account with its unread count, plus rename, sign out, move and
/// remove. The selected account unfolds into Gmail's folders and labels when Gmail's own menu
/// could be moved here.
@MainActor
public final class SidebarViewModel: ObservableObject {
    public struct AccountRow: Identifiable, Equatable {
        public let id: UUID
        /// Just added, address not shown yet: the view draws a placeholder.
        public let isAwaitingAddress: Bool
        public let name: String
        public let detail: String
        public let help: String
        public let initial: String
        public let colorIndex: Int
        public let unread: String?
        public let isBold: Bool
        /// Gmail's menu couldn't be moved here; the reason, for the selected account only.
        public let menuUnavailableReason: String?
        /// Whether the row has the folders chevron, and which way it points.
        public let hasFolders: Bool
        public let foldersCollapsed: Bool
        public let canMoveUp: Bool
        public let canMoveDown: Bool
    }

    public struct MailboxRow: Identifiable, Equatable {
        public let account: UUID
        public let key: String
        public let name: String
        public let icon: String
        public let unread: String?
        public let depth: Int
        public var id: String { "\(account)-\(key)" }
    }

    /// One flat list: each account, with the selected account's folders right below it.
    /// (A DisclosureGroup that appears and disappears inside a sidebar List lays out badly.)
    public enum Row: Identifiable, Equatable {
        case account(AccountRow)
        case mailbox(MailboxRow)

        public var id: String {
            switch self {
            case .account(let row): "account-\(row.id)"
            case .mailbox(let row): "mailbox-\(row.id)"
            }
        }

        public var item: SidebarItem {
            switch self {
            case .account(let row): .account(row.id)
            case .mailbox(let row): .mailbox(row.key)
            }
        }
    }

    /// The rename sheet: which account, and what the field starts with.
    public struct Rename: Identifiable, Equatable {
        public let id: UUID
        public let initialText: String
        public let placeholder: String
    }

    @Published public private(set) var collapsed: Set<UUID> = []
    @Published public var renaming: Rename?

    private let coordinator: AppCoordinator
    private var subscriptions: Set<AnyCancellable> = []

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        for publisher in [coordinator.accounts.objectWillChange, coordinator.unread.objectWillChange,
                          coordinator.pages.objectWillChange] {
            publisher.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subscriptions)
        }
    }

    private var accounts: AccountsInteractor { coordinator.accounts }

    public var totalUnread: String? { UnreadText.total(coordinator.unread.tally.total) }

    /// The selected account's folders, when Gmail's menu has been moved into the sidebar.
    private func mailboxes(for id: UUID) -> [MailboxEntry]? {
        guard id == accounts.selectedID, let snapshot = coordinator.pages.menus[id], snapshot.status == .active else {
            return nil
        }
        return MailboxCatalog.entries(from: snapshot.items, language: snapshot.language)
    }

    public var rows: [Row] {
        let list = accounts.accounts
        return list.enumerated().flatMap { index, account -> [Row] in
            let entries = mailboxes(for: account.id)
            let row = accountRow(account, index: index, count: list.count, hasFolders: entries != nil)
            guard let entries, !collapsed.contains(account.id) else { return [.account(row)] }
            return [.account(row)] + entries.map { entry in
                .mailbox(MailboxRow(account: account.id, key: entry.key, name: entry.name, icon: entry.icon,
                                    unread: UnreadText.badge(entry.count), depth: entry.depth))
            }
        }
    }

    private func accountRow(_ account: Account, index: Int, count: Int, hasFolders: Bool) -> AccountRow {
        let unread = coordinator.unread.tally.count(for: account.id)
        var reason: String?
        if account.id == accounts.selectedID, case .unavailable(let why) = coordinator.pages.menus[account.id]?.status {
            reason = why
        }
        return AccountRow(
            id: account.id, isAwaitingAddress: accounts.awaitingAddress.contains(account.id),
            name: account.shortName, detail: account.email ?? "Not signed in",
            help: account.email ?? account.displayName,
            initial: AvatarStyle.initial(of: account.displayName), colorIndex: AvatarStyle.colorIndex(for: account.id),
            unread: UnreadText.badge(unread), isBold: unread > 0, menuUnavailableReason: reason,
            hasFolders: hasFolders, foldersCollapsed: collapsed.contains(account.id),
            canMoveUp: index > 0, canMoveDown: index < count - 1)
    }

    // MARK: Selection

    /// The Gmail folder on screen is highlighted; otherwise (a search, settings) the account is.
    public var selection: SidebarItem? {
        guard let id = accounts.selectedID else { return nil }
        if let entries = mailboxes(for: id), let current = coordinator.pages.menus[id]?.current,
           let entry = MailboxCatalog.match(current, in: entries) {
            return .mailbox(entry.key)
        }
        return .account(id)
    }

    /// The list's selection changed. Rows appear and disappear as Gmail's menu updates, and the
    /// list then moves its selection by itself; only a click or a key press (`byUser`) may switch
    /// accounts or folders. Clicking empty space clears the list's selection; that is ignored, so
    /// an account stays on screen.
    public func select(_ item: SidebarItem?, byUser: Bool) {
        guard byUser, let item else { return }
        switch item {
        case .account(let clicked) where clicked == accounts.selectedID:
            // Like Mail, clicking the account goes back to its inbox.
            if mailboxes(for: clicked) != nil {
                coordinator.pages.page(for: clicked)?.openMailbox(SystemFolder.inbox.rawValue)
            }
        case .account(let other):
            accounts.select(other)
        case .mailbox(let key):
            guard let id = accounts.selectedID, let entry = mailboxes(for: id)?.first(where: { $0.key == key }) else {
                return
            }
            coordinator.pages.page(for: id)?.openMailbox(entry.hash)
        }
    }

    // MARK: Changes

    public func toggleFolders(of id: UUID) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    /// Drags only move accounts; turns list positions into account positions. Rows outside the
    /// list and folder rows are ignored.
    public func moveRows(from source: IndexSet, to destination: Int) {
        let rows = rows
        let accountsBefore = { (index: Int) in
            rows[..<min(max(index, 0), rows.count)].filter { if case .account = $0 { true } else { false } }.count
        }
        let moving = IndexSet(source.compactMap { index -> Int? in
            guard rows.indices.contains(index), case .account = rows[index] else { return nil }
            return accountsBefore(index)
        })
        guard !moving.isEmpty else { return }
        accounts.move(fromOffsets: moving, toOffset: accountsBefore(destination))
    }

    public func moveUp(_ id: UUID) { accounts.move(id, by: -1) }
    public func moveDown(_ id: UUID) { accounts.move(id, by: 1) }
    public func signOut(_ id: UUID) { coordinator.confirmSignOut(id) }
    public func remove(_ id: UUID) { coordinator.confirmRemove(id) }
    public func addAccount() { coordinator.addAccount() }

    public func beginRename(_ id: UUID) {
        guard let account = accounts.account(id) else { return }
        renaming = Rename(id: id, initialText: account.customName ?? "", placeholder: account.email ?? "Name")
    }

    /// An empty name, or the address itself, goes back to showing the address.
    public func commitRename(_ text: String) {
        guard let rename = renaming else { return }
        renaming = nil
        accounts.rename(rename.id, to: text)
    }

    public func cancelRename() {
        renaming = nil
    }
}
