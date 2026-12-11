import SwiftUI
import UIKit

struct IOSStoryList: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var selection: AppState.SidebarSelection
    @Binding private var storyLink: AppState.StoryLink?
    private let showsSavedStories: Bool
    private let loadsAutomatically: Bool
    private let previewComments: [Item]?
    private let previewThreads: [Int: [Item]]?

    @State private var feed: FeedPage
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

    @MainActor
    init(
        selection: Binding<AppState.SidebarSelection>,
        showsSavedStories: Bool
    ) {
        _selection = selection
        _storyLink = .constant(nil)

        self.showsSavedStories = showsSavedStories
        loadsAutomatically = true
        previewComments = nil
        previewThreads = nil
        _feed = State(initialValue: FeedPage())
        repository = .shared
    }

    @MainActor
    init(
        selection: Binding<AppState.SidebarSelection>,
        showsSavedStories: Bool,
        initialRows: [StoryRow] = [],
        initialSelectedItem: Item? = nil,
        repository: FeedRepository = .shared,
        loadsAutomatically: Bool,
        previewComments: [Item]?,
        previewThreads: [Int: [Item]]?,
        storyLink: Binding<AppState.StoryLink?> = .constant(nil)
    ) {
        _selection = selection
        _storyLink = storyLink

        self.showsSavedStories = showsSavedStories
        self.loadsAutomatically = loadsAutomatically
        self.previewComments = previewComments
        self.previewThreads = previewThreads
        _feed = State(initialValue: .preview(initialRows))
        _selectedItem = State(initialValue: initialSelectedItem)
        self.repository = repository
    }

    private var rows: [StoryListRow] {
        if showsSavedStories {
            return StoryRow.savedRows(for: appState.savedItems).map(StoryListRow.init)
        }

        return feed.rows.map(StoryListRow.init)
    }

    private var visibleRows: [StoryListRow] {
        rows.filter {
            !unreadOnly || !appState.readIDs.contains($0.id) || $0.id == selectedItem?.id
        }
    }

    var body: some View {
        NavigationStack {
            feedContent
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") {
                            showsSettings = true
                        }
                        .labelStyle(.iconOnly)
                        .tint(.primary)
                    }
                }
                .navigationDestination(item: $selectedItem) { item in
                    detail(for: item)
                        .id(item.id)
                }
        }
        .sheet(isPresented: $showsSettings) {
            IOSSettingsView()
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
            guard loadsAutomatically, !showsSavedStories else { return }
            unreadOnly = false

            if selection.category != nil {
                await loadFeed()
            }
        }
        .task(id: storyLink) { [storyLink] in
            guard let storyLink else { return }
            await openStory(from: storyLink)
        }
    }

    @ViewBuilder
    private var feedContent: some View {
        if showsSavedStories {
            storyList
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Text("Saved")
                            .font(.headline)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
        } else {
            storyList
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        storyPicker
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
        }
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

    private var storyList: some View {
        IOSStoryTable(
            presentation: StoryListPresentation(
                rows: visibleRows,
                appState: appState,
                isLoading: isLoading,
                errorMessage: errorMessage,
                paginationError: paginationError,
                hasMore: !showsSavedStories && feed.hasMore,
                isLoadingMore: isLoadingMore,
                emptyTitle: emptyTitle,
                emptyMessage: emptyMessage,
                emptySymbol: showsSavedStories ? "bookmark" : "newspaper",
                allowsRefresh: !showsSavedStories && loadsAutomatically,
                paginationKey: StoryPaginationKey(revision: revision, nextOffset: feed.nextOffset)
            ),
            actions: StoryListActions(
                onSelect: selectItem,
                onRefresh: startRefresh,
                onLoadMore: startPagination
            )
        )
        .frame(maxWidth: horizontalSizeClass == .regular ? 900 : .infinity)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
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

    private func detail(for item: Item) -> some View {
        Group {
            if item.type == .comment {
                SavedCommentDetail(item: item, previewThreads: previewThreads)
            } else {
                StoryDetail(
                    item: item,
                    initialComments: previewComments,
                    previewThreads: previewThreads,
                    loadsAutomatically: loadsAutomatically
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            appState.markRead(item)
        }
    }

    private var emptyTitle: String {
        if unreadOnly { return showsSavedStories ? "No unread saved items" : "No unread stories" }
        if showsSavedStories { return "No saved items" }
        return "No stories yet"
    }

    private var emptyMessage: String {
        if unreadOnly {
            return showsSavedStories
                ? "Turn off Unread only to see saved items you’ve read."
                : "Turn off Unread only to see stories you’ve read."
        }
        if showsSavedStories { return "Save a story or comment to keep it here for later." }
        return "Pull down to refresh the feed."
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

        refreshTask = Task { await refresh() }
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
            let result = try await repository.feed(category, forceRefresh: forceRefresh)
            guard revision == request, selection.category == category, !Task.isCancelled else {
                return
            }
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
        isLoadingMore = true
        paginationError = nil
        defer { if revision == request { isLoadingMore = false } }

        do {
            let result = try await repository.nextPage(after: feed, category: category)
            guard revision == request, selection.category == category, !Task.isCancelled else {
                return
            }
            feed = result
        } catch {
            guard revision == request, !Task.isCancelled else { return }
            paginationError = error.localizedDescription
        }
    }

    private func refresh() async {
        guard loadsAutomatically, !showsSavedStories, selection.category != nil else { return }
        await loadFeed(forceRefresh: true)
    }
}

#if DEBUG
    struct IOSStoryListCanvas: View {
        var selectedItem: Item?
        @State private var appState = PreviewData.appState()
        @State private var selectedFeed: AppState.SidebarSelection = .top

        init(selectedItem: Item? = nil) {
            self.selectedItem = selectedItem
        }

        var body: some View {
            IOSStoryList(
                selection: $selectedFeed,
                showsSavedStories: false,
                initialRows: PreviewData.rows,
                initialSelectedItem: selectedItem,
                loadsAutomatically: false,
                previewComments: PreviewData.rootComments,
                previewThreads: PreviewData.threads
            )
            .environment(appState)
        }
    }
#endif
