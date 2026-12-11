import Combine
import Foundation

/// The window follows the selected account's Gmail theme, not the system: Gmail's dark mode is
/// an account setting that ignores prefers-color-scheme. Themes are remembered per account.
@MainActor
public final class ThemeInteractor: ObservableObject {
    /// nil follows the system (until any Gmail theme is known).
    @Published public private(set) var appearance: Appearance?

    private let store: ThemeStore
    private let windows: AppWindows
    private var themes: [UUID: Appearance]
    private var selectedID: UUID?

    public init(store: ThemeStore, windows: AppWindows, selectedID: UUID?) {
        self.store = store
        self.windows = windows
        themes = store.loadThemes()
        self.selectedID = selectedID
        // Open in the theme this account's Gmail had last time, not the system's.
        appearance = selectedID.flatMap { themes[$0] }
    }

    public func selectionChanged(to id: UUID?) {
        selectedID = id
        apply()
    }

    /// An account's Gmail page settled on a theme.
    public func pageAppearance(_ appearance: Appearance, for id: UUID) {
        guard themes[id] != appearance else { return }
        themes[id] = appearance
        store.saveThemes(themes)
        if id == selectedID { apply() }
    }

    public func forget(_ id: UUID) {
        guard themes.removeValue(forKey: id) != nil else { return }
        store.saveThemes(themes)
    }

    /// An account whose theme isn't known yet (new, or on a sign-in page) keeps the current
    /// theme: falling back to the system's would flash.
    private func apply() {
        guard let id = selectedID, let theme = themes[id], theme != appearance else { return }
        windows.prepareAppearanceFade()
        appearance = theme
    }
}
