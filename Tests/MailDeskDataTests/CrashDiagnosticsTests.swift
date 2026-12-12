import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

struct CrashDiagnosticsTests {
    private func json(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

    private func frame(_ binary: Any, _ offset: Any, sub: [Any]? = nil) -> [String: Any] {
        var frame: [String: Any] = ["binaryName": binary, "offsetIntoBinaryTextSegment": offset, "sampleCount": 1]
        if let sub { frame["subFrames"] = sub }
        return frame
    }

    @Test func aCrashIsSummarized() throws {
        let crashed: [String: Any] = [
            "threadAttributed": true,
            "callStackRootFrames": [frame("MailDesk", 1200, sub: [frame("SwiftUI", 88, sub: [frame("AppKit", 7)])])],
        ]
        let other: [String: Any] = [
            "threadAttributed": false, "callStackRootFrames": [frame("libsystem_kernel.dylib", 5)],
        ]
        let payload: [String: Any] = [
            "crashDiagnostics": [
                [
                    "diagnosticMetaData": [
                        "appVersion": "0.9.3", "appBuildVersion": "5", "exceptionType": 1, "exceptionCode": 0,
                        "signal": 11,
                        "terminationReason":
                            "Namespace SIGNAL, Code 11 Segmentation fault: 11 at /Users/someone/Library/x",
                    ],
                    "callStackTree": ["callStackPerThread": true, "callStacks": [other, crashed]],
                ]
            ]
        ]
        let summaries = CrashDiagnostics.summaries(from: try json(payload))
        #expect(
            summaries == [
                CrashSummary(
                    appVersion: "0.9.3 (5)", exception: "EXC_BAD_ACCESS, code 0, SIGSEGV",
                    reason: "Namespace SIGNAL, Code 11 Segmentation fault: 11 at ~/Library/x",
                    frames: ["MailDesk + 1200", "SwiftUI + 88", "AppKit + 7"])
            ])
    }

    @Test func unknownNumbersAreNamedByNumber() throws {
        let payload: [String: Any] = [
            "crashDiagnostics": [["diagnosticMetaData": ["exceptionType": 99, "signal": 31]]]
        ]
        let summary = try #require(CrashDiagnostics.summaries(from: try json(payload)).first)
        #expect(summary.exception == "exception 99, signal 31")
        #expect(summary.appVersion == "unknown")
        #expect(summary.frames.isEmpty)
    }

    @Test func withoutAnAttributedThreadTheFirstIsTaken() throws {
        let payload: [String: Any] = [
            "crashDiagnostics": [
                [
                    "callStackTree": [
                        "callStacks": [
                            ["callStackRootFrames": [frame("First", 1)]], ["callStackRootFrames": [frame("Second", 2)]],
                        ]
                    ]
                ]
            ]
        ]
        #expect(CrashDiagnostics.summaries(from: try json(payload)).first?.frames == ["First + 1"])
    }

    @Test func deepStacksAreCut() throws {
        var deepest = frame("Bottom", 0)
        for level in 1...40 { deepest = frame("F\(level)", level, sub: [deepest]) }
        let payload: [String: Any] = [
            "crashDiagnostics": [["callStackTree": ["callStacks": [["callStackRootFrames": [deepest]]]]]]
        ]
        let frames = try #require(CrashDiagnostics.summaries(from: try json(payload)).first).frames
        #expect(frames.count == CrashSummaryLimit.frames)
        #expect(frames.first == "F40 + 40")
    }

    @Test func oddFieldsAreLeftOut() throws {
        let payload: [String: Any] = [
            "crashDiagnostics": [
                [
                    "diagnosticMetaData": [
                        "appVersion": "  ", "exceptionType": "1", "signal": true, "exceptionCode": 1e300,
                        "terminationReason": 4,
                    ],
                    "callStackTree": ["callStacks": [["callStackRootFrames": [frame(3, "x")]]]],
                ],
                "not a crash",
                ["callStackTree": ["callStacks": "none"]],
                ["callStackTree": ["callStacks": [["callStackRootFrames": []]]]],
            ]
        ]
        let summaries = CrashDiagnostics.summaries(from: try json(payload))
        #expect(summaries.count == 3)
        #expect(summaries[0] == CrashSummary(appVersion: nil, exception: nil, reason: nil, frames: ["?"]))
        #expect(summaries[1].frames.isEmpty && summaries[2].frames.isEmpty)
    }

    @Test func onlyAFewCrashesPerPayload() throws {
        let payload: [String: Any] = [
            "crashDiagnostics": Array(repeating: ["diagnosticMetaData": ["signal": 6]], count: 10)
        ]
        #expect(CrashDiagnostics.summaries(from: try json(payload)).count == CrashSummaryLimit.perPayload)
    }

    @Test(arguments: [
        Data(), Data("not json".utf8), Data("[1, 2]".utf8), Data(#"{"crashDiagnostics": 3}"#.utf8),
        Data(#"{"cpuExceptionDiagnostics": []}"#.utf8),
    ])
    func whatIsNoCrashGivesNothing(data: Data) {
        #expect(CrashDiagnostics.summaries(from: data).isEmpty)
    }
}
