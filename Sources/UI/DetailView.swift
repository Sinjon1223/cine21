import SwiftUI
import SwiftData

struct DetailView: View {
    let item: SearchResponse

    @EnvironmentObject private var registry: RepositoryManager
    @Environment(\.modelContext) private var modelContext
    @Query private var libraryMatches: [LibraryEntry]
    @Query private var progressEntries: [WatchProgress]

    @State private var loaded: LoadResponse?
    @State private var loadError: String?
    @State private var selectedSeason = 1
    @State private var resolvingEpisodeID: String?
    @State private var activeStream: PlayableStream?
    @State private var playError: String?
    @State private var plotExpanded = false

    init(item: SearchResponse) {
        self.item = item
        let key = item.url.absoluteString
        _libraryMatches = Query(filter: #Predicate<LibraryEntry> { $0.urlString == key })
    }

    private var libraryEntry: LibraryEntry? { libraryMatches.first }

    private var seasons: [Int] {
        Array(Set(loaded?.episodes.map(\.season) ?? [])).sorted()
    }

    private var visibleEpisodes: [EpisodeItem] {
        (loaded?.episodes ?? []).filter { $0.season == selectedSeason }
    }

    private var isSeries: Bool { (loaded?.episodes.count ?? 0) > 1 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                if let loaded {
                    actionButtons(loaded)

                    if !loaded.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(loaded.tags, id: \.self) { tag in
                                    Text(tag)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(.white.opacity(0.1), in: Capsule())
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    if !loaded.plot.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(loaded.plot)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(plotExpanded ? nil : 4)
                            if loaded.plot.count > 220 {
                                Button(plotExpanded ? "Less" : "More") {
                                    withAnimation { plotExpanded.toggle() }
                                }
                                .font(.callout.weight(.semibold))
                            }
                        }
                        .padding(.horizontal)
                    }

                    if isSeries { episodeSection }
                } else if let loadError {
                    ContentUnavailableView {
                        Label("Couldn't Load", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("Try Again") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 30)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding(.bottom, 30)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle(loaded?.name ?? item.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if loaded == nil { await load() } }
        .fullScreenCover(item: $activeStream) { stream in
            StreamPlayerView(stream: stream) { position, duration in
                saveProgress(key: stream.progressKey, position: position, duration: duration)
            }
        }
        .alert("Playback Unavailable", isPresented: Binding(
            get: { playError != nil },
            set: { if !$0 { playError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(playError ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: loaded?.backgroundPosterUrl ?? loaded?.posterUrl ?? item.posterUrl, title: nil)
                .frame(height: 260)
                .frame(maxWidth: .infinity)
                .clipped()
                .blur(radius: 18)
                .overlay(LinearGradient(colors: [.clear, AppTheme.background], startPoint: .top, endPoint: .bottom))

            HStack(alignment: .bottom, spacing: 16) {
                RemoteImage(url: loaded?.posterUrl ?? item.posterUrl, title: item.name)
                    .frame(width: 120, height: 178)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.5), radius: 12, y: 6)

                VStack(alignment: .leading, spacing: 6) {
                    Text(loaded?.name ?? item.name)
                        .font(.title2.bold())
                        .lineLimit(3)
                    HStack(spacing: 8) {
                        if let year = loaded?.year ?? item.year { Text(String(year)) }
                        Text((loaded?.type ?? item.type).rawValue)
                        if let rating = item.rating {
                            Label(String(format: "%.1f", rating), systemImage: "star.fill")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Text(item.apiName)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AppTheme.accent.opacity(0.25), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal)
        }
    }

    // MARK: Actions

    private func actionButtons(_ loaded: LoadResponse) -> some View {
        let target = nextEpisode(in: loaded)
        let resume = target.flatMap { resumePosition(for: $0.id) }
        return HStack(spacing: 12) {
            Button {
                if let target { Task { await play(target, in: loaded) } }
            } label: {
                HStack {
                    if let target, resolvingEpisodeID == target.id {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "play.fill")
                    }
                    Text(playTitle(target: target, resume: resume, loaded: loaded))
                        .lineLimit(1)
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.black)
            }
            .disabled(target == nil || resolvingEpisodeID != nil)

            Menu {
                ForEach(WatchType.allCases.filter { $0 != .none }) { type in
                    Button {
                        LibraryEntry.upsert(item, watchType: type, in: modelContext)
                    } label: {
                        if libraryEntry?.watchTypeRaw == type.rawValue {
                            Label(type.title, systemImage: "checkmark")
                        } else {
                            Text(type.title)
                        }
                    }
                }
                if let libraryEntry {
                    Divider()
                    Button("Remove from Library", role: .destructive) {
                        modelContext.delete(libraryEntry)
                        try? modelContext.save()
                    }
                }
            } label: {
                Image(systemName: libraryEntry == nil ? "bookmark" : "bookmark.fill")
                    .font(.headline)
                    .frame(width: 52, height: 50)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(.horizontal)
    }

    private func playTitle(target: EpisodeItem?, resume: Double?, loaded: LoadResponse) -> String {
        guard let target else { return "Unavailable" }
        let verb = resume != nil ? "Resume" : "Play"
        return isSeries ? "\(verb) S\(target.season) E\(target.number)" : verb
    }

    /// The first episode that is in progress, else the first unwatched one, else the first.
    private func nextEpisode(in loaded: LoadResponse) -> EpisodeItem? {
        let episodes = loaded.episodes
        if let inProgress = episodes.first(where: { resumePosition(for: $0.id) != nil }) { return inProgress }
        if let unwatched = episodes.first(where: { !isWatched($0.id) }) { return unwatched }
        return episodes.first
    }

    // MARK: Episodes

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Episodes").font(.title3.bold())
                Spacer()
                if seasons.count > 1 {
                    Menu {
                        Picker("Season", selection: $selectedSeason) {
                            ForEach(seasons, id: \.self) { Text("Season \($0)").tag($0) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Season \(selectedSeason)")
                            Image(systemName: "chevron.down")
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .padding(.horizontal)

            LazyVStack(spacing: 10) {
                ForEach(visibleEpisodes) { episode in
                    Button {
                        if let loaded { Task { await play(episode, in: loaded) } }
                    } label: {
                        episodeRow(episode)
                    }
                    .buttonStyle(.plain)
                    .disabled(resolvingEpisodeID != nil)
                }
            }
            .padding(.horizontal)
        }
    }

    private func episodeRow(_ episode: EpisodeItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.white.opacity(0.08))
                    .frame(width: 54, height: 54)
                if resolvingEpisodeID == episode.id {
                    ProgressView()
                } else if isWatched(episode.id) {
                    Image(systemName: "checkmark").foregroundStyle(AppTheme.accent)
                } else {
                    Text("\(episode.number)").font(.headline)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(episode.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let runtime = episode.runtimeMinutes {
                    Text("\(runtime) min").font(.caption).foregroundStyle(.secondary)
                }
                if let fraction = progressFraction(for: episode.id) {
                    ProgressView(value: fraction).tint(AppTheme.accent)
                }
            }
            Spacer()
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white.opacity(0.85))
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    // MARK: Loading & playback

    private func load() async {
        loadError = nil
        guard let provider = registry.provider(named: item.apiName) else {
            loadError = "The provider \"\(item.apiName)\" that this title came from is not installed. Install it again from Extensions."
            return
        }
        do {
            let response = try await provider.load(url: item.url)
            loaded = response
            selectedSeason = nextEpisode(in: response)?.season ?? response.episodes.first?.season ?? 1
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func play(_ episode: EpisodeItem, in loaded: LoadResponse) async {
        guard let provider = registry.provider(named: item.apiName) else {
            playError = "The provider \"\(item.apiName)\" is not installed."
            return
        }
        resolvingEpisodeID = episode.id
        defer { resolvingEpisodeID = nil }
        do {
            let bundle = try await provider.loadLinks(data: episode.data)
            guard !bundle.links.isEmpty else {
                playError = "No stream links were found for this title. The source may be offline."
                return
            }
            activeStream = PlayableStream(
                title: loaded.name,
                subtitle: isSeries ? "S\(episode.season) E\(episode.number) · \(episode.name)" : nil,
                links: bundle.links,
                subtitles: bundle.subtitles,
                progressKey: episode.id,
                startAt: resumePosition(for: episode.id) ?? 0
            )
        } catch {
            playError = error.localizedDescription
        }
    }

    // MARK: Progress

    private func progress(for key: String) -> WatchProgress? {
        progressEntries.first { $0.episodeId == key }
    }

    private func resumePosition(for key: String) -> Double? {
        guard let entry = progress(for: key), entry.durationSeconds > 0,
              entry.positionSeconds > 10,
              entry.positionSeconds < entry.durationSeconds * 0.95 else { return nil }
        return entry.positionSeconds
    }

    private func isWatched(_ key: String) -> Bool {
        guard let entry = progress(for: key), entry.durationSeconds > 0 else { return false }
        return entry.positionSeconds >= entry.durationSeconds * 0.95
    }

    private func progressFraction(for key: String) -> Double? {
        guard let entry = progress(for: key), entry.durationSeconds > 0, entry.positionSeconds > 10 else { return nil }
        return min(entry.positionSeconds / entry.durationSeconds, 1)
    }

    private func saveProgress(key: String, position: Double, duration: Double) {
        guard position.isFinite, duration.isFinite, duration > 0, position > 5 else { return }
        WatchProgress.upsert(episodeId: key, position: position, duration: duration, in: modelContext)
        if libraryEntry == nil {
            LibraryEntry.upsert(item, watchType: .watching, in: modelContext)
        }
    }
}

// MARK: - Shared visuals

enum AppTheme {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.06)
    static let accent = Color(red: 0.49, green: 0.42, blue: 1.0)
}

/// Poster/backdrop image with a gradient placeholder that shows the title while loading or on failure.
struct RemoteImage: View {
    let url: URL?
    let title: String?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [AppTheme.accent.opacity(0.55), Color(red: 0.08, green: 0.06, blue: 0.2)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let title {
                Text(title)
                    .font(.footnote.weight(.bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(10)
            }
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .easeIn(duration: 0.2))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
        }
        .clipped()
    }
}
