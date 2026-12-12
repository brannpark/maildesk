import Combine
import Foundation

/// Whether new mail can reach Notification Center the way it should, and what is missing.
///
/// Two things matter: macOS must allow MailDesk's notifications, and each account's Gmail must
/// have "Desktop notifications" on. New-mail notifications are Gmail's own (or, for an account
/// without a page, told from its feed), so with the Gmail setting off an account gets none:
/// only its unread count changes.
@MainActor
public final class NotificationSetupInteractor: ObservableObject {
    /// macOS doesn't show MailDesk's notifications.
    @Published public private(set) var systemOff = false
    /// Accounts whose Gmail has desktop notifications off.
    @Published public private(set) var gmailOff: Set<UUID> = []
    @Published public private(set) var checking = false

    public var needsAttention: Bool { systemOff || !gmailOff.isEmpty }

    /// Selecting an account not yet read this run reads it this long after, once its page loaded.
    public static let checkAfterSelection: TimeInterval = 10
    /// An account found off is taken as off at launch for this long, without loading its Gmail
    /// settings again (that costs a whole Gmail page). Leaving Gmail's settings, or the "!",
    /// reads it at once.
    public static let offKnownFor: TimeInterval = 24 * 60 * 60

    private let accounts: AccountsInteractor
    private let stores: WebsiteDataStores
    private let reader: GmailSettingReader
    private let notices: NoticeCenter
    private let confirmations: NotificationConfirmationStore
    private let preferences: Preferences
    private let dialogs: Dialogs
    private let clock: Clock
    private let log: EventLog
    /// Brings the account up at Gmail's setting (selects it and opens its page there).
    private let showGmailSetting: (UUID) -> Void

    /// Accounts waiting for a check; one hidden Gmail page at a time.
    private var queue: [UUID] = []
    private var worker: Task<Void, Never>?
    /// Accounts whose setting was read (or found signed out) since launch.
    private var settled: Set<UUID> = []

    public init(
        accounts: AccountsInteractor, stores: WebsiteDataStores, reader: GmailSettingReader,
        notices: NoticeCenter, confirmations: NotificationConfirmationStore, preferences: Preferences,
        dialogs: Dialogs, clock: Clock, log: EventLog, showGmailSetting: @escaping (UUID) -> Void
    ) {
        self.accounts = accounts
        self.stores = stores
        self.reader = reader
        self.notices = notices
        self.confirmations = confirmations
        self.preferences = preferences
        self.dialogs = dialogs
        self.clock = clock
        self.log = log
        self.showGmailSetting = showGmailSetting
    }

    public func refreshSystem() async {
        let off = await notices.systemBlocksNotifications()
        if systemOff != off { systemOff = off }
    }

    /// At launch: macOS blocks MailDesk's notifications, so new mail would arrive silently;
    /// offer System Settings, unless the user asked not to be reminded.
    public func remindIfSystemOff() async {
        await notices.requestAuthorization()
        await refreshSystem()
        guard systemOff, !preferences.skipNotificationReminder else { return }
        let answer = dialogs.remindSystemNotificationsOff()
        if answer.dontAskAgain { preferences.skipNotificationReminder = true }
        if answer.openSettings { notices.openSystemNotificationSettings() }
    }

    /// Reads Gmail's setting for the given accounts (default: all not yet confirmed), one at a
    /// time. Returns once the queue, including accounts queued by other callers, is worked through.
    public func checkGmail(_ ids: [UUID]? = nil) async {
        let confirmed = confirmations.confirmed
        let ids = ids ?? accounts.accounts.map(\.id).filter { !confirmed.contains($0) && !knownOff($0) }
        for id in ids where !queue.contains(id) { queue.append(id) }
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

    /// Found off recently (a date ahead of the clock doesn't count): off without reading it.
    private func knownOff(_ id: UUID) -> Bool {
        guard let date = confirmations.foundOff[id] else { return false }
        let age = clock.now.timeIntervalSince(date)
        guard age >= 0, age < Self.offKnownFor else { return false }
        gmailOff.insert(id)
        settled.insert(id)
        return true
    }

    private func check(_ id: UUID) async {
        let position = accounts.list.position(of: id)
        guard accounts.account(id) != nil else { return }
        guard SignInCookies.isSignedIn(await stores.cookies(for: id)) else {
            log.note("Account \(position): not checked, signed out")
            gmailOff.remove(id)
            settled.insert(id)
            return
        }
        log.note("Account \(position): reading Gmail's notification setting")
        guard let setting = await reader.notificationSetting(for: id), accounts.account(id) != nil else { return }
        settled.insert(id)
        switch setting {
        case .on:
            gmailOff.remove(id)
            confirmations.confirmed.insert(id)
            confirmations.foundOff[id] = nil
        case .off:
            gmailOff.insert(id)
            confirmations.confirmed.remove(id)
            confirmations.foundOff[id] = clock.now
        case .signedOut:
            gmailOff.remove(id)
            confirmations.foundOff[id] = nil
        }
    }

    /// The user switched to the account: read its setting if that hasn't worked yet since
    /// launch (it may have timed out, or the account was added). Later, so its page loads first.
    public func accountSelected(_ id: UUID) {
        guard !confirmations.confirmed.contains(id), !settled.contains(id), !queue.contains(id) else { return }
        Task { [weak self, clock] in
            guard (try? await clock.sleep(for: Self.checkAfterSelection)) != nil,
                let self, !self.settled.contains(id)
            else { return }
            await self.checkGmail([id])
        }
    }

    /// The account was removed or signed out: whatever was known about it no longer holds.
    public func forget(_ id: UUID) {
        gmailOff.remove(id)
        confirmations.confirmed.remove(id)
        confirmations.foundOff[id] = nil
        settled.remove(id)
        queue.removeAll { $0 == id }
    }

    /// At launch: says once which accounts have Gmail's notifications off, unless macOS blocks
    /// MailDesk's notifications anyway (that has its own reminder).
    public func remindAboutGmail() {
        let off = accounts.accounts.filter { gmailOff.contains($0.id) }
        guard let first = off.first, !systemOff, !preferences.skipGmailNotificationReminder else { return }
        let answer = dialogs.remindGmailNotificationsOff(accountNames: off.map(\.displayName))
        if answer.dontAskAgain { preferences.skipGmailNotificationReminder = true }
        if answer.openSettings { openGmailSetting(first.id) }
    }

    /// System Settings at MailDesk's notifications.
    public func openSystemSettings() {
        notices.openSystemNotificationSettings()
    }

    /// Brings up the account in the main window, at the setting in Gmail's settings.
    public func openGmailSetting(_ id: UUID) {
        guard accounts.account(id) != nil else { return }
        showGmailSetting(id)
    }

    /// Gmail's settings were left (usually after Save Changes): read the setting again.
    public func settingsLeft(_ id: UUID) {
        guard gmailOff.contains(id) else { return }
        Task { await checkGmail([id]) }
    }
}
