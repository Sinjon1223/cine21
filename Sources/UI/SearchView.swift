import SwiftUI
import SwiftData

public struct SearchView: View {
    @EnvironmentObject private var registry: RepositoryManager
    @Environment(\.modelContext) private var modelContext
    @State private var query = ""
    @State private var results: [SearchResponse] = []
    @State private var activeStream: PlayableStream?
    @State private var playbackError: String?

    public var body: some View {
        NavigationStack {
            List(results) { item in
                Button {
                    Task { await openItem(item) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.headline)
                        Text("\(item.apiName) • \(item.type.rawValue)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    ForEach(WatchType.allCases.filter { $0 != .none }) { wt in
                        Button(wt.title) {
                            LibraryEntry.upsert(item, watchType: wt, in: modelContext)
                        }
                    }
                }
            }
            .overlay {
                if results.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("QuickSearch")
            .searchable(text: $query, prompt: "Search active extensions...")
            // .task(id:) cancels the previous search when the query changes, so a slow,
            // stale response can never overwrite the results of a newer query.
            .task(id: SearchKey(query: query, providers: registry.enabledProviderNames)) {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                let found = await registry.quickSearch(query: query)
                guard !Task.isCancelled else { return }
                results = found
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

    private func openItem(_ item: SearchResponse) async {
        if let stream = await registry.resolveStream(for: item) {
            activeStream = stream
        } else {
            playbackError = registry.lastError ?? "This title could not be loaded."
        }
    }
}

private struct SearchKey: Equatable {
    let query: String
    let providers: Set<String>
}
