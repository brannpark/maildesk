import MailDeskPresentation
import SwiftUI

/// Covers the selected account's page while it loads.
struct PageLoadingCover: View {
    @StateObject var model: LoadingCoverViewModel

    var body: some View {
        ZStack {
            if model.isShown {
                LoadingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: model.isShown)
        .allowsHitTesting(model.isShown)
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

/// A circular spinner in the icon's four colours (the arc's motion is `SpinnerArc`).
struct Spinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let colors: [Color] = [
        Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255),
        Color(red: 0xEA / 255, green: 0x43 / 255, blue: 0x35 / 255),
        Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0x04 / 255),
        Color(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255),
    ]

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            Canvas { canvas, size in
                let line = size.width * 0.1
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2)
                let style = StrokeStyle(lineWidth: line, lineCap: .round)
                if reduceMotion {
                    // Still: the four colours as quarters.
                    for (i, color) in Self.colors.enumerated() {
                        canvas.stroke(
                            arc(in: rect, from: Double(i) / 4 + 0.03, to: Double(i + 1) / 4 - 0.03),
                            with: .color(color), style: style)
                    }
                    return
                }
                let arc = SpinnerArc.at(context.date.timeIntervalSinceReferenceDate, colorCount: Self.colors.count)
                canvas.stroke(
                    self.arc(in: rect, from: arc.start, to: arc.end),
                    with: .color(Self.colors[arc.colorIndex]), style: style)
            }
        }
    }

    /// An arc from one turn fraction to another, clockwise from the top.
    private func arc(in rect: CGRect, from start: Double, to end: Double) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
            startAngle: .degrees(start * 360 - 90), endAngle: .degrees(end * 360 - 90),
            clockwise: false)
        return path
    }
}
