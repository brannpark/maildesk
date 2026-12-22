import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

private let idA = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let idB = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let idC = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

private func json(_ text: String) -> Data { Data(text.utf8) }

/// Plist values that are no account list, theme dictionary or confirmation list.
private let wrongTypes: [Raw] = [
    Raw("garbage", "a string"),
    Raw(42, "a number"),
    Raw(true, "a boolean"),
    Raw(3.5, "a fraction"),
    Raw(Date(timeIntervalSince1970: 0), "a date"),
    Raw(Data([0xFF, 0x00, 0x13]), "binary data"),
    Raw(["x", "y"], "a string array"),
    Raw(["k": "v"], "a dictionary of strings"),
]

// MARK: Accounts

@MainActor
struct AccountStoreTests {
    @Test func nothingSavedIsAnEmptyList() {
        withScratchDefaults { defaults in
            let store = DefaultsAccountStore(defaults: defaults)
            #expect(store.loadAccounts().isEmpty)
            #expect(store.lastSelection == nil)
        }
    }

    @Test func accountsRoundTripInOrder() {
        withScratchDefaults { defaults in
            let store = DefaultsAccountStore(defaults: defaults)
            let accounts = [
                Account(id: idB, customName: "Work", email: "me@work.example"),
                Account(id: idA),
                Account(id: idC, customName: nil, email: "home@example.com"),
            ]
            store.saveAccounts(accounts)
            #expect(DefaultsAccountStore(defaults: defaults).loadAccounts() == accounts)
        }
    }

    @Test func savingReplacesTheList() {
        withScratchDefaults { defaults in
            let store = DefaultsAccountStore(defaults: defaults)
            store.saveAccounts([Account(id: idA), Account(id: idB)])
            store.saveAccounts([Account(id: idC)])
            #expect(store.loadAccounts().map(\.id) == [idC])
            store.saveAccounts([])
            #expect(store.loadAccounts().isEmpty)
        }
    }

    /// The list the old app saved (its `Account` was Codable with these keys) still loads.
    @Test func readsTheOldAppsFormat() {
        withScratchDefaults { defaults in
            defaults.set(
                json(
                    """
                    [{"id":"\(idA.uuidString)","customName":"Work","email":"me@work.example"},
                     {"id":"\(idB.uuidString)"}]
                    """), forKey: "accounts.v1")
            let accounts = DefaultsAccountStore(defaults: defaults).loadAccounts()
            #expect(accounts == [Account(id: idA, customName: "Work", email: "me@work.example"), Account(id: idB)])
        }
    }

    @Test func writesTheKeysTheOldAppRead() throws {
        try withScratchDefaults { defaults in
            DefaultsAccountStore(defaults: defaults).saveAccounts([Account(id: idA, customName: "N", email: "a@b.com")])
            let data = try #require(defaults.data(forKey: "accounts.v1"))
            let saved = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: String]])
            #expect(saved == [["id": idA.uuidString, "customName": "N", "email": "a@b.com"]])
        }
    }

    @Test(
        arguments: wrongTypes + [
            Raw(json("not json"), "data that isn't JSON"),
            Raw(json(""), "empty data"),
            Raw(json("null"), "JSON null"),
            Raw(json("{\"id\":\"\(idA.uuidString)\"}"), "a JSON object instead of a list"),
            Raw(json("\"\(idA.uuidString)\""), "a JSON string"),
            Raw(json("[{\"id\":\"\(idA.uuidString)\"}"), "truncated JSON"),
            Raw(json("[1, \"x\", null, true, [], {}]"), "a list of non-accounts"),
        ])
    func damagedListLoadsAsEmpty(stored: Raw) {
        withScratchDefaults { defaults in
            defaults.set(stored.value, forKey: "accounts.v1")
            #expect(DefaultsAccountStore(defaults: defaults).loadAccounts().isEmpty)
        }
    }

    @Test func oneDamagedEntryDoesNotLoseTheOthers() {
        withScratchDefaults { defaults in
            defaults.set(
                json(
                    """
                    [{"id":"\(idA.uuidString)","customName":"First"},
                     {"id":"not-a-uuid","customName":"Bad id"},
                     {"customName":"No id"},
                     {"id":12345},
                     {"id":null},
                     {"id":""},
                     {"id":"\(idB.uuidString)x"},
                     42, "text", null, [],
                     {"id":"\(idB.uuidString)","email":"b@example.com"}]
                    """), forKey: "accounts.v1")
            let accounts = DefaultsAccountStore(defaults: defaults).loadAccounts()
            #expect(accounts == [Account(id: idA, customName: "First"), Account(id: idB, email: "b@example.com")])
        }
    }

    /// A damaged name or address loses only that field: dropping the account would also delete
    /// its website data (stores without an account are removed at launch).
    @Test func damagedFieldsKeepTheAccount() {
        withScratchDefaults { defaults in
            defaults.set(
                json(
                    """
                    [{"id":"\(idA.uuidString)","customName":5,"email":["a@b.com"]},
                     {"id":"\(idB.uuidString)","customName":{"x":1},"email":"b@example.com"},
                     {"id":"\(idC.uuidString)","customName":"Kept","email":false}]
                    """), forKey: "accounts.v1")
            let accounts = DefaultsAccountStore(defaults: defaults).loadAccounts()
            #expect(
                accounts == [
                    Account(id: idA),
                    Account(id: idB, email: "b@example.com"),
                    Account(id: idC, customName: "Kept"),
                ])
        }
    }

    /// Values that are text but not valid are cleaned by the Domain's `Account`.
    @Test func implausibleTextIsCleanedByTheAccount() {
        withScratchDefaults { defaults in
            defaults.set(
                json(
                    """
                    [{"id":"\(idA.uuidString)","customName":"   ","email":"not an address"},
                     {"id":"\(idB.uuidString)","customName":"Two\\nlines","email":" b@example.com "},
                     {"id":"\(idC.uuidString)","customName":"","email":"<x@y.com>"}]
                    """), forKey: "accounts.v1")
            let accounts = DefaultsAccountStore(defaults: defaults).loadAccounts()
            #expect(accounts.map(\.customName) == [nil, "Two lines", nil])
            #expect(accounts.map(\.email) == [nil, "b@example.com", nil])
        }
    }

    @Test func unknownFieldsAreIgnoredAndLowercaseIdsRead() {
        withScratchDefaults { defaults in
            defaults.set(
                json(
                    """
                    [{"id":"\(idA.uuidString.lowercased())","color":"red","password":"x","customName":"A"}]
                    """), forKey: "accounts.v1")
            #expect(DefaultsAccountStore(defaults: defaults).loadAccounts() == [Account(id: idA, customName: "A")])
        }
    }

    /// The store reads what is there; `AccountList` drops repeated ids.
    @Test func repeatedIdsAreLeftToTheAccountList() {
        withScratchDefaults { defaults in
            defaults.set(
                json(
                    """
                    [{"id":"\(idA.uuidString)","customName":"One"},{"id":"\(idA.uuidString)","customName":"Two"}]
                    """), forKey: "accounts.v1")
            let loaded = DefaultsAccountStore(defaults: defaults).loadAccounts()
            #expect(loaded.map(\.customName) == ["One", "Two"])
            #expect(AccountList(loaded).accounts.map(\.customName) == ["One"])
        }
    }

    @Test func manyAccountsLoad() {
        withScratchDefaults { defaults in
            let store = DefaultsAccountStore(defaults: defaults)
            let accounts = (0..<500).map { Account(customName: "Account \($0)") }
            store.saveAccounts(accounts)
            #expect(store.loadAccounts() == accounts)
        }
    }

    // MARK: Selection

    @Test func selectionRoundTripsAndClears() {
        withScratchDefaults { defaults in
            let store = DefaultsAccountStore(defaults: defaults)
            store.lastSelection = idB
            #expect(DefaultsAccountStore(defaults: defaults).lastSelection == idB)
            #expect(defaults.string(forKey: "selectedAccount") == idB.uuidString)
            store.lastSelection = nil
            #expect(store.lastSelection == nil)
            #expect(defaults.object(forKey: "selectedAccount") == nil)
        }
    }

    @Test(
        arguments: wrongTypes + [
            Raw("", "an empty string"),
            Raw("not-a-uuid", "a string that isn't a UUID"),
            Raw(" \(idA.uuidString) ", "a UUID with spaces"),
            Raw("\(idA.uuidString)\n", "a UUID with a line break"),
            Raw(String(repeating: "1", count: 100_000), "a huge string"),
            Raw(json(idA.uuidString), "a UUID as data"),
        ])
    func damagedSelectionIsNone(stored: Raw) {
        withScratchDefaults { defaults in
            defaults.set(stored.value, forKey: "selectedAccount")
            #expect(DefaultsAccountStore(defaults: defaults).lastSelection == nil)
        }
    }

    @Test func lowercaseSelectionIsRead() {
        withScratchDefaults { defaults in
            defaults.set(idA.uuidString.lowercased(), forKey: "selectedAccount")
            #expect(DefaultsAccountStore(defaults: defaults).lastSelection == idA)
        }
    }
}

// MARK: Themes

@MainActor
struct ThemeStoreTests {
    @Test func nothingSavedIsNoThemes() {
        withScratchDefaults { defaults in
            #expect(DefaultsThemeStore(defaults: defaults).loadThemes().isEmpty)
        }
    }

    @Test func themesRoundTrip() {
        withScratchDefaults { defaults in
            let store = DefaultsThemeStore(defaults: defaults)
            let themes: [UUID: Appearance] = [idA: .dark, idB: .light]
            store.saveThemes(themes)
            #expect(DefaultsThemeStore(defaults: defaults).loadThemes() == themes)
            store.saveThemes([:])
            #expect(store.loadThemes().isEmpty)
        }
    }

    /// The old app saved {uuid string: isDark}.
    @Test func savedFormatIsTheOldOne() {
        withScratchDefaults { defaults in
            DefaultsThemeStore(defaults: defaults).saveThemes([idA: .dark, idB: .light])
            let saved = defaults.dictionary(forKey: "gmailThemeIsDark") as? [String: Bool]
            #expect(saved == [idA.uuidString: true, idB.uuidString: false])
        }
    }

    @Test(
        arguments: wrongTypes.filter { !($0.value is [String: String]) } + [
            Raw(["a", 1], "a mixed array")
        ])
    func damagedValueIsNoThemes(stored: Raw) {
        withScratchDefaults { defaults in
            defaults.set(stored.value, forKey: "gmailThemeIsDark")
            #expect(DefaultsThemeStore(defaults: defaults).loadThemes().isEmpty)
        }
    }

    /// Each entry stands on its own: bad keys and values are skipped, the rest kept. A plist
    /// integer 0 or 1 is how a boolean may come back; any other number isn't one.
    @Test func damagedEntriesAreSkipped() {
        withScratchDefaults { defaults in
            defaults.set(
                [
                    idA.uuidString: true,
                    idB.uuidString.lowercased(): false,
                    idC.uuidString: "yes",
                    "not-a-uuid": true,
                    "": false,
                    // Ids of no account, with values that aren't a theme.
                    "00000000-0000-0000-0000-000000000101": 2,
                    "00000000-0000-0000-0000-000000000102": 0.5,
                    "00000000-0000-0000-0000-000000000103": -1,
                    "00000000-0000-0000-0000-000000000104": ["nested": true],
                    "00000000-0000-0000-0000-000000000105": Date(),
                    "00000000-0000-0000-0000-000000000106": Data([1]),
                    "00000000-0000-0000-0000-000000000107": "true",
                ] as [String: Any], forKey: "gmailThemeIsDark")
            #expect(DefaultsThemeStore(defaults: defaults).loadThemes() == [idA: .dark, idB: .light])
        }
    }

    @Test func plistIntegersZeroAndOneReadAsBooleans() {
        withScratchDefaults { defaults in
            defaults.set([idA.uuidString: 1, idB.uuidString: 0], forKey: "gmailThemeIsDark")
            #expect(DefaultsThemeStore(defaults: defaults).loadThemes() == [idA: .dark, idB: .light])
        }
    }
}

// MARK: Notification confirmations

@MainActor
struct ConfirmationStoreTests {
    @Test func nothingSavedIsNoneConfirmed() {
        withScratchDefaults { defaults in
            #expect(DefaultsConfirmationStore(defaults: defaults).confirmed.isEmpty)
        }
    }

    @Test func confirmationsRoundTripSorted() {
        withScratchDefaults { defaults in
            let store = DefaultsConfirmationStore(defaults: defaults)
            store.confirmed = [idC, idA, idB]
            #expect(DefaultsConfirmationStore(defaults: defaults).confirmed == [idA, idB, idC])
            #expect(defaults.stringArray(forKey: "gmailNotificationsOn") == [idA, idB, idC].map(\.uuidString))
            store.confirmed = []
            #expect(store.confirmed.isEmpty)
        }
    }

    @Test(
        arguments: wrongTypes.filter { !($0.value is [String]) } + [
            Raw(["not-a-uuid", ""], "strings that aren't UUIDs")
        ])
    func damagedValueIsNoneConfirmed(stored: Raw) {
        withScratchDefaults { defaults in
            defaults.set(stored.value, forKey: "gmailNotificationsOn")
            #expect(DefaultsConfirmationStore(defaults: defaults).confirmed.isEmpty)
        }
    }

    /// One element of another type doesn't lose the list (`stringArray` would give nothing).
    @Test func damagedElementsAreSkipped() {
        withScratchDefaults { defaults in
            defaults.set(
                [
                    idA.uuidString, 7, "nope", true, ["x"], idB.uuidString.lowercased(), Data([1]),
                    idA.uuidString, " \(idC.uuidString)",
                ] as [Any], forKey: "gmailNotificationsOn")
            #expect(DefaultsConfirmationStore(defaults: defaults).confirmed == [idA, idB])
        }
    }

    @Test func foundOffRoundTrips() {
        withScratchDefaults { defaults in
            let store = DefaultsConfirmationStore(defaults: defaults)
            #expect(store.foundOff.isEmpty)
            let when = Date(timeIntervalSince1970: 1_800_000_000.5)
            store.foundOff = [idA: when, idB: Date(timeIntervalSince1970: 0)]
            #expect(
                DefaultsConfirmationStore(defaults: defaults).foundOff == [
                    idA: when, idB: Date(timeIntervalSince1970: 0),
                ])
            store.foundOff[idA] = nil
            #expect(store.foundOff == [idB: Date(timeIntervalSince1970: 0)])
            // The confirmed list is kept apart.
            #expect(store.confirmed.isEmpty)
        }
    }

    @Test(arguments: wrongTypes.filter { !($0.value is [String: String]) })
    func damagedFoundOffIsEmpty(stored: Raw) {
        withScratchDefaults { defaults in
            defaults.set(stored.value, forKey: "gmailNotificationsFoundOff")
            #expect(DefaultsConfirmationStore(defaults: defaults).foundOff.isEmpty)
        }
    }

    /// Only entries with a UUID and a finite number of seconds count.
    @Test func damagedFoundOffEntriesAreSkipped() {
        withScratchDefaults { defaults in
            defaults.set(
                [
                    idA.uuidString: 100.0, idB.uuidString: true, idC.uuidString: "100", "nope": 5,
                    " \(idC.uuidString)": 7, UUID().uuidString: Double.infinity,
                ] as [String: Any], forKey: "gmailNotificationsFoundOff")
            #expect(DefaultsConfirmationStore(defaults: defaults).foundOff == [idA: Date(timeIntervalSince1970: 100)])
        }
    }
}

// MARK: Preferences

/// The flags, with their keys (shared with the Settings view's @AppStorage) and defaults.
enum Flag: CaseIterable, Sendable {
    case composeInWindow, openLinksInChrome, gmailMenuInSidebar, skipNotificationReminder,
        skipGmailNotificationReminder, tutorialSeen, checkForUpdates, askedAboutUpdates

    var key: String {
        switch self {
        case .composeInWindow: "composeInWindow"
        case .openLinksInChrome: "openLinksInChrome"
        case .gmailMenuInSidebar: "gmailMenuInSidebar"
        case .skipNotificationReminder: "skipNotificationReminder"
        case .skipGmailNotificationReminder: "skipGmailNotificationReminder"
        case .tutorialSeen: "tutorialSeen"
        case .checkForUpdates: "checkForUpdates"
        case .askedAboutUpdates: "askedAboutUpdates"
        }
    }

    var defaultValue: Bool {
        switch self {
        case .composeInWindow, .gmailMenuInSidebar: true
        case .openLinksInChrome, .skipNotificationReminder, .skipGmailNotificationReminder, .tutorialSeen,
            .checkForUpdates, .askedAboutUpdates:
            false
        }
    }

    @MainActor var keyPath: ReferenceWritableKeyPath<DefaultsPreferences, Bool> {
        switch self {
        case .composeInWindow: \.composeInWindow
        case .openLinksInChrome: \.openLinksInChrome
        case .gmailMenuInSidebar: \.gmailMenuInSidebar
        case .skipNotificationReminder: \.skipNotificationReminder
        case .skipGmailNotificationReminder: \.skipGmailNotificationReminder
        case .tutorialSeen: \.tutorialSeen
        case .checkForUpdates: \.checkForUpdates
        case .askedAboutUpdates: \.askedAboutUpdates
        }
    }
}

@MainActor
struct PreferencesTests {
    @Test func keysMatchTheSettingsView() {
        #expect(DefaultsPreferences.Key.composeInWindow == Flag.composeInWindow.key)
        #expect(DefaultsPreferences.Key.openLinksInChrome == Flag.openLinksInChrome.key)
        #expect(DefaultsPreferences.Key.gmailMenuInSidebar == Flag.gmailMenuInSidebar.key)
        #expect(DefaultsPreferences.Key.skipNotificationReminder == Flag.skipNotificationReminder.key)
        #expect(DefaultsPreferences.Key.skipGmailNotificationReminder == Flag.skipGmailNotificationReminder.key)
    }

    @Test func onlyAVersionIsKeptAsSkipped() {
        withScratchDefaults { defaults in
            let preferences = DefaultsPreferences(defaults: defaults)
            #expect(preferences.skippedUpdate == nil)
            preferences.skippedUpdate = "v1.2.0"
            #expect(preferences.skippedUpdate == "1.2.0")
            preferences.skippedUpdate = "1.2 <beta>"
            #expect(preferences.skippedUpdate == nil && defaults.object(forKey: "skippedUpdate") == nil)
            preferences.skippedUpdate = "2.0"
            preferences.skippedUpdate = nil
            #expect(preferences.skippedUpdate == nil)
            for damaged: Any in [42, "nonsense", ["1.0"]] {
                defaults.set(damaged, forKey: "skippedUpdate")
                #expect(preferences.skippedUpdate == nil)
            }
        }
    }

    @Test(arguments: Flag.allCases)
    func unsetIsTheDefault(flag: Flag) {
        withScratchDefaults { defaults in
            #expect(DefaultsPreferences(defaults: defaults)[keyPath: flag.keyPath] == flag.defaultValue)
        }
    }

    @Test(arguments: Flag.allCases, [true, false])
    func setValuesAreReadBackUnderTheirKey(flag: Flag, value: Bool) {
        withScratchDefaults { defaults in
            let prefs = DefaultsPreferences(defaults: defaults)
            prefs[keyPath: flag.keyPath] = value
            #expect(DefaultsPreferences(defaults: defaults)[keyPath: flag.keyPath] == value)
            #expect(defaults.object(forKey: flag.key) as? Bool == value)
        }
    }

    /// Setting one flag leaves the others at their defaults.
    @Test(arguments: Flag.allCases)
    func flagsAreIndependent(flag: Flag) {
        withScratchDefaults { defaults in
            let prefs = DefaultsPreferences(defaults: defaults)
            prefs[keyPath: flag.keyPath] = !flag.defaultValue
            for other in Flag.allCases where other != flag {
                #expect(prefs[keyPath: other.keyPath] == other.defaultValue)
            }
        }
    }

    /// A value of another type counts as unset (`bool(forKey:)` would read "YES" or 2 as true,
    /// and an unreadable value as false whatever the default).
    @Test(
        arguments: Flag.allCases,
        wrongTypes.filter { !($0.value is Bool) } + [
            Raw("YES", "the string YES"),
            Raw("true", "the string true"),
            Raw("0", "the string 0"),
            Raw(2, "the number 2"),
            Raw(-1, "the number -1"),
            Raw(0.5, "the fraction 0.5"),
        ])
    func damagedValueIsTheDefault(flag: Flag, stored: Raw) {
        withScratchDefaults { defaults in
            defaults.set(stored.value, forKey: flag.key)
            #expect(DefaultsPreferences(defaults: defaults)[keyPath: flag.keyPath] == flag.defaultValue)
        }
    }

    @Test(arguments: Flag.allCases)
    func plistIntegersZeroAndOneAreBooleans(flag: Flag) {
        withScratchDefaults { defaults in
            let prefs = DefaultsPreferences(defaults: defaults)
            defaults.set(1, forKey: flag.key)
            #expect(prefs[keyPath: flag.keyPath] == true)
            defaults.set(0, forKey: flag.key)
            #expect(prefs[keyPath: flag.keyPath] == false)
        }
    }
}

@MainActor
struct ProblemReportStoreTests {
    private func make() -> (DefaultsProblemReportStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        return (DefaultsProblemReportStore(defaults: defaults), defaults)
    }

    @Test func savedProblemsComeBack() {
        let (store, _) = make()
        #expect(store.handledProblems().version == "" && store.handledProblems().signatures.isEmpty)
        store.saveHandledProblems(
            version: "1.0", signatures: ["selectAll: notFound", "", String(repeating: "x", count: 81)])
        #expect(store.handledProblems().version == "1.0")
        #expect(store.handledProblems().signatures == ["selectAll: notFound"])
    }

    @Test func onlySoManyAreKept() {
        let (store, _) = make()
        store.saveHandledProblems(version: "1", signatures: Set((0..<300).map { "s\($0)" }))
        #expect(store.handledProblems().signatures.count == DefaultsProblemReportStore.maxSignatures)
    }

    @Test(arguments: [
        Raw("text", "a string"), Raw(["version": 3, "signatures": "a"], "wrong types"),
        Raw(["signatures": [1, "ok", ""]], "odd signatures"),
    ])
    func damagedValuesReadAsFarAsTheyMakeSense(raw: Raw) {
        let (store, defaults) = make()
        defaults.set(raw.value, forKey: DefaultsProblemReportStore.key)
        let read = store.handledProblems()
        #expect(read.version == "")
        #expect(read.signatures.isSubset(of: ["ok"]))
    }
}

@MainActor
struct ShortcutStoreTests {
    @Test func changesComeBackAndNoneRemovesThem() {
        withScratchDefaults { defaults in
            let store = DefaultsShortcutStore(defaults: defaults)
            #expect(store.shortcutOverrides().isEmpty)
            store.saveShortcutOverrides(["search": "cmd+k", "toggleRead": ""])
            #expect(store.shortcutOverrides() == ["search": "cmd+k", "toggleRead": ""])
            store.saveShortcutOverrides([:])
            #expect(defaults.object(forKey: DefaultsShortcutStore.key) == nil)
        }
    }

    @Test func damagedValuesReadAsFarAsTheyMakeSense() {
        withScratchDefaults { defaults in
            let store = DefaultsShortcutStore(defaults: defaults)
            defaults.set("text", forKey: DefaultsShortcutStore.key)
            #expect(store.shortcutOverrides().isEmpty)
            let long = String(repeating: "x", count: DefaultsShortcutStore.maxLength + 1)
            defaults.set(
                ["search": "cmd+k", "reload": 3, "": "cmd+r", long: "cmd+r", "back": long],
                forKey: DefaultsShortcutStore.key)
            #expect(store.shortcutOverrides() == ["search": "cmd+k"])
            defaults.set(
                Dictionary(uniqueKeysWithValues: (0..<200).map { ("a\($0)", "cmd+k") }),
                forKey: DefaultsShortcutStore.key)
            #expect(store.shortcutOverrides().count == DefaultsShortcutStore.maxEntries)
        }
    }
}

@MainActor
struct ScreenShortcutStoreTests {
    @Test func changesComeBackAndNoneRemovesThem() {
        withScratchDefaults { defaults in
            let store = DefaultsScreenShortcutStore(defaults: defaults)
            #expect(store.screenShortcutOverrides().isEmpty)
            store.saveScreenShortcutOverrides(["s.next": ["j", "shift+space"], "s.trash": []])
            #expect(store.screenShortcutOverrides() == ["s.next": ["j", "shift+space"], "s.trash": []])
            store.saveScreenShortcutOverrides([:])
            #expect(defaults.object(forKey: DefaultsScreenShortcutStore.key) == nil)
        }
    }

    @Test func damagedValuesReadAsFarAsTheyMakeSense() {
        withScratchDefaults { defaults in
            let store = DefaultsScreenShortcutStore(defaults: defaults)
            defaults.set("text", forKey: DefaultsScreenShortcutStore.key)
            #expect(store.screenShortcutOverrides().isEmpty)
            let long = String(repeating: "x", count: DefaultsScreenShortcutStore.maxLength + 1)
            let longID = String(repeating: "x", count: DefaultsScreenShortcutStore.maxIDLength + 1)
            defaults.set(
                [
                    "a": ["j", 3, long, ""], "b": "j", "": ["j"], longID: ["j"], "c": [3, long],
                    "d": Array(repeating: "k", count: 20),
                ],
                forKey: DefaultsScreenShortcutStore.key)
            // "c" held only damaged keys: not saved, rather than none.
            #expect(
                store.screenShortcutOverrides() == [
                    "a": ["j"], "d": Array(repeating: "k", count: ScreenShortcutRules.maxKeys),
                ])
            defaults.set(
                Dictionary(uniqueKeysWithValues: (0..<300).map { ("a\($0)", ["j"]) }),
                forKey: DefaultsScreenShortcutStore.key)
            #expect(store.screenShortcutOverrides().count == DefaultsScreenShortcutStore.maxEntries)
        }
    }
}
