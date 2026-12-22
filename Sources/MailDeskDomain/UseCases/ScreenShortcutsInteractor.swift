import Combine
import Foundation

/// Plugins' screens' keys (`ScreenShortcutGroup`, registered at launch): each shortcut's keys,
/// the screen's own or the ones the user chose in Settings; keys added or removed one by one,
/// a shortcut reset, or all of them. A screen looks the key pressed up here.
@MainActor
public final class ScreenShortcutsInteractor: ObservableObject {
    /// The screens' groups, in the order registered.
    @Published public private(set) var groups: [ScreenShortcutGroup] = []
    /// Every registered shortcut's keys; empty: the user removed them all.
    @Published public private(set) var bindings: [String: [KeyCombo]] = [:]
    /// Shortcuts that lost a key to another of their screen (resetting that one, or saved
    /// twice): the key and who has it, shown beside the shortcut until either changes.
    @Published private var displaced: [String: Clash] = [:]

    /// A key two shortcuts of a screen wanted: `holder` has it.
    public struct Clash: Equatable, Sendable {
        public let combo: KeyCombo
        public let holder: String
    }

    private let store: ScreenShortcutStore
    /// As read at launch, kept for shortcuts not registered (yet, or not in this build).
    private var saved: [String: [String]]

    public init(store: ScreenShortcutStore) {
        self.store = store
        saved = store.screenShortcutOverrides()
    }

    /// Adds a screen's shortcuts with the keys saved for them, read as far as they make sense:
    /// keys that can't be a screen's or that an earlier shortcut of the screen has are
    /// dropped (the latter shown as a clash); none readable: the screen's own. A screen
    /// registered before, or a shortcut id another screen has, is ignored.
    public func register(_ group: ScreenShortcutGroup) {
        guard !groups.contains(where: { $0.id == group.id }) else { return }
        let known = Set(bindings.keys)
        guard
            let group = ScreenShortcutGroup(
                id: group.id, title: group.title, shortcuts: group.shortcuts.filter { !known.contains($0.id) })
        else { return }
        var taken: [String: [KeyCombo]] = [:]
        for shortcut in group.shortcuts {
            var wanted = shortcut.defaults
            if let texts = saved[shortcut.id] {
                let read = texts.compactMap { KeyCombo(text: $0) }
                if texts.isEmpty || !read.isEmpty { wanted = read }
            }
            taken[shortcut.id] = []
            for combo in wanted {
                switch ScreenShortcutRules.refusal(combo, for: shortcut.id, among: taken) {
                case nil: if taken[shortcut.id]?.contains(combo) == false { taken[shortcut.id]?.append(combo) }
                case .takenBy(let holder): displaced[shortcut.id] = Clash(combo: combo, holder: holder)
                default: break
                }
            }
        }
        groups.append(group)
        for (id, keys) in taken { bindings[id] = keys }
    }

    /// The shortcut's keys now, in the order shown; none for an unknown one.
    public func combos(for id: String) -> [KeyCombo] { bindings[id] ?? [] }

    /// The shortcut of the screen `screen` that has the key, if any.
    public func shortcut(for combo: KeyCombo, in screen: String) -> String? {
        group(screen)?.shortcuts.first { combos(for: $0.id).contains(combo) }?.id
    }

    /// The key the shortcut lost to another, while that one still has it.
    public func clash(for id: String) -> Clash? {
        displaced[id].flatMap { combos(for: $0.holder).contains($0.combo) ? $0 : nil }
    }

    public func isDefault(_ id: String) -> Bool {
        guard let shortcut = shortcut(id) else { return true }
        return combos(for: id) == shortcut.defaults
    }

    public var allDefault: Bool { bindings.keys.allSatisfy(isDefault) }

    /// Adds the key to the shortcut's, or says why not (nothing changes then). A key it has
    /// already, or an unknown shortcut, changes nothing.
    @discardableResult
    public func add(_ combo: KeyCombo, to id: String) -> ScreenShortcutRules.Refusal? {
        guard let screen = screen(of: id) else { return nil }
        if let refusal = ScreenShortcutRules.refusal(combo, for: id, among: bindings(of: screen)) { return refusal }
        guard !combos(for: id).contains(combo) else { return nil }
        bindings[id]?.append(combo)
        displaced[id] = nil
        save()
        return nil
    }

    /// Takes the key from the shortcut's.
    public func remove(_ combo: KeyCombo, from id: String) {
        guard let index = bindings[id]?.firstIndex(of: combo) else { return }
        bindings[id]?.remove(at: index)
        displaced[id] = nil
        save()
    }

    /// Back to the screen's own keys. Another shortcut of the screen holding one loses it
    /// (shown so), as resetting must always work. Returns those shortcuts.
    @discardableResult
    public func reset(_ id: String) -> [String] {
        guard let shortcut = shortcut(id), let screen = screen(of: id) else { return [] }
        var holders: [String] = []
        for other in screen.shortcuts where other.id != id {
            let lost = combos(for: other.id).filter(shortcut.defaults.contains)
            guard let first = lost.first else { continue }
            bindings[other.id]?.removeAll(where: lost.contains)
            displaced[other.id] = Clash(combo: first, holder: id)
            holders.append(other.id)
        }
        bindings[id] = shortcut.defaults
        displaced[id] = nil
        save()
        return holders
    }

    /// Every registered shortcut back to its screen's keys.
    public func resetAll() {
        for group in groups {
            for shortcut in group.shortcuts { bindings[shortcut.id] = shortcut.defaults }
        }
        displaced = [:]
        save()
    }

    private func group(_ screen: String) -> ScreenShortcutGroup? { groups.first { $0.id == screen } }

    private func screen(of id: String) -> ScreenShortcutGroup? {
        groups.first { $0.shortcuts.contains { $0.id == id } }
    }

    private func shortcut(_ id: String) -> ScreenShortcut? {
        screen(of: id)?.shortcuts.first { $0.id == id }
    }

    private func bindings(of screen: ScreenShortcutGroup) -> [String: [KeyCombo]] {
        bindings.filter { id, _ in screen.shortcuts.contains { $0.id == id } }
    }

    /// Only what differs from the screens' own; what was saved for shortcuts not registered
    /// is kept as it was.
    private func save() {
        var overrides = saved.filter { bindings[$0.key] == nil }
        for id in bindings.keys where !isDefault(id) {
            overrides[id] = combos(for: id).map(\.description)
        }
        saved = overrides
        store.saveScreenShortcutOverrides(overrides)
    }
}
