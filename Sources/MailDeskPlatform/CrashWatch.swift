import Foundation
import MailDeskData
import MailDeskDomain
import MetricKit

/// Crashes of MailDesk, as macOS describes them through MetricKit at a later launch, for a
/// problem report. Nothing is sent anywhere: the summaries wait for the user to report them.
@MainActor
public final class CrashWatch: NSObject, MXMetricManagerSubscriber {
    private let problems: ProblemsInteractor

    public init(problems: ProblemsInteractor) {
        self.problems = problems
        super.init()
    }

    public func start() {
        MXMetricManager.shared.add(self)
    }

    // Delivered on a background queue.
    nonisolated public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let summaries = payloads.flatMap { CrashDiagnostics.summaries(from: $0.jsonRepresentation()) }
        guard !summaries.isEmpty else { return }
        Task { @MainActor [weak self] in self?.problems.crashed(summaries) }
    }
}

/// This build and macOS, for a problem report.
public enum AboutTheApp {
    public static func current(bundle: Bundle = .main) -> AppAbout {
        let info = bundle.infoDictionary ?? [:]
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return AppAbout(version: info["CFBundleShortVersionString"] as? String ?? "unknown",
                        build: info["CFBundleVersion"] as? String ?? "unknown",
                        system: "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
    }
}
