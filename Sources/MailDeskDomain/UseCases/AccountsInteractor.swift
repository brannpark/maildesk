import Combine
import Foundation

/// The sidebar's accounts, which one is selected, and which were just added and still wait
/// for Gmail to show their address. Saved through `AccountStore` on every change.
@MainActor
public final class AccountsInteractor: ObservableObject {
    @Published public private(set) var list: AccountList
    /// nil only while there are no accounts.
    @Published public private(set) var selectedID: UUID?
    /// Accounts just added whose address Gmail hasn't shown yet: the sidebar shows a placeholder
    /// for them instead of "New Account" and "Not signed in".
    @Published public private(set) var awaitingAddress: Set<UUID> = []

    /// If Gmail never shows the address, the placeholder goes after this long.
    public static let addressWait: TimeInterval = 30

    private let store: AccountStore
    private let clock: Clock
    private var waits: [UUID: Task<Void, Never>] = [:]

    public init(store: AccountStore, clock: Clock) {
        self.store = store
        self.clock = clock
        let list = AccountList(store.loadAccounts())
        self.list = list
        selectedID = store.lastSelection.flatMap { list.contains($0) ? $0 : nil } ?? list.accounts.first?.id
    }

    public var accounts: [Account] { list.accounts }
    public func account(_ id: UUID) -> Account? { list.account(id) }
    public var selectedAccount: Account? { selectedID.flatMap(list.account) }

    // MARK: Selection

    /// Selects a listed account; an unknown id changes nothing.
    /// - Returns: whether the selection changed.
    @discardableResult
    public func select(_ id: UUID) -> Bool {
        guard list.contains(id), id != selectedID else { return false }
        selectedID = id
        store.lastSelection = id
        return true
    }

    /// ⌘1…⌘9: the account at a position; outside the list nothing happens.
    @discardableResult
    public func select(index: Int) -> Bool {
        guard let account = list.account(at: index) else { return false }
        return select(account.id)
    }

    /// ⌃Tab and ⌃⇧Tab, wrapping around.
    @discardableResult
    public func selectAdjacent(_ step: Int) -> Bool {
        guard let id = list.neighbor(of: selectedID, step: step) else { return false }
        return select(id)
    }

    // MARK: Changes

    /// The sign-in window's store (named by `id`) is signed in: it becomes an account, selected.
    /// - Returns: false when the account already exists.
    @discardableResult
    public func addSignedIn(_ id: UUID) -> Bool {
        guard list.append(Account(id: id)) else { return false }
        save()
        awaitingAddress.insert(id)
        waits[id] = Task { [weak self, clock] in
            try? await clock.sleep(for: Self.addressWait)
            guard !Task.isCancelled else { return }
            self?.stopWaiting(for: id)
        }
        select(id)
        return true
    }

    /// Gmail showed the account's address. The first address is kept (a store holds one account).
    public func recordAddress(_ email: String?, for id: UUID) {
        guard let email = EmailAddress.normalized(email) else { return }
        stopWaiting(for: id)
        if list.account(id)?.email == nil, list.update(id, { $0.setEmail(email) }) { save() }
    }

    public func rename(_ id: UUID, to name: String?) {
        if list.update(id, { $0.rename(to: name) }) { save() }
    }

    public func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        if list.move(fromOffsets: offsets, toOffset: destination) { save() }
    }

    public func move(_ id: UUID, by step: Int) {
        if list.move(id, by: step) { save() }
    }

    /// Signed out: the address goes, the entry and its name stay.
    public func clearAddress(_ id: UUID) {
        if list.update(id, { $0.clearEmail() }) { save() }
    }

    /// - Returns: false when the account wasn't listed.
    @discardableResult
    public func remove(_ id: UUID) -> Bool {
        guard list.remove(id) != nil else { return false }
        stopWaiting(for: id)
        save()
        if selectedID == id || selectedID == nil {
            selectedID = list.accounts.first?.id
            store.lastSelection = selectedID
        }
        return true
    }

    private func stopWaiting(for id: UUID) {
        waits.removeValue(forKey: id)?.cancel()
        // Called for every Gmail title: publish only when something changes, or every unread
        // count would re-render the window.
        if awaitingAddress.contains(id) { awaitingAddress.remove(id) }
    }

    private func save() {
        store.saveAccounts(list.accounts)
    }
}
