import Combine
import Foundation
import MailDeskDomain

/// The tutorials as the window shows them: the tour's steps as a tip beside their control, the
/// others (beginnings, shortcuts to try, ends) as a card over the page. Every step can skip
/// the rest; the tour's end offers the shortcuts.
@MainActor
public final class TutorialViewModel: ObservableObject {
    @Published public private(set) var step: TutorialStep?
    @Published private var pressed: Set<TutorialEvent> = []

    /// One key of a step, ticked off once pressed.
    public struct KeyChip: Equatable, Identifiable {
        public let label: String
        public let pressed: Bool
        public var id: String { label }
    }

    private let tutorial: TutorialInteractor

    public init(coordinator: AppCoordinator) {
        tutorial = coordinator.tutorial
        tutorial.$step.assign(to: &$step)
        tutorial.$pressed.assign(to: &$pressed)
    }

    /// The tip beside `control` is shown.
    public func shows(_ control: TutorialStep) -> Bool { step == control && control.isTour }

    /// A card over the page is shown (welcome, shortcuts, the end).
    public var showsCard: Bool { step.map { !$0.isTour } ?? false }

    public var title: String { step.map { Self.text[$0]!.title } ?? "" }
    public var message: String { step.map { Self.text[$0]!.message } ?? "" }
    /// The keys to press, for a shortcut step.
    public var keys: String? { step.flatMap { Self.text[$0]!.keys?.joined(separator: " ") } }

    /// The keys one by one, as the card shows them: each the step waits for is ticked off
    /// once pressed, so it is clear what is still to do.
    public var keyChips: [KeyChip] {
        let labels = step.flatMap { Self.text[$0]!.keys } ?? []
        let awaits = step?.awaits ?? []
        return zip(labels, awaits).map { KeyChip(label: $0, pressed: pressed.contains($1)) }
    }

    public var progress: String {
        guard let position = tutorial.position else { return "" }
        return String(localized: "\(position.index) of \(position.count)")
    }

    /// The step waits for the user to press its keys; it can still be passed.
    public var waitsForKeys: Bool { !(step?.awaits.isEmpty ?? true) }

    public var nextTitle: String {
        switch step {
        case .welcome, .shortcuts: String(localized: "Start")
        case .finish, .shortcutsDone: String(localized: "Done")
        default: String(localized: waitsForKeys ? "Skip Step" : "Next")
        }
    }

    /// The last step: no Skip Tutorial.
    public var isLast: Bool { step == .finish || step == .shortcutsDone }

    /// The tour's end offers the shortcuts tutorial.
    public var offersShortcuts: Bool { step == .finish }

    public func next() { tutorial.next() }
    public func tryShortcuts() { tutorial.start(.shortcuts) }
    public func skipTutorial() { tutorial.skip() }

    /// Return is the blue button (Start, Next, Done; the button shows ⏎) on every step that
    /// doesn't wait for keys: a tip goes on only with it, not with a click elsewhere. On a step
    /// that waits it is left alone: the shortcuts to try include it.
    public var returnGoesOn: Bool { step != nil && !waitsForKeys }

    @discardableResult
    public func returnPressed() -> Bool {
        guard returnGoesOn else { return false }
        tutorial.next()
        return true
    }

    static var text: [TutorialStep: (title: String, message: String, keys: [String]?)] {
        [
            .welcome: (
                String(localized: "Welcome to MailDesk"),
                String(localized: "A quick look at what MailDesk adds around Gmail. You can skip this at any time."),
                nil
            ),
            .accounts: (
                String(localized: "Your Accounts"),
                String(
                    localized:
                        "Each account keeps its own Gmail session. Drag to reorder; right-click to rename or sign out. Unread counts show here and in the Dock."
                ), nil
            ),
            .folders: (
                String(localized: "Gmail's Folders"),
                String(
                    localized:
                        "Gmail's menu moves into the sidebar: folders, labels and their unread counts, for the selected account. Click one to open it."
                ), nil
            ),
            .addAccount: (
                String(localized: "Add Account"),
                String(localized: "Sign in to another Google account (⇧⌘N). Each one stays signed in on its own."), nil
            ),
            .history: (
                String(localized: "Back and Forward"),
                String(
                    localized:
                        "Go back to what you had open in Gmail, as in a browser (⌘[ and ⌘], or a mouse's side buttons)."
                ), nil
            ),
            .readingPane: (
                String(localized: "Reading Pane"),
                String(
                    localized:
                        "Show mail beside the list, below it, or on its own. MailDesk sets it in Gmail's quick settings for you."
                ), nil
            ),
            .gmailSettings: (
                String(localized: "Gmail Settings"), String(localized: "Opens all of Gmail's settings."), nil
            ),
            .compose: (
                String(localized: "New Message"),
                String(localized: "Write a new message (⌘N), in a window of its own."), nil
            ),
            .finish: (
                String(localized: "You're All Set"),
                String(
                    localized:
                        "MailDesk can also be used without the mouse: try its keyboard shortcuts now, or later from Help › Keyboard Shortcuts Tutorial. Help › MailDesk Tour shows this tour again."
                ), nil
            ),
            .shortcuts: (
                String(localized: "Keyboard Shortcuts"),
                String(
                    localized:
                        "Read and sort mail with the keyboard alone, also on keyboards without arrow keys. Each step waits for its keys, on the Inbox's mail; any step can be skipped. The steps name MailDesk's own keys; Settings › Shortcuts can change the menus' ones."
                ), nil
            ),
            .selectByNumber: (
                String(localized: "Go to the Folders"),
                String(
                    localized:
                        "⌘1 (the number of the account shown) moves the keyboard to the sidebar, on the folder shown. With several accounts, another account's number switches to it."
                ), ["⌘1"]
            ),
            .folderByKeyboard: (
                String(localized: "Move Through Folders"),
                String(
                    localized:
                        "J and K (or ↓ and ↑) move the highlight between folders without opening them: press each. Then, with the highlight on the Inbox, press Return: the Inbox opens and the keyboard goes on to its mail. Only the Inbox counts here, as another folder may have no mail for the next steps."
                ),
                ["J", "K", String(localized: "(Inbox) Return")]
            ),
            .backToFolders: (
                String(localized: "Back to the Folders"),
                String(
                    localized:
                        "The keyboard is on the Inbox's mail now. Press ⌘1 again to bring it back to the folders, to try the next key from there."
                ), ["⌘1"]
            ),
            .toMailList: (
                String(localized: "On to the Mail"),
                String(
                    localized:
                        "⌘L goes to the mail list from anywhere, on the conversation selected before, else the first one."
                ), ["⌘L"]
            ),
            .moveRows: (
                String(localized: "Move Through Mail"),
                String(localized: "J and K (or ↓ and ↑, ⌃N and ⌃P) go to the next or previous conversation."),
                ["J", "K"]
            ),
            .tickOne: (
                String(localized: "Tick a Conversation"),
                String(localized: "X ticks the conversation the keyboard is on. Press it again to untick it."),
                ["X"]
            ),
            .tickRun: (
                String(localized: "Tick Several"),
                String(
                    localized:
                        "⇧↓ and ⇧↑ (or ⇧J and ⇧K) tick the conversations below or above too; going back unticks them. With ⇧⌘↓ and ⇧⌘↑ the ones ticked before stay ticked."
                ), ["⇧J", "⇧K"]
            ),
            .selectAll: (
                String(localized: "Select All"),
                String(
                    localized:
                        "In the mail list, ⌘A selects every conversation on the page. In an open message it selects the message's text."
                ), ["⌘A"]
            ),
            .clearSelection: (
                String(localized: "Clear the Selection"), String(localized: "Esc clears what is selected in the list."),
                ["Esc"]
            ),
            .openConversation: (
                String(localized: "Open a Conversation"),
                String(
                    localized:
                        "Return or O opens the conversation the keyboard is on. With the reading pane on (in the toolbar), it shows beside or below the list, and J and K show the next ones there."
                ), ["Return"]
            ),
            .scrollConversation: (
                String(localized: "Read It"),
                String(
                    localized:
                        "Space scrolls the conversation beside or below the list a page down, ⇧Space up, the keyboard staying in the list. Without the reading pane, skip this step: the conversation is open on its own, and ⌘[ goes back to the list."
                ), ["Space", "⇧Space"]
            ),
            .search: (
                String(localized: "Search Mail"),
                String(localized: "⌘F goes to Gmail's search, wherever the keyboard is."), ["⌘F"]
            ),
            .readUnread: (
                String(localized: "Read and Unread"),
                String(
                    localized:
                        "⇧⌘U marks the conversations ticked (or the one open) as read, or as unread again; pressed again, it turns them back. Opening one marks it read anyway: at once with Return pressed again, else after a moment."
                ), ["⇧⌘U"]
            ),
            .turnPage: (
                String(localized: "Older and Newer Mail"),
                String(
                    localized:
                        "Gmail shows the list a page at a time. ⌥⌘→ shows older mail, ⌥⌘← newer; the toolbar shows where you are. With only one page of mail, skip this step."
                ), ["⌥⌘→", "⌥⌘←"]
            ),
            .shortcutsDone: (
                String(localized: "That's All"),
                String(
                    localized:
                        "Help › Keyboard Shortcuts Tutorial shows these again. The README lists every shortcut. To use other keys for the menus' shortcuts, change them in Settings › Shortcuts."
                ),
                nil
            ),
        ]
    }
}
