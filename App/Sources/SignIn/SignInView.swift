import MealieKit
import SwiftUI

struct SignInView: View {
    /// Signing in again to a known server after the token was rejected.
    var reauthenticating = false

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var model: SignInModel
    @State private var showAdvanced = false
    @State private var showOtherWays = false
    @FocusState private var focus: Field?

    private enum Field { case server, username, password, token }

    init(reauthenticating: Bool = false) {
        self.reauthenticating = reauthenticating
        _model = State(initialValue: SignInModel(authenticate: WebAuthenticator().authenticate))
    }

    var body: some View {
        if reauthenticating {
            NavigationStack {
                form
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
            }
        } else {
            form
        }
    }

    private var form: some View {
        ScrollView {
            VStack(spacing: 28) {
                header
                if let info = model.info { methods(info) } else { serverStep }
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background { Theme.warmBackground }
        .sheet(isPresented: $model.showWeb) {
            if let info = model.info {
                WebLoginSheet(server: info.url, headers: model.httpHeaders) { token in
                    Task { if await model.signInWithWeb(token: token, using: session) { dismiss() } }
                }
            }
        }
        .task { await prepare() }
    }

    private func prepare() async {
        if reauthenticating, model.info == nil, let url = session.account?.serverURL {
            model.server = url.absoluteString
            await model.connect(using: session)
        }
        #if DEBUG
        if DebugLaunch.screen == "signin-methods", model.info == nil {
            model.info = ServerInfo(url: URL(string: "https://mealie.example.com")!, version: "v3.4.0", allowsPassword: true,
                                    oidcProviderName: "Authentik")
        }
        #endif
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "fork.knife")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background(Theme.accent.gradient, in: .rect(cornerRadius: 24, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.35), radius: 14, y: 6)
                .accessibilityHidden(true)
            Text(reauthenticating ? "Sign in again" : "Welcome to Mealie").font(Theme.titleFont).multilineTextAlignment(.center)
            Text(reauthenticating ? "Your saved recipes stay on this device while you sign in."
                                  : "Your recipes, in your kitchen, even without Wi-Fi.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    // MARK: Step 1

    private var serverStep: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Server address").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                TextField(String("mealie.example.com"), text: $model.server)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focus, equals: .server)
                    .onSubmit { Task { await model.connect(using: session) } }
                    .fieldBackground()
            }
            advanced
            errorView
            Button {
                Task { await model.connect(using: session) }
            } label: {
                busyLabel("Continue", busy: model.isWorking)
            }
            .primaryButton()
            .disabled(model.server.trimmingCharacters(in: .whitespaces).isEmpty || model.isWorking)
        }
    }

    private var advanced: some View {
        DisclosureGroup(isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add headers your server expects, for example Cloudflare Access tokens.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach($model.headers) { $row in
                    HStack(spacing: 8) {
                        TextField("Name", text: $row.name).textInputAutocapitalization(.never).autocorrectionDisabled().fieldBackground()
                        TextField("Value", text: $row.value).textInputAutocapitalization(.never).autocorrectionDisabled().fieldBackground()
                        Button { model.headers.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle.fill") }
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Remove header")
                    }
                }
                Button("Add Header", systemImage: "plus") { withAnimation { model.headers.append(HeaderRow()) } }
                    .font(.subheadline)
            }
            .padding(.top, 8)
        } label: {
            Text("Advanced").font(.subheadline).foregroundStyle(.secondary)
        }
        .tint(.secondary)
        .onChange(of: showAdvanced) { _, open in if open && model.headers.isEmpty { model.headers.append(HeaderRow()) } }
    }

    // MARK: Step 2

    private func methods(_ info: ServerInfo) -> some View {
        VStack(spacing: 22) {
            serverBadge(info)
            if info.allowsPassword { passwordForm }
            if info.allowsPassword, info.oidcProviderName != nil || info.nativeOIDC != nil {
                Text("or").font(.footnote).foregroundStyle(.secondary)
            }
            if let provider = info.oidcProviderName ?? (info.nativeOIDC != nil ? String(localized: "your provider") : nil) {
                oidcButton(provider: provider, info: info)
            }
            errorView
            if model.offerWebFallback { webButton("Try web sign-in instead", prominent: false) }
            otherWays(info)
        }
    }

    private func serverBadge(_ info: ServerInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 0) {
                Text(info.url.host(percentEncoded: false) ?? info.url.absoluteString).font(.subheadline.weight(.semibold))
                Text(verbatim: "Mealie \(info.version)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !reauthenticating { Button("Change") { model.changeServer() }.font(.subheadline) }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var passwordForm: some View {
        VStack(spacing: 12) {
            TextField("Email or username", text: $model.username)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .username)
                .onSubmit { focus = .password }
                .fieldBackground()
            SecureField("Password", text: $model.password)
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit(submitPassword)
                .fieldBackground()
            Button(action: submitPassword) { busyLabel("Sign In", busy: model.isWorking) }
                .primaryButton()
                .disabled(model.username.isEmpty || model.password.isEmpty || model.isWorking)
        }
    }

    private func submitPassword() {
        guard !model.username.isEmpty, !model.password.isEmpty else { return }
        Task { if await model.signInWithPassword(using: session) { dismiss() } }
    }

    private func oidcButton(provider: String, info: ServerInfo) -> some View {
        Button {
            if info.nativeOIDC != nil {
                Task { if await model.signInWithOIDC(using: session) { dismiss() } }
            } else {
                model.showWeb = true
            }
        } label: {
            Label("Sign in with \(provider)", systemImage: "person.badge.key")
                .frame(maxWidth: .infinity)
        }
        .secondaryButton()
        .disabled(model.isWorking)
    }

    private func webButton(_ title: LocalizedStringKey, prominent: Bool) -> some View {
        Button { model.showWeb = true } label: {
            Label(title, systemImage: "safari").frame(maxWidth: .infinity)
        }
        .modifier(ButtonKind(prominent: prominent))
        .disabled(model.isWorking)
    }

    private func otherWays(_ info: ServerInfo) -> some View {
        let primaryOnly = !model.hasPrimaryMethod
        return DisclosureGroup(isExpanded: Binding(get: { showOtherWays || primaryOnly }, set: { showOtherWays = $0 })) {
            VStack(spacing: 14) {
                if info.usesReverseProxyAuth || primaryOnly {
                    Text(info.usesReverseProxyAuth ? "This server signs you in through a proxy."
                                                   : "This server uses its own web login.")
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                webButton("Sign in on the web", prominent: primaryOnly)
                VStack(alignment: .leading, spacing: 8) {
                    Text("API token").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    SecureField("Paste a token from your Mealie profile", text: $model.token)
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focus, equals: .token)
                        .onSubmit(submitToken)
                        .fieldBackground()
                    Button("Use Token", action: submitToken)
                        .secondaryButton()
                        .disabled(model.token.isEmpty || model.isWorking)
                }
            }
            .padding(.top, 12)
        } label: {
            Text("Other ways to sign in").font(.subheadline).foregroundStyle(.secondary)
        }
        .tint(.secondary)
    }

    private func submitToken() {
        guard !model.token.isEmpty else { return }
        Task { if await model.signInWithToken(using: session) { dismiss() } }
    }

    // MARK: Pieces

    @ViewBuilder private var errorView: some View {
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityAddTraits(.isStaticText)
        }
    }

    private func busyLabel(_ title: LocalizedStringKey, busy: Bool) -> some View {
        HStack(spacing: 8) {
            if busy { ProgressView().tint(.white) }
            Text(title)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ButtonKind: ViewModifier {
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if prominent { content.primaryButton() } else { content.secondaryButton() }
    }
}

private extension View {
    func fieldBackground() -> some View {
        padding(.horizontal, 14).padding(.vertical, 13)
            .background(.fill.tertiary, in: .rect(cornerRadius: 14, style: .continuous))
    }
    func primaryButton() -> some View {
        buttonStyle(.glassProminent).tint(Theme.accent).controlSize(.large)
    }
    func secondaryButton() -> some View {
        buttonStyle(.glass).controlSize(.large)
    }
}
