import SwiftUI
import SwiftData

public struct LibraryView: View {
    @Query(sort: \LibraryEntry.updatedAt, order: .reverse) private var entries: [LibraryEntry]
    @EnvironmentObject private var syncManager: SyncAccountManager
    @Environment(\.modelContext) private var modelContext
    @State private var selectedWatchType: WatchType = .watching

    private var filteredEntries: [LibraryEntry] {
        entries.filter { $0.watchTypeRaw == selectedWatchType.rawValue }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(WatchType.allCases.filter { $0 != .none }) { type in
                            let count = entries.filter { $0.watchTypeRaw == type.rawValue }.count
                            Button {
                                selectedWatchType = type
                            } label: {
                                Text(count > 0 ? "\(type.title) \(count)" : type.title)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(selectedWatchType == type ? AppTheme.accent : .white.opacity(0.08), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }

                List {
                    ForEach(filteredEntries) { entry in
                        if let item = entry.searchResponse {
                            NavigationLink(value: item) {
                                HStack(spacing: 12) {
                                    RemoteImage(url: item.posterUrl, title: nil)
                                        .frame(width: 46, height: 68)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.title).font(.headline).lineLimit(2)
                                        Text(entry.apiName).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .contextMenu {
                                ForEach(WatchType.allCases.filter { $0 != .none && $0 != selectedWatchType }) { type in
                                    Button("Move to \(type.title)") {
                                        entry.watchTypeRaw = type.rawValue
                                        entry.updatedAt = .now
                                        try? modelContext.save()
                                    }
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        let toDelete = offsets.map { filteredEntries[$0] }
                        toDelete.forEach { modelContext.delete($0) }
                        try? modelContext.save()
                    }
                    .listRowBackground(Color.white.opacity(0.04))
                }
                .scrollContentBackground(.hidden)
                .overlay {
                    if filteredEntries.isEmpty {
                        ContentUnavailableView(
                            "No \(selectedWatchType.title) Titles",
                            systemImage: "bookmark",
                            description: Text("Use the bookmark button on a title, or long-press it in Home or Search.")
                        )
                    }
                }
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Library")
            .navigationDestination(for: SearchResponse.self) { DetailView(item: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(syncManager.connectedServices.count) Synced")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
