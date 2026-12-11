import SwiftUI

/// Whether an account's Gmail page is still on its way, for the cover shown meanwhile.
///
/// Gmail's page is blank and then shows its own loading screen for a few seconds; the window
/// shows MailDesk's own instead, until Gmail's mail list is on screen.
@MainActor
final class PageLoading: ObservableObject {
    @Published private(set) var isLoading = false
    private var shownAt = Date.distantPast
    private var pending: Task<Void, Never>?

    /// Shorter than this, the cover would only flash.
    private static let minimumShown: TimeInterval = 0.8

    func start() {
        pending?.cancel()
        if !isLoading {
            isLoading = true
            shownAt = .now
        }
        // Whatever happens to the page, it doesn't stay covered.
        finish(after: 20)
    }

    /// The page is ready (or won't be): uncover it, once it has been covered long enough.
    func finish(after delay: TimeInterval = 0) {
        guard isLoading else { return }
        pending?.cancel()
        let wait = max(delay, Self.minimumShown - Date.now.timeIntervalSince(shownAt))
        guard wait > 0 else {
            pending = nil
            isLoading = false
            return
        }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.isLoading = false
        }
    }
}

/// Covers the selected account's page while it loads.
struct PageLoadingCover: View {
    @ObservedObject var loading: PageLoading

    var body: some View {
        ZStack {
            if loading.isLoading {
                LoadingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: loading.isLoading)
        .allowsHitTesting(loading.isLoading)
    }
}

struct LoadingView: View {
    var body: some View {
        ZStack {
            Color(nsColor: .textBackgroundColor)
            Spinner()
                .frame(width: 40, height: 40)
        }
        .accessibilityElement()
        .accessibilityLabel("Loading Gmail")
    }
}

/// A circular spinner in the icon's four colours: the arc grows and shrinks while it turns, and
/// takes the next colour each time round.
struct Spinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let colors: [Color] = [
        Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255),
        Color(red: 0xEA / 255, green: 0x43 / 255, blue: 0x35 / 255),
        Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0x04 / 255),
        Color(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255),
    ]
    /// One grow-and-shrink, in seconds.
    private static let period = 1.333
    /// Largest share of the circle the arc covers.
    private static let reach = 0.75

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            Canvas { canvas, size in
                let line = size.width * 0.1
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2)
                let style = StrokeStyle(lineWidth: line, lineCap: .round)
                if reduceMotion {
                    // Still: the four colours as quarters.
                    for (i, color) in Self.colors.enumerated() {
                        canvas.stroke(arc(in: rect, from: Double(i) / 4 + 0.03, to: Double(i + 1) / 4 - 0.03),
                                      with: .color(color), style: style)
                    }
                    return
                }
                let t = context.date.timeIntervalSinceReferenceDate
                let cycle = (t / Self.period).rounded(.down)
                let p = t / Self.period - cycle
                // The head runs ahead in the first half, the tail catches up in the second.
                let head = ease(min(p * 2, 1)) * Self.reach
                let tail = ease(max(p * 2 - 1, 0)) * Self.reach
                // Each round starts where the last one's tail stopped, and the whole turns slowly.
                let base = cycle * Self.reach + t * 0.35
                let color = Self.colors[Int(cycle.truncatingRemainder(dividingBy: 4))]
                canvas.stroke(arc(in: rect, from: base + tail, to: base + head + 0.02),
                              with: .color(color), style: style)
            }
        }
    }

    /// An arc from one turn fraction to another, clockwise from the top.
    private func arc(in rect: CGRect, from start: Double, to end: Double) -> Path {
        var path = Path()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                    startAngle: .degrees(start * 360 - 90), endAngle: .degrees(end * 360 - 90),
                    clockwise: false)
        return path
    }

    private func ease(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
}
