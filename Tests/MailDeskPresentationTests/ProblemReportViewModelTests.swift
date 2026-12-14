import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPresentation

@MainActor
struct ProblemReportViewModelTests {
    private let about = AppAbout(version: "1.0", build: "1", system: "macOS 26.0.0")

    private func make() -> (ProblemReportViewModel, ProblemsInteractor, FakeLinkOpener) {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "1.0")
        let links = FakeLinkOpener()
        return (ProblemReportViewModel(problems: problems, links: links, about: about), problems, links)
    }

    @Test func shownWhileSomethingWentWrong() {
        let (model, problems, _) = make()
        var changes = 0
        let watch = model.objectWillChange.sink { changes += 1 }
        #expect(!model.isShown && model.lines.isEmpty)
        problems.actionFailed(.selectAll, reason: "notFound")
        #expect(model.isShown)
        #expect(changes > 0)
        model.dismiss()
        #expect(!model.isShown)
        // Dismissed: the same problem isn't shown again.
        problems.actionFailed(.selectAll, reason: "notFound")
        #expect(!model.isShown && model.lines.isEmpty)
        watch.cancel()
    }

    @Test func linesSayWhatDidntWork() {
        let (model, problems, _) = make()
        problems.crashed([CrashSummary(appVersion: "1", exception: nil, reason: nil, frames: [])])
        for action in PageAction.allCases { problems.actionFailed(action, reason: "notFound") }
        problems.actionFailed(.turnPage, reason: "notFound")
        #expect(
            model.lines == [
                "MailDesk quit unexpectedly last time.",
                "Select All (⌘A) didn't work.",
                "Clearing the selection (Esc) didn't work.",
                "Moving to another conversation (J K) didn't work.",
                "Opening a conversation (Return) didn't work.",
                "Scrolling the conversation (Space) didn't work.",
                "Ticking a conversation (X) didn't work.",
                "Ticking the next conversation (⇧J ⇧K) didn't work.",
                "Newer or Older Mail didn't work (2 times).",
                "Mark as Read or Unread (⇧⌘U) didn't work.",
                "Search Mail (⌘F) didn't work.",
                "Reading Pane didn't work.",
            ])
    }

    @Test func reportingOpensTheIssueInTheBrowserAndStartsOver() throws {
        let (model, problems, links) = make()
        problems.actionFailed(.toggleRead, reason: "notFound")
        model.report()
        let opened = try #require(links.browser.first)
        #expect(opened.url.host == "github.com" && !opened.chrome)
        #expect(opened.url.absoluteString.contains("toggleRead"))
        #expect(!model.isShown)
        // From the Help menu with nothing gone wrong: still a report to fill in.
        model.report()
        #expect(links.browser.count == 2)
    }
}
