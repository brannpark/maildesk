import Combine
import Foundation
import MailDeskDomain

/// Settings › Shortcuts: the menus' shortcuts, each changed by typing a new one, removed, or
/// reset; all reset at once. Also what the menus show.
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

    /// The action waiting for its new key (typed next), if any.
    @Published public private(set) var recording: ShortcutAction?
    /// Why the key typed wasn't taken, or what else changed.
    @Published public private(set) var message: String?

    private let shortcuts: ShortcutsInteractor
    private var subscription: AnyCancellable?

    public init(shortcuts: ShortcutsInteractor) {
        self.shortcuts = shortcuts
        subscription = shortcuts.$bindings.sink { [weak self] _ in self?.objectWillChange.send() }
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

    /// Shown, not changed: the accounts' keys follow the sidebar's order.
    public var fixedKeys: (title: String, keys: String) {
        (String(localized: "Go to Account 1–9"), "⌘1 – ⌘9")
    }

    /// Above the list while an action lost its key to another.
    public var clashNote: String? {
        let count = ShortcutAction.allCases.filter { shortcuts.clash(for: $0) != nil }.count
        return count == 0 ? nil : String(localized: "Shortcuts taken by another: \(count). Each is marked below.")
    }

    private func clash(for action: ShortcutAction) -> String? {
        shortcuts.clash(for: action).map {
            String(localized: "Its shortcut \(Self.display($0.combo)) is taken by “\(Self.title(of: $0.holder))”.")
        }
    }

    public var canResetAll: Bool { !shortcuts.allDefault }

    /// The key a menu item has now; nil: none.
    public func combo(for action: ShortcutAction) -> KeyCombo? { shortcuts.combo(for: action) }

    public func startRecording(_ action: ShortcutAction) {
        recording = action
        message = nil
    }

    public func cancelRecording() { recording = nil }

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

    /// Delete while recording: no key for it.
    public func removeRecorded() {
        guard let action = recording else { return }
        shortcuts.remove(action)
        recording = nil
        message = nil
    }

    /// Back to MailDesk's own key; an action that had it shows it lost it (`Row.clash`).
    public func reset(_ action: ShortcutAction) {
        recording = nil
        message = nil
        shortcuts.reset(action)
    }

    public func resetAll() {
        recording = nil
        message = nil
        shortcuts.resetAll()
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
                case .home: "↖"
                case .end: "↘"
                case .pageUp: "⇞"
                case .pageDown: "⇟"
                }
            }
        return modifiers + key
    }
}
