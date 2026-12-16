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
}

extension MailDeskPlugin {
    public func start(_ resolver: Resolver) throws {}
    public func screens(_ resolver: Resolver) throws -> [PluginScreen] { [] }
    public func settingsTabs(_ resolver: Resolver) throws -> [PluginSettingsTab] { [] }
}

/// A plugin's screen and the view drawn for it.
public struct PluginScreen {
    public let screen: Screen
    public let view: AnyView
    /// Drawn under the screen's sidebar row's title (what is coming up, say); empty for nothing.
    public let sidebarDetail: AnyView?
    /// Drawn under the screen's sidebar row while the screen is shown, above the accounts.
    public let sidebarPanel: SidebarPanel?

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
}

/// A screen's own choices in the sidebar, under its row while it is shown (beside its view they
/// would narrow it; the accounts are folded meanwhile): a folding group titled `title`,
/// remembered folded or not. `view` sizes itself, at most `sidebarPanelRoom` high so the
/// accounts below stay in sight (scrolling past it), and isn't selectable.
public struct SidebarPanel {
    public let title: String
    public let view: AnyView

    public init(title: String, _ view: some View) {
        self.title = title
        self.view = AnyView(view)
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
}

/// An account's colour (`AvatarStyle.colorIndex`), as its avatar has it; for plugins' views.
public enum AccountColor {
    public static func color(_ index: Int) -> Color { AccountAvatar.color(index) }
}

extension EnvironmentValues {
    /// The height a screen's `sidebarPanel` may take without pushing the sidebar's other rows
    /// out of sight; nil outside one.
    @Entry public var sidebarPanelRoom: CGFloat?
}
