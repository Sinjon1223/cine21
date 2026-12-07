import SwiftUI
import SwiftData

public struct HomeView: View {
    @EnvironmentObject private var registry: RepositoryManager
    @Environment(\.modelContext) private var modelContext
    @State private var sections: [HomePageList] = []
    @State private var failedProviders: [String] = []
    @State private var isLoading = false

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if let hero = sections.first?.list.first {
                        NavigationLink(value: hero) { HeroCard(item: hero) }
                            .buttonStyle(.plain)
                            .padding(.horizontal)
                    }

                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(section.name).font(.title3.bold())
                                Spacer()
                                Text(section.list.first?.apiName ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(section.list) { item in
                                        NavigationLink(value: item) {
                                            PosterCard(item: item)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu { libraryMenu(for: item) }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }

                    if !failedProviders.isEmpty {
                        Label("Couldn't reach: \(failedProviders.joined(separator: ", ")). Pull down to retry.", systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                    }

                    if sections.isEmpty && !isLoading {
                        ContentUnavailableView {
                            Label("Nothing to Show", systemImage: "film.stack")
                        } description: {
                            Text(registry.activeProviders.isEmpty
                                 ? "Enable a provider in the Extensions tab."
                                 : "Your providers returned nothing. Check your connection and pull to refresh.")
                        }
                        .padding(.top, 80)
                    }
                }
                .padding(.vertical)
            }
            .overlay { if isLoading && sections.isEmpty { ProgressView().controlSize(.large) } }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("CloudStream")
            .navigationDestination(for: SearchResponse.self) { DetailView(item: $0) }
            .refreshable { await reloadHome() }
            // Re-runs whenever providers are installed, removed or toggled.
            .task(id: registry.activeProviders.map(\.internalName)) { await reloadHome() }
        }
    }

    @ViewBuilder
    private func libraryMenu(for item: SearchResponse) -> some View {
        ForEach(WatchType.allCases.filter { $0 != .none }) { type in
            Button(type.title) {
                LibraryEntry.upsert(item, watchType: type, in: modelContext)
            }
        }
    }

    private func reloadHome() async {
        isLoading = true
        defer { isLoading = false }
        let providers = registry.activeProviders
        let results = await withTaskGroup(of: (Int, String, [HomePageList]?).self) { group in
            for (index, provider) in providers.enumerated() {
                group.addTask {
                    (index, provider.displayName, try? await provider.fetchHomePage())
                }
            }
            var collected: [(Int, String, [HomePageList]?)] = []
            for await result in group { collected.append(result) }
            return collected.sorted { $0.0 < $1.0 }
        }
        sections = results.flatMap { $0.2 ?? [] }
        failedProviders = results.filter { $0.2 == nil }.map(\.1)
    }
}

struct HeroCard: View {
    let item: SearchResponse

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: item.posterUrl, title: nil)
                .frame(height: 220)
                .frame(maxWidth: .infinity)
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text("FEATURED")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.5)
                    .foregroundStyle(AppTheme.accent)
                Text(item.name)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    if let year = item.year { Text(String(year)) }
                    Text(item.type.rawValue)
                    Text(item.apiName)
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
            }
            .padding(18)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.08)))
    }
}

struct PosterCard: View {
    let item: SearchResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: item.posterUrl, title: item.name)
                .frame(width: 130, height: 192)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(alignment: .topTrailing) {
                    if let rating = item.rating {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(6)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.08)))
            Text(item.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(width: 130, alignment: .leading)
            if let year = item.year {
                Text(String(year))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 130)
        .contentShape(Rectangle())
    }
}
