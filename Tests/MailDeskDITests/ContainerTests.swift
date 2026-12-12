import Testing

@testable import MailDeskDI

@MainActor
private protocol Greeter: AnyObject {
    var greeting: String { get }
}

@MainActor
private final class Hello: Greeter {
    let greeting = "hello"
}

@MainActor
private final class Counter {
    static var made = 0
    let serial: Int
    init() {
        Counter.made += 1
        serial = Counter.made
    }
}

@MainActor
private final class NeedsGreeter {
    let greeter: Greeter
    init(greeter: Greeter) { self.greeter = greeter }
}

private struct Point: Equatable {
    var x: Int
}

private struct Failure: Error, Equatable {}

@MainActor
private final class Ping { init(_: Pong) {} }
@MainActor
private final class Pong { init(_: Ping) {} }

@MainActor
struct ContainerTests {
    // MARK: Lifetimes

    @Test func singletonIsBuiltOnceAndShared() throws {
        let container = Container()
        try container.register(Counter.self, lifetime: .singleton) { _ in Counter() }
        let first: Counter = try container.resolve()
        let second: Counter = try container.resolve()
        #expect(first === second)
    }

    @Test func singletonIsTheDefaultLifetime() throws {
        let container = Container()
        try container.register(Counter.self) { _ in Counter() }
        #expect(try container.resolve(Counter.self) === container.resolve(Counter.self))
    }

    @Test func singletonIsBuiltLazily() throws {
        let container = Container()
        let before = Counter.made
        try container.register(Counter.self) { _ in Counter() }
        #expect(Counter.made == before)
        _ = try container.resolve(Counter.self)
        #expect(Counter.made == before + 1)
    }

    @Test func transientIsNewEveryTime() throws {
        let container = Container()
        try container.register(Counter.self, lifetime: .transient) { _ in Counter() }
        let first = try container.resolve(Counter.self)
        let second = try container.resolve(Counter.self)
        #expect(first !== second)
        #expect(second.serial == first.serial + 1)
    }

    @Test func valueTypesResolve() throws {
        let container = Container()
        try container.register(Point.self) { _ in Point(x: 3) }
        #expect(try container.resolve(Point.self) == Point(x: 3))
    }

    // MARK: Protocols and dependencies

    @Test func protocolRegistrationResolvesTheImplementation() throws {
        let container = Container()
        try container.register(Greeter.self) { _ in Hello() }
        #expect(try container.resolve(Greeter.self).greeting == "hello")
    }

    @Test func factoriesResolveTheirDependencies() throws {
        let container = Container()
        try container.register(Greeter.self) { _ in Hello() }
        try container.register(NeedsGreeter.self) { try NeedsGreeter(greeter: $0.resolve()) }
        let built = try container.resolve(NeedsGreeter.self)
        #expect(built.greeter === (try container.resolve(Greeter.self)))
    }

    @Test func missingDependencyNamesWhatIsMissing() throws {
        let container = Container()
        try container.register(NeedsGreeter.self) { try NeedsGreeter(greeter: $0.resolve()) }
        #expect(throws: ContainerError.notRegistered("Greeter")) {
            try container.resolve(NeedsGreeter.self)
        }
    }

    // MARK: Names

    @Test func namesKeepRegistrationsOfOneTypeApart() throws {
        let container = Container()
        try container.register(Point.self) { _ in Point(x: 0) }
        try container.register(Point.self, name: "one") { _ in Point(x: 1) }
        try container.register(Point.self, name: "two") { _ in Point(x: 2) }
        #expect(try container.resolve(Point.self).x == 0)
        #expect(try container.resolve(Point.self, name: "one").x == 1)
        #expect(try container.resolve(Point.self, name: "two").x == 2)
    }

    @Test func unknownNameIsNotRegisteredEvenWhenTheTypeIs() throws {
        let container = Container()
        try container.register(Point.self) { _ in Point(x: 0) }
        #expect(throws: ContainerError.notRegistered("Point (other)")) {
            try container.resolve(Point.self, name: "other")
        }
    }

    @Test(arguments: ["", " ", "\t\n", "\u{00A0}"])
    func blankNamesAreRefused(name: String) throws {
        let container = Container()
        #expect(throws: ContainerError.invalidName) {
            try container.register(Point.self, name: name) { _ in Point(x: 0) }
        }
        #expect(throws: ContainerError.invalidName) {
            try container.replace(Point.self, name: name) { _ in Point(x: 0) }
        }
        #expect(throws: ContainerError.invalidName) {
            try container.resolve(Point.self, name: name)
        }
        #expect(!container.isRegistered(Point.self, name: name))
    }

    @Test func namesAreCaseSensitive() throws {
        let container = Container()
        try container.register(Point.self, name: "Main") { _ in Point(x: 1) }
        #expect(!container.isRegistered(Point.self, name: "main"))
    }

    // MARK: Registering twice

    @Test func secondRegistrationIsRefused() throws {
        let container = Container()
        try container.register(Point.self) { _ in Point(x: 1) }
        #expect(throws: ContainerError.alreadyRegistered("Point")) {
            try container.register(Point.self) { _ in Point(x: 2) }
        }
        #expect(throws: ContainerError.alreadyRegistered("Point (n)")) {
            try container.register(Point.self, name: "n") { _ in Point(x: 2) }
            try container.register(Point.self, name: "n") { _ in Point(x: 3) }
        }
        // The first registration still stands.
        #expect(try container.resolve(Point.self).x == 1)
    }

    @Test func replaceSwapsTheFactoryAndDropsTheBuiltInstance() throws {
        let container = Container()
        try container.register(Counter.self) { _ in Counter() }
        let old = try container.resolve(Counter.self)
        try container.replace(Counter.self) { _ in Counter() }
        let new = try container.resolve(Counter.self)
        #expect(old !== new)
        #expect(new === (try container.resolve(Counter.self)))
    }

    @Test func replaceWorksAsAFirstRegistration() throws {
        let container = Container()
        try container.replace(Point.self, lifetime: .transient) { _ in Point(x: 9) }
        #expect(try container.resolve(Point.self).x == 9)
    }

    // MARK: Circles

    @Test func mutualDependencyIsReportedWithItsChain() throws {
        let container = Container()
        try container.register(Ping.self) { try Ping($0.resolve()) }
        try container.register(Pong.self) { try Pong($0.resolve()) }
        #expect(throws: ContainerError.circularDependency(["Ping", "Pong", "Ping"])) {
            try container.resolve(Ping.self)
        }
    }

    @Test func selfDependencyIsReported() throws {
        let container = Container()
        try container.register(Point.self, lifetime: .transient) { resolver in
            try resolver.resolve(Point.self)
        }
        #expect(throws: ContainerError.circularDependency(["Point", "Point"])) {
            try container.resolve(Point.self)
        }
    }

    @Test func containerRecoversAfterACircle() throws {
        let container = Container()
        try container.register(Ping.self) { try Ping($0.resolve()) }
        try container.register(Pong.self) { try Pong($0.resolve()) }
        _ = try? container.resolve(Ping.self)
        try container.register(Point.self) { _ in Point(x: 1) }
        // Nothing is left half-resolved: an unrelated type still builds, and the circle is
        // reported the same way again rather than as a different chain.
        #expect(try container.resolve(Point.self).x == 1)
        #expect(throws: ContainerError.circularDependency(["Pong", "Ping", "Pong"])) {
            try container.resolve(Pong.self)
        }
    }

    // MARK: Failing factories

    @Test func factoryErrorsPassThroughAndNothingIsCached() throws {
        let container = Container()
        var fail = true
        try container.register(Point.self) { _ in
            if fail { throw Failure() }
            return Point(x: 5)
        }
        #expect(throws: Failure()) { try container.resolve(Point.self) }
        fail = false
        #expect(try container.resolve(Point.self).x == 5)
    }

    // MARK: Children

    @Test func childSeesTheParentsRegistrations() throws {
        let parent = Container()
        try parent.register(Counter.self) { _ in Counter() }
        let child = parent.makeChild()
        #expect(child.isRegistered(Counter.self))
        // The parent's singleton is the parent's: the child gets the same instance.
        #expect(try child.resolve(Counter.self) === parent.resolve(Counter.self))
    }

    @Test func childOverridesWithoutTouchingTheParent() throws {
        let parent = Container()
        try parent.register(Point.self) { _ in Point(x: 1) }
        let child = parent.makeChild()
        try child.register(Point.self) { _ in Point(x: 2) }
        #expect(try child.resolve(Point.self).x == 2)
        #expect(try parent.resolve(Point.self).x == 1)
    }

    @Test func parentDoesNotSeeTheChildsRegistrations() throws {
        let parent = Container()
        let child = parent.makeChild()
        try child.register(Point.self) { _ in Point(x: 2) }
        #expect(!parent.isRegistered(Point.self))
        #expect(throws: ContainerError.notRegistered("Point")) { try parent.resolve(Point.self) }
    }

    @Test func nothingRegisteredAnywhere() throws {
        let child = Container().makeChild()
        #expect(!child.isRegistered(Point.self))
        #expect(throws: ContainerError.notRegistered("Point")) { try child.resolve(Point.self) }
    }

    // MARK: Assemblies

    private struct Registers: Assembly {
        let x: Int
        let name: String
        func assemble(into container: Container) throws {
            try container.register(Point.self, name: name) { _ in Point(x: x) }
        }
    }

    private struct Fails: Assembly {
        func assemble(into container: Container) throws { throw Failure() }
    }

    @Test func assembliesApplyInOrder() throws {
        let container = Container()
        try container.apply([Registers(x: 1, name: "a"), Registers(x: 2, name: "b")])
        #expect(try container.resolve(Point.self, name: "a").x == 1)
        #expect(try container.resolve(Point.self, name: "b").x == 2)
    }

    @Test func aFailingAssemblyStopsTheRest() throws {
        let container = Container()
        #expect(throws: Failure()) {
            try container.apply([Registers(x: 1, name: "a"), Fails(), Registers(x: 2, name: "b")])
        }
        #expect(container.isRegistered(Point.self, name: "a"))
        #expect(!container.isRegistered(Point.self, name: "b"))
    }

    @Test func assembliesClashingAreRefused() throws {
        let container = Container()
        #expect(throws: ContainerError.alreadyRegistered("Point (a)")) {
            try container.apply([Registers(x: 1, name: "a"), Registers(x: 2, name: "a")])
        }
    }

    // MARK: Messages

    @Test func errorsDescribeThemselves() {
        #expect(ContainerError.notRegistered("A").description == "Nothing registered for A")
        #expect(ContainerError.alreadyRegistered("A").description == "A is already registered")
        #expect(ContainerError.circularDependency(["A", "B", "A"]).description == "Circular dependency: A → B → A")
        #expect(ContainerError.invalidName.description == "A registration name can't be empty")
    }
}
