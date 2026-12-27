import SwiftUI

#if DEBUG
    #if os(iOS)
        #Preview("Loading discussion") {
            NavigationStack {
                StoryDetail(item: PreviewData.stories[0], loadsAutomatically: false, isLoading: true)
            }
            .environment(PreviewData.appState())
        }
    #endif

    #Preview("Discussion") {
        if let item = PreviewData.stories.first {
            NavigationStack {
                StoryDetail(
                    item: item, initialComments: PreviewData.rootComments,
                    previewThreads: PreviewData.threads, loadsAutomatically: false
                )
            }
            .environment(PreviewData.appState())
        }
    }
#endif

struct StoryDetail: View {
    @State private var item: Item
    @State private var comments: [Item]
    @State private var isLoading: Bool
    @State private var errorMessage: String?
    @State private var loadedCount: Int
    @State private var hasLoadedMetadata: Bool
    @State private var loadRequest = 0
    @State private var completedRequest = -1
    @State private var activeRequest = UUID()
    private let service = NewsService.shared

    private var hasMoreComments: Bool { loadedCount < (item.kids?.count ?? 0) }

    @Environment(AppState.self) private var appState

    #if os(iOS)
        @State private var incomingComments: [Item?] = []
        @State private var profile: String?
        @State private var imageExport: CommentImageSnapshot?
        @State private var offlineItem: Item?
    #else
        @State private var advanceAfterLoading = false
        @State private var commentFrames: [Int: CGRect] = [:]
        @State private var commentViewportHeight: CGFloat = 0
        @State private var pendingCommentID: Int?
    #endif
    @State private var threads: CommentThreadStore

    private let previewThreads: [Int: [Item]]?
    private let loadsAutomatically: Bool

    init(
        item: Item,
        initialComments: [Item]? = nil,
        threads: CommentThreadStore? = nil,
        previewThreads: [Int: [Item]]? = nil,
        loadsAutomatically: Bool = true,
        isLoading: Bool = false,
        errorMessage: String? = nil
    ) {
        self.previewThreads = previewThreads
        _threads = State(initialValue: threads ?? CommentThreadStore())
        self.loadsAutomatically = loadsAutomatically
        _item = State(initialValue: item)
        _comments = State(initialValue: (initialComments ?? []).filter(\.isVisibleComment))
        _isLoading = State(
            initialValue: isLoading || (loadsAutomatically && initialComments == nil)
        )
        _errorMessage = State(initialValue: errorMessage)
        _loadedCount = State(initialValue: initialComments == nil ? 0 : item.kids?.count ?? 0)
        _hasLoadedMetadata = State(initialValue: initialComments != nil)
    }

    /// A later page may still contain visible comments.
    private var emptyDiscussionMessage: LocalizedStringKey? {
        guard comments.isEmpty, !isLoading, errorMessage == nil,
              hasLoadedMetadata || !loadsAutomatically, !hasMoreComments
        else { return nil }

        return (item.descendants ?? 0) > 0 ? "No visible comments." : "No comments yet."
    }

    private var canLoadMoreComments: Bool {
        hasMoreComments && errorMessage == nil && !isLoading
    }

    private var saveLabel: some View {
        appState.isSaved(item)
            ? Label("Remove from Saved", systemImage: "bookmark.fill")
            : Label("Save Story", systemImage: "bookmark")
    }

    private var discussionHeader: some View {
        VStack(alignment: .leading, spacing: 24) {
            #if os(iOS)
                StoryHeader(item: item, showProfile: { profile = $0 })
            #else
                StoryHeader(item: item)
            #endif

            if let text = item.text, !text.isEmpty {
                #if os(macOS)
                    HTMLText(text: text)
                #else
                    HTMLText(text: text, fontSize: 17, lineSpacing: 6)
                #endif
            }

            DiscussionHeader(item: item, threadsCollapsed: $threads.collapsed)

            if let emptyDiscussionMessage {
                Text(emptyDiscussionMessage)
                    .foregroundStyle(.secondary)
                    .padding(.vertical)
            }
        }
    }

    private var discussionFooter: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let errorMessage = errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Retry Comments") {
                    loadRequest += 1
                }
                .clickableCursor()
            }

            #if os(macOS)
                if isLoading {
                    ProgressView("Loading conversation…")
                        .frame(maxWidth: .infinity)
                }
                if canLoadMoreComments {
                    Button("Load More Comments") {
                        loadRequest += 1
                    }
                    .clickableCursor()
                }
            #endif
        }
        .padding(.top, 24)
    }

    var body: some View {
        discussion
            .background(PlatformColors.textBackground)
            .toolbar {
                #if os(iOS)
                    if let articles = appState.offlineArticles,
                       let saved = appState.savedItems.first(where: { $0.id == item.id }),
                       let status = articles.status(for: saved)
                    {
                        OfflineArticleToolbarButton(
                            status: status,
                            download: { articles.download(saved) },
                            read: { offlineItem = saved },
                            deleteDownload: { articles.remove(id: saved.id) }
                        )
                    }

                    if let articleURL = item.articleURL {
                        Link(destination: articleURL) {
                            Label("Open Article", systemImage: "safari")
                        }
                        .accessibilityLabel("Open article in browser")
                    }
                #endif

                Button {
                    appState.toggleSaved(item)
                } label: {
                    saveLabel
                }
                .clickableCursor()
                .keyboardShortcut("d", modifiers: .command)

                ShareLink(item: item.articleURL ?? item.discussionURL)
                    .clickableCursor()
            }
            .task(id: loadRequest) {
                if loadsAutomatically && completedRequest != loadRequest {
                    await loadComments()
                }
            }
    }

    #if os(iOS)
        private var loadMoreComments: (() -> Void)? {
            // A request is pending as soon as its ID changes, even before the task starts.
            guard loadsAutomatically, canLoadMoreComments, completedRequest == loadRequest else {
                return nil
            }
            return { loadRequest += 1 }
        }

        private var discussionRows: [DiscussionRow?] {
            var rows: [DiscussionRow?] = threads.visibleRows(comments, previewThreads: previewThreads)
            if isLoading && incomingComments.isEmpty {
                // Saved stories can lack child IDs until the metadata request returns.
                let remaining = (item.kids?.count ?? item.descendants ?? 3) - loadedCount
                let count = min(NewsService.commentPageSize, max(1, remaining))
                return rows + Array(repeating: nil, count: count)
            }
            // A comment may already have expanded replies while another slot is pending.
            for comment in incomingComments {
                if let comment {
                    rows += threads.visibleRows([comment])
                } else if isLoading {
                    rows.append(nil)
                }
            }
            return rows
        }
    #endif

    @ViewBuilder
    private var discussion: some View {
        #if os(iOS)
            let rows = discussionRows
            let savedIDs = Set(appState.savedItems.map(\.id))

            // Read each row's observable state here so SwiftUI sends UIKit a
            // fresh snapshot when the user expands, collapses or saves a comment.
            DiscussionList(
                rows: rows.map { row in
                    row.map { DiscussionList.Entry($0, saved: savedIDs.contains($0.item.id)) }
                },
                threads: threads,
                story: item,
                appState: appState,
                header: AnyView(discussionHeader.padding(.horizontal, 8).padding(.bottom, 24)),
                footer: AnyView(discussionFooter.padding(.horizontal, 8)),
                loadMore: loadMoreComments,
                showProfile: { profile = $0 },
                exportImage: { imageExport = $0 }
            )
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationDestination(item: $profile) { UserDetailView(username: $0) }
            .sheet(item: $imageExport) { CommentImageExportView(snapshot: $0) }
            .sheet(item: $offlineItem) { saved in
                if let articles = appState.offlineArticles {
                    OfflineArticleView(item: saved, articles: articles)
                }
            }
            .task(id: loadsAutomatically ? [] : rows.compactMap { $0?.id }) {
                // Preview and test fixtures bypass the normal page preparation.
                if !loadsAutomatically { await threads.prepare(rows.compactMap { $0?.item }) }
            }
        #else
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        discussionHeader
                            .padding(.bottom, 24)

                        ForEach(comments) { comment in
                            CommentView(
                                item: comment,
                                storyAuthor: item.by,
                                storyTitle: item.title,
                                threads: threads,
                                previewThreads: previewThreads
                            )
                            .id(comment.id)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: CommentPositions.self,
                                        value: [
                                            comment.id: geometry.frame(in: .named("discussionScroll")),
                                        ]
                                    )
                                }
                            }
                        }

                        discussionFooter
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(32)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
                .coordinateSpace(name: "discussionScroll")
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.containerSize.height
                } action: { _, height in
                    commentViewportHeight = height
                }
                .onPreferenceChange(CommentPositions.self) { frames in
                    commentFrames = frames
                }
                .onChange(of: pendingCommentID) { _, id in
                    guard let id else {
                        return
                    }

                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .top)
                    }

                    pendingCommentID = nil
                }
                .overlay(alignment: .bottomTrailing) {
                    if !comments.isEmpty {
                        CommentJumpControls(
                            canGoUp: canJumpToPreviousComment,
                            canGoDown: canJumpToNextComment,
                            isLoading: isLoading,
                            previous: {
                                pendingCommentID = navigation.target(for: .previous)
                            },
                            next: {
                                jumpToNextComment()
                            }
                        )
                        .padding(.trailing, 24)
                        .padding(.bottom, 20)
                    }
                }
            }
        #endif
    }

    @MainActor
    private func loadComments() async {
        let attempt = loadRequest
        let request = UUID()

        activeRequest = request
        isLoading = true
        errorMessage = nil

        defer {
            if activeRequest == request { isLoading = false }
        }

        #if os(iOS)
            incomingComments = []
            let onComment: NewsService.CommentProgress = { @MainActor index, comment, count in
                await threads.prepare([comment])
                guard activeRequest == request, loadRequest == attempt, !Task.isCancelled else { return }
                if incomingComments.isEmpty { incomingComments = Array(repeating: nil, count: count) }
                incomingComments[index] = comment
            }
        #else
            let onComment: NewsService.CommentProgress? = nil
        #endif

        do {
            let result = try await service.discussionPage(
                item: item,
                offset: loadedCount,
                fetchMetadata: !hasLoadedMetadata,
                onComment: onComment
            )
            #if os(macOS)
                await threads.prepare(result.page.comments)
            #endif

            guard activeRequest == request, loadRequest == attempt, !Task.isCancelled else {
                return
            }

            item = result.item
            #if os(iOS)
                incomingComments = []
            #endif
            comments += result.page.comments
            loadedCount = result.page.nextOffset
            hasLoadedMetadata = true
            completedRequest = attempt

            #if os(macOS)
                if advanceAfterLoading { pendingCommentID = result.page.comments.first?.id }
                advanceAfterLoading = false
            #endif
        } catch {
            guard activeRequest == request, !Task.isCancelled else { return }

            errorMessage = error.localizedDescription

            #if os(macOS)
                advanceAfterLoading = false
            #endif
        }
    }

    #if os(macOS)
        private var canJumpToPreviousComment: Bool { navigation.target(for: .previous) != nil }
        private var canJumpToNextComment: Bool { navigation.target(for: .next) != nil || hasMoreComments }

        private var navigation: CommentNavigation {
            CommentNavigation(
                ids: comments.map(\.id),
                frames: commentFrames,
                viewportHeight: commentViewportHeight
            )
        }

        @MainActor
        private func jumpToNextComment() {
            if let id = navigation.target(for: .next) {
                pendingCommentID = id
            } else if loadsAutomatically, hasMoreComments, !isLoading {
                advanceAfterLoading = true
                loadRequest += 1
            }
        }
    #endif
}

private struct StoryHeader: View {
    let item: Item
    #if os(iOS)
        let showProfile: (String) -> Void
    #endif
    @Environment(AppState.self) private var appState

    #if os(macOS)
        private var articleTitle: LocalizedStringKey {
            item.articleURL == nil ? "Open on Hacker News" : "Open Article"
        }

        private var saveLabel: some View {
            appState.isSaved(item)
                ? Label("Saved", systemImage: "bookmark.fill")
                : Label("Save for Later", systemImage: "bookmark")
        }
    #endif

    @ViewBuilder
    private var submitter: some View {
        if let author = item.by {
            Group {
                #if os(macOS)
                    NavigationLink {
                        UserDetailView(username: author)
                    } label: {
                        AuthorName(item: item)
                    }
                    .clickableCursor()
                #else
                    Button {
                        showProfile(author)
                    } label: {
                        AuthorName(item: item)
                    }
                #endif
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(author)’s profile")
        } else {
            Text("Unknown author")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StoryHeading(item: item, style: .detail) {
                submitter
            }

            #if os(macOS)
                HStack(spacing: 12) {
                    Link(destination: item.articleURL ?? item.discussionURL) {
                        Label(articleTitle, systemImage: "arrow.up.right")
                    }
                    .clickableCursor()
                    .buttonStyle(.borderedProminent)

                    Button {
                        appState.toggleSaved(item)
                    } label: {
                        saveLabel
                    }
                    .clickableCursor()
                    .buttonStyle(.bordered)
                }
            #endif
        }
    }
}

private struct DiscussionHeader: View {
    let item: Item
    @Binding var threadsCollapsed: Bool

    private var toggleTitle: LocalizedStringKey {
        threadsCollapsed ? "Expand threads" : "Collapse threads"
    }

    private var toggleIcon: String { threadsCollapsed ? "chevron.down" : "chevron.up" }

    var body: some View {
        #if os(macOS)
            HStack {
                Label("Discussion", systemImage: "bubble.left.and.bubble.right")
                    .font(.headline)

                Spacer()

                Button {
                    threadsCollapsed.toggle()
                } label: {
                    Label(toggleTitle, systemImage: toggleIcon)
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

                Link("View on HN", destination: item.discussionURL)
                    .clickableCursor()
                    .font(.system(size: 10))
            }
        #else
            HStack(spacing: 10) {
                Label("Discussion", systemImage: "bubble.left.and.bubble.right")

                Spacer()

                Button {
                    threadsCollapsed.toggle()
                } label: {
                    Image(systemName: toggleIcon)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(toggleTitle)

                Link(destination: item.discussionURL) {
                    Label("View on HN", systemImage: "arrow.up.right")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View discussion on Hacker News")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        #endif
    }
}
