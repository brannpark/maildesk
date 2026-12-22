import Foundation

/// A key with its modifiers, as a menu item's shortcut. Kept as text (`cmd+shift+n`) so the
/// stored form doesn't depend on AppKit; the views turn it into SwiftUI's and AppKit's.
public struct KeyCombo: Hashable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// Keys without a printable character.
    public enum Special: String, CaseIterable, Sendable {
        case leftArrow, rightArrow, upArrow, downArrow, tab, space, `return`, delete, forwardDelete, home, end, pageUp
        case pageDown
    }

    public enum Key: Hashable, Sendable {
        /// A lowercase ASCII letter, digit or punctuation mark.
        case character(Character)
        case special(Special)
    }

    public let key: Key
    public let modifiers: Modifiers

    /// The characters a shortcut's key may be: what menus show and US keyboards type unshifted.
    static let characters = Set("abcdefghijklmnopqrstuvwxyz0123456789[];',./-=`\\")
    static let names: [(name: String, modifier: Modifiers)] = [
        ("ctrl", .control), ("opt", .option), ("shift", .shift), ("cmd", .command),
    ]

    /// nil for a key that can't be a shortcut (an uppercase or non-ASCII character, a space
    /// given as a character).
    public init?(_ key: Key, _ modifiers: Modifiers) {
        if case .character(let character) = key, !Self.characters.contains(character) { return nil }
        self.key = key
        self.modifiers = modifiers
    }

    /// `shift+cmd+n`, `ctrl+tab`, `opt+cmd+leftArrow`: modifiers in menus' order (⌃⌥⇧⌘), then the key.
    public var description: String {
        let names = Self.names.filter { modifiers.contains($0.modifier) }.map(\.name)
        let key: String =
            switch self.key {
            case .character(let character): String(character)
            case .special(let special): special.rawValue
            }
        return (names + [key]).joined(separator: "+")
    }

    /// Reads `description`'s form; nil for anything else (unknown or repeated names, no key).
    public init?(text: String) {
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "cmd++" isn't a key: "=" is.
        guard let last = parts.popLast(), !last.isEmpty else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            guard let modifier = Self.names.first(where: { $0.name == part })?.modifier,
                !modifiers.contains(modifier)
            else { return nil }
            modifiers.insert(modifier)
        }
        if let special = Special(rawValue: last) {
            self.init(.special(special), modifiers)
        } else if last.count == 1, let character = last.first {
            self.init(.character(character), modifiers)
        } else {
            return nil
        }
    }
}

/// What a shortcut in MailDesk's menus does: those the user may change.
public enum ShortcutAction: String, CaseIterable, Sendable {
    case newMessage, addAccount
    case reload, back, forward, inbox, newerMail, olderMail
    case search, mailList, toggleRead
    case nextAccount, previousAccount

    /// MailDesk's own, as in its menus since the first version.
    public var defaultCombo: KeyCombo {
        let (key, modifiers): (KeyCombo.Key, KeyCombo.Modifiers) =
            switch self {
            case .newMessage: (.character("n"), .command)
            case .addAccount: (.character("n"), [.command, .shift])
            case .reload: (.character("r"), .command)
            case .back: (.character("["), .command)
            case .forward: (.character("]"), .command)
            case .inbox: (.character("i"), [.command, .shift])
            case .newerMail: (.special(.leftArrow), [.command, .option])
            case .olderMail: (.special(.rightArrow), [.command, .option])
            case .search: (.character("f"), .command)
            case .mailList: (.character("l"), .command)
            case .toggleRead: (.character("u"), [.command, .shift])
            case .nextAccount: (.special(.tab), .control)
            case .previousAccount: (.special(.tab), [.control, .shift])
            }
        // swiftlint:disable:next force_unwrapping
        return KeyCombo(key, modifiers)!  // every key above is one a shortcut may be
    }
}

/// Which keys a shortcut may have.
public enum ShortcutRules {
    /// Why a key can't be a shortcut.
    public enum Refusal: Equatable, Sendable {
        /// Without ⌘ or ⌃ it would take a key typed into Gmail, or one of the mail list's.
        case needsCommandOrControl
        /// macOS's or MailDesk's own (Quit, Close, Copy, ⌘1–9 for the accounts, ⌘0 ⌘- ⌘= for the screens…).
        case reserved
        /// Another action has it.
        case takenBy(ShortcutAction)
    }

    /// Kept by macOS and the menus MailDesk doesn't let change: quit, hide, close, minimize,
    /// settings, the Edit menu, the sidebar and full screen, the accounts' ⌘1–9, and ⌘0, ⌘- and ⌘= for
    /// the screens above them in the sidebar (`MainWindowViewModel.screenKeys`).
    public static let reserved: Set<KeyCombo> = {
        let command: [Character] =
            ["q", "h", "w", "m", ",", "a", "c", "v", "x", "z", "`", "-", "="] + Array("0123456789")
        var keys = Set(command.compactMap { KeyCombo(.character($0), .command) })
        let others: [(Character, KeyCombo.Modifiers)] = [
            ("z", [.command, .shift]), ("h", [.command, .option]), ("m", [.command, .option]),
            ("s", [.command, .control]), ("f", [.command, .control]), ("q", [.command, .control]),
            ("v", [.command, .option, .shift]),
        ]
        keys.formUnion(others.compactMap { KeyCombo(.character($0.0), $0.1) })
        return keys
    }()

    /// nil when `combo` may be `action`'s, given the others' `bindings`.
    public static func refusal(
        _ combo: KeyCombo, for action: ShortcutAction, among bindings: [ShortcutAction: KeyCombo]
    ) -> Refusal? {
        guard !combo.modifiers.isDisjoint(with: [.command, .control]) else { return .needsCommandOrControl }
        if reserved.contains(combo) { return .reserved }
        let owner = ShortcutAction.allCases.first { $0 != action && bindings[$0] == combo }
        return owner.map { .takenBy($0) }
    }
}
