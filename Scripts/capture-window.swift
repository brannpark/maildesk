// Takes a screenshot of one app's window for the README and the project page, without the cursor
// or anything else on screen. Compile it first (`swift` running it as a script crashes the
// compiler), from the repo root:
//   swiftc -O -o build/capture-window Scripts/capture-window.swift
//   build/capture-window <bundle id> <output.png> [--app]
// e.g. build/capture-window io.github.brannpark.MailDesk.demo build/media/inbox.png
//
// Use demo accounts only (Scripts/demo-app.sh): the window is captured as it is, mail and all.
// It shoots once the app comes to the front: click its window, so it shows as the key window
// (if it is in front already, switch away first).
// --app also takes the app's other windows over the main window (Add Account's sign-in window,
// New Message), in the main window's area plus a margin; other apps are left out.
// Needs Screen Recording permission for the terminal.
import AppKit
import ScreenCaptureKit

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: capture-window <bundle id> <output.png> [--app]")
    exit(2)
}
let bundleID = args[1]
let output = URL(fileURLWithPath: args[2])
let wholeApp = args.contains("--app")

@MainActor
func run() async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    // The app's largest normal window: the main window, not a popover or an alert.
    guard
        let window = content.windows
            .filter({ $0.owningApplication?.bundleIdentifier == bundleID && $0.windowLayer == 0 })
            .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    else {
        throw NSError(
            domain: "capture", code: 1, userInfo: [NSLocalizedDescriptionKey: "no window of \(bundleID) on screen"])
    }

    let filter: SCContentFilter
    let config = SCStreamConfiguration()
    var area = window.frame
    if wholeApp {
        guard let app = window.owningApplication,
            let display = content.displays.first(where: {
                $0.frame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY))
            })
        else {
            throw NSError(
                domain: "capture", code: 3, userInfo: [NSLocalizedDescriptionKey: "no display for the window"])
        }
        filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        area = window.frame.insetBy(dx: -24, dy: -24).intersection(display.frame)
        // Display coordinates; what is outside the app's windows is drawn in this colour.
        config.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.backgroundColor = CGColor(gray: 0.92, alpha: 1)
    } else {
        filter = SCContentFilter(desktopIndependentWindow: window)
    }
    let scale = CGFloat(filter.pointPixelScale)
    config.width = Int(area.width * scale)
    config.height = Int(area.height * scale)
    config.showsCursor = false

    print("\(Int(area.width))×\(Int(area.height)) pt. Click the window to take the shot.")
    // Waits for a click into the app: if it is in front already, for it to leave first.
    let front = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    for _ in 0..<600 where front() == bundleID {
        try await Task.sleep(for: .milliseconds(200))
    }
    for _ in 0..<600 where front() != bundleID {
        try await Task.sleep(for: .milliseconds(200))
    }
    guard front() == bundleID else {
        throw NSError(
            domain: "capture", code: 2, userInfo: [NSLocalizedDescriptionKey: "the app didn't come to the front"])
    }
    // Lets the click settle and the window draw as the key window.
    try await Task.sleep(for: .seconds(1))

    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output)
    print("Wrote \(output.path)")
}

// ScreenCaptureKit needs the process connected to the window server; no Dock icon.
NSApplication.shared.setActivationPolicy(.prohibited)

let semaphore = DispatchSemaphore(value: 0)
Task { @MainActor in
    do { try await run() } catch {
        print("Error: \(error.localizedDescription)")
        exit(1)
    }
    semaphore.signal()
}
// Keep the main run loop going for ScreenCaptureKit's callbacks.
while semaphore.wait(timeout: .now()) == .timedOut {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
}
