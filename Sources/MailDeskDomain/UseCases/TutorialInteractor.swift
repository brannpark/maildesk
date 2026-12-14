import Combine
import Foundation

/// MailDesk's two tutorials: a tour of its controls, and its keyboard shortcuts to practise.
public enum Tutorial: Sendable, Equatable {
    case tour, shortcuts
}

/// A step of a tutorial. The tour explains MailDesk's controls, each beside its control. The
/// shortcuts tutorial has the user press each key: it is laid out to work with a single account
/// (the account's own number goes to the folders, it doesn't switch) and on the Inbox, whose
/// list it opens first (another folder may be empty). Every step with keys waits for them;
/// what depends on the mail there (more than one page, a conversation shown beside the list)
/// says to skip the step without it.
public enum TutorialStep: String, CaseIterable, Sendable {
    // The tour.
    case welcome
    case accounts, folders, addAccount, history, readingPane, gmailSettings, compose
    case finish
    // The shortcuts.
    case shortcuts
    // Back to the folders before ⌘L: Return on the Inbox has already put the keyboard in the
    // list. Read and unread after the ticks: ⇧⌘U acts on the conversations ticked.
    case selectByNumber, folderByKeyboard, backToFolders, toMailList, moveRows, tickOne, tickRun, readUnread
    case selectAll, clearSelection, openConversation, scrollConversation, search, turnPage
    case shortcutsDone

    public var tutorial: Tutorial {
        switch self {
        case .welcome, .accounts, .folders, .addAccount, .history, .readingPane, .gmailSettings, .compose, .finish:
            .tour
        default: .shortcuts
        }
    }

    /// The steps of a tutorial, in order.
    public static func steps(of tutorial: Tutorial) -> [TutorialStep] {
        allCases.filter { $0.tutorial == tutorial }
    }

    /// Explained beside its control.
    public var isTour: Bool { tutorial == .tour && self != .welcome && self != .finish }

    /// The keys the user presses to go on, each its own event, in the order shown; empty where
    /// Next goes on. The step is done once each has happened, in any order.
    public var awaits: [TutorialEvent] {
        switch self {
        case .selectByNumber, .backToFolders: [.selectedByNumber]
        case .folderByKeyboard: [.movedDownFolders, .movedUpFolders, .openedInboxByKeyboard]
        case .toMailList: [.movedToMailList]
        case .moveRows: [.movedDownMail, .movedUpMail]
        case .tickOne: [.tickedConversation]
        case .tickRun: [.tickedDown, .tickedUp]
        case .readUnread: [.markedReadOrUnread]
        case .selectAll: [.selectedAllMail]
        case .clearSelection: [.clearedSelection]
        case .openConversation: [.openedConversation]
        case .scrollConversation: [.scrolledDown, .scrolledUp]
        case .search: [.searched]
        case .turnPage: [.turnedOlder, .turnedNewer]
        default: []
        }
    }
}

/// What the user did that a tutorial step may wait for.
public enum TutorialEvent: Sendable, Equatable, Hashable {
    case selectedByNumber, movedDownFolders, movedUpFolders, openedInboxByKeyboard, movedToMailList
    case movedDownMail, movedUpMail, tickedConversation, tickedDown, tickedUp, markedReadOrUnread
    case selectedAllMail, clearedSelection, openedConversation, scrolledDown, scrolledUp, searched
    case turnedOlder, turnedNewer

    /// What the page script says worked, as the tutorial sees it. `backward`: up the list
    /// (K, ⇧K, ⇧Space, newer mail) rather than down.
    public init?(done action: PageAction, backward: Bool = false) {
        switch action {
        case .moveRow: self = backward ? .movedUpMail : .movedDownMail
        case .openRow: self = .openedConversation
        case .scrollPane: self = backward ? .scrolledUp : .scrolledDown
        case .toggleRow: self = .tickedConversation
        case .tickRange: self = backward ? .tickedUp : .tickedDown
        case .selectAll: self = .selectedAllMail
        case .clearSelection: self = .clearedSelection
        case .toggleRead: self = .markedReadOrUnread
        case .turnPage: self = backward ? .turnedNewer : .turnedOlder
        default: return nil
        }
    }
}

/// The tutorials: the tour shown once after the first account is added (a moment later, once
/// Gmail has loaded), its end offering the shortcuts; either from the Help menu at any time.
/// Every step can skip the rest; once started the tour doesn't start by itself again.
@MainActor
public final class TutorialInteractor: ObservableObject {
    @Published public private(set) var step: TutorialStep? {
        didSet { if step != oldValue { pressed = [] } }
    }
    /// The step's keys pressed so far (the card ticks them off).
    @Published public private(set) var pressed: Set<TutorialEvent> = []
    /// About to start by itself (the coordinator waits for Gmail to load first).
    @Published public internal(set) var isDue = false

    /// After the first account is added: long enough for Gmail to load.
    public static let startDelay: TimeInterval = 5

    private let preferences: Preferences

    public init(preferences: Preferences) {
        self.preferences = preferences
    }

    public var position: (index: Int, count: Int)? {
        guard let step else { return nil }
        let steps = TutorialStep.steps(of: step.tutorial)
        return (steps.firstIndex(of: step)! + 1, steps.count)
    }

    /// The first account was just added: the tutorial, unless it was seen before.
    public var startsByItself: Bool { !preferences.tutorialSeen }

    /// Returns once the tutorial is neither due nor shown (at once if it isn't), or when the
    /// task is cancelled: alerts wait for it rather than cover it.
    public func untilOver() async {
        let over = $step.combineLatest($isDue).map { step, due in step == nil && !due }
        for await isOver in over.values where isOver { return }
    }

    public func start(_ tutorial: Tutorial = .tour) {
        preferences.tutorialSeen = true
        step = TutorialStep.steps(of: tutorial)[0]
        // Only now: in between, those waiting for the tutorial would see it over.
        isDue = false
    }

    /// The next step of the same tutorial, or the end.
    public func next() {
        guard let step else { return }
        let steps = TutorialStep.steps(of: step.tutorial)
        let index = steps.firstIndex(of: step)! + 1
        self.step = index < steps.count ? steps[index] : nil
    }

    public func skip() { step = nil }

    /// The user did something: ticked off if the step waits for it; once all its keys are,
    /// the step is done.
    public func handle(_ event: TutorialEvent) {
        guard let awaits = step?.awaits, awaits.contains(event) else { return }
        pressed.insert(event)
        if pressed.isSuperset(of: awaits) { next() }
    }
}
