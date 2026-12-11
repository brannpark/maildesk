import AppKit
import OSLog
import UserNotifications

/// macOS notifications for new mail. Clicking one brings up its account.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    /// New mail: whether Gmail's own notification came or MailDesk filled in. The account is
    /// logged as its sidebar position.
    nonisolated static let log = Logger(subsystem: "io.github.brannpark.MailDesk", category: "notifications")

    private var center: UNUserNotificationCenter { .current() }

    func start() {
        center.delegate = self
        Task {
            // Asks on first launch; afterwards it only reports the user's choice.
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            if Self.isOff(await center.notificationSettings()) { remindToAllow() }
            await AppModel.shared.notificationSetup.refreshSystem()
        }
    }

    /// Whether macOS keeps MailDesk's notifications from showing.
    func systemBlocks() async -> Bool {
        Self.isOff(await center.notificationSettings())
    }

    /// `subtitle` names the account the mail came to: Gmail's own notification says only who
    /// sent it and the subject.
    func post(title: String, subtitle: String, body: String, accountID: UUID) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        content.threadIdentifier = accountID.uuidString // grouped per account
        content.userInfo = ["account": accountID.uuidString]
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: Notifications turned off

    /// Off when denied, or allowed but shown neither on screen nor in Notification Center.
    private static func isOff(_ settings: UNNotificationSettings) -> Bool {
        switch settings.authorizationStatus {
        case .denied:
            true
        case .authorized, .provisional, .ephemeral:
            settings.alertSetting != .enabled && settings.notificationCenterSetting != .enabled
        case .notDetermined:
            false
        @unknown default:
            false
        }
    }

    /// New mail would arrive silently; offer this app's page in System Settings.
    private func remindToAllow() {
        guard !Prefs.flag(Prefs.skipNotificationReminder, default: false) else { return }
        let alert = NSAlert()
        alert.messageText = "Notifications are turned off"
        alert.informativeText = "MailDesk can't tell you about new mail. Turn on Allow Notifications for MailDesk in System Settings."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't remind me"
        let choice = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: Prefs.skipNotificationReminder)
        }
        if choice == .alertFirstButtonReturn { Self.openSystemSettings() }
    }

    /// System Settings → Notifications → MailDesk.
    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? "io.github.brannpark.MailDesk"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Shown even while MailDesk is in front: the mail may be for an account not on screen.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let account = (response.notification.request.content.userInfo["account"] as? String).flatMap(UUID.init(uuidString:))
        await MainActor.run {
            if let account, AppModel.shared.account(account) != nil {
                AppModel.shared.selectedID = account
            }
            NSApp.activate()
            MainWindow.current?.makeKeyAndOrderFront(nil)
        }
    }
}
