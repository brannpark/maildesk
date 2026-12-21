import Combine
import Foundation

/// The accounts' Gmail pages: which exist (`PagePool` keeps the most recently selected few) and
/// what each reported about Gmail's menu.
@MainActor
public final class PagesInteractor: ObservableObject {
    /// Published separately from the pages: Gmail reports its menu often, and only the sidebar
    /// should re-render for it.
    @Published public private(set) var menus: [UUID: GmailMenuSnapshot] = [:]

    /// Fires when a page opens or closes (not for menu updates), e.g. after a sign-out brings
    /// the selected account a new page.
    public let pagesChanged = PassthroughSubject<Void, Never>()

    private let factory: GmailPageFactory
    private let preferences: Preferences
    private var pages: [UUID: GmailPage] = [:]
    private var pool: PagePool

    public init(factory: GmailPageFactory, preferences: Preferences, limit: Int = PagePool.defaultLimit) {
        self.factory = factory
        self.preferences = preferences
        pool = PagePool(limit: limit)
    }

    /// Accounts whose page couldn't reach Gmail (no connection) when it last tried; the window
    /// shows why, or an extension's view, until it does.
    @Published public private(set) var unreachable: Set<UUID> = []

    public func page(for id: UUID) -> GmailPage? { pages[id] }
    public func hasPage(_ id: UUID) -> Bool { pages[id] != nil }
    public var pageIDs: Set<UUID> { Set(pages.keys) }

    /// The account's page, created and loading Gmail's inbox if it had none.
    @discardableResult
    public func openPage(for id: UUID) -> GmailPage {
        if let page = pages[id] { return page }
        let page = factory.makePage(for: id)
        page.load(GmailLinks.inbox)
        pages[id] = page
        pagesChanged.send()
        return page
    }

    /// The account was selected: it gets its page, and pages past the pool's limit close.
    /// - Returns: the accounts whose page closed.
    @discardableResult
    public func show(_ id: UUID) -> [UUID] {
        openPage(for: id)
        pool.select(id)
        // Also pages opened without a selection (the notification setting check) that the
        // pool doesn't keep.
        var closed: [UUID] = []
        for pageID in pages.keys.sorted(by: { $0.uuidString < $1.uuidString }) where !pool.keeps(pageID) {
            close(pageID)
            closed.append(pageID)
        }
        return closed
    }

    /// Closes the page of an account out of sight to free its memory, unless it shows something
    /// that would be lost (`IdlePages.mayRelease`). It keeps its place among the recent ones, and
    /// selecting it loads Gmail again. - Returns: whether the page closed.
    @discardableResult
    public func release(_ id: UUID) -> Bool {
        guard pages[id] != nil, IdlePages.mayRelease(view: menus[id]?.current ?? "") else { return false }
        close(id)
        return true
    }

    /// The account is gone or signed out: its page closes and is forgotten.
    public func forget(_ id: UUID) {
        close(id)
        pool.remove(id)
    }

    // MARK: Gmail's menu

    public func updateMenu(for id: UUID, _ change: (inout GmailMenuSnapshot) -> Void) {
        guard pages[id] != nil else { return }
        var snapshot = menus[id] ?? GmailMenuSnapshot()
        change(&snapshot)
        if menus[id] != snapshot { menus[id] = snapshot }
    }

    /// Applies the setting to open pages at once; pages opened later read the preference.
    public func setGmailMenuInSidebar(_ enabled: Bool) {
        preferences.gmailMenuInSidebar = enabled
        for page in pages.values { page.setGmailMenuInSidebar(enabled) }
    }

    /// The page failed to load for want of a connection; accounts without a page are ignored.
    public func markUnreachable(_ id: UUID) {
        if pages[id] != nil, !unreachable.contains(id) { unreachable.insert(id) }
    }

    /// The page reached Gmail.
    public func markReached(_ id: UUID) {
        if unreachable.contains(id) { unreachable.remove(id) }
    }

    private func close(_ id: UUID) {
        markReached(id)
        if let page = pages.removeValue(forKey: id) {
            page.tearDown()
            pagesChanged.send()
        }
        menus[id] = nil
    }
}
