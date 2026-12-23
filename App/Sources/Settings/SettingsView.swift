import MealieKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppSession.self) private var session
    @Environment(RecipeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @State private var confirmSignOut = false

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                accountSection
                syncSection
                Section {
                    Toggle("Download All Photos", isOn: $store.downloadsAllPhotos)
                    LabeledContent("Storage Used", value: ByteCountFormatter.string(fromByteCount: store.storageBytes, countStyle: .file))
                } header: {
                    Text("Offline")
                } footer: {
                    Text("Keeps full-size photos on this device so recipes look their best in the kitchen without Wi-Fi.")
                }
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        LabeledContent("Language", value: languageName)
                    }
                    .tint(.primary)
                }
                Section {
                    Button("Sign Out", role: .destructive) { confirmSignOut = true }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", role: .confirm) { dismiss() } } }
            .confirmationDialog("Sign out of Mealie?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { dismiss(); session.signOut() }
            } message: {
                Text("Recipes and photos saved on this device will be removed. Your server is not affected.")
            }
        }
        .tint(Theme.accent)
    }

    /// The language's name in that language, as iOS lists it.
    private var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        let locale = Locale(identifier: code)
        let name = locale.localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    @ViewBuilder private var accountSection: some View {
        Section("Account") {
            if let account = session.account {
                LabeledContent("Name", value: account.displayName.isEmpty ? account.username : account.displayName)
                LabeledContent("Username", value: account.username)
                LabeledContent("Server", value: account.serverURL.host(percentEncoded: false) ?? account.serverURL.absoluteString)
            } else {
                Text("Preview mode").foregroundStyle(.secondary)
            }
            if session.needsReauthentication {
                Label("Your session has expired. Sign in again from the banner on the Recipes tab.", systemImage: "key.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private var syncSection: some View {
        Section {
            LabeledContent("Status") { status }
            if let lastSync = store.lastSync {
                LabeledContent("Last Synced") { Text(lastSync, format: .relative(presentation: .named)) }
            }
            Button {
                Task { await store.sync(force: true) }
            } label: {
                HStack {
                    Text("Sync Now")
                    if isSyncing { Spacer(); ProgressView() }
                }
            }
            .disabled(isSyncing)
            if case .failed(let message) = store.syncState {
                Text(message).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            }
        } header: {
            Text("Sync")
        }
    }

    private var isSyncing: Bool {
        if case .syncing = store.syncState { true } else { false }
    }

    @ViewBuilder private var status: some View {
        switch store.syncState {
        case .idle: Text("Up to date").foregroundStyle(.secondary)
        case .syncing(let progress):
            if let progress { Text(progress, format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary) }
            else { Text("Syncing").foregroundStyle(.secondary) }
        case .offline: Text("\(Image(systemName: "icloud.slash")) Offline").foregroundStyle(.secondary)
        case .failed: Text("\(Image(systemName: "exclamationmark.triangle")) Failed").foregroundStyle(.red)
        }
    }
}
