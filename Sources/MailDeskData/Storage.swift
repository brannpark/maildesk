import Foundation
import MailDeskDomain

// Ports backed by UserDefaults (inside the sandbox container). Each takes the defaults to use,
// so tests can give their own suite. Damaged values are read as far as they make sense and
// never crash: an unreadable entry is skipped, an unreadable list is empty.

/// The account list as JSON under "accounts.v1", and the last selection.
@MainActor
public final class DefaultsAccountStore: AccountStore {
    static let listKey = "accounts.v1"
    static let selectionKey = "selectedAccount"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The saved form: kept apart from `Account` so the domain type can change without
    /// breaking saved lists.
    struct Record: Codable {
        let id: UUID
        let customName: String?
        let email: String?

        init(id: UUID, customName: String?, email: String?) {
            self.id = id
            self.customName = customName
            self.email = email
        }

        /// Only the id is required: a damaged name or address is dropped, not the account
        /// (an account missing from the list has its website data deleted at launch).
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            customName = try? container.decodeIfPresent(String.self, forKey: .customName)
            email = try? container.decodeIfPresent(String.self, forKey: .email)
        }
    }

    /// Decodes each element on its own, so one damaged entry doesn't lose the others.
    private struct Lossy: Decodable {
        let record: Record?
        init(from decoder: Decoder) throws {
            record = try? Record(from: decoder)
        }
    }

    public func loadAccounts() -> [Account] {
        guard let data = defaults.data(forKey: Self.listKey),
            let items = try? JSONDecoder().decode([Lossy].self, from: data)
        else { return [] }
        return items.compactMap(\.record).map { Account(id: $0.id, customName: $0.customName, email: $0.email) }
    }

    public func saveAccounts(_ accounts: [Account]) {
        let records = accounts.map { Record(id: $0.id, customName: $0.customName, email: $0.email) }
        // Encoding plain strings and UUIDs can't fail.
        // swiftlint:disable:next force_try
        defaults.set(try! JSONEncoder().encode(records), forKey: Self.listKey)
    }

    public var lastSelection: UUID? {
        get { defaults.string(forKey: Self.selectionKey).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Self.selectionKey) }
    }
}

/// Each account's last known Gmail theme, as {uuid: isDark} under "gmailThemeIsDark".
@MainActor
public final class DefaultsThemeStore: ThemeStore {
    static let key = "gmailThemeIsDark"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func loadThemes() -> [UUID: Appearance] {
        let saved = defaults.dictionary(forKey: Self.key) ?? [:]
        var themes: [UUID: Appearance] = [:]
        for (key, value) in saved {
            guard let id = UUID(uuidString: key), let isDark = value as? Bool else { continue }
            themes[id] = isDark ? .dark : .light
        }
        return themes
    }

    public func saveThemes(_ themes: [UUID: Appearance]) {
        let saved = Dictionary(uniqueKeysWithValues: themes.map { ($0.key.uuidString, $0.value == .dark) })
        defaults.set(saved, forKey: Self.key)
    }
}

/// Accounts confirmed to have Gmail's notifications on, as sorted uuid strings under
/// "gmailNotificationsOn"; when the others were found off, as uuid string → seconds since 1970
/// under "gmailNotificationsFoundOff".
@MainActor
public final class DefaultsConfirmationStore: NotificationConfirmationStore {
    static let key = "gmailNotificationsOn"
    static let offKey = "gmailNotificationsFoundOff"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public var confirmed: Set<UUID> {
        // `stringArray` gives nothing when any element isn't a string; skip just that one.
        get {
            let saved = defaults.array(forKey: Self.key) ?? []
            return Set(saved.compactMap { ($0 as? String).flatMap(UUID.init(uuidString:)) })
        }
        set { defaults.set(newValue.map(\.uuidString).sorted(), forKey: Self.key) }
    }

    /// Entries with an unknown id or a time that isn't a finite number are skipped.
    public var foundOff: [UUID: Date] {
        get {
            let saved = defaults.dictionary(forKey: Self.offKey) ?? [:]
            var result: [UUID: Date] = [:]
            for (key, value) in saved {
                guard let id = UUID(uuidString: key), let number = value as? NSNumber,
                    CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite
                else { continue }
                result[id] = Date(timeIntervalSince1970: number.doubleValue)
            }
            return result
        }
        set {
            let saved = Dictionary(
                uniqueKeysWithValues: newValue.map { ($0.key.uuidString, $0.value.timeIntervalSince1970) })
            defaults.set(saved, forKey: Self.offKey)
        }
    }
}

/// The Settings window's choices. The keys are shared with the Settings view's @AppStorage.
@MainActor
public final class DefaultsPreferences: Preferences {
    public enum Key {
        public static let composeInWindow = "composeInWindow"
        public static let openLinksInChrome = "openLinksInChrome"
        public static let gmailMenuInSidebar = "gmailMenuInSidebar"
        public static let skipNotificationReminder = "skipNotificationReminder"
        public static let skipGmailNotificationReminder = "skipGmailNotificationReminder"
        public static let tutorialSeen = "tutorialSeen"
        public static let checkForUpdates = "checkForUpdates"
        public static let askedAboutUpdates = "askedAboutUpdates"
        public static let skippedUpdate = "skippedUpdate"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public var composeInWindow: Bool {
        get { flag(Key.composeInWindow, default: true) }
        set { defaults.set(newValue, forKey: Key.composeInWindow) }
    }

    public var openLinksInChrome: Bool {
        get { flag(Key.openLinksInChrome, default: false) }
        set { defaults.set(newValue, forKey: Key.openLinksInChrome) }
    }

    public var gmailMenuInSidebar: Bool {
        get { flag(Key.gmailMenuInSidebar, default: true) }
        set { defaults.set(newValue, forKey: Key.gmailMenuInSidebar) }
    }

    public var checkForUpdates: Bool {
        get { flag(Key.checkForUpdates, default: false) }
        set { defaults.set(newValue, forKey: Key.checkForUpdates) }
    }

    public var askedAboutUpdates: Bool {
        get { flag(Key.askedAboutUpdates, default: false) }
        set { defaults.set(newValue, forKey: Key.askedAboutUpdates) }
    }

    /// Only a version is kept; anything else stored there is read as none.
    public var skippedUpdate: String? {
        get { (defaults.object(forKey: Key.skippedUpdate) as? String).flatMap(AppVersion.init)?.description }
        set { defaults.set(newValue.flatMap(AppVersion.init)?.description, forKey: Key.skippedUpdate) }
    }

    public var tutorialSeen: Bool {
        get { flag(Key.tutorialSeen, default: false) }
        set { defaults.set(newValue, forKey: Key.tutorialSeen) }
    }

    public var skipNotificationReminder: Bool {
        get { flag(Key.skipNotificationReminder, default: false) }
        set { defaults.set(newValue, forKey: Key.skipNotificationReminder) }
    }

    public var skipGmailNotificationReminder: Bool {
        get { flag(Key.skipGmailNotificationReminder, default: false) }
        set { defaults.set(newValue, forKey: Key.skipGmailNotificationReminder) }
    }

    /// A value of another type (a damaged plist) counts as unset.
    private func flag(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }
}

/// Problems reported or dismissed, and the version they were seen in, under
/// `handledProblems`: `{version: String, signatures: [String]}`. Damaged values read as none.
@MainActor
public final class DefaultsProblemReportStore: ProblemReportStore {
    static let key = "handledProblems"
    static let maxSignatures = 100
    static let maxLength = 80

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func handledProblems() -> (version: String, signatures: Set<String>) {
        let saved = defaults.dictionary(forKey: Self.key) ?? [:]
        let signatures = (saved["signatures"] as? [Any] ?? []).compactMap { $0 as? String }
            .filter { (1...Self.maxLength).contains($0.count) }.prefix(Self.maxSignatures)
        return (saved["version"] as? String ?? "", Set(signatures))
    }

    public func saveHandledProblems(version: String, signatures: Set<String>) {
        let kept = signatures.sorted().filter { (1...Self.maxLength).contains($0.count) }.prefix(Self.maxSignatures)
        defaults.set(["version": version, "signatures": Array(kept)], forKey: Self.key)
    }
}

/// The shortcuts the user changed, under `shortcuts.v1`: `{action: key}`, both strings (the
/// domain reads them). Damaged values read as none; long or many entries are dropped.
@MainActor
public final class DefaultsShortcutStore: ShortcutStore {
    static let key = "shortcuts.v1"
    static let maxEntries = 50
    static let maxLength = 40

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func shortcutOverrides() -> [String: String] {
        let saved = defaults.dictionary(forKey: Self.key) ?? [:]
        let pairs = saved.compactMap { name, value -> (String, String)? in
            guard let text = value as? String, (1...Self.maxLength).contains(name.count), text.count <= Self.maxLength
            else { return nil }
            return (name, text)
        }
        return Dictionary(uniqueKeysWithValues: pairs.sorted { $0.0 < $1.0 }.prefix(Self.maxEntries).map { $0 })
    }

    public func saveShortcutOverrides(_ overrides: [String: String]) {
        if overrides.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(overrides, forKey: Self.key)
        }
    }
}

/// The keys the user changed for plugins' screens, under `screenShortcuts.v1`: `{shortcut:
/// [key]}`, all strings (the domain reads them). Damaged values read as none; long or many
/// entries, and keys past `ScreenShortcutRules.maxKeys`, are dropped.
@MainActor
public final class DefaultsScreenShortcutStore: ScreenShortcutStore {
    static let key = "screenShortcuts.v1"
    static let maxEntries = 100
    static let maxIDLength = 80
    static let maxLength = 40

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func screenShortcutOverrides() -> [String: [String]] {
        let saved = defaults.dictionary(forKey: Self.key) ?? [:]
        let pairs = saved.compactMap { id, value -> (String, [String])? in
            guard let list = value as? [Any], (1...Self.maxIDLength).contains(id.count) else { return nil }
            let keys = list.compactMap { $0 as? String }.filter { (1...Self.maxLength).contains($0.count) }
            // A list of nothing but damaged keys isn't "none": it reads as not saved.
            guard keys.count == list.count || !keys.isEmpty else { return nil }
            return (id, Array(keys.prefix(ScreenShortcutRules.maxKeys)))
        }
        return Dictionary(uniqueKeysWithValues: pairs.sorted { $0.0 < $1.0 }.prefix(Self.maxEntries).map { $0 })
    }

    public func saveScreenShortcutOverrides(_ overrides: [String: [String]]) {
        if overrides.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(overrides, forKey: Self.key)
        }
    }
}
