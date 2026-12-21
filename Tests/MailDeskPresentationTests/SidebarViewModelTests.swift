import Combine
import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPresentation

private let a = UUID()
private let b = UUID()
private let c = UUID()

/// The system folders' keys, in Gmail's order: the rows below the selected account.
private let systemKeys = SystemFolder.allCases.map(\.rawValue)

private func item(_ key: String, hash: String? = nil, name: String = "", count: Int = 0) -> GmailMenuSnapshot.Item {
    GmailMenuSnapshot.Item(hash: hash ?? key, key: key, name: name, count: count)!
}

@MainActor
struct SidebarViewModelTests {
    private func make(
        _ accounts: [Account] = [
            Account(id: a, customName: "Work", email: "me@work.com"),
            Account(id: b, email: "me@home.com"), Account(id: c),
        ],
        last: UUID? = nil
    ) -> (SidebarViewModel, World) {
        let world = World(accounts: accounts, lastSelection: last)
        return (SidebarViewModel(coordinator: world.coordinator), world)
    }

    private func accountRows(_ model: SidebarViewModel) -> [SidebarViewModel.AccountRow] {
        model.groups.map(\.account)
    }

    /// The folders shown: those of the unfolded account.
    private func mailboxRows(_ model: SidebarViewModel) -> [SidebarViewModel.MailboxRow] {
        model.groups.filter(\.isExpanded).flatMap(\.folders)
    }

    /// The selected account `a` with its page and Gmail's menu in the sidebar.
    private func withFolders(_ items: [GmailMenuSnapshot.Item] = [], current: String = "#inbox")
        -> (SidebarViewModel, World, FakePage)
    {
        let (model, world) = make()
        let page = world.showSelected()!
        world.menuActive(a, items: items, current: current)
        return (model, world, page)
    }

    // MARK: Account rows

    @Test func noAccountsNoRows() {
        let (model, _) = make([])
        #expect(model.groups.isEmpty)
        #expect(model.totalUnread == nil)
        #expect(model.selection == nil)
    }

    @Test func accountRowsDescribeEachAccount() {
        let (model, _) = make()
        let rows = accountRows(model)
        #expect(rows.map(\.id) == [a, b, c])
        #expect(rows.map(\.name) == ["Work", "me", Account.unnamed])
        #expect(rows.map(\.detail) == ["me@work.com", "me@home.com", "Not signed in"])
        #expect(rows.map(\.help) == ["me@work.com", "me@home.com", Account.unnamed])
        #expect(rows.map(\.initial) == ["W", "M", "N"])
        #expect(rows.map(\.colorIndex) == [a, b, c].map { AvatarStyle.colorIndex(for: $0) })
        #expect(rows.map(\.unread) == [nil, nil, nil])
        #expect(rows.map(\.isBold) == [false, false, false])
        #expect(rows.map(\.isAwaitingAddress) == [false, false, false])
        #expect(rows.map(\.menuUnavailableReason) == [nil, nil, nil])
        #expect(model.groups.map(\.isFoldable) == [false, false, false])
        #expect(model.groups.map(\.isExpanded) == [false, false, false])
        #expect(model.groups.allSatisfy { $0.folders.isEmpty })
        #expect(rows.map(\.canMoveUp) == [false, true, true])
        #expect(rows.map(\.canMoveDown) == [true, true, false])
    }

    @Test func aSingleAccountCannotMove() {
        let (model, _) = make([Account(id: a)])
        let row = accountRows(model)[0]
        #expect(!row.canMoveUp)
        #expect(!row.canMoveDown)
    }

    @Test func aNewAccountShowsAPlaceholderUntilItsAddress() async {
        let (model, world) = make([Account(id: a)])
        world.coordinator.signInCompleted(b)
        #expect(accountRows(model).map(\.isAwaitingAddress) == [false, true])
        world.accounts.recordAddress("new@example.com", for: b)
        #expect(accountRows(model).map(\.isAwaitingAddress) == [false, false])
        #expect(accountRows(model)[1].name == "new")
    }

    @Test func groupIdsAndItems() {
        let (model, world, _) = withFolders()
        world.pages.openPage(for: b)
        world.menuActive(b)
        let groups = model.groups
        #expect(groups.map(\.id) == [a, b, c])
        let inbox = groups[0].folders[0]
        #expect(inbox.id == "\(a)-#inbox")
        #expect(inbox.item == .mailbox(a, "#inbox"))
        // Two accounts' folders are told apart, as the List needs while one folds away.
        #expect(groups[1].folders[0].item == .mailbox(b, "#inbox"))
        let ids = groups.flatMap { $0.folders.map(\.id) }
        #expect(Set(ids).count == ids.count)
    }

    // MARK: Unread counts

    @Test func unreadCountsAreBadgedAndBold() async {
        let (model, world) = make()
        await world.feedUnread([a: 3, b: 0, c: 12_345])
        let rows = accountRows(model)
        #expect(rows.map(\.unread) == ["3", nil, "9999+"])
        #expect(rows.map(\.isBold) == [true, false, true])
        #expect(model.totalUnread == "\(12348.formatted()) unread")
    }

    @Test func negativeCountsShowNothing() async {
        let (model, world) = make()
        await world.feedUnread([a: -4, b: Int.min])
        #expect(accountRows(model).map(\.unread) == [nil, nil, nil])
        #expect(accountRows(model).map(\.isBold) == [false, false, false])
        #expect(model.totalUnread == nil)
    }

    @Test func hugeCountsDontOverflowTheTotal() async {
        let (model, world) = make()
        await world.feedUnread([a: .max, b: .max, c: 1])
        #expect(accountRows(model).map(\.unread) == ["9999+", "9999+", "1"])
        #expect(model.totalUnread == "\(Int.max.formatted()) unread")
    }

    // MARK: Folders

    @Test func selectedAccountUnfoldsIntoGmailsFolders() {
        let (model, _, _) = withFolders([
            item("#inbox", name: "Inbox", count: 4), item("#category/social", name: "Social", count: 20_000),
            item("#label/Work", count: 1), item("#label/Work/Old", hash: "#label/Work%2FOld"),
        ])
        let folders = mailboxRows(model)
        #expect(model.groups[0].isExpanded)
        #expect(model.groups[0].isFoldable)
        #expect(folders.map(\.key) == systemKeys + ["#category/social", "#label/Work", "#label/Work/Old"])
        #expect(folders.allSatisfy { $0.account == a })
        let byKey = Dictionary(uniqueKeysWithValues: folders.map { ($0.key, $0) })
        #expect(byKey["#inbox"]?.unread == "4")
        #expect(byKey["#inbox"]?.icon == "tray")
        #expect(byKey["#starred"]?.name == "Starred")
        #expect(byKey["#starred"]?.unread == nil)
        #expect(byKey["#category/social"]?.unread == "9999+")
        #expect(byKey["#label/Work"]?.depth == 0)
        #expect(byKey["#label/Work/Old"]?.depth == 1)
        #expect(byKey["#label/Work/Old"]?.name == "Old")
        #expect(byKey["#label/Work/Old"]?.id == "\(a)-#label/Work/Old")
    }

    @Test func aScreenShownFoldsEveryAccountAndTheMailUnfoldsItAgain() {
        let (model, world, _) = withFolders([item("#inbox", name: "Inbox")])
        world.coordinator.screens.add(Screen(id: "plan", title: "Plan", systemImage: "star"))
        world.coordinator.screens.show("plan")
        #expect(model.groups.map(\.isFoldable).allSatisfy { !$0 })
        #expect(model.groups.map(\.isExpanded).allSatisfy { !$0 })
        world.coordinator.screens.hide()
        #expect(model.groups[0].isExpanded)
    }

    @Test func accountScreensFollowTheFoldersOfTheAccountsThatListThem() throws {
        let (model, world, page) = withFolders([item("#inbox", name: "Inbox")])
        let screens = world.coordinator.screens
        screens.addAccountScreen(Screen(id: "kept", title: "Kept", systemImage: "tray"))
        screens.list("kept", for: [a, b])
        let rows = model.groups[0].folders
        let row = try #require(rows.last)
        #expect(rows.count == systemKeys.count + 1)
        #expect(row.item == .accountScreen(a, "kept") && row.id == "\(a)-screen-kept")
        #expect(row.name == "Kept" && row.icon == "tray" && row.unread == nil && row.depth == 0)
        // Without Gmail's menu (no page for b) the account still unfolds into it.
        model.select(.accountScreen(b, "kept"), byUser: true)
        #expect(world.accounts.selectedID == b)
        #expect(model.selection == .accountScreen(b, "kept"))
        #expect(model.groups[1].folders.map(\.item) == [.accountScreen(b, "kept")])
        #expect(model.groups[1].isExpanded && !model.groups[0].isFoldable)
        #expect(screens.focusRequests == 1)
        // Its account clicked: its mail again; a folder clicked: that folder.
        model.select(.account(b), byUser: true)
        #expect(screens.shownID == nil && world.accounts.selectedID == b)
        model.select(.account(a), byUser: true)
        model.select(.accountScreen(a, "kept"), byUser: true)
        model.select(.mailbox(a, "#inbox"), byUser: true)
        #expect(screens.shownID == nil)
        #expect(page.calls.contains(.openFolder("#inbox")))
    }

    @Test(arguments: [GmailMenuSnapshot.Status.pending, .disabled, .unavailable("no menu")])
    func foldersOnlyWhileGmailsMenuIsInTheSidebar(status: GmailMenuSnapshot.Status) {
        let (model, world) = make()
        world.showSelected()
        world.coordinator.menuChanged(for: a) {
            $0.apply(items: [item("#inbox")], current: "#inbox", language: "en")
            $0.apply(status: status)
        }
        #expect(model.groups[0].folders.isEmpty)
        #expect(!model.groups[0].isFoldable)
        #expect(model.selection == .account(a))
    }

    @Test func noFoldersWithoutAPage() {
        let (model, world) = make()
        // A menu reported for an account without a page is dropped.
        world.menuActive(a)
        #expect(model.groups[0].folders.isEmpty)
    }

    /// Other accounts list their folders (so they can fold away) but never unfold.
    @Test func otherAccountsNeverUnfold() {
        let (model, world, _) = withFolders()
        world.pages.openPage(for: b)
        world.menuActive(b)
        #expect(Set(mailboxRows(model).map(\.account)) == [a])
        #expect(model.groups.map(\.isFoldable) == [true, false, false])
        #expect(model.groups[1].folders.count == systemKeys.count)
        // b selected: its folders unfold, a's stay listed, folded.
        world.accounts.select(b)
        #expect(Set(mailboxRows(model).map(\.account)) == [b])
        #expect(model.groups.map(\.isFoldable) == [false, true, false])
        #expect(model.groups.map(\.isExpanded) == [false, true, false])
        #expect(model.groups[0].folders.count == systemKeys.count)
    }

    @Test func unavailableReasonOnlyForTheSelectedAccount() {
        let (model, world) = make()
        world.showSelected()
        world.pages.openPage(for: b)
        world.coordinator.menuChanged(for: a) { $0.apply(status: .unavailable("layout changed")) }
        world.coordinator.menuChanged(for: b) { $0.apply(status: .unavailable("other")) }
        #expect(accountRows(model).map(\.menuUnavailableReason) == ["layout changed", nil, nil])
        world.accounts.select(b)
        #expect(accountRows(model).map(\.menuUnavailableReason) == [nil, "other", nil])
    }

    @Test func foldersCollapseAndExpand() {
        let (model, _, _) = withFolders()
        model.showFolders(false, of: a)
        model.showFolders(false, of: a)
        #expect(model.collapsed == [a])
        #expect(mailboxRows(model).isEmpty)
        // Folded by the user, it keeps its triangle.
        #expect(model.groups[0].isFoldable)
        #expect(!model.groups[0].isExpanded)
        model.showFolders(true, of: a)
        #expect(model.collapsed.isEmpty)
        #expect(mailboxRows(model).count == systemKeys.count)
    }

    @Test func foldingAnAccountWithoutFoldersIsRemembered() {
        let (model, world, _) = withFolders()
        model.showFolders(false, of: b)
        model.showFolders(false, of: UUID())
        #expect(mailboxRows(model).count == systemKeys.count)
        #expect(!model.groups[1].isFoldable)
        // Once b is selected with its menu in the sidebar, it stays folded.
        world.accounts.select(b)
        world.showSelected()
        world.menuActive(b)
        #expect(model.groups[1].isFoldable)
        #expect(!model.groups[1].isExpanded)
    }

    // MARK: Selection

    @Test func selectionIsTheFolderOnScreen() {
        let (model, world, _) = withFolders([item("#label/A"), item("#label/A/B")], current: "#inbox/FMfcgz")
        #expect(model.selection == .mailbox(a, "#inbox"))
        world.menuActive(a, items: [item("#label/A"), item("#label/A/B")], current: "#label/A/B/msg")
        #expect(model.selection == .mailbox(a, "#label/A/B"))
        // Search and settings aren't folders: the account is highlighted.
        world.menuActive(a, current: "#search/hello")
        #expect(model.selection == .account(a))
        world.menuActive(a, current: "#settings/general")
        #expect(model.selection == .account(a))
    }

    @Test func selectionIsTheAccountWithoutFolders() {
        let (model, world) = make(last: b)
        #expect(model.selection == .account(b))
        world.showSelected()
        #expect(model.selection == .account(b))
    }

    @Test func selectionChangesNotByTheUserAreIgnored() {
        let (model, world, page) = withFolders()
        model.select(.account(b), byUser: false)
        model.select(.mailbox(a, "#sent"), byUser: false)
        model.select(nil, byUser: false)
        #expect(world.accounts.selectedID == a)
        #expect(page.calls == [.load(GmailLinks.inbox)])
    }

    @Test func clearingTheSelectionKeepsTheAccount() {
        let (model, world, page) = withFolders()
        model.select(nil, byUser: true)
        #expect(world.accounts.selectedID == a)
        #expect(page.calls == [.load(GmailLinks.inbox)])
    }

    @Test func clickingAnotherAccountSelectsIt() {
        let (model, world) = make()
        model.select(.account(c), byUser: true)
        #expect(world.accounts.selectedID == c)
        #expect(world.accountStore.lastSelection == c)
    }

    @Test func clickingAnUnknownAccountChangesNothing() {
        let (model, world) = make(last: b)
        model.select(.account(UUID()), byUser: true)
        #expect(world.accounts.selectedID == b)
    }

    @Test func clickingTheSelectedAccountGoesToItsInbox() {
        let (model, _, page) = withFolders(current: "#starred")
        model.select(.account(a), byUser: true)
        #expect(page.calls.last == .openMailbox("#inbox"))
    }

    @Test func clickingTheSelectedAccountWithoutFoldersDoesNothing() {
        let (model, world) = make()
        let page = world.showSelected()!
        model.select(.account(a), byUser: true)
        #expect(page.calls == [.load(GmailLinks.inbox)])
        // Nor without a page at all.
        world.pages.forget(a)
        model.select(.account(a), byUser: true)
        #expect(world.accounts.selectedID == a)
    }

    @Test func aPluginsScreenRowShowsItsScreen() {
        let (model, world, page) = withFolders(current: "#starred")
        #expect(model.screens.isEmpty)
        world.coordinator.screens.add(Screen(id: "plan", title: "Plan", systemImage: "star"))
        #expect(model.screens.map(\.id) == ["plan"])
        model.select(.screen("plan"), byUser: false)
        #expect(world.coordinator.screens.shownID == nil)
        // Tab is the list's over the mail.
        #expect(!model.tabToScreen())
        model.select(.screen("plan"), byUser: true)
        #expect(world.coordinator.screens.shownID == "plan" && model.selection == .screen("plan"))
        // Its view takes the keyboard, as a folder opened takes it to the mail.
        #expect(world.coordinator.screens.focusRequests == 1)
        // Tab goes on to the screen.
        #expect(model.tabToScreen() && world.coordinator.screens.focusRequests == 2)
        // The account shown, clicked: its page back as it was, not its inbox.
        let calls = page.calls
        model.select(.account(a), byUser: true)
        #expect(world.coordinator.screens.shownID == nil && page.calls == calls)
        // Without a screen shown, the account clicked goes to its inbox as before.
        model.select(.account(a), byUser: true)
        #expect(page.calls.last == .openMailbox("#inbox"))
        // A folder: the page back, at the folder.
        model.select(.screen("plan"), byUser: true)
        model.select(.mailbox(a, "#trash"), byUser: true)
        #expect(world.coordinator.screens.shownID == nil && page.calls.last == .openFolder("#trash"))
        // Another account.
        model.select(.screen("plan"), byUser: true)
        model.select(.account(b), byUser: true)
        #expect(world.coordinator.screens.shownID == nil && world.accounts.selectedID == b)
    }

    @Test func clickingAFolderOpensItsLink() {
        let (model, _, page) = withFolders([item("#label/My Label", hash: "#label/My+Label")])
        model.select(.mailbox(a, "#label/My Label"), byUser: true)
        model.select(.mailbox(a, "#trash"), byUser: true)
        #expect(page.calls.suffix(2) == [.openFolder("#label/My+Label"), .openFolder("#trash")])
    }

    /// Gmail reports the new location only once it has drawn it, seconds later on a slow page:
    /// the folder opened is highlighted meanwhile, until the location moves (there or anywhere).
    @Test func aFolderOpenedIsHighlightedUntilGmailsLocationMoves() {
        let (model, world, _) = withFolders()
        model.openFromKeyboard(.mailbox(a, "#sent"))
        #expect(model.selection == .mailbox(a, "#sent"))
        // Other menu updates (counts) don't end it.
        world.menuActive(a, items: [item("#inbox", count: 3)], current: "#inbox")
        #expect(model.selection == .mailbox(a, "#sent"))
        world.menuActive(a, current: "#starred")
        #expect(model.selection == .mailbox(a, "#starred"))
        // Back where it was opened from: the location, not the folder opened before.
        world.menuActive(a, current: "#inbox")
        #expect(model.selection == .mailbox(a, "#inbox"))
    }

    @Test func anotherAccountEndsTheFolderOpened() {
        let (model, world, _) = withFolders()
        model.select(.mailbox(a, "#sent"), byUser: true)
        model.select(.account(b), byUser: true)
        #expect(model.selection == .account(b))
        world.accounts.select(a)
        #expect(model.selection == .mailbox(a, "#inbox"))
    }

    @Test func clickingAnUnknownFolderDoesNothing() {
        let (model, _, page) = withFolders()
        model.select(.mailbox(a, "#label/Gone"), byUser: true)
        model.select(.mailbox(a, ""), byUser: true)
        #expect(page.calls == [.load(GmailLinks.inbox)])
    }

    /// The folders of an account folding away are listed for a moment; clicks on them are ignored.
    @Test func clickingAnotherAccountsFolderDoesNothing() {
        let (model, world, page) = withFolders()
        let other = world.pages.openPage(for: b) as! FakePage
        world.menuActive(b)
        model.select(.mailbox(b, "#sent"), byUser: true)
        model.select(.mailbox(UUID(), "#sent"), byUser: true)
        #expect(page.calls == [.load(GmailLinks.inbox)])
        #expect(other.calls == [.load(GmailLinks.inbox)])
        #expect(world.accounts.selectedID == a)
    }

    @Test func clickingAFolderWithoutGmailsMenuDoesNothing() {
        let (model, world) = make()
        let page = world.showSelected()!
        model.select(.mailbox(a, "#inbox"), byUser: true)
        #expect(page.calls == [.load(GmailLinks.inbox)])
    }

    @Test func clickingAFolderWithoutAccountsDoesNothing() {
        let (model, world) = make([])
        model.select(.mailbox(a, "#inbox"), byUser: true)
        model.select(.account(a), byUser: true)
        #expect(world.accounts.selectedID == nil)
        #expect(world.factory.made.isEmpty)
    }

    // MARK: Dragging

    @Test func dragMovesAccounts() {
        let (model, world) = make()
        model.moveAccounts(from: [0], to: 3)
        #expect(world.accounts.list.ids == [b, c, a])
        model.moveAccounts(from: [2], to: 0)
        #expect(world.accounts.list.ids == [a, b, c])
        model.moveAccounts(from: [0, 2], to: 2)
        #expect(world.accounts.list.ids == [b, a, c])
    }

    /// Folders are inside their account's group: positions count accounts only.
    @Test func dragWithFoldersShownCountsAccounts() {
        let (model, world, _) = withFolders()
        model.moveAccounts(from: [1], to: 0)
        #expect(world.accounts.list.ids == [b, a, c])
    }

    // IndexSet holds 0...Int.max - 1 only (it traps on others), so those are the extremes.
    @Test(arguments: [IndexSet(), [3], [99], [Int.max - 1], [5, 40]] as [IndexSet])
    func draggingRowsOutsideTheListDoesNothing(source: IndexSet) {
        let (model, world) = make()
        model.moveAccounts(from: source, to: 0)
        model.moveAccounts(from: source, to: 3)
        #expect(world.accounts.list.ids == [a, b, c])
        #expect(world.accountStore.saves.isEmpty)
    }

    @Test(
        arguments: [(-1, [c, a, b]), (Int.min, [c, a, b]), (99, [a, b, c]), (Int.max, [a, b, c])] as [(Int, [UUID])])
    func dropOutsideTheListIsClamped(destination: Int, expected: [UUID]) {
        let (model, world) = make()
        model.moveAccounts(from: [2], to: destination)
        #expect(world.accounts.list.ids == expected)
    }

    @Test func dragWithoutAccountsDoesNothing() {
        let (model, world) = make([])
        model.moveAccounts(from: [0], to: 0)
        #expect(world.accountStore.saves.isEmpty)
    }

    @Test func dropOntoItsOwnPlaceSavesNothing() {
        let (model, world) = make()
        model.moveAccounts(from: [1], to: 1)
        model.moveAccounts(from: [1], to: 2)
        #expect(world.accounts.list.ids == [a, b, c])
        #expect(world.accountStore.saves.isEmpty)
    }

    // MARK: Context menu

    @Test func moveUpAndDownStopAtTheEnds() {
        let (model, world) = make()
        model.moveUp(a)
        model.moveDown(c)
        model.moveUp(UUID())
        model.moveDown(UUID())
        #expect(world.accountStore.saves.isEmpty)
        model.moveDown(a)
        #expect(world.accounts.list.ids == [b, a, c])
        model.moveUp(c)
        #expect(world.accounts.list.ids == [b, c, a])
    }

    @Test func signOutAndRemoveAskFirst() {
        let (model, world) = make()
        world.dialogs.confirmSignOutAnswer = false
        world.dialogs.confirmRemoveAnswer = false
        model.signOut(b)
        model.remove(c)
        #expect(world.dialogs.signOutAsked == ["me@home.com"])
        #expect(world.dialogs.removeAsked == [Account.unnamed])
        #expect(world.accounts.list.ids == [a, b, c])
        #expect(world.accounts.account(b)?.email == "me@home.com")
    }

    @Test func signOutAndRemoveOfUnknownAccountsAskNothing() {
        let (model, world) = make()
        model.signOut(UUID())
        model.remove(UUID())
        #expect(world.dialogs.signOutAsked.isEmpty)
        #expect(world.dialogs.removeAsked.isEmpty)
    }

    @Test func removeConfirmed() {
        let (model, world) = make()
        model.remove(b)
        #expect(world.accounts.list.ids == [a, c])
        #expect(accountRows(model).map(\.id) == [a, c])
        for task in world.coordinator.tasks { task.cancel() }
    }

    @Test func addAccountOpensSignIn() {
        let (model, world) = make([])
        model.addAccount()
        #expect(world.windows.signIns == 1)
    }

    // MARK: Rename

    @Test func beginRenameFillsTheSheet() {
        let (model, _) = make()
        model.beginRename(a)
        #expect(model.renaming == .init(id: a, initialText: "Work", placeholder: "me@work.com"))
        model.beginRename(b)
        #expect(model.renaming == .init(id: b, initialText: "", placeholder: "me@home.com"))
        model.beginRename(c)
        #expect(model.renaming == .init(id: c, initialText: "", placeholder: "Name"))
        #expect(model.renaming?.id == c)
    }

    @Test func beginRenameOfAnUnknownAccountShowsNothing() {
        let (model, _) = make()
        model.beginRename(UUID())
        #expect(model.renaming == nil)
        // And leaves an open sheet as it is.
        model.beginRename(a)
        model.beginRename(UUID())
        #expect(model.renaming?.id == a)
    }

    @Test func commitRenameNamesTheAccount() {
        let (model, world) = make()
        model.beginRename(b)
        model.commitRename("  Home  ")
        #expect(model.renaming == nil)
        #expect(world.accounts.account(b)?.customName == "Home")
        #expect(accountRows(model)[1].name == "Home")
    }

    @Test(arguments: ["", "   ", "\n\t", "me@work.com", " me@work.com\n"])
    func blankNameOrTheAddressShowsTheAddress(text: String) {
        let (model, world) = make()
        model.beginRename(a)
        model.commitRename(text)
        #expect(model.renaming == nil)
        #expect(world.accounts.account(a)?.customName == nil)
        #expect(accountRows(model)[0].name == "me")
    }

    @Test func multiLineNamesBecomeOneLine() {
        let (model, world) = make()
        model.beginRename(c)
        model.commitRename("Side\n\nProject\r\n")
        #expect(world.accounts.account(c)?.customName == "Side Project")
    }

    @Test func commitWithoutASheetDoesNothing() {
        let (model, world) = make()
        model.commitRename("Anything")
        #expect(world.accountStore.saves.isEmpty)
        #expect(world.accounts.accounts.map(\.customName) == ["Work", nil, nil])
        // Nor after the sheet was committed or cancelled.
        model.beginRename(b)
        model.cancelRename()
        model.commitRename("Late")
        model.beginRename(b)
        model.commitRename("Home")
        model.commitRename("Twice")
        #expect(world.accounts.account(b)?.customName == "Home")
    }

    @Test func renameOfAnAccountRemovedMeanwhileDoesNothing() {
        let (model, world) = make()
        model.beginRename(b)
        world.coordinator.remove(b)
        let saves = world.accountStore.saves.count
        model.commitRename("Ghost")
        #expect(model.renaming == nil)
        #expect(world.accountStore.saves.count == saves)
        #expect(world.accounts.list.ids == [a, c])
        for task in world.coordinator.tasks { task.cancel() }
    }

    @Test func cancelRenameKeepsTheName() {
        let (model, world) = make()
        model.beginRename(a)
        model.cancelRename()
        model.cancelRename()
        #expect(model.renaming == nil)
        #expect(world.accounts.account(a)?.customName == "Work")
    }

    // MARK: Updates

    @Test func forwardsAccountUnreadAndMenuChanges() async {
        let (model, world) = make()
        world.showSelected()
        let changes = Counter(model.objectWillChange)
        world.accounts.rename(b, to: "Home")
        #expect(changes.count == 1)
        await world.feedUnread([c: 2])
        #expect(changes.count == 2)
        world.menuActive(a)
        #expect(changes.count == 3)
        model.showFolders(false, of: a)
        #expect(changes.count == 4)
        model.beginRename(a)
        #expect(changes.count == 5)
    }

    @Test func stopsForwardingOnceReleased() async {
        let world = World(accounts: [Account(id: a), Account(id: b)])
        var model: SidebarViewModel? = SidebarViewModel(coordinator: world.coordinator)
        weak var weakModel = model
        model = nil
        #expect(weakModel == nil)
        world.accounts.select(b)
        await world.feedUnread([a: 1])
        world.showSelected()
        world.menuActive(b)
    }
}
