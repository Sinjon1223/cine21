import Foundation

public struct CSRepositoryManifest: Codable, Identifiable, Sendable {
    public var id: String { name + "_" + (pluginLists.first ?? "") }
    public let iconUrl: String?
    public let name: String
    public let description: String?
    public let manifestVersion: Int
    public let pluginLists: [String]
}

public struct CSSitePlugin: Codable, Identifiable, Sendable {
    public var id: String { internalName }
    public let url: String
    public let status: Int
    public let version: Int
    public let internalName: String
    public let authors: [String]
    public let description: String?
    public let repositoryUrl: String?
    public let tvTypes: [String]?
    public let language: String?
    public let iconUrl: String?
}

@MainActor
public final class RepositoryManager: ObservableObject {
    @Published public var repositories: [CSRepositoryManifest] = []
    @Published public var enabledProviderNames: Set<String> = ["PublicArchiveProvider"]
    @Published public var lastError: String?

    @Published public private(set) var providers: [any MainAPIProtocol] = [
        PublicArchiveProvider()
    ]

    public init() {}

    public var activeProviders: [any MainAPIProtocol] {
        providers.filter { enabledProviderNames.contains($0.internalName) }
    }

    public func toggleProvider(_ internalName: String) {
        if enabledProviderNames.contains(internalName) {
            enabledProviderNames.remove(internalName)
        } else {
            enabledProviderNames.insert(internalName)
        }
    }

    public func registerJSONProvider(_ manifest: DeclarativeProviderManifest) {
        let adapter = JSONProviderAdapter(manifest: manifest)
        if !providers.contains(where: { $0.internalName == adapter.internalName }) {
            providers.append(adapter)
            enabledProviderNames.insert(adapter.internalName)
        }
    }

    /// Returns true when the repository was fetched and added (or was already installed).
    @discardableResult
    public func addRepository(from urlString: String) async -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https", url.host != nil else {
            lastError = "Only HTTPS repository URLs are permitted on iOS."
            return false
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                lastError = "Failed to load repository manifest: HTTP \(http.statusCode)"
                return false
            }
            let manifest = try JSONDecoder().decode(CSRepositoryManifest.self, from: data)
            if !repositories.contains(where: { $0.id == manifest.id }) {
                repositories.append(manifest)
            }
            lastError = nil
            return true
        } catch {
            lastError = "Failed to load repository manifest: \(error.localizedDescription)"
            return false
        }
    }

    public func removeRepositories(at offsets: IndexSet) {
        repositories.remove(atOffsets: offsets)
    }

    /// Loads an item, picks its first episode and resolves playable links.
    public func resolveStream(for item: SearchResponse) async -> PlayableStream? {
        guard let provider = activeProviders.first(where: { $0.displayName == item.apiName }) else {
            lastError = "Provider \"\(item.apiName)\" is not enabled."
            return nil
        }
        do {
            let loaded = try await provider.load(url: item.url)
            guard let firstEpisode = loaded.episodes.first else {
                lastError = "\(item.name) has no playable episodes."
                return nil
            }
            let links = try await provider.loadLinks(dataUrl: firstEpisode.dataUrl)
            guard !links.isEmpty else {
                lastError = "No stream links found for \(item.name)."
                return nil
            }
            lastError = nil
            return PlayableStream(title: item.name, links: links)
        } catch {
            lastError = "Could not load \(item.name): \(error.localizedDescription)"
            return nil
        }
    }

    public func quickSearch(query: String) async -> [SearchResponse] {
        let targets = activeProviders
        return await withTaskGroup(of: [SearchResponse].self) { group in
            for provider in targets {
                group.addTask {
                    (try? await provider.search(query: query)) ?? []
                }
            }
            var merged: [SearchResponse] = []
            for await batch in group { merged.append(contentsOf: batch) }
            return merged
        }
    }
}
