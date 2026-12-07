import Foundation

// MARK: - Lenient decoding helpers

/// A coding key built from any string, so one decoder can accept several field spellings.
struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// Consumes one array element of any shape (used to skip elements that fail to decode).
private struct DiscardedValue: Decodable {
    init(from decoder: Decoder) throws {}
}

/// An array that drops elements that fail to decode instead of failing as a whole.
struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        while !container.isAtEnd {
            if let item = try? container.decode(Element.self) {
                items.append(item)
            } else {
                _ = try? container.decode(DiscardedValue.self)
            }
        }
        elements = items
    }
}

enum Lenient {
    /// Leading integer of a string: "2010-05-01" → 2010, "  42 min" → 42.
    static func leadingInt(_ string: String) -> Int? {
        let digits = string.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }
        return Int(digits)
    }
}

extension KeyedDecodingContainer where Key == AnyKey {
    func string(_ names: String...) -> String? {
        for name in names {
            let key = AnyKey(name)
            if let value = (try? decodeIfPresent(String.self, forKey: key)) ?? nil {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if let value = (try? decodeIfPresent(Int.self, forKey: key)) ?? nil { return String(value) }
            if let value = (try? decodeIfPresent(Double.self, forKey: key)) ?? nil { return String(value) }
        }
        return nil
    }

    func int(_ names: String...) -> Int? {
        for name in names {
            let key = AnyKey(name)
            if let value = (try? decodeIfPresent(Int.self, forKey: key)) ?? nil { return value }
            if let value = (try? decodeIfPresent(Double.self, forKey: key)) ?? nil { return Int(value) }
            if let value = (try? decodeIfPresent(String.self, forKey: key)) ?? nil, let parsed = Lenient.leadingInt(value) { return parsed }
        }
        return nil
    }

    func double(_ names: String...) -> Double? {
        for name in names {
            let key = AnyKey(name)
            if let value = (try? decodeIfPresent(Double.self, forKey: key)) ?? nil { return value }
            if let value = (try? decodeIfPresent(String.self, forKey: key)) ?? nil, let parsed = Double(value) { return parsed }
        }
        return nil
    }

    func bool(_ names: String...) -> Bool? {
        for name in names {
            let key = AnyKey(name)
            if let value = (try? decodeIfPresent(Bool.self, forKey: key)) ?? nil { return value }
            if let value = (try? decodeIfPresent(Int.self, forKey: key)) ?? nil { return value != 0 }
            if let value = (try? decodeIfPresent(String.self, forKey: key)) ?? nil { return ["true", "1", "yes"].contains(value.lowercased()) }
        }
        return nil
    }

    func strings(_ names: String...) -> [String] {
        for name in names {
            let key = AnyKey(name)
            if let values = (try? decodeIfPresent([String].self, forKey: key)) ?? nil { return values }
            if let value = (try? decodeIfPresent(String.self, forKey: key)) ?? nil, !value.isEmpty { return [value] }
        }
        return []
    }

    func stringDictionary(_ names: String...) -> [String: String] {
        for name in names {
            if let value = (try? decodeIfPresent([String: String].self, forKey: AnyKey(name))) ?? nil { return value }
        }
        return [:]
    }

    func lossyArray<T: Decodable>(_ type: T.Type, _ names: String...) -> [T] {
        for name in names {
            if let value = (try? decodeIfPresent(LossyArray<T>.self, forKey: AnyKey(name))) ?? nil { return value.elements }
        }
        return []
    }
}

extension URL {
    /// Parses absolute URLs and resolves relative ones (e.g. "/movie/1") against `base`.
    static func lenient(_ string: String?, relativeTo base: URL? = nil) -> URL? {
        guard var raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { raw = "https:" + raw }
        if let url = URL(string: raw), url.scheme != nil { return url }
        if let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let url = URL(string: encoded), url.scheme != nil {
            return url
        }
        if let base, let url = URL(string: raw, relativeTo: base) { return url.absoluteURL }
        return nil
    }
}

// MARK: - CloudStream repository format

/// `repo.json` — https://recloudstream.github.io/csdocs/devs/create-your-own-providers/#repository
public struct CSRepositoryManifest: Codable, Hashable, Sendable {
    public var name: String
    public var description: String?
    public var iconUrl: String?
    public var manifestVersion: Int
    public var pluginLists: [String]

    private enum CodingKeys: String, CodingKey {
        case name, description, iconUrl, manifestVersion, pluginLists
    }

    public init(name: String, description: String? = nil, iconUrl: String? = nil, manifestVersion: Int = 1, pluginLists: [String]) {
        self.name = name
        self.description = description
        self.iconUrl = iconUrl
        self.manifestVersion = manifestVersion
        self.pluginLists = pluginLists
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let lists = c.strings("pluginLists", "pluginList", "plugins")
        guard !lists.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Repository has no pluginLists."))
        }
        name = c.string("name") ?? "Unnamed Repository"
        description = c.string("description")
        iconUrl = c.string("iconUrl", "icon")
        manifestVersion = c.int("manifestVersion") ?? 1
        pluginLists = lists
    }
}

public enum PluginKind: String, Codable, Sendable {
    /// Android DEX bytecode (CloudStream `.cs3`). Cannot run on iOS.
    case androidDex
    /// JavaScript provider run in JavaScriptCore.
    case javascript
    /// Declarative JSON provider (endpoint templates).
    case declarativeJSON
    case unknown

    public var label: String {
        switch self {
        case .androidDex: return "Android only"
        case .javascript: return "JavaScript"
        case .declarativeJSON: return "JSON"
        case .unknown: return "Unknown"
        }
    }

    public var isSupportedOnIOS: Bool { self != .androidDex }

    static func detect(from url: URL) -> PluginKind {
        switch url.pathExtension.lowercased() {
        case "cs3", "dex", "jar", "apk": return .androidDex
        case "js", "mjs": return .javascript
        case "json": return .declarativeJSON
        default: return .unknown
        }
    }
}

/// One entry of a `plugins.json` list.
public struct CSSitePlugin: Codable, Identifiable, Hashable, Sendable {
    public var id: String { url }
    public internal(set) var url: String
    public let name: String
    public let internalName: String
    public let status: Int
    public let version: Int
    public let authors: [String]
    public let description: String?
    public let repositoryUrl: String?
    public let tvTypes: [String]
    public let language: String?
    public let iconUrl: String?
    public let fileSize: Int?

    private enum CodingKeys: String, CodingKey {
        case url, name, internalName, status, version, authors, description, repositoryUrl, tvTypes, language, iconUrl, fileSize
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let url = c.string("url") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Plugin entry has no url."))
        }
        self.url = url
        let resolvedInternalName = c.string("internalName", "name") ?? URL(string: url)?.deletingPathExtension().lastPathComponent ?? url
        internalName = resolvedInternalName
        name = c.string("name", "internalName") ?? resolvedInternalName
        status = c.int("status") ?? 1
        version = c.int("version") ?? 1
        authors = c.strings("authors", "author")
        description = c.string("description")
        repositoryUrl = c.string("repositoryUrl")
        tvTypes = c.strings("tvTypes")
        language = c.string("language", "lang")
        iconUrl = c.string("iconUrl", "icon")
        fileSize = c.int("fileSize")
    }

    public var kind: PluginKind {
        guard let parsed = URL(string: url) else { return .unknown }
        return PluginKind.detect(from: parsed)
    }

    /// CloudStream status codes: 0 = down, 1 = ok, 2 = slow, 3 = beta.
    public var statusLabel: String? {
        switch status {
        case 0: return "Down"
        case 2: return "Slow"
        case 3: return "Beta"
        default: return nil
        }
    }
}

/// A repository the user added, with its last-fetched plugin list.
public struct StoredRepository: Codable, Identifiable, Hashable, Sendable {
    public var id: String { url }
    public let url: String
    public var manifest: CSRepositoryManifest
    public var plugins: [CSSitePlugin]
    public var lastUpdated: Date

    public var supportedPluginCount: Int { plugins.filter { $0.kind.isSupportedOnIOS }.count }
}

/// A plugin installed on this device.
public struct InstalledPlugin: Codable, Identifiable, Hashable, Sendable {
    public var id: String { internalName }
    public let internalName: String
    public var displayName: String
    public var version: Int
    public var kind: PluginKind
    public var fileName: String
    public var sourceUrl: String
    public var repositoryUrl: String?
    public var allowedDomains: [String]
}

// MARK: - Provider result DTOs (shared by JavaScript and JSON plugins)

struct DTOSearchItem: Decodable {
    let name: String
    let url: String
    let type: String?
    let poster: String?
    let year: Int?
    let rating: Double?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let name = c.string("name", "title"), let url = c.string("url", "link", "href") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Item needs name and url."))
        }
        self.name = name
        self.url = url
        type = c.string("type", "tvType")
        poster = c.string("poster", "posterUrl", "image", "thumbnail")
        year = c.int("year")
        rating = c.double("rating", "score")
    }

    func toSearchResponse(apiName: String, base: URL?) -> SearchResponse? {
        guard let parsed = URL.lenient(url, relativeTo: base) else { return nil }
        return SearchResponse(
            id: parsed.absoluteString,
            name: name,
            url: parsed,
            apiName: apiName,
            type: TvType(lenient: type),
            posterUrl: URL.lenient(poster, relativeTo: base),
            year: year,
            rating: rating
        )
    }
}

struct DTOHomeSection: Decodable {
    let name: String
    let items: [DTOSearchItem]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        name = c.string("name", "title") ?? "Featured"
        items = c.lossyArray(DTOSearchItem.self, "items", "list", "results")
    }
}

struct DTOEpisode: Decodable {
    let name: String?
    let season: Int?
    let episode: Int?
    let data: String
    let poster: String?
    let runtime: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let data = c.string("data", "url", "link") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Episode needs data."))
        }
        self.data = data
        name = c.string("name", "title")
        season = c.int("season")
        episode = c.int("episode", "number")
        poster = c.string("poster", "posterUrl", "image")
        runtime = c.int("runtime", "duration")
    }
}

struct DTOLoad: Decodable {
    let name: String?
    let url: String?
    let type: String?
    let poster: String?
    let background: String?
    let year: Int?
    let plot: String?
    let tags: [String]
    let episodes: [DTOEpisode]
    let data: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        name = c.string("name", "title")
        url = c.string("url")
        type = c.string("type", "tvType")
        poster = c.string("poster", "posterUrl", "image")
        background = c.string("background", "backgroundPosterUrl", "backdrop")
        year = c.int("year")
        plot = c.string("plot", "description", "overview")
        tags = c.strings("tags", "genres")
        episodes = c.lossyArray(DTOEpisode.self, "episodes")
        data = c.string("data", "dataUrl")
    }

    func toLoadResponse(requestedUrl: URL, apiName: String, base: URL?) -> LoadResponse {
        let resolvedUrl = URL.lenient(url, relativeTo: base) ?? requestedUrl
        let title = name ?? requestedUrl.lastPathComponent
        var items: [EpisodeItem] = episodes.enumerated().map { index, ep in
            let season = ep.season ?? 1
            let number = ep.episode ?? (index + 1)
            return EpisodeItem(
                id: "\(resolvedUrl.absoluteString)#s\(season)e\(number)#\(index)",
                number: number,
                season: season,
                name: ep.name ?? "Episode \(number)",
                data: ep.data,
                posterUrl: URL.lenient(ep.poster, relativeTo: base),
                runtimeMinutes: ep.runtime
            )
        }
        // Movies usually have no episode list: play the top-level data (or the page URL itself).
        if items.isEmpty {
            items = [EpisodeItem(
                id: resolvedUrl.absoluteString + "#movie",
                number: 1,
                season: 1,
                name: title,
                data: data ?? resolvedUrl.absoluteString
            )]
        }
        return LoadResponse(
            id: resolvedUrl.absoluteString,
            name: title,
            url: resolvedUrl,
            apiName: apiName,
            type: TvType(lenient: type),
            posterUrl: URL.lenient(poster, relativeTo: base),
            backgroundPosterUrl: URL.lenient(background, relativeTo: base),
            year: year,
            plot: plot ?? "",
            tags: tags,
            episodes: items
        )
    }
}

struct DTOLink: Decodable {
    let url: String
    let name: String?
    let source: String?
    let quality: String?
    let isM3u8: Bool?
    let referer: String?
    let headers: [String: String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let url = c.string("url", "file", "src") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Link needs url."))
        }
        self.url = url
        name = c.string("name", "label")
        source = c.string("source", "server")
        quality = c.string("quality", "qualityLabel")
        isM3u8 = c.bool("isM3u8", "isHLS", "hls")
        referer = c.string("referer", "referrer")
        headers = c.stringDictionary("headers")
    }

    func toExtractorLink(defaultSource: String, base: URL?) -> ExtractorLink? {
        guard let parsed = URL.lenient(url, relativeTo: base) else { return nil }
        let qualityText: String
        if let quality, !quality.isEmpty {
            qualityText = Int(quality) != nil ? "\(quality)p" : quality
        } else {
            qualityText = "Auto"
        }
        return ExtractorLink(
            source: source ?? defaultSource,
            name: name ?? source ?? defaultSource,
            url: parsed,
            referer: referer,
            qualityLabel: qualityText,
            isHLS: isM3u8 ?? parsed.pathExtension.lowercased().contains("m3u8"),
            headers: headers
        )
    }
}

struct DTOSubtitle: Decodable {
    let url: String
    let language: String
    let headers: [String: String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let url = c.string("url", "file", "src") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Subtitle needs url."))
        }
        self.url = url
        language = c.string("lang", "language", "label", "name") ?? "Unknown"
        headers = c.stringDictionary("headers")
    }

    func toSubtitleFile(base: URL?) -> SubtitleFile? {
        guard let parsed = URL.lenient(url, relativeTo: base) else { return nil }
        return SubtitleFile(language: language, url: parsed, headers: headers)
    }
}

/// `loadLinks` may return either `{ links: [...], subtitles: [...] }` or a plain array of links.
struct DTOLinkBundle: Decodable {
    let links: [DTOLink]
    let subtitles: [DTOSubtitle]

    init(from decoder: Decoder) throws {
        if let array = try? decoder.singleValueContainer().decode(LossyArray<DTOLink>.self) {
            links = array.elements
            subtitles = []
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        links = c.lossyArray(DTOLink.self, "links", "sources", "streams")
        subtitles = c.lossyArray(DTOSubtitle.self, "subtitles", "subs", "tracks")
    }

    func toBundle(defaultSource: String, base: URL?) -> LinkBundle {
        LinkBundle(
            links: links.compactMap { $0.toExtractorLink(defaultSource: defaultSource, base: base) },
            subtitles: subtitles.compactMap { $0.toSubtitleFile(base: base) }
        )
    }
}

enum DTODecode {
    static func searchItems(_ data: Data, apiName: String, base: URL?) -> [SearchResponse] {
        if let list = try? JSONDecoder().decode(LossyArray<DTOSearchItem>.self, from: data) {
            return list.elements.compactMap { $0.toSearchResponse(apiName: apiName, base: base) }
        }
        // Also accept { "results": [...] } / { "items": [...] }.
        struct Wrapper: Decodable {
            let items: [DTOSearchItem]
            init(from decoder: Decoder) throws {
                items = try decoder.container(keyedBy: AnyKey.self).lossyArray(DTOSearchItem.self, "results", "items", "list", "data")
            }
        }
        let wrapped = (try? JSONDecoder().decode(Wrapper.self, from: data))?.items ?? []
        return wrapped.compactMap { $0.toSearchResponse(apiName: apiName, base: base) }
    }

    static func homeSections(_ data: Data, providerName: String, apiName: String, base: URL?) -> [HomePageList] {
        let sections = (try? JSONDecoder().decode(LossyArray<DTOHomeSection>.self, from: data))?.elements ?? []
        return sections.enumerated().compactMap { index, section in
            let list = section.items.compactMap { $0.toSearchResponse(apiName: apiName, base: base) }
            guard !list.isEmpty else { return nil }
            return HomePageList(id: "\(providerName)#\(index)#\(section.name)", name: section.name, list: list)
        }
    }
}
