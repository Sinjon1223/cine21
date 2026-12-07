import Foundation

/// Built-in provider for the Internet Archive's public-domain film collections (archive.org).
public struct PublicArchiveProvider: MainAPIProtocol {
    public let internalName = "PublicArchiveProvider"
    public let displayName = "Internet Archive"
    public let mainUrl = URL(string: "https://archive.org")!
    public let language = "en"
    public let supportedTypes: Set<TvType> = [.movie, .documentary, .tvSeries]

    public init() {}

    private static let homeCollections: [(id: String, name: String)] = [
        ("feature_films", "Feature Films"),
        ("SciFi_Horror", "Sci-Fi & Horror"),
        ("film_noir", "Film Noir"),
        ("Comedy_Films", "Comedy"),
        ("animationandcartoons", "Animation & Cartoons")
    ]

    private static let playableExtensions: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
    private static let subtitleExtensions: Set<String> = ["srt", "vtt"]

    // MARK: Networking

    private func fetchJSON(_ url: URL) async throws -> Any {
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    static func searchURL(query: String, rows: Int = 40) -> URL? {
        var components = URLComponents(string: "https://archive.org/advancedsearch.php")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fl[]", value: "identifier"),
            URLQueryItem(name: "fl[]", value: "title"),
            URLQueryItem(name: "fl[]", value: "year"),
            URLQueryItem(name: "fl[]", value: "mediatype"),
            URLQueryItem(name: "sort[]", value: "downloads desc"),
            URLQueryItem(name: "rows", value: String(rows)),
            URLQueryItem(name: "output", value: "json")
        ]
        return components?.url
    }

    // MARK: Parsing (static so it can be unit-tested without the network)

    static func parseSearch(_ json: Any, apiName: String) -> [SearchResponse] {
        guard let root = json as? [String: Any],
              let response = root["response"] as? [String: Any],
              let docs = response["docs"] as? [[String: Any]] else { return [] }
        return docs.compactMap { doc in
            guard let identifier = doc["identifier"] as? String,
                  let url = URL(string: "https://archive.org/details/\(identifier)") else { return nil }
            let title = (doc["title"] as? String) ?? identifier
            return SearchResponse(
                id: identifier,
                name: title,
                url: url,
                apiName: apiName,
                type: .movie,
                posterUrl: URL(string: "https://archive.org/services/img/\(identifier)"),
                year: intValue(doc["year"])
            )
        }
    }

    struct ArchiveFile {
        let name: String
        let format: String
        let size: Int
        let height: Int?
    }

    static func parseFiles(_ json: Any) -> [ArchiveFile] {
        guard let root = json as? [String: Any], let files = root["files"] as? [[String: Any]] else { return [] }
        return files.compactMap { file in
            guard let name = file["name"] as? String else { return nil }
            return ArchiveFile(
                name: name,
                format: (file["format"] as? String) ?? "",
                size: intValue(file["size"]) ?? 0,
                height: intValue(file["height"])
            )
        }
    }

    static func downloadURL(identifier: String, fileName: String) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "?#")
        guard let encoded = fileName.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://archive.org/download/\(identifier)/\(encoded)")
    }

    static func parseLinks(_ json: Any, identifier: String, source: String) -> LinkBundle {
        let files = parseFiles(json)
        let videos = files
            .filter { playableExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
            .sorted { $0.size > $1.size }
        let links: [ExtractorLink] = videos.compactMap { file in
            guard let url = downloadURL(identifier: identifier, fileName: file.name) else { return nil }
            var quality = file.height.map { "\($0)p" } ?? (file.format.isEmpty ? "MP4" : file.format)
            if file.size > 0 {
                quality += " • " + ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
            }
            return ExtractorLink(
                id: file.name,
                source: source,
                name: file.name,
                url: url,
                qualityLabel: quality,
                isHLS: url.pathExtension.lowercased() == "m3u8"
            )
        }
        let subtitles: [SubtitleFile] = files
            .filter { subtitleExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
            .compactMap { file in
                guard let url = downloadURL(identifier: identifier, fileName: file.name) else { return nil }
                return SubtitleFile(id: file.name, language: languageLabel(for: file.name), url: url)
            }
        return LinkBundle(links: links, subtitles: subtitles)
    }

    /// "movie.en.srt" → "EN", "movie_spanish.srt" → "movie_spanish".
    static func languageLabel(for fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        let parts = base.split(separator: ".")
        if parts.count > 1, let last = parts.last, (2...3).contains(last.count) {
            return last.uppercased()
        }
        return base
    }

    static func plainText(fromHTML html: String) -> String {
        var text = html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (entity, value) in entities { text = text.replacingOccurrences(of: entity, with: value) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func intValue(_ any: Any?) -> Int? {
        switch any {
        case let value as Int: return value
        case let value as Double: return Int(value)
        case let value as NSNumber: return value.intValue
        case let value as String: return Lenient.leadingInt(value)
        case let value as [Any]: return intValue(value.first)
        default: return nil
        }
    }

    static func identifier(from url: URL) -> String {
        // https://archive.org/details/<identifier>[/...]
        let parts = url.pathComponents
        if let index = parts.firstIndex(of: "details"), parts.indices.contains(index + 1) {
            return parts[index + 1]
        }
        return url.lastPathComponent
    }

    // MARK: MainAPIProtocol

    public func fetchHomePage() async throws -> [HomePageList] {
        try await withThrowingTaskGroup(of: (Int, HomePageList?).self) { group in
            for (index, collection) in Self.homeCollections.enumerated() {
                group.addTask {
                    guard let url = Self.searchURL(query: "collection:(\(collection.id)) AND mediatype:(movies)", rows: 30) else {
                        return (index, nil)
                    }
                    let json = try? await fetchJSON(url)
                    let items = json.map { Self.parseSearch($0, apiName: displayName) } ?? []
                    guard !items.isEmpty else { return (index, nil) }
                    return (index, HomePageList(id: "archive#\(collection.id)", name: collection.name, list: items))
                }
            }
            var results: [(Int, HomePageList)] = []
            for try await (index, list) in group {
                if let list { results.append((index, list)) }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    public func search(query: String) async throws -> [SearchResponse] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let escaped = trimmed.replacingOccurrences(of: "\"", with: "")
        guard let url = Self.searchURL(query: "title:(\(escaped)) AND mediatype:(movies)") else { return [] }
        return Self.parseSearch(try await fetchJSON(url), apiName: displayName)
    }

    public func load(url: URL) async throws -> LoadResponse {
        let identifier = Self.identifier(from: url)
        guard let metadataURL = URL(string: "https://archive.org/metadata/\(identifier)") else {
            throw URLError(.badURL)
        }
        let json = try await fetchJSON(metadataURL)
        let metadata = (json as? [String: Any])?["metadata"] as? [String: Any] ?? [:]
        let title = (metadata["title"] as? String) ?? identifier
        let description: String = {
            if let text = metadata["description"] as? String { return text }
            if let parts = metadata["description"] as? [String] { return parts.joined(separator: "\n") }
            return ""
        }()
        let year = Self.intValue(metadata["year"]) ?? Self.intValue(metadata["date"])
        let subjects: [String] = {
            if let list = metadata["subject"] as? [String] { return list }
            if let text = metadata["subject"] as? String { return text.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) } }
            return []
        }()
        let poster = URL(string: "https://archive.org/services/img/\(identifier)")
        return LoadResponse(
            id: identifier,
            name: title,
            url: url,
            apiName: displayName,
            type: .movie,
            posterUrl: poster,
            backgroundPosterUrl: poster,
            year: year,
            plot: Self.plainText(fromHTML: description),
            tags: Array(subjects.prefix(6)),
            episodes: [EpisodeItem(id: "archive:\(identifier)", number: 1, season: 1, name: title, data: identifier)]
        )
    }

    public func loadLinks(data: String) async throws -> LinkBundle {
        guard let metadataURL = URL(string: "https://archive.org/metadata/\(data)") else { throw URLError(.badURL) }
        let json = try await fetchJSON(metadataURL)
        return Self.parseLinks(json, identifier: data, source: displayName)
    }
}

/// Built-in provider of open-licensed films and Apple's HLS reference streams, hosted on fast CDNs.
/// Some include alternate audio tracks and subtitles, which makes them handy for testing the player.
public struct OpenMoviesProvider: MainAPIProtocol {
    public let internalName = "OpenMoviesProvider"
    public let displayName = "Open Movies"
    public let mainUrl = URL(string: "https://test-streams.mux.dev")!
    public let language = "en"
    public let supportedTypes: Set<TvType> = [.movie, .documentary]

    public init() {}

    struct Entry {
        let id: String
        let name: String
        let year: Int
        let type: TvType
        let plot: String
        let tags: [String]
        let stream: String
        let quality: String
    }

    static let catalog: [Entry] = [
        Entry(id: "big-buck-bunny", name: "Big Buck Bunny", year: 2008, type: .movie,
              plot: "A giant, good-natured rabbit takes revenge on three bullying rodents. An open movie by the Blender Foundation (CC BY 3.0).",
              tags: ["Animation", "Comedy", "Blender"],
              stream: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8", quality: "Adaptive HLS"),
        Entry(id: "tears-of-steel", name: "Tears of Steel", year: 2012, type: .movie,
              plot: "Warriors and scientists in a future Amsterdam try to save the world from destructive robots. An open movie by the Blender Foundation (CC BY 3.0). Includes subtitle tracks.",
              tags: ["Sci-Fi", "Action", "Blender"],
              stream: "https://test-streams.mux.dev/tos_ismc/main.m3u8", quality: "Adaptive HLS"),
        Entry(id: "bipbop-advanced", name: "HLS Reference: Multi-Audio & Subtitles", year: 2017, type: .documentary,
              plot: "Apple's advanced HLS reference stream with several audio renditions (stereo and 5.1) and an English subtitle track. Use it to try the audio and subtitle menus.",
              tags: ["Test Stream", "Audio Tracks", "Subtitles"],
              stream: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8", quality: "Adaptive HLS"),
        Entry(id: "dolby-atmos-demo", name: "HLS Reference: Dolby Vision & Atmos", year: 2021, type: .documentary,
              plot: "Apple's reference stream with Dolby Vision video and Dolby Atmos audio renditions.",
              tags: ["Test Stream", "HDR", "Atmos"],
              stream: "https://devstreaming-cdn.apple.com/videos/streaming/examples/adv_dv_atmos/main.m3u8", quality: "Adaptive HLS")
    ]

    private func entry(for url: URL) -> Entry? {
        Self.catalog.first { url.absoluteString.hasSuffix("/\($0.id)") }
    }

    private func searchResponse(_ entry: Entry) -> SearchResponse {
        SearchResponse(
            id: entry.id,
            name: entry.name,
            url: URL(string: "https://open-movies.local/\(entry.id)")!,
            apiName: displayName,
            type: entry.type,
            year: entry.year
        )
    }

    public func fetchHomePage() async throws -> [HomePageList] {
        [HomePageList(id: "open-movies", name: "Open Movies & Reference Streams", list: Self.catalog.map(searchResponse))]
    }

    public func search(query: String) async throws -> [SearchResponse] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return Self.catalog
            .filter { $0.name.lowercased().contains(q) || $0.tags.contains { $0.lowercased().contains(q) } }
            .map(searchResponse)
    }

    public func load(url: URL) async throws -> LoadResponse {
        guard let entry = entry(for: url) else { throw URLError(.fileDoesNotExist) }
        return LoadResponse(
            id: entry.id,
            name: entry.name,
            url: url,
            apiName: displayName,
            type: entry.type,
            year: entry.year,
            plot: entry.plot,
            tags: entry.tags,
            episodes: [EpisodeItem(id: "open:\(entry.id)", number: 1, season: 1, name: entry.name, data: entry.stream)]
        )
    }

    public func loadLinks(data: String) async throws -> LinkBundle {
        guard let url = URL(string: data) else { return LinkBundle(links: []) }
        let quality = Self.catalog.first { $0.stream == data }?.quality ?? "Auto"
        return LinkBundle(links: [ExtractorLink(id: data, source: displayName, name: "Primary", url: url, qualityLabel: quality, isHLS: true)])
    }
}
