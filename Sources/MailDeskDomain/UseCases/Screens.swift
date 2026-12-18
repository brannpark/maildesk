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
    /// The id of the screen shown; nil: the selected account's Gmail.
    @Published public private(set) var shownID: String?
    /// Goes up each time the screen shown should take the keyboard (its sidebar row clicked, or
    /// Return on it): its view moves the keyboard in when this changes.
    @Published public private(set) var focusRequests = 0
    /// Goes up each time ⌘L (Go to Mail List) is pressed over the screen shown: its own place to
    /// start from (a calendar's today), the keyboard on it.
    @Published public private(set) var homeRequests = 0
    private var subscriptions: Set<AnyCancellable> = []

    public init(accounts: AccountsInteractor) {
        accounts.$selectedID.dropFirst().removeDuplicates().sink { [weak self] _ in self?.hide() }
            .store(in: &subscriptions)
    }

    public var shown: Screen? { all.first { $0.id == shownID } }

    /// A second screen with an id already added is ignored.
    public func add(_ screen: Screen) {
        guard !all.contains(where: { $0.id == screen.id }) else { return }
        all.append(screen)
    }

    /// Unknown ids are ignored.
    public func show(_ id: String) {
        guard shownID != id, all.contains(where: { $0.id == id }) else { return }
        shownID = id
    }

    /// The screen shown takes the keyboard; without one, nothing happens.
    public func focus() {
        if shownID != nil { focusRequests += 1 }
    }

    /// ⌘L over the screen shown; without one, nothing happens.
    public func goHome() {
        if shownID != nil { homeRequests += 1 }
    }

    public func hide() {
        if shownID != nil { shownID = nil }
    }
}
