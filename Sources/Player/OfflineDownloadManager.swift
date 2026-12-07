import Foundation
import AVFoundation

@MainActor
public final class OfflineDownloadManager: NSObject, ObservableObject {
    public struct DownloadTaskItem: Identifiable {
        public let id = UUID()
        public let title: String
        public let sourceUrl: URL
        public var progress: Double
        public var isCompleted: Bool
    }

    @Published public var tasks: [DownloadTaskItem] = []

    public func enqueue(title: String, url: URL) {
        tasks.insert(DownloadTaskItem(title: title, sourceUrl: url, progress: 0.0, isCompleted: false), at: 0)
    }

    public func remove(id: UUID) {
        tasks.removeAll { $0.id == id }
    }
}
