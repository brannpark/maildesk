import AppKit
import SwiftUI

@main
struct MailDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("MailDesk", id: "main") {
            ContentView()
                .environmentObject(model)
                .modifier(GmailThemedWindow(theme: model.windowTheme))
                .frame(minWidth: 800, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            SidebarCommands()
            MenuCommands(model: model)
        }

        Settings {
            SettingsView()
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
            Notifier.shared.start()
            AppModel.shared.start()
        }
        installMouseHistoryButtons()
    }

    @objc private func openURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text), url.scheme?.lowercased() == "mailto" else { return }
        MainActor.assumeIsolated { AppModel.shared.compose(mailto: url) }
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
                guard let webView = AppModel.shared.selectedSession?.webView,
                      let window = webView.window, window.windowNumber == windowNumber,
                      let hit = window.contentView?.hitTest(point),
                      hit === webView || hit.isDescendant(of: webView) else { return false }
                if back { webView.goBack() } else { webView.goForward() }
                return true
            }
            return handled ? nil : event
        }
    }
}

struct MenuCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Message") { model.compose() }
                .keyboardShortcut("n")
            Button("Add Account…") { model.addAccount() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(after: .toolbar) {
            Button("Reload Page") { model.selectedSession?.webView.reload() }
                .keyboardShortcut("r")
            Button("Back") { model.selectedSession?.webView.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { model.selectedSession?.webView.goForward() }
                .keyboardShortcut("]")
            Button("Go to Inbox") { model.selectedSession?.load(GmailLinks.inbox) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Divider()
        }

        CommandMenu("Account") {
            Button("Next Account") { model.selectAdjacent(1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Account") { model.selectAdjacent(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Divider()
            // ⌘1…⌘9 for the first nine, in sidebar order; the rest are listed without a key.
            ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                let button = Button(account.displayName) { model.select(index: index) }
                if index < 9 {
                    button.keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                } else {
                    button
                }
            }
            Divider()
            Button("Sign Out of This Account…") {
                if let id = model.selectedID { model.confirmSignOut(id) }
            }
            .disabled(model.selectedID == nil)
            Button("Remove This Account…") {
                if let id = model.selectedID { model.confirmRemove(id) }
            }
            .disabled(model.selectedID == nil)
        }
    }
}

/// The window takes the selected account's Gmail theme (light or dark).
struct GmailThemedWindow: ViewModifier {
    @ObservedObject var theme: WindowTheme

    func body(content: Content) -> some View {
        content.preferredColorScheme(theme.scheme)
    }
}

struct SettingsView: View {
    @AppStorage(Prefs.composeInWindow) private var composeInWindow = true
    @AppStorage(Prefs.openLinksInChrome) private var openLinksInChrome = false
    @AppStorage(Prefs.gmailMenuInSidebar) private var gmailMenuInSidebar = true
    @State private var defaultAppResult: String?

    var body: some View {
        Form {
            Section("Windows") {
                Toggle("Open new messages and email links in their own window", isOn: $composeInWindow)
                Toggle("Open links from messages in Google Chrome", isOn: $openLinksInChrome)
            }
            Section {
                Toggle("Show Gmail's folders and labels in the sidebar", isOn: $gmailMenuInSidebar)
                    .onChange(of: gmailMenuInSidebar) { _, enabled in
                        AppModel.shared.setGmailMenuInSidebar(enabled)
                    }
            } footer: {
                Text("Gmail's own menu is hidden. If Gmail's layout isn't recognized, its menu stays on the page.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Email links") {
                    Button("Make MailDesk the Default Email App") { makeDefaultEmailApp() }
                }
                if let defaultAppResult {
                    Text(defaultAppResult).foregroundStyle(.secondary)
                }
            } footer: {
                Text("For notifications with sender and subject, turn on Desktop notifications in each account's Gmail settings (General).")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }

    private func makeDefaultEmailApp() {
        Task {
            do {
                try await NSWorkspace.shared.setDefaultApplication(
                    at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto")
                defaultAppResult = "Email links now open in MailDesk."
            } catch {
                defaultAppResult = error.localizedDescription
            }
        }
    }
}
