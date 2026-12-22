import SwiftUI

#if DEBUG
    #Preview("Discussion") {
        if let item = PreviewData.stories.first {
            NavigationStack {
                StoryDetail(
                    item: item, initialComments: PreviewData.rootComments,
                    previewThreads: PreviewData.threads, loadsAutomatically: false)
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
        @State private var profile: String?
        @State private var imageExport: CommentImageSnapshot?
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
            initialValue: isLoading || (loadsAutomatically && initialComments == nil))
        _errorMessage = State(initialValue: errorMessage)
        _loadedCount = State(initialValue: initialComments == nil ? 0 : item.kids?.count ?? 0)
        _hasLoadedMetadata = State(initialValue: initialComments != nil)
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

            if comments.isEmpty && !isLoading && errorMessage == nil
                && (hasLoadedMetadata || !loadsAutomatically) && !hasMoreComments
            {
                Text(
                    (item.descendants ?? 0) > 0
                        ? "No visible comments." : "No comments yet."
                )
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

            if isLoading {
                ProgressView("Loading conversation…")
                    .frame(maxWidth: .infinity)
            } else if hasMoreComments && errorMessage == nil {
                Button("Load More Comments") {
                    loadRequest += 1
                }
                .clickableCursor()
            }
        }
        .padding(.top, 24)
    }

    var body: some View {
        discussion
            .background(PlatformColors.textBackground)
            .toolbar {
                #if os(iOS)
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
                    Label(
                        appState.isSaved(item) ? "Remove from Saved" : "Save Story",
                        systemImage: appState.isSaved(item) ? "bookmark.fill" : "bookmark"
                    )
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

    @ViewBuilder
    private var discussion: some View {
        #if os(iOS)
            let rows = threads.visibleRows(comments, previewThreads: previewThreads)
            let savedIDs = Set(appState.savedItems.map(\.id))

            // Read each row's observable state here so SwiftUI sends UIKit a
            // fresh snapshot when the user expands, collapses or saves a comment.
            DiscussionList(
                rows: rows.map { DiscussionList.Entry($0, saved: savedIDs.contains($0.item.id)) },
                threads: threads,
                story: item,
                appState: appState,
                header: AnyView(discussionHeader.padding(.horizontal, 8).padding(.bottom, 24)),
                footer: AnyView(discussionFooter.padding(.horizontal, 8)),
                showProfile: { profile = $0 },
                exportImage: { imageExport = $0 }
            )
            .navigationDestination(item: $profile) { UserDetailView(username: $0) }
            .sheet(item: $imageExport) { CommentImageExportView(snapshot: $0) }
            .task(id: loadsAutomatically ? [] : rows.map(\.id)) {
                // Preview and test fixtures bypass the normal page preparation.
                if !loadsAutomatically { await threads.prepare(rows.map(\.item)) }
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
                                            comment.id: geometry.frame(in: .named("discussionScroll"))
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
                            canGoUp: navigation.target(for: .previous) != nil,
                            canGoDown: navigation.target(for: .next) != nil || hasMoreComments,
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

        do {
            let result = try await service.discussionPage(
                item: item,
                offset: loadedCount,
                fetchMetadata: !hasLoadedMetadata
            )
            await threads.prepare(result.page.comments)

            guard activeRequest == request, loadRequest == attempt, !Task.isCancelled else {
                return
            }

            item = result.item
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
            } else if loadsAutomatically && hasMoreComments && !isLoading {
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
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 30
    @ScaledMetric(relativeTo: .caption) private var metadataSize: CGFloat = 12
    @Environment(AppState.self) private var appState

    private struct MetadataLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 3) {
                configuration.icon.fontWeight(.bold)
                configuration.title
            }
        }
    }

    private var score: some View {
        Label("\(item.score ?? 0)", systemImage: "arrow.up")
            .fontWeight(.semibold)
            .accessibilityLabel("\(item.score ?? 0) points")
    }

    @ViewBuilder
    private var submitter: some View {
        #if os(macOS)
            if let author = item.by {
                NavigationLink {
                    UserDetailView(username: author)
                } label: {
                    Text(author)
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .accessibilityLabel("View \(author)’s profile")
            } else {
                Text("Unknown author")
            }
        #else
            if let author = item.by {
                Button {
                    showProfile(author)
                } label: {
                    Label(author, systemImage: "person")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View \(author)’s profile")
            } else {
                Label("Unknown author", systemImage: "person")
            }
        #endif
    }

    @ViewBuilder
    private var metadata: some View {
        let showsUsername = appState.showsStoryUsername
        let showsPoints = appState.showsStoryPoints
        let time = item.timeStringRepresentation

        if showsUsername || showsPoints || time != nil {
            #if os(macOS)
                HStack(spacing: 8) {
                    if showsUsername { submitter }
                    if let time {
                        if showsUsername { Text("·") }
                        Text("\(time) ago")
                    }
                    if showsPoints {
                        if showsUsername || time != nil { Text("·") }
                        score
                    }
                }
            #else
                HStack(spacing: 14) {
                    if showsPoints { score }
                    if let time {
                        Label("\(time) ago", systemImage: "clock")
                    }
                    if showsUsername { submitter }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            #endif
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.urlHost?.uppercased() ?? "HACKER NEWS")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundStyle(Color.accentColor)

            Text(item.title ?? "Untitled story")
                .font(.storyTitle(size: titleSize))
                .textSelection(.enabled)

            metadata
                .labelStyle(MetadataLabelStyle())
                .font(.system(size: metadataSize, design: .monospaced))
                .foregroundStyle(.secondary)

            #if os(macOS)
                HStack(spacing: 12) {
                    Link(destination: item.articleURL ?? item.discussionURL) {
                        Label(
                            "Open \(item.articleURL == nil ? "on Hacker News" : "Article")",
                            systemImage: "arrow.up.right"
                        )
                    }
                    .clickableCursor()
                    .buttonStyle(.borderedProminent)

                    Button {
                        appState.toggleSaved(item)
                    } label: {
                        Label(
                            appState.isSaved(item) ? "Saved" : "Save for Later",
                            systemImage: appState.isSaved(item) ? "bookmark.fill" : "bookmark"
                        )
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
    var body: some View {
        #if os(macOS)
            HStack {
                Label("Discussion", systemImage: "bubble.left.and.bubble.right")
                    .font(.headline)

                Text("\(item.descendants ?? 0)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    threadsCollapsed.toggle()
                } label: {
                    Label(
                        threadsCollapsed ? "Expand threads" : "Collapse threads",
                        systemImage: threadsCollapsed ? "chevron.down" : "chevron.up"
                    )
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
                Label(
                    "\(item.descendants ?? 0) comments",
                    systemImage: "bubble.left.and.bubble.right"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    threadsCollapsed.toggle()
                } label: {
                    Image(systemName: threadsCollapsed ? "chevron.down" : "chevron.up")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(threadsCollapsed ? "Expand threads" : "Collapse threads")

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
