import Foundation

/// One entry in the sidebar. Each holds exactly one Google account, in a website data store of
/// its own named by `id`, so signing out of one never affects another.
struct Account: Codable, Identifiable, Hashable {
    let id: UUID
    /// A name the user chose; when nil the account is shown by its address.
    var customName: String?
    /// Read from Gmail's page title after sign-in.
    var email: String?

    init(id: UUID = UUID(), customName: String? = nil, email: String? = nil) {
        self.id = id
        self.customName = customName
        self.email = email
    }

    /// Full label: the chosen name, else the address.
    var displayName: String { customName ?? email ?? "New Account" }

    /// Sidebar label: the chosen name, else the part of the address before "@".
    var shortName: String {
        if let customName { return customName }
        return email?.split(separator: "@").first.map(String.init) ?? "New Account"
    }
}

/// Saves the account list and the last selection in UserDefaults.
enum AccountStorage {
    private static let listKey = "accounts.v1"
    private static let selectionKey = "selectedAccount"

    static func load() -> [Account] {
        guard let data = UserDefaults.standard.data(forKey: listKey) else { return [] }
        return (try? JSONDecoder().decode([Account].self, from: data)) ?? []
    }

    static func save(_ accounts: [Account]) {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        UserDefaults.standard.set(data, forKey: listKey)
    }

    static var lastSelection: UUID? {
        get { UserDefaults.standard.string(forKey: selectionKey).flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: selectionKey) }
    }
}
