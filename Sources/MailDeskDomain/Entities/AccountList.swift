import Foundation

/// The sidebar's accounts in their order. Ids are unique: a duplicate is dropped (the first
/// one stays), so a damaged saved list can't show one store twice.
public struct AccountList: Equatable, Sendable {
    public private(set) var accounts: [Account]

    public init(_ accounts: [Account] = []) {
        var seen = Set<UUID>()
        self.accounts = accounts.filter { seen.insert($0.id).inserted }
    }

    public var isEmpty: Bool { accounts.isEmpty }
    public var count: Int { accounts.count }
    public var ids: [UUID] { accounts.map(\.id) }

    public func account(_ id: UUID) -> Account? { accounts.first { $0.id == id } }
    public func index(of id: UUID) -> Int? { accounts.firstIndex { $0.id == id } }
    public func contains(_ id: UUID) -> Bool { index(of: id) != nil }

    /// The account at a position, nil outside the list.
    public func account(at index: Int) -> Account? {
        accounts.indices.contains(index) ? accounts[index] : nil
    }

    /// 1-based position for logs, which name accounts by place instead of address; 0 when absent.
    public func position(of id: UUID) -> Int { (index(of: id) ?? -1) + 1 }

    /// Adds at the end. - Returns: false (and changes nothing) when the id is already listed.
    @discardableResult
    public mutating func append(_ account: Account) -> Bool {
        guard !contains(account.id) else { return false }
        accounts.append(account)
        return true
    }

    /// - Returns: the removed account, nil when it wasn't listed.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Account? {
        guard let index = index(of: id) else { return nil }
        return accounts.remove(at: index)
    }

    /// Changes one account in place. - Returns: false when it isn't listed or didn't change.
    @discardableResult
    public mutating func update(_ id: UUID, _ change: (inout Account) -> Void) -> Bool {
        guard let index = index(of: id) else { return false }
        var account = accounts[index]
        change(&account)
        guard account != accounts[index] else { return false }
        accounts[index] = account
        return true
    }

    /// A drag in the sidebar: moves the accounts at `offsets` to before `destination`, as
    /// `Array.move(fromOffsets:toOffset:)` does. Offsets outside the list are ignored and the
    /// destination is clamped into it. - Returns: whether the order changed.
    @discardableResult
    public mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) -> Bool {
        let valid = IndexSet(offsets.filter { accounts.indices.contains($0) })
        guard !valid.isEmpty else { return false }
        let before = accounts
        let destination = min(max(destination, 0), accounts.count)
        let moving = valid.map { accounts[$0] }
        var rest = accounts.indices.filter { !valid.contains($0) }.map { accounts[$0] }
        // The destination counts the moving rows too; those before it no longer are.
        rest.insert(contentsOf: moving, at: destination - valid.count { $0 < destination })
        accounts = rest
        return accounts != before
    }

    /// Move Up (negative) and Move Down (positive) by one place in the context menu; any other
    /// step size moves by that many places but not past either end.
    /// - Returns: whether it moved.
    @discardableResult
    public mutating func move(_ id: UUID, by step: Int) -> Bool {
        guard let from = index(of: id) else { return false }
        // Clamped first, so a huge step can't overflow.
        let step = min(max(step, -accounts.count), accounts.count)
        let to = min(max(from + step, 0), accounts.count - 1)
        guard to != from else { return false }
        let account = accounts.remove(at: from)
        accounts.insert(account, at: to)
        return true
    }

    /// The account `step` places from `id`, wrapping around both ends (⌃Tab, ⌃⇧Tab). From an
    /// unknown or nil id it counts from the first. nil only when the list is empty.
    public func neighbor(of id: UUID?, step: Int) -> UUID? {
        guard !accounts.isEmpty else { return nil }
        let here = id.flatMap(index(of:)) ?? 0
        let count = accounts.count
        // Remainders of a negative step are negative; add count once more to land in range.
        return accounts[((here + step % count) % count + count) % count].id
    }
}
