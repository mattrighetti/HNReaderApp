import SwiftUI

extension EnvironmentValues {
    /// UIKit lists extend under the tabs and only need clearance at the end of the scroll.
    @Entry var readerTabBarInset: CGFloat = 0
}

struct ReaderView: View {
    enum AppTab: CaseIterable, Hashable {
        case stories
        case search
        case saved
        case profile

        var label: Label<Text, Image> {
            switch self {
            case .stories: Label("Stories", systemImage: "house")
            case .search: Label("Search", systemImage: "magnifyingglass")
            case .saved: Label("Saved", systemImage: "bookmark")
            case .profile: Label("Profile", systemImage: "person")
            }
        }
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
        ReaderTabContainer(selection: selectedTab) {
            tabContent(selectedTab)
                .environment(appState)
                .environment(\.readerTabBarInset, ReaderTabBar.inset)
                .safeAreaPadding(.bottom, ReaderTabBar.inset)
                .scrollIndicators(.hidden)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ReaderTabBar(selectedTab: $selectedTab)
                .padding(.horizontal, 20)
                .padding(.bottom, ReaderTabBar.bottomPadding)
        }
        .background(appState.readerBackground)
        .preferredColorScheme(appState.appearance.colorScheme)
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

/// Keep each navigation stack alive without installing a system tab bar.
/// With no page data source, only the floating bar and deep links switch tabs.
private struct ReaderTabContainer<Content: View>: UIViewControllerRepresentable {
    let selection: ReaderView.AppTab
    @ViewBuilder let content: () -> Content

    final class Coordinator {
        var hosts: [ReaderView.AppTab: UIHostingController<Content>] = [:]
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context _: Context) -> UIPageViewController {
        // Page curl drops the feed and discussion safe-area insets on iPhone Duo.
        UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        let host: UIHostingController<Content>
        if let existing = context.coordinator.hosts[selection] {
            existing.rootView = content()
            host = existing
        } else {
            host = UIHostingController(rootView: content())
            context.coordinator.hosts[selection] = host
        }
        guard controller.viewControllers?.first !== host else { return }
        controller.setViewControllers([host], direction: .forward, animated: false)
    }
}

private struct ReaderTabBar: View {
    static let height: CGFloat = 60
    static let bottomPadding: CGFloat = 8
    static let inset = height + bottomPadding

    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppState.self) private var appState
    @Binding var selectedTab: ReaderView.AppTab

    private var tabGlass: Glass {
        if appState.appearance == .charcoal {
            return .clear.tint(appState.readerControlBackground.opacity(0.5))
        }
        return colorScheme == .dark ? .clear : .regular
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ReaderView.AppTab.allCases, id: \.self) { tab in
                tabButton(tab)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: 420)
        .glassEffect(tabGlass, in: Capsule())
    }

    private func tabButton(_ tab: ReaderView.AppTab) -> some View {
        let selected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            tab.label
                .labelStyle(.iconOnly)
                .symbolVariant(selected ? .fill : .none)
                .font(.system(size: 22, weight: selected ? .semibold : .regular))
                .foregroundStyle(.primary.opacity(selected ? 1 : 0.7))
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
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
        @State private var appState: AppState
        private let profile = ProcessInfo.processInfo.arguments.contains("--signed-in-profile")
            ? PreviewData.profileUser : nil

        init() {
            let suiteID = ProcessInfo.processInfo.environment["HNREADER_FIXTURE_ID"].flatMap(UUID.init(uuidString:))
            let state = PreviewData.appState(suiteID: suiteID)
            state.offlineArticles = .preview()
            _appState = State(initialValue: state)
        }

        var body: some View {
            ReaderView(
                initialRows: PreviewData.rows,
                loadsAutomatically: false,
                previewComments: PreviewData.rootComments,
                previewThreads: PreviewData.threads,
                profileAccount: profile.map { HNAuthenticatedAccount(username: $0.id) },
                profileUser: profile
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
            .preferredColorScheme(appState.appearance.colorScheme)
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
