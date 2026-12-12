/// A small dependency injection container.
///
/// Registrations map a type (and an optional name, for several of one type) to a factory.
/// Only the composition root talks to the container: everything it builds takes its
/// dependencies through its initializer, so nothing reaches for the container at run time.
///
/// It is main-actor isolated, like the app's models and views it builds: factories may call
/// main-actor initializers, and no locking is needed.
@MainActor
public protocol Resolver: AnyObject {
    /// Builds or returns the registered instance of `type`.
    /// - Throws: `ContainerError` when nothing is registered, when the registrations depend on
    ///   each other in a circle, or whatever a factory throws.
    func resolve<T>(_ type: T.Type, name: String?) throws -> T
}

extension Resolver {
    public func resolve<T>(_ type: T.Type = T.self) throws -> T {
        try resolve(type, name: nil)
    }
}

/// How long a resolved instance lives.
public enum Lifetime: Sendable {
    /// A new instance on every resolve.
    case transient
    /// Built on the first resolve, then the same instance for the container's life.
    case singleton
}

public enum ContainerError: Error, Equatable, CustomStringConvertible {
    case notRegistered(String)
    case alreadyRegistered(String)
    /// The keys being resolved, outermost first, ending with the one that was asked for again.
    case circularDependency([String])
    /// A name must say something: an empty or blank one is refused rather than taken as no name.
    case invalidName

    public var description: String {
        switch self {
        case .notRegistered(let key): "Nothing registered for \(key)"
        case .alreadyRegistered(let key): "\(key) is already registered"
        case .circularDependency(let chain): "Circular dependency: \(chain.joined(separator: " → "))"
        case .invalidName: "A registration name can't be empty"
        }
    }
}

@MainActor
public final class Container: Resolver {
    private struct Key: Hashable {
        let type: ObjectIdentifier
        let name: String?
        let label: String

        init<T>(_ type: T.Type, name: String?) {
            self.type = ObjectIdentifier(type)
            self.name = name
            label = name.map { "\(T.self) (\($0))" } ?? "\(T.self)"
        }

        static func == (lhs: Key, rhs: Key) -> Bool { lhs.type == rhs.type && lhs.name == rhs.name }
        func hash(into hasher: inout Hasher) {
            hasher.combine(type)
            hasher.combine(name)
        }
    }

    private struct Registration {
        let lifetime: Lifetime
        let factory: (Resolver) throws -> Any
    }

    private let parent: Container?
    private var registrations: [Key: Registration] = [:]
    private var singletons: [Key: Any] = [:]
    /// Keys being built right now, to catch a registration that needs itself.
    private var resolving: [Key] = []

    public init() {
        parent = nil
    }

    private init(parent: Container) {
        self.parent = parent
    }

    /// A container that sees this one's registrations and can add or replace its own, e.g. a
    /// test swapping one service for a fake. What the parent builds stays the parent's.
    public func makeChild() -> Container {
        Container(parent: self)
    }

    /// Registers a factory.
    /// - Throws: `ContainerError.alreadyRegistered` when this container already has `type`
    ///   under `name` (a second registration is almost always a mistake; use `replace`), or
    ///   `.invalidName` for an empty or blank name.
    public func register<T>(
        _ type: T.Type = T.self, name: String? = nil, lifetime: Lifetime = .singleton,
        factory: @escaping (Resolver) throws -> T
    ) throws {
        let key = Key(type, name: try Self.checked(name))
        guard registrations[key] == nil else { throw ContainerError.alreadyRegistered(key.label) }
        registrations[key] = Registration(lifetime: lifetime) { try factory($0) }
    }

    /// Registers a factory in place of an existing one (or as the first), dropping an
    /// instance already built from the old one.
    /// - Throws: `ContainerError.invalidName` for an empty or blank name.
    public func replace<T>(
        _ type: T.Type = T.self, name: String? = nil, lifetime: Lifetime = .singleton,
        factory: @escaping (Resolver) throws -> T
    ) throws {
        let key = Key(type, name: try Self.checked(name))
        singletons[key] = nil
        registrations[key] = Registration(lifetime: lifetime) { try factory($0) }
    }

    /// Whether `type` can be resolved here, from this container or a parent.
    public func isRegistered<T>(_ type: T.Type, name: String? = nil) -> Bool {
        let key = Key(type, name: name)
        return registrations[key] != nil || parent?.isRegistered(type, name: name) == true
    }

    public func resolve<T>(_ type: T.Type, name: String?) throws -> T {
        let key = Key(type, name: try Self.checked(name))
        guard let registration = registrations[key] else {
            guard let parent else { throw ContainerError.notRegistered(key.label) }
            return try parent.resolve(type, name: name)
        }
        // Stored by resolve(_:name:) for this key, so it is a T.
        if let instance = singletons[key] { return instance as! T }  // swiftlint:disable:this force_cast
        guard !resolving.contains(key) else {
            throw ContainerError.circularDependency((resolving + [key]).map(\.label))
        }
        resolving.append(key)
        defer { resolving.removeLast() }
        // The factory returns T: register(_:factory:) only stores closures over T.
        let instance = try registration.factory(self) as! T  // swiftlint:disable:this force_cast
        if registration.lifetime == .singleton { singletons[key] = instance }
        return instance
    }

    private static func checked(_ name: String?) throws -> String? {
        guard let name else { return nil }
        guard !name.allSatisfy(\.isWhitespace) else { throw ContainerError.invalidName }
        return name
    }
}

/// A group of registrations, e.g. one per layer, applied to a container at launch.
@MainActor
public protocol Assembly {
    func assemble(into container: Container) throws
}

extension Container {
    /// Applies the assemblies in order; the first that throws stops the rest.
    public func apply(_ assemblies: [Assembly]) throws {
        for assembly in assemblies { try assembly.assemble(into: self) }
    }
}
