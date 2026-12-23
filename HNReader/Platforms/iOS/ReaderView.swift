import SwiftUI

struct ReaderView: View {
    enum AppTab: CaseIterable, Hashable {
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
        ReaderTabContainer(selectedTab: $selectedTab, content: tabContent)
        .onChange(of: appState.incomingStoryLink, initial: true) { _, link in
            guard let link else { return }
            selectedTab = .stories
            storyLink = link
            appState.incomingStoryLink = nil
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        switch tab {
        case .stories:
            StoryFeedView(
                initialRows: initialRows,
                repository: repository,
                loadsAutomatically: loadsAutomatically,
                previewComments: previewComments,
                previewThreads: previewThreads,
                storyLink: $storyLink
            )
        case .search:
            NavigationStack {
                StorySearchView()
            }
        case .saved:
            StoryFeedView(
                initialSelection: .saved,
                repository: repository,
                loadsAutomatically: loadsAutomatically,
                previewComments: previewComments,
                previewThreads: previewThreads
            )
        case .profile:
            NavigationStack {
                HNAccountView(
                    account: profileAccount,
                    previewUser: profileUser,
                    loadsAutomatically: loadsAutomatically
                )
            }
        }
    }
}

private struct ReaderTabContainer<Content: View>: View {
    typealias Tab = ReaderView.AppTab

    @Binding var selectedTab: Tab
    @ViewBuilder let content: (Tab) -> Content
    @State private var visited: Set<Tab> = []

    var body: some View {
        // Mount each destination on first use and retain its navigation stack.
        ZStack {
            ForEach(Tab.allCases, id: \.self) { tab in
                let active = tab == selectedTab
                if active || visited.contains(tab) {
                    content(tab)
                        .opacity(active ? 1 : 0)
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                }
            }
        }
        .onChange(of: selectedTab, initial: true) { _, tab in
            visited.insert(tab)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ReaderTabBar(selectedTab: $selectedTab)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
    }
}

private struct ReaderTabBar: View {
    @Binding var selectedTab: ReaderView.AppTab

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.stories, label: "Stories", systemImage: "house")
            tabButton(.search, label: "Search", systemImage: "magnifyingglass")
            tabButton(.saved, label: "Saved", systemImage: "bookmark")
            tabButton(.profile, label: "Profile", systemImage: "person")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: 440)
        .frame(height: 62)
        .background {
            Capsule(style: .continuous)
                .fill(.thinMaterial)
                .environment(\.colorScheme, .dark)
                .overlay(Capsule().fill(.black.opacity(0.38)))
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 10, y: 4)
    }

    private func tabButton(
        _ tab: ReaderView.AppTab,
        label: String,
        systemImage: String
    ) -> some View {
        Button {
            selectedTab = tab
        } label: {
            Image(systemName: systemImage)
                .symbolVariant(selectedTab == tab ? .fill : .none)
                .font(.system(size: 22, weight: selectedTab == tab ? .semibold : .regular))
                .foregroundStyle(selectedTab == tab ? .white : .white.opacity(0.64))
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("reader.tab.\(tab)")
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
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
