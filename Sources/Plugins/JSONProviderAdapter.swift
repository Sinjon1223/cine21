import Foundation

/// Tier-2 declarative provider: a JSON file of endpoint templates that return plugin-format JSON.
///
/// ```json
/// {
///   "internalName": "MyApi", "displayName": "My API", "baseUrl": "https://api.example.com",
///   "language": "en", "supportedTypes": ["Movie"], "allowedDomains": ["api.example.com"],
///   "homeEndpoint": "/home", "searchEndpoint": "/search?q={query}",
///   "loadEndpoint": "/load?url={url}", "linksEndpoint": "/links?data={data}"
/// }
/// ```
public struct DeclarativeProviderManifest: Codable, Sendable {
    public let internalName: String
    public let displayName: String
    public let baseUrl: URL
    public let language: String
    public let supportedTypes: [String]
    public let searchEndpoint: String
    public let homeEndpoint: String?
    public let loadEndpoint: String?
    public let linksEndpoint: String?
    public let allowedDomains: [String]
    public let version: Int?

    private enum CodingKeys: String, CodingKey {
        case internalName, displayName, baseUrl, language, supportedTypes, searchEndpoint
        case homeEndpoint, loadEndpoint, linksEndpoint, allowedDomains, version
    }

    public init(internalName: String, displayName: String, baseUrl: URL, language: String = "en", supportedTypes: [String] = ["Movie"], searchEndpoint: String, homeEndpoint: String? = nil, loadEndpoint: String? = nil, linksEndpoint: String? = nil, allowedDomains: [String], version: Int? = nil) {
        self.internalName = internalName
        self.displayName = displayName
        self.baseUrl = baseUrl
        self.language = language
        self.supportedTypes = supportedTypes
        self.searchEndpoint = searchEndpoint
        self.homeEndpoint = homeEndpoint
        self.loadEndpoint = loadEndpoint
        self.linksEndpoint = linksEndpoint
        self.allowedDomains = allowedDomains
        self.version = version
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let name = c.string("internalName", "name"),
              let base = URL.lenient(c.string("baseUrl", "mainUrl")),
              let search = c.string("searchEndpoint") else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "JSON provider needs internalName, baseUrl and searchEndpoint."))
        }
        internalName = name
        displayName = c.string("displayName") ?? name
        baseUrl = base
        language = c.string("language", "lang") ?? "en"
        supportedTypes = c.strings("supportedTypes", "tvTypes", "types")
        searchEndpoint = search
        homeEndpoint = c.string("homeEndpoint")
        loadEndpoint = c.string("loadEndpoint")
        linksEndpoint = c.string("linksEndpoint")
        var domains = c.strings("allowedDomains", "domains")
        if let host = base.host?.lowercased(), !domains.contains(where: { $0.lowercased() == host }) {
            domains.append(host)
        }
        allowedDomains = domains
        version = c.int("version")
    }
}

public struct JSONProviderAdapter: MainAPIProtocol {
    public let manifest: DeclarativeProviderManifest

    public init(manifest: DeclarativeProviderManifest) {
        self.manifest = manifest
    }

    public var internalName: String { manifest.internalName }
    public var displayName: String { manifest.displayName }
    public var mainUrl: URL { manifest.baseUrl }
    public var language: String { manifest.language }
    public var supportedTypes: Set<TvType> {
        let types = manifest.supportedTypes.map { TvType(lenient: $0) }
        return Set(types.isEmpty ? [.movie] : types)
    }

    /// Percent-encodes a value for use inside a query string. `.urlQueryAllowed` leaves "&", "=",
    /// "+", "?", "#" and "/" alone, which would split or truncate the query (e.g. "Tom & Jerry").
    static func encodeComponent(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#/:")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    func endpointURL(_ template: String, placeholder: String, value: String) -> URL? {
        let filled = template.replacingOccurrences(of: "{\(placeholder)}", with: Self.encodeComponent(value))
        guard let url = URL(string: filled, relativeTo: manifest.baseUrl)?.absoluteURL,
              JSPluginEngine.isHostAllowed(url, in: Set(manifest.allowedDomains.map { $0.lowercased() })) else {
            return nil
        }
        return url
    }

    private func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    public func fetchHomePage() async throws -> [HomePageList] {
        guard let template = manifest.homeEndpoint,
              let url = endpointURL(template, placeholder: "page", value: "1") else { return [] }
        let data = try await fetch(url)
        return DTODecode.homeSections(data, providerName: internalName, apiName: displayName, base: mainUrl)
    }

    public func search(query: String) async throws -> [SearchResponse] {
        guard let url = endpointURL(manifest.searchEndpoint, placeholder: "query", value: query) else { return [] }
        let data = try await fetch(url)
        return DTODecode.searchItems(data, apiName: displayName, base: mainUrl)
    }

    public func load(url: URL) async throws -> LoadResponse {
        // Without a load endpoint the item URL itself is treated as a direct, playable stream.
        guard let template = manifest.loadEndpoint,
              let endpoint = endpointURL(template, placeholder: "url", value: url.absoluteString) else {
            return LoadResponse(
                id: url.absoluteString,
                name: url.deletingPathExtension().lastPathComponent,
                url: url,
                apiName: displayName,
                type: supportedTypes.first ?? .movie,
                episodes: [EpisodeItem(id: url.absoluteString + "#movie", number: 1, season: 1, name: "Play", data: url.absoluteString)]
            )
        }
        let data = try await fetch(endpoint)
        let dto = try JSONDecoder().decode(DTOLoad.self, from: data)
        return dto.toLoadResponse(requestedUrl: url, apiName: displayName, base: mainUrl)
    }

    public func loadLinks(data: String) async throws -> LinkBundle {
        guard let template = manifest.linksEndpoint else {
            // Treat the data as a direct stream URL.
            guard let direct = URL.lenient(data, relativeTo: mainUrl) else { return LinkBundle(links: []) }
            return LinkBundle(links: [ExtractorLink(
                source: displayName,
                name: displayName,
                url: direct,
                qualityLabel: "Auto",
                isHLS: direct.pathExtension.lowercased() == "m3u8"
            )])
        }
        guard let endpoint = endpointURL(template, placeholder: "data", value: data) else { return LinkBundle(links: []) }
        let json = try await fetch(endpoint)
        let dto = try? JSONDecoder().decode(DTOLinkBundle.self, from: json)
        return dto?.toBundle(defaultSource: displayName, base: mainUrl) ?? LinkBundle(links: [])
    }
}
