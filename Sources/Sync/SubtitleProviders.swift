import Foundation

public enum SubtitleProviderKind: String, CaseIterable, Identifiable, Sendable {
    case openSubtitles = "OpenSubtitles"
    case subdl = "Subdl"
    case subSource = "SubSource"
    case addic7ed = "Addic7ed"

    public var id: String { rawValue }
}

public struct SubtitleTrack: Identifiable, Hashable, Sendable {
    public let id: String
    public let language: String
    public let provider: SubtitleProviderKind
    public let url: URL
}
