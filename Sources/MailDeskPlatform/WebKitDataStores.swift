import Foundation
import MailDeskDomain
import WebKit

/// One `WKWebsiteDataStore` per account, named by the account's id: that is the isolation
/// between accounts.
@MainActor
public final class WebKitDataStores: WebsiteDataStores {
    private var stores: [UUID: WKWebsiteDataStore] = [:]
    private let folder: URL

    public init() {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        folder = library.appending(path: "WebKit/WebsiteDataStore")
    }

    func store(for id: UUID) -> WKWebsiteDataStore {
        if let store = stores[id] { return store }
        let store = WKWebsiteDataStore(forIdentifier: id)
        stores[id] = store
        return store
    }

    /// Before any web view has used a store since launch, WebKit returns no cookies from
    /// `allCookies()` although they are on disk, until something makes it open the store.
    /// Listing its data records does that without loading a page.
    public func cookies(for id: UUID) async -> [SignInCookies.Cookie] {
        let store = store(for: id)
        _ = await store.dataRecords(ofTypes: [WKWebsiteDataTypeCookies])
        return await store.httpCookieStore.allCookies().map {
            SignInCookies.Cookie(name: $0.name, domain: $0.domain, value: $0.value)
        }
    }

    public func clear(_ id: UUID) async {
        await store(for: id).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    public func remove(_ id: UUID) async throws {
        try await WKWebsiteDataStore.remove(forIdentifier: id)
    }

    public var openStoreIDs: Set<UUID> { Set(stores.keys) }

    public func close(_ id: UUID) {
        stores[id] = nil
    }

    /// Found by folder: `WKWebsiteDataStore.allDataStoreIdentifiers` crashes inside WebKit
    /// while the process hasn't opened a store yet (no accounts), so it isn't used.
    public func folderNames() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    }

    public func deleteFolder(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder.appending(path: id.uuidString))
    }
}
