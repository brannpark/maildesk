import Foundation
import MailDeskDomain
import Testing
@testable import MailDeskData

@MainActor
struct GitHubReleasesTests {
    private func release(_ fields: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: fields)
    }

    @Test func theLatestReleasesTagIsTheVersion() async throws {
        let http = FakeHTTP(body: release(["tag_name": "v1.2.0", "draft": false, "prerelease": false, "html_url": "x"]),
                            url: GitHubReleases.latestURL)
        let version = await GitHubReleases(http: http).latestVersion()
        #expect(version?.description == "1.2.0")
        let request = try #require(http.requests.first)
        #expect(request.url == GitHubReleases.latestURL && request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "MailDesk")
        // Nothing about the user goes with it.
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil && request.httpBody == nil)
    }

    @Test func otherAnswersAreNoVersion() async {
        let good = release(["tag_name": "1.0"])
        let cases: [FakeHTTP] = [
            FakeHTTP(status: 404, body: good, url: GitHubReleases.latestURL),
            FakeHTTP(status: 403, body: good, url: GitHubReleases.latestURL),
            FakeHTTP(body: good, url: URL(string: "https://api.github.com.evil.example/repos")!),
            FakeHTTP(body: good, url: URL(string: "https://example.com/")!),
            FakeHTTP(body: Data(count: GitHubReleases.maxBytes + 1), url: GitHubReleases.latestURL),
            FakeHTTP { _ in throw URLError(.notConnectedToInternet) },
        ]
        for http in cases { #expect(await GitHubReleases(http: http).latestVersion() == nil) }
    }

    @Test func onlyAPlainPublishedTagIsRead() {
        #expect(GitHubReleases.version(from: release(["tag_name": "v0.9.5"]))?.description == "0.9.5")
        for fields: [String: Any] in [["tag_name": "v2.0", "draft": true], ["tag_name": "v2.0", "prerelease": true],
                                      ["tag_name": "v2.0-beta"], ["tag_name": 2], ["name": "v2.0"], [:]] {
            #expect(GitHubReleases.version(from: release(fields)) == nil)
        }
        for junk in ["", "[]", "null", "\"v1.0\"", "{", "<html>"] {
            #expect(GitHubReleases.version(from: Data(junk.utf8)) == nil)
        }
    }
}
