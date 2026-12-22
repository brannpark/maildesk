import MailDeskPresentation
import SwiftUI

/// A screen's loading: a circular spinner in the icon's four colours (the arc's motion is
/// `SpinnerArc`), where a view has nothing to show yet (a page, a list being gathered, the
/// next ones). A spinner beside a control or a line of text (saving, `DSProgressLabel`) stays
/// the system's small one: at that size the changing colours drew more eye than the control.
public struct DSSpinner: View {
    public enum Size: Sendable {
        /// 40 pt: a whole screen or card.
        case large
        /// 24 pt: a part of one.
        case regular

        var side: CGFloat { self == .large ? 40 : 24 }
    }

    let size: Size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ size: Size = .regular) { self.size = size }

    static let colors: [Color] = [
        Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255),
        Color(red: 0xEA / 255, green: 0x43 / 255, blue: 0x35 / 255),
        Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0x04 / 255),
        Color(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255),
    ]

    public var body: some View {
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
        .frame(width: size.side, height: size.side)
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
