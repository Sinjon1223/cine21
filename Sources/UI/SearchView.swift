import SwiftUI
import SwiftData

public struct SearchView: View {
    @EnvironmentObject private var registry: RepositoryManager
    @Environment(\.modelContext) private var modelContext
    @State private var query = ""
    @State private var results: [SearchResponse] = []
    @State private var isSearching = false

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 14, alignment: .top)]

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(results) { item in
                        NavigationLink(value: item) {
                            SearchResultCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            ForEach(WatchType.allCases.filter { $0 != .none }) { type in
                                Button(type.title) {
                                    LibraryEntry.upsert(item, watchType: type, in: modelContext)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .overlay {
                if isSearching && results.isEmpty {
                    ProgressView().controlSize(.large)
                } else if results.isEmpty && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if results.isEmpty {
                    ContentUnavailableView(
                        "Search Your Providers",
                        systemImage: "magnifyingglass",
                        description: Text("Searches every enabled provider at once.")
                    )
                }
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Search")
            .navigationDestination(for: SearchResponse.self) { DetailView(item: $0) }
            .searchable(text: $query, prompt: "Movies, shows, anime…")
            // .task(id:) cancels the previous search when the query changes, so a slow,
            // stale response can never overwrite the results of a newer query.
            .task(id: SearchKey(query: query, providers: registry.activeProviders.map(\.internalName))) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    results = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                isSearching = true
                let found = await registry.quickSearch(query: trimmed)
                isSearching = false
                guard !Task.isCancelled else { return }
                results = found
            }
        }
    }
}

private struct SearchKey: Equatable {
    let query: String
    let providers: [String]
}

private struct SearchResultCard: View {
    let item: SearchResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            RemoteImage(url: item.posterUrl, title: item.name)
                .aspectRatio(2 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08)))
            Text(item.name)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
            Text(item.apiName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}
