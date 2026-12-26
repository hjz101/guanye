import Foundation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import NovelReader

private final class Review2OPDSProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var captured: [URLRequest] = []
    static var requests: [URLRequest] { lock.withLock { captured } }
    static func reset() { lock.withLock { captured.removeAll() } }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "opds.review2.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.withLock { Self.captured.append(request) }
        let authorized = request.value(forHTTPHeaderField: "Authorization") != nil
        let status = authorized ? 200 : 401
        let body = Data(#"<feed xmlns="http://www.w3.org/2005/Atom"><title>Protected</title><id>protected</id></feed>"#.utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/atom+xml"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class BugReviewProviderRegressionTests: XCTestCase {
    func testOPDSListRefreshesFromTheEditorsSharedStoreInBothAppearances() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let output = URL(fileURLWithPath: "/tmp/nr-opds-bugfix-ui", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for scheme in [ColorScheme.light, .dark] {
            let suite = "review2.opds." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let store = OPDSCatalogStore(defaults: defaults)
            let root = NavigationStack { OPDSCatalogListView(store: store) }
                .environment(fixture.manager).preferredColorScheme(scheme)
            let controller = UIHostingController(rootView: root)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = scene.effectiveGeometry.coordinateSpace.bounds
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            await settle()
            let before = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }

            let editor = OPDSCatalogEditor(store: store, existing: nil)
            let catalog = OPDSCatalog(name: "我的精装书房", url: URL(string: "https://opds.review2.test/catalog")!)
            editor.store.add(catalog)
            await settle()
            let after = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
            XCTAssertEqual(OPDSCatalogStore(defaults: defaults).catalogs.map(\.id), [catalog.id])
            XCTAssertNotEqual(before.pngData(), after.pngData(), "The mounted list must render the catalog saved through its editor's store")
            let appearance = scheme == .dark ? "dark" : "light"
            try before.pngData()?.write(to: output.appendingPathComponent("\(appearance)-before.png"))
            try after.pngData()?.write(to: output.appendingPathComponent("\(appearance)-after.png"))
            let attachment = XCTAttachment(image: after)
            attachment.name = "OPDS list after adding a catalog (\(appearance))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testOPDSClientBasicAuthControl() async throws {
        Review2OPDSProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Review2OPDSProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let feed = try await OPDSClient.fetchFeed(
            url: URL(string: "https://opds.review2.test/catalog")!,
            username: "u", password: "p", session: session
        )
        XCTAssertEqual(feed.title, "Protected")
        XCTAssertEqual(Review2OPDSProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"), "Basic dTpw")
    }

    // Whether Foundation supports file:// through URLSession differs by platform.
    // This correct-behavior probe excludes the CBZ hypothesis if it passes on iOS.
    func testCBZPageLoadsFromFileURLThroughProductionCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("review2-cbz-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("page1.png")
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        try bytes.write(to: file)
        let cache = MangaImageCache(directory: root.appendingPathComponent("cache"))
        let image = try await cache.fetchImage(.init(index: 0, url: file, headers: [:]))
        XCTAssertGreaterThan(image.size.width, 0)
    }

    func testOPDSBrowserUsesCredentialsSavedUnderTheCatalogID() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        Review2OPDSProtocol.reset()
        XCTAssertTrue(URLProtocol.registerClass(Review2OPDSProtocol.self))
        defer { URLProtocol.unregisterClass(Review2OPDSProtocol.self) }
        let catalog = OPDSCatalog(name: "protected", url: URL(string: "https://opds.review2.test/catalog")!, hasCredentials: true)
        XCTAssertEqual(KeychainHelper.save(#"{"username":"reader","password":"secret"}"#, account: catalog.keychainAccount), .saved)
        defer { KeychainHelper.save("", account: catalog.keychainAccount) }
        let root = OPDSBrowserView(catalog: catalog).environment(fixture.manager).modelContainer(fixture.container)
        let controller = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        await wait { !Review2OPDSProtocol.requests.isEmpty }
        let request = try XCTUnwrap(Review2OPDSProtocol.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic cmVhZGVyOnNlY3JldA==", "Browser.load must forward the catalog's saved username and password")
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 600_000_000) }
    private func wait(_ predicate: () -> Bool) async {
        for _ in 0..<200 { if predicate() { return }; try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(predicate(), "Production view did not reach expected state")
    }
    @MainActor private final class Fixture {
        let root: URL
        let suite: String
        let manager: ThemeManager
        let settings: ReaderSettingsStore
        let player: TTSPlayer
        let container: ModelContainer
        let context: ModelContext
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("nr-review2-fixture-" + UUID().uuidString)
            suite = "nr.review2.fixture." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            manager = ThemeManager(defaults: defaults, storageDirectory: root, assetStore: ThemeAssetStore(directoryURL: root.appendingPathComponent("Assets")))
            settings = ReaderSettingsStore(defaults: defaults)
            player = TTSPlayer()
            let schema = Schema([Book.self, Chapter.self, Bookmark.self, BookSourceRecord.self, ReplaceRule.self, ReadingSession.self, LocalReaderNote.self])
            container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            context = ModelContext(container)
        }
        func cleanup() {
            player.stop()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
