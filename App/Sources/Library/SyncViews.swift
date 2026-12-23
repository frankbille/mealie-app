import MealieKit
import SwiftUI

/// Small arrows beside the Settings button while recipes or images are coming in.
struct SyncIndicator: View {
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .symbolEffect(.rotate, options: .repeat(.continuous), isActive: !reduceMotion)
        }
        .accessibilityLabel("Synchronizing")
    }
}

/// Tiny status beside the result count. Detail lives in Settings.
struct SyncBadge: View {
    @Environment(RecipeStore.self) private var store

    var body: some View {
        Group {
            switch store.syncState {
            case .idle, .syncing: EmptyView() // the indicator beside Settings shows that
            case .offline:
                Label("Offline", systemImage: "icloud.slash")
            case .failed:
                Label("Couldn't sync", systemImage: "exclamationmark.triangle")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .transition(.opacity)
        .animation(.default, value: store.syncState)
    }
}

/// Shown instead of the grid while an empty library has never synced.
struct FirstSyncView: View {
    @Environment(RecipeStore.self) private var store

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "fork.knife")
                .font(.system(size: 34))
                .foregroundStyle(Theme.accent)
                .frame(width: 84, height: 84)
                .background(Theme.accent.opacity(0.14), in: .circle)
                .symbolEffect(.pulse)
            Text("Getting your recipes").font(Theme.headingFont)
            Text("This only takes a moment the first time. Afterwards everything works offline.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if case .syncing(let progress?) = store.syncState {
                ProgressView(value: progress).frame(maxWidth: 220).tint(Theme.accent)
            } else {
                ProgressView()
            }
        }
        .padding(32)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Library is empty and not loading.
struct EmptyLibraryView: View {
    @Environment(RecipeStore.self) private var store

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        } actions: {
            Button("Retry") { Task { await store.sync(force: true) } }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
        }
    }

    private var title: LocalizedStringKey {
        switch store.syncState {
        case .offline: "You're offline"
        case .failed: "Couldn't load recipes"
        default: "No recipes yet"
        }
    }
    private var icon: String {
        switch store.syncState {
        case .offline: "icloud.slash"
        case .failed: "exclamationmark.triangle"
        default: "book.pages"
        }
    }
    private var message: LocalizedStringKey {
        switch store.syncState {
        case .offline: "Connect to your server once and your recipes will be saved for offline use."
        case .failed: "Open Settings to see what went wrong."
        default: "Add recipes in Mealie and they will show up here."
        }
    }
}
