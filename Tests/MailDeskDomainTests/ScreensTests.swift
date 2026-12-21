import Foundation
import Testing

@testable import MailDeskDomain

@MainActor
struct ScreensTests {
    let plan = Screen(id: "plan", title: "Plan", systemImage: "star")

    @Test func screensAreAddedOnceAndShownByID() {
        let world = World(accounts: [Account(email: "ann@example.com"), Account(email: "bob@example.com")])
        let screens = world.coordinator.screens
        screens.add(plan)
        screens.add(Screen(id: "plan", title: "Other", systemImage: "x"))
        #expect(screens.all == [plan] && screens.shown == nil)
        screens.show("unknown")
        #expect(screens.shownID == nil)
        var changes = 0
        let watch = screens.$shownID.dropFirst().sink { _ in changes += 1 }
        screens.show("plan")
        screens.show("plan")
        #expect(screens.shown == plan && changes == 1)
        screens.focus()
        screens.goHome()
        screens.reload()
        #expect(screens.focusRequests == 1 && screens.homeRequests == 1 && screens.reloadRequests == 1)
        screens.hide()
        screens.hide()
        #expect(screens.shown == nil && changes == 2)
        // Nothing shown takes the keyboard.
        screens.focus()
        screens.goHome()
        screens.reload()
        #expect(screens.focusRequests == 1 && screens.homeRequests == 1 && screens.reloadRequests == 1)
        watch.cancel()
    }

    @Test func choosingAnAccountShowsItsMail() {
        let ann = Account(email: "ann@example.com")
        let bob = Account(email: "bob@example.com")
        let world = World(accounts: [ann, bob])
        let screens = world.coordinator.screens
        screens.add(plan)
        screens.show("plan")
        world.accounts.select(world.accounts.selectedID ?? ann.id)
        #expect(screens.shownID == "plan")
        world.accounts.select(world.accounts.selectedID == ann.id ? bob.id : ann.id)
        #expect(screens.shownID == nil)
    }

    @Test func aScheduledNoticeClickedGoesToItsGroup() {
        let world = World(accounts: [Account(email: "ann@example.com")])
        var clicked: [String] = []
        world.coordinator.onScheduledNoticeClick(group: "plan") { clicked.append($0) }
        world.coordinator.scheduledNoticeClicked(group: "plan", id: "a")
        world.coordinator.scheduledNoticeClicked(group: "other", id: "b")
        #expect(clicked == ["a"] && world.windows.broughtToFront == 2)
    }

    @Test func pluginLinksOpenInTheBrowserLikeOtherLinks() {
        let world = World()
        let link = URL(string: "https://example.com/item")!
        world.preferences.openLinksInChrome = true
        world.coordinator.openLink(link)
        #expect(world.links.browser.map(\.url) == [link] && world.links.browser.first?.chrome == true)
    }

    @Test func aNoticeKeepsWhatItWasGiven() {
        let date = Date(timeIntervalSince1970: 100)
        let notice = ScheduledNotice(id: "a", title: "T", subtitle: "S", body: "B", date: date)
        #expect(notice.id == "a" && notice.title == "T" && notice.subtitle == "S" && notice.body == "B")
        #expect(notice.date == date)
    }
}

@MainActor
struct AccountScreensTests {
    let kept = Screen(id: "kept", title: "Kept", systemImage: "tray")
    let plan = Screen(id: "plan", title: "Plan", systemImage: "star")

    @Test func accountScreensAreListedPerAccount() {
        let ann = Account(email: "ann@example.com")
        let bob = Account(email: "bob@example.com")
        let world = World(accounts: [ann, bob])
        let screens = world.coordinator.screens
        screens.add(plan)
        screens.addAccountScreen(kept)
        // Ids are one namespace: neither kind takes another's.
        screens.addAccountScreen(Screen(id: "plan", title: "Again", systemImage: "x"))
        screens.add(Screen(id: "kept", title: "Again", systemImage: "x"))
        screens.addAccountScreen(Screen(id: "kept", title: "Again", systemImage: "x"))
        #expect(screens.all == [plan] && screens.accountScreens == [kept])
        #expect(screens.screens(for: ann.id).isEmpty)
        screens.list("kept", for: [ann.id])
        screens.list("plan", for: [ann.id])
        screens.list("nothing", for: [ann.id])
        #expect(screens.screens(for: ann.id) == [kept] && screens.screens(for: bob.id).isEmpty)
        var changes = 0
        let watch = screens.$listed.dropFirst().sink { _ in changes += 1 }
        screens.list("kept", for: [ann.id])
        #expect(changes == 0)
        watch.cancel()
        // Account screens aren't shown as app-wide ones, nor app-wide ones for an account.
        screens.show("kept")
        screens.show("plan", for: ann.id)
        #expect(screens.shownID == nil)
    }

    @Test func anAccountScreenComesUpWithItsAccount() {
        let ann = Account(email: "ann@example.com")
        let bob = Account(email: "bob@example.com")
        let world = World(accounts: [ann, bob], lastSelection: ann.id)
        let screens = world.coordinator.screens
        screens.add(plan)
        screens.addAccountScreen(kept)
        world.coordinator.showAccountScreen("kept", of: bob.id)
        #expect(world.accounts.selectedID == bob.id)
        #expect(screens.shown == kept && screens.shownAccount == bob.id)
        // Shown again: nothing changes; for the other account it moves along.
        var changes = 0
        let watch = screens.$shownID.dropFirst().sink { _ in changes += 1 }
        world.coordinator.showAccountScreen("kept", of: bob.id)
        #expect(changes == 0)
        world.coordinator.showAccountScreen("kept", of: ann.id)
        #expect(screens.shownAccount == ann.id && screens.shownID == "kept")
        watch.cancel()
        // An app-wide screen after it, and an unknown account.
        screens.show("plan")
        #expect(screens.shown == plan && screens.shownAccount == nil)
        world.coordinator.showAccountScreen("kept", of: UUID())
        #expect(screens.shown == plan)
        world.coordinator.showAccountScreen("kept", of: ann.id)
        screens.hide()
        #expect(screens.shownID == nil && screens.shownAccount == nil)
    }
}
