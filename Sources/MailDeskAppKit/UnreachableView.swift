import SwiftUI

/// The selected account's page couldn't reach Gmail (no connection): said plainly, instead of a
/// blank page. MailDesk tries again by itself when the Mac is back online.
struct UnreachableView: View {
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Can't Reach Gmail", systemImage: "wifi.slash")
        } description: {
            Text("Check your internet connection. MailDesk tries again when it's back.")
        } actions: {
            Button("Try Again", action: retry).buttonStyle(.dsPrimary)
        }
    }
}
