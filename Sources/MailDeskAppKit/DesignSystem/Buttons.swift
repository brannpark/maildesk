import SwiftUI

/// MailDesk's buttons, drawn in `Palette`'s colours in both themes (the system's bordered
/// buttons were dark on dark in dark mode, and its prominent one took the accent colour).
///
/// - `primary`: the one action a view leads to (Next, Add Account), filled with `primary`.
/// - `secondary`: other actions beside it, filled a step off what they stand on, edged.
/// - `quiet`: actions that shouldn't draw the eye (in a list, a toolbar-like row); no fill
///   until hovered or pressed.
/// - `destructive`: like `secondary`, its text in `danger`.
public struct DSButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case primary, secondary, quiet, destructive }
    public enum Size: Sendable { case small, regular, large }

    let kind: Kind
    let size: Size
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.dsShowsFocus) private var showsFocus
    @State private var hovered = false

    public init(_ kind: Kind, size: Size = .regular) {
        self.kind = kind
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .labelStyle(DSLabelStyle())
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .frame(minHeight: minHeight)
            .background(Capsule().fill(fill(pressed: configuration.isPressed)))
            .overlay(Capsule().strokeBorder(kind == .secondary || kind == .destructive ? Palette.edge : .clear))
            .contentShape(Capsule())
            .dsFocusRing(Capsule(), visible: isEnabled && (isFocused || showsFocus))
            .opacity(isEnabled ? (configuration.isPressed && kind == .primary ? 0.8 : 1) : 0.4)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var foreground: Color {
        switch kind {
        case .primary: Palette.onPrimary
        case .secondary, .quiet: Palette.text
        case .destructive: Palette.danger
        }
    }

    private func fill(pressed: Bool) -> Color {
        switch kind {
        case .primary: Palette.primary
        case .secondary, .destructive: pressed ? Palette.raised : Palette.control
        case .quiet: (pressed || (hovered && isEnabled)) ? Palette.controlHighlight : .clear
        }
    }

    private var font: Font {
        let weight: Font.Weight = kind == .primary ? .semibold : .medium
        return switch size {
        case .small: .callout.weight(weight)
        case .regular: .body.weight(weight)
        case .large: .title3.weight(weight)
        }
    }

    private var horizontal: CGFloat {
        switch size {
        case .small: 10
        case .regular: 14
        case .large: 20
        }
    }

    private var vertical: CGFloat {
        switch size {
        case .small: 4
        case .regular: 7
        case .large: 10
        }
    }

    private var minHeight: CGFloat {
        switch size {
        case .small: 24
        case .regular: 32
        case .large: 42
        }
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    public static var dsPrimary: DSButtonStyle { DSButtonStyle(.primary) }
    public static var dsSecondary: DSButtonStyle { DSButtonStyle(.secondary) }
    public static var dsQuiet: DSButtonStyle { DSButtonStyle(.quiet) }
    public static var dsDestructive: DSButtonStyle { DSButtonStyle(.destructive) }
    public static func ds(_ kind: DSButtonStyle.Kind, size: DSButtonStyle.Size = .regular) -> DSButtonStyle {
        DSButtonStyle(kind, size: size)
    }
}

/// A round button holding one icon (‹ › at a screen's sides): a raised circle, edged.
public struct DSIconButtonStyle: ButtonStyle {
    let diameter: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.dsShowsFocus) private var showsFocus

    public init(diameter: CGFloat = 40) { self.diameter = diameter }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: diameter * 0.4, weight: .semibold))
            .foregroundStyle(Palette.text)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(configuration.isPressed ? Palette.raised : Palette.control))
            .overlay(Circle().strokeBorder(Palette.edge))
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            .contentShape(Circle())
            .dsFocusRing(Circle(), visible: isEnabled && (isFocused || showsFocus))
            .opacity(isEnabled ? 1 : 0.3)
    }
}

extension ButtonStyle where Self == DSIconButtonStyle {
    public static var dsIcon: DSIconButtonStyle { DSIconButtonStyle() }
}

/// A label's icon a little apart from its title, in the same colour.
struct DSLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

/// A button's title with its key beside it, dimmed ("Next J →"), for screens worked by keys.
public struct DSKeyLabel: View {
    let title: LocalizedStringKey
    let key: String
    let leading: Bool

    /// - Parameter leading: the key before the title (a move back).
    public init(_ title: LocalizedStringKey, key: String, leading: Bool = false) {
        self.title = title
        self.key = key
        self.leading = leading
    }

    public var body: some View {
        HStack(spacing: 6) {
            if leading { keyText }
            Text(title)
            if !leading { keyText }
        }
    }

    private var keyText: some View {
        Text(verbatim: key).font(.callout.monospaced()).opacity(0.6)
    }
}

// MARK: Focus

extension EnvironmentValues {
    /// Draw the design system's buttons as focused although the keyboard isn't on them: the
    /// button Return presses on a screen whose keys a monitor takes.
    @Entry public var dsShowsFocus = false
}

extension View {
    /// The button(s) inside are drawn focused while `shows` (see `dsShowsFocus`).
    public func dsShowsFocus(_ shows: Bool = true) -> some View {
        environment(\.dsShowsFocus, shows)
    }

    /// A ring in `Palette.focus` a little outside `shape` (the system's focus ring takes the
    /// accent colour, and on a capsule it was drawn around the frame).
    func dsFocusRing(_ shape: some InsettableShape, visible: Bool) -> some View {
        overlay(shape.inset(by: -3).strokeBorder(Palette.focus, lineWidth: 2).opacity(visible ? 1 : 0))
            .focusEffectDisabled()
            .animation(.easeOut(duration: 0.12), value: visible)
    }
}

// MARK: Progress

/// Work going on in the background, said where the user looks for it (a toolbar's right end):
/// a small spinner and what it does ("Syncing…"), with room inside (macOS 26 puts each toolbar
/// item in a capsule, and text alone touched its ends). Every screen says it this way, while
/// what it shows stays: only a web page (Gmail's) is covered while it loads, as it is blank
/// meanwhile.
public struct DSProgressLabel: View {
    let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) { self.title = title }

    public var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(title).font(.callout).foregroundStyle(Palette.secondaryText)
        }
        .padding(.horizontal, 10)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
