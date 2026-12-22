import Foundation

// Ports: what the use cases need from the outside, implemented by the Data and Platform layers
// (and by fakes in tests). Main-actor isolated like the use cases that call them.

// MARK: Storage

@MainActor
public protocol AccountStore: AnyObject {
    func loadAccounts() -> [Account]
    func saveAccounts(_ accounts: [Account])
    var lastSelection: UUID? { get set }
}

/// Each account's last known Gmail theme, kept across launches.
@MainActor
public protocol ThemeStore: AnyObject {
    func loadThemes() -> [UUID: Appearance]
    func saveThemes(_ themes: [UUID: Appearance])
}

/// Accounts confirmed to have Gmail's desktop notifications on; not checked again. And when
/// the others were last found off, so they aren't read again at every launch.
@MainActor
public protocol NotificationConfirmationStore: AnyObject {
    var confirmed: Set<UUID> { get set }
    var foundOff: [UUID: Date] { get set }
}

/// The Settings window's choices.
@MainActor
public protocol Preferences: AnyObject {
    /// New messages and mailto: links open in their own window (default on).
    var composeInWindow: Bool { get set }
    /// Links from messages open in Google Chrome instead of the default browser (default off).
    var openLinksInChrome: Bool { get set }
    /// Gmail's folders and labels move into the sidebar (default on).
    var gmailMenuInSidebar: Bool { get set }
    /// The user asked not to be reminded that macOS blocks notifications (default off).
    var skipNotificationReminder: Bool { get set }
    /// The user asked not to be told at launch that Gmail's notifications are off (default off).
    var skipGmailNotificationReminder: Bool { get set }
    /// The tutorial was shown (it starts by itself only once; default off).
    var tutorialSeen: Bool { get set }
    /// MailDesk asks GitHub once a day for a new version (default off: the user is asked once).
    var checkForUpdates: Bool { get set }
    /// The user was asked whether to check for updates (default off).
    var askedAboutUpdates: Bool { get set }
    /// A version the user chose not to be told about again (nil: none).
    var skippedUpdate: String? { get set }
}

/// The latest released version of MailDesk.
@MainActor
public protocol UpdateSource: AnyObject {
    /// nil when it couldn't be found out (offline, an unexpected answer).
    func latestVersion() async -> AppVersion?
}

/// What Gmail's page elements looked like when the page script last found them, kept across
/// launches so a changed page can still be matched against them.
@MainActor
public protocol PageElementMemory: AnyObject {
    func fingerprints() -> [PageElement: ElementFingerprint]
    func remember(_ fingerprint: ElementFingerprint, for element: PageElement)
}

/// The shortcuts the user changed: action (`ShortcutAction.rawValue`) to key
/// (`KeyCombo.description`, empty for none). Only what differs from MailDesk's own is kept.
@MainActor
public protocol ShortcutStore: AnyObject {
    func shortcutOverrides() -> [String: String]
    func saveShortcutOverrides(_ overrides: [String: String])
}

/// The keys the user changed for plugins' screens: shortcut (`ScreenShortcut.id`) to its keys
/// (`KeyCombo.description` each, empty for none). Only what differs from the screen's own is
/// kept, also for screens not in this build (another edition's), which stay as they were.
@MainActor
public protocol ScreenShortcutStore: AnyObject {
    func screenShortcutOverrides() -> [String: [String]]
    func saveScreenShortcutOverrides(_ overrides: [String: [String]])
}

/// Problems the user already reported or dismissed (`ActionFailure.signature`), with the app
/// version they were seen in: the same problem isn't offered again until a new version.
@MainActor
public protocol ProblemReportStore: AnyObject {
    func handledProblems() -> (version: String, signatures: Set<String>)
    func saveHandledProblems(version: String, signatures: Set<String>)
}

// MARK: Time

@MainActor
public protocol Clock: AnyObject {
    var now: Date { get }
    /// Waits; throws `CancellationError` when the task is cancelled.
    func sleep(for seconds: TimeInterval) async throws
}

// MARK: Web pages and their stores

/// An account's Gmail page in the main window.
@MainActor
public protocol GmailPage: AnyObject {
    var accountID: UUID { get }
    func load(_ url: URL)
    func reload()
    func goBack()
    func goForward()
    /// Stops the page and releases it; it can't be used afterwards.
    func tearDown()
    /// Shows a Gmail location, e.g. "#sent", "#settings/general" or a conversation.
    func openMailbox(_ hash: String)
    /// Shows a folder or label of the sidebar, e.g. "#imp" or "#label/Work", as Gmail's own menu
    /// would, then puts the keyboard on its mail list's first conversation.
    func openFolder(_ hash: String)
    func showQuickSettings()
    /// Picks the layout in Gmail's quick settings. - Returns: nil when it worked, else why not.
    func setReadingPane(_ pane: ReadingPane) async -> String?
    /// Goes to Gmail's settings at "Desktop notifications".
    func showNotificationSetting()
    /// Shows the mail list's next page of older mail, or of newer mail, by Gmail's own pager.
    func turnPage(older: Bool)
    /// Puts the keyboard in Gmail's search field.
    func focusSearch()
    /// Puts the keyboard in the page, on the mail list's conversation selected before, else its
    /// first on screen (if there is a list).
    func focusMailList()
    /// Marks what is selected or open as read if any of it is unread, else as unread (Mail's ⇧⌘U).
    func toggleRead()
    /// Hands a click on a macOS notification back to the Gmail notification it showed.
    func clickNotification(_ note: String)
    func setGmailMenuInSidebar(_ enabled: Bool)
}

@MainActor
public protocol GmailPageFactory: AnyObject {
    func makePage(for accountID: UUID) -> GmailPage
}

/// The website data stores, one per account (named by its id).
@MainActor
public protocol WebsiteDataStores: AnyObject {
    /// The store's cookies, also before any page has used it since launch.
    func cookies(for id: UUID) async -> [SignInCookies.Cookie]
    /// Deletes cookies and website data; the store stays.
    func clear(_ id: UUID) async
    /// Deletes the store. Throws while a web view still uses it.
    func remove(_ id: UUID) async throws
    /// Stores opened by this process (WebKit keeps them in use).
    var openStoreIDs: Set<UUID> { get }
    /// Lets go of an opened store, so it can be deleted.
    func close(_ id: UUID)
    /// The names of the stores' folders on disk.
    func folderNames() -> [String]
    /// Deletes a store's folder directly: only safe while this process has opened no store
    /// (WebKit crashes deleting stores by id before it has opened one).
    func deleteFolder(_ id: UUID)
}

// MARK: Gmail data

/// Gmail's unread feed, read with the given cookies.
@MainActor
public protocol UnreadFeedSource: AnyObject {
    /// nil when it couldn't be read (signed out, offline, not a feed). `position` names the
    /// account in logs.
    func summary(cookies: [SignInCookies.Cookie], position: Int) async -> FeedSummary?
}

/// An account's Gmail "Desktop notifications" setting.
public enum GmailNotificationSetting: Equatable, Sendable {
    /// New mail or important mail notifications.
    case on
    case off
    /// Gmail sent the page to Google's sign-in.
    case signedOut
}

@MainActor
public protocol GmailSettingReader: AnyObject {
    /// nil when it couldn't be read.
    func notificationSetting(for id: UUID) async -> GmailNotificationSetting?
}

// MARK: The system

@MainActor
public protocol NoticeCenter: AnyObject {
    /// Asks on first launch; afterwards macOS only reports the user's choice.
    func requestAuthorization() async
    func post(_ notice: MailNotice)
    /// macOS shows MailDesk's notifications neither on screen nor in Notification Center.
    func systemBlocksNotifications() async -> Bool
    func openSystemNotificationSettings()
}

@MainActor
public protocol DockBadge: AnyObject {
    func setBadge(_ label: String?)
}

@MainActor
public protocol LinkOpener: AnyObject {
    /// In the browser, or in Google Chrome when asked and installed.
    func openInBrowser(_ url: URL, preferChrome: Bool)
    /// tel:, facetime: and the like, in the app that handles them.
    func openInOtherApp(_ url: URL)
}

/// Windows and questions the use cases ask for; AppKit in the app.
@MainActor
public protocol AppWindows: AnyObject {
    func openSignIn()
    func openCompose(_ url: URL, accountID: UUID)
    func bringMainWindowToFront()
    /// Lets the window's next appearance change fade in instead of snapping.
    func prepareAppearanceFade()
}

@MainActor
public protocol Dialogs: AnyObject {
    func confirmSignOut(accountName: String) -> Bool
    func confirmRemove(accountName: String) -> Bool
    func explainOneAccountPerEntry()
    /// - Returns: whether to open Gmail's settings, and whether not to ask again.
    func remindGmailNotificationsOff(accountNames: [String]) -> (openSettings: Bool, dontAskAgain: Bool)
    /// - Returns: whether to open System Settings, and whether not to ask again.
    func remindSystemNotificationsOff() -> (openSettings: Bool, dontAskAgain: Bool)
    /// - Returns: whether MailDesk may check for updates.
    func askToCheckForUpdates() -> Bool
    /// - Returns: whether to open the download page, and whether not to tell about this version again.
    func announceUpdate(version: String, current: String) -> (download: Bool, skip: Bool)
    func tellUpToDate(version: String)
    func tellUpdateCheckFailed()
}

/// Where the use cases write what happened; the account is named by its sidebar position.
@MainActor
public protocol EventLog: AnyObject {
    func note(_ message: String)
}

// MARK: Scheduled notifications

/// A notification macOS shows at `date`, also while MailDesk isn't running (an extension's
/// reminders).
public struct ScheduledNotice: Equatable, Sendable, Identifiable {
    /// Unique within its group, and the same for as long as it is the same notice.
    public let id: String
    public let title: String
    public let subtitle: String
    public let body: String
    public let date: Date

    public init(id: String, title: String, subtitle: String, body: String, date: Date) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.date = date
    }
}

/// macOS's scheduled notifications, in groups (one per extension).
@MainActor
public protocol ScheduledNotices: AnyObject {
    /// The group's pending notices become exactly these: others of the group are withdrawn.
    func replace(_ notices: [ScheduledNotice], group: String)
}
