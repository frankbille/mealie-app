import MealieKit
import SwiftUI

/// What every top-level screen shares: settings button, re-sign-in banner and their sheets.
struct LibraryChrome: ViewModifier {
    var showsSettings = true
    @Environment(AppSession.self) private var session
    @Environment(RecipeStore.self) private var store
    @State private var showSettings = DebugLaunch.screen == "settings"
    @State private var showSignIn = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if session.needsReauthentication { ReauthBanner { showSignIn = true } }
            }
            .animation(.smooth, value: session.needsReauthentication)
            .toolbar {
                if showsSettings {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("Settings")
                    }
                    if store.showsSyncActivity {
                        ToolbarItem(placement: .topBarLeading) { SyncIndicator { showSettings = true } }
                    }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showSignIn) { SignInView(reauthenticating: true) }
    }
}

extension View {
    func libraryChrome(showsSettings: Bool = true) -> some View { modifier(LibraryChrome(showsSettings: showsSettings)) }
}

private struct ReauthBanner: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "key.fill").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Sign in again").font(.subheadline.weight(.semibold))
                    Text("Your recipes are still available.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.horizontal)
            .padding(.top, 4)
        }
        .buttonStyle(.plain)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityHint("Opens sign in")
    }
}
