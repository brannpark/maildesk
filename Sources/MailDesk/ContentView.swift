import AppKit
import MailDeskDomain
import MailDeskPlatform
import MailDeskPresentation
import SwiftUI
import WebKit

/// The views the window is made of, and the selected account's page.
@MainActor
struct WindowModels {
    let window: MainWindowViewModel
    let sidebar: SidebarViewModel
    let readingPane: ReadingPaneViewModel
    let setup: NotificationSetupViewModel
}

/// Mail-style window: accounts (and the selected account's Gmail folders) on the left, the
/// selected account's Gmail page on the right.
struct ContentView: View {
    let models: WindowModels
    @ObservedObject private var model: MainWindowViewModel
    @State private var columns = NavigationSplitViewVisibility.all

    init(models: WindowModels) {
        self.models = models
        model = models.window
    }

    private var session: WebSession? { model.selectedPage as? WebSession }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            AccountSidebar(model: models.sidebar)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            detail
                .navigationTitle(model.title)
                .toolbar { toolbar }
        }
        // An empty sidebar only repeats the welcome screen's Add Account: fold it away until
        // there is an account, then bring it back.
        .onAppear { if !model.hasAccounts { columns = .detailOnly } }
        .onChange(of: model.hasAccounts) { _, hasAccounts in
            withAnimation { columns = hasAccounts ? .all : .detailOnly }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if !model.hasAccounts {
            WelcomeView { model.addAccount() }
        } else {
            WebViewHost(session: session)
                .overlay {
                    if let session {
                        PageLoadingCover(model: LoadingCoverViewModel(loading: session.loading))
                            .id(session.accountID)
                    }
                }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let session {
                HistoryButtons(model: model, history: session.history)
            }
        }
        // Without accounts these have nothing to act on; the welcome screen says what to do.
        if model.hasAccounts {
            ToolbarItem(placement: .primaryAction) {
                NotificationSetupButton(setup: models.setup)
            }
            ToolbarItem(placement: .primaryAction) {
                ReadingPaneControl(model: models.readingPane)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showQuickSettings()
                } label: {
                    Label("Gmail Quick Settings", systemImage: "gearshape")
                }
                .help("Gmail Quick Settings (density, inbox type, reading pane)")
                .disabled(!model.hasSelectedPage)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.compose()
                } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .help("New Message (⌘N)")
                .disabled(!model.hasSelectedPage)
            }
        }
    }
}

/// Back and forward for the selected account's page, like Safari's.
struct HistoryButtons: View {
    let model: MainWindowViewModel
    @ObservedObject var history: PageHistory

    var body: some View {
        ControlGroup {
            Button {
                model.goBack()
            } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .help("Back (⌘[)")
            .disabled(!history.canGoBack)
            Button {
                model.goForward()
            } label: {
                Label("Forward", systemImage: "chevron.forward")
            }
            .help("Forward (⌘])")
            .disabled(!history.canGoForward)
        }
        .controlGroupStyle(.navigation)
    }
}

/// Gmail's reading pane layout, picked in Gmail's quick settings in view of the user.
struct ReadingPaneControl: View {
    @ObservedObject var model: ReadingPaneViewModel

    var body: some View {
        Picker("Reading Pane", selection: Binding(
            get: { model.current },
            set: { pane in if let pane { Task { await model.apply(pane) } } }
        )) {
            ForEach(ReadingPane.allCases, id: \.self) { pane in
                Label(pane.title, systemImage: pane.icon).tag(Optional(pane))
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("Reading Pane")
        .disabled(!model.isEnabled)
    }
}

/// Mail-style sidebar (see `SidebarViewModel`). Unread counts and the menu are observed here
/// only, so page updates don't re-render the web view column.
struct AccountSidebar: View {
    @ObservedObject var model: SidebarViewModel
    @State private var newName = ""

    var body: some View {
        List(selection: selection) {
            Section {
                ForEach(model.rows) { row in
                    rowView(row)
                }
                .onMove { model.moveRows(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("Accounts")
                    Spacer()
                    if let total = model.totalUnread {
                        Text(total).monospacedDigit()
                    }
                }
                // Sidebar section headers get a leading inset but almost none on the trailing side.
                .padding(.trailing, 10)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button {
                    model.addAccount()
                } label: {
                    Label("Add Account", systemImage: "plus")
                }
                .buttonStyle(.glass)
                .help("Add Account (⇧⌘N)")
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .alert("Rename Account", isPresented: Binding(
            get: { model.renaming != nil },
            set: { shown in if !shown { model.cancelRename() } }
        ), presenting: model.renaming) { rename in
            TextField(rename.placeholder, text: $newName)
            Button("Rename") { model.commitRename(newName) }
            Button("Cancel", role: .cancel) { model.cancelRename() }
        } message: { _ in
            Text("Leave it empty to show the address.")
        }
        .onChange(of: model.renaming) { _, rename in
            if let rename { newName = rename.initialText }
        }
    }

    /// Only a click or a key press counts as the user's choice; the List also moves its
    /// selection by itself when rows change.
    private var selection: Binding<SidebarItem?> {
        Binding(get: { model.selection }, set: { item in
            let event = NSApp.currentEvent
            let byUser = event.map { [.leftMouseDown, .leftMouseUp, .keyDown].contains($0.type) } ?? false
            model.select(item, byUser: byUser)
        })
    }

    @ViewBuilder
    private func rowView(_ row: SidebarViewModel.Row) -> some View {
        switch row {
        case .account(let account):
            accountRow(account)
                .tag(row.item)
                .contextMenu { menu(for: account) }
        case .mailbox(let mailbox):
            mailboxRow(mailbox)
                .tag(row.item)
                .moveDisabled(true)
        }
    }

    private func mailboxRow(_ row: SidebarViewModel.MailboxRow) -> some View {
        HStack(spacing: 6) {
            Label(row.name, systemImage: row.icon)
                .lineLimit(1)
                // Indented under the account's name; nested labels step in further.
                .padding(.leading, 22 + CGFloat(row.depth) * 14)
            Spacer(minLength: 4)
            UnreadBadge(text: row.unread)
        }
    }

    @ViewBuilder
    private func accountRow(_ row: SidebarViewModel.AccountRow) -> some View {
        if row.isAwaitingAddress {
            awaitingRow
        } else {
            signedInRow(row)
        }
    }

    /// Just signed in, before Gmail's page has shown the address: the row's shape, without text.
    private var awaitingRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(.quaternary)
                .frame(width: 30, height: 30)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text("Account name")
                Text("someone@gmail.com").font(.caption)
            }
            .redacted(reason: .placeholder)
            Spacer(minLength: 4)
        }
        .phaseAnimator([false, true]) { row, dim in
            row.opacity(dim ? 0.45 : 1)
        } animation: { _ in .easeInOut(duration: 0.8) }
        .accessibilityElement()
        .accessibilityLabel("New account, loading")
    }

    private func signedInRow(_ row: SidebarViewModel.AccountRow) -> some View {
        HStack(spacing: 6) {
            AccountAvatar(initial: row.initial, colorIndex: row.colorIndex, label: row.name, size: 30)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .fontWeight(row.isBold ? .semibold : .regular)
                    .lineLimit(1)
                Text(row.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let reason = row.menuUnavailableReason {
                    Text("Gmail menu shown in page")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("\(reason). Gmail's own menu stays visible.")
                }
            }
            Spacer(minLength: 4)
            if row.hasFolders {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { model.toggleFolders(of: row.id) }
                } label: {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(row.foldersCollapsed ? -90 : 0))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(row.foldersCollapsed ? "Show Folders" : "Hide Folders")
            }
            UnreadBadge(text: row.unread)
        }
        .padding(.vertical, 3)
        .help(row.help)
    }

    @ViewBuilder
    private func menu(for row: SidebarViewModel.AccountRow) -> some View {
        Button("Rename…") { model.beginRename(row.id) }
        Button("Sign Out…") { model.signOut(row.id) }
        Divider()
        Button("Move Up") { model.moveUp(row.id) }
            .disabled(!row.canMoveUp)
        Button("Move Down") { model.moveDown(row.id) }
            .disabled(!row.canMoveDown)
        Divider()
        Button("Remove Account…", role: .destructive) { model.remove(row.id) }
    }
}

/// An unread count at a sidebar row's trailing edge. Drawn here rather than with `.badge`: the
/// account row also has the folders chevron, and a `.badge` leaves no way to know its width and
/// put the chevron beside it. Folder rows use it too, so all counts line up and look the same.
struct UnreadBadge: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// The account's initial on a coloured disc (`AvatarStyle`).
struct AccountAvatar: View {
    let initial: String
    let colorIndex: Int
    let label: String
    let size: CGFloat

    private static let palette: [Color] = [.red, .orange, .green, .teal, .blue, .indigo, .purple, .pink, .brown, .cyan]

    var body: some View {
        ZStack {
            Circle().fill(Self.palette[colorIndex % Self.palette.count])
            Text(initial)
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(label)
    }
}

/// Puts the selected account's web view in the detail column. Web views live in their
/// sessions, not here, so switching accounts moves an existing page instead of reloading it.
struct WebViewHost: NSViewRepresentable {
    let session: WebSession?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ host: NSView, context: Context) {
        let current = host.subviews.first
        guard let webView = session?.webView else {
            current?.removeFromSuperview()
            return
        }
        guard current !== webView else { return }
        current?.removeFromSuperview()
        webView.removeFromSuperview()
        webView.frame = host.bounds
        webView.autoresizingMask = [.width, .height]
        host.addSubview(webView)
        host.window?.makeFirstResponder(webView)
    }
}
