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
    }

    private var accounts: AccountsInteractor { coordinator.accounts }

    /// Without accounts the window shows the welcome screen, the sidebar folds away and the
    /// toolbar keeps only back and forward.
    public var hasAccounts: Bool { !accounts.list.isEmpty }

    public var selectedAccountID: UUID? { accounts.selectedID }

    /// The selected account's name; "MailDesk" without one, or while a new account's address is
    /// still on its way (its name would be "New Account").
    public var title: String {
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
            AccountMenuItem(id: account.id, index: index, title: account.displayName,
                            shortcut: index < 9 ? Character(String(index + 1)) : nil)
        }
    }

    /// The selected account's page, for the view that shows it.
    public var selectedPage: GmailPage? { accounts.selectedID.flatMap(coordinator.pages.page(for:)) }

    /// Whether page actions (quick settings, New Message, reload) have a page to act on.
    public var hasSelectedPage: Bool { selectedPage != nil }

    // MARK: Actions

    public func addAccount() { coordinator.addAccount() }
    public func compose() { coordinator.compose() }
    public func showQuickSettings() { selectedPage?.showQuickSettings() }
    public func reload() { selectedPage?.reload() }
    public func goBack() { selectedPage?.goBack() }
    public func goForward() { selectedPage?.goForward() }
    public func goToInbox() { selectedPage?.load(GmailLinks.inbox) }
    public func selectNext() { accounts.selectAdjacent(1) }
    public func selectPrevious() { accounts.selectAdjacent(-1) }
    public func select(index: Int) { accounts.select(index: index) }

    public func signOutSelected() {
        if let id = accounts.selectedID { coordinator.confirmSignOut(id) }
    }

    public func removeSelected() {
        if let id = accounts.selectedID { coordinator.confirmRemove(id) }
    }
}

public struct AccountMenuItem: Identifiable, Equatable {
    public let id: UUID
    public let index: Int
    public let title: String
    /// ⌘ plus this digit; nil past the ninth.
    public let shortcut: Character?
}
