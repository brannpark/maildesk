import MailDeskPresentation
import SwiftUI

/// Toolbar "!" shown while notifications aren't fully set up; it explains what to change.
struct NotificationSetupButton: View {
    @ObservedObject var setup: NotificationSetupViewModel
    @State private var showing = false

    var body: some View {
        if setup.needsAttention {
            Button {
                showing.toggle()
            } label: {
                Label("Notifications Need Attention", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
            .help("New mail notifications aren't fully set up")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                NotificationSetupGuide(setup: setup) { showing = false }
            }
        }
    }
}

/// What is missing for new mail notifications, and where to turn it on.
struct NotificationSetupGuide: View {
    @ObservedObject var setup: NotificationSetupViewModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Mail Notifications")
                .font(.headline)
            if setup.systemOff {
                issue(
                    title: "macOS doesn't show MailDesk's notifications",
                    steps:
                        "In System Settings › Notifications › MailDesk, turn on Allow Notifications and choose Banners or Alerts.",
                    button: "Open System Settings"
                ) {
                    setup.openSystemSettings()
                }
            }
            ForEach(setup.gmailOffAccounts) { account in
                issue(
                    title: "Gmail notifications are off for \(account.name)",
                    steps:
                        "New mail shows only as a count, without a notification. In Gmail's Settings › See all settings › General, set Desktop notifications to New mail notifications on, then click Save Changes at the bottom.",
                    button: "Open Gmail Settings"
                ) {
                    close()
                    setup.openGmailSetting(account.id)
                }
            }
            Divider()
            HStack {
                if setup.checking {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Again") {
                    Task { await setup.checkAgain() }
                }
                .buttonStyle(.dsSecondary)
                .disabled(setup.checking)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    private func issue(
        title: LocalizedStringKey, steps: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.semibold)
                Text(steps)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(button, action: action).buttonStyle(.ds(.primary, size: .small))
            }
        }
    }
}
