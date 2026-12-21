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
    let pager: PagerViewModel
    let setup: NotificationSetupViewModel
    let problems: ProblemReportViewModel
    let tutorial: TutorialViewModel
    /// Plugins' screens' views, by `Screen.id`.
    let screenViews: [String: AnyView]
    /// What plugins draw under their screens' sidebar rows, by `Screen.id`.
    let screenDetails: [String: AnyView]
    /// What plugins draw as their screens' sidebar icons, by `Screen.id`.
    let screenIcons: [String: AnyView]
    /// What plugins draw under their screens' rows while shown, by `Screen.id`.
    let screenPanels: [String: SidebarPanel]
    /// A plugin's view for an account whose page can't reach Gmail.
    let unreachablePage: PluginUnreachablePage?
    /// Plugins' account screens' views, by `Screen.id`.
    let accountScreenViews: [String: PluginAccountScreen]
}

/// Mail-style window: accounts (and the selected account's Gmail folders) on the left, the
/// selected account's Gmail page on the right.
struct ContentView: View {
    let models: WindowModels
    @ObservedObject private var model: MainWindowViewModel
    @State private var columns = NavigationSplitViewVisibility.all
    @FocusState private var sidebarFocused: Bool

    init(models: WindowModels) {
        self.models = models
        model = models.window
    }

    private var session: WebSession? { model.selectedPage as? WebSession }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            AccountSidebar(
                model: models.sidebar, tutorial: models.tutorial, screenDetails: models.screenDetails,
                screenIcons: models.screenIcons, screenPanels: models.screenPanels,
                focused: $sidebarFocused,
                focusRequests: model.sidebarFocusRequests
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            detail
                .navigationTitle(model.title)
                .toolbar { toolbar }
        }
        // An empty sidebar only repeats the welcome screen's Add Account: fold it away until
        // there is an account, then bring it back.
        .onAppear { if !model.hasAccounts { columns = .detailOnly } }
        // ⌘1–9 of the account shown: the keyboard goes to the sidebar, on the folder shown
        // (arrows walk the folders).
        .onChange(of: model.sidebarFocusRequests) {
            if columns == .detailOnly { withAnimation { columns = .all } }
            sidebarFocused = true
        }
        // ⌘1–9 to another account: the keyboard goes to its mail list, once `WebViewHost` has
        // moved its web view into the window (the next turn of the run loop). A page still
        // loading takes it when its list is drawn.
        .onChange(of: model.mailListFocusRequests) {
            DispatchQueue.main.async { session?.focusMailList() }
        }
        .onChange(of: model.hasAccounts) { _, hasAccounts in
            withAnimation { columns = hasAccounts ? .all : .detailOnly }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if !model.hasAccounts {
            WelcomeView { model.addAccount() }
        } else if let screen = model.shownScreen {
            Group {
                if let account = model.shownScreenAccount, let make = models.accountScreenViews[screen.id] {
                    make.make(account).id(account)
                } else {
                    models.screenViews[screen.id]
                }
            }
            .environment(\.screenFocusRequests, model.screenFocusRequests)
            .environment(\.screenHomeRequests, model.screenHomeRequests)
            .environment(\.screenReloadRequests, model.screenReloadRequests)
            .background { DetailResponder(requests: model.screenFocusRequests + model.screenHomeRequests) }
        } else if let account = model.unreachableAccount {
            if let page = models.unreachablePage {
                page.make(account) { model.retryPage() }.id(account)
            } else {
                UnreachableView { model.retryPage() }
            }
        } else {
            WebViewHost(session: session)
                .overlay {
                    if let session {
                        PageLoadingCover(model: LoadingCoverViewModel(loading: session.loading))
                            .id(session.accountID)
                    }
                }
                .overlay(alignment: .bottom) {
                    TutorialCard(model: models.tutorial)
                        .animation(.snappy, value: models.tutorial.showsCard)
                }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let session, model.shownScreen == nil {
                HistoryButtons(model: model, history: session.history)
                    .tutorialTip(.history, models.tutorial)
            }
        }
        // Without accounts these have nothing to act on; the welcome screen says what to do.
        if model.hasAccounts {
            ToolbarItem(placement: .primaryAction) {
                ProblemReportButton(model: models.problems)
            }
            ToolbarItem(placement: .primaryAction) {
                NotificationSetupButton(setup: models.setup)
            }
        }
        // Gmail's own controls, not over a plugin's screen.
        if model.hasAccounts, model.shownScreen == nil {
            ToolbarItem(placement: .primaryAction) {
                PagerControl(model: models.pager)
            }
            ToolbarItem(placement: .primaryAction) {
                ReadingPaneControl(model: models.readingPane)
                    .tutorialTip(.readingPane, models.tutorial)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showAllSettings()
                } label: {
                    Label("Gmail Settings", systemImage: "gearshape")
                }
                .help("Gmail Settings")
                .tutorialTip(.gmailSettings, models.tutorial)
                .disabled(!model.hasSelectedPage)
            }
        }
        // Not over a plugin's screen either: it has its own actions (a calendar's New Event).
        if model.hasAccounts, model.shownScreen == nil {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.compose()
                } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .help("New Message (⌘N)")
                .tutorialTip(.compose, models.tutorial)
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

/// Where the mail list is among its pages, and the next page of newer or older mail (Gmail's
/// pager, as in Gmail: newer on the left). Only while a paged list is shown.
struct PagerControl: View {
    @ObservedObject var model: PagerViewModel

    var body: some View {
        if model.pager != nil {
            HStack(spacing: 6) {
                if !model.range.isEmpty {
                    Text(model.range)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                ControlGroup {
                    Button {
                        model.showNewer()
                    } label: {
                        Label("Newer Mail", systemImage: "chevron.left")
                    }
                    .help("Newer Mail (⌥⌘←)")
                    .disabled(!model.canShowNewer)
                    Button {
                        model.showOlder()
                    } label: {
                        Label("Older Mail", systemImage: "chevron.right")
                    }
                    .help("Older Mail (⌥⌘→)")
                    .disabled(!model.canShowOlder)
                }
                .controlGroupStyle(.navigation)
            }
            .padding(.leading, 10)
        }
    }
}

/// Gmail's reading pane layout, picked in Gmail's quick settings in view of the user.
struct ReadingPaneControl: View {
    @ObservedObject var model: ReadingPaneViewModel

    var body: some View {
        Picker(
            "Reading Pane",
            selection: Binding(
                get: { model.current },
                set: { pane in if let pane { Task { await model.apply(pane) } } }
            )
        ) {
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
    let tutorial: TutorialViewModel
    let screenDetails: [String: AnyView]
    /// What plugins draw as their screens' sidebar icons, by `Screen.id`.
    let screenIcons: [String: AnyView]
    let screenPanels: [String: SidebarPanel]
    /// The keyboard is in the list (⌘1–9 puts it there).
    var focused: FocusState<Bool>.Binding
    /// The row the arrow keys are on, filled; Return opens it. The arrows don't select (each
    /// folder would load as they pass), so this is kept apart from the selection; nil starts
    /// from the selected row.
    @State private var cursor: SidebarCursor?
    /// ⌘1–9 of the account shown put the keyboard here on the row selected: the cursor follows the selection (an
    /// account's folders arrive after it) until an arrow moves it, so Return opens that folder
    /// and takes the keyboard on to its mail.
    @State private var cursorOnSelection = false
    /// Counts ⌘1–9 of the account shown (`MainWindowViewModel.sidebarFocusRequests`).
    let focusRequests: Int
    @State private var newName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Accounts drawn as a disclosure group (unfolded, or folding away), and those unfolded.
    /// The model's changes (a selection, Gmail's menu arriving) come outside any animation, and
    /// a sidebar List animates rows only through a disclosure group expanding inside
    /// `withAnimation`: rows inserted or removed in a flat list, or by a custom style, just jump.
    /// So the view keeps its own copy and moves it with an animation.
    @State private var grouped: Set<UUID> = []
    @State private var expanded: Set<UUID> = []
    /// The same for the screens with a panel: drawn as a group while shown, and unfolded.
    @State var screensGrouped: Set<String> = []
    @State var screensExpanded: Set<String> = []
    @State var screensFollow: Task<Void, Never>?
    /// The screens' panels folded by the user, one id a line.
    @AppStorage("foldedSidebarPanels") var foldedPanels = ""
    /// Rows added to a group already unfolded don't animate either, and Gmail's menu reports
    /// its system folders first and the labels a moment later. So a group unfolds once its
    /// folders have held still for `settle` (at most `longestWait` after it was due).
    @State private var folderCounts: [UUID: Int] = [:]
    @State private var foldersChanged: [UUID: Date] = [:]
    @State private var dueSince: [UUID: Date] = [:]
    @State private var recheck: Task<Void, Never>?
    private static let settle: TimeInterval = 0.5
    private static let longestWait: TimeInterval = 2
    /// How groups fold and unfold; `foldTime` is a little longer than it takes.
    static let fold = Animation.easeInOut(duration: 0.25)
    private static let foldTime: TimeInterval = 0.3
    /// Switching accounts: from the fold, done at once, to the unfolding (a frame or so apart).
    static let switchPause: TimeInterval = 0.05

    var body: some View {
        let groups = model.groups
        List(selection: selection) {
            screensSection
            Section {
                ForEach(groups) { group in
                    groupView(group)
                }
                .onMove { model.moveAccounts(from: $0, to: $1) }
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
        .tutorialTip(.accounts, tutorial, arrowEdge: .trailing)
        .focused(focused)
        .onKeyPress(phases: .down) { press in
            // Tab over an extension's screen goes on to it (over the mail it is left to the list).
            if press.key == .tab && press.modifiers.isEmpty && model.tabToScreen() { return .handled }
            return keyPressed(press, rows: rowsInOrder(groups))
        }
        // Esc: the cursor goes away, the keyboard stays in the list (as before the arrows).
        .onKeyPress(.escape) {
            guard keyboardRow != nil else { return .ignored }
            clearCursor()
            return .handled
        }
        .onChange(of: focused.wrappedValue) { if !focused.wrappedValue { clearCursor() } }
        .onChange(of: focusRequests) {
            cursor = nil
            cursorOnSelection = true
        }
        .onAppear {
            follow(groups, animated: false)
            followScreens(animated: false)
        }
        .onChange(of: model.selection) { followScreens(animated: !reduceMotion) }
        .onChange(of: groups.map { "\($0.id)\($0.isFoldable)\($0.isExpanded)" }) {
            follow(model.groups, animated: !reduceMotion)
        }
        .onChange(of: groups.map { "\($0.id):\($0.folders.count)" }) {
            follow(model.groups, animated: !reduceMotion)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button {
                    model.addAccount()
                } label: {
                    Label("Add Account", systemImage: "plus")
                }
                .buttonStyle(.ds(.secondary, size: .small))
                .help("Add Account (⇧⌘N)")
                .tutorialTip(.addAccount, tutorial, arrowEdge: .top)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .alert(
            "Rename Account",
            isPresented: Binding(
                get: { model.renaming != nil },
                set: { shown in if !shown { model.cancelRename() } }
            ), presenting: model.renaming
        ) { rename in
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
        Binding(
            get: { model.selection },
            set: { item in
                let event = NSApp.currentEvent
                let byUser = event.map { [.leftMouseDown, .leftMouseUp, .keyDown].contains($0.type) } ?? false
                if byUser { clearCursor() }
                model.select(item, byUser: byUser)
            })
    }

    /// The keyboard's row while the list has the keyboard: filled like the selection (its
    /// colour, lighter), the same size: the sidebar's selection is inset 10 pt on either side,
    /// the row's full height, with 8 pt corners (measured on macOS 26). A row background,
    /// not an overlay: an overlay takes the size of the row's content.
    func cursorFill(_ item: SidebarItem) -> some View { cursorFill(.item(item)) }

    @ViewBuilder
    func cursorFill(_ row: SidebarCursor) -> some View {
        if focused.wrappedValue && keyboardRow == row {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .selectedContentBackgroundColor).opacity(0.3))
                .padding(.horizontal, 10)
        }
    }

    /// Unfolds what the model unfolds. An account that is no longer foldable (another one was
    /// selected) is still drawn as a group until it has folded, then becomes a plain row again,
    /// without the disclosure triangle.
    private func follow(_ groups: [SidebarViewModel.AccountGroup], animated: Bool) {
        // Noted here, not only on the count's own change: the two onChange calls come in either
        // order, and the folders first appear with the menu's status, before its items.
        let now = Date()
        for group in groups where folderCounts[group.id] != group.folders.count {
            folderCounts[group.id] = group.folders.count
            foldersChanged[group.id] = now
        }
        let foldable = Set(groups.filter(\.isFoldable).map(\.id))
        var target = Set(groups.filter(\.isExpanded).map(\.id))
        guard animated else {
            grouped = foldable
            expanded = target
            return
        }
        // Groups about to unfold whose folders are still arriving wait a little.
        dueSince = dueSince.filter { target.contains($0.key) && !expanded.contains($0.key) }
        var wait: TimeInterval = 0
        for id in target.subtracting(expanded) {
            let due = dueSince[id] ?? now
            dueSince[id] = due
            let still = Self.settle - now.timeIntervalSince(foldersChanged[id] ?? .distantPast)
            let left = min(still, Self.longestWait - now.timeIntervalSince(due))
            if left > 0 {
                target.remove(id)
                wait = max(wait, left)
            }
        }
        // One account folding while another unfolds (switching accounts) left a row of the one
        // folding drawn over the other's, its selected folder, for good: rows removed and
        // inserted in one animation. So the fold goes first and the other unfolds after it.
        // Switching, the fold isn't animated: waiting for it before the unfolding felt slow
        // (⌘1–9 several times in a row), so the one goes at once and the other unfolds a
        // moment later, in an update of its own.
        let later = expanded.subtracting(target).isEmpty ? [] : target.subtracting(expanded)
        target.subtract(later)
        if !later.isEmpty {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                expanded = target
                grouped = foldable.subtracting(later).union(expanded)
            }
        } else {
            grouped.formUnion(foldable)
            withAnimation(Self.fold) {
                expanded = target
            }
        }
        // Once nothing moves any more: groups folded away become plain rows again (a change to
        // the list's structure, which mid-animation also left rows drawn over each other), and
        // what waited unfolds. A timer, not the animation's completion: that one isn't called
        // every time, and an account was then left folded, or without its disclosure triangle.
        recheck?.cancel()
        let pause = max(wait, later.isEmpty ? Self.foldTime : Self.switchPause)
        let again = wait > 0 || !later.isEmpty
        recheck = Task { @MainActor in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            // What waited goes first; the rows wait for the last timer, after it has moved.
            if again { return follow(model.groups, animated: !reduceMotion) }
            // Read again: the selection may have moved on meanwhile.
            let keep = Set(model.groups.filter(\.isFoldable).map(\.id))
            grouped = grouped.filter { keep.contains($0) || expanded.contains($0) }
        }
    }

    @ViewBuilder
    private func groupView(_ group: SidebarViewModel.AccountGroup) -> some View {
        if grouped.contains(group.id) {
            DisclosureGroup(
                isExpanded: Binding(
                    get: { expanded.contains(group.id) },
                    set: { model.showFolders($0, of: group.id) }
                )
            ) {
                ForEach(group.folders) { folder in
                    mailboxRow(folder)
                        .listRowBackground(cursorFill(folder.item))
                        .tutorialTip(
                            .folders, tutorial, arrowEdge: .trailing, when: folder.id == group.folders.first?.id
                        )
                        .tag(folder.item)
                        .moveDisabled(true)
                }
            } label: {
                accountRow(group.account)
                    .listRowBackground(cursorFill(.account(group.id)))
                    .tag(SidebarItem.account(group.id))
                    .contextMenu { menu(for: group.account) }
            }
        } else {
            // The selected account without Gmail's folders listed: the folders tip says why here.
            accountRow(group.account)
                .listRowBackground(cursorFill(.account(group.id)))
                .tutorialTip(.folders, tutorial, arrowEdge: .trailing, when: isSelected(group.id))
                .tag(SidebarItem.account(group.id))
                .contextMenu { menu(for: group.account) }
        }
    }

    private func isSelected(_ id: UUID) -> Bool {
        switch model.selection {
        case .account(let selected), .mailbox(let selected, _), .accountScreen(let selected, _): selected == id
        case .screen, nil: false
        }
    }

    /// Room between the selected account's disclosure triangle and its avatar (the list leaves
    /// about 2 pt); every account row and folder steps in by it, so they stay lined up.
    static let accountInset: CGFloat = 4

    private func mailboxRow(_ row: SidebarViewModel.MailboxRow) -> some View {
        HStack(spacing: 6) {
            Label(row.name, systemImage: row.icon)
                .lineLimit(1)
                // Indented under the account's name; nested labels step in further.
                .padding(.leading, Self.accountInset + 22 + CGFloat(row.depth) * 14)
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
        .padding(.leading, Self.accountInset)
        .phaseAnimator([false, true]) { row, dim in
            row.opacity(dim ? 0.45 : 1)
        } animation: { _ in
            .easeInOut(duration: 0.8)
        }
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
            // The disclosure triangle lines up with the label's first baseline, the name, high
            // above the avatar's middle. Moved so the triangle (centred about 4 pt above the
            // baseline) sits at the row's middle.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Spacer(minLength: 4)
            UnreadBadge(text: row.unread)
        }
        .padding(.vertical, 3)
        .padding(.leading, Self.accountInset)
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

/// An unread count at a sidebar row's trailing edge. Drawn here rather than with `.badge`, so
/// the counts of account rows (inside a disclosure group's label or not) and folder rows line up
/// and look the same.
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

    /// The account's colour, also for plugins' views (`AccountColor`).
    static func color(_ index: Int) -> Color { palette[index % palette.count] }

    var body: some View {
        ZStack {
            Circle().fill(Self.color(colorIndex))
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

// The sidebar's keyboard: apart from the view's body for length only.
extension AccountSidebar {
    /// The rows as drawn, top to bottom: each screen, then its panel's boxes while unfolded;
    /// each account, then its folders while unfolded.
    private func rowsInOrder(_ groups: [SidebarViewModel.AccountGroup]) -> [SidebarCursor] {
        let screens = model.screens.flatMap { screen in
            [SidebarCursor.item(.screen(screen.id))]
                + (screensExpanded.contains(screen.id) ? panelBoxes(of: screen.id) : [])
        }
        return screens
            + groups.flatMap { group in
                [SidebarCursor.item(.account(group.id))]
                    + (expanded.contains(group.id) ? group.folders.map { .item($0.item) } : [])
            }
    }

    private func panelBoxes(of screen: String) -> [SidebarCursor] {
        (screenPanels[screen]?.rows ?? []).compactMap { row in
            if case .box = row.kind { .panelRow(screen: screen, id: row.id) } else { nil }
        }
    }

    /// The row the keyboard is on, if it shows.
    var keyboardRow: SidebarCursor? { cursorOnSelection ? model.selection.map(SidebarCursor.item) : cursor }

    private func clearCursor() {
        cursor = nil
        cursorOnSelection = false
    }

    /// J K and ⌃N ⌃P are ↓ ↑, for keyboards without arrow keys (as in the mail list).
    fileprivate func keyPressed(_ press: KeyPress, rows: [SidebarCursor]) -> KeyPress.Result {
        let key: KeyEquivalent? =
            // Only the modifiers a person holds (arrow keys also carry the numeric pad's and fn's).
            switch (Self.letter(of: press), press.modifiers.intersection([.shift, .control, .option, .command])) {
            case ("j", []), ("n", .control): .downArrow
            case ("k", []), ("p", .control): .upArrow
            case _ where [.upArrow, .downArrow].contains(press.key): press.key
            case _ where press.key == .return && press.modifiers.isEmpty: .return
            case _ where press.key == .space && press.modifiers.isEmpty: .space
            default: nil
            }
        return key.map { keyPressed($0, rows: rows) } ?? .ignored
    }

    /// The letter of a key: its character, or with an input method that gives no Latin letter
    /// (Korean's gives ㅓ for J) the letter at the key's place on a US keyboard, as the mail
    /// list's script does.
    private static func letter(of press: KeyPress) -> String {
        let typed = press.characters.lowercased()
        if typed.count == 1, typed.first?.isASCII == true, typed.first?.isLetter == true { return typed }
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return "" }
        return [38: "j", 40: "k", 45: "n", 35: "p"][event.keyCode] ?? ""
    }

    /// ↑ ↓ move the cursor; Return opens its row, as a click would.
    private func keyPressed(_ key: KeyEquivalent, rows: [SidebarCursor]) -> KeyPress.Result {
        let current =
            keyboardRow.flatMap(rows.firstIndex(of:))
            ?? model.selection.flatMap { rows.firstIndex(of: .item($0)) }
        switch key {
        case .upArrow, .downArrow:
            guard !rows.isEmpty else { return .ignored }
            let step = key == .upArrow ? -1 : 1
            let next = current.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
            cursor = rows[next]
            cursorOnSelection = false
            model.movedFromKeyboard(down: key == .downArrow)
            return .handled
        case .return, .space:
            // Without the highlight (the list was clicked into), the folder selected.
            switch keyboardRow ?? model.selection.map(SidebarCursor.item) {
            case .panelRow(let screen, let id):
                // A box flips; the keyboard stays on it.
                screenPanels[screen]?.toggle(id)
                return .handled
            case .item(let item) where key == .return:
                clearCursor()
                model.openFromKeyboard(item)
                return .handled
            default:
                return .ignored
            }
        default:
            return .ignored
        }
    }
}

/// Gives the detail column the keyboard when the screen shown asks for it. The sidebar's list
/// (AppKit's outline view) keeps the first responder otherwise, and a plugin's view setting its
/// own `@FocusState` from another hosting view changed nothing. The count taken outlives the
/// view: shown by ⌘0 (no request), the keyboard stays in the sidebar.
private struct DetailResponder: NSViewRepresentable {
    let requests: Int
    @MainActor private static var taken = 0

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard requests != Self.taken else { return }
        Self.taken = requests
        // After this update: the view may only now be going into the window.
        DispatchQueue.main.async {
            // The nearest hosting view: the detail column's (its type is generic over SwiftUI's).
            var host = view.superview
            while let candidate = host, !String(describing: type(of: candidate)).contains("HostingView") {
                host = candidate.superview
            }
            if let host { view.window?.makeFirstResponder(host) }
        }
    }
}
