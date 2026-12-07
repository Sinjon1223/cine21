import XCTest
@testable import CloudStreamIOS

final class CloudStreamIOSTests: XCTestCase {
    func testWatchTypeInternalIDsMatchKotlin() {
        XCTAssertEqual(WatchType.watching.rawValue, 0)
        XCTAssertEqual(WatchType.completed.rawValue, 1)
        XCTAssertEqual(WatchType.onHold.rawValue, 2)
        XCTAssertEqual(WatchType.dropped.rawValue, 3)
        XCTAssertEqual(WatchType.planToWatch.rawValue, 4)
        XCTAssertEqual(WatchType.none.rawValue, 5)
    }

    func testJSRuntimeEvaluatesSearchAndEnforcesHostAllowlist() throws {
        let runtime = JSPluginRuntime(allowedHosts: ["archive.org"])
        let script = "function search(q) { return [{ title: 'Result: ' + q }]; }"
        let results = try runtime.evaluateSearch(script: script, query: "Sintel")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?["title"] as? String, "Result: Sintel")
        XCTAssertTrue(runtime.isHostAllowed(URL(string: "https://archive.org/details/sintel")!))
        XCTAssertFalse(runtime.isHostAllowed(URL(string: "https://untrusted.example.com")!))
    }

    func testPublicArchiveSearch() async throws {
        let provider = PublicArchiveProvider()
        let hits = try await provider.search(query: "Sintel")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.id, "sintel-4k")
    }

    func testJSRuntimeThrowsWhenSearchIsMissing() {
        let runtime = JSPluginRuntime(allowedHosts: [])
        XCTAssertThrowsError(try runtime.evaluateSearch(script: "var x = 1;", query: "q"))
    }

    func testJSRuntimeSurfacesExceptionsThrownBySearch() {
        let runtime = JSPluginRuntime(allowedHosts: [])
        let script = "function search(q) { throw new Error('boom'); }"
        XCTAssertThrowsError(try runtime.evaluateSearch(script: script, query: "q"))
    }

    func testPublicArchiveLoadReturnsPlayableLinks() async throws {
        let provider = PublicArchiveProvider()
        let hits = try await provider.search(query: "Sintel")
        let item = try XCTUnwrap(hits.first)
        let loaded = try await provider.load(url: item.url)
        let episode = try XCTUnwrap(loaded.episodes.first)
        let links = try await provider.loadLinks(dataUrl: episode.dataUrl)
        XCTAssertFalse(links.isEmpty)
    }

    @MainActor
    func testResolveStreamUsesSearchTitle() async throws {
        let registry = RepositoryManager()
        let hits = try await PublicArchiveProvider().search(query: "Sintel")
        let item = try XCTUnwrap(hits.first)
        let stream = await registry.resolveStream(for: item)
        XCTAssertEqual(stream?.title, "Sintel (Open Movie)")
        XCTAssertFalse(stream?.links.isEmpty ?? true)
    }

    @MainActor
    func testResolveStreamFailsForDisabledProvider() async throws {
        let registry = RepositoryManager()
        registry.toggleProvider("PublicArchiveProvider")
        let hits = try await PublicArchiveProvider().search(query: "Sintel")
        let item = try XCTUnwrap(hits.first)
        let stream = await registry.resolveStream(for: item)
        XCTAssertNil(stream)
        XCTAssertNotNil(registry.lastError)
    }
}
