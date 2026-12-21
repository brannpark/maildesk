import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()

@MainActor
struct ActionBarButtonTests {
    private let icon = "M5 3h14v18l-7-4-7 4z"

    @Test func aButtonNeedsAPlainIdATitleAndPathData() {
        let button = ActionBarButton(id: "keep-offline", title: "  Keep Offline ", iconPath: icon)
        #expect(button?.title == "Keep Offline")
        #expect(button?.id == "keep-offline")
        for (id, title, path) in [
            ("", "T", icon), ("a b", "T", icon), ("ë", "T", icon), (String(repeating: "a", count: 41), "T", icon),
            ("id", "   ", icon), ("id", String(repeating: "t", count: 81), icon),
            ("id", "T", ""), ("id", "T", "M0 0\"/><script>"), ("id", "T", String(repeating: "1", count: 4001)),
        ] {
            #expect(ActionBarButton(id: id, title: title, iconPath: path) == nil)
        }
    }

    @Test func onlyHexThreadIdsCountOnceEach() {
        let ids = ActionBarButton.conversationIDs(["18D2F", "18d2f", "", "xyz", "1234567890abcdef12345", "abc"])
        #expect(ids == ["18d2f", "abc"])
        let many = (0..<150).map { String($0, radix: 16) }
        #expect(ActionBarButton.conversationIDs(many).count == ActionBarButton.maxConversations)
    }

    @Test func pressesGoToTheirButtonsHandler() {
        let buttons = ActionBarButtons()
        var pressed: [(UUID, [String])] = []
        let keep = ActionBarButton(id: "keep", title: "Keep", iconPath: icon)!
        buttons.add(keep) { pressed.append(($0, $1)) }
        // A second with the same id is ignored, its handler too.
        buttons.add(ActionBarButton(id: "keep", title: "Other", iconPath: icon)!) { _, _ in Issue.record("second") }
        #expect(buttons.all == [keep])
        buttons.pressed("keep", conversations: ["A1", "a1", "nothex"], for: a)
        buttons.pressed("keep", conversations: ["nothex"], for: a)
        buttons.pressed("unknown", conversations: ["a1"], for: a)
        #expect(pressed.count == 1)
        #expect(pressed.first?.0 == a && pressed.first?.1 == ["a1"])
    }
}

@MainActor
struct ReachabilityTests {
    private func world() -> World {
        World(accounts: [Account(id: a), Account(id: b)], lastSelection: a, confirmed: [a, b])
    }

    @Test func offlineFailuresAreToldFromOthers() {
        #expect(NetworkFailure.isOffline(domain: NSURLErrorDomain, code: URLError.notConnectedToInternet.rawValue))
        #expect(NetworkFailure.isOffline(domain: NSURLErrorDomain, code: URLError.timedOut.rawValue))
        #expect(!NetworkFailure.isOffline(domain: NSURLErrorDomain, code: URLError.cancelled.rawValue))
        #expect(!NetworkFailure.isOffline(domain: "WebKitErrorDomain", code: URLError.notConnectedToInternet.rawValue))
        #expect(!NetworkFailure.isOffline(domain: NSURLErrorDomain, code: 123_456))
    }

    @Test func aPageWithoutAConnectionIsMarkedUntilItArrives() {
        let world = world()
        world.coordinator.start()
        world.unread.stopPolling()
        // Without a page, or for another reason than the connection, nothing is marked.
        world.coordinator.pageFailed(for: b, offline: true)
        world.coordinator.pageFailed(for: a, offline: false)
        #expect(world.pages.unreachable.isEmpty)
        world.coordinator.pageFailed(for: a, offline: true)
        world.coordinator.pageFailed(for: a, offline: true)
        #expect(world.pages.unreachable == [a])
        #expect(world.pageLog.notes.filter { $0.contains("can't reach Gmail") }.count == 1)
        world.coordinator.pageArrived(for: a)
        world.coordinator.pageArrived(for: a)
        #expect(world.pages.unreachable.isEmpty)
    }

    @Test func unreachablePagesTryAgain() {
        let world = world()
        world.coordinator.start()
        world.unread.stopPolling()
        world.accounts.select(b)
        world.coordinator.pageFailed(for: a, offline: true)
        world.coordinator.pageFailed(for: b, offline: true)
        // The network is back: both load again.
        world.coordinator.networkReturned()
        #expect(world.fakePage(a)?.calls.filter { $0 == .reload }.count == 1)
        #expect(world.fakePage(b)?.calls.filter { $0 == .reload }.count == 1)
        // Chosen again, an unreachable account's page tries once more.
        world.accounts.select(a)
        #expect(world.fakePage(a)?.calls.filter { $0 == .reload }.count == 2)
        // A page closed takes its mark along.
        world.pages.forget(a)
        #expect(world.pages.unreachable == [b])
        world.coordinator.retryPage(a)
    }
}

@MainActor
struct ShowConversationTests {
    @Test func aThreadIdBecomesTheInboxConversation() {
        #expect(GmailLinks.conversation(threadID: "18D2F") == "#inbox/18d2f")
        #expect(GmailLinks.conversation(threadID: "") == nil)
        #expect(GmailLinks.conversation(threadID: "x1") == nil)
        #expect(GmailLinks.conversation(threadID: String(repeating: "a", count: 17)) == nil)
    }

    @Test func theAccountComesUpWithTheConversation() {
        let world = World(accounts: [Account(id: a), Account(id: b)], lastSelection: a, confirmed: [a, b])
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.screens.add(Screen(id: "kept", title: "Kept", systemImage: "tray"))
        world.coordinator.screens.show("kept")
        // A page already open shows it in place; one made for it loads at it.
        world.coordinator.showConversation(threadID: "a1", of: a)
        #expect(world.fakePage(a)?.calls.last == .openMailbox("#inbox/a1"))
        #expect(world.coordinator.screens.shownID == nil)
        world.coordinator.showConversation(threadID: "b2", of: b)
        #expect(world.accounts.selectedID == b)
        #expect(world.fakePage(b)?.calls.contains(.load(GmailLinks.inbox(at: "#inbox/b2"))) == true)
        // Unknown accounts and ids that aren't Gmail's do nothing.
        let before = world.windows.broughtToFront
        world.coordinator.showConversation(threadID: "zz", of: a)
        world.coordinator.showConversation(threadID: "a1", of: UUID())
        #expect(world.windows.broughtToFront == before)
    }
}
