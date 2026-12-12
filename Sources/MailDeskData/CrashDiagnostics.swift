import Foundation
import MailDeskDomain

/// MetricKit's crash diagnostics (`MXDiagnosticPayload.jsonRepresentation()`) as summaries for
/// a problem report. Read as far as they make sense: missing or odd fields are left out, never
/// a crash of their own.
public enum CrashDiagnostics {
    public static func summaries(from json: Data) -> [CrashSummary] {
        guard let payload = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let crashes = payload["crashDiagnostics"] as? [Any] else { return [] }
        return crashes.compactMap { $0 as? [String: Any] }.prefix(CrashSummaryLimit.perPayload).map(summary)
    }

    static func summary(_ crash: [String: Any]) -> CrashSummary {
        let meta = crash["diagnosticMetaData"] as? [String: Any] ?? [:]
        let version = [string(meta["appVersion"]), string(meta["appBuildVersion"]).map { "(\($0))" }]
            .compactMap { $0 }.joined(separator: " ")
        var exception: [String] = []
        if let type = int(meta["exceptionType"]) { exception.append(exceptionNames[type] ?? "exception \(type)") }
        if let code = int(meta["exceptionCode"]) { exception.append("code \(code)") }
        if let signal = int(meta["signal"]) { exception.append(signalNames[signal] ?? "signal \(signal)") }
        return CrashSummary(appVersion: version, exception: exception.joined(separator: ", "),
                            reason: string(meta["terminationReason"]), frames: frames(crash["callStackTree"]))
    }

    /// The crashed thread's frames, innermost first: "binary + offset".
    static func frames(_ tree: Any?) -> [String] {
        guard let stacks = (tree as? [String: Any])?["callStacks"] as? [Any] else { return [] }
        let threads = stacks.compactMap { $0 as? [String: Any] }
        guard let crashed = threads.first(where: { $0["threadAttributed"] as? Bool == true }) ?? threads.first,
              var frame = (crashed["callStackRootFrames"] as? [Any])?.first as? [String: Any] else { return [] }
        var lines: [String] = []
        // Each frame's caller is its first sub-frame.
        while lines.count < CrashSummaryLimit.frames {
            let binary = string(frame["binaryName"]) ?? "?"
            let offset = int(frame["offsetIntoBinaryTextSegment"]).map { " + \($0)" } ?? ""
            lines.append(binary + offset)
            guard let next = (frame["subFrames"] as? [Any])?.first as? [String: Any] else { break }
            frame = next
        }
        return lines
    }

    static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let double = number.doubleValue
            return double.isFinite && abs(double) < 1e15 ? Int(double) : nil
        }
        return nil
    }

    static let exceptionNames = [1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC",
                                 5: "EXC_SOFTWARE", 6: "EXC_BREAKPOINT", 10: "EXC_CRASH", 11: "EXC_RESOURCE",
                                 12: "EXC_GUARD"]
    static let signalNames = [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL",
                              10: "SIGBUS", 11: "SIGSEGV", 13: "SIGPIPE", 15: "SIGTERM"]
}

enum CrashSummaryLimit {
    static let perPayload = 3
    static let frames = 12
}
