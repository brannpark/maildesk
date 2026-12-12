import Combine
import Foundation

/// What went wrong this run, for a problem report the user may send: actions in Gmail's page
/// that didn't work (likely Gmail changed), what the locator last said about each element, and
/// crashes macOS told about. Kept in memory; reporting or dismissing starts over, and the
/// problems reported or dismissed are remembered (by signature) so they aren't offered again
/// until the app's version changes. They still go into a report made from the Help menu.
@MainActor
public final class ProblemsInteractor: ObservableObject {
    @Published public private(set) var failures: [ActionFailure] = []
    @Published public private(set) var crashes: [CrashSummary] = []
    /// The last outcome per element, in `PageElement`'s order.
    public private(set) var outcomes: [ElementOutcome] = []

    static let maxFailures = 20
    static let maxCrashes = 3
    static let maxWord = 30
    static let maxSignals = 12

    private let store: ProblemReportStore
    private let version: String
    /// Signatures reported or dismissed in this version.
    private var handled: Set<String>

    public init(store: ProblemReportStore, version: String) {
        self.store = store
        self.version = version
        let saved = store.handledProblems()
        handled = saved.version == version ? saved.signatures : []
    }

    /// Failures not reported or dismissed before (in this version).
    public var newFailures: [ActionFailure] { failures.filter { !handled.contains($0.signature) } }

    public var hasSomethingToReport: Bool { !newFailures.isEmpty || !crashes.isEmpty }

    /// An action didn't work. The reason is a word of the page script's (ASCII letters); anything
    /// else is "unknown". The same action and reason again only counts up.
    public func actionFailed(_ action: PageAction, reason: String) {
        let reason = Self.isWord(reason) ? reason : "unknown"
        if let index = failures.firstIndex(where: { $0.action == action && $0.reason == reason }) {
            failures[index].count += 1
        } else if failures.count < Self.maxFailures {
            failures.append(ActionFailure(action: action, reason: reason))
        }
    }

    /// What the locator said about an element; words that aren't the script's are dropped.
    public func located(_ element: PageElement, outcome: String, signals: [String]) {
        guard Self.isWord(outcome) else { return }
        let entry = ElementOutcome(element: element, outcome: outcome,
                                   signals: Array(signals.filter(Self.isWord).prefix(Self.maxSignals)))
        outcomes.removeAll { $0.element == element }
        outcomes.append(entry)
        let order = PageElement.allCases
        outcomes.sort { order.firstIndex(of: $0.element)! < order.firstIndex(of: $1.element)! }
    }

    /// Crashes macOS described since the last launch; the last few are kept.
    public func crashed(_ summaries: [CrashSummary]) {
        guard !summaries.isEmpty else { return }
        crashes = Array((crashes + summaries).suffix(Self.maxCrashes))
    }

    /// The report as a new GitHub issue, then a fresh start.
    public func report(about: AppAbout) -> URL {
        let url = ProblemReport.url(failures: failures, outcomes: outcomes, crashes: crashes, about: about)
        dismiss()
        return url
    }

    /// Nothing to report any more (the element outcomes stay: they describe the page). These
    /// problems aren't offered again in this version.
    public func dismiss() {
        let seen = handled.union(failures.map(\.signature))
        if seen != handled {
            handled = seen
            store.saveHandledProblems(version: version, signatures: seen)
        }
        failures = []
        crashes = []
    }

    static func isWord(_ text: String) -> Bool {
        (1...maxWord).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isLetter }
    }
}
