// swift-tools-version:5.10
// Tools 5.10 keeps the Swift 5 language mode; the string form of the platform lets the
// manifest name macOS 26, which this tools version has no constant for.
import PackageDescription

// Layers, inner to outer. Each target may only use the ones listed as its dependencies, so the
// compiler keeps the direction: Domain knows nothing of WebKit, AppKit, SwiftUI or storage.
//   MailDeskDI            dependency injection container
//   MailDeskDomain        entities, rules, use cases and the ports they need (Foundation and Combine only)
//   MailDeskData          ports implemented on storage and Gmail's data (titles, feed, page messages)
//   MailDeskPresentation  view models (no SwiftUI)
//   MailDeskPlatform      WebKit, AppKit and UserNotifications adapters
//   MailDesk              SwiftUI views and the composition root
// DI, Domain, Data and Presentation are held to full test coverage (Scripts/coverage.sh).
let package = Package(
    name: "MailDesk",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "MailDeskDI"),
        .target(name: "MailDeskDomain"),
        .target(name: "MailDeskData", dependencies: ["MailDeskDomain"]),
        .target(name: "MailDeskPresentation", dependencies: ["MailDeskDomain"]),
        .target(name: "MailDeskPlatform", dependencies: ["MailDeskDomain", "MailDeskData", "MailDeskPresentation"]),
        .executableTarget(
            name: "MailDesk",
            dependencies: ["MailDeskDI", "MailDeskDomain", "MailDeskData", "MailDeskPresentation", "MailDeskPlatform"],
            path: "Sources/MailDesk"),
        .testTarget(name: "MailDeskDITests", dependencies: ["MailDeskDI"]),
        .testTarget(name: "MailDeskDomainTests", dependencies: ["MailDeskDomain"]),
        .testTarget(name: "MailDeskDataTests", dependencies: ["MailDeskData", "MailDeskDomain"]),
        .testTarget(name: "MailDeskPresentationTests", dependencies: ["MailDeskPresentation", "MailDeskDomain"]),
        // Runs the page scripts in a WKWebView against made-up pages; not part of the coverage check.
        .testTarget(
            name: "MailDeskPlatformTests", dependencies: ["MailDeskPlatform", "MailDeskData", "MailDeskDomain"]),
    ]
)
