import MailDeskPresentation
import SwiftUI

/// Toolbar button shown while something didn't work in Gmail's page (likely Gmail changed) or
/// MailDesk crashed last time; it offers to report it.
struct ProblemReportButton: View {
    @ObservedObject var model: ProblemReportViewModel
    @State private var showing = false

    var body: some View {
        if model.isShown {
            Button {
                showing.toggle()
            } label: {
                Label("Something Didn't Work", systemImage: "exclamationmark.bubble")
            }
            .help("Something didn't work: report it")
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                ProblemReportGuide(model: model) { showing = false }
            }
        }
    }
}

/// What went wrong, and the choice to report it or let it be.
struct ProblemReportGuide: View {
    @ObservedObject var model: ProblemReportViewModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Something Didn't Work")
                .font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.lines, id: \.self) { line in
                    Text("• " + line)
                }
            }
            Text(
                "Gmail may have changed. A report helps fix it: it opens as a new GitHub issue in your browser, with MailDesk's version and what it found in Gmail's page, but no accounts, addresses or mail. Nothing is sent until you submit it there."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Dismiss") {
                    model.dismiss()
                    close()
                }
                .buttonStyle(.dsSecondary)
                Button("Report…") {
                    model.report()
                    close()
                }
                .buttonStyle(.dsPrimary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
