import Combine
import Foundation
import MailDeskDomain

/// A row in the sidebar: an account, or one of an account's Gmail folders (keys repeat across
/// accounts, and two accounts' folders are listed together while one folds away).
public enum SidebarItem: Hashable {
    /// An extension's screen (`Screen.id`).
    case screen(String)
    case account(UUID)
    case mailbox(UUID, String)
    /// An extension's account screen (`Screens.accountScreens`), under an account's folders.
    case accountScreen(UUID, String)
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
        /// A Gmail folder, or an extension's account screen (after the folders).
        public let item: SidebarItem
        public var id: String {
            if case .accountScreen = item { return "\(account)-screen-\(key)" }
            return "\(account)-\(key)"
        }
    }

    /// An account and its Gmail folders. Only the selected account unfolds, but every account
    /// whose page has Gmail's menu in the sidebar lists its folders, so the view can fold them
    /// away when another account is selected instead of dropping them at once.
    public struct AccountGroup: Identifiable, Equatable {
        public let account: AccountRow
        public let folders: [MailboxRow]
        /// The selected account with folders: it has the disclosure triangle.
        public let isFoldable: Bool
        /// Unfolded: foldable, and not folded by the user.
        public let isExpanded: Bool
        public var id: UUID { account.id }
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
    /// A folder the user opened, highlighted until Gmail's location moves: the highlight follows
    /// the location Gmail reports, which on a slow page comes seconds later, and the row would
    /// show nothing meanwhile (the keyboard's highlight is gone once Return opened it). `from`:
    /// the location when it was opened.
    private var opening: (account: UUID, item: SidebarItem, from: String?)?

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        for publisher in [
            coordinator.accounts.objectWillChange, coordinator.unread.objectWillChange,
            coordinator.pages.objectWillChange, coordinator.screens.objectWillChange,
        ] {
            publisher.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subscriptions)
        }
        // Any move of the location (to that folder or anywhere else) or of the account ends it.
        coordinator.pages.$menus.sink { [weak self] menus in
            guard let self, let opening else { return }
            if menus[opening.account]?.current != opening.from { self.opening = nil }
        }
        .store(in: &subscriptions)
        coordinator.accounts.$selectedID.dropFirst().sink { [weak self] _ in self?.opening = nil }
            .store(in: &subscriptions)
    }

    private var accounts: AccountsInteractor { coordinator.accounts }

    public var totalUnread: String? { UnreadText.total(coordinator.unread.tally.total) }

    /// An account's folders, when its page has moved Gmail's menu into the sidebar.
    private func entries(for id: UUID) -> [MailboxEntry]? {
        guard let snapshot = coordinator.pages.menus[id], snapshot.status == .active else { return nil }
        return MailboxCatalog.entries(from: snapshot.items, language: snapshot.language)
    }

    /// The selected account's folders: the only ones that can be clicked or highlighted.
    private func mailboxes(for id: UUID) -> [MailboxEntry]? {
        id == accounts.selectedID ? entries(for: id) : nil
    }

    public var groups: [AccountGroup] {
        let list = accounts.accounts
        return list.enumerated().map { index, account in
            let gmail = (entries(for: account.id) ?? []).map { entry in
                MailboxRow(
                    account: account.id, key: entry.key, name: entry.name, icon: entry.icon,
                    unread: UnreadText.badge(entry.count), depth: entry.depth, item: .mailbox(account.id, entry.key))
            }
            // Listed whether or not Gmail's menu is (offline, the account's kept mail is the point).
            let extra = coordinator.screens.screens(for: account.id).map { screen in
                MailboxRow(
                    account: account.id, key: screen.id, name: screen.title, icon: screen.systemImage, unread: nil,
                    depth: 0, item: .accountScreen(account.id, screen.id))
            }
            let folders = gmail + extra
            // A plugin's screen shown: every account folded, so its panel has the room; but not
            // the account whose own screen it is.
            let screens = coordinator.screens
            let foldable =
                account.id == accounts.selectedID && !folders.isEmpty
                && (screens.shownID == nil || screens.shownAccount == account.id)
            return AccountGroup(
                account: accountRow(account, index: index, count: list.count), folders: folders,
                isFoldable: foldable, isExpanded: foldable && !collapsed.contains(account.id))
        }
    }

    private func accountRow(_ account: Account, index: Int, count: Int) -> AccountRow {
        let unread = coordinator.unread.tally.count(for: account.id)
        var reason: String?
        if account.id == accounts.selectedID, case .unavailable(let why) = coordinator.pages.menus[account.id]?.status {
            reason = why
        }
        return AccountRow(
            id: account.id, isAwaitingAddress: accounts.awaitingAddress.contains(account.id),
            name: account.shortName, detail: account.email ?? String(localized: "Not signed in"),
            help: account.email ?? account.displayName,
            initial: AvatarStyle.initial(of: account.displayName), colorIndex: AvatarStyle.colorIndex(for: account.id),
            unread: UnreadText.badge(unread), isBold: unread > 0, menuUnavailableReason: reason,
            canMoveUp: index > 0, canMoveDown: index < count - 1)
    }

    // MARK: Selection

    /// The Gmail folder on screen is highlighted; otherwise (a search, settings) the account is.
    /// Extensions' screens, as rows above the accounts.
    public var screens: [Screen] { coordinator.screens.all }

    public var selection: SidebarItem? {
        if let id = coordinator.screens.shownID {
            if let account = coordinator.screens.shownAccount { return .accountScreen(account, id) }
            return .screen(id)
        }
        guard let id = accounts.selectedID else { return nil }
        guard let entries = mailboxes(for: id) else { return .account(id) }
        if let opening, opening.account == id { return opening.item }
        if let current = coordinator.pages.menus[id]?.current,
            let entry = MailboxCatalog.match(current, in: entries)
        {
            return .mailbox(id, entry.key)
        }
        return .account(id)
    }

    /// The list's selection changed. Rows appear and disappear as Gmail's menu updates, and the
    /// list then moves its selection by itself; only a click or a key press (`byUser`) may switch
    /// accounts or folders. Clicking empty space clears the list's selection; that is ignored, so
    /// an account stays on screen.
    public func select(_ item: SidebarItem?, byUser: Bool) {
        guard byUser, let item else { return }
        let fromScreen = coordinator.screens.shownID != nil
        switch item {
        case .screen, .accountScreen: break
        default: coordinator.screens.hide()
        }
        switch item {
        case .screen(let id):
            // The keyboard goes on to the screen, as a folder opened takes it to the mail.
            coordinator.screens.show(id)
            coordinator.screens.focus()
        case .accountScreen(let account, let id):
            coordinator.showAccountScreen(id, of: account)
            coordinator.screens.focus()
        case .account(let clicked) where clicked == accounts.selectedID:
            // Back from an extension's screen: the account's page as it was left.
            guard !fromScreen else { return }
            // Like Mail, clicking the account goes back to its inbox.
            if mailboxes(for: clicked) != nil {
                coordinator.pages.page(for: clicked)?.openMailbox(SystemFolder.inbox.rawValue)
            }
        case .account(let other):
            accounts.select(other)
        case .mailbox(let id, let key):
            // Folders of an account folding away are still listed for a moment: not clickable.
            guard let entry = mailboxes(for: id)?.first(where: { $0.key == key }) else { return }
            // The keyboard goes on to the folder's mail, as the user asked (also after a click).
            // (Its folders are listed only while its page reports Gmail's menu.)
            opening = (id, item, coordinator.pages.menus[id]?.current)
            objectWillChange.send()
            coordinator.pages.page(for: id)?.openFolder(entry.hash)
        }
    }

    /// The keyboard's row moved (↑ ↓, J K): the shortcuts tutorial ticks the key off.
    /// Tab in the sidebar while an extension's screen is shown: the keyboard goes on to it.
    /// Whether one was shown (else Tab is left to the list).
    public func tabToScreen() -> Bool {
        guard coordinator.screens.shownID != nil else { return false }
        coordinator.screens.focus()
        return true
    }

    public func movedFromKeyboard(down: Bool) {
        coordinator.tutorial.handle(down ? .movedDownFolders : .movedUpFolders)
    }

    /// Return on the row the arrow keys are on: opened as a click would. The shortcuts
    /// tutorial waits for the Inbox: its next steps need mail, and another folder may be empty.
    public func openFromKeyboard(_ item: SidebarItem) {
        select(item, byUser: true)
        if case .mailbox(_, SystemFolder.inbox.rawValue) = item { coordinator.tutorial.handle(.openedInboxByKeyboard) }
    }

    // MARK: Changes

    /// The disclosure triangle: the user unfolds or folds an account's folders (remembered,
    /// also for an account whose folders aren't listed yet).
    public func showFolders(_ shown: Bool, of id: UUID) {
        if shown { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    /// Drags move accounts (folders stay with theirs). Positions outside the list are ignored or
    /// clamped.
    public func moveAccounts(from source: IndexSet, to destination: Int) {
        let count = accounts.accounts.count
        let moving = IndexSet(source.filter { $0 < count })
        guard !moving.isEmpty else { return }
        accounts.move(fromOffsets: moving, toOffset: min(max(destination, 0), count))
    }

    public func moveUp(_ id: UUID) { accounts.move(id, by: -1) }
    public func moveDown(_ id: UUID) { accounts.move(id, by: 1) }
    public func signOut(_ id: UUID) { coordinator.confirmSignOut(id) }
    public func remove(_ id: UUID) { coordinator.confirmRemove(id) }
    public func addAccount() { coordinator.addAccount() }

    public func beginRename(_ id: UUID) {
        guard let account = accounts.account(id) else { return }
        renaming = Rename(
            id: id, initialText: account.customName ?? "", placeholder: account.email ?? String(localized: "Name"))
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
