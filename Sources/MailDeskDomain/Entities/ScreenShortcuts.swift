import Foundation

/// What a key does on a plugin's screen while the screen has the keyboard (its Next, say).
/// Unlike the menus' shortcuts it may have several keys, and keys without ⌘ or ⌃: only the
/// screen sees them, nothing is typed into Gmail there.
public struct ScreenShortcut: Hashable, Sendable, Identifiable {
    /// Unique among every screen's (say `<screen>.<action>`); the saved keys are kept by it.
    public let id: String
    /// Already localized.
    public let title: String
    /// The screen's own keys, in the order shown (the first is the one its buttons name).
    public let defaults: [KeyCombo]

    static let maxIDLength = 80

    /// nil for a blank or overlong id, or a blank title. Default keys a screen's key can't be,
    /// one given twice, or more than `ScreenShortcutRules.maxKeys` are dropped.
    public init?(id: String, title: String, defaults: [KeyCombo]) {
        guard !id.trimmingCharacters(in: .whitespaces).isEmpty, id.count <= Self.maxIDLength,
            !title.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        self.id = id
        self.title = title
        var kept: [KeyCombo] = []
        for combo in defaults where !kept.contains(combo) && ScreenShortcutRules.allows(combo) {
            kept.append(combo)
        }
        self.defaults = Array(kept.prefix(ScreenShortcutRules.maxKeys))
    }

    /// The same, with other defaults (already allowed).
    private init(_ shortcut: ScreenShortcut, defaults: [KeyCombo]) {
        id = shortcut.id
        title = shortcut.title
        self.defaults = defaults
    }

    func with(defaults: [KeyCombo]) -> ScreenShortcut { ScreenShortcut(self, defaults: defaults) }
}

/// One screen's shortcuts, as Settings › Shortcuts lists them under the screen's name.
public struct ScreenShortcutGroup: Hashable, Sendable, Identifiable {
    /// The screen's id (`Screen.id`).
    public let id: String
    /// Already localized: the screen's name.
    public let title: String
    public let shortcuts: [ScreenShortcut]

    /// nil for a blank id or title, or no shortcuts. A shortcut whose id came before is
    /// dropped, and so is a default key an earlier one of the group has (a key does one thing).
    public init?(id: String, title: String, shortcuts: [ScreenShortcut]) {
        guard !id.trimmingCharacters(in: .whitespaces).isEmpty,
            !title.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        var ids: Set<String> = []
        var keys: Set<KeyCombo> = []
        var kept: [ScreenShortcut] = []
        for shortcut in shortcuts where ids.insert(shortcut.id).inserted {
            let defaults = shortcut.defaults.filter { !keys.contains($0) }
            keys.formUnion(defaults)
            kept.append(shortcut.with(defaults: defaults))
        }
        guard !kept.isEmpty else { return nil }
        self.id = id
        self.title = title
        self.shortcuts = kept
    }
}

/// Which keys a screen's shortcut may have.
public enum ScreenShortcutRules {
    public enum Refusal: Equatable, Sendable {
        /// ⌘ and ⌃ keys are the menus' (and ⌘1–9's, ⌘L's…), which work over the screen too.
        case menusKey
        /// Tab and ⇧Tab move the keyboard between the sidebar and the screen.
        case reserved
        /// Another shortcut of the same screen has it.
        case takenBy(String)
        /// It has `maxKeys` already.
        case full
    }

    /// Keys one shortcut may have.
    public static let maxKeys = 8

    public static let reserved: Set<KeyCombo> = Set(
        [KeyCombo(.special(.tab), []), KeyCombo(.special(.tab), .shift)].compactMap { $0 })

    /// Whether a screen's shortcut may have the key at all, whoever else has it.
    static func allows(_ combo: KeyCombo) -> Bool {
        combo.modifiers.isDisjoint(with: [.command, .control]) && !reserved.contains(combo)
    }

    /// nil when `combo` may be added to `id`'s keys, given the screen's `bindings` (its own
    /// included). A key it has already needs nothing.
    public static func refusal(_ combo: KeyCombo, for id: String, among bindings: [String: [KeyCombo]]) -> Refusal? {
        guard combo.modifiers.isDisjoint(with: [.command, .control]) else { return .menusKey }
        if reserved.contains(combo) { return .reserved }
        let own = bindings[id] ?? []
        if own.contains(combo) { return nil }
        if let owner = bindings.keys.sorted().first(where: { $0 != id && bindings[$0]?.contains(combo) == true }) {
            return .takenBy(owner)
        }
        return own.count >= maxKeys ? .full : nil
    }
}
