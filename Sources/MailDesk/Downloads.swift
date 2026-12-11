import AppKit
import WebKit

/// Saves attachments to ~/Downloads (the one folder the sandbox may write) and shows them in
/// the Finder. An existing file is never overwritten: "report.pdf" becomes "report (1).pdf".
@MainActor
final class Downloads: NSObject, WKDownloadDelegate {
    static let shared = Downloads()

    private var targets: [ObjectIdentifier: URL] = [:]

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        // Only the last path component: a name must not lead outside the folder.
        let name = URL(filePath: suggestedFilename).lastPathComponent
        let target = Self.freeName(for: name.isEmpty ? "Attachment" : name, in: folder)
        targets[ObjectIdentifier(download)] = target
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let target = targets.removeValue(forKey: ObjectIdentifier(download)) {
            NSWorkspace.shared.activateFileViewerSelecting([target])
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        targets[ObjectIdentifier(download)] = nil
        NSAlert(error: error).runModal()
    }

    static func freeName(for name: String, in folder: URL) -> URL {
        let file = URL(filePath: name)
        let stem = file.deletingPathExtension().lastPathComponent
        let suffix = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        var candidate = folder.appending(path: name)
        var number = 0
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            number += 1
            candidate = folder.appending(path: "\(stem) (\(number))\(suffix)")
        }
        return candidate
    }
}
