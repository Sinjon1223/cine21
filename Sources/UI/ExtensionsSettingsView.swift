import SwiftUI

public struct ExtensionsSettingsView: View {
    @EnvironmentObject private var registry: RepositoryManager
    @EnvironmentObject private var syncManager: SyncAccountManager
    @State private var newRepoUrl = ""
    @State private var isInstalling = false
    @State private var selectedSync: SyncServiceKind = .anilist
    @State private var tokenInput = ""
    @State private var tokenError: String?

    public var body: some View {
        NavigationStack {
            Form {
                Section("Add CloudStream Repository") {
                    TextField("https://example.com/repo.json", text: $newRepoUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        Task {
                            isInstalling = true
                            // Only clear the field on success so a typo can be corrected.
                            if await registry.addRepository(from: newRepoUrl) {
                                newRepoUrl = ""
                            }
                            isInstalling = false
                        }
                    } label: {
                        if isInstalling {
                            ProgressView()
                        } else {
                            Text("Install Repository")
                        }
                    }
                    .disabled(isInstalling || newRepoUrl.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let err = registry.lastError {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                }

                if !registry.repositories.isEmpty {
                    Section("Repositories") {
                        ForEach(registry.repositories) { repo in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(repo.name).font(.headline)
                                if let desc = repo.description, !desc.isEmpty {
                                    Text(desc).font(.caption).foregroundStyle(.secondary)
                                }
                                Text("\(repo.pluginLists.count) plugin list(s)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { registry.removeRepositories(at: $0) }
                    }
                }

                Section("Installed Providers") {
                    ForEach(registry.providers, id: \.internalName) { provider in
                        Toggle(isOn: Binding(
                            get: { registry.enabledProviderNames.contains(provider.internalName) },
                            set: { _ in registry.toggleProvider(provider.internalName) }
                        )) {
                            VStack(alignment: .leading) {
                                Text(provider.displayName).font(.headline)
                                Text(provider.language.uppercased()).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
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
        }
    }
}
