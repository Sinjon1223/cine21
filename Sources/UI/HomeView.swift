import SwiftUI
import SwiftData

public struct HomeView: View {
    @EnvironmentObject private var registry: RepositoryManager
    @Environment(\.modelContext) private var modelContext
    @State private var sections: [HomePageList] = []
    @State private var isLoading = false
    @State private var activeStream: PlayableStream?
    @State private var playbackError: String?

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if sections.isEmpty && !isLoading {
                        ContentUnavailableView(
                            "Nothing to Show",
                            systemImage: "film.stack",
                            description: Text("Enable a provider in the Extensions tab.")
                        )
                        .padding(.top, 80)
                    }

                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.name)
                                .font(.title3.bold())
                                .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(section.list) { item in
                                        Button {
                                            Task { await openItem(item) }
                                        } label: {
                                            PosterCard(item: item)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            ForEach(WatchType.allCases.filter { $0 != .none }) { wt in
                                                Button(wt.title) {
                                                    LibraryEntry.upsert(item, watchType: wt, in: modelContext)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                }
                .padding(.vertical)
            }
            .overlay { if isLoading && sections.isEmpty { ProgressView() } }
            .background(Color(red: 0.03, green: 0.03, blue: 0.05).ignoresSafeArea())
            .navigationTitle("CloudStream")
            .refreshable { await reloadHome() }
            // Re-runs whenever providers are toggled in the Extensions tab.
            .task(id: registry.enabledProviderNames) { await reloadHome() }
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

    private func reloadHome() async {
        isLoading = true
        defer { isLoading = false }
        var collected: [HomePageList] = []
        for provider in registry.activeProviders {
            if let lists = try? await provider.fetchHomePage() {
                collected.append(contentsOf: lists)
            }
        }
        sections = collected
    }

    private func openItem(_ item: SearchResponse) async {
        if let stream = await registry.resolveStream(for: item) {
            activeStream = stream
        } else {
            playbackError = registry.lastError ?? "This title could not be loaded."
        }
    }
}

struct PosterCard: View {
    let item: SearchResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [.indigo.opacity(0.6), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 140, height: 200)
                .overlay {
                    if let poster = item.posterUrl {
                        AsyncImage(url: poster) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text(item.type.rawValue)
                        .font(.caption2.bold())
                        .padding(6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(8)
                }
            Text(item.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(width: 140)
        .contentShape(Rectangle())
    }
}
