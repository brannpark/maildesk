import Combine
import Foundation

/// Whether an account's Gmail page is still on its way, for the cover shown meanwhile.
///
/// Gmail's page is blank and then shows its own loading screen for a few seconds; the window
/// shows MailDesk's own instead, until Gmail's mail list is drawn.
@MainActor
public final class PageLoading: ObservableObject {
    @Published public private(set) var isLoading = false

    /// Shorter than this, the cover would only flash.
    public static let minimumShown: TimeInterval = 0.8
    /// Whatever happens to the page, it doesn't stay covered longer.
    public static let timeout: TimeInterval = 20
    /// Gmail's menu probe saw the mail list: Gmail finishes drawing it in about this long.
    public static let afterDrawn: TimeInterval = 1
    /// The page script saw the mail list's rows and the frame after them: only a moment more.
    public static let afterListDrawn: TimeInterval = 0.1
    /// Without the probe (the menu stays in the page) the address in the title is the sign, a
    /// little before the list is drawn.
    public static let afterTitle: TimeInterval = 3

    private let clock: Clock
    private var shownAt = Date.distantPast
    private var pending: Task<Void, Never>?
    /// When the pending uncovering is due.
    private var deadline = Date.distantFuture

    public init(clock: Clock) {
        self.clock = clock
    }

    public func start() {
        pending?.cancel()
        pending = nil
        if !isLoading {
            isLoading = true
            shownAt = clock.now
        }
        finish(after: Self.timeout)
    }

    /// The page is ready (or won't be): uncover it after `delay`, and not before it has been
    /// covered for `minimumShown`. The page's signs come in any order, so the earliest due
    /// wins: a later call only brings the uncovering forward. Negative delays are 0, longer
    /// ones than `timeout` are cut to it.
    public func finish(after delay: TimeInterval = 0) {
        guard isLoading else { return }
        // NaN counts as 0, and no delay keeps the page covered past the timeout.
        let delay = delay.isNaN ? 0 : min(delay, Self.timeout)
        // A clock set back doesn't stretch the minimum.
        let shown = max(clock.now.timeIntervalSince(shownAt), 0)
        let wait = max(delay, Self.minimumShown - shown, 0)
        let due = clock.now.addingTimeInterval(wait)
        if pending != nil, due >= deadline { return }
        pending?.cancel()
        guard wait > 0 else {
            pending = nil
            isLoading = false
            return
        }
        deadline = due
        pending = Task { [weak self, clock] in
            do {
                try await clock.sleep(for: wait)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.isLoading = false
        }
    }
}
