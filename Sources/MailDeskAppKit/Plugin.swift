import MailDeskDI
import MailDeskDomain
import SwiftUI

/// A feature built into the app from outside this package (MailDesk Pro's). It gets MailDesk's
/// services from the container and adds its own; its screens and Settings tabs join the
/// window's.
@MainActor
public protocol MailDeskPlugin {
    /// Registers the plugin's services, after MailDesk's own (so they can be resolved here).
    func assemble(into container: Container) throws
    /// Once at launch, after MailDesk's coordinator started.
    func start(_ resolver: Resolver) throws
    /// Screens shown in the window's detail instead of Gmail, each with a sidebar row.
    func screens(_ resolver: Resolver) throws -> [PluginScreen]
    /// Tabs added to Settings after MailDesk's own.
    func settingsTabs(_ resolver: Resolver) throws -> [PluginSettingsTab]
    /// Buttons in Gmail's action bar (after its read or unread button), each with what a press
    /// does with the conversations it was for.
    func actionBarButtons(_ resolver: Resolver) throws -> [PluginActionBarButton]
    /// Shown for an account whose page can't reach Gmail, instead of MailDesk's notice; the
    /// first plugin's that has one.
    func unreachablePage(_ resolver: Resolver) throws -> PluginUnreachablePage?
    /// Screens of one account at a time, as rows under the accounts (`Screens.list` says which).
    func accountScreens(_ resolver: Resolver) throws -> [PluginAccountScreen]
    /// Keys its screens act on while they have the keyboard, listed in Settings › Shortcuts
    /// under each screen's name, where the user may change them. The screen looks the key
    /// pressed up in `ScreenShortcutsInteractor` (`KeyCombo(event:)`).
    func screenShortcuts(_ resolver: Resolver) throws -> [ScreenShortcutGroup]
}

extension MailDeskPlugin {
    public func start(_ resolver: Resolver) throws {}
    public func screens(_ resolver: Resolver) throws -> [PluginScreen] { [] }
    public func settingsTabs(_ resolver: Resolver) throws -> [PluginSettingsTab] { [] }
    public func actionBarButtons(_ resolver: Resolver) throws -> [PluginActionBarButton] { [] }
    public func unreachablePage(_ resolver: Resolver) throws -> PluginUnreachablePage? { nil }
    public func accountScreens(_ resolver: Resolver) throws -> [PluginAccountScreen] { [] }
    public func screenShortcuts(_ resolver: Resolver) throws -> [ScreenShortcutGroup] { [] }
}

/// A plugin's button in Gmail's action bar.
public struct PluginActionBarButton {
    public let button: ActionBarButton
    public let pressed: (_ account: UUID, _ conversations: [String]) -> Void

    /// - Parameter pressed: the account whose page it was and Gmail's thread ids (never empty).
    public init(_ button: ActionBarButton, pressed: @escaping (_ account: UUID, _ conversations: [String]) -> Void) {
        self.button = button
        self.pressed = pressed
    }
}

/// A plugin's view for an account whose page can't reach Gmail (no connection).
public struct PluginUnreachablePage {
    let make: (UUID, @escaping () -> Void) -> AnyView

    /// - Parameter make: the account, and Try Again (its page loads once more).
    public init(_ make: @escaping (_ account: UUID, _ retry: @escaping () -> Void) -> some View) {
        self.make = { AnyView(make($0, $1)) }
    }
}

/// A plugin's screen of one account at a time, listed under the accounts it names
/// (`Screens.list`), after their Gmail folders.
public struct PluginAccountScreen {
    public let screen: Screen
    let make: (UUID) -> AnyView

    /// - Parameter view: the account's view (made again for each account).
    public init(_ screen: Screen, view: @escaping (_ account: UUID) -> some View) {
        self.screen = screen
        make = { AnyView(view($0)) }
    }
}

/// A plugin's screen and the view drawn for it.
public struct PluginScreen {
    public let screen: Screen
    public let view: AnyView
    /// Drawn under the screen's sidebar row's title (what is coming up, say); empty for nothing.
    public let sidebarDetail: AnyView?
    /// Drawn under the screen's sidebar row while the screen is shown, above the accounts.
    public let sidebarPanel: SidebarPanel?
    /// Drawn as the sidebar row's icon instead of the screen's symbol (with a badge, say).
    public private(set) var sidebarIcon: AnyView?

    public init(_ screen: Screen, view: some View) {
        self.screen = screen
        self.view = AnyView(view)
        sidebarDetail = nil
        sidebarPanel = nil
    }

    public init(_ screen: Screen, view: some View, sidebarDetail: some View) {
        self.screen = screen
        self.view = AnyView(view)
        self.sidebarDetail = AnyView(sidebarDetail)
        sidebarPanel = nil
    }

    public init(_ screen: Screen, view: some View, sidebarDetail: some View, sidebarPanel: SidebarPanel) {
        self.screen = screen
        self.view = AnyView(view)
        self.sidebarDetail = AnyView(sidebarDetail)
        self.sidebarPanel = sidebarPanel
    }

    /// The screen with its sidebar row's icon drawn by the plugin.
    public func sidebarIcon(_ icon: some View) -> PluginScreen {
        var screen = self
        screen.sidebarIcon = AnyView(icon)
        return screen
    }
}

/// A screen's own choices in the sidebar (beside its view they would narrow it): rows under its
/// row while it is shown, which unfolds like the selected account's folders (folded or not is
/// remembered; the accounts are folded meanwhile). The sidebar draws them, so the arrow keys
/// walk them with the other rows; Return or Space, or a click, flips a box.
@MainActor
public final class SidebarPanel: ObservableObject {
    /// Set by the plugin as its choices change.
    @Published public var rows: [SidebarPanelRow]
    let toggle: (String) -> Void

    /// - Parameter toggle: a box's row clicked or chosen by key, by its id.
    public init(rows: [SidebarPanelRow] = [], toggle: @escaping (String) -> Void) {
        self.rows = rows
        self.toggle = toggle
    }
}

/// A row of a `SidebarPanel`: a heading (a group's name, a line saying why there is nothing),
/// or a box, ticked or not, in its colour.
public struct SidebarPanelRow: Identifiable, Equatable {
    public enum Kind: Equatable {
        case heading
        case box(isOn: Bool, tint: Color)
    }

    /// Unique within the panel.
    public let id: String
    /// Already localized, or the user's own name for something.
    public let title: String
    public let kind: Kind

    public init(id: String, title: String, kind: Kind) {
        self.id = id
        self.title = title
        self.kind = kind
    }
}

/// A plugin's tab in Settings.
public struct PluginSettingsTab: Identifiable {
    public let id: String
    /// Already localized.
    public let title: String
    /// An SF Symbol.
    public let systemImage: String
    public let view: AnyView

    public init(id: String, title: String, systemImage: String, view: some View) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.view = AnyView(view)
    }
}

/// What the app is launched with; set in the executable's `App.init`, before anything else.
@MainActor
public enum MailDeskLaunch {
    public static var plugins: [MailDeskPlugin] = []
    /// Whether the app checks for and offers MailDesk's releases (asked once, Settings, the app
    /// menu's Check for Updates…). Off for an edition not released there: an update from them
    /// would replace it with MailDesk.
    public static var offersUpdates = true
}

/// An account's colour (`AvatarStyle.colorIndex`), as its avatar has it; for plugins' views.
public enum AccountColor {
    public static func color(_ index: Int) -> Color { AccountAvatar.color(index) }
}

extension EnvironmentValues {
    /// Goes up each time the screen shown should take the keyboard (its sidebar row clicked, or
    /// Return on it): a plugin's screen moves the keyboard into its view when this changes, or
    /// when it appears with a count it hasn't acted on yet (keep the count acted on somewhere
    /// that outlives the view: shown by ⌘0, the keyboard stays in the sidebar).
    @Entry public var screenFocusRequests = 0
    /// Goes up each time ⌘L (Go to Mail List) is pressed over the screen: its own place to start
    /// from (a calendar's today), the keyboard on it.
    @Entry public var screenHomeRequests = 0
    /// Goes up each time ⌘R (Reload) is pressed over the screen: it reads its data again,
    /// quietly (what is shown stays until the new data replaces it).
    @Entry public var screenReloadRequests = 0
}
