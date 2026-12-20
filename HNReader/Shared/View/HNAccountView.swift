import SwiftUI

struct HNAccountView: View {
    private enum Field: Hashable {
        case username
        case password
    }

    private struct SignInButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        let isSigningIn: Bool

        func makeBody(configuration: Configuration) -> some View {
            let showsAccent = isEnabled || isSigningIn

            return configuration.label
                .foregroundStyle(showsAccent ? Color.black : Color.primary)
                .background(
                    Color.orange.opacity(showsAccent ? 1 : 0.16),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .opacity(configuration.isPressed ? 0.85 : 1)
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var account: HNAuthenticatedAccount?
    @State private var username = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var hasRestoredSession: Bool
    @State private var isSigningIn = false
    @State private var signInRequest = 0
    @State private var logoutRequest = 0
    @State private var showsLogoutConfirmation = false
    @FocusState private var focusedField: Field?

    private let authenticationClient: HNAuthenticationClient
    private let previewUser: User?
    private let loadsAutomatically: Bool

    init(
        authenticationClient: HNAuthenticationClient = .shared,
        account: HNAuthenticatedAccount? = nil,
        previewUser: User? = nil,
        loadsAutomatically: Bool = true
    ) {
        self.authenticationClient = authenticationClient
        self.previewUser = previewUser
        self.loadsAutomatically = loadsAutomatically
        _account = State(initialValue: account)
        _hasRestoredSession = State(initialValue: !loadsAutomatically)
    }

    var body: some View {
        Group {
            if !hasRestoredSession {
                ProgressView("Checking your Hacker News account…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let account {
                UserDetailView(
                    username: account.username,
                    user: previewUser,
                    loadsAutomatically: loadsAutomatically,
                    showsMacDismissButton: false,
                    showsUpvotes: true
                )
            } else {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            VStack(alignment: .leading, spacing: 24) {
                                HStack(spacing: 12) {
                                    Image("IconPreviewOrange")
                                        .resizable()
                                        .frame(width: 44, height: 44)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .accessibilityHidden(true)

                                    Text("HNReader")
                                        .font(.system(.headline, design: .rounded, weight: .bold))

                                    Spacer(minLength: 8)

                                    Text("ACCOUNT")
                                        .font(.system(.caption2, design: .monospaced, weight: .medium))
                                        .tracking(1.5)
                                        .foregroundStyle(.secondary)
                                }

                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Welcome back.")
                                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                                        .accessibilityAddTraits(.isHeader)

                                    Text(
                                        "Your profile, conversations, and upvotes.\nRight where you left them."
                                    )
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            VStack(alignment: .leading, spacing: 22) {
                                VStack(spacing: 18) {
                                    AccountField(
                                        title: "Username", systemImage: "person",
                                        isFocused: focusedField == .username
                                    ) {
                                        TextField(
                                            "Username",
                                            text: $username,
                                            prompt: Text("Your username").foregroundStyle(Color.secondary)
                                        )
                                        .textContentType(.username)
                                        .autocorrectionDisabled()
                                        #if os(iOS)
                                            .textInputAutocapitalization(.never)
                                        #endif
                                        .focused($focusedField, equals: .username)
                                        .submitLabel(.next)
                                        .onSubmit { focusedField = .password }
                                        .accessibilityLabel("Username")
                                    }

                                    AccountField(
                                        title: "Password", systemImage: "lock",
                                        isFocused: focusedField == .password
                                    ) {
                                        SecureField(
                                            "Password",
                                            text: $password,
                                            prompt: Text("Your password").foregroundStyle(Color.secondary)
                                        )
                                        .textContentType(.password)
                                        .focused($focusedField, equals: .password)
                                        .submitLabel(.go)
                                        .onSubmit(submit)
                                        .accessibilityLabel("Password")
                                    }
                                }

                                if let errorMessage {
                                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                        .font(.callout)
                                        .foregroundStyle(.red)
                                        .padding(12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                                }

                                Button(action: submit) {
                                    HStack(spacing: 10) {
                                        if isSigningIn {
                                            ProgressView()
                                                .controlSize(.small)
                                                .tint(.black)
                                                .colorMultiply(.black)
                                        }

                                        Text(isSigningIn ? "Signing In…" : "Sign In")
                                            .font(.headline.weight(.semibold))

                                        if !isSigningIn {
                                            Image(systemName: "arrow.right")
                                                .font(.subheadline.weight(.semibold))
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 16)
                                    .frame(maxWidth: .infinity, minHeight: 52)
                                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(SignInButtonStyle(isSigningIn: isSigningIn))
                                .disabled(!canSubmit)

                                Divider()

                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "lock.shield")
                                        .font(.body)
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Your password stays private")
                                            .font(.caption.weight(.semibold))

                                        Text(
                                            "Sent directly to Hacker News over HTTPS. Never stored by HNReader."
                                        )
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(22)
                            .background(
                                colorScheme == .dark
                                    ? PlatformColors.controlBackground : PlatformColors.textBackground,
                                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                            }
                            .shadow(
                                color: .black.opacity(colorScheme == .dark ? 0.16 : 0.05), radius: 24, y: 10)
                        }
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 36)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: geometry.size.height)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollIndicators(.hidden)
                }
                .background {
                    ZStack {
                        PlatformColors.textBackground

                        LinearGradient(
                            colors: [Color.orange.opacity(0.09), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                    .ignoresSafeArea()
                }
            }
        }
        .background(PlatformColors.textBackground)
        .navigationTitle(account == nil ? "Hacker News Account" : "Profile")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if account != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(
                            "Sign Out",
                            systemImage: "rectangle.portrait.and.arrow.right",
                            role: .destructive
                        ) {
                            showsLogoutConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Account actions")
                    .help("Account actions")
                }
            }
        }
        .task {
            await restoreSession()
        }
        .task(id: signInRequest) {
            guard signInRequest > 0 else { return }
            await signIn()
        }
        .task(id: logoutRequest) {
            guard logoutRequest > 0 else { return }
            await logout()
        }
        .confirmationDialog(
            "Sign out of Hacker News?",
            isPresented: $showsLogoutConfirmation,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                logoutRequest += 1
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can sign in again at any time.")
        }
    }

    private var canSubmit: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
            && !isSigningIn
    }

    private func submit() {
        guard canSubmit else { return }
        focusedField = nil
        signInRequest += 1
    }

    @MainActor
    private func restoreSession() async {
        guard loadsAutomatically, !Task.isCancelled else { return }
        account = await authenticationClient.currentAccount()
        guard !Task.isCancelled else { return }
        hasRestoredSession = true
    }

    @MainActor
    private func signIn() async {
        guard canSubmit, !Task.isCancelled else { return }
        isSigningIn = true
        errorMessage = nil
        defer { isSigningIn = false }

        do {
            let result = try await authenticationClient.login(
                username: username,
                password: password
            )
            try Task.checkCancellation()
            password = ""
            account = result
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func logout() async {
        await authenticationClient.logout()
        guard !Task.isCancelled else { return }
        password = ""
        errorMessage = nil
        account = nil
    }
}

private struct AccountField<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let systemImage: String
    let isFocused: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .accessibilityHidden(true)

            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.body)
                    .foregroundStyle(isFocused ? Color.orange : Color.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                content
                    .font(.body)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(minHeight: 52)
            .background(
                colorScheme == .dark
                    ? PlatformColors.textBackground.opacity(0.6)
                    : PlatformColors.controlBackground.opacity(0.65),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.orange : PlatformColors.separator.opacity(0.4),
                        lineWidth: isFocused ? 1.5 : 1
                    )
            }
        }
    }
}

struct HNCommentContextView: View {
    let comment: Item

    @State private var story: Item?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var retryRequest = 0

    private let service: NewsService

    init(comment: Item, service: NewsService = .shared) {
        self.comment = comment
        self.service = service
    }

    var body: some View {
        Group {
            if let story {
                StoryDetail(item: story)
            } else if isLoading || errorMessage == nil {
                ProgressView("Loading context…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Couldn’t load context", systemImage: "bubble.left.and.exclamationmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") {
                        retryRequest += 1
                    }

                    Link("View on Hacker News", destination: comment.discussionURL)
                }
            }
        }
        .background(PlatformColors.textBackground)
        .navigationTitle("Context")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: retryRequest) {
            await loadContext()
        }
    }

    @MainActor
    private func loadContext() async {
        guard story == nil, !isLoading, !Task.isCancelled else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            story = try await service.storyContext(for: comment)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

#if DEBUG
    @MainActor
    private struct HNProfileMockCanvas: View {
        @State private var appState = PreviewData.appState()

        private let account = HNAuthenticatedAccount(username: "mattrighetti")
        private let user = User(
            id: "mattrighetti",
            created: 1_480_896_000,
            karma: 2_847,
            about: "iOS developer, reader, and occasional Hacker News commenter.",
            submitted: Array(1...86)
        )

        var body: some View {
            #if os(iOS)
                ReaderView(
                    initialRows: PreviewData.rows,
                    loadsAutomatically: false,
                    previewComments: PreviewData.rootComments,
                    previewThreads: PreviewData.threads,
                    initialTab: .profile,
                    profileAccount: account,
                    profileUser: user
                )
                .environment(appState)
            #else
                NavigationStack {
                    HNAccountView(
                        account: account,
                        previewUser: user,
                        loadsAutomatically: false
                    )
                }
                .environment(appState)
                .frame(minWidth: 440, minHeight: 620)
            #endif
        }
    }

    #Preview("Account · Signed Out · Light") {
        NavigationStack {
            HNAccountView(loadsAutomatically: false)
        }
        .environment(PreviewData.appState())
        .preferredColorScheme(.light)
    }

    #Preview("Account · Signed Out · Dark") {
        NavigationStack {
            HNAccountView(loadsAutomatically: false)
        }
        .environment(PreviewData.appState())
        .preferredColorScheme(.dark)
    }

    #Preview("Profile · Mock") {
        HNProfileMockCanvas()
    }
#endif
