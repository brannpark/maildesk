import Foundation

/// One entry in the sidebar. Each holds exactly one Google account, in a website data store of
/// its own named by `id`, so signing out of one never affects another.
public struct Account: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// A name the user chose; nil shows the account by its address. Never empty or blank.
    public private(set) var customName: String?
    /// Read from Gmail's page title after sign-in. Always an address (something@domain).
    public private(set) var email: String?

    public init(id: UUID = UUID(), customName: String? = nil, email: String? = nil) {
        self.id = id
        self.customName = Self.cleanName(customName)
        self.email = EmailAddress.normalized(email)
    }

    /// Full label: the chosen name, else the address.
    public var displayName: String { customName ?? email ?? Self.unnamed }

    /// Sidebar label: the chosen name, else the part of the address before "@".
    public var shortName: String {
        customName ?? email.map { String($0.prefix { $0 != "@" }) } ?? Self.unnamed
    }

    public static var unnamed: String { String(localized: "New Account") }

    /// Renames; an empty or blank name, or the address itself, goes back to showing the address.
    public mutating func rename(to name: String?) {
        let cleaned = Self.cleanName(name)
        customName = cleaned == email ? nil : cleaned
    }

    /// Records the signed-in address. A value that isn't an address is ignored.
    /// - Returns: whether the address changed.
    @discardableResult
    public mutating func setEmail(_ value: String?) -> Bool {
        guard let address = EmailAddress.normalized(value), address != email else { return false }
        email = address
        return true
    }

    /// Forgets the address (signed out); the chosen name stays.
    public mutating func clearEmail() {
        email = nil
    }

    private static func cleanName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        // A name is one line in the sidebar and in menus.
        return trimmed.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Email addresses as they appear in Gmail's title and feed.
public enum EmailAddress {
    /// The address trimmed, or nil when it isn't one: exactly one "@", something on both sides,
    /// a dot in the domain (not at either end), and no spaces or angle brackets.
    public static func normalized(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty,
            value.allSatisfy({ !$0.isWhitespace && !"<>()".contains($0) })
        else { return nil }
        let domain = parts[1]
        guard domain.contains("."), !domain.hasPrefix("."), !domain.hasSuffix(".") else { return nil }
        return value
    }
}
