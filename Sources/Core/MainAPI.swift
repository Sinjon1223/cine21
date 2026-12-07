import Foundation

public enum TvType: String, Codable, CaseIterable, Sendable, Identifiable {
    case movie = "Movie"
    case tvSeries = "TV Series"
    case anime = "Anime"
    case documentary = "Documentary"
    case live = "Live IPTV"

    public var id: String { rawValue }
}

public struct SearchResponse: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let apiName: String
    public let type: TvType
    public let posterUrl: URL?
    public let year: Int?
    public let rating: Double?

    public init(id: String, name: String, url: URL, apiName: String, type: TvType, posterUrl: URL? = nil, year: Int? = nil, rating: Double? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.apiName = apiName
        self.type = type
        self.posterUrl = posterUrl
        self.year = year
        self.rating = rating
    }
}

public struct EpisodeItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let number: Int
    public let season: Int
    public let name: String
    public let dataUrl: URL
    public let runtimeMinutes: Int?

    public init(id: String, number: Int, season: Int, name: String, dataUrl: URL, runtimeMinutes: Int? = nil) {
        self.id = id
        self.number = number
        self.season = season
        self.name = name
        self.dataUrl = dataUrl
        self.runtimeMinutes = runtimeMinutes
    }
}

public struct LoadResponse: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let apiName: String
    public let type: TvType
    public let posterUrl: URL?
    public let backgroundPosterUrl: URL?
    public let year: Int?
    public let plot: String
    public let episodes: [EpisodeItem]
}

public struct ExtractorLink: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let source: String
    public let name: String
    public let url: URL
    public let referer: String?
    public let qualityLabel: String
    public let isHLS: Bool
    public let headers: [String: String]
}

public struct HomePageList: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let list: [SearchResponse]
}

public protocol MainAPIProtocol: Sendable {
    var internalName: String { get }
    var displayName: String { get }
    var mainUrl: URL { get }
    var language: String { get }
    var supportedTypes: Set<TvType> { get }

    func fetchHomePage() async throws -> [HomePageList]
    func search(query: String) async throws -> [SearchResponse]
    func load(url: URL) async throws -> LoadResponse
    func loadLinks(dataUrl: URL) async throws -> [ExtractorLink]
}

/// A resolved, ready-to-play stream used to drive the full-screen player.
public struct PlayableStream: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let links: [ExtractorLink]

    public init(title: String, links: [ExtractorLink]) {
        self.title = title
        self.links = links
    }
}
