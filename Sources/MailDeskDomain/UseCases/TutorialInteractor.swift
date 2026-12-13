import Combine
import Foundation

/// A step of the tutorial. First a tour of MailDesk's own controls (each explained beside the
/// control), then shortcuts to try: those steps wait for the user to do what they describe.
/// Only shortcuts that don't change mail are tried; ⇧⌘U is only described.
public enum TutorialStep: String, CaseIterable, Sendable {
    case welcome
    // The tour.
    case accounts, folders, addAccount, history, readingPane, gmailSettings, compose
    // Shortcuts to try.
    case selectByNumber, folderByKeyboard, toMailList, tickOne, tickRun, selectAll, clearSelection, turnPage, search
    case readUnread
    case finish

    /// Explained beside its control.
    public var isTour: Bool {
        switch self {
        case .accounts, .folders, .addAccount, .history, .readingPane, .gmailSettings, .compose: true
        default: false
        }
    }

    /// What the user does to go on; nil where Next goes on.
    public var awaits: TutorialEvent? {
        switch self {
        case .selectByNumber: .selectedByNumber
        case .folderByKeyboard: .openedFolderByKeyboard
        case .toMailList: .movedToMailList
        case .tickOne: .tickedConversation
        case .tickRun: .tickedRun
        case .selectAll: .selectedAllMail
        case .clearSelection: .clearedSelection
        case .turnPage: .turnedPage
        case .search: .searched
        default: nil
        }
    }
}

/// What the user did that a tutorial step may wait for.
public enum TutorialEvent: Sendable, Equatable {
    case selectedByNumber, openedFolderByKeyboard, movedToMailList, tickedConversation, tickedRun
    case selectedAllMail, clearedSelection, turnedPage, searched

    /// What the page script says worked, as the tutorial sees it.
    public init?(done action: PageAction) {
        switch action {
        case .toggleRow: self = .tickedConversation
        case .tickRange: self = .tickedRun
        case .selectAll: self = .selectedAllMail
        case .clearSelection: self = .clearedSelection
        default: return nil
        }
    }
}

/// The tutorial: shown once after the first account is added (a moment later, once Gmail has
/// loaded), and from the Help menu at any time. It can be skipped at every step; once started
/// it doesn't start by itself again.
@MainActor
public final class TutorialInteractor: ObservableObject {
    @Published public private(set) var step: TutorialStep?
    /// About to start by itself (the coordinator waits for Gmail to load first).
    @Published public internal(set) var isDue = false

    /// After the first account is added: long enough for Gmail to load.
    public static let startDelay: TimeInterval = 5

    private let preferences: Preferences

    public init(preferences: Preferences) {
        self.preferences = preferences
    }

    public var position: (index: Int, count: Int)? {
        guard let step, let index = TutorialStep.allCases.firstIndex(of: step) else { return nil }
        return (index + 1, TutorialStep.allCases.count)
    }

    /// The first account was just added: the tutorial, unless it was seen before.
    public var startsByItself: Bool { !preferences.tutorialSeen }

    /// Returns once the tutorial is neither due nor shown (at once if it isn't), or when the
    /// task is cancelled: alerts wait for it rather than cover it.
    public func untilOver() async {
        let over = $step.combineLatest($isDue).map { step, due in step == nil && !due }
        for await isOver in over.values where isOver { return }
    }

    public func start() {
        preferences.tutorialSeen = true
        step = .welcome
        // Only now: in between, those waiting for the tutorial would see it over.
        isDue = false
    }

    /// The next step, or the end.
    public func next() {
        guard let step else { return }
        let all = TutorialStep.allCases
        let index = all.firstIndex(of: step)! + 1
        self.step = index < all.count ? all[index] : nil
    }

    public func skip() { step = nil }

    /// The user did something: the step waiting for it is done.
    public func handle(_ event: TutorialEvent) {
        if step?.awaits == event { next() }
    }
}
