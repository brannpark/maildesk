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
        #expect(screens.focusRequests == 1 && screens.homeRequests == 1)
        screens.hide()
        screens.hide()
        #expect(screens.shown == nil && changes == 2)
        // Nothing shown takes the keyboard.
        screens.focus()
        screens.goHome()
        #expect(screens.focusRequests == 1 && screens.homeRequests == 1)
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
