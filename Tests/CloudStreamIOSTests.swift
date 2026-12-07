import XCTest
@testable import CloudStreamIOS

final class CloudStreamIOSTests: XCTestCase {

    // MARK: Core

    func testWatchTypeInternalIDsMatchKotlin() {
        XCTAssertEqual(WatchType.watching.rawValue, 0)
        XCTAssertEqual(WatchType.completed.rawValue, 1)
        XCTAssertEqual(WatchType.onHold.rawValue, 2)
        XCTAssertEqual(WatchType.dropped.rawValue, 3)
        XCTAssertEqual(WatchType.planToWatch.rawValue, 4)
        XCTAssertEqual(WatchType.none.rawValue, 5)
    }

    func testLenientTvType() {
        XCTAssertEqual(TvType(lenient: "TvSeries"), .tvSeries)
        XCTAssertEqual(TvType(lenient: "AnimeMovie"), .anime)
        XCTAssertEqual(TvType(lenient: "Live"), .live)
        XCTAssertEqual(TvType(lenient: nil), .movie)
    }

    // MARK: JavaScript plugins

    private let samplePlugin = """
    var manifest = { internalName: "Sample", displayName: "Sample Site", mainUrl: "https://example.com",
                     types: ["TvSeries"], allowedDomains: ["example.com"], version: 3 };
    function search(q) { return [{ title: "Result: " + q, url: "/show/1", year: "2010-01-01" }]; }
    async function load(url) {
        return { name: "Show", episodes: [
            { name: "Pilot", season: 1, episode: 1, data: "ep1" },
            { name: "Two", season: 1, episode: 2, data: "ep2" } ] };
    }
    function loadLinks(data) {
        return { links: [{ url: "https://cdn.example.com/" + data + ".m3u8", quality: 720 }],
                 subtitles: [{ url: "https://cdn.example.com/en.vtt", lang: "English" }] };
    }
    """

    func testJSProviderReadsManifest() throws {
        let provider = try JSProvider.load(script: samplePlugin, fallbackName: "x")
        XCTAssertEqual(provider.internalName, "Sample")
        XCTAssertEqual(provider.displayName, "Sample Site")
        XCTAssertEqual(provider.version, 3)
        XCTAssertEqual(provider.supportedTypes, [.tvSeries])
    }

    func testJSProviderSearchResolvesRelativeURLs() async throws {
        let provider = try JSProvider.load(script: samplePlugin, fallbackName: "x")
        let results = try await provider.search(query: "Sintel")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.name, "Result: Sintel")
        XCTAssertEqual(results.first?.url.absoluteString, "https://example.com/show/1")
        XCTAssertEqual(results.first?.year, 2010)
        XCTAssertEqual(results.first?.apiName, "Sample Site")
    }

    func testJSProviderAwaitsAsyncLoadAndParsesEpisodes() async throws {
        let provider = try JSProvider.load(script: samplePlugin, fallbackName: "x")
        let loaded = try await provider.load(url: URL(string: "https://example.com/show/1")!)
        XCTAssertEqual(loaded.name, "Show")
        XCTAssertEqual(loaded.episodes.map(\.data), ["ep1", "ep2"])
        XCTAssertEqual(loaded.type, .movie) // no type given in load()
    }

    func testJSProviderLinksAndSubtitles() async throws {
        let provider = try JSProvider.load(script: samplePlugin, fallbackName: "x")
        let bundle = try await provider.loadLinks(data: "ep1")
        XCTAssertEqual(bundle.links.first?.url.absoluteString, "https://cdn.example.com/ep1.m3u8")
        XCTAssertEqual(bundle.links.first?.qualityLabel, "720p")
        XCTAssertEqual(bundle.links.first?.isHLS, true)
        XCTAssertEqual(bundle.subtitles.first?.language, "English")
    }

    func testJSProviderWithoutMainPageReturnsEmptyHome() async throws {
        let provider = try JSProvider.load(script: samplePlugin, fallbackName: "x")
        let home = try await provider.fetchHomePage()
        XCTAssertTrue(home.isEmpty)
    }

    func testJSPluginWithoutManifestIsRejected() {
        XCTAssertThrowsError(try JSProvider.load(script: "function search(q) { return []; }", fallbackName: "x"))
    }

    func testJSExceptionsAreSurfaced() async throws {
        let script = """
        var manifest = { internalName: "Boom", mainUrl: "https://example.com" };
        function search(q) { throw new Error('boom'); }
        """
        let provider = try JSProvider.load(script: script, fallbackName: "x")
        do {
            _ = try await provider.search(query: "q")
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("boom"))
        }
    }

    func testJSSyntaxErrorIsRejected() {
        XCTAssertThrowsError(try JSPluginEngine(script: "function (", name: "bad"))
    }

    func testHostAllowlistIncludesSubdomainsOnly() {
        let domains: Set<String> = ["example.com"]
        XCTAssertTrue(JSPluginEngine.isHostAllowed(URL(string: "https://example.com/a")!, in: domains))
        XCTAssertTrue(JSPluginEngine.isHostAllowed(URL(string: "https://cdn.example.com/a")!, in: domains))
        XCTAssertFalse(JSPluginEngine.isHostAllowed(URL(string: "https://evil-example.com/a")!, in: domains))
        XCTAssertFalse(JSPluginEngine.isHostAllowed(URL(string: "file:///etc/passwd")!, in: domains))
    }

    func testJSBlockedHostThrows() async throws {
        let script = """
        var manifest = { internalName: "Net", mainUrl: "https://example.com", allowedDomains: ["example.com"] };
        function search(q) { return http.get("https://not-allowed.test/x"); }
        """
        let provider = try JSProvider.load(script: script, fallbackName: "x")
        do {
            _ = try await provider.search(query: "q")
            XCTFail("Expected the request to be blocked")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not-allowed.test"))
        }
    }

    func testBase64Helpers() throws {
        let engine = try JSPluginEngine(script: "", name: "b64")
        let data = try engine.evaluateJSON("[btoa('hello'), atob('aGVsbG8=')]")
        let values = try JSONDecoder().decode([String].self, from: data)
        XCTAssertEqual(values, ["aGVsbG8=", "hello"])
    }

    // MARK: Repositories

    func testRepositoryURLNormalization() {
        XCTAssertEqual(RepositoryManager.normalizeRepositoryURL("cloudstreamrepo://raw.githubusercontent.com/a/b/main/repo.json")?.absoluteString,
                       "https://raw.githubusercontent.com/a/b/main/repo.json")
        XCTAssertEqual(RepositoryManager.normalizeRepositoryURL("https://github.com/a/b/blob/main/repo.json")?.absoluteString,
                       "https://raw.githubusercontent.com/a/b/main/repo.json")
        XCTAssertEqual(RepositoryManager.normalizeRepositoryURL("megarepo")?.absoluteString, "https://cutt.ly/megarepo")
        XCTAssertEqual(RepositoryManager.normalizeRepositoryURL("example.com/repo.json")?.absoluteString, "https://example.com/repo.json")
        XCTAssertNil(RepositoryManager.normalizeRepositoryURL("   "))
    }

    func testRepositoryManifestDecodesWithMissingFields() throws {
        let json = #"{ "name": "Repo", "pluginLists": ["https://x.test/plugins.json"] }"#
        let manifest = try JSONDecoder().decode(CSRepositoryManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.name, "Repo")
        XCTAssertEqual(manifest.manifestVersion, 1)
    }

    func testPluginListIsLossyAndDetectsKinds() throws {
        let json = """
        [
          { "url": "https://x.test/Android.cs3", "internalName": "Android", "version": 5, "status": 1,
            "authors": ["a"], "tvTypes": ["Movie"], "apiVersion": 1, "fileSize": 1234 },
          { "url": "plugin.js", "name": "Script" },
          { "name": "broken entry without url" }
        ]
        """
        let plugins = try JSONDecoder().decode(LossyArray<CSSitePlugin>.self, from: Data(json.utf8)).elements
        XCTAssertEqual(plugins.count, 2)
        XCTAssertEqual(plugins[0].kind, .androidDex)
        XCTAssertFalse(plugins[0].kind.isSupportedOnIOS)
        XCTAssertEqual(plugins[1].kind, .javascript)
        XCTAssertEqual(plugins[1].internalName, "Script")
        let resolved = plugins[1].resolvingURL(against: URL(string: "https://host.test/repo/plugins.json")!)
        XCTAssertEqual(resolved.url, "https://host.test/repo/plugin.js")
    }

    @MainActor
    func testInstallingAndroidPluginExplainsWhy() async throws {
        let registry = RepositoryManager(persist: false)
        let json = #"[{ "url": "https://x.test/Android.cs3", "internalName": "Android" }]"#
        let plugin = try XCTUnwrap(try JSONDecoder().decode(LossyArray<CSSitePlugin>.self, from: Data(json.utf8)).elements.first)
        let ok = await registry.install(plugin, from: nil)
        XCTAssertFalse(ok)
        XCTAssertTrue(registry.lastError?.contains("Android") ?? false)
    }

    @MainActor
    func testBuiltInProvidersAreEnabledAndFindable() {
        let registry = RepositoryManager(persist: false)
        XCTAssertEqual(Set(registry.activeProviders.map(\.internalName)), RepositoryManager.builtInProviderNames)
        XCTAssertNotNil(registry.provider(named: "Open Movies"))
        registry.toggleProvider("OpenMoviesProvider")
        XCTAssertFalse(registry.activeProviders.contains { $0.internalName == "OpenMoviesProvider" })
    }

    // MARK: Built-in providers

    func testOpenMoviesFlowProducesPlayableLinks() async throws {
        let provider = OpenMoviesProvider()
        let results = try await provider.search(query: "tears")
        let hit = try XCTUnwrap(results.first)
        let loaded = try await provider.load(url: hit.url)
        let episode = try XCTUnwrap(loaded.episodes.first)
        let bundle = try await provider.loadLinks(data: episode.data)
        XCTAssertEqual(bundle.links.first?.url.host, "test-streams.mux.dev")
    }

    func testArchiveParsing() throws {
        let search: [String: Any] = ["response": ["docs": [["identifier": "nosferatu", "title": "Nosferatu", "year": "1922"]]]]
        let items = PublicArchiveProvider.parseSearch(search, apiName: "Internet Archive")
        XCTAssertEqual(items.first?.year, 1922)
        XCTAssertEqual(items.first?.url.absoluteString, "https://archive.org/details/nosferatu")

        let metadata: [String: Any] = ["files": [
            ["name": "Nosferatu 1922.mp4", "format": "h.264", "size": "734003200", "height": "480"],
            ["name": "Nosferatu.ogv", "format": "Ogg Video"],
            ["name": "Nosferatu.en.srt", "format": "SubRip"]
        ]]
        let bundle = PublicArchiveProvider.parseLinks(metadata, identifier: "nosferatu", source: "IA")
        XCTAssertEqual(bundle.links.count, 1)
        XCTAssertEqual(bundle.links.first?.url.absoluteString, "https://archive.org/download/nosferatu/Nosferatu%201922.mp4")
        XCTAssertTrue(bundle.links.first?.qualityLabel.hasPrefix("480p") ?? false)
        XCTAssertEqual(bundle.subtitles.first?.language, "EN")
        XCTAssertEqual(PublicArchiveProvider.identifier(from: URL(string: "https://archive.org/details/abc/def")!), "abc")
    }

    // MARK: Subtitles

    func testSRTParsing() {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,500
        <i>Hello</i> there

        2
        00:00:04,000 --> 00:00:06,000
        {\\an8}Second line
        and more
        """
        let cues = SubtitleParser.parse(text: srt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 1.0, accuracy: 0.001)
        XCTAssertEqual(cues[0].end, 3.5, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "Hello there")
        XCTAssertEqual(cues[1].text, "Second line\nand more")
        XCTAssertEqual(SubtitleParser.cue(at: 2, in: cues)?.text, "Hello there")
        XCTAssertNil(SubtitleParser.cue(at: 3.8, in: cues))
        XCTAssertEqual(SubtitleParser.cue(at: 5, in: cues)?.text, "Second line\nand more")
    }

    func testVTTParsing() {
        let vtt = "WEBVTT\r\n\r\nNOTE ignored\r\n\r\n01:02.500 --> 01:04.000 align:start\r\n<c.yellow>Hi</c>\r\n"
        let cues = SubtitleParser.parse(text: vtt)
        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(cues[0].start, 62.5, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "Hi")
    }

    // MARK: JSON providers

    func testDeclarativeManifestAddsBaseHostToAllowlist() throws {
        let json = #"{ "internalName": "J", "baseUrl": "https://api.test", "searchEndpoint": "/s?q={query}" }"#
        let manifest = try JSONDecoder().decode(DeclarativeProviderManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.allowedDomains, ["api.test"])
        let adapter = JSONProviderAdapter(manifest: manifest)
        XCTAssertEqual(adapter.endpointURL(manifest.searchEndpoint, placeholder: "query", value: "Tom & Jerry")?.absoluteString,
                       "https://api.test/s?q=Tom%20%26%20Jerry")
    }

    @MainActor
    func testPlayerTimeFormatting() {
        XCTAssertEqual(StreamPlayerView.format(5), "0:05")
        XCTAssertEqual(StreamPlayerView.format(3725), "1:02:05")
        XCTAssertEqual(StreamPlayerView.rateLabel(1.25), "1.25x")
    }
}
