import AppKit
import MailDeskDI
import MailDeskDomain
import MailDeskPlatform
import MailDeskPresentation
import SwiftUI

/// Everything the app's scenes use, put together once at launch by `CompositionRoot`.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let container: Container
    let coordinator: AppCoordinator
    let windowModels: WindowModels
    let settings: SettingsViewModel
    let shortcuts: ShortcutsViewModel
    let plugins: [MailDeskPlugin]
    /// The plugins' screens' views, by `Screen.id`.
    let screenViews: [String: AnyView]
    let screenDetails: [String: AnyView]
    let screenIcons: [String: AnyView]
    let screenPanels: [String: SidebarPanel]
    let settingsTabs: [PluginSettingsTab]
    let unreachablePage: PluginUnreachablePage?

    private init() {
        do {
            plugins = MailDeskLaunch.plugins
            container = try CompositionRoot.makeContainer(plugins: plugins)
            coordinator = try container.resolve()
            var views: [String: AnyView] = [:]
            var details: [String: AnyView] = [:]
            var icons: [String: AnyView] = [:]
            var panels: [String: SidebarPanel] = [:]
            var tabs: [PluginSettingsTab] = []
            var unreachable: PluginUnreachablePage?
            var accountViews: [String: PluginAccountScreen] = [:]
            let screenShortcuts: ScreenShortcutsInteractor = try container.resolve()
            for plugin in plugins {
                // Before the coordinator starts: its first page is made with them.
                for button in try plugin.actionBarButtons(container) {
                    coordinator.actionBarButtons.add(button.button, pressed: button.pressed)
                }
                if unreachable == nil { unreachable = try plugin.unreachablePage(container) }
                for screen in try plugin.screens(container) {
                    coordinator.screens.add(screen.screen)
                    views[screen.screen.id] = screen.view
                    details[screen.screen.id] = screen.sidebarDetail
                    icons[screen.screen.id] = screen.sidebarIcon
                    panels[screen.screen.id] = screen.sidebarPanel
                }
                for screen in try plugin.accountScreens(container) {
                    coordinator.screens.addAccountScreen(screen.screen)
                    accountViews[screen.screen.id] = screen
                }
                tabs += try plugin.settingsTabs(container)
                try plugin.screenShortcuts(container).forEach(screenShortcuts.register)
            }
            screenViews = views
            screenDetails = details
            screenIcons = icons
            screenPanels = panels
            settingsTabs = tabs
            unreachablePage = unreachable
            windowModels = WindowModels(
                window: try container.resolve(), sidebar: try container.resolve(),
                readingPane: try container.resolve(), pager: try container.resolve(), setup: try container.resolve(),
                problems: try container.resolve(), tutorial: try container.resolve(), screenViews: views,
                screenDetails: details, screenIcons: icons, screenPanels: panels, unreachablePage: unreachable,
                accountScreenViews: accountViews)
            settings = try container.resolve()
            shortcuts = try container.resolve()
        } catch {
            // A missing or circular registration is a programming error: fail loudly at launch.
            fatalError("MailDesk could not be put together: \(error)")
        }
    }
}

/// The app's scenes; the executable's `App` (MailDesk's, or MailDesk Pro's with its plugins)
/// shows them, with `MailDeskAppDelegate` as its delegate.
public struct MailDeskScenes: Scene {
    private let services = AppServices.shared

    public init() {}

    public var body: some Scene {
        Window("MailDesk", id: "main") {
            ContentView(models: services.windowModels)
                .modifier(GmailThemedWindow(model: services.windowModels.window))
                .frame(minWidth: 800, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            SidebarCommands()
            MenuCommands(
                model: services.windowModels.window, pager: services.windowModels.pager,
                problems: services.windowModels.problems, settings: services.settings, shortcuts: services.shortcuts)
        }

        Settings {
            TabView {
                SettingsView(model: services.settings)
                    .tabItem { Label("General", systemImage: "gearshape") }
                ShortcutsSettingsView(model: services.shortcuts)
                    .tabItem { Label("Shortcuts", systemImage: "keyboard") }
                ForEach(services.settingsTabs) { tab in
                    tab.view.tabItem { Label(tab.title, systemImage: tab.systemImage) }
                }
            }
        }
    }
}

public final class MailDeskAppDelegate: NSObject, NSApplicationDelegate {
    public func applicationWillFinishLaunching(_ notification: Notification) {
        // Other apps hand over mailto: links as a "get URL" Apple Event.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppServices.shared.coordinator.start()
            if MailDeskLaunch.offersUpdates {
                (try? AppServices.shared.container.resolve(UpdatesInteractor.self))?.start()
            }
            (try? AppServices.shared.container.resolve(CrashWatch.self))?.start()
            for plugin in AppServices.shared.plugins {
                do { try plugin.start(AppServices.shared.container) } catch {
                    fatalError("A plugin could not start: \(error)")
                }
            }
        }
        installMouseHistoryButtons()
        installSearchShortcut()
        installTutorialReturn()
    }

    /// Return is Next on a tutorial tip, wherever the keyboard is (the tip may not be key).
    private func installTutorialReturn() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 36 || event.keyCode == 76,
                event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.numericPad).isEmpty
            else { return event }
            let handled = MainActor.assumeIsolated { AppServices.shared.windowModels.tutorial.returnPressed() }
            return handled ? nil : event
        }
    }

    /// Back from System Settings: whether notifications are allowed now.
    public func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            Task { await AppServices.shared.coordinator.appBecameActive() }
        }
    }

    @objc private func openURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
            let url = URL(string: text), url.scheme?.lowercased() == "mailto"
        else { return }
        MainActor.assumeIsolated { AppServices.shared.coordinator.compose(mailto: url) }
    }

    /// ⌘F (or the key chosen for Search Mail) in the main window goes to Gmail's search field,
    /// wherever the keyboard is (also the sidebar). Taken before the menus, whose Find would
    /// search the page's text instead.
    private func installSearchShortcut() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let windowNumber = event.windowNumber
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let combo = AppServices.shared.shortcuts.combo(for: .search), KeyCombo(event: event) == combo
                else { return false }
                let model = AppServices.shared.windowModels.window
                // Over an extension's screen the key is the screen's (or the menus').
                guard model.showsMail, let webView = (model.selectedPage as? WebSession)?.webView,
                    webView.window?.windowNumber == windowNumber
                else { return false }
                model.focusSearch()
                return true
            }
            return handled ? nil : event
        }
    }

    /// WKWebView ignores a mouse's back and forward (thumb) buttons; over the main page they
    /// move through its history.
    private func installMouseHistoryButtons() {
        NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { event in
            guard event.buttonNumber == 3 || event.buttonNumber == 4 else { return event }
            let back = event.buttonNumber == 3
            let windowNumber = event.windowNumber
            let point = event.locationInWindow
            // Local monitors run on the main thread.
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let webView = (AppServices.shared.windowModels.window.selectedPage as? WebSession)?.webView,
                    let window = webView.window, window.windowNumber == windowNumber,
                    let hit = window.contentView?.hitTest(point),
                    hit === webView || hit.isDescendant(of: webView)
                else { return false }
                if back { webView.goBack() } else { webView.goForward() }
                return true
            }
            return handled ? nil : event
        }
    }
}

struct MenuCommands: Commands {
    @ObservedObject var model: MainWindowViewModel
    @ObservedObject var pager: PagerViewModel
    let problems: ProblemReportViewModel
    let settings: SettingsViewModel
    /// The keys the user chose in Settings › Shortcuts, else MailDesk's own.
    @ObservedObject var shortcuts: ShortcutsViewModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if MailDeskLaunch.offersUpdates {
                Button("Check for Updates…") { Task { await settings.checkForUpdatesNow() } }
            }
        }
        CommandGroup(replacing: .help) {
            Button("MailDesk Tour") { model.showTutorial(.tour) }
                .disabled(!model.hasAccounts)
            Button("Keyboard Shortcuts Tutorial") { model.showTutorial(.shortcuts) }
                .disabled(!model.hasAccounts)
            // Opens a new GitHub issue in the browser, filled in; nothing is sent from here.
            Button("Report a Problem…") { problems.report() }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Message") { model.compose() }
                .shortcut(shortcuts.combo(for: .newMessage))
            Button("Add Account…") { model.addAccount() }
                .shortcut(shortcuts.combo(for: .addAccount))
        }

        CommandGroup(after: .toolbar) {
            Button("Reload Page") { model.reload() }
                .shortcut(shortcuts.combo(for: .reload))
                .disabled(!model.canReload)
            Button("Back") { model.goBack() }
                .shortcut(shortcuts.combo(for: .back))
                .disabled(!model.showsMail)
            Button("Forward") { model.goForward() }
                .shortcut(shortcuts.combo(for: .forward))
                .disabled(!model.showsMail)
            Button("Go to Inbox") { model.goToInbox() }
                .shortcut(shortcuts.combo(for: .inbox))
                .disabled(!model.showsMail)
            Button("Newer Mail") { pager.showNewer() }
                .shortcut(shortcuts.combo(for: .newerMail))
                .disabled(!pager.canShowNewer || !model.showsMail)
            Button("Older Mail") { pager.showOlder() }
                .shortcut(shortcuts.combo(for: .olderMail))
                .disabled(!pager.canShowOlder || !model.showsMail)
            Divider()
        }

        CommandMenu("Message") {
            Button("Search Mail") { model.focusSearch() }
                .shortcut(shortcuts.combo(for: .search))
                .disabled(!model.showsMail)
            Button("Go to Mail List") { model.focusMailList() }
                .shortcut(shortcuts.combo(for: .mailList))
                .disabled(!model.canGoToList)
            Divider()
            Button("Mark as Read or Unread") { model.toggleRead() }
                .shortcut(shortcuts.combo(for: .toggleRead))
                .disabled(!model.showsMail)
        }

        CommandMenu("Account") {
            Button("Next Account") { model.selectNext() }
                .shortcut(shortcuts.combo(for: .nextAccount))
            Button("Previous Account") { model.selectPrevious() }
                .shortcut(shortcuts.combo(for: .previousAccount))
            Divider()
            // The extensions' screens, above the accounts as in the sidebar: ⌘0, ⌘-, ⌘= in order.
            ForEach(model.screenMenu) { item in
                let button = Button(item.title) { model.showScreen(item.id) }
                if let shortcut = item.shortcut {
                    button.keyboardShortcut(KeyEquivalent(shortcut))
                } else {
                    button
                }
            }
            .disabled(!model.hasAccounts)
            // ⌘1…⌘9 for the first nine, in sidebar order; the rest are listed without a key.
            ForEach(model.accountMenu) { item in
                let button = Button(item.title) { model.select(index: item.index) }
                if let shortcut = item.shortcut {
                    button.keyboardShortcut(KeyEquivalent(shortcut))
                } else {
                    button
                }
            }
            Divider()
            Button("Sign Out of This Account…") { model.signOutSelected() }
                .disabled(model.selectedAccountID == nil)
            Button("Remove This Account…") { model.removeSelected() }
                .disabled(model.selectedAccountID == nil)
        }
    }
}

/// The window takes the selected account's Gmail theme (light or dark).
struct GmailThemedWindow: ViewModifier {
    @ObservedObject var model: MainWindowViewModel

    func body(content: Content) -> some View {
        content.preferredColorScheme(model.appearance.map { $0 == .dark ? .dark : .light })
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        Form {
            Section("Windows") {
                Toggle("Open new messages and email links in their own window", isOn: $model.composeInWindow)
                Toggle("Open links from messages in Google Chrome", isOn: $model.openLinksInChrome)
            }
            Section {
                Toggle("Show Gmail's folders and labels in the sidebar", isOn: $model.gmailMenuInSidebar)
            } footer: {
                Text("Gmail's own menu is hidden. If Gmail's layout isn't recognized, its menu stays on the page.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Email links") {
                    Button("Make MailDesk the Default Email App") {
                        Task { await model.makeDefaultEmailApp() }
                    }
                }
                if let result = model.defaultAppResult {
                    Text(result).foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "For notifications with sender and subject, turn on Desktop notifications in each account's Gmail settings (General)."
                )
                .foregroundStyle(.secondary)
            }
            if MailDeskLaunch.offersUpdates {
                Section {
                    Toggle("Check for updates", isOn: $model.checkForUpdates)
                } footer: {
                    Text("Once a day MailDesk asks GitHub for the latest version number. Nothing else is sent.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }
}
