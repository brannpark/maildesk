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

    private init() {
        do {
            container = try CompositionRoot.makeContainer()
            coordinator = try container.resolve()
            windowModels = WindowModels(
                window: try container.resolve(), sidebar: try container.resolve(),
                readingPane: try container.resolve(), pager: try container.resolve(), setup: try container.resolve(),
                problems: try container.resolve(), tutorial: try container.resolve())
            settings = try container.resolve()
        } catch {
            // A missing or circular registration is a programming error: fail loudly at launch.
            fatalError("MailDesk could not be put together: \(error)")
        }
    }
}

@main
struct MailDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let services = AppServices.shared

    var body: some Scene {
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
                problems: services.windowModels.problems, settings: services.settings)
        }

        Settings {
            SettingsView(model: services.settings)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Other apps hand over mailto: links as a "get URL" Apple Event.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppServices.shared.coordinator.start()
            (try? AppServices.shared.container.resolve(UpdatesInteractor.self))?.start()
            (try? AppServices.shared.container.resolve(CrashWatch.self))?.start()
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
    func applicationDidBecomeActive(_ notification: Notification) {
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

    /// ⌘F in the main window goes to Gmail's search field, wherever the keyboard is (also the
    /// sidebar). Taken before the menus, whose Find would search the page's text instead.
    private func installSearchShortcut() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                event.charactersIgnoringModifiers?.lowercased() == "f"
            else { return event }
            let windowNumber = event.windowNumber
            let handled = MainActor.assumeIsolated { () -> Bool in
                let model = AppServices.shared.windowModels.window
                guard let webView = (model.selectedPage as? WebSession)?.webView,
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

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Task { await settings.checkForUpdatesNow() } }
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
                .keyboardShortcut("n")
            Button("Add Account…") { model.addAccount() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(after: .toolbar) {
            Button("Reload Page") { model.reload() }
                .keyboardShortcut("r")
            Button("Back") { model.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { model.goForward() }
                .keyboardShortcut("]")
            Button("Go to Inbox") { model.goToInbox() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Newer Mail") { pager.showNewer() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!pager.canShowNewer)
            Button("Older Mail") { pager.showOlder() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!pager.canShowOlder)
            Divider()
        }

        CommandMenu("Message") {
            Button("Search Mail") { model.focusSearch() }
                .keyboardShortcut("f")
                .disabled(!model.hasSelectedPage)
            Button("Go to Mail List") { model.focusMailList() }
                .keyboardShortcut("l")
                .disabled(!model.hasSelectedPage)
            Divider()
            Button("Mark as Read or Unread") { model.toggleRead() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(!model.hasSelectedPage)
        }

        CommandMenu("Account") {
            Button("Next Account") { model.selectNext() }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Account") { model.selectPrevious() }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Divider()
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
            Section {
                Toggle("Check for updates", isOn: $model.checkForUpdates)
            } footer: {
                Text("Once a day MailDesk asks GitHub for the latest version number. Nothing else is sent.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }
}
