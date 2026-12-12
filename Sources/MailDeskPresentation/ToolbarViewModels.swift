import Combine
import Foundation
import MailDeskDomain

/// Picks Gmail's reading pane layout in Gmail's quick settings, in view of the user. The
/// selection follows Gmail: what the panel last showed, none before it has been open.
@MainActor
public final class ReadingPaneViewModel: ObservableObject {
    /// The layout being applied; the control is disabled meanwhile.
    @Published public private(set) var pending: ReadingPane?

    private let coordinator: AppCoordinator
    private var subscriptions: Set<AnyCancellable> = []

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        coordinator.accounts.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.pages.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    private var page: GmailPage? { coordinator.accounts.selectedID.flatMap(coordinator.pages.page(for:)) }

    public var current: ReadingPane? {
        pending ?? coordinator.accounts.selectedID.flatMap { coordinator.pages.menus[$0]?.readingPane }
    }

    public var isEnabled: Bool { pending == nil && page != nil }

    /// Presses the layout in Gmail's quick settings. Without the panel's options there is
    /// nothing to press for the user: the panel is shown instead.
    public func apply(_ pane: ReadingPane) async {
        guard pane != current, pending == nil, let page else { return }
        pending = pane
        if await page.setReadingPane(pane) != nil { page.showQuickSettings() }
        pending = nil
    }
}

/// The selected account's mail list pages, for the toolbar and the View menu: where the list
/// is ("51–100 of 1,234", as Gmail says it) and the next page of older or newer mail. Changes
/// only when the shown pager does, not with every menu update.
@MainActor
public final class PagerViewModel: ObservableObject {
    /// nil while no paged list is shown.
    @Published public private(set) var pager: GmailPager?

    private let coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        coordinator.accounts.$selectedID.combineLatest(coordinator.pages.$menus)
            .map { id, menus in id.flatMap { menus[$0]?.pager } }
            .removeDuplicates()
            .assign(to: &$pager)
    }

    private var page: GmailPage? { coordinator.accounts.selectedID.flatMap(coordinator.pages.page(for:)) }

    public var range: String { pager?.range ?? "" }
    public var canShowOlder: Bool { pager?.hasOlder == true && page != nil }
    public var canShowNewer: Bool { pager?.hasNewer == true && page != nil }

    public func showOlder() { turn(older: true) }
    public func showNewer() { turn(older: false) }

    private func turn(older: Bool) {
        guard older ? canShowOlder : canShowNewer else { return }
        page?.turnPage(older: older)
        coordinator.tutorial.handle(.turnedPage)
    }
}

/// The toolbar's "!" while new mail notifications aren't fully set up, and its explanation.
@MainActor
public final class NotificationSetupViewModel: ObservableObject {
    public struct GmailOffAccount: Identifiable, Equatable {
        public let id: UUID
        public let name: String
    }

    private let coordinator: AppCoordinator
    private var subscriptions: Set<AnyCancellable> = []

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        coordinator.setup.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.accounts.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    private var setup: NotificationSetupInteractor { coordinator.setup }

    public var needsAttention: Bool { setup.needsAttention }
    public var systemOff: Bool { setup.systemOff }
    public var checking: Bool { setup.checking }

    /// In sidebar order.
    public var gmailOffAccounts: [GmailOffAccount] {
        coordinator.accounts.accounts.filter { setup.gmailOff.contains($0.id) }
            .map { GmailOffAccount(id: $0.id, name: $0.displayName) }
    }

    public func checkAgain() async {
        await setup.refreshSystem()
        await setup.checkGmail()
    }

    public func openGmailSetting(_ id: UUID) {
        setup.openGmailSetting(id)
    }

    public func openSystemSettings() {
        setup.openSystemSettings()
    }
}

/// Makes MailDesk the app that opens email links.
@MainActor
public protocol DefaultEmailApp: AnyObject {
    func makeDefault() async throws
}

/// The Settings window.
@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public private(set) var defaultAppResult: String?

    private let preferences: Preferences
    private let coordinator: AppCoordinator
    private let defaultApp: DefaultEmailApp
    private let updates: UpdatesInteractor

    public init(
        preferences: Preferences, coordinator: AppCoordinator, defaultApp: DefaultEmailApp,
        updates: UpdatesInteractor
    ) {
        self.preferences = preferences
        self.coordinator = coordinator
        self.defaultApp = defaultApp
        self.updates = updates
    }

    /// Asks GitHub once a day (the next round, or the next launch, picks it up).
    public var checkForUpdates: Bool {
        get { preferences.checkForUpdates }
        set {
            objectWillChange.send()
            preferences.checkForUpdates = newValue
            preferences.askedAboutUpdates = true
        }
    }

    /// MailDesk › Check for Updates…
    public func checkForUpdatesNow() async {
        await updates.checkNow()
    }

    public var composeInWindow: Bool {
        get { preferences.composeInWindow }
        set {
            objectWillChange.send()
            preferences.composeInWindow = newValue
        }
    }

    public var openLinksInChrome: Bool {
        get { preferences.openLinksInChrome }
        set {
            objectWillChange.send()
            preferences.openLinksInChrome = newValue
        }
    }

    /// Applies to open pages at once.
    public var gmailMenuInSidebar: Bool {
        get { preferences.gmailMenuInSidebar }
        set {
            objectWillChange.send()
            coordinator.setGmailMenuInSidebar(newValue)
        }
    }

    public func makeDefaultEmailApp() async {
        do {
            try await defaultApp.makeDefault()
            defaultAppResult = String(localized: "Email links now open in MailDesk.")
        } catch {
            defaultAppResult = error.localizedDescription
        }
    }
}

/// The cover over a page while Gmail loads.
@MainActor
public final class LoadingCoverViewModel: ObservableObject {
    private let loading: PageLoading
    private var subscription: AnyCancellable?

    public init(loading: PageLoading) {
        self.loading = loading
        subscription = loading.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    public var isShown: Bool { loading.isLoading }
}
