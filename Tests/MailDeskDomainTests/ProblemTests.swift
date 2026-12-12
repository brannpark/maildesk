import Foundation
import Testing

@testable import MailDeskDomain

private let about = AppAbout(version: "0.9.3", build: "5", system: "macOS 26.1.0")

struct CrashSummaryTests {
    @Test func textIsOneLineCappedAndWithoutTheHomeFolder() {
        let crash = CrashSummary(
            appVersion: " 1.0\n(2) ", exception: "\t",
            reason: "at /Users/ann.lee/Library and /Users/bob/x " + String(repeating: "z", count: 300),
            frames: ["a", "  ", "b\nc"] + (1...20).map { "f\($0)" })
        #expect(crash.appVersion == "1.0 (2)")
        #expect(crash.exception == "unknown")
        #expect(crash.reason.hasPrefix("at ~/Library and ~/x zzz"))
        #expect(!crash.reason.contains("ann") && !crash.reason.contains("bob"))
        #expect(crash.reason.count == CrashSummary.maxText)
        #expect(crash.frames.count == CrashSummary.maxFrames)
        #expect(crash.frames.prefix(2) == ["a", "b c"])
    }

    @Test func failuresCountAtLeastOnce() {
        #expect(ActionFailure(action: .selectAll, reason: "x", count: -3).count == 1)
    }
}

struct ProblemReportTests {
    @Test func theTitleIsTheProblemsSignature() {
        let crash = CrashSummary(appVersion: "1", exception: "SIGSEGV", reason: nil, frames: [])
        let one = [ActionFailure(action: .turnPage, reason: "notFound")]
        let two = [
            ActionFailure(action: .turnPage, reason: "notFound", count: 3),
            ActionFailure(action: .focusSearch, reason: "noEffect"),
        ]
        #expect(ProblemReport.title(failures: two, crashes: [crash], about: about) == "[report] crash: SIGSEGV · 0.9.3")
        #expect(ProblemReport.title(failures: one, crashes: [], about: about) == "[report] turnPage: notFound · 0.9.3")
        // Sorted: the same problems give the same title, whatever came first.
        #expect(
            ProblemReport.title(failures: two, crashes: [], about: about)
                == "[report] focusSearch: noEffect, turnPage: notFound · 0.9.3")
        #expect(
            ProblemReport.title(failures: two.reversed(), crashes: [], about: about)
                == ProblemReport.title(failures: two, crashes: [], about: about))
        #expect(ProblemReport.title(failures: [], crashes: [], about: about) == "[report] other · 0.9.3")
    }

    @Test func longTitlesAreCut() {
        let many = PageAction.allCases.flatMap { action in
            ["notFound", "noEffect", "noNewPage"].map { ActionFailure(action: action, reason: $0) }
        }
        let title = ProblemReport.title(failures: many, crashes: [], about: about)
        #expect(title.count == ProblemReport.maxTitle && title.hasSuffix("…"))
    }

    @Test func bodyHoldsTheFailuresElementsAndCrashes() {
        let body = ProblemReport.body(
            failures: [
                ActionFailure(action: .selectAll, reason: "notFound", count: 3),
                ActionFailure(action: .focusSearch, reason: "noEffect"),
            ],
            outcomes: [
                ElementOutcome(element: .selectAllBox, outcome: "none", signals: ["aboveList"]),
                ElementOutcome(element: .searchField, outcome: "found", signals: []),
            ],
            crashes: [
                CrashSummary(appVersion: "0.9.2", exception: "SIGABRT", reason: "Abort", frames: ["MailDesk + 1"]),
                CrashSummary(appVersion: "0.9.2", exception: "SIGSEGV", reason: nil, frames: []),
            ],
            about: about)
        #expect(body.contains("**MailDesk** 0.9.3 (5), macOS 26.1.0"))
        #expect(body.contains("- selectAll: notFound (3×)\n- focusSearch: noEffect\n"))
        #expect(body.contains("- selectAllBox: none by aboveList\n- searchField: found\n"))
        #expect(body.contains("**Crash** in 0.9.2: SIGABRT\nAbort\n```\nMailDesk + 1\n```"))
        #expect(body.hasSuffix("**Crash** in 0.9.2: SIGSEGV"))
    }

    @Test func withNothingToReportTheDetailsAreTheVersion() {
        let body = ProblemReport.body(failures: [], outcomes: [], crashes: [], about: about)
        #expect(body == "**MailDesk** 0.9.3 (5), macOS 26.1.0")
    }

    @Test func theAddressIsTheProblemReportForm() throws {
        let url = ProblemReport.url(
            failures: [ActionFailure(action: .readingPane, reason: "notFound")], outcomes: [],
            crashes: [], about: about)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "github.com" && components.path == "/brannpark/maildesk/issues/new")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["template"] == "problem-report.yml")
        #expect(items["title"] == "[report] readingPane: notFound · 0.9.3")
        #expect(items["details"]?.contains("- readingPane: notFound") == true)
    }

    @Test func longBodiesAreCutAtALine() {
        let frames = (1...12).map { "Frame\($0) + " + String(repeating: "9", count: 140) }
        let crashes = (1...6).map {
            CrashSummary(appVersion: "\($0)", exception: "SIGSEGV", reason: nil, frames: frames)
        }
        let body = ProblemReport.body(failures: [], outcomes: [], crashes: crashes, about: about)
        #expect(body.count <= ProblemReport.maxBody)
        #expect(body.hasSuffix("\n…"))
        // A cut code block is closed again.
        #expect(body.components(separatedBy: "```").count % 2 == 1)
    }

    @Test func aCutOutsideACodeBlockAddsNoFence() {
        let text = (1...200).map { "line \($0) " + String(repeating: "x", count: 40) }.joined(separator: "\n")
        let cut = ProblemReport.cut(text)
        #expect(!cut.contains("```"))
        #expect(cut.hasSuffix("\n…"))
        #expect(ProblemReport.cut("short") == "short")
    }
}

@MainActor
struct ProblemsInteractorTests {
    @Test func failuresAreCountedByActionAndReason() {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        #expect(!problems.hasSomethingToReport)
        problems.actionFailed(.selectAll, reason: "notFound")
        problems.actionFailed(.selectAll, reason: "notFound")
        problems.actionFailed(.selectAll, reason: "noEffect")
        #expect(
            problems.failures == [
                ActionFailure(action: .selectAll, reason: "notFound", count: 2),
                ActionFailure(action: .selectAll, reason: "noEffect"),
            ])
        #expect(problems.hasSomethingToReport)
    }

    @Test(arguments: ["", "two words", "<script>", "é", String(repeating: "a", count: 31)])
    func oddReasonsAreUnknown(reason: String) {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        problems.actionFailed(.turnPage, reason: reason)
        #expect(problems.failures == [ActionFailure(action: .turnPage, reason: "unknown")])
    }

    @Test func onlySoManyKindsOfFailureAreKept() {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        for index in 0..<50 {
            problems.actionFailed(.toggleRead, reason: "r" + String(repeating: "a", count: index % 29 + 1))
        }
        #expect(problems.failures.count == ProblemsInteractor.maxFailures)
    }

    @Test func theLastOutcomePerElementIsKeptInOrder() {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        problems.located(.searchField, outcome: "none", signals: [])
        problems.located(.settingsButton, outcome: "found", signals: ["label", "bad signal", "popup"])
        problems.located(
            .searchField, outcome: "found", signals: (1...20).map { "s" + String(repeating: "x", count: $0) })
        problems.located(.menuButton, outcome: "not a word", signals: [])
        #expect(problems.outcomes.map(\.element) == [.settingsButton, .searchField])
        #expect(problems.outcomes[0].signals == ["label", "popup"])
        #expect(problems.outcomes[1].outcome == "found")
        #expect(problems.outcomes[1].signals.count == ProblemsInteractor.maxSignals)
        // Element outcomes alone are nothing to report.
        #expect(!problems.hasSomethingToReport)
    }

    @Test func theLastFewCrashesAreKept() {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        problems.crashed([])
        #expect(!problems.hasSomethingToReport)
        let crashes = (1...5).map { CrashSummary(appVersion: "\($0)", exception: nil, reason: nil, frames: []) }
        problems.crashed(Array(crashes.prefix(2)))
        problems.crashed(Array(crashes.suffix(3)))
        #expect(problems.crashes.map(\.appVersion) == ["3", "4", "5"])
        #expect(problems.hasSomethingToReport)
    }

    @Test func reportingStartsOverButKeepsWhatThePageLooksLike() throws {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        problems.actionFailed(.focusSearch, reason: "notFound")
        problems.crashed([CrashSummary(appVersion: "1", exception: nil, reason: nil, frames: [])])
        problems.located(.searchField, outcome: "none", signals: [])
        let url = problems.report(about: about)
        let body = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "details" }?.value)
        #expect(
            body.contains("focusSearch: notFound") && body.contains("searchField: none") && body.contains("**Crash**"))
        #expect(problems.failures.isEmpty && problems.crashes.isEmpty)
        #expect(problems.outcomes.count == 1)
    }

    @Test func dismissingClearsWhatWentWrong() {
        let problems = ProblemsInteractor(store: FakeProblemReportStore(), version: "0.9.3")
        problems.actionFailed(.readingPane, reason: "notFound")
        problems.dismiss()
        #expect(!problems.hasSomethingToReport)
    }
}

@MainActor
struct HandledProblemsTests {
    @Test func aProblemReportedOrDismissedIsntOfferedAgainInThisVersion() {
        let store = FakeProblemReportStore()
        let first = ProblemsInteractor(store: store, version: "1.0")
        first.actionFailed(.selectAll, reason: "notFound")
        first.dismiss()
        #expect(store.saved.version == "1.0" && store.saved.signatures == ["selectAll: notFound"])
        // Next launch, same version: the same failure isn't offered, another one is.
        let second = ProblemsInteractor(store: store, version: "1.0")
        second.actionFailed(.selectAll, reason: "notFound")
        #expect(!second.hasSomethingToReport && second.newFailures.isEmpty)
        // It still goes into a report from the Help menu.
        #expect(second.failures.count == 1)
        second.actionFailed(.turnPage, reason: "noNewPage")
        #expect(second.hasSomethingToReport && second.newFailures.map(\.action) == [.turnPage])
        _ = second.report(about: AppAbout(version: "1.0", build: "1", system: "macOS"))
        #expect(store.saved.signatures == ["selectAll: notFound", "turnPage: noNewPage"])
    }

    @Test func aNewVersionOffersEverythingAgain() {
        let store = FakeProblemReportStore(version: "1.0", signatures: ["selectAll: notFound"])
        let problems = ProblemsInteractor(store: store, version: "1.1")
        problems.actionFailed(.selectAll, reason: "notFound")
        #expect(problems.hasSomethingToReport)
    }

    @Test func nothingNewIsNotSavedAgain() {
        let store = FakeProblemReportStore()
        let problems = ProblemsInteractor(store: store, version: "1.0")
        problems.dismiss()
        problems.crashed([CrashSummary(appVersion: "1", exception: nil, reason: nil, frames: [])])
        problems.dismiss()
        #expect(store.saves == 0)
    }
}
