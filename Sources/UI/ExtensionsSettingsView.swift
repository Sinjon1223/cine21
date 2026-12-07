import SwiftUI

public struct ExtensionsSettingsView: View {
    @EnvironmentObject private var registry: RepositoryManager
    @EnvironmentObject private var syncManager: SyncAccountManager
    @State private var repoInput = ""
    @State private var pluginInput = ""
    @State private var isAddingRepo = false
    @State private var isInstallingPlugin = false
    @State private var selectedSync: SyncServiceKind = .anilist
    @State private var tokenInput = ""
    @State private var tokenError: String?

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Repository URL or shortcode", text: $repoInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit(addRepository)
                    Button(action: addRepository) {
                        HStack {
                            Text("Add Repository")
                            if isAddingRepo { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isAddingRepo || repoInput.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Add Repository")
                } footer: {
                    Text("Accepts repo.json or plugins.json links, cloudstreamrepo:// links, GitHub file links and repository shortcodes.")
                }

                if !registry.repositories.isEmpty {
                    Section("Repositories") {
                        ForEach(registry.repositories) { repo in
                            NavigationLink(value: repo) {
                                RepositoryRow(repo: repo)
                            }
                        }
                        .onDelete { registry.removeRepositories(at: $0) }
                    }
                }

                Section {
                    ForEach(registry.providers, id: \.internalName) { provider in
                        ProviderRow(provider: provider)
                            .swipeActions {
                                if !registry.isBuiltIn(provider.internalName) {
                                    Button("Remove", role: .destructive) {
                                        registry.uninstall(provider.internalName)
                                    }
                                }
                            }
                    }
                } header: {
                    Text("Installed Providers")
                } footer: {
                    Text("Swipe left on an installed plugin to remove it.")
                }

                Section {
                    TextField("https://…/plugin.js", text: $pluginInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        Task {
                            isInstallingPlugin = true
                            if await registry.installPlugin(fromURLString: pluginInput) { pluginInput = "" }
                            isInstallingPlugin = false
                        }
                    } label: {
                        HStack {
                            Text("Install Plugin")
                            if isInstallingPlugin { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isInstallingPlugin || pluginInput.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Install Plugin from URL")
                } footer: {
                    Text("iOS runs JavaScript (.js) and JSON (.json) plugins. Android .cs3 plugins contain compiled Android code and cannot run on iPhone or iPad.")
                }

                Section("Sync Tracker Token (Keychain)") {
                    Picker("Service", selection: $selectedSync) {
                        ForEach(SyncServiceKind.allCases.filter { $0 != .local }) { svc in
                            Text(svc.rawValue).tag(svc)
                        }
                    }
                    SecureField("Paste personal OAuth/API token", text: $tokenInput)
                    Button("Save Token") {
                        if syncManager.connect(service: selectedSync, token: tokenInput) {
                            tokenInput = ""
                            tokenError = nil
                        } else {
                            tokenError = "Could not save the token to the Keychain."
                        }
                    }
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let tokenError {
                        Text(tokenError).font(.caption).foregroundStyle(.red)
                    }
                }

                Section("Connected Services") {
                    ForEach(SyncServiceKind.allCases.filter { syncManager.connectedServices.contains($0) }) { svc in
                        HStack {
                            Label(svc.rawValue, systemImage: "checkmark.circle.fill")
                            Spacer()
                            if svc != .local {
                                Button("Disconnect", role: .destructive) {
                                    syncManager.disconnect(service: svc)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Extensions")
            .navigationDestination(for: StoredRepository.self) { repo in
                RepositoryDetailView(repositoryURL: repo.url)
            }
            .refreshable { await registry.refreshAllRepositories() }
        }
        // On the stack itself so it also shows while a repository page is pushed.
        .errorAlert(message: Binding(get: { registry.lastError }, set: { registry.lastError = $0 }))
    }

    private func addRepository() {
        guard !isAddingRepo else { return }
        Task {
            isAddingRepo = true
            if await registry.addRepository(from: repoInput) { repoInput = "" }
            isAddingRepo = false
        }
    }
}

private struct RepositoryRow: View {
    let repo: StoredRepository

    var body: some View {
        HStack(spacing: 12) {
            PluginIcon(urlString: repo.manifest.iconUrl, fallback: "shippingbox.fill")
            VStack(alignment: .leading, spacing: 3) {
                Text(repo.manifest.name).font(.headline)
                Text("\(repo.plugins.count) plugins • \(repo.supportedPluginCount) work on iOS")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ProviderRow: View {
    @EnvironmentObject private var registry: RepositoryManager
    let provider: any MainAPIProtocol

    var body: some View {
        Toggle(isOn: Binding(
            get: { registry.enabledProviderNames.contains(provider.internalName) },
            set: { _ in registry.toggleProvider(provider.internalName) }
        )) {
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.displayName).font(.headline)
                HStack(spacing: 6) {
                    Text(provider.language.uppercased())
                    Text("•")
                    if registry.isBuiltIn(provider.internalName) {
                        Text("Built-in")
                    } else if let record = registry.installedPlugins.first(where: { $0.internalName == provider.internalName }) {
                        Text("\(record.kind.label) v\(record.version)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// Lists a repository's plugins with install / update / remove actions.
struct RepositoryDetailView: View {
    let repositoryURL: String
    @EnvironmentObject private var registry: RepositoryManager
    @State private var filter = ""
    @State private var showAndroidOnly = false

    private var repo: StoredRepository? {
        registry.repositories.first { $0.url == repositoryURL }
    }

    var body: some View {
        Group {
            if let repo {
                content(repo)
            } else {
                ContentUnavailableView("Repository Removed", systemImage: "shippingbox")
            }
        }
        .navigationTitle(repo?.manifest.name ?? "Repository")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ repo: StoredRepository) -> some View {
        let supported = repo.plugins.filter { $0.kind.isSupportedOnIOS }
        let androidOnly = repo.plugins.filter { !$0.kind.isSupportedOnIOS }
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ plugin: CSSitePlugin) -> Bool {
            query.isEmpty || plugin.name.lowercased().contains(query) || (plugin.language ?? "").lowercased() == query
        }

        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        PluginIcon(urlString: repo.manifest.iconUrl, fallback: "shippingbox.fill", size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(repo.manifest.name).font(.title3.bold())
                            Text("Updated \(repo.lastUpdated.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let description = repo.manifest.description, !description.isEmpty {
                        Text(description).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            if supported.isEmpty && !androidOnly.isEmpty {
                Section {
                    Label {
                        Text("Every plugin in this repository is an Android plugin (.cs3). They contain compiled Android code, which iPhone and iPad cannot run, so nothing here can be installed. Look for a repository that publishes JavaScript (.js) or JSON plugins.")
                            .font(.callout)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    }
                }
            }

            let visibleSupported = supported.filter(matches)
            if !visibleSupported.isEmpty {
                Section("Available on iOS (\(supported.count))") {
                    ForEach(visibleSupported) { plugin in
                        PluginRow(plugin: plugin, repo: repo)
                    }
                }
            }

            if !androidOnly.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showAndroidOnly) {
                        ForEach(androidOnly.filter(matches)) { plugin in
                            PluginRow(plugin: plugin, repo: repo)
                        }
                    } label: {
                        Text("Android only (\(androidOnly.count))")
                    }
                } footer: {
                    Text("Shown for reference. These need the Android CloudStream app.")
                }
            }
        }
        .searchable(text: $filter, prompt: "Filter plugins")
        .refreshable { await registry.refreshRepository(repo) }
        .overlay {
            if registry.busyItems.contains(repo.url) { ProgressView() }
        }
    }
}

private struct PluginRow: View {
    @EnvironmentObject private var registry: RepositoryManager
    let plugin: CSSitePlugin
    let repo: StoredRepository

    var body: some View {
        HStack(spacing: 12) {
            PluginIcon(urlString: plugin.iconUrl, fallback: "puzzlepiece.extension.fill")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name).font(.headline).lineLimit(1)
                    if let status = plugin.statusLabel {
                        Text(status)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(plugin.status == 0 ? Color.red.opacity(0.3) : Color.orange.opacity(0.3), in: Capsule())
                    }
                }
                Text(detailLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let description = plugin.description, !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            actionButton
        }
        .padding(.vertical, 2)
    }

    private var detailLine: String {
        var parts = ["v\(plugin.version)", plugin.kind.label]
        if let language = plugin.language, !language.isEmpty { parts.append(language.uppercased()) }
        if !plugin.tvTypes.isEmpty { parts.append(plugin.tvTypes.prefix(2).joined(separator: ", ")) }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private var actionButton: some View {
        if registry.busyItems.contains(plugin.url) {
            ProgressView()
        } else if !plugin.kind.isSupportedOnIOS {
            Image(systemName: "nosign")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Android only")
        } else if let installed = registry.installedPlugin(for: plugin) {
            Menu {
                if registry.hasUpdate(plugin) {
                    Button("Update to v\(plugin.version)") { install() }
                } else {
                    Button("Reinstall") { install() }
                }
                Button("Remove", role: .destructive) { registry.uninstall(installed.internalName) }
            } label: {
                Text(registry.hasUpdate(plugin) ? "Update" : "Installed")
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(registry.hasUpdate(plugin) ? AppTheme.accent : Color.white.opacity(0.12), in: Capsule())
            }
        } else {
            Button("Install") { install() }
                .font(.caption.bold())
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .controlSize(.small)
        }
    }

    private func install() {
        Task { await registry.install(plugin, from: repo) }
    }
}

private struct PluginIcon: View {
    let urlString: String?
    let fallback: String
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.25)
                .fill(AppTheme.accent.opacity(0.25))
            Image(systemName: fallback)
                .font(.system(size: size * 0.45))
                .foregroundStyle(AppTheme.accent)
            if let urlString, let url = URL(string: urlString.replacingOccurrences(of: "%size%", with: "128")) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25))
    }
}

extension View {
    /// Shows `message` in an alert and clears it when dismissed.
    func errorAlert(message: Binding<String?>) -> some View {
        alert("Something Went Wrong", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
