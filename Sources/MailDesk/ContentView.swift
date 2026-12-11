import AppKit
import SwiftUI
import WebKit

/// Mail-style window: accounts (and the selected account's Gmail folders) on the left, the
/// selected account's Gmail page on the right.
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            AccountSidebar(unread: model.unreadCounts, nav: model.gmailNav)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            detail
                .navigationTitle(model.selectedID.flatMap { model.account($0)?.displayName } ?? "MailDesk")
                .toolbar { toolbar }
        }
        // An empty sidebar only repeats the welcome screen's Add Account: fold it away until
        // there is an account, then bring it back.
        .onAppear { if model.accounts.isEmpty { columns = .detailOnly } }
        .onChange(of: model.accounts.isEmpty) { _, isEmpty in
            withAnimation { columns = isEmpty ? .detailOnly : .all }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.accounts.isEmpty {
            WelcomeView { model.addAccount() }
        } else {
            WebViewHost(session: model.selectedSession)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let session = model.selectedSession {
                HistoryButtons(session: session, history: session.history)
            }
        }
        // Without accounts these have nothing to act on; the welcome screen says what to do.
        if !model.accounts.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                NotificationSetupButton(setup: model.notificationSetup)
            }
            ToolbarItem(placement: .primaryAction) {
                ReadingPaneControl(nav: model.gmailNav)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.selectedSession?.showQuickSettings()
                } label: {
                    Label("Gmail Quick Settings", systemImage: "gearshape")
                }
                .help("Gmail Quick Settings (density, inbox type, reading pane)")
                .disabled(model.selectedSession == nil)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.compose()
                } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .help("New Message (⌘N)")
                .disabled(model.selectedSession == nil)
            }
        }
    }
}

/// Back and forward for the selected account's page, like Safari's.
struct HistoryButtons: View {
    let session: WebSession
    @ObservedObject var history: WebHistory

    var body: some View {
        ControlGroup {
            Button {
                session.webView.goBack()
            } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .help("Back (⌘[)")
            .disabled(!history.canGoBack)
            Button {
                session.webView.goForward()
            } label: {
                Label("Forward", systemImage: "chevron.forward")
            }
            .help("Forward (⌘])")
            .disabled(!history.canGoForward)
        }
        .controlGroupStyle(.navigation)
    }
}

/// Switches Gmail's reading pane for the selected account through Gmail's quick settings.
/// The selection follows Gmail: it shows what the page last reported.
struct ReadingPaneControl: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var nav: GmailNavStore
    @State private var pending: ReadingPane?
    @State private var problem: Problem?

    private enum Problem: Identifiable {
        case needsReadingPaneOn
        case failed(String)
        var id: String {
            switch self {
            case .needsReadingPaneOn: "needs"
            case .failed(let message): message
            }
        }
    }

    private var current: ReadingPane? {
        pending ?? model.selectedID.flatMap { nav.values[$0]?.readingPane }
    }

    var body: some View {
        Picker("Reading Pane", selection: Binding(
            get: { current },
            set: { pane in if let pane { apply(pane) } }
        )) {
            ForEach(ReadingPane.allCases) { pane in
                Label(pane.title, systemImage: pane.icon).tag(Optional(pane))
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("Reading Pane")
        .disabled(pending != nil || model.selectedSession == nil)
        .alert(item: $problem) { problem in
            switch problem {
            case .needsReadingPaneOn:
                Alert(
                    title: Text("Turn on the reading pane first"),
                    message: Text("This account has Gmail's reading pane turned off. Turn on \"Show reading pane\" in Gmail's Inbox settings and save; after that the layout switches instantly."),
                    primaryButton: .default(Text("Open Gmail Settings")) { model.selectedSession?.showReadingPaneSetting() },
                    secondaryButton: .cancel())
            case .failed(let message):
                Alert(
                    title: Text("Couldn't change the reading pane"),
                    message: Text(message),
                    primaryButton: .default(Text("Open Gmail Settings")) { model.selectedSession?.showReadingPaneSetting() },
                    secondaryButton: .cancel())
            }
        }
    }

    private func apply(_ pane: ReadingPane) {
        guard pane != current, let session = model.selectedSession else { return }
        pending = pane
        Task {
            let result = await session.setReadingPane(pane)
            pending = nil
            switch result {
            case .applied: break
            case .needsReadingPaneOn: problem = .needsReadingPaneOn
            case .failed(let message): problem = .failed(message)
            }
        }
    }
}

/// A row in the sidebar: an account, or one of the selected account's Gmail folders.
enum SidebarItem: Hashable {
    case account(UUID)
    case mailbox(String)
}

/// Mail-style sidebar: every account with its unread count, plus add, rename, sign out
/// and remove. The selected account unfolds into Gmail's folders and labels when Gmail's
/// own menu could be moved here. Unread counts and the menu are observed here only, so
/// page updates don't re-render the web view column.
struct AccountSidebar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var unread: UnreadCounts
    @ObservedObject var nav: GmailNavStore
    @State private var renaming: Account?
    @State private var newName = ""
    @State private var collapsed: Set<UUID> = []

    var body: some View {
        List(selection: selection) {
            Section {
                ForEach(rows) { row in
                    rowView(row)
                }
                .onMove { moveRows(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("Accounts")
                    Spacer()
                    if totalUnread > 0 {
                        Text("\(totalUnread) unread").monospacedDigit()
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
            get: { renaming != nil },
            set: { shown in if !shown { renaming = nil } }
        ), presenting: renaming) { account in
            TextField(account.email ?? "Name", text: $newName)
            Button("Rename") { model.rename(account.id, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leave it empty to show the address.")
        }
    }

    /// The selected account's folders, when Gmail's menu has been moved into the sidebar.
    private func mailboxes(for id: UUID) -> [MailboxEntry]? {
        guard id == model.selectedID, let snapshot = nav.values[id], snapshot.status == .active else { return nil }
        return MailboxEntry.entries(from: snapshot.items, language: snapshot.language)
    }

    /// The Gmail folder on screen is highlighted; otherwise (a search, settings) the account is.
    /// Clicking empty space in a List clears its selection; that is ignored so an account stays on screen.
    private var selection: Binding<SidebarItem?> {
        Binding(get: {
            guard let id = model.selectedID else { return nil }
            if let entries = mailboxes(for: id), let current = nav.values[id]?.current,
               let entry = MailboxEntry.match(current, in: entries) {
                return .mailbox(entry.key)
            }
            return .account(id)
        }, set: { item in
            // Rows appear and disappear as Gmail's menu updates, and the list then moves its
            // selection by itself; only a click or a key press may switch accounts or folders.
            guard let event = NSApp.currentEvent,
                  [.leftMouseDown, .leftMouseUp, .keyDown].contains(event.type) else { return }
            switch item {
            case .account(let id) where id == model.selectedID:
                // Like Mail, clicking the account goes back to its inbox.
                if mailboxes(for: id) != nil { model.selectedSession?.openMailbox("#inbox") }
            case .account(let id):
                model.selectedID = id
            case .mailbox(let key):
                guard let id = model.selectedID,
                      let entry = mailboxes(for: id)?.first(where: { $0.key == key }) else { return }
                model.selectedSession?.openMailbox(entry.hash)
            case nil:
                break
            }
        })
    }

    /// One flat list: each account, with the selected account's folders right below it.
    /// (A DisclosureGroup that appears and disappears inside a sidebar List lays out badly.)
    private enum Row: Identifiable {
        case account(Account)
        case mailbox(UUID, MailboxEntry)

        var id: String {
            switch self {
            case .account(let account): "account-\(account.id)"
            case .mailbox(let id, let entry): "mailbox-\(id)-\(entry.key)"
            }
        }
    }

    private var rows: [Row] {
        model.accounts.flatMap { account -> [Row] in
            guard let entries = mailboxes(for: account.id), !collapsed.contains(account.id) else {
                return [.account(account)]
            }
            return [.account(account)] + entries.map { .mailbox(account.id, $0) }
        }
    }

    /// Drags only move accounts; turns list positions into account positions.
    private func moveRows(from source: IndexSet, to destination: Int) {
        let rows = rows
        let accountsBefore = { (index: Int) in
            rows[..<min(index, rows.count)].filter { if case .account = $0 { true } else { false } }.count
        }
        let accounts = IndexSet(source.compactMap { index -> Int? in
            if case .account = rows[index] { accountsBefore(index) } else { nil }
        })
        guard !accounts.isEmpty else { return }
        model.moveAccounts(from: accounts, to: accountsBefore(destination))
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row {
        case .account(let account):
            self.row(account)
                .tag(SidebarItem.account(account.id))
                .contextMenu { menu(for: account) }
        case .mailbox(_, let entry):
            mailboxRow(entry)
                .tag(SidebarItem.mailbox(entry.key))
                .moveDisabled(true)
        }
    }

    private func mailboxRow(_ entry: MailboxEntry) -> some View {
        HStack(spacing: 6) {
            Label(entry.name, systemImage: entry.icon)
                .lineLimit(1)
                // Indented under the account's name; nested labels step in further.
                .padding(.leading, 22 + CGFloat(entry.depth) * 14)
            Spacer(minLength: 4)
            UnreadBadge(count: entry.count)
        }
    }

    private var totalUnread: Int { unread.values.values.reduce(0, +) }

    private func row(_ account: Account) -> some View {
        let count = unread.values[account.id] ?? 0
        let hasMailboxes = mailboxes(for: account.id) != nil
        return HStack(spacing: 6) {
            AccountAvatar(account: account, size: 30)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.shortName)
                    .fontWeight(count > 0 ? .semibold : .regular)
                    .lineLimit(1)
                Text(account.email ?? "Not signed in")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if account.id == model.selectedID, case .unavailable(let reason) = nav.values[account.id]?.status {
                    Text("Gmail menu shown in page")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("\(reason). Gmail's own menu stays visible.")
                }
            }
            Spacer(minLength: 4)
            if hasMailboxes {
                let isCollapsed = collapsed.contains(account.id)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if isCollapsed { collapsed.remove(account.id) } else { collapsed.insert(account.id) }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isCollapsed ? "Show Folders" : "Hide Folders")
            }
            UnreadBadge(count: count)
        }
        .padding(.vertical, 3)
        .help(account.email ?? account.displayName)
    }

    @ViewBuilder
    private func menu(for account: Account) -> some View {
        Button("Rename…") { newName = account.customName ?? ""; renaming = account }
        Button("Sign Out…") { model.confirmSignOut(account.id) }
        Divider()
        Button("Move Up") { model.moveAccount(account.id, by: -1) }
            .disabled(model.accounts.first?.id == account.id)
        Button("Move Down") { model.moveAccount(account.id, by: 1) }
            .disabled(model.accounts.last?.id == account.id)
        Divider()
        Button("Remove Account…", role: .destructive) { model.confirmRemove(account.id) }
    }
}

/// An unread count at a sidebar row's trailing edge. Drawn here rather than with `.badge`: the
/// account row also has the folders chevron, and a `.badge` leaves no way to know its width and
/// put the chevron beside it. Folder rows use it too, so all counts line up and look the same.
struct UnreadBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count > 9999 ? "9999+" : "\(count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// The account's initial on a coloured disc. The colour comes from the account's id, so it
/// stays the same across launches and renames.
struct AccountAvatar: View {
    let account: Account
    let size: CGFloat

    private static let palette: [Color] = [.red, .orange, .green, .teal, .blue, .indigo, .purple, .pink, .brown, .cyan]

    var body: some View {
        let label = account.displayName
        ZStack {
            Circle().fill(color)
            Text(label.prefix(1).uppercased())
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(label)
    }

    /// Not `hashValue`, which is seeded differently on every launch.
    private var color: Color {
        let sum = account.id.uuidString.unicodeScalars.reduce(0) { ($0 &* 33) ^ Int($1.value) }
        return Self.palette[abs(sum) % Self.palette.count]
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
