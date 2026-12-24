import SwiftUI

struct ReaderView: View {
    enum AppTab: Hashable {
        case stories
        case search
        case saved
        case profile
    }

    @Environment(AppState.self) private var appState

    @State private var selectedTab: AppTab
    @State private var storyLink: AppState.StoryLink?
    private let initialRows: [StoryRow]
    private let repository: FeedRepository
    private let loadsAutomatically: Bool
    private let previewComments: [Item]?
    private let previewThreads: [Int: [Item]]?
    private let profileAccount: HNAuthenticatedAccount?
    private let profileUser: User?

    init(
        initialRows: [StoryRow] = [],
        repository: FeedRepository = .shared,
        loadsAutomatically: Bool = true,
        previewComments: [Item]? = nil,
        previewThreads: [Int: [Item]]? = nil,
        initialTab: AppTab = .stories,
        profileAccount: HNAuthenticatedAccount? = nil,
        profileUser: User? = nil
    ) {
        self.initialRows = initialRows
        self.repository = repository
        self.loadsAutomatically = loadsAutomatically
        self.previewComments = previewComments
        self.previewThreads = previewThreads
        self.profileAccount = profileAccount
        self.profileUser = profileUser
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Stories", systemImage: "house", value: .stories) {
                StoryFeedView(
                    initialRows: initialRows,
                    repository: repository,
                    loadsAutomatically: loadsAutomatically,
                    previewComments: previewComments,
                    previewThreads: previewThreads,
                    storyLink: $storyLink
                )
                .toolbarVisibility(.hidden, for: .tabBar)
            }

            Tab("Search", systemImage: "magnifyingglass", value: .search) {
                NavigationStack {
                    StorySearchView()
                }
                .toolbarVisibility(.hidden, for: .tabBar)
            }

            Tab("Saved", systemImage: "bookmark", value: .saved) {
                StoryFeedView(
                    initialSelection: .saved,
                    repository: repository,
                    loadsAutomatically: loadsAutomatically,
                    previewComments: previewComments,
                    previewThreads: previewThreads
                )
                .toolbarVisibility(.hidden, for: .tabBar)
            }

            Tab("Profile", systemImage: "person", value: .profile) {
                NavigationStack {
                    HNAccountView(
                        account: profileAccount,
                        previewUser: profileUser,
                        loadsAutomatically: loadsAutomatically
                    )
                }
                .toolbarVisibility(.hidden, for: .tabBar)
            }
        }
        .tabViewStyle(.tabBarOnly)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ReaderTabBar(selectedTab: $selectedTab)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
        }
        .onChange(of: appState.incomingStoryLink, initial: true) { _, link in
            guard let link else { return }
            selectedTab = .stories
            storyLink = link
            appState.incomingStoryLink = nil
        }
    }
}

private struct ReaderTabBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTab: ReaderView.AppTab

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.stories, label: "Stories", systemImage: "house")
            tabButton(.search, label: "Search", systemImage: "magnifyingglass")
            tabButton(.saved, label: "Saved", systemImage: "bookmark")
            tabButton(.profile, label: "Profile", systemImage: "person")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: 420)
        .glassEffect(colorScheme == .dark ? .clear : .regular, in: Capsule())
    }

    private func tabButton(
        _ tab: ReaderView.AppTab, label: LocalizedStringKey, systemImage: String
    ) -> some View {
        let selected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            Label(label, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .symbolVariant(selected ? .fill : .none)
                .font(.system(size: 22, weight: selected ? .semibold : .regular))
                .foregroundStyle(.primary.opacity(selected ? 1 : 0.7))
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#if DEBUG
    /// Full iOS home experience with local story data and working navigation.
    @MainActor
    struct HomeMockCanvas: View {
        @State private var appState = PreviewData.appState()

        var body: some View {
            ReaderView(
                initialRows: PreviewData.rows,
                loadsAutomatically: false,
                previewComments: PreviewData.rootComments,
                previewThreads: PreviewData.threads
            )
            .environment(appState)
        }
    }

    #Preview("iOS · Home · Interactive Mock") {
        HomeMockCanvas()
    }

    struct StoryListCanvas: View {
        var selectedItem: Item? = nil
        @State private var appState = PreviewData.appState()

        var body: some View {
            StoryFeedView(
                initialRows: PreviewData.rows,
                initialSelectedItem: selectedItem,
                loadsAutomatically: false,
                previewComments: PreviewData.rootComments,
                previewThreads: PreviewData.threads
            )
            .environment(appState)
        }
    }

    #Preview("iPad · Stories", traits: .fixedLayout(width: 1000, height: 700)) {
        StoryListCanvas()
            .environment(\.horizontalSizeClass, .regular)
    }

    #Preview("iPad · Discussion", traits: .fixedLayout(width: 1000, height: 700)) {
        StoryListCanvas(selectedItem: PreviewData.stories.first)
            .environment(\.horizontalSizeClass, .regular)
    }

    #Preview("iPad · Saved Empty", traits: .fixedLayout(width: 1000, height: 700)) {
        StoryFeedView(
            initialSelection: .saved,
            loadsAutomatically: false,
            previewComments: nil,
            previewThreads: nil
        )
        .environment(PreviewData.appState(includeSavedStories: false))
        .environment(\.horizontalSizeClass, .regular)
    }

    /// The real Saved screen populated with local stories, comments, and replies.
    struct SavedItemsCanvas: View {
        @State private var appState = PreviewData.appState(
            savedItems: zip(PreviewData.stories, PreviewData.comments).flatMap { [$0.0, $0.1] }
        )

        var body: some View {
            StoryFeedView(
                initialSelection: .saved,
                initialRows: PreviewData.rows,
                loadsAutomatically: false,
                previewComments: PreviewData.rootComments,
                previewThreads: PreviewData.threads
            )
            .environment(appState)
        }
    }

    #Preview("iOS · Saved Stories & Comments · Light (Mock)") {
        SavedItemsCanvas()
            .preferredColorScheme(.light)
    }

    #Preview("iOS · Saved Stories & Comments · Dark (Mock)") {
        SavedItemsCanvas()
            .preferredColorScheme(.dark)
    }

    /// An interactive Canvas backed by the same live API and detail view as the app.
    private struct LiveArticleCanvas: View {
        private static let storyID = 8863

        @State private var appState = PreviewData.appState(includeSavedStories: false)
        @State private var item: Item?
        @State private var errorMessage: String?
        @State private var isLoading = false
        @State private var requestID = UUID()

        var body: some View {
            NavigationStack {
                Group {
                    if let item {
                        StoryDetail(item: item)
                            .navigationBarTitleDisplayMode(.inline)
                    } else if let errorMessage {
                        ContentUnavailableView {
                            Label("Couldn’t load the article", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(errorMessage)
                        } actions: {
                            Button("Try Again") {
                                requestID = UUID()
                            }
                        }
                    } else {
                        ProgressView("Loading a real HN article…")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .environment(appState)
            .task(id: requestID) {
                await loadArticle()
            }
        }

        @MainActor
        private func loadArticle() async {
            guard !isLoading else { return }

            isLoading = true
            item = nil
            errorMessage = nil

            defer {
                isLoading = false
            }

            do {
                guard
                    let loaded = try await NewsService.shared.item(
                        id: Self.storyID,
                        forceRefresh: true
                    )
                else {
                    throw URLError(.resourceUnavailable)
                }

                item = loaded
            } catch {
                if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    #Preview("iOS · Live HN Article") {
        LiveArticleCanvas()
    }
#endif
