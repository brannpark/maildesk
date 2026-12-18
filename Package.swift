// swift-tools-version:5.10
// Tools 5.10 keeps the Swift 5 language mode. macOS 14 is the oldest MailDesk runs on: each
// account's own website data store (`WKWebsiteDataStore(forIdentifier:)`) needs it.
import PackageDescription

// Layers, inner to outer. Each target may only use the ones listed as its dependencies, so the
// compiler keeps the direction: Domain knows nothing of WebKit, AppKit, SwiftUI or storage.
//   MailDeskDI            dependency injection container
//   MailDeskDomain        entities, rules, use cases and the ports they need (Foundation and Combine only)
//   MailDeskData          ports implemented on storage and Gmail's data (titles, feed, page messages)
//   MailDeskPresentation  view models (no SwiftUI)
//   MailDeskPlatform      WebKit, AppKit and UserNotifications adapters
//   MailDeskAppKit        SwiftUI views, the composition root and the plugin interface
//   MailDesk              the executable: MailDeskAppKit without plugins
// MailDesk Pro (a private package) depends on the libraries below and adds its plugins.
// DI, Domain, Data and Presentation are held to full test coverage (Scripts/coverage.sh).
let package = Package(
    name: "MailDesk",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MailDesk", targets: ["MailDesk"]),
        // One library per layer, so MailDesk Pro's layers can depend on the same ones as here.
        .library(name: "MailDeskDI", targets: ["MailDeskDI"]),
        .library(name: "MailDeskDomain", targets: ["MailDeskDomain"]),
        .library(name: "MailDeskData", targets: ["MailDeskData"]),
        .library(name: "MailDeskPresentation", targets: ["MailDeskPresentation"]),
        .library(name: "MailDeskPlatform", targets: ["MailDeskPlatform"]),
        .library(name: "MailDeskAppKit", targets: ["MailDeskAppKit"]),
    ],
    targets: [
        .target(name: "MailDeskDI"),
        .target(name: "MailDeskDomain"),
        .target(name: "MailDeskData", dependencies: ["MailDeskDomain"]),
        .target(name: "MailDeskPresentation", dependencies: ["MailDeskDomain"]),
        .target(name: "MailDeskPlatform", dependencies: ["MailDeskDomain", "MailDeskData", "MailDeskPresentation"]),
        .target(
            name: "MailDeskAppKit",
            dependencies: ["MailDeskDI", "MailDeskDomain", "MailDeskData", "MailDeskPresentation", "MailDeskPlatform"]),
        .executableTarget(name: "MailDesk", dependencies: ["MailDeskAppKit"], path: "Sources/MailDesk"),
        .testTarget(name: "MailDeskDITests", dependencies: ["MailDeskDI"]),
        .testTarget(name: "MailDeskDomainTests", dependencies: ["MailDeskDomain"]),
        .testTarget(name: "MailDeskDataTests", dependencies: ["MailDeskData", "MailDeskDomain"]),
        .testTarget(name: "MailDeskPresentationTests", dependencies: ["MailDeskPresentation", "MailDeskDomain"]),
        // Runs the page scripts in a WKWebView against made-up pages; not part of the coverage check.
        .testTarget(
            name: "MailDeskPlatformTests", dependencies: ["MailDeskPlatform", "MailDeskData", "MailDeskDomain"]),
    ]
)
