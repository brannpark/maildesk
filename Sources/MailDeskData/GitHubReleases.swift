import Foundation
import MailDeskDomain

/// The latest release of MailDesk on GitHub, for the update check.
///
/// Privacy: one request to api.github.com, with no cookies and nothing about the user; it is
/// made only after the user agreed (or chose Check for Updates). Only the tag is read.
@MainActor
public final class GitHubReleases: UpdateSource {
    public static let latestURL = URL(string: "https://api.github.com/repos/brannpark/maildesk/releases/latest")!
    /// A release's JSON is a few kilobytes; anything far larger isn't one.
    static let maxBytes = 1_000_000

    private let http: HTTPFetching

    public init(http: HTTPFetching) {
        self.http = http
    }

    public func latestVersion() async -> AppVersion? {
        guard let (data, response) = try? await http.fetch(Self.request) else { return nil }
        guard response.statusCode == 200, response.url?.host()?.lowercased() == Self.latestURL.host(),
            data.count <= Self.maxBytes
        else { return nil }
        return Self.version(from: data)
    }

    static var request: URLRequest {
        var request = URLRequest(url: latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MailDesk", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The release's tag as a version; drafts and pre-releases aren't offered.
    static func version(from data: Data) -> AppVersion? {
        guard let release = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let tag = release["tag_name"] as? String,
            release["draft"] as? Bool != true, release["prerelease"] as? Bool != true
        else { return nil }
        return AppVersion(tag)
    }
}
