import Combine
import Foundation
import MailDeskDomain

/// Settings › Shortcuts: the menus' shortcuts, each changed by typing a new one, removed, or
/// reset; then plugins' screens' keys, several to a shortcut, each added by typing it or
/// removed; all reset at once. Also what the menus show.
@MainActor
public final class ShortcutsViewModel: ObservableObject {
    public struct Row: Identifiable, Equatable {
        public let id: ShortcutAction
        public let title: String
        /// The key as menus show it (`⇧⌘N`), or "None".
        public let keys: String
        public let isDefault: Bool
        /// Why it hasn't the key it wanted: another action has it.
        public let clash: String?
    }

    /// The rows of one menu.
    public struct Group: Identifiable, Equatable {
        public let id: String
        public let rows: [Row]
    }

    /// A key of a screen's shortcut, with its own remove button.
    public struct KeyChip: Identifiable, Equatable {
        public var id: String { combo.description }
        public let combo: KeyCombo
        /// As menus show it (`⇧Space`).
        public let keys: String
    }

    /// A screen's shortcut: its keys.
    public struct ScreenRow: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let keys: [KeyChip]
        public let isDefault: Bool
        /// Why it hasn't a key it wanted: another of the screen's has it.
        public let clash: String?
        /// Below the most keys a shortcut may have.
        public let canAdd: Bool
    }

    /// A screen's shortcuts, under its name.
    public struct ScreenGroup: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let rows: [ScreenRow]
    }

    /// The action waiting for its new key (typed next), if any.
    @Published public private(set) var recording: ShortcutAction?
    /// The screen's shortcut waiting for a key to add (typed next), if any.
    @Published public private(set) var recordingScreen: String?
    /// Why the key typed wasn't taken, or what else changed.
    @Published public private(set) var message: String?

    private let shortcuts: ShortcutsInteractor
    private let screens: ScreenShortcutsInteractor
    private var subscriptions: Set<AnyCancellable> = []

    public init(shortcuts: ShortcutsInteractor, screens: ScreenShortcutsInteractor) {
        self.shortcuts = shortcuts
        self.screens = screens
        shortcuts.$bindings.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        screens.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
    }

    /// The menus they are in, in the menus' order.
    public var groups: [Group] {
        let menus: [(String, [ShortcutAction])] = [
            (String(localized: "File"), [.newMessage, .addAccount]),
            (String(localized: "View"), [.reload, .back, .forward, .inbox, .newerMail, .olderMail]),
            (String(localized: "Message"), [.search, .mailList, .toggleRead]),
            (String(localized: "Account"), [.nextAccount, .previousAccount]),
        ]
        return menus.map { title, actions in
            Group(
                id: title,
                rows: actions.map {
                    Row(
                        id: $0, title: Self.title(of: $0), keys: Self.display(shortcuts.combo(for: $0)),
                        isDefault: shortcuts.isDefault($0), clash: clash(for: $0))
                })
        }
    }

    /// Each plugin's screen's shortcuts, in the order the screens came.
    public var screenGroups: [ScreenGroup] {
        screens.groups.map { group in
            ScreenGroup(
                id: group.id, title: group.title,
                rows: group.shortcuts.map { shortcut in
                    let combos = screens.combos(for: shortcut.id)
                    return ScreenRow(
                        id: shortcut.id, title: shortcut.title,
                        keys: combos.map { KeyChip(combo: $0, keys: Self.display($0)) },
                        isDefault: screens.isDefault(shortcut.id), clash: screenClash(for: shortcut.id),
                        canAdd: combos.count < ScreenShortcutRules.maxKeys)
                })
        }
    }

    /// Shown, not changed: the accounts' keys follow the sidebar's order.
    public var fixedKeys: (title: String, keys: String) {
        (String(localized: "Go to Account 1–9"), "⌘1 – ⌘9")
    }

    /// Above the list while an action lost its key to another.
    public var clashNote: String? {
        let count =
            ShortcutAction.allCases.filter { shortcuts.clash(for: $0) != nil }.count
            + screens.bindings.keys.filter { screens.clash(for: $0) != nil }.count
        return count == 0 ? nil : String(localized: "Shortcuts taken by another: \(count). Each is marked below.")
    }

    private func clash(for action: ShortcutAction) -> String? {
        shortcuts.clash(for: action).map {
            String(localized: "Its shortcut \(Self.display($0.combo)) is taken by “\(Self.title(of: $0.holder))”.")
        }
    }

    private func screenClash(for id: String) -> String? {
        screens.clash(for: id).map { clash in
            String(
                localized: "Its shortcut \(Self.display(clash.combo)) is taken by “\(screenTitle(of: clash.holder))”.")
        }
    }

    /// A screen's shortcut's title (one of the registered: the rules name no other).
    private func screenTitle(of id: String) -> String {
        screens.groups.flatMap(\.shortcuts).filter { $0.id == id }.map(\.title).joined()
    }

    public var canResetAll: Bool { !shortcuts.allDefault || !screens.allDefault }

    /// The key a menu item has now; nil: none.
    public func combo(for action: ShortcutAction) -> KeyCombo? { shortcuts.combo(for: action) }

    public func startRecording(_ action: ShortcutAction) {
        recording = action
        recordingScreen = nil
        message = nil
    }

    /// The next key typed is added to the screen's shortcut.
    public func startRecording(screen id: String) {
        recordingScreen = id
        recording = nil
        message = nil
    }

    public func cancelRecording() {
        recording = nil
        recordingScreen = nil
    }

    /// A key typed while recording (nil: one that can't be part of a shortcut). Taken, the
    /// recording ends; refused, it goes on and says why.
    public func typed(_ combo: KeyCombo?) {
        guard let action = recording else { return }
        guard let combo else {
            message = String(localized: "This key can't be part of a shortcut.")
            return
        }
        switch shortcuts.set(combo, for: action) {
        case nil:
            recording = nil
            message = nil
        case .needsCommandOrControl:
            message = String(localized: "Add ⌘ or ⌃: without them the key would be typed into Gmail.")
        case .reserved:
            message = String(localized: "\(Self.display(combo)) is kept by macOS or MailDesk.")
        case .takenBy(let other):
            message = String(localized: "\(Self.display(combo)) is already used by “\(Self.title(of: other))”.")
        }
    }

    /// A key typed while adding one to a screen's shortcut (nil: one that can't be part of a
    /// shortcut). Taken, the recording ends; refused, it goes on and says why.
    public func typedForScreen(_ combo: KeyCombo?) {
        guard let id = recordingScreen else { return }
        guard let combo else {
            message = String(localized: "This key can't be part of a shortcut.")
            return
        }
        switch screens.add(combo, to: id) {
        case nil:
            recordingScreen = nil
            message = nil
        case .menusKey:
            message = String(localized: "Keys with ⌘ or ⌃ are the menus': choose one without them.")
        case .reserved:
            message = String(localized: "\(Self.display(combo)) moves between the sidebar and the screen.")
        case .takenBy(let other):
            message = String(localized: "\(Self.display(combo)) is already used by “\(screenTitle(of: other))”.")
        case .full:
            message = String(localized: "A shortcut has \(ScreenShortcutRules.maxKeys) keys at most.")
        }
    }

    /// The key's remove button.
    public func remove(_ combo: KeyCombo, fromScreen id: String) {
        recordingScreen = nil
        message = nil
        screens.remove(combo, from: id)
    }

    /// Back to the screen's own keys; a shortcut that had one shows it lost it (`clash`).
    public func resetScreen(_ id: String) {
        cancelRecording()
        message = nil
        screens.reset(id)
    }

    /// Delete while recording: no key for it.
    public func removeRecorded() {
        guard let action = recording else { return }
        shortcuts.remove(action)
        recording = nil
        message = nil
    }

    /// Back to MailDesk's own key; an action that had it shows it lost it (`Row.clash`).
    public func reset(_ action: ShortcutAction) {
        cancelRecording()
        message = nil
        shortcuts.reset(action)
    }

    public func resetAll() {
        cancelRecording()
        message = nil
        shortcuts.resetAll()
        screens.resetAll()
    }

    /// The menu item's own title.
    public static func title(of action: ShortcutAction) -> String {
        switch action {
        case .newMessage: String(localized: "New Message")
        case .addAccount: String(localized: "Add Account…")
        case .reload: String(localized: "Reload Page")
        case .back: String(localized: "Back")
        case .forward: String(localized: "Forward")
        case .inbox: String(localized: "Go to Inbox")
        case .newerMail: String(localized: "Newer Mail")
        case .olderMail: String(localized: "Older Mail")
        case .search: String(localized: "Search Mail")
        case .mailList: String(localized: "Go to Mail List")
        case .toggleRead: String(localized: "Mark as Read or Unread")
        case .nextAccount: String(localized: "Next Account")
        case .previousAccount: String(localized: "Previous Account")
        }
    }

    /// As menus show it: ⌃⌥⇧⌘, then the key.
    public static func display(_ combo: KeyCombo?) -> String {
        guard let combo else { return String(localized: "None") }
        let symbols: [(KeyCombo.Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let modifiers = symbols.filter { combo.modifiers.contains($0.0) }.map(\.1).joined()
        let key: String =
            switch combo.key {
            case .character(let character): String(character).uppercased()
            case .special(let special):
                switch special {
                case .leftArrow: "←"
                case .rightArrow: "→"
                case .upArrow: "↑"
                case .downArrow: "↓"
                case .tab: "⇥"
                case .space: String(localized: "Space")
                case .return: "↩"
                case .delete: "⌫"
                case .forwardDelete: "⌦"
                case .home: "↖"
                case .end: "↘"
                case .pageUp: "⇞"
                case .pageDown: "⇟"
                }
            }
        return modifiers + key
    }
}
