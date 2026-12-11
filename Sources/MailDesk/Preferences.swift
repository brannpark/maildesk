import Foundation

/// UserDefaults keys for the Settings window, shared with @AppStorage.
enum Prefs {
    /// New messages and mailto: links open in their own window (default on).
    static let composeInWindow = "composeInWindow"
    /// Links from messages open in Google Chrome instead of the default browser.
    static let openLinksInChrome = "openLinksInChrome"
    /// Gmail's folders and labels move into the sidebar (default on).
    static let gmailMenuInSidebar = "gmailMenuInSidebar"
    /// The user asked not to be reminded that notifications are off.
    static let skipNotificationReminder = "skipNotificationReminder"
    /// The user asked not to be told at launch that Gmail's desktop notifications are off.
    static let skipGmailNotificationReminder = "skipGmailNotificationReminder"

    static func flag(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}
