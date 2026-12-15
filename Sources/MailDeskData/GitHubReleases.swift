import Foundation
import MailDeskDomain

/// The latest release of MailDesk on GitHub, for the update check.
///
/// Privacy: one request to api.github.com (a second to github.com if that one is refused), with
/// no cookies and nothing about the user; made only after the user agreed (or chose Check for
/// Updates). Only the tag is read.
@MainActor
public final class GitHubReleases: UpdateSource {
    public static let latestURL = URL(string: "https://api.github.com/repos/brannpark/maildesk/releases/latest")!
    /// The latest release's page, which redirects to its tag's.
    public static let latestPage = URL(string: "https://github.com/brannpark/maildesk/releases/latest")!
    static let tagPage = "https://github.com/brannpark/maildesk/releases/tag/"
    /// A release's JSON is a few kilobytes; anything far larger isn't one.
    static let maxBytes = 1_000_000

    private let http: HTTPFetching

    public init(http: HTTPFetching) {
        self.http = http
    }

    public func latestVersion() async -> AppVersion? {
        if let version = await fromAPI() { return version }
        // Without an account the API allows 60 requests an hour per address: behind an office's
        // or a carrier's shared address others spend them (seen: 403, "rate limit exceeded"),
        // and Check for Updates only said GitHub didn't answer. The release page isn't limited
        // that way; it redirects to the latest published release (not drafts or pre-releases).
        return await fromPage()
    }

    private func fromAPI() async -> AppVersion? {
        guard let (data, response) = try? await http.fetch(Self.request) else { return nil }
        guard response.statusCode == 200, response.url?.host()?.lowercased() == Self.latestURL.host(),
            data.count <= Self.maxBytes
        else { return nil }
        return Self.version(from: data)
    }

    /// The redirect is refused (`URLSessionHTTP`), so its Location is read: the tag's page.
    private func fromPage() async -> AppVersion? {
        var request = URLRequest(url: Self.latestPage)
        request.setValue("MailDesk", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await http.fetch(request), (300...399).contains(response.statusCode),
            response.url?.host()?.lowercased() == Self.latestPage.host(),
            let location = response.value(forHTTPHeaderField: "Location"),
            let target = URL(string: location, relativeTo: response.url)?.absoluteString,
            target.hasPrefix(Self.tagPage)
        else { return nil }
        let tag = target.dropFirst(Self.tagPage.count)
        guard !tag.contains("/"), !tag.contains("?"), let decoded = tag.removingPercentEncoding else { return nil }
        return AppVersion(decoded)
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
