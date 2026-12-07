import SwiftUI
import SwiftData

public struct LibraryView: View {
    @Query(sort: \LibraryEntry.updatedAt, order: .reverse) private var entries: [LibraryEntry]
    @EnvironmentObject private var syncManager: SyncAccountManager
    @EnvironmentObject private var registry: RepositoryManager
    @Environment(\.modelContext) private var modelContext
    @State private var selectedWatchType: WatchType = .watching
    @State private var activeStream: PlayableStream?
    @State private var playbackError: String?

    private var filteredEntries: [LibraryEntry] {
        entries.filter { $0.watchTypeRaw == selectedWatchType.rawValue }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("WatchType", selection: $selectedWatchType) {
                    ForEach(WatchType.allCases.filter { $0 != .none }) { wt in
                        Text(wt.title).tag(wt)
                    }
                }
                .pickerStyle(.segmented)
                .padding()

                List {
                    ForEach(filteredEntries) { entry in
                        Button {
                            // Convert to a Sendable value before crossing into the Task.
                            let item = entry.searchResponse
                            Task { await open(item) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).font(.headline)
                                Text(entry.apiName).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contextMenu {
                            ForEach(WatchType.allCases.filter { $0 != .none && $0 != selectedWatchType }) { wt in
                                Button("Move to \(wt.title)") {
                                    entry.watchTypeRaw = wt.rawValue
                                    entry.updatedAt = .now
                                    try? modelContext.save()
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        let toDelete = offsets.map { filteredEntries[$0] }
                        toDelete.forEach { modelContext.delete($0) }
                        try? modelContext.save()
                    }
                }
                .overlay {
                    if filteredEntries.isEmpty {
                        ContentUnavailableView(
                            "No \(selectedWatchType.title) Titles",
                            systemImage: "bookmark",
                            description: Text("Long-press a title in Home or Search to add it.")
                        )
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(syncManager.connectedServices.count) Synced")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fullScreenCover(item: $activeStream) { stream in
                StreamPlayerView(title: stream.title, links: stream.links)
            }
            .alert("Playback Unavailable", isPresented: Binding(
                get: { playbackError != nil },
                set: { if !$0 { playbackError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(playbackError ?? "")
            }
        }
    }

    private func open(_ item: SearchResponse?) async {
        guard let item else {
            playbackError = "This library entry has an invalid URL."
            return
        }
        if let stream = await registry.resolveStream(for: item) {
            activeStream = stream
        } else {
            playbackError = registry.lastError ?? "This title could not be loaded."
        }
    }
}
