import AppKit
import MailDeskDomain
import WebKit

/// Saves attachments to ~/Downloads (the one folder the sandbox may write) and shows them in
/// the Finder. Names follow `DownloadName`: plain file names, never overwriting.
@MainActor
final class Downloads: NSObject, WKDownloadDelegate {
    private var targets: [ObjectIdentifier: URL] = [:]

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let name = DownloadName.free(
            DownloadName.sanitized(suggestedFilename),
            exists: { FileManager.default.fileExists(atPath: folder.appending(path: $0).path(percentEncoded: false)) },
            unique: { UUID().uuidString })
        let target = folder.appending(path: name)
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
}
