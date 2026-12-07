import Foundation

/// File-system persistence for repositories and installed plugins (Application Support/CloudStream).
enum PluginStore {
    static var baseDirectory: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = root.appendingPathComponent("CloudStream", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var pluginsDirectory: URL {
        let dir = baseDirectory.appendingPathComponent("Plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func load<T: Decodable>(_ type: T.Type, from file: String) -> T? {
        guard let data = try? Data(contentsOf: baseDirectory.appendingPathComponent(file)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to file: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: baseDirectory.appendingPathComponent(file), options: .atomic)
    }
}

public enum RepositoryError: LocalizedError, Sendable {
    case invalidURL
    case http(Int)
    case notARepository
    case androidOnly(String)
    case unsupportedPlugin(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Enter a repository URL (https://…/repo.json), a cloudstreamrepo:// link or a repository shortcode."
        case .http(let code):
            return "The server answered with HTTP \(code)."
        case .notARepository:
            return "That URL is not a CloudStream repository (repo.json) or plugin list (plugins.json)."
        case .androidOnly(let name):
            return "\(name) is an Android plugin (.cs3). It contains compiled Android code, which iOS cannot run. Install a JavaScript (.js) or JSON version of this provider instead."
        case .unsupportedPlugin(let reason):
            return "This plugin could not be loaded: \(reason)"
        }
    }
}

@MainActor
public final class RepositoryManager: ObservableObject {
    @Published public private(set) var repositories: [StoredRepository] = []
    @Published public private(set) var installedPlugins: [InstalledPlugin] = []
    @Published public private(set) var providers: [any MainAPIProtocol] = []
    @Published public private(set) var enabledProviderNames: Set<String> = []
    /// URLs of plugins/repositories currently being downloaded (for progress indicators).
    @Published public private(set) var busyItems: Set<String> = []
    @Published public var lastError: String?

    public static let builtInProviderNames: Set<String> = ["OpenMoviesProvider", "PublicArchiveProvider"]
    private static let enabledKey = "enabledProviderNames"
    private static let reposFile = "repositories.json"
    private static let pluginsFile = "installed-plugins.json"

    /// - Parameter persist: pass false in tests to start empty and never touch disk.
    public init(persist: Bool = true) {
        self.persist = persist
        providers = [OpenMoviesProvider(), PublicArchiveProvider()]
        if persist, let saved = UserDefaults.standard.stringArray(forKey: Self.enabledKey) {
            enabledProviderNames = Set(saved)
        } else {
            enabledProviderNames = Self.builtInProviderNames
        }
        guard persist else { return }
        repositories = PluginStore.load([StoredRepository].self, from: Self.reposFile) ?? []
        installedPlugins = PluginStore.load([InstalledPlugin].self, from: Self.pluginsFile) ?? []
        Task { await restoreInstalledPlugins() }
    }

    private let persist: Bool

    public var activeProviders: [any MainAPIProtocol] {
        providers.filter { enabledProviderNames.contains($0.internalName) }
    }

    public func isBuiltIn(_ internalName: String) -> Bool {
        Self.builtInProviderNames.contains(internalName)
    }

    /// The provider that produced an item (matched by display name, then internal name).
    public func provider(named apiName: String) -> (any MainAPIProtocol)? {
        providers.first { $0.displayName == apiName } ?? providers.first { $0.internalName == apiName }
    }

    public func toggleProvider(_ internalName: String) {
        if enabledProviderNames.contains(internalName) {
            enabledProviderNames.remove(internalName)
        } else {
            enabledProviderNames.insert(internalName)
        }
        saveEnabled()
    }

    public func registerJSONProvider(_ manifest: DeclarativeProviderManifest) {
        register(JSONProviderAdapter(manifest: manifest), enable: true)
    }

    private func register(_ provider: any MainAPIProtocol, enable: Bool) {
        providers.removeAll { $0.internalName == provider.internalName }
        providers.append(provider)
        if enable {
            enabledProviderNames.insert(provider.internalName)
            saveEnabled()
        }
    }

    // MARK: Repositories

    /// Turns what the user typed into a fetchable URL:
    /// - `cloudstreamrepo://host/path` → `https://host/path`
    /// - a bare shortcode (e.g. `megarepo`) → `https://cutt.ly/megarepo` (CloudStream's shortcode service)
    /// - `github.com/<user>/<repo>/blob/<branch>/<path>` → the raw file URL
    /// - a missing scheme gets `https://`
    nonisolated public static func normalizeRepositoryURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("cloudstreamrepo://") {
            text = "https://" + text.dropFirst("cloudstreamrepo://".count)
        } else if lower.hasPrefix("http://") {
            text = "https://" + text.dropFirst("http://".count)
        } else if !lower.contains("://") {
            let isShortcode = !text.contains(".") && !text.contains("/")
            text = isShortcode ? "https://cutt.ly/" + text : "https://" + text
        }
        guard var components = URLComponents(string: text),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }

        if host == "github.com" || host == "www.github.com" {
            let parts = components.path.split(separator: "/").map(String.init)
            if parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" {
                components.host = "raw.githubusercontent.com"
                components.path = "/" + ([parts[0], parts[1]] + parts[3...]).joined(separator: "/")
            }
        }
        return components.url
    }

    private func fetchData(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RepositoryError.http(http.statusCode)
        }
        return data
    }

    /// Fetches a repo.json (or a bare plugins.json) and all of its plugin lists.
    private func fetchRepository(at url: URL) async throws -> StoredRepository {
        let data = try await fetchData(url)
        if let manifest = try? JSONDecoder().decode(CSRepositoryManifest.self, from: data) {
            var plugins: [CSSitePlugin] = []
            var failures = 0
            for list in manifest.pluginLists {
                guard let listURL = URL(string: list, relativeTo: url)?.absoluteURL else { failures += 1; continue }
                do {
                    let listData = try await fetchData(listURL)
                    let entries = try JSONDecoder().decode(LossyArray<CSSitePlugin>.self, from: listData).elements
                    plugins.append(contentsOf: entries.map { $0.resolvingURL(against: listURL) })
                } catch {
                    failures += 1
                }
            }
            if plugins.isEmpty && failures > 0 {
                throw RepositoryError.unsupportedPlugin("none of the repository's plugin lists could be downloaded.")
            }
            return StoredRepository(url: url.absoluteString, manifest: manifest, plugins: plugins, lastUpdated: .now)
        }
        // Some people share the plugins.json link directly.
        if let entries = try? JSONDecoder().decode(LossyArray<CSSitePlugin>.self, from: data), !entries.elements.isEmpty {
            let manifest = CSRepositoryManifest(
                name: url.deletingLastPathComponent().lastPathComponent.isEmpty ? (url.host ?? "Plugins") : url.deletingLastPathComponent().lastPathComponent,
                description: "Plugin list",
                pluginLists: [url.absoluteString]
            )
            return StoredRepository(url: url.absoluteString, manifest: manifest, plugins: entries.elements.map { $0.resolvingURL(against: url) }, lastUpdated: .now)
        }
        throw RepositoryError.notARepository
    }

    /// Returns true when the repository was fetched and added (or refreshed).
    @discardableResult
    public func addRepository(from input: String) async -> Bool {
        guard let url = Self.normalizeRepositoryURL(input) else {
            lastError = RepositoryError.invalidURL.localizedDescription
            return false
        }
        busyItems.insert(url.absoluteString)
        defer { busyItems.remove(url.absoluteString) }
        do {
            let repo = try await fetchRepository(at: url)
            if let index = repositories.firstIndex(where: { $0.url == repo.url }) {
                repositories[index] = repo
            } else {
                repositories.append(repo)
            }
            saveRepositories()
            lastError = nil
            return true
        } catch {
            lastError = "Could not add repository: \(error.localizedDescription)"
            return false
        }
    }

    public func refreshRepository(_ repo: StoredRepository) async {
        guard let url = URL(string: repo.url) else { return }
        busyItems.insert(repo.url)
        defer { busyItems.remove(repo.url) }
        do {
            let fresh = try await fetchRepository(at: url)
            if let index = repositories.firstIndex(where: { $0.url == repo.url }) {
                repositories[index] = fresh
                saveRepositories()
            }
            lastError = nil
        } catch {
            lastError = "Could not refresh \(repo.manifest.name): \(error.localizedDescription)"
        }
    }

    public func refreshAllRepositories() async {
        for repo in repositories { await refreshRepository(repo) }
    }

    public func removeRepository(_ repo: StoredRepository) {
        repositories.removeAll { $0.url == repo.url }
        saveRepositories()
    }

    public func removeRepositories(at offsets: IndexSet) {
        repositories.remove(atOffsets: offsets)
        saveRepositories()
    }

    // MARK: Plugins

    public func installedPlugin(for plugin: CSSitePlugin) -> InstalledPlugin? {
        installedPlugins.first { $0.sourceUrl == plugin.url } ?? installedPlugins.first { $0.internalName == plugin.internalName }
    }

    public func hasUpdate(_ plugin: CSSitePlugin) -> Bool {
        guard let installed = installedPlugin(for: plugin) else { return false }
        return plugin.version > installed.version
    }

    /// Downloads, validates and enables a plugin from a repository.
    @discardableResult
    public func install(_ plugin: CSSitePlugin, from repo: StoredRepository?) async -> Bool {
        guard plugin.kind.isSupportedOnIOS else {
            lastError = RepositoryError.androidOnly(plugin.name).localizedDescription
            return false
        }
        guard let url = URL(string: plugin.url) else {
            lastError = RepositoryError.invalidURL.localizedDescription
            return false
        }
        return await installPlugin(from: url, kindHint: plugin.kind, fallbackName: plugin.internalName, version: plugin.version, repositoryUrl: repo?.url)
    }

    /// Installs a plugin straight from a `.js` or `.json` URL.
    @discardableResult
    public func installPlugin(fromURLString input: String) async -> Bool {
        guard let url = Self.normalizeRepositoryURL(input) else {
            lastError = RepositoryError.invalidURL.localizedDescription
            return false
        }
        let kind = PluginKind.detect(from: url)
        guard kind.isSupportedOnIOS else {
            lastError = RepositoryError.androidOnly(url.lastPathComponent).localizedDescription
            return false
        }
        return await installPlugin(from: url, kindHint: kind, fallbackName: url.deletingPathExtension().lastPathComponent, version: nil, repositoryUrl: nil)
    }

    private func installPlugin(from url: URL, kindHint: PluginKind, fallbackName: String, version: Int?, repositoryUrl: String?) async -> Bool {
        busyItems.insert(url.absoluteString)
        defer { busyItems.remove(url.absoluteString) }
        do {
            let data = try await fetchData(url)
            let (provider, kind, domains, declaredVersion) = try await Self.makeProvider(data: data, kindHint: kindHint, fallbackName: fallbackName)
            let fileName = Self.safeFileName(provider.internalName) + (kind == .javascript ? ".js" : ".json")

            // Replace any previous version of the same plugin.
            if let old = installedPlugins.first(where: { $0.internalName == provider.internalName }), old.fileName != fileName {
                try? FileManager.default.removeItem(at: PluginStore.pluginsDirectory.appendingPathComponent(old.fileName))
            }
            try data.write(to: PluginStore.pluginsDirectory.appendingPathComponent(fileName), options: .atomic)

            let record = InstalledPlugin(
                internalName: provider.internalName,
                displayName: provider.displayName,
                version: version ?? declaredVersion ?? 1,
                kind: kind,
                fileName: fileName,
                sourceUrl: url.absoluteString,
                repositoryUrl: repositoryUrl,
                allowedDomains: domains
            )
            installedPlugins.removeAll { $0.internalName == record.internalName }
            installedPlugins.append(record)
            savePlugins()
            register(provider, enable: true)
            lastError = nil
            return true
        } catch {
            lastError = "Could not install \(fallbackName): \(error.localizedDescription)"
            return false
        }
    }

    public func uninstall(_ internalName: String) {
        guard !isBuiltIn(internalName) else { return }
        if let record = installedPlugins.first(where: { $0.internalName == internalName }) {
            try? FileManager.default.removeItem(at: PluginStore.pluginsDirectory.appendingPathComponent(record.fileName))
        }
        installedPlugins.removeAll { $0.internalName == internalName }
        providers.removeAll { $0.internalName == internalName }
        enabledProviderNames.remove(internalName)
        savePlugins()
        saveEnabled()
    }

    private func restoreInstalledPlugins() async {
        var failed: [String] = []
        for record in installedPlugins {
            let file = PluginStore.pluginsDirectory.appendingPathComponent(record.fileName)
            do {
                let data = try Data(contentsOf: file)
                let (provider, _, _, _) = try await Self.makeProvider(data: data, kindHint: record.kind, fallbackName: record.internalName)
                register(provider, enable: false)
            } catch {
                failed.append(record.displayName)
            }
        }
        if !failed.isEmpty {
            lastError = "Some plugins could not be loaded: \(failed.joined(separator: ", ")). Reinstall them from their repository."
        }
    }

    /// Builds a provider from plugin bytes off the main thread (evaluating a script can take a moment).
    nonisolated static func makeProvider(data: Data, kindHint: PluginKind, fallbackName: String) async throws -> (any MainAPIProtocol, PluginKind, [String], Int?) {
        try await Task.detached(priority: .userInitiated) {
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            var kind = kindHint
            if kind == .unknown {
                kind = (trimmed.hasPrefix("{") && (try? JSONSerialization.jsonObject(with: data)) != nil) ? .declarativeJSON : .javascript
            }
            switch kind {
            case .declarativeJSON:
                do {
                    let manifest = try JSONDecoder().decode(DeclarativeProviderManifest.self, from: data)
                    return (JSONProviderAdapter(manifest: manifest), .declarativeJSON, manifest.allowedDomains, manifest.version)
                } catch {
                    throw RepositoryError.unsupportedPlugin("the JSON file is not a provider manifest (needs internalName, baseUrl and searchEndpoint).")
                }
            case .javascript:
                guard !trimmed.isEmpty else { throw RepositoryError.unsupportedPlugin("the script is empty.") }
                do {
                    let provider = try JSProvider.load(script: text, fallbackName: fallbackName)
                    return (provider, .javascript, provider.allowedDomains, provider.version)
                } catch {
                    throw RepositoryError.unsupportedPlugin(error.localizedDescription)
                }
            case .androidDex:
                throw RepositoryError.androidOnly(fallbackName)
            case .unknown:
                throw RepositoryError.unsupportedPlugin("unknown plugin format.")
            }
        }.value
    }

    nonisolated static func safeFileName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = name.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
        return cleaned.isEmpty ? UUID().uuidString : cleaned
    }

    // MARK: Search

    public func quickSearch(query: String) async -> [SearchResponse] {
        let targets = activeProviders
        return await withTaskGroup(of: (Int, [SearchResponse]).self) { group in
            for (index, provider) in targets.enumerated() {
                group.addTask {
                    (index, (try? await provider.search(query: query)) ?? [])
                }
            }
            var batches: [(Int, [SearchResponse])] = []
            for await batch in group { batches.append(batch) }
            // Keep provider order stable instead of "whoever answered first".
            return batches.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    // MARK: Persistence

    private func saveEnabled() {
        guard persist else { return }
        UserDefaults.standard.set(Array(enabledProviderNames), forKey: Self.enabledKey)
    }

    private func saveRepositories() {
        guard persist else { return }
        PluginStore.save(repositories, to: Self.reposFile)
    }

    private func savePlugins() {
        guard persist else { return }
        PluginStore.save(installedPlugins, to: Self.pluginsFile)
    }
}

extension CSSitePlugin {
    /// Plugin URLs may be relative to the plugins.json they came from.
    func resolvingURL(against listURL: URL) -> CSSitePlugin {
        guard URL(string: url)?.scheme == nil,
              let absolute = URL(string: url, relativeTo: listURL)?.absoluteString else { return self }
        var copy = self
        copy.url = absolute
        return copy
    }
}
