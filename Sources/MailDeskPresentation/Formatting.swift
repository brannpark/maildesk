import Foundation
import MailDeskDomain

// How domain values look on screen, kept out of the SwiftUI views so it can be tested.
// Icons are SF Symbol names.

extension ReadingPane {
    public var title: String {
        switch self {
        case .nosplit: String(localized: "No Split")
        case .vertical: String(localized: "Right of Inbox")
        case .horizontal: String(localized: "Below Inbox")
        }
    }

    public var icon: String {
        switch self {
        case .nosplit: "rectangle"
        case .vertical: "rectangle.split.2x1"
        case .horizontal: "rectangle.split.1x2"
        }
    }
}

extension MailboxEntry {
    public var icon: String {
        switch kind {
        case .system(let folder):
            switch folder {
            case .inbox: "tray"
            case .starred: "star"
            case .snoozed: "clock"
            case .important: "exclamationmark.square"
            case .sent: "paperplane"
            case .scheduled: "calendar.badge.clock"
            case .drafts: "doc"
            case .all: "archivebox"
            case .spam: "xmark.bin"
            case .trash: "trash"
            }
        case .category: "square.grid.2x2"
        case .label: "tag"
        }
    }
}

public enum UnreadText {
    /// A row's count: nothing at 0 (or below), at most "9999+".
    public static func badge(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 9999 ? "9999+" : String(count)
    }

    /// The sidebar header's total, nil at 0.
    public static func total(_ count: Int) -> String? {
        count > 0 ? String(localized: "\(count) unread") : nil
    }
}

/// An account's initial on a coloured disc. The colour comes from the account's id, so it stays
/// the same across launches and renames.
public enum AvatarStyle {
    /// Number of colours the view's palette has.
    public static let paletteSize = 10

    /// Not `hashValue`, which is seeded differently on every launch. In 0..<count; 0 when count
    /// isn't positive.
    public static func colorIndex(for id: UUID, count: Int = paletteSize) -> Int {
        guard count > 0 else { return 0 }
        let sum = id.uuidString.unicodeScalars.reduce(0) { ($0 &* 33) ^ Int($1.value) }
        // The size of the sum, as earlier versions took it (so colours stay), without the trap
        // `abs` has for Int.min.
        return Int(sum.magnitude % UInt(count))
    }

    /// The first letter of the name, upper-cased; "?" for a name without one.
    public static func initial(of name: String) -> String {
        guard let letter = name.trimmingCharacters(in: .whitespacesAndNewlines).first else { return "?" }
        return String(letter).uppercased()
    }
}

/// The loading spinner's arc at a moment: it grows and shrinks while it turns, and takes the
/// next of `colorCount` colours each time round. Turn fractions (1 is a full turn) from the top.
public struct SpinnerArc: Equatable {
    public let start: Double
    public let end: Double
    public let colorIndex: Int

    /// One grow-and-shrink, in seconds.
    public static let period = 1.333
    /// Largest share of the circle the arc covers.
    public static let reach = 0.75
    /// The whole spins this much per second besides.
    public static let spin = 0.35

    /// - Parameter time: seconds on any clock; negative or not finite counts as 0.
    public static func at(_ time: Double, colorCount: Int = 4) -> SpinnerArc {
        let t = time.isFinite ? max(time, 0) : 0
        let cycle = (t / period).rounded(.down)
        let phase = t / period - cycle
        // The head runs ahead in the first half, the tail catches up in the second.
        let head = ease(min(phase * 2, 1)) * reach
        let tail = ease(max(phase * 2 - 1, 0)) * reach
        // Each round starts where the last one's tail stopped.
        let base = cycle * reach + t * spin
        let colors = max(colorCount, 1)
        let index = Int(cycle.truncatingRemainder(dividingBy: Double(colors)))
        return SpinnerArc(start: base + tail, end: base + head + 0.02, colorIndex: index)
    }

    /// Cubic ease in and out on 0…1.
    static func ease(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
}
