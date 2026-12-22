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
            DSSpinner(.large)
        }
        .accessibilityElement()
        .accessibilityLabel("Loading Gmail")
    }
}
