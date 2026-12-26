import SwiftUI

struct StoryFeedView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var selection: AppState.SidebarSelection
    @Binding private var storyLink: AppState.StoryLink?
    private var isSaved: Bool { selection == .saved }
    private let loadsAutomatically: Bool
    private let previewComments: [Item]?
    private let previewThreads: [Int: [Item]]?

    @State private var feed: StoryFeedState
    @State private var revision = UUID()
    private let repository: FeedRepository
    @State private var unreadOnly = false
    @State private var selectedItem: Item?
    @State private var showsSettings = false
    @State private var showsLinkError = false
    @State private var feedTask: Task<Void, Never>?

    init(
        initialSelection: AppState.SidebarSelection = .top,
        initialRows: [StoryRow] = [],
        initialSelectedItem: Item? = nil,
        repository: FeedRepository = .shared,
        loadsAutomatically: Bool = true,
        previewComments: [Item]? = nil,
        previewThreads: [Int: [Item]]? = nil,
        storyLink: Binding<AppState.StoryLink?> = .constant(nil)
    ) {
        _selection = State(initialValue: initialSelection)
        _storyLink = storyLink

        self.loadsAutomatically = loadsAutomatically
        self.previewComments = previewComments
        self.previewThreads = previewThreads
        let startsLoading = loadsAutomatically && initialSelection.category != nil && initialRows.isEmpty
        _feed = State(
            initialValue: StoryFeedState(
                page: .preview(initialRows), phase: startsLoading ? .loading : .loaded
            )
        )
        _selectedItem = State(initialValue: initialSelectedItem)
        self.repository = repository
    }

    private var visibleRows: [StoryRow] {
        let rows = isSaved ? StoryRow.ranked(appState.savedItems) : feed.rows
        guard unreadOnly else { return rows }
        let readIDs = appState.readIDs
        return rows.filter { !readIDs.contains($0.id) || $0.id == selectedItem?.id }
    }

    var body: some View {
        NavigationStack {
            storyList
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if isSaved {
                            Text("Saved")
                                .font(.headline)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityAddTraits(.isHeader)
                        } else {
                            storyPicker
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)

                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") {
                            showsSettings = true
                        }
                        .labelStyle(.iconOnly)
                        .tint(.primary)
                    }
                }
                .navigationDestination(item: $selectedItem) { item in
                    StoryListDestination(
                        item: item, initialComments: previewComments,
                        previewThreads: previewThreads, loadsAutomatically: loadsAutomatically
                    )
                }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView()
        }
        .overlay {
            if storyLink != nil {
                ProgressView("Opening story…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .allowsHitTesting(false)
            }
        }
        .alert("Couldn’t open Hacker News link", isPresented: $showsLinkError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The story couldn’t be loaded. Check the link and try again.")
        }
        .onChange(of: selection) { _, _ in selectedItem = nil }
        .onDisappear { feedTask?.cancel() }
        .task(id: selection) {
            guard loadsAutomatically, !isSaved, !Task.isCancelled else { return }
            unreadOnly = false
            startLoad()
        }
        .task(id: storyLink) { [storyLink] in
            guard let storyLink else { return }
            await openStory(from: storyLink)
        }
    }

    /// Keep the text column readable on wider displays.
    private var listMaxWidth: CGFloat {
        horizontalSizeClass == .regular ? 900 : .infinity
    }

    private var refreshAction: (() -> Void)? {
        guard loadsAutomatically, !isSaved else { return nil }
        return { startLoad(forceRefresh: true) }
    }

    private var storyList: some View {
        StoryList(
            rows: visibleRows,
            rowConfiguration: isSaved ? .saved : .standard,
            status: listStatus,
            loadingPageSize: feed.loadingPageSize,
            pagination: pagination,
            onRefresh: refreshAction,
            onSelect: selectItem
        )
        .frame(maxWidth: listMaxWidth)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var storyPicker: some View {
        Menu {
            Picker("Feed", selection: $selection) {
                ForEach(AppState.SidebarSelection.allCases.filter { $0.category != nil }) { feed in
                    Label(feed.rawValue, systemImage: feed.iconName).tag(feed)
                }
            }

            Divider()

            Toggle("Unread only", isOn: $unreadOnly)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selection.iconName)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color(hue: 0.06, saturation: 0.88, brightness: 0.78))

                Text(selection.rawValue)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityLabel("Choose story feed and filters")
        .tint(.primary)
    }

    private var listStatus: StoryList.Status {
        if feed.phase == .loading { return .loading }
        if case let .failed(message) = feed.phase { return .failed(message) }
        if isSaved {
            return .empty(
                title: "No saved items", message: "Save a story or comment to keep it here for later.",
                systemImage: "bookmark"
            )
        }
        return .empty(
            title: unreadOnly ? "No unread stories" : "No stories yet",
            message: unreadOnly
                ? "Turn off Unread only to see stories you’ve read."
                : "Pull down to refresh the feed.",
            systemImage: "newspaper"
        )
    }

    private var pagination: StoryList.Pagination? {
        guard !isSaved, feed.page.hasMore else { return nil }
        let phase: StoryList.Pagination.Phase =
            switch feed.phase {
            case .loadingMore: .loading
            case let .paginationFailed(message): .failed(message)
            default: .idle
            }
        return .init(
            trigger: .automatic(revision: revision, position: feed.page.nextOffset, prefetchDistance: 6),
            phase: phase, loadMore: startPagination
        )
    }

    private func selectItem(_ item: Item) {
        storyLink = nil
        selectedItem = item
    }

    private func openStory(from link: AppState.StoryLink) async {
        guard !Task.isCancelled, storyLink == link else { return }

        showsSettings = false
        showsLinkError = false
        let service = NewsService.shared

        do {
            guard let item = try await service.item(id: link.itemID) else {
                throw URLError(.resourceUnavailable)
            }

            let story = try await service.storyContext(for: item)
            guard story.type == .story || story.type == .poll || story.type == .job else {
                throw URLError(.resourceUnavailable)
            }
            guard !Task.isCancelled, storyLink == link else { return }

            selectItem(story)
        } catch {
            guard !Task.isCancelled, storyLink == link else { return }
            storyLink = nil
            showsLinkError = true
        }
    }

    @MainActor
    private func startLoad(forceRefresh: Bool = false) {
        guard let category = selection.category else { return }

        feedTask?.cancel()
        revision = UUID()
        feed = StoryFeedState(page: feed.page, phase: .loading)
        feedTask = Task {
            let cached = await repository.cached(category)
            guard !Task.isCancelled, selection.category == category else { return }
            feed = StoryFeedState(page: cached ?? FeedPage(), phase: .loading)
            await request(category, forceRefresh: forceRefresh)
        }
    }

    @MainActor
    private func startPagination() {
        guard loadsAutomatically, let category = selection.category,
              let page = feed.beginPagination()
        else { return }

        feedTask = Task { await request(category, after: page) }
    }

    @MainActor
    private func request(
        _ category: HackerNews.API.Stories, after page: FeedPage? = nil, forceRefresh: Bool = false
    ) async {
        let current = revision
        let onStory: FeedRepository.StoryProgress = { @MainActor row, count in
            guard revision == current, selection.category == category, !Task.isCancelled else { return }
            feed.receive(row, count: count)
        }

        do {
            let result: FeedPage
            if let page {
                result = try await repository.nextPage(after: page, category: category, onStory: onStory)
            } else {
                result = try await repository.feed(category, forceRefresh: forceRefresh, onStory: onStory)
            }
            guard revision == current, selection.category == category, !Task.isCancelled else { return }
            feed = StoryFeedState(page: result)
        } catch {
            guard revision == current, selection.category == category, !Task.isCancelled else { return }
            feed.fail(error.localizedDescription)
        }
    }
}

#if DEBUG
    #Preview("Story feed") {
        StoryFeedView(
            initialRows: PreviewData.rows, loadsAutomatically: false,
            previewComments: PreviewData.rootComments, previewThreads: PreviewData.threads
        )
        .environment(PreviewData.appState())
    }

    #Preview("Saved stories and comments") {
        StoryFeedView(initialSelection: .saved, loadsAutomatically: false)
            .environment(PreviewData.appState(savedItems: PreviewData.stories + PreviewData.comments))
    }
#endif
