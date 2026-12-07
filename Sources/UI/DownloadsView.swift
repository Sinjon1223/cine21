import SwiftUI

public struct DownloadsView: View {
    @EnvironmentObject private var downloads: OfflineDownloadManager

    public var body: some View {
        NavigationStack {
            List {
                if downloads.tasks.isEmpty {
                    ContentUnavailableView("No Offline Downloads", systemImage: "arrow.down.circle", description: Text("Queued HLS and MP4 streams appear here."))
                } else {
                    ForEach(downloads.tasks) { task in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(task.title).font(.headline)
                            ProgressView(value: task.progress)
                        }
                    }
                    .onDelete { offsets in
                        // Resolve IDs before mutating: removing one item shifts the indices of the rest.
                        let ids = offsets.map { downloads.tasks[$0].id }
                        ids.forEach { downloads.remove(id: $0) }
                    }
                }
            }
            .navigationTitle("Downloads")
        }
    }
}
