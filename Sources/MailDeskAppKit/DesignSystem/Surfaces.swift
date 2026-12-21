import SwiftUI

extension View {
    /// A card: `fill` (a `Palette` surface) in a rounded shape, edged, with a shadow of the
    /// shape (not of the content: a shadow of web views as tall as their mail was worked out
    /// again on every frame of an animation). The content is clipped to the shape.
    public func dsCard(
        _ fill: Color = Palette.surface, cornerRadius: CGFloat = 12, shadow: DSShadow = .low
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return background(fill)
            .clipShape(shape)
            .background(
                shape.fill(fill).shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
            )
            .overlay(shape.strokeBorder(Palette.edge))
    }

    /// A bar of controls along a screen's edge: `Palette.bar`, with an edge line on its side
    /// toward the content.
    public func dsBar(edge: VerticalEdge = .top) -> some View {
        background(Palette.bar)
            .overlay(alignment: edge == .top ? .top : .bottom) {
                Rectangle().fill(Palette.edge).frame(height: 1)
            }
    }

    /// A small panel floating over a screen (a toast, an undo offer).
    public func dsFloating(cornerRadius: CGFloat = 12) -> some View {
        dsCard(Palette.raised, cornerRadius: cornerRadius, shadow: .high)
    }
}

/// How far a card stands off what is under it.
public struct DSShadow: Sendable {
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    public init(opacity: Double, radius: CGFloat, y: CGFloat) {
        self.opacity = opacity
        self.radius = radius
        self.y = y
    }

    public static let none = DSShadow(opacity: 0, radius: 0, y: 0)
    public static let low = DSShadow(opacity: 0.08, radius: 6, y: 3)
    public static let high = DSShadow(opacity: 0.18, radius: 14, y: 4)
}
