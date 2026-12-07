import Foundation

public struct DeclarativeProviderManifest: Codable, Sendable {
    public let internalName: String
    public let displayName: String
    public let baseUrl: URL
    public let language: String
    public let supportedTypes: [TvType]
    public let searchEndpoint: String
    public let allowedDomains: [String]
}

/// Tier-2 Declarative JSON Provider Adapter with domain allowlist enforcement
public struct JSONProviderAdapter: MainAPIProtocol {
    public let manifest: DeclarativeProviderManifest

    public var internalName: String { manifest.internalName }
    public var displayName: String { manifest.displayName }
    public var mainUrl: URL { manifest.baseUrl }
    public var language: String { manifest.language }
    public var supportedTypes: Set<TvType> { Set(manifest.supportedTypes) }

    public func fetchHomePage() async throws -> [HomePageList] {
        []
    }

    public func search(query: String) async throws -> [SearchResponse] {
        // .urlQueryAllowed leaves "&", "=", "+", "?" and "#" unescaped, which would split or
        // truncate the query string (e.g. "Tom & Jerry"). Escape them as well.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#/")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: manifest.searchEndpoint.replacingOccurrences(of: "{query}", with: encoded), relativeTo: manifest.baseUrl),
              let host = url.host?.lowercased(),
              manifest.allowedDomains.map({ $0.lowercased() }).contains(host) else {
            return []
        }
        let (data, response) = try await URLSession.shared.data(from: url.absoluteURL)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return []
        }
        return (try? JSONDecoder().decode([SearchResponse].self, from: data)) ?? []
    }

    public func load(url: URL) async throws -> LoadResponse {
        LoadResponse(
            id: url.absoluteString,
            name: url.lastPathComponent,
            url: url,
            apiName: displayName,
            type: manifest.supportedTypes.first ?? .movie,
            posterUrl: nil,
            backgroundPosterUrl: nil,
            year: nil,
            plot: "Loaded via Declarative JSON Adapter.",
            episodes: []
        )
    }

    public func loadLinks(dataUrl: URL) async throws -> [ExtractorLink] {
        []
    }
}
