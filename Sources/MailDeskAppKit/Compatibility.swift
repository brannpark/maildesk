import SwiftUI

// What macOS 26 draws that the oldest macOS MailDesk runs on (14) doesn't have: the closest
// older look there, so the views keep one code path.
extension View {
    /// Liquid Glass's button on macOS 26, a bordered one before.
    @ViewBuilder func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}
