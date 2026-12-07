import Foundation

public enum TvType: String, Codable, CaseIterable, Sendable, Identifiable {
    case movie = "Movie"
    case tvSeries = "TV Series"
    case anime = "Anime"
    case documentary = "Documentary"
    case live = "Live IPTV"

    public var id: String { rawValue }

    /// Accepts CloudStream-style names ("TvSeries", "AnimeMovie", "Live") as well as our own.
    public init(lenient raw: String?) {
        let key = (raw ?? "").lowercased().filter(\.isLetter)
        switch key {
        case "tvseries", "series", "tv", "show", "tvshow", "asiandrama", "cartoon", "drama":
            self = .tvSeries
        case "anime", "animemovie", "ova":
            self = .anime
        case "documentary":
            self = .documentary
        case "live", "livestream", "iptv", "liveiptv":
            self = .live
        default:
            self = .movie
        }
    }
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
    /// Opaque value handed back to `loadLinks` (a URL, an ID or JSON — whatever the provider needs).
    public let data: String
    public let posterUrl: URL?
    public let runtimeMinutes: Int?

    public init(id: String, number: Int, season: Int, name: String, data: String, posterUrl: URL? = nil, runtimeMinutes: Int? = nil) {
        self.id = id
        self.number = number
        self.season = season
        self.name = name
        self.data = data
        self.posterUrl = posterUrl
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
    public let tags: [String]
    public let episodes: [EpisodeItem]

    public init(id: String, name: String, url: URL, apiName: String, type: TvType, posterUrl: URL? = nil, backgroundPosterUrl: URL? = nil, year: Int? = nil, plot: String = "", tags: [String] = [], episodes: [EpisodeItem]) {
        self.id = id
        self.name = name
        self.url = url
        self.apiName = apiName
        self.type = type
        self.posterUrl = posterUrl
        self.backgroundPosterUrl = backgroundPosterUrl
        self.year = year
        self.plot = plot
        self.tags = tags
        self.episodes = episodes
    }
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

    public init(id: String = UUID().uuidString, source: String, name: String, url: URL, referer: String? = nil, qualityLabel: String, isHLS: Bool, headers: [String: String] = [:]) {
        self.id = id
        self.source = source
        self.name = name
        self.url = url
        self.referer = referer
        self.qualityLabel = qualityLabel
        self.isHLS = isHLS
        self.headers = headers
    }

    /// Headers to send with every request for this stream (explicit headers win over the referer).
    public var requestHeaders: [String: String] {
        var all = headers
        if let referer, !referer.isEmpty, all["Referer"] == nil, all["referer"] == nil {
            all["Referer"] = referer
        }
        return all
    }
}

/// An external subtitle file (SRT or WebVTT) offered by a provider.
public struct SubtitleFile: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let language: String
    public let url: URL
    public let headers: [String: String]

    public init(id: String = UUID().uuidString, language: String, url: URL, headers: [String: String] = [:]) {
        self.id = id
        self.language = language
        self.url = url
        self.headers = headers
    }
}

public struct LinkBundle: Sendable {
    public let links: [ExtractorLink]
    public let subtitles: [SubtitleFile]

    public init(links: [ExtractorLink], subtitles: [SubtitleFile] = []) {
        self.links = links
        self.subtitles = subtitles
    }
}

public struct HomePageList: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let list: [SearchResponse]

    public init(id: String, name: String, list: [SearchResponse]) {
        self.id = id
        self.name = name
        self.list = list
    }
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
    func loadLinks(data: String) async throws -> LinkBundle
}

/// A resolved, ready-to-play stream used to drive the full-screen player.
public struct PlayableStream: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let subtitle: String?
    public let links: [ExtractorLink]
    public let subtitles: [SubtitleFile]
    /// Key used to store watch progress (the episode ID).
    public let progressKey: String
    public let startAt: Double

    public init(title: String, subtitle: String? = nil, links: [ExtractorLink], subtitles: [SubtitleFile] = [], progressKey: String, startAt: Double = 0) {
        self.title = title
        self.subtitle = subtitle
        self.links = links
        self.subtitles = subtitles
        self.progressKey = progressKey
        self.startAt = startAt
    }
}
