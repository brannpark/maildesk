import Foundation
import MailDeskDI
import MailDeskData
import MailDeskDomain
import MailDeskPlatform
import MailDeskPresentation

/// Puts the app together: every port gets its adapter, every use case its ports, every view
/// model its use cases. The only place that knows the concrete types; everything else gets
/// what it needs through its initializer.
@MainActor
enum CompositionRoot {
    /// - Parameter plugins: registered after MailDesk's own services, so they can use them.
    static func makeContainer(defaults: UserDefaults = .standard, plugins: [MailDeskPlugin] = []) throws
        -> Container
    {
        let container = Container()
        try container.apply([
            StorageAssembly(defaults: defaults),
            PlatformAssembly(),
            DomainAssembly(),
            PresentationAssembly(),
        ])
        for plugin in plugins { try plugin.assemble(into: container) }
        return container
    }
}

/// Saved state: UserDefaults inside the sandbox container.
struct StorageAssembly: Assembly {
    let defaults: UserDefaults

    func assemble(into container: Container) throws {
        let defaults = defaults
        try container.register(AccountStore.self) { _ in DefaultsAccountStore(defaults: defaults) }
        try container.register(ThemeStore.self) { _ in DefaultsThemeStore(defaults: defaults) }
        try container.register(NotificationConfirmationStore.self) { _ in DefaultsConfirmationStore(defaults: defaults)
        }
        try container.register(Preferences.self) { _ in DefaultsPreferences(defaults: defaults) }
        try container.register(PageElementMemory.self) { _ in DefaultsPageElementMemory(defaults: defaults) }
        try container.register(ProblemReportStore.self) { _ in DefaultsProblemReportStore(defaults: defaults) }
        try container.register(ShortcutStore.self) { _ in DefaultsShortcutStore(defaults: defaults) }
        try container.register(ScreenShortcutStore.self) { _ in DefaultsScreenShortcutStore(defaults: defaults) }
    }
}

/// WebKit, AppKit, UserNotifications and the network.
struct PlatformAssembly: Assembly {
    func assemble(into container: Container) throws {
        try container.register(MailDeskDomain.Clock.self) { _ in SystemClock() }
        try container.register(EventLog.self, name: "notifications") { _ in OSEventLog(category: "notifications") }
        try container.register(EventLog.self, name: "unreadFeed") { _ in OSEventLog(category: "unreadFeed") }
        try container.register(EventLog.self, name: "gmailPage") { _ in OSEventLog(category: "gmailPage") }
        try container.register(EventLog.self, name: "pages") { _ in OSEventLog(category: "pages") }
        try container.register(MemoryPressureWatch.self) { _ in MemoryPressureWatch() }
        try container.register(NetworkWatch.self) { _ in NetworkWatch() }
        try container.register(WebKitDataStores.self) { _ in WebKitDataStores() }
        try container.register(WebsiteDataStores.self) { try $0.resolve(WebKitDataStores.self) }
        try container.register(WebPlatform.self) { r in
            WebPlatform(
                stores: try r.resolve(), preferences: try r.resolve(), clock: try r.resolve(),
                elementMemory: try r.resolve(), pageLog: try r.resolve(EventLog.self, name: "gmailPage"),
                problems: try r.resolve())
        }
        try container.register(GmailPageFactory.self) { try $0.resolve(WebPlatform.self) }
        try container.register(CrashWatch.self) { r in CrashWatch(problems: try r.resolve()) }
        try container.register(AppWindows.self) { try $0.resolve(WebPlatform.self) }
        try container.register(UserNotificationCenter.self) { _ in UserNotificationCenter() }
        try container.register(NoticeCenter.self) { try $0.resolve(UserNotificationCenter.self) }
        try container.register(ScheduledNotices.self) { try $0.resolve(UserNotificationCenter.self) }
        try container.register(DockBadge.self) { _ in AppDockBadge() }
        try container.register(LinkOpener.self) { _ in WorkspaceLinkOpener() }
        try container.register(Dialogs.self) { _ in AlertDialogs() }
        try container.register(DefaultEmailApp.self) { _ in WorkspaceDefaultEmailApp() }
        try container.register(GmailSettingReader.self) { r in
            GmailSettingPage(
                stores: try r.resolve(), memory: try r.resolve(),
                pageLog: try r.resolve(EventLog.self, name: "gmailPage"))
        }
        try container.register(UpdateSource.self) { _ in GitHubReleases(http: URLSessionHTTP()) }
        try container.register(UnreadFeedSource.self) { r in
            UnreadFeedClient(http: URLSessionHTTP(), log: try r.resolve(EventLog.self, name: "unreadFeed"))
        }
    }
}

/// The use cases, and the coordinator that ties them together.
struct DomainAssembly: Assembly {
    func assemble(into container: Container) throws {
        try container.register(ProblemsInteractor.self) { r in
            ProblemsInteractor(store: try r.resolve(), version: AboutTheApp.current().version)
        }
        try container.register(ShortcutsInteractor.self) { r in ShortcutsInteractor(store: try r.resolve()) }
        try container.register(ScreenShortcutsInteractor.self) { r in ScreenShortcutsInteractor(store: try r.resolve())
        }
        try container.register(AccountsInteractor.self) { r in
            AccountsInteractor(store: try r.resolve(), clock: try r.resolve())
        }
        try container.register(PagesInteractor.self) { r in
            PagesInteractor(factory: try r.resolve(), preferences: try r.resolve())
        }
        try container.register(ThemeInteractor.self) { r in
            ThemeInteractor(
                store: try r.resolve(), windows: try r.resolve(),
                selectedID: try r.resolve(AccountsInteractor.self).selectedID)
        }
        // The coordinator brings an account up at Gmail's setting; it exists only after this
        // interactor, so the call goes through the container's late lookup.
        try container.register(NotificationSetupInteractor.self) { r in
            NotificationSetupInteractor(
                accounts: try r.resolve(), stores: try r.resolve(), reader: try r.resolve(),
                notices: try r.resolve(), confirmations: try r.resolve(), preferences: try r.resolve(),
                dialogs: try r.resolve(), clock: try r.resolve(),
                log: try r.resolve(EventLog.self, name: "notifications"),
                showGmailSetting: { [weak container] id in
                    (try? container?.resolve(AppCoordinator.self))?.showGmailNotificationSetting(id)
                })
        }
        try container.register(UnreadInteractor.self) { r in
            let setup: NotificationSetupInteractor = try r.resolve()
            return UnreadInteractor(
                accounts: try r.resolve(), pages: try r.resolve(), stores: try r.resolve(), feed: try r.resolve(),
                notices: try r.resolve(), badge: try r.resolve(), clock: try r.resolve(),
                log: try r.resolve(EventLog.self, name: "notifications"),
                gmailNotificationsOff: { [weak setup] id in setup?.gmailOff.contains(id) == true })
        }
        try container.register(UpdatesInteractor.self) { r in
            let coordinator: AppCoordinator = try r.resolve()
            return UpdatesInteractor(
                source: try r.resolve(), preferences: try r.resolve(), dialogs: try r.resolve(), links: try r.resolve(),
                accounts: coordinator.accounts, tutorial: coordinator.tutorial, clock: try r.resolve(),
                log: try r.resolve(EventLog.self, name: "pages"), currentVersion: AboutTheApp.current().version)
        }
        try container.register(AppCoordinator.self) { r in
            let coordinator = AppCoordinator(
                accounts: try r.resolve(), pages: try r.resolve(), unread: try r.resolve(), theme: try r.resolve(),
                setup: try r.resolve(), stores: try r.resolve(), windows: try r.resolve(), dialogs: try r.resolve(),
                links: try r.resolve(), preferences: try r.resolve(), clock: try r.resolve(),
                log: try r.resolve(EventLog.self, name: "pages"))
            // Pages, windows and the memory watch report to the coordinator, which needs them first.
            try r.resolve(WebPlatform.self).coordinator = coordinator
            let notifications: UserNotificationCenter = try r.resolve()
            notifications.clicked = { [weak coordinator] id, note, conversation in
                coordinator?.noticeClicked(accountID: id, pageNote: note, conversation: conversation)
            }
            notifications.scheduledClicked = { [weak coordinator] group, id in
                coordinator?.scheduledNoticeClicked(group: group, id: id)
            }
            try r.resolve(MemoryPressureWatch.self).onPressure = { [weak coordinator] in coordinator?.memoryIsLow() }
            try r.resolve(NetworkWatch.self).onReturn = { [weak coordinator] in coordinator?.networkReturned() }
            return coordinator
        }
    }
}

/// The view models. The window's are singletons: there is one main window.
struct PresentationAssembly: Assembly {
    func assemble(into container: Container) throws {
        try container.register(MainWindowViewModel.self) { r in MainWindowViewModel(coordinator: try r.resolve()) }
        try container.register(SidebarViewModel.self) { r in SidebarViewModel(coordinator: try r.resolve()) }
        try container.register(ReadingPaneViewModel.self) { r in ReadingPaneViewModel(coordinator: try r.resolve()) }
        try container.register(PagerViewModel.self) { r in PagerViewModel(coordinator: try r.resolve()) }
        try container.register(TutorialViewModel.self) { r in TutorialViewModel(coordinator: try r.resolve()) }
        try container.register(ProblemReportViewModel.self) { r in
            ProblemReportViewModel(problems: try r.resolve(), links: try r.resolve(), about: AboutTheApp.current())
        }
        try container.register(NotificationSetupViewModel.self) { r in
            NotificationSetupViewModel(coordinator: try r.resolve())
        }
        try container.register(ShortcutsViewModel.self) { r in
            ShortcutsViewModel(shortcuts: try r.resolve(), screens: try r.resolve())
        }
        try container.register(SettingsViewModel.self) { r in
            SettingsViewModel(
                preferences: try r.resolve(), coordinator: try r.resolve(), defaultApp: try r.resolve(),
                updates: try r.resolve())
        }
    }
}
