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

    @State private var feed: FeedPage
    // Only the page in flight needs empty slots for out-of-order results.
    @State private var incomingRows: [StoryRow?] = []
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var paginationError: String?
    @State private var revision = UUID()
    private let repository: FeedRepository
    @State private var unreadOnly = false
    @State private var selectedItem: Item?
    @State private var showsSettings = false
    @State private var showsLinkError = false
    @State private var refreshTask: Task<Void, Never>?
    @State private var paginationTask: Task<Void, Never>?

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
        _feed = State(initialValue: .preview(initialRows))
        _isLoading = State(initialValue: loadsAutomatically && initialSelection.category != nil && initialRows.isEmpty)
        _selectedItem = State(initialValue: initialSelectedItem)
        self.repository = repository
    }

    private var visibleRows: [StoryRow] {
        let rows: [StoryRow]
        if isSaved {
            rows = StoryRow.ranked(appState.savedItems)
        } else {
            rows = feed.rows + incomingRows.compactMap { $0 }
        }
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
        .onChange(of: selection) { _, _ in
            cancelRequests()
            selectedItem = nil
        }
        .onDisappear { cancelRequests() }
        .task(id: selection) {
            guard loadsAutomatically, !isSaved else { return }
            unreadOnly = false

            await loadFeed()
        }
        .task(id: storyLink) { [storyLink] in
            guard let storyLink else { return }
            await openStory(from: storyLink)
        }
    }

    private var rowConfiguration: StoryRowConfiguration { isSaved ? .saved : .standard }

    /// Keep the text column readable on wider displays.
    private var listMaxWidth: CGFloat {
        horizontalSizeClass == .regular ? 900 : .infinity
    }

    private var refreshAction: (() -> Void)? {
        guard loadsAutomatically, !isSaved else { return nil }
        return { startRefresh() }
    }

    private var storyList: some View {
        StoryList(
            rows: visibleRows,
            rowConfiguration: rowConfiguration,
            status: listStatus,
            loadingPageSize: incomingRows.count,
            pagination: pagination,
            onRefresh: refreshAction,
            onSelect: selectItem
        )
        .frame(maxWidth: listMaxWidth)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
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
        if let errorMessage { return .failed(errorMessage) }
        if isLoading { return .loading }
        if isSaved {
            return .empty(
                title: "No saved items", message: "Save a story or comment to keep it here for later.",
                systemImage: "bookmark"
            )
        }
        return .empty(
            title: unreadOnly ? "No unread stories" : "No stories yet",
            message: unreadOnly ? "Turn off Unread only to see stories you’ve read."
                : "Pull down to refresh the feed.",
            systemImage: "newspaper"
        )
    }

    private var pagination: StoryList.Pagination? {
        guard !isSaved, feed.hasMore else { return nil }
        return .init(
            trigger: .automatic(revision: revision, position: feed.nextOffset, prefetchDistance: 6),
            isLoading: isLoadingMore, errorMessage: paginationError, loadMore: startPagination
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
    private func cancelRequests() {
        refreshTask?.cancel()
        paginationTask?.cancel()
        refreshTask = nil
        paginationTask = nil
    }

    @MainActor
    private func startRefresh() {
        cancelRequests()

        refreshTask = Task { await loadFeed(forceRefresh: true) }
    }

    @MainActor
    private func startPagination() {
        guard !isLoading, !isLoadingMore else { return }

        paginationTask?.cancel()
        paginationTask = Task { await loadMore() }
    }

    @MainActor
    private func loadFeed(forceRefresh: Bool = false) async {
        guard let category = selection.category, !Task.isCancelled else { return }

        revision = UUID()
        let request = revision

        isLoading = true
        incomingRows = []
        isLoadingMore = false
        errorMessage = nil
        paginationError = nil
        defer { if revision == request { isLoading = false } }

        if let cached = await repository.cached(category) {
            guard revision == request, !Task.isCancelled else { return }
            feed = cached
        } else {
            guard revision == request, !Task.isCancelled else { return }
            feed = FeedPage()
        }

        do {
            let result = try await repository.feed(category, forceRefresh: forceRefresh) { @MainActor row, count in
                guard revision == request, selection.category == category, !Task.isCancelled else { return }
                if incomingRows.isEmpty {
                    incomingRows = Array(repeating: nil, count: count)
                }
                incomingRows[row.rank - 1] = row
            }
            guard revision == request, selection.category == category, !Task.isCancelled else {
                return
            }
            incomingRows = []
            feed = result
        } catch {
            guard revision == request, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadMore() async {
        guard loadsAutomatically, !isLoading, !isLoadingMore, feed.hasMore,
              let category = selection.category, !Task.isCancelled
        else { return }

        let request = revision
        let offset = feed.nextOffset
        if incomingRows.isEmpty {
            incomingRows = Array(repeating: nil, count: min(FeedRepository.pageSize, feed.ids.count - offset))
        }
        isLoadingMore = true
        paginationError = nil
        defer { if revision == request { isLoadingMore = false } }

        do {
            let result = try await repository.nextPage(after: feed, category: category) { @MainActor row, _ in
                guard revision == request, selection.category == category, !Task.isCancelled else { return }
                incomingRows[row.rank - offset - 1] = row
            }
            guard revision == request, selection.category == category, !Task.isCancelled else {
                return
            }
            incomingRows = []
            feed = result
        } catch {
            guard revision == request, !Task.isCancelled else { return }
            paginationError = error.localizedDescription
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
