import Foundation
import SwiftData

/// Mirrors com.lagradost.cloudstream3.ui.WatchType
public enum WatchType: Int, Codable, CaseIterable, Sendable, Identifiable {
    case watching = 0
    case completed = 1
    case onHold = 2
    case dropped = 3
    case planToWatch = 4
    case none = 5

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .watching: return "Watching"
        case .completed: return "Completed"
        case .onHold: return "On Hold"
        case .dropped: return "Dropped"
        case .planToWatch: return "Plan to Watch"
        case .none: return "None"
        }
    }
}

@Model
public final class LibraryEntry {
    @Attribute(.unique) public var urlString: String
    public var title: String
    public var apiName: String
    public var tvTypeRaw: String
    public var posterUrlString: String?
    public var watchTypeRaw: Int
    public var updatedAt: Date

    public init(urlString: String, title: String, apiName: String, tvType: TvType, posterUrlString: String?, watchType: WatchType) {
        self.urlString = urlString
        self.title = title
        self.apiName = apiName
        self.tvTypeRaw = tvType.rawValue
        self.posterUrlString = posterUrlString
        self.watchTypeRaw = watchType.rawValue
        self.updatedAt = .now
    }
}

@Model
public final class WatchProgress {
    @Attribute(.unique) public var episodeId: String
    public var positionSeconds: Double
    public var durationSeconds: Double
    public var updatedAt: Date

    public init(episodeId: String, positionSeconds: Double, durationSeconds: Double) {
        self.episodeId = episodeId
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.updatedAt = .now
    }
}

extension LibraryEntry {
    /// Inserts the item into the library, or moves an existing entry to the new list.
    public static func upsert(_ item: SearchResponse, watchType: WatchType, in context: ModelContext) {
        let key = item.url.absoluteString
        let descriptor = FetchDescriptor<LibraryEntry>(predicate: #Predicate { $0.urlString == key })
        if let existing = try? context.fetch(descriptor).first {
            existing.watchTypeRaw = watchType.rawValue
            existing.updatedAt = .now
        } else {
            context.insert(LibraryEntry(
                urlString: key,
                title: item.name,
                apiName: item.apiName,
                tvType: item.type,
                posterUrlString: item.posterUrl?.absoluteString,
                watchType: watchType
            ))
        }
        try? context.save()
    }

    /// Rebuilds a search result so a library entry can be resolved and played again.
    public var searchResponse: SearchResponse? {
        guard let url = URL(string: urlString) else { return nil }
        return SearchResponse(
            id: urlString,
            name: title,
            url: url,
            apiName: apiName,
            type: TvType(rawValue: tvTypeRaw) ?? .movie,
            posterUrl: posterUrlString.flatMap(URL.init(string:))
        )
    }
}

extension WatchProgress {
    /// Saves the playback position for an episode (one row per episode ID).
    public static func upsert(episodeId: String, position: Double, duration: Double, in context: ModelContext) {
        let key = episodeId
        let descriptor = FetchDescriptor<WatchProgress>(predicate: #Predicate { $0.episodeId == key })
        if let existing = try? context.fetch(descriptor).first {
            existing.positionSeconds = position
            existing.durationSeconds = duration
            existing.updatedAt = .now
        } else {
            context.insert(WatchProgress(episodeId: key, positionSeconds: position, durationSeconds: duration))
        }
        try? context.save()
    }
}
