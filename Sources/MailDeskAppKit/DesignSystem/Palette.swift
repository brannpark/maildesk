import AppKit
import SwiftUI

/// MailDesk's colours for its own surfaces (not Gmail's page, which has its own theme), in a
/// light and a dark form each. The system's semantic colours alone left dark mode black on
/// black: cards, bars and buttons the same shade, set apart only by grey hairlines, their grey
/// text faint. Here each layer is a step lighter than the one under it in dark mode, edges are
/// light, and text is brighter than the system's.
///
/// The main colour is black and white (dark on light, light on dark), not an accent: it sits
/// beside mail and the accounts' colours without clashing with either.
public enum Palette {
    // MARK: Surfaces, from the back

    /// Behind everything else of a screen (behind cards).
    public static let backdrop = grey(light: 0.94, dark: 0.07)
    /// A card, a panel: the first layer on the backdrop.
    public static let surface = grey(light: 1, dark: 0.15)
    /// Something within a surface (a message in a card), a step up.
    public static let raised = grey(light: 1, dark: 0.21)
    /// A bar of controls at a screen's edge.
    public static let bar = grey(light: 0.98, dark: 0.12)
    /// A secondary button's fill: a step off what it stands on.
    public static let control = grey(light: 1, dark: 0.25)
    /// A quiet button's fill while pressed or hovered.
    public static let controlHighlight = dynamic(
        light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.1))
    /// The edge of a surface or control.
    public static let edge = dynamic(light: NSColor(white: 0, alpha: 0.12), dark: NSColor(white: 1, alpha: 0.13))
    /// Laid over what is set back (a card beside the one in front).
    public static let dim = dynamic(light: NSColor(white: 0.94, alpha: 0.45), dark: NSColor(white: 0.07, alpha: 0.45))

    // MARK: Text

    public static let text = dynamic(light: NSColor(white: 0, alpha: 0.88), dark: NSColor(white: 1, alpha: 0.93))
    public static let secondaryText = dynamic(
        light: NSColor(white: 0, alpha: 0.6), dark: NSColor(white: 1, alpha: 0.68))
    public static let tertiaryText = dynamic(
        light: NSColor(white: 0, alpha: 0.42), dark: NSColor(white: 1, alpha: 0.48))

    // MARK: Emphasis

    /// The main button, a selection: dark on light, light on dark.
    public static let primary = grey(light: 0.13, dark: 0.93)
    /// The ring around what has the keyboard (or what Return presses): `primary`'s tone, so it
    /// shows in both themes without the accent colour.
    public static let focus = dynamic(light: NSColor(white: 0.13, alpha: 0.55), dark: NSColor(white: 0.93, alpha: 0.6))
    /// Text and icons on `primary`.
    public static let onPrimary = grey(light: 1, dark: 0.08)
    /// Deleting, a failure.
    public static let danger = dynamic(
        light: NSColor(srgbRed: 0.84, green: 0.19, blue: 0.16, alpha: 1),
        dark: NSColor(srgbRed: 1, green: 0.42, blue: 0.38, alpha: 1))
    /// Done, joined.
    public static let success = dynamic(
        light: NSColor(srgbRed: 0.14, green: 0.6, blue: 0.27, alpha: 1),
        dark: NSColor(srgbRed: 0.35, green: 0.82, blue: 0.45, alpha: 1))
    /// Needs attention (a setting off).
    public static let warning = dynamic(
        light: NSColor(srgbRed: 0.85, green: 0.5, blue: 0.05, alpha: 1),
        dark: NSColor(srgbRed: 1, green: 0.7, blue: 0.25, alpha: 1))

    // MARK: Making them

    static func grey(light: CGFloat, dark: CGFloat) -> Color {
        dynamic(light: NSColor(white: light, alpha: 1), dark: NSColor(white: dark, alpha: 1))
    }

    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { isDark($0) ? dark : light })
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
