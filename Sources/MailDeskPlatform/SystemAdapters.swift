import AppKit
import MailDeskData
import MailDeskDomain
import MailDeskPresentation
import Network
import OSLog
import UserNotifications

/// The real clock.
@MainActor
public final class SystemClock: MailDeskDomain.Clock {
    public init() {}
    public var now: Date { Date() }

    public func sleep(for seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(max(seconds, 0)))
    }
}

/// Tells when macOS runs short of memory, so pages out of sight can be closed before the
/// system starts swapping or compressing Gmail's.
@MainActor
public final class MemoryPressureWatch {
    public var onPressure: (() -> Void)?
    private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    public init() {
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.onPressure?() }
        }
        source.activate()
    }

    deinit { source.cancel() }
}

/// The Mac's network connection: `onReturn` when it is back after being gone, for pages that
/// couldn't reach Gmail meanwhile.
@MainActor
public final class NetworkWatch {
    public var onReturn: (() -> Void)?
    private let monitor = NWPathMonitor()
    private var wasOnline = true

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.wasOnline = online }
                if online, !self.wasOnline { self.onReturn?() }
            }
        }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }
}

/// The unified log. Accounts appear only as their sidebar position; read with
/// `log show --predicate 'subsystem == "io.github.brannpark.MailDesk"'`.
@MainActor
public final class OSEventLog: EventLog {
    public static let subsystem = "io.github.brannpark.MailDesk"
    private let logger: Logger

    public init(category: String) {
        logger = Logger(subsystem: Self.subsystem, category: category)
    }

    public func note(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }
}

/// The feed request: an ephemeral session that keeps no cookies or cache of its own and refuses
/// redirects, so the cookies attached by hand can't travel further.
public final class URLSessionHTTP: HTTPFetching {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 20
        session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }

    public func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

/// macOS notifications for new mail. Clicking one brings up its account.
@MainActor
public final class UserNotificationCenter: NSObject, NoticeCenter, ScheduledNotices, UNUserNotificationCenterDelegate {
    /// A notification was clicked; the account it belongs to, if it names one, the Gmail
    /// notification it showed, if any, and the conversation of one told from the feed.
    public var clicked: ((UUID?, String?, String?) -> Void)?
    /// A scheduled notice was clicked: its group and id.
    public var scheduledClicked: ((String, String) -> Void)?
    /// Scheduled notices' identifiers are `scheduled/<group>/<id>`; mail notifications' are plain UUIDs.
    static let scheduledPrefix = "scheduled/"
    /// What was last scheduled in each group, by identifier, so only changes go to macOS.
    private var scheduled: [String: [String: ScheduledNotice]] = [:]

    private var center: UNUserNotificationCenter { .current() }

    public override init() {
        super.init()
        center.delegate = self
    }

    public func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// The subtitle names the account the mail came to: Gmail's own notification says only who
    /// sent it and the subject.
    public func post(_ notice: MailNotice) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.subtitle
        content.body = notice.body
        content.sound = .default
        content.threadIdentifier = notice.accountID.uuidString  // grouped per account
        var info = ["account": notice.accountID.uuidString]
        if let note = notice.pageNote { info["note"] = note }
        if let conversation = notice.conversation { info["conversation"] = conversation }
        content.userInfo = info
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    public func replace(_ notices: [ScheduledNotice], group: String) {
        let prefix = "\(Self.scheduledPrefix)\(group)/"
        let wanted = Dictionary(notices.map { (prefix + $0.id, $0) }) { first, _ in first }
        let center = center
        Task { [before = scheduled[group] ?? [:]] in
            // Also those of an earlier run that aren't wanted any more.
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            let stale = pending.filter { wanted[$0] == nil }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            let pendingSet = Set(pending)
            for (id, notice) in wanted where before[id] != notice || !pendingSet.contains(id) {
                try? await center.add(Self.request(id, notice, group: group))
            }
        }
        scheduled[group] = wanted
    }

    private static func request(_ id: String, _ notice: ScheduledNotice, group: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.subtitle
        content.body = notice.body
        content.sound = .default
        content.threadIdentifier = group
        content.userInfo = ["scheduledGroup": group, "scheduledID": notice.id]
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: notice.date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    /// Off when denied, or allowed but shown neither on screen nor in Notification Center.
    public func systemBlocksNotifications() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .denied:
            return true
        case .authorized, .provisional, .ephemeral:
            return settings.alertSetting != .enabled && settings.notificationCenterSetting != .enabled
        case .notDetermined:
            return false
        @unknown default:
            return false
        }
    }

    /// System Settings → Notifications → MailDesk.
    public func openSystemNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? OSEventLog.subsystem
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Shown even while MailDesk is in front: the mail may be for an account not on screen.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        if let group = info["scheduledGroup"] as? String, let id = info["scheduledID"] as? String {
            await MainActor.run { scheduledClicked?(group, id) }
            return
        }
        let account = (info["account"] as? String).flatMap(UUID.init(uuidString:))
        let note = info["note"] as? String
        let conversation = info["conversation"] as? String
        await MainActor.run { clicked?(account, note, conversation) }
    }
}

@MainActor
public final class AppDockBadge: DockBadge {
    public init() {}

    public func setBadge(_ label: String?) {
        NSApp.dockTile.badgeLabel = label
    }
}

@MainActor
public final class WorkspaceLinkOpener: LinkOpener {
    public init() {}

    public func openInBrowser(_ url: URL, preferChrome: Bool) {
        let chrome =
            preferChrome ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") : nil
        if let chrome {
            NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    public func openInOtherApp(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

@MainActor
public final class WorkspaceDefaultEmailApp: DefaultEmailApp {
    public init() {}

    public func makeDefault() async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto")
    }
}

/// Questions and explanations as alerts.
@MainActor
public final class AlertDialogs: Dialogs {
    public init() {}

    public func confirmSignOut(accountName: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Sign out of \(accountName)?")
        alert.informativeText = String(
            localized: "Other accounts stay signed in. This one stays in the sidebar, so you can sign in to it again.")
        alert.addButton(withTitle: String(localized: "Sign Out"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    public func confirmRemove(accountName: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove \(accountName)?")
        alert.informativeText = String(
            localized:
                "MailDesk deletes this account's cookies and stored data. The Google account itself is not changed.")
        alert.addButton(withTitle: String(localized: "Remove"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons[0].hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
    }

    public func explainOneAccountPerEntry() {
        let alert = NSAlert()
        alert.messageText = String(localized: "One Google account per sidebar entry")
        alert.informativeText = String(
            localized:
                "Each entry keeps its own sign-in, so signing out of one leaves the others alone. To use another Google account, choose Add Account at the bottom of the sidebar."
        )
        alert.runModal()
    }

    public func remindGmailNotificationsOff(accountNames: [String]) -> (openSettings: Bool, dontAskAgain: Bool) {
        let alert = NSAlert()
        alert.messageText =
            accountNames.count == 1
            ? String(localized: "Gmail notifications are off for \(accountNames[0])")
            : String(localized: "Gmail notifications are off for \(accountNames.count) accounts")
        var text = String(
            localized:
                "New mail then shows only as a count, without a notification. Turn on Desktop notifications in Gmail's settings, under General."
        )
        if accountNames.count > 1 { text += "\n\n" + accountNames.joined(separator: "\n") }
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Open Gmail Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Don't remind me at launch")
        let choice = alert.runModal()
        return (choice == .alertFirstButtonReturn, alert.suppressionButton?.state == .on)
    }

    public func remindSystemNotificationsOff() -> (openSettings: Bool, dontAskAgain: Bool) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Notifications are turned off")
        alert.informativeText = String(
            localized:
                "MailDesk can't tell you about new mail. Turn on Allow Notifications for MailDesk in System Settings.")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Don't remind me")
        let choice = alert.runModal()
        return (choice == .alertFirstButtonReturn, alert.suppressionButton?.state == .on)
    }

    public func askToCheckForUpdates() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Check for updates automatically?")
        alert.informativeText = String(
            localized:
                "MailDesk can ask GitHub once a day whether a new version is out. Only that question is sent: nothing about you, your accounts or your mail. You can change this in Settings."
        )
        alert.addButton(withTitle: String(localized: "Check Automatically"))
        alert.addButton(withTitle: String(localized: "Don't Check"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    public func announceUpdate(version: String, current: String) -> (download: Bool, skip: Bool) {
        let alert = NSAlert()
        alert.messageText = String(localized: "MailDesk \(version) is available")
        alert.informativeText = String(
            localized:
                "You have \(current). The download page opens in your browser; install it as you did MailDesk the first time."
        )
        alert.addButton(withTitle: String(localized: "Download…"))
        alert.addButton(withTitle: String(localized: "Later"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Skip this version")
        let choice = alert.runModal()
        return (choice == .alertFirstButtonReturn, alert.suppressionButton?.state == .on)
    }

    public func tellUpToDate(version: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "MailDesk is up to date")
        alert.informativeText = String(localized: "Version \(version) is the latest.")
        alert.runModal()
    }

    public func tellUpdateCheckFailed() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Couldn't check for updates")
        alert.informativeText = String(localized: "GitHub didn't answer. Try again later.")
        alert.runModal()
    }
}
