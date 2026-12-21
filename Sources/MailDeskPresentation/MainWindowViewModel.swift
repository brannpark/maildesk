import Combine
import Foundation
import MailDeskDomain

/// The main window: whether there are accounts (else the welcome screen), its title and theme,
/// and the toolbar's and menus' actions on the selected account's page.
@MainActor
public final class MainWindowViewModel: ObservableObject {
    private let coordinator: AppCoordinator
    private var subscriptions: Set<AnyCancellable> = []

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        // Only what the window shows: unread counts and Gmail's menu have their own view models,
        // so their frequent updates don't re-render the window and its menus.
        coordinator.accounts.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.theme.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.pages.pagesChanged.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.screens.$shownID.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.screens.$focusRequests.dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.screens.$homeRequests.dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.screens.$reloadRequests.dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        coordinator.pages.$unreachable.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    /// The selected account, if its page couldn't reach Gmail: the detail says why (or shows an
    /// extension's view for it) instead of a blank page.
    public var unreachableAccount: UUID? {
        guard let id = accounts.selectedID, coordinator.pages.unreachable.contains(id) else { return nil }
        return id
    }

    /// Try Again: the selected account's page loads again.
    public func retryPage() {
        if let id = accounts.selectedID { coordinator.retryPage(id) }
    }

    /// The extension's screen the detail shows instead of the selected account's Gmail.
    public var shownScreen: Screen? { coordinator.screens.shown }
    /// The account whose screen it is, for an account screen.
    public var shownScreenAccount: UUID? { coordinator.screens.shownAccount }
    private var showsScreen: Bool { shownScreen != nil }
    /// For the screen's view: it takes the keyboard when this goes up (`Screens.focus`).
    public var screenFocusRequests: Int { coordinator.screens.focusRequests }
    /// For the screen's view: ⌘L over it (`Screens.goHome`).
    public var screenHomeRequests: Int { coordinator.screens.homeRequests }
    /// For the screen's view: ⌘R over it (`Screens.reload`).
    public var screenReloadRequests: Int { coordinator.screens.reloadRequests }

    private var accounts: AccountsInteractor { coordinator.accounts }

    /// Without accounts the window shows the welcome screen, the sidebar folds away and the
    /// toolbar keeps only back and forward.
    public var hasAccounts: Bool { !accounts.list.isEmpty }

    public var selectedAccountID: UUID? { accounts.selectedID }

    /// The selected account's name; "MailDesk" without one, or while a new account's address is
    /// still on its way (its name would be "New Account").
    public var title: String {
        if let screen = shownScreen { return screen.title }
        guard let account = accounts.selectedAccount, !accounts.awaitingAddress.contains(account.id) else {
            return "MailDesk"
        }
        return account.displayName
    }

    /// nil follows the system.
    public var appearance: Appearance? { coordinator.theme.appearance }

    /// The accounts in the Account menu: ⌘1…⌘9 for the first nine, in sidebar order.
    public var accountMenu: [AccountMenuItem] {
        accounts.accounts.enumerated().map { index, account in
            AccountMenuItem(
                id: account.id, index: index, title: account.displayName,
                shortcut: index < 9 ? Character(String(index + 1)) : nil)
        }
    }

    /// The screens' keys with ⌘, in sidebar order: on along the number row after the accounts'
    /// ⌘1–9 (⌘0, then the two keys right of it), so every sidebar row is ⌘ and one key.
    public static let screenKeys: [Character] = ["0", "-", "="]

    /// The extensions' screens in the Account menu, above the accounts as in the sidebar: ⌘0
    /// for the first, as ⌘1–9 go on down the accounts.
    public var screenMenu: [ScreenMenuItem] {
        coordinator.screens.all.enumerated().map { index, screen in
            ScreenMenuItem(
                id: screen.id, title: screen.title,
                shortcut: index < Self.screenKeys.count ? Self.screenKeys[index] : nil)
        }
    }

    /// An extension's screen from the menu (⌘0; without accounts the welcome screen stays): the
    /// keyboard goes to its sidebar row, as ⌘1–9 of the account shown put it on its folders.
    public func showScreen(_ id: String) {
        guard hasAccounts else { return }
        coordinator.screens.show(id)
        sidebarFocusRequests += 1
    }

    /// Goes up each time the keyboard should move to the sidebar (⌘1–9 of the account shown, ⌘0),
    /// so the arrow keys walk its rows from the one shown (the Inbox by default).
    @Published public private(set) var sidebarFocusRequests = 0
    /// Goes up each time ⌘1–9 switched accounts: the keyboard goes to the mail list of the
    /// account switched to, once its page is in the window (the view does it).
    @Published public private(set) var mailListFocusRequests = 0

    /// The selected account's page, for the view that shows it.
    public var selectedPage: GmailPage? { accounts.selectedID.flatMap(coordinator.pages.page(for:)) }

    /// Whether page actions (quick settings, New Message, reload) have a page to act on.
    public var hasSelectedPage: Bool { selectedPage != nil }

    /// The mail is on screen: the menus' actions on it (⌘L, ⌘F, ⇧⌘U, reload, back, pages…) work
    /// only then, not over an extension's screen, where they acted on a page out of sight.
    public var showsMail: Bool { hasSelectedPage && !showsScreen }

    /// ⌘R reloads the page, or over an extension's screen asks it to read its data again.
    public var canReload: Bool { showsMail || showsScreen }

    /// ⌘L works on the mail and over an extension's screen, which takes it as its own start.
    public var canGoToList: Bool { showsMail || showsScreen }

    // MARK: Actions

    public func addAccount() { coordinator.addAccount() }
    public func compose() { coordinator.compose() }
    /// The toolbar's gear: Gmail's full settings ("See all settings"), not its quick settings
    /// panel (the reading pane control opens that one).
    public func showAllSettings() { selectedPage?.openMailbox(Self.allSettings) }
    static let allSettings = "#settings/general"
    public func reload() {
        if showsScreen { return coordinator.screens.reload() }
        mailPage?.reload()
    }
    public func goBack() { mailPage?.goBack() }
    public func goForward() { mailPage?.goForward() }
    public func goToInbox() { mailPage?.load(GmailLinks.inbox) }
    public func toggleRead() { mailPage?.toggleRead() }
    public func focusSearch() {
        guard let page = mailPage else { return }
        page.focusSearch()
        coordinator.tutorial.handle(.searched)
    }
    /// ⌘L: the keyboard goes to the mail list, on the conversation selected before or its first.
    public func focusMailList() {
        if showsScreen { return coordinator.screens.goHome() }
        guard let page = selectedPage else { return }
        page.focusMailList()
        coordinator.tutorial.handle(.movedToMailList)
    }
    /// The selected account's page while it is on screen (the menus' items are disabled
    /// otherwise; a key monitor may still call).
    private var mailPage: GmailPage? { showsScreen ? nil : selectedPage }

    public func selectNext() { accounts.selectAdjacent(1) }
    public func selectPrevious() { accounts.selectAdjacent(-1) }
    /// ⌘1–9. Another account: switched to, the keyboard on its mail. The account shown: the
    /// keyboard to the sidebar, on its folders.
    public func select(index: Int) {
        guard accounts.accounts.indices.contains(index) else { return }
        // From an extension's screen, the account's mail comes back, the keyboard on it.
        guard accounts.accounts[index].id == accounts.selectedID, !showsScreen else {
            coordinator.screens.hide()
            accounts.select(index: index)
            mailListFocusRequests += 1
            return
        }
        sidebarFocusRequests += 1
        coordinator.tutorial.handle(.selectedByNumber)
    }

    /// Help › MailDesk Tour or Keyboard Shortcuts Tutorial (there is something to show only
    /// with an account).
    public func showTutorial(_ tutorial: Tutorial) {
        guard hasAccounts else { return }
        coordinator.tutorial.start(tutorial)
    }

    public func signOutSelected() {
        if let id = accounts.selectedID { coordinator.confirmSignOut(id) }
    }

    public func removeSelected() {
        if let id = accounts.selectedID { coordinator.confirmRemove(id) }
    }
}

public struct ScreenMenuItem: Identifiable, Equatable {
    public let id: String
    public let title: String
    /// ⌘ plus this digit: the first screen's 0.
    public let shortcut: Character?
}

public struct AccountMenuItem: Identifiable, Equatable {
    public let id: UUID
    public let index: Int
    public let title: String
    /// ⌘ plus this digit; nil past the ninth.
    public let shortcut: Character?
}
