import Combine
import Foundation

/// New versions of MailDesk. Checking asks GitHub for the latest release's version number, so
/// it happens only once the user agreed: asked once, a minute after there is an account and
/// the tutorial is over (Settings changes it later). Then once a day while MailDesk runs, and
/// from the menu at any time. A newer version opens its download page in the browser: the
/// sandboxed app can't replace itself, and the user installs it as the first time.
@MainActor
public final class UpdatesInteractor {
    public static let downloadPage = URL(string: "https://github.com/brannpark/maildesk/releases/latest")!
    /// After there is an account and the tutorial is over, before asking or checking.
    public static let firstDelay: TimeInterval = 60
    public static let interval: TimeInterval = 24 * 60 * 60

    private let source: UpdateSource
    private let preferences: Preferences
    private let dialogs: Dialogs
    private let links: LinkOpener
    private let accounts: AccountsInteractor
    private let tutorial: TutorialInteractor
    private let clock: Clock
    private let log: EventLog
    private let current: AppVersion?
    /// The background check, so tests can wait for or cancel it.
    public private(set) var task: Task<Void, Never>?

    public init(
        source: UpdateSource, preferences: Preferences, dialogs: Dialogs, links: LinkOpener,
        accounts: AccountsInteractor, tutorial: TutorialInteractor, clock: Clock, log: EventLog,
        currentVersion: String
    ) {
        self.source = source
        self.preferences = preferences
        self.dialogs = dialogs
        self.links = links
        self.accounts = accounts
        self.tutorial = tutorial
        self.clock = clock
        self.log = log
        current = AppVersion(currentVersion)
    }

    public func start() {
        guard task == nil else { return }
        task = Task { [weak self, accounts, tutorial, clock] in
            // Not before the first account: until then MailDesk has nothing to show.
            for await list in accounts.$list.values where !list.accounts.isEmpty { break }
            guard (try? await clock.sleep(for: Self.firstDelay)) != nil else { return }
            await tutorial.untilOver()
            guard !Task.isCancelled, let self else { return }
            self.askOnce()
            repeat {
                if self.preferences.checkForUpdates { await self.check(byUser: false) }
            } while (try? await clock.sleep(for: Self.interval)) != nil
        }
    }

    private func askOnce() {
        guard !preferences.askedAboutUpdates else { return }
        preferences.askedAboutUpdates = true
        preferences.checkForUpdates = dialogs.askToCheckForUpdates()
    }

    /// From the menu: also says when there is nothing new, or GitHub didn't answer.
    public func checkNow() async {
        await check(byUser: true)
    }

    private func check(byUser: Bool) async {
        guard let current else { return }
        guard let latest = await source.latestVersion() else {
            log.note("Update check: no answer")
            if byUser { dialogs.tellUpdateCheckFailed() }
            return
        }
        guard current < latest else {
            log.note("Update check: \(latest) is the latest (this is \(current))")
            if byUser { dialogs.tellUpToDate(version: current.description) }
            return
        }
        // A version the user chose to skip comes up again only when they ask.
        if !byUser, preferences.skippedUpdate == latest.description { return }
        log.note("Update check: \(latest) is out (this is \(current))")
        let answer = dialogs.announceUpdate(version: latest.description, current: current.description)
        if answer.skip { preferences.skippedUpdate = latest.description }
        if answer.download { links.openInBrowser(Self.downloadPage, preferChrome: false) }
    }
}
