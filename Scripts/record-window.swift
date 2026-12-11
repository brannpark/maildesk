// Records one MailDesk window, without the cursor or anything else on screen, for the README and
// the project page. Compile it first (`swift` running it as a script crashes the compiler),
// from the repo root:
//   swiftc -O -o build/record-window Scripts/record-window.swift
//   build/record-window <bundle id> <seconds> <output.mov> [--still output.png]
// e.g. build/record-window io.github.brannpark.MailDesk.demo 8 build/media/switch.mov
//
// Records only demo accounts (Scripts/demo-app.sh): the window is captured as it is, mail and all.
// It waits 8 seconds first: click the window so it is the key window (coloured buttons).
// Needs Screen Recording permission for the terminal.
import AVFoundation
import AppKit
import ScreenCaptureKit

let args = CommandLine.arguments
guard args.count >= 4, let seconds = Double(args[2]) else {
    print("usage: record-window.swift <bundle id> <seconds> <output.mov> [--still output.png]")
    exit(2)
}
let bundleID = args[1]
let output = URL(fileURLWithPath: args[3])
let still = args.firstIndex(of: "--still").flatMap { args.indices.contains($0 + 1) ? URL(fileURLWithPath: args[$0 + 1]) : nil }

@MainActor
func run() async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    // The app's largest normal window: the main window, not a popover or an alert.
    guard let window = content.windows
        .filter({ $0.owningApplication?.bundleIdentifier == bundleID && $0.windowLayer == 0 })
        .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    else { throw NSError(domain: "record", code: 1, userInfo: [NSLocalizedDescriptionKey: "no window of \(bundleID) on screen"]) }

    let filter = SCContentFilter(desktopIndependentWindow: window)
    let config = SCStreamConfiguration()
    let scale = CGFloat(filter.pointPixelScale)
    config.width = Int(window.frame.width * scale)
    config.height = Int(window.frame.height * scale)
    config.showsCursor = false
    config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    config.capturesAudio = false

    print("Recording \(Int(window.frame.width))×\(Int(window.frame.height)) pt in 8 s; click the window now.")
    try await Task.sleep(for: .seconds(8))

    if let still {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let rep = NSBitmapImageRep(cgImage: image)
        try rep.representation(using: .png, properties: [:])!.write(to: still)
        print("Wrote \(still.path)")
    }

    try? FileManager.default.removeItem(at: output)
    let recording = SCRecordingOutputConfiguration()
    recording.outputURL = output
    recording.outputFileType = .mov
    recording.videoCodecType = .hevc
    let delegate = RecordingDelegate()
    let recorder = SCRecordingOutput(configuration: recording, delegate: delegate)
    let stream = SCStream(filter: filter, configuration: config, delegate: nil)
    try stream.addRecordingOutput(recorder)
    try await stream.startCapture()
    print("Recording for \(seconds) s…")
    try await Task.sleep(for: .seconds(seconds))
    try await stream.stopCapture()
    await delegate.finished()
    print("Wrote \(output.path)")
}

final class RecordingDelegate: NSObject, SCRecordingOutputDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Never>?
    private var done = false
    private let lock = NSLock()

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { finish() }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        print("Recording failed: \(error.localizedDescription)")
        finish()
    }

    private func finish() {
        lock.lock(); done = true; let c = continuation; continuation = nil; lock.unlock()
        c?.resume()
    }

    func finished() async {
        await withCheckedContinuation { c in
            lock.lock()
            if done { lock.unlock(); c.resume() } else { continuation = c; lock.unlock() }
        }
    }
}

// ScreenCaptureKit needs the process connected to the window server; no Dock icon.
NSApplication.shared.setActivationPolicy(.prohibited)

let semaphore = DispatchSemaphore(value: 0)
Task { @MainActor in
    do { try await run() } catch { print("Error: \(error.localizedDescription)"); exit(1) }
    semaphore.signal()
}
// Keep the main run loop going for ScreenCaptureKit's callbacks.
while semaphore.wait(timeout: .now()) == .timedOut {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
}
