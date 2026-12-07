import Foundation

public struct PublicArchiveProvider: MainAPIProtocol {
    public let internalName = "PublicArchiveProvider"
    public let displayName = "Public Archive"
    public let mainUrl = URL(string: "https://archive.org")!
    public let language = "en"
    public let supportedTypes: Set<TvType> = [.movie, .documentary]

    public func fetchHomePage() async throws -> [HomePageList] {
        let items = [
            SearchResponse(
                id: "sintel-4k",
                name: "Sintel (Open Movie)",
                url: URL(string: "https://archive.org/details/sintel")!,
                apiName: displayName,
                type: .movie,
                posterUrl: nil,
                year: 2010,
                rating: 8.4
            ),
            SearchResponse(
                id: "big-buck-bunny",
                name: "Big Buck Bunny (4K)",
                url: URL(string: "https://archive.org/details/BigBuckBunny_124")!,
                apiName: displayName,
                type: .movie,
                posterUrl: nil,
                year: 2008,
                rating: 8.1
            )
        ]
        return [HomePageList(id: "featured", name: "Public Domain Showcase", list: items)]
    }

    public func search(query: String) async throws -> [SearchResponse] {
        let lists = try await fetchHomePage()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lists.flatMap(\.list).filter { q.isEmpty || $0.name.lowercased().contains(q) }
    }

    public func load(url: URL) async throws -> LoadResponse {
        LoadResponse(
            id: url.absoluteString,
            name: url.lastPathComponent.capitalized,
            url: url,
            apiName: displayName,
            type: .movie,
            posterUrl: nil,
            backgroundPosterUrl: nil,
            year: 2010,
            plot: "Open-licensed media stream loaded via Native Swift MainAPIProtocol.",
            episodes: [
                EpisodeItem(
                    id: url.absoluteString + "#ep1",
                    number: 1,
                    season: 1,
                    name: "Feature Presentation",
                    dataUrl: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!,
                    runtimeMinutes: 15
                )
            ]
        )
    }

    public func loadLinks(dataUrl: URL) async throws -> [ExtractorLink] {
        [
            ExtractorLink(
                id: "hls-primary",
                source: displayName,
                name: "Adaptive HLS (Master)",
                url: dataUrl,
                referer: nil,
                qualityLabel: "1080p HLS",
                isHLS: true,
                headers: [:]
            )
        ]
    }
}
