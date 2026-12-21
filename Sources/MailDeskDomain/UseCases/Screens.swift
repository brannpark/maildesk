import Combine
import Foundation

/// A screen an extension shows in the window's detail instead of an account's Gmail, with a
/// row at the top of the sidebar (a MailDesk Pro feature's).
public struct Screen: Equatable, Sendable, Identifiable {
    public let id: String
    /// The sidebar row's and the window's title.
    public let title: String
    /// An SF Symbol.
    public let systemImage: String

    public init(id: String, title: String, systemImage: String) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
    }
}

/// The extensions' screens and which one, if any, the window shows. Choosing an account
/// (a click, ⌘1–9, a notification) shows its mail again.
@MainActor
public final class Screens: ObservableObject {
    /// In the order they were added.
    @Published public private(set) var all: [Screen] = []
    /// Screens of one account at a time (kept mail, say): a row under each account the
    /// extension lists (`list`), after its Gmail folders, in the order they were added.
    @Published public private(set) var accountScreens: [Screen] = []
    /// Which accounts list each account screen, by its id.
    @Published public private(set) var listed: [String: Set<UUID>] = [:]
    /// The id of the screen shown; nil: the selected account's Gmail.
    @Published public private(set) var shownID: String?
    /// The account whose screen is shown (the selected one); nil with an app-wide screen.
    @Published public private(set) var shownAccount: UUID?
    /// Goes up each time the screen shown should take the keyboard (its sidebar row clicked, or
    /// Return on it): its view moves the keyboard in when this changes.
    @Published public private(set) var focusRequests = 0
    /// Goes up each time ⌘L (Go to Mail List) is pressed over the screen shown: its own place to
    /// start from (a calendar's today), the keyboard on it.
    @Published public private(set) var homeRequests = 0
    /// Goes up each time ⌘R (Reload) is pressed over the screen shown: it reads its data again.
    @Published public private(set) var reloadRequests = 0
    private var subscriptions: Set<AnyCancellable> = []

    public init(accounts: AccountsInteractor) {
        accounts.$selectedID.dropFirst().removeDuplicates().sink { [weak self] _ in self?.hide() }
            .store(in: &subscriptions)
    }

    public var shown: Screen? { (shownAccount == nil ? all : accountScreens).first { $0.id == shownID } }

    private func isKnown(_ id: String) -> Bool {
        all.contains { $0.id == id } || accountScreens.contains { $0.id == id }
    }

    /// A second screen with an id already added (of either kind) is ignored.
    public func add(_ screen: Screen) {
        guard !isKnown(screen.id) else { return }
        all.append(screen)
    }

    /// A second screen with an id already added (of either kind) is ignored.
    public func addAccountScreen(_ screen: Screen) {
        guard !isKnown(screen.id) else { return }
        accountScreens.append(screen)
    }

    /// The accounts whose sidebar lists the account screen; unknown ids are ignored. The screen
    /// shown stays shown when its account is no longer listed (until another row is chosen).
    public func list(_ id: String, for accounts: Set<UUID>) {
        guard accountScreens.contains(where: { $0.id == id }), listed[id] != accounts else { return }
        listed[id] = accounts
    }

    /// The account screens listed under an account.
    public func screens(for account: UUID) -> [Screen] {
        accountScreens.filter { listed[$0.id]?.contains(account) == true }
    }

    /// Unknown ids are ignored.
    public func show(_ id: String) {
        guard shownID != id || shownAccount != nil, all.contains(where: { $0.id == id }) else { return }
        shownAccount = nil
        shownID = id
    }

    /// An account screen, for the selected account (`AppCoordinator.showAccountScreen` selects
    /// it first: choosing an account hides any screen). Unknown ids are ignored.
    public func show(_ id: String, for account: UUID) {
        guard shownID != id || shownAccount != account, accountScreens.contains(where: { $0.id == id }) else { return }
        shownAccount = account
        shownID = id
    }

    /// The screen shown takes the keyboard; without one, nothing happens.
    public func focus() {
        if shownID != nil { focusRequests += 1 }
    }

    /// ⌘R over the screen shown; without one, nothing happens.
    public func reload() {
        if shownID != nil { reloadRequests += 1 }
    }

    /// ⌘L over the screen shown; without one, nothing happens.
    public func goHome() {
        if shownID != nil { homeRequests += 1 }
    }

    public func hide() {
        if shownAccount != nil { shownAccount = nil }
        if shownID != nil { shownID = nil }
    }
}
