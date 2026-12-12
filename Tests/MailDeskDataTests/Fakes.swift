import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

// Test doubles for the Data layer: a scratch UserDefaults suite, an HTTP fake and a log recorder.

// MARK: UserDefaults

/// Runs `body` with a UserDefaults suite of its own, deleted afterwards, so tests never touch
/// the app's defaults or each other's.
@MainActor
func withScratchDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let name = "test-\(UUID())"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

// MARK: HTTP

struct FakeNetworkError: Error {}

/// Answers every request with what `respond` returns and records the requests. No network.
final class FakeHTTP: HTTPFetching, @unchecked Sendable {
    typealias Responder = @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let respond: Responder

    init(_ respond: @escaping Responder) {
        self.respond = respond
    }

    /// A fake that always gives `body` with `status`, as if it came from `url`.
    convenience init(
        status: Int = 200, body: Data, url: URL = URL(string: "https://mail.google.com/mail/u/0/feed/atom")!
    ) {
        self.init { _ in
            (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    var requests: [URLRequest] {
        lock.withLock { recorded }
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        return try respond(request)
    }
}

// MARK: Log

@MainActor
final class RecordingLog: EventLog {
    private(set) var notes: [String] = []

    func note(_ message: String) {
        notes.append(message)
    }
}

// MARK: Arguments

/// Any value as a test argument (`Any` isn't Sendable), with a readable label.
struct Raw: @unchecked Sendable, CustomTestStringConvertible {
    let value: Any?
    let label: String

    init(_ value: Any?, _ label: String) {
        self.value = value
        self.label = label
    }

    var testDescription: String { label }
}
