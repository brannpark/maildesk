import Foundation

/// The app and the system it runs on, for a problem report.
public struct AppAbout: Equatable, Sendable {
    public let version: String
    public let build: String
    public let system: String

    public init(version: String, build: String, system: String) {
        self.version = version
        self.build = build
        self.system = system
    }
}

/// A problem report, as a new GitHub issue the user reads (and may change) in the browser
/// before sending: nothing leaves the Mac unless they submit it. It holds what MailDesk knows
/// about the page's elements and its own crashes, never accounts, addresses, folder names or
/// mail. It uses the repository's problem report form (`.github/ISSUE_TEMPLATE/`), which labels
/// it and asks to look for an open report first: when Gmail changes, everyone's MailDesk fails
/// the same way, and the same problem gets the same title.
public enum ProblemReport {
    public static let newIssue = URL(string: "https://github.com/brannpark/maildesk/issues/new")!
    /// The form's file and the id of its field MailDesk fills in.
    static let template = "problem-report.yml"
    static let detailsField = "details"
    /// GitHub refuses very long addresses; the details are cut to this many characters.
    static let maxBody = 6000
    static let maxTitle = 120

    /// `[report] selectAll: notFound, turnPage: noNewPage · 0.9.4`: what failed, sorted, and
    /// the version, so reports of the same problem match.
    public static func title(failures: [ActionFailure], crashes: [CrashSummary], about: AppAbout) -> String {
        let what: String
        if let crash = crashes.last {
            what = "crash: \(crash.exception)"
        } else if !failures.isEmpty {
            what = Set(failures.map(\.signature)).sorted().joined(separator: ", ")
        } else {
            what = "other"
        }
        let title = "[report] \(what) · \(about.version)"
        return title.count <= maxTitle ? title : String(title.prefix(maxTitle - 1)) + "…"
    }

    /// The form's details field: version, what failed, the page's elements, crashes.
    public static func body(
        failures: [ActionFailure], outcomes: [ElementOutcome], crashes: [CrashSummary],
        about: AppAbout
    ) -> String {
        var lines = ["**MailDesk** \(about.version) (\(about.build)), \(about.system)"]
        if !failures.isEmpty {
            lines += ["", "**Didn't work**"]
            lines += failures.map { "- \($0.action.rawValue): \($0.reason)" + ($0.count > 1 ? " (\($0.count)×)" : "") }
        }
        if !outcomes.isEmpty {
            lines += ["", "**Gmail's page elements, last seen**"]
            lines += outcomes.map {
                "- \($0.element.rawValue): \($0.outcome)"
                    + ($0.signals.isEmpty ? "" : " by " + $0.signals.joined(separator: ", "))
            }
        }
        for crash in crashes {
            lines += ["", "**Crash** in \(crash.appVersion): \(crash.exception)"]
            if !crash.reason.isEmpty { lines.append(crash.reason) }
            if !crash.frames.isEmpty { lines += ["```"] + crash.frames + ["```"] }
        }
        return cut(lines.joined(separator: "\n"))
    }

    public static func url(
        failures: [ActionFailure], outcomes: [ElementOutcome], crashes: [CrashSummary],
        about: AppAbout
    ) -> URL {
        var components = URLComponents(url: newIssue, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "template", value: template),
            URLQueryItem(name: "title", value: title(failures: failures, crashes: crashes, about: about)),
            URLQueryItem(
                name: detailsField, value: body(failures: failures, outcomes: outcomes, crashes: crashes, about: about)),
        ]
        return components.url!
    }

    /// Whole lines up to the limit (a cut code block is closed again).
    static func cut(_ text: String) -> String {
        guard text.count > maxBody else { return text }
        var kept: [Substring] = []
        var length = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard length + line.count + 1 <= maxBody - 20 else { break }
            kept.append(line)
            length += line.count + 1
        }
        let fences = kept.filter { $0 == "```" }.count
        return kept.joined(separator: "\n") + (fences % 2 == 1 ? "\n```" : "") + "\n…"
    }
}
