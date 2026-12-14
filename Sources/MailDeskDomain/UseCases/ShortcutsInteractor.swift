import Combine
import Foundation

/// The menus' shortcuts: MailDesk's own, or the ones the user chose in Settings. Each can be
/// changed, removed or reset on its own, or all reset at once.
@MainActor
public final class ShortcutsInteractor: ObservableObject {
    /// Every action's key; missing: the user removed it.
    @Published public private(set) var bindings: [ShortcutAction: KeyCombo]
    /// Actions whose key another one took (resetting that one, or saved twice): the key it
    /// wanted and who has it. Shown beside the action until it is changed or the other lets go.
    @Published private var displaced: [ShortcutAction: Clash] = [:]

    /// A key two actions wanted: `holder` has it.
    public struct Clash: Equatable, Sendable {
        public let combo: KeyCombo
        public let holder: ShortcutAction
    }

    private let store: ShortcutStore

    /// The saved changes are read as far as they make sense: unknown actions, keys that can't
    /// be shortcuts, reserved ones and a key given twice (the later action, in menu order,
    /// loses it) fall back to the default, or to none where the default is taken.
    public init(store: ShortcutStore) {
        self.store = store
        let saved = store.shortcutOverrides()
        var taken: [ShortcutAction: KeyCombo] = [:]
        var displaced: [ShortcutAction: Clash] = [:]
        for action in ShortcutAction.allCases {
            // The key saved (an empty one: removed), else, or if it can't be had, the default.
            let text = saved[action.rawValue]
            var candidates = text.flatMap { KeyCombo(text: $0) }.map { [$0] } ?? []
            if text?.isEmpty != true { candidates.append(action.defaultCombo) }
            if let wanted = candidates.first,
                case .takenBy(let holder) = ShortcutRules.refusal(wanted, for: action, among: taken)
            {
                displaced[action] = Clash(combo: wanted, holder: holder)
            }
            taken[action] = candidates.first { ShortcutRules.refusal($0, for: action, among: taken) == nil }
        }
        bindings = taken
        self.displaced = displaced
    }

    /// The action's key now; nil: none.
    public func combo(for action: ShortcutAction) -> KeyCombo? {
        bindings[action]
    }

    /// The key `action` wanted that another has, while that one still has it.
    public func clash(for action: ShortcutAction) -> Clash? {
        displaced[action].flatMap { bindings[$0.holder] == $0.combo ? $0 : nil }
    }

    public func isDefault(_ action: ShortcutAction) -> Bool {
        combo(for: action) == action.defaultCombo
    }

    public var allDefault: Bool { ShortcutAction.allCases.allSatisfy(isDefault) }

    /// Gives `action` the key, or says why not (nothing changes then).
    @discardableResult
    public func set(_ combo: KeyCombo, for action: ShortcutAction) -> ShortcutRules.Refusal? {
        if let refusal = ShortcutRules.refusal(combo, for: action, among: bindings) { return refusal }
        bindings[action] = combo
        displaced[action] = nil
        save()
        return nil
    }

    /// No key for `action`.
    public func remove(_ action: ShortcutAction) {
        bindings[action] = nil
        displaced[action] = nil
        save()
    }

    /// Back to MailDesk's own key. Another action holding that key loses it (it then has
    /// none, shown so), as resetting must always work. Returns that action.
    @discardableResult
    public func reset(_ action: ShortcutAction) -> ShortcutAction? {
        let combo = action.defaultCombo
        let holder = ShortcutAction.allCases.first { $0 != action && bindings[$0] == combo }
        if let holder {
            bindings[holder] = nil
            displaced[holder] = Clash(combo: combo, holder: action)
        }
        bindings[action] = combo
        displaced[action] = nil
        save()
        return holder
    }

    public func resetAll() {
        bindings = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, $0.defaultCombo) })
        displaced = [:]
        save()
    }

    /// Only what differs from the defaults.
    private func save() {
        var overrides: [String: String] = [:]
        for action in ShortcutAction.allCases where !isDefault(action) {
            overrides[action.rawValue] = combo(for: action)?.description ?? ""
        }
        store.saveShortcutOverrides(overrides)
    }
}
