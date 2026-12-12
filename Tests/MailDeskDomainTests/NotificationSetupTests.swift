import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()
private let c = UUID()

@MainActor
struct NotificationSetupTests {
    private func world(_ ids: [UUID] = [a, b], confirmed: Set<UUID> = []) -> World {
        World(
            accounts: ids.map { Account(id: $0, customName: "Account \($0 == a ? "A" : $0 == b ? "B" : "C")") },
            confirmed: confirmed)
    }

    // MARK: macOS

    @Test func refreshSystemPublishesChangesOnly() async {
        let world = world()
        var published = 0
        let subscription = world.setup.$systemOff.dropFirst().sink { _ in published += 1 }
        await world.setup.refreshSystem()
        #expect(published == 0)
        world.notices.blocks = true
        await world.setup.refreshSystem()
        await world.setup.refreshSystem()
        #expect(world.setup.systemOff)
        #expect(world.setup.needsAttention)
        #expect(published == 1)
        world.notices.blocks = false
        await world.setup.refreshSystem()
        #expect(!world.setup.needsAttention)
        _ = subscription
    }

    @Test func noReminderWhileAllowed() async {
        let world = world()
        await world.setup.remindIfSystemOff()
        #expect(world.notices.authorizationRequests == 1)
        #expect(world.dialogs.systemReminders == 0)
    }

    @Test func noReminderWhenTheUserSaidSo() async {
        let world = world()
        world.notices.blocks = true
        world.preferences.skipNotificationReminder = true
        await world.setup.remindIfSystemOff()
        #expect(world.dialogs.systemReminders == 0)
        #expect(world.setup.systemOff)
    }

    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func reminderAnswers(open: Bool, dontAsk: Bool) async {
        let world = world()
        world.notices.blocks = true
        world.dialogs.systemAnswer = (open, dontAsk)
        await world.setup.remindIfSystemOff()
        #expect(world.dialogs.systemReminders == 1)
        #expect(world.notices.openedSettings == (open ? 1 : 0))
        #expect(world.preferences.skipNotificationReminder == dontAsk)
    }

    @Test func openSystemSettings() {
        let world = world()
        world.setup.openSystemSettings()
        #expect(world.notices.openedSettings == 1)
    }

    // MARK: Gmail's setting

    @Test func checksEveryUnconfirmedAccount() async {
        let world = world([a, b, c], confirmed: [b])
        world.reader.answers = [a: .on, c: .off]
        await world.setup.checkGmail()
        #expect(world.reader.reads == [a, c])
        #expect(world.setup.gmailOff == [c])
        #expect(world.confirmations.confirmed == [a, b])
        #expect(!world.setup.checking)
        #expect(world.setup.needsAttention)
        #expect(
            world.log.notes == [
                "Account 1: reading Gmail's notification setting",
                "Account 3: reading Gmail's notification setting",
            ])
    }

    @Test func turningOnAndOffUpdatesBoth() async {
        let world = world([a], confirmed: [a])
        world.reader.answers[a] = .off
        await world.setup.checkGmail([a])
        #expect(world.setup.gmailOff == [a])
        #expect(world.confirmations.confirmed.isEmpty)
        world.reader.answers[a] = .on
        await world.setup.checkGmail([a])
        #expect(world.setup.gmailOff.isEmpty)
        #expect(world.confirmations.confirmed == [a])
    }

    @Test func signedOutStoresAreNotRead() async {
        let world = world([a])
        world.reader.answers[a] = .off
        await world.setup.checkGmail([a])
        world.stores.cookies[a] = []
        await world.setup.checkGmail([a])
        #expect(world.reader.reads == [a])
        #expect(world.setup.gmailOff.isEmpty)
        #expect(world.log.notes.last == "Account 1: not checked, signed out")
        // Settled: selecting it doesn't check again.
        world.setup.accountSelected(a)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        #expect(world.reader.reads == [a])
    }

    @Test func gmailSendingToSignInClearsOff() async {
        let world = world([a])
        world.reader.answers[a] = .off
        await world.setup.checkGmail([a])
        world.reader.answers[a] = .signedOut
        await world.setup.checkGmail([a])
        #expect(world.setup.gmailOff.isEmpty)
        #expect(world.confirmations.confirmed.isEmpty)
    }

    @Test func unreadableSettingIsTriedAgainOnSelection() async {
        let world = world([a])
        world.reader.answers[a] = .some(nil)
        await world.setup.checkGmail([a])
        #expect(world.setup.gmailOff.isEmpty)
        world.reader.answers[a] = .off
        world.setup.accountSelected(a)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection - 1)
        #expect(world.reader.reads.count == 1)
        await world.clock.advance(by: 1)
        #expect(await eventually { world.setup.gmailOff == [a] })
        #expect(world.reader.reads.count == 2)
    }

    @Test func unknownAndRepeatedIdsAreReadOnce() async {
        let world = world([a])
        world.reader.answers[a] = .on
        await world.setup.checkGmail([c, a, a, c])
        #expect(world.reader.reads == [a])
        #expect(world.stores.cookieReads == [a])
    }

    @Test func accountRemovedDuringTheReadIsIgnored() async {
        let world = world([a])
        world.reader.answers[a] = .off
        world.reader.during = { _ in world.accounts.remove(a) }
        await world.setup.checkGmail([a])
        #expect(world.setup.gmailOff.isEmpty)
    }

    @Test func oneReadAtATimeAndCallersShareTheQueue() async {
        let world = world([a, b, c])
        world.reader.holds = true
        world.reader.answers = [a: .off, b: .off, c: .on]
        let first = Task { await world.setup.checkGmail([a, b]) }
        #expect(await eventually { world.reader.waitingCount == 1 })
        #expect(world.setup.checking)
        let second = Task { await world.setup.checkGmail([b, c]) }
        await settle()
        // Still one page at a time, and b is queued once.
        #expect(world.reader.waitingCount == 1)
        for _ in 0..<3 {
            #expect(await eventually { world.reader.waitingCount == 1 })
            world.reader.release()
        }
        await first.value
        await second.value
        #expect(world.reader.reads == [a, b, c])
        #expect(world.setup.gmailOff == [a, b])
        #expect(!world.setup.checking)
    }

    @Test func forgetDropsWhatWasKnownAndQueued() async {
        let world = world([a, b])
        world.reader.answers = [a: .off, b: .off]
        await world.setup.checkGmail([a])
        world.setup.forget(a)
        #expect(world.setup.gmailOff.isEmpty)
        // Queued behind a held read, then forgotten: never read.
        world.reader.holds = true
        let check = Task { await world.setup.checkGmail([b, a]) }
        #expect(await eventually { world.reader.waitingCount == 1 })
        world.setup.forget(a)
        world.reader.release()
        await check.value
        #expect(world.reader.reads == [a, b])
        // Forgotten means unsettled: selecting it checks again.
        world.reader.holds = false
        world.setup.accountSelected(a)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        #expect(await eventually { world.reader.reads == [a, b, a] })
    }

    // MARK: Selection

    @Test func selectionChecksLater() async {
        let world = world([a])
        world.reader.answers[a] = .on
        world.setup.accountSelected(a)
        #expect(world.reader.reads.isEmpty)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        #expect(await eventually { world.confirmations.confirmed == [a] })
        // Confirmed accounts aren't read again.
        world.setup.accountSelected(a)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        #expect(world.reader.reads == [a])
    }

    @Test func selectionSkipsQueuedAccounts() async {
        let world = world([a, b])
        world.reader.holds = true
        let check = Task { await world.setup.checkGmail([a, b]) }
        #expect(await eventually { world.reader.waitingCount == 1 })
        world.setup.accountSelected(b)
        #expect(world.clock.sleeping == 0)
        world.reader.release()
        #expect(await eventually { world.reader.waitingCount == 1 })
        world.reader.release()
        await check.value
    }

    @Test func selectionWaitEndsQuietlyWhenSettledMeanwhile() async {
        let world = world([a])
        world.reader.answers[a] = .off
        world.setup.accountSelected(a)
        await world.setup.checkGmail([a])
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        await settle()
        #expect(world.reader.reads == [a])
    }

    @Test func selectingAnUnknownAccountReadsNothing() async {
        let world = world([a])
        world.setup.accountSelected(c)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        await settle()
        #expect(world.reader.reads.isEmpty)
    }

    // MARK: Reminder

    @Test func reminderNamesAccountsInSidebarOrder() async {
        let world = world([a, b, c])
        world.reader.answers = [a: .off, b: .on, c: .off]
        await world.setup.checkGmail([c, b, a])
        world.setup.remindAboutGmail()
        #expect(world.dialogs.gmailReminders == [["Account A", "Account C"]])
        #expect(!world.preferences.skipGmailNotificationReminder)
        #expect(world.windows.broughtToFront == 0)
    }

    @Test func noReminderWithoutAccountsOff() {
        let world = world()
        world.setup.remindAboutGmail()
        #expect(world.dialogs.gmailReminders.isEmpty)
    }

    @Test func noReminderWhileMacOSBlocksOrTheUserSaidSo() async {
        let world = world([a])
        world.reader.answers[a] = .off
        await world.setup.checkGmail()
        world.notices.blocks = true
        await world.setup.refreshSystem()
        world.setup.remindAboutGmail()
        world.notices.blocks = false
        await world.setup.refreshSystem()
        world.preferences.skipGmailNotificationReminder = true
        world.setup.remindAboutGmail()
        #expect(world.dialogs.gmailReminders.isEmpty)
    }

    @Test func reminderCanOpenGmailsSettingAndStopAsking() async {
        let world = world([a, b])
        world.reader.answers = [a: .on, b: .off]
        await world.setup.checkGmail()
        world.dialogs.gmailAnswer = (openSettings: true, dontAskAgain: true)
        world.setup.remindAboutGmail()
        #expect(world.preferences.skipGmailNotificationReminder)
        #expect(world.accounts.selectedID == b)
        #expect(world.windows.broughtToFront == 1)
        #expect(world.fakePage(b)?.calls.last == .showNotificationSetting)
    }

    @Test func openGmailSettingOfUnknownAccountDoesNothing() {
        let world = world([a])
        world.setup.openGmailSetting(c)
        #expect(world.windows.broughtToFront == 0)
        #expect(world.pages.pageIDs.isEmpty)
    }

    // MARK: Leaving Gmail's settings

    @Test func leavingSettingsRereadsAnAccountThatWasOff() async {
        let world = world([a, b])
        world.reader.answers = [a: .off, b: .on]
        await world.setup.checkGmail()
        world.reader.answers[a] = .on
        world.setup.settingsLeft(b)
        world.setup.settingsLeft(c)
        world.setup.settingsLeft(a)
        #expect(await eventually { world.setup.gmailOff.isEmpty })
        #expect(world.reader.reads == [a, b, a])
    }
}

/// Accounts found off aren't read again at every launch: that loads a whole Gmail page.
@MainActor
struct NotificationOffMemoryTests {
    private func world(_ ids: [UUID] = [a, b]) -> World {
        World(accounts: ids.map { Account(id: $0, customName: "Name") })
    }

    @Test func foundOffIsRememberedWithItsTime() async {
        let world = world()
        world.reader.answers = [a: .off, b: .on]
        await world.setup.checkGmail()
        #expect(world.confirmations.foundOff == [a: world.clock.now])
        world.reader.answers[a] = .on
        await world.setup.checkGmail([a])
        #expect(world.confirmations.foundOff.isEmpty)
    }

    @Test func recentlyOffIsOffWithoutReading() async {
        let world = world()
        world.confirmations.foundOff = [a: world.clock.now.addingTimeInterval(-3600)]
        world.reader.answers = [a: .on, b: .on]
        await world.setup.checkGmail()
        #expect(world.reader.reads == [b])
        #expect(world.setup.gmailOff == [a])
        // Settled: selecting it doesn't read it either.
        world.setup.accountSelected(a)
        await world.clock.advance(by: NotificationSetupInteractor.checkAfterSelection)
        #expect(world.reader.reads == [b])
        // Asked for by name (leaving Gmail's settings, the "!"), it is read.
        await world.setup.checkGmail([a])
        #expect(world.reader.reads == [b, a])
        #expect(world.setup.gmailOff.isEmpty)
    }

    /// A day ago (`offKnownFor`), longer, or ahead of the clock.
    @Test(arguments: [-86_400, -86_401, 60] as [TimeInterval])
    func staleOrFutureTimesAreReadAgain(offset: TimeInterval) async {
        #expect(NotificationSetupInteractor.offKnownFor == 86_400)
        let world = world([a])
        world.confirmations.foundOff = [a: world.clock.now.addingTimeInterval(offset)]
        world.reader.answers = [a: .off]
        await world.setup.checkGmail()
        #expect(world.reader.reads == [a])
        #expect(world.confirmations.foundOff == [a: world.clock.now])
    }

    @Test func signedOutAndForgottenDropTheTime() async {
        let world = world()
        world.reader.answers = [a: .off, b: .off]
        await world.setup.checkGmail()
        world.reader.answers[a] = .signedOut
        await world.setup.checkGmail([a])
        world.setup.forget(b)
        #expect(world.confirmations.foundOff.isEmpty)
    }
}
