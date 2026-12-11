import AppKit
import OSLog
import SwiftUI
import WebKit

/// Whether new mail can reach Notification Center the way it should, and what is missing.
///
/// Two things matter: macOS must allow MailDesk's notifications, and each account's Gmail
/// must have "Desktop notifications" on. Without the Gmail setting MailDesk still notices new
/// mail from the unread count, but it can only say "New message" instead of the sender and
/// subject Gmail puts in its own notifications.
@MainActor
final class NotificationSetup: ObservableObject {
    /// macOS doesn't show MailDesk's notifications.
    @Published private(set) var systemOff = false
    /// Accounts whose Gmail has desktop notifications off.
    @Published private(set) var gmailOff: Set<UUID> = []
    @Published private(set) var checking = false

    var needsAttention: Bool { systemOff || !gmailOff.isEmpty }

    /// Accounts confirmed to have Gmail's notifications on are not checked again: the check loads
    /// a whole Gmail page. Saved as uuid strings.
    private static let confirmedKey = "gmailNotificationsOn"
    private var confirmed: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString).sorted(), forKey: Self.confirmedKey) }
    }

    func refreshSystem() async {
        systemOff = await Notifier.shared.systemBlocks()
    }

    /// Accounts waiting for a check; one hidden Gmail page at a time.
    private var queue: [UUID] = []
    private var worker: Task<Void, Never>?
    /// Accounts whose setting was read (or found signed out) since launch.
    private var settled: Set<UUID> = []

    /// Reads Gmail's setting for the given accounts (default: all not yet confirmed), one at a time.
    /// Returns once the queue, including accounts queued by other callers, has been worked through.
    func checkGmail(_ ids: [UUID]? = nil) async {
        let ids = ids ?? AppModel.shared.accounts.map(\.id).filter { !confirmed.contains($0) }
        queue += ids.filter { !queue.contains($0) }
        if worker == nil {
            checking = true
            worker = Task { [weak self] in
                while let self, !self.queue.isEmpty {
                    await self.check(self.queue.removeFirst())
                }
                self?.worker = nil
                self?.checking = false
            }
        }
        await worker?.value
    }

    private func check(_ id: UUID) async {
        let model = AppModel.shared
        // The sidebar position, so the log says which check this was without naming the account.
        let n = (model.accounts.firstIndex { $0.id == id } ?? -1) + 1
        guard model.account(id) != nil else { return }
        guard await model.isSignedIn(id) else {
            GmailNotificationSetting.log.info("Account \(n): not checked, signed out")
            gmailOff.remove(id)
            settled.insert(id)
            return
        }
        GmailNotificationSetting.log.info("Account \(n): reading Gmail's notification setting")
        guard let setting = await GmailNotificationSetting.read(model.dataStore(for: id)),
              model.account(id) != nil else { return }
        settled.insert(id)
        switch setting {
        case .on:
            gmailOff.remove(id)
            confirmed.insert(id)
        case .off:
            gmailOff.insert(id)
            confirmed.remove(id)
        case .signedOut:
            gmailOff.remove(id)
        }
    }

    /// The user switched to the account: read its setting if that hasn't worked yet since launch
    /// (it may have timed out, or the account was added). Later, so its page loads first.
    func accountSelected(_ id: UUID) {
        guard !confirmed.contains(id), !settled.contains(id), !queue.contains(id) else { return }
        Task {
            try? await Task.sleep(for: .seconds(10))
            guard !self.settled.contains(id) else { return }
            await self.checkGmail([id])
        }
    }

    /// The account was removed or signed out: whatever was known about it no longer holds.
    func forget(_ id: UUID) {
        gmailOff.remove(id)
        confirmed.remove(id)
        settled.remove(id)
    }

    /// At launch: says once which accounts have Gmail's notifications off, unless macOS blocks
    /// MailDesk's notifications anyway (Notifier reminds about that itself).
    func remindAboutGmail() {
        let model = AppModel.shared
        let off = model.accounts.filter { gmailOff.contains($0.id) }
        guard let first = off.first, !systemOff,
              !Prefs.flag(Prefs.skipGmailNotificationReminder, default: false) else { return }
        let alert = NSAlert()
        alert.messageText = off.count == 1
            ? "Gmail notifications are off for \(first.displayName)"
            : "Gmail notifications are off for \(off.count) accounts"
        var text = "New mail then shows only as a count, without the sender and subject. Turn on Desktop notifications in Gmail's settings, under General."
        if off.count > 1 { text += "\n\n" + off.map(\.displayName).joined(separator: "\n") }
        alert.informativeText = text
        alert.addButton(withTitle: "Open Gmail Settings")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't remind me at launch"
        let choice = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: Prefs.skipGmailNotificationReminder)
        }
        if choice == .alertFirstButtonReturn { openGmailSetting(first.id) }
    }

    /// Brings up the account in the main window, at the setting in Gmail's settings.
    func openGmailSetting(_ id: UUID) {
        let model = AppModel.shared
        model.selectedID = id
        NSApp.activate()
        MainWindow.current?.makeKeyAndOrderFront(nil)
        model.session(for: id)?.showNotificationSetting()
    }

    /// Gmail's settings were left (usually after Save Changes): read the setting again.
    func settingsLeft(_ id: UUID) {
        guard gmailOff.contains(id) else { return }
        Task { await checkGmail([id]) }
    }
}

/// Reads the account's "Desktop notifications" setting from Gmail's settings page.
///
/// The setting isn't anywhere else on the page, so the General tab is loaded in a hidden web view
/// with the account's store, the radio group read, and the view thrown away. Its radios are named
/// `sx_ten` in every language: "^u,^i" new mail, "^u,^i,^io_im" important mail, "" off.
@MainActor
enum GmailNotificationSetting {
    private static let world = WKContentWorld.world(name: "MailDeskSettingCheck")
    private static let page = URL(string: "https://mail.google.com/mail/u/0/#settings/general")!
    /// Only the outcome and what the page showed instead; nothing about the account.
    static let log = Logger(subsystem: "io.github.brannpark.MailDesk", category: "notifications")

    enum Setting { case on, off, signedOut }

    /// On (new or important mail), off, signed out (Gmail sent the page to Google's sign-in),
    /// or nil when it couldn't be read.
    static func read(_ store: WKWebsiteDataStore) async -> Setting? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        // Gmail would otherwise play its sounds or start a chat from here.
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        webView.customUserAgent = WebSession.userAgent
        webView.isInspectable = false
        webView.load(URLRequest(url: page))
        defer { webView.stopLoading() }

        let probe = """
          if (location.protocol !== 'https:' || location.host !== 'mail.google.com') return 'away';
          const radios = [...document.querySelectorAll('input[type="radio"][name="sx_ten"]')];
          if (radios.length < 2 || !radios.some(r => r.value === '')) return 'waiting ' + location.hash + ' radios=' + radios.length;
          const checked = radios.find(r => r.checked);
          if (!checked) return 'waiting none checked';
          return checked.value === '' ? 'off' : 'on';
        """
        var last = "nothing"
        for second in 1...40 {
            try? await Task.sleep(for: .seconds(1))
            guard !webView.isLoading || webView.url?.host == "mail.google.com" else { continue }
            let answer = (try? await webView.callAsyncJavaScript(probe, arguments: [:], in: nil, contentWorld: world)) as? String
            last = answer ?? "no answer"
            switch answer {
            case "on", "off":
                log.info("Gmail desktop notifications \(answer ?? "", privacy: .public) after \(second) s")
                return answer == "on" ? .on : .off
            // Sent to Google's sign-in: the store isn't signed in.
            case "away" where !webView.isLoading && webView.url?.host == "accounts.google.com":
                log.info("Gmail notification setting not read: signed out")
                return .signedOut
            case "away" where !webView.isLoading:
                log.info("Gmail notification setting unreadable: left mail.google.com")
                return nil
            default: continue
            }
        }
        log.info("Gmail notification setting unreadable: \(last, privacy: .public)")
        return nil
    }
}

/// Toolbar "!" shown while notifications aren't fully set up; it explains what to change.
struct NotificationSetupButton: View {
    @ObservedObject var setup: NotificationSetup
    @State private var showing = false

    var body: some View {
        if setup.needsAttention {
            Button {
                showing.toggle()
            } label: {
                Label("Notifications Need Attention", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
            .help("New mail notifications aren't fully set up")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                NotificationSetupGuide(setup: setup) { showing = false }
            }
        }
    }
}

/// What is missing for new mail notifications, and where to turn it on.
struct NotificationSetupGuide: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var setup: NotificationSetup
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Mail Notifications")
                .font(.headline)
            if setup.systemOff {
                issue(
                    title: "macOS doesn't show MailDesk's notifications",
                    steps: "In System Settings › Notifications › MailDesk, turn on Allow Notifications and choose Banners or Alerts.",
                    button: "Open System Settings"
                ) {
                    Notifier.openSystemSettings()
                }
            }
            ForEach(model.accounts.filter { setup.gmailOff.contains($0.id) }) { account in
                issue(
                    title: "Gmail notifications are off for \(account.displayName)",
                    steps: "New mail shows only as a count, without the sender and subject. In Gmail's Settings › See all settings › General, set Desktop notifications to New mail notifications on, then click Save Changes at the bottom.",
                    button: "Open Gmail Settings"
                ) {
                    close()
                    setup.openGmailSetting(account.id)
                }
            }
            Divider()
            HStack {
                if setup.checking {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Again") {
                    Task {
                        await setup.refreshSystem()
                        await setup.checkGmail()
                    }
                }
                .disabled(setup.checking)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    private func issue(title: String, steps: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.semibold)
                Text(steps)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(button, action: action)
            }
        }
    }
}
