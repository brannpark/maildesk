// swift-tools-version:5.10
// Tools 5.10 keeps the Swift 5 language mode; the string form of the platform lets the
// manifest name macOS 26, which this tools version has no constant for.
import PackageDescription

let package = Package(
    name: "MailDesk",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(name: "MailDesk", path: "Sources/MailDesk"),
    ]
)
