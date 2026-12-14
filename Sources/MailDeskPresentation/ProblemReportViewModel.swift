import Combine
import Foundation
import MailDeskDomain

/// Offers to report what went wrong: shown in the toolbar while something didn't work (or
/// MailDesk crashed last time), and from the Help menu at any time. The report opens as a new
/// GitHub issue in the browser; the user reads it and decides whether to send it.
@MainActor
public final class ProblemReportViewModel: ObservableObject {
    private let problems: ProblemsInteractor
    private let links: LinkOpener
    private let about: AppAbout
    private var subscriptions: Set<AnyCancellable> = []

    public init(problems: ProblemsInteractor, links: LinkOpener, about: AppAbout) {
        self.problems = problems
        self.links = links
        self.about = about
        problems.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subscriptions)
    }

    public var isShown: Bool { problems.hasSomethingToReport }

    /// What went wrong, a line each, for the toolbar's popover.
    public var lines: [String] {
        let crashes = problems.crashes.isEmpty ? [] : [String(localized: "MailDesk quit unexpectedly last time.")]
        return crashes + problems.newFailures.map(Self.describe)
    }

    /// Opens the report in the browser (nothing is sent from here).
    public func report() {
        links.openInBrowser(problems.report(about: about), preferChrome: false)
    }

    public func dismiss() { problems.dismiss() }

    static func describe(_ failure: ActionFailure) -> String {
        let what: String
        switch failure.action {
        case .selectAll: what = String(localized: "Select All (⌘A)")
        case .clearSelection: what = String(localized: "Clearing the selection (Esc)")
        case .moveRow: what = String(localized: "Moving to another conversation (J K)")
        case .openRow: what = String(localized: "Opening a conversation (Return)")
        case .scrollPane: what = String(localized: "Scrolling the conversation (Space)")
        case .toggleRow: what = String(localized: "Ticking a conversation (X)")
        case .tickRange: what = String(localized: "Ticking the next conversation (⇧J ⇧K)")
        case .turnPage: what = String(localized: "Newer or Older Mail")
        case .toggleRead: what = String(localized: "Mark as Read or Unread (⇧⌘U)")
        case .focusSearch: what = String(localized: "Search Mail (⌘F)")
        case .readingPane: what = String(localized: "Reading Pane")
        }
        return failure.count > 1
            ? String(localized: "\(what) didn't work (\(failure.count) times).")
            : String(localized: "\(what) didn't work.")
    }
}
