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
        let crashes = problems.crashes.isEmpty ? [] : ["MailDesk quit unexpectedly last time."]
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
        case .selectAll: what = "Select All (⌘A)"
        case .clearSelection: what = "Clearing the selection (Esc)"
        case .turnPage: what = "Newer or Older Mail"
        case .toggleRead: what = "Mark as Read or Unread (⇧⌘U)"
        case .focusSearch: what = "Search Mail (⌘F)"
        case .readingPane: what = "Reading Pane"
        }
        return what + " didn't work" + (failure.count > 1 ? " (\(failure.count) times)" : "") + "."
    }
}
