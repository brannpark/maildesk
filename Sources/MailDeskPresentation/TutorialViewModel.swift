import Combine
import Foundation
import MailDeskDomain

/// The tutorial as the window shows it: tour steps as a tip beside their control, the others
/// (welcome, shortcuts to try, the end) as a card over the page. Every step can skip the rest.
@MainActor
public final class TutorialViewModel: ObservableObject {
    @Published public private(set) var step: TutorialStep?

    private let tutorial: TutorialInteractor

    public init(coordinator: AppCoordinator) {
        tutorial = coordinator.tutorial
        tutorial.$step.assign(to: &$step)
    }

    /// The tip beside `control` is shown.
    public func shows(_ control: TutorialStep) -> Bool { step == control && control.isTour }

    /// A card over the page is shown (welcome, shortcuts, the end).
    public var showsCard: Bool { step.map { !$0.isTour } ?? false }

    public var title: String { step.map { Self.text[$0]!.title } ?? "" }
    public var message: String { step.map { Self.text[$0]!.message } ?? "" }
    /// The keys to press, for a shortcut step.
    public var keys: String? { step.flatMap { Self.text[$0]!.keys } }

    public var progress: String {
        guard let position = tutorial.position else { return "" }
        return String(localized: "\(position.index) of \(position.count)")
    }

    /// The step waits for the user to press its keys; it can still be passed.
    public var waitsForKeys: Bool { step?.awaits != nil }

    public var nextTitle: String {
        switch step {
        case .welcome: String(localized: "Start")
        case .finish: String(localized: "Done")
        default: String(localized: waitsForKeys ? "Skip Step" : "Next")
        }
    }

    public func next() { tutorial.next() }
    public func skipTutorial() { tutorial.skip() }

    /// Return during the tour is Next (a tip goes on only with Next or Return, not with a
    /// click elsewhere). Elsewhere Return is left alone: the shortcuts to try include it.
    @discardableResult
    public func returnPressed() -> Bool {
        guard step?.isTour == true else { return false }
        tutorial.next()
        return true
    }

    static var text: [TutorialStep: (title: String, message: String, keys: String?)] {
        [
            .welcome: (
                String(localized: "Welcome to MailDesk"),
                String(
                    localized:
                        "A quick look at what MailDesk adds around Gmail, then a few keyboard shortcuts to try. You can skip this at any time."
                ), nil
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
            .selectByNumber: (
                String(localized: "Switch Accounts"),
                String(
                    localized:
                        "Press ⌘1, or the number of any account in the list. The keyboard moves to the sidebar, on the folder shown."
                ), "⌘1"
            ),
            .folderByKeyboard: (
                String(localized: "Move Through Folders"),
                String(localized: "↑ and ↓ move between folders without opening them. Return opens the one outlined."),
                "↑ ↓ Return"
            ),
            .toMailList: (
                String(localized: "On to the Mail"),
                String(localized: "Tab goes on to the mail list, on its first conversation."), "Tab"
            ),
            .tickOne: (
                String(localized: "Tick a Conversation"),
                String(localized: "Space ticks the conversation the keyboard is on. Press it again to untick it."),
                "Space"
            ),
            .tickRun: (
                String(localized: "Tick Several"),
                String(
                    localized:
                        "⇧↓ and ⇧↑ tick the conversations below or above too; going back unticks them. With ⇧⌘ the ones ticked before stay ticked."
                ), "⇧↓ ⇧↑"
            ),
            .selectAll: (
                String(localized: "Select All"),
                String(
                    localized:
                        "In the mail list, ⌘A selects every conversation on the page. In an open message it selects the message's text."
                ), "⌘A"
            ),
            .clearSelection: (
                String(localized: "Clear the Selection"), String(localized: "Esc clears what is selected in the list."),
                "Esc"
            ),
            .turnPage: (
                String(localized: "Older and Newer Mail"),
                String(
                    localized:
                        "Gmail shows the list a page at a time. ⌥⌘→ shows older mail, ⌥⌘← newer; the toolbar shows where you are. With a single page, skip this step."
                ), "⌥⌘→ ⌥⌘←"
            ),
            .search: (
                String(localized: "Search Mail"),
                String(localized: "⌘F goes to Gmail's search, wherever the keyboard is."), "⌘F"
            ),
            .readUnread: (
                String(localized: "Read and Unread"),
                String(
                    localized:
                        "⇧⌘U marks what is selected or open as read, or as unread again. Try it on your own mail when you need it."
                ), "⇧⌘U"
            ),
            .finish: (
                String(localized: "You're All Set"), String(localized: "Help › MailDesk Tutorial shows this again."),
                nil
            ),
        ]
    }
}
