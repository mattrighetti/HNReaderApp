import SwiftUI

struct UpvotesView: View {
    private struct Upvotes {
        var items: [Item]
        var nextPage: Int?
        var errorMessage: String?

        init(items: [Item] = [], loadsAutomatically: Bool = true) {
            self.items = items
            if loadsAutomatically { nextPage = items.isEmpty ? 1 : 2 }
        }
    }

    let username: String

    @Environment(AppState.self) private var appState
    @State private var selection = HNUpvoteKind.submissions
    @State private var content: [HNUpvoteKind: Upvotes]
    @State private var isLoading = false
    @State private var loadTask: Task<Void, Never>?
    #if os(iOS)
        @State private var selectedStory: Item?
    #endif

    private let authenticationClient: HNAuthenticationClient
    private let service: NewsService
    private let loadsAutomatically: Bool

    init(
        username: String,
        authenticationClient: HNAuthenticationClient = .shared,
        service: NewsService = .shared,
        initialSubmissions: [Item] = [],
        initialComments: [Item] = [],
        loadsAutomatically: Bool = true
    ) {
        self.username = username
        self.authenticationClient = authenticationClient
        self.service = service
        self.loadsAutomatically = loadsAutomatically
        _content = State(initialValue: [
            .submissions: Upvotes(items: initialSubmissions, loadsAutomatically: loadsAutomatically),
            .comments: Upvotes(items: initialComments, loadsAutomatically: loadsAutomatically),
        ])
    }

    private var selectedContent: Upvotes {
        content[selection, default: Upvotes()]
    }

    var body: some View {
        Group {
            #if os(iOS)
                VStack(spacing: 16) {
                    picker.padding(.top, 20)

                    if selection == .submissions, !selectedContent.items.isEmpty {
                        StoryList(
                            rows: StoryRow.ranked(selectedContent.items),
                            status: isLoading ? .loading : nil,
                            pagination: storyPagination,
                            onRefresh: loadsAutomatically ? { startLoad(reset: true) } : nil,
                            onSelect: { selectedStory = $0 }
                        )
                        .ignoresSafeArea(.container, edges: .bottom)
                    } else {
                        scrollContent
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(item: $selectedStory) { story in
                    StoryListDestination(item: story, loadsAutomatically: loadsAutomatically)
                }
            #else
                scrollContent
            #endif
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background(appState.readerBackground)
        .navigationTitle("Upvotes")
        .task(id: selection) {
            guard loadsAutomatically, selectedContent.items.isEmpty else { return }
            await load()
        }
        .onDisappear { loadTask?.cancel() }
    }

    private var picker: some View {
        Picker("Upvote type", selection: $selection) {
            ForEach(HNUpvoteKind.allCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .disabled(isLoading)
        .padding(.horizontal, 20)
    }

    #if os(iOS)
        private var storyPagination: StoryList.Pagination? {
            guard selectedContent.nextPage != nil else { return nil }
            return .init(
                trigger: .manual,
                phase: selectedContent.errorMessage.map(StoryList.Pagination.Phase.failed)
                    ?? (isLoading ? .loading : .idle),
                loadMore: { startLoad() }
            )
        }
    #endif

    private var scrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                #if os(macOS)
                    picker.padding(.top, 20)
                #endif

                if selectedContent.items.isEmpty {
                    if isLoading {
                        ProgressView("Loading upvotes…")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    } else if selectedContent.errorMessage == nil {
                        ContentUnavailableView(
                            selection == .submissions ? "No Upvoted Stories" : "No Upvoted Comments",
                            systemImage: "arrow.up.circle",
                            description: Text("Your upvotes from Hacker News will appear here.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 320)
                    }
                } else if selection == .comments {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(selectedContent.items) { comment in
                            CommentView(item: comment, showsContextAction: true)
                            Divider()
                        }
                    }
                    .padding(.horizontal, 20)
                }

                #if os(macOS)
                    if selection == .submissions {
                        LazyVStack(spacing: 0) {
                            ForEach(StoryRow.ranked(selectedContent.items)) { row in
                                NavigationLink {
                                    StoryDetail(item: row.item, loadsAutomatically: loadsAutomatically)
                                } label: {
                                    StoryRowView(row: row)
                                }
                                .buttonStyle(.plain)
                                if row.id != selectedContent.items.last?.id {
                                    Divider().padding(.horizontal, 24).opacity(0.45)
                                }
                            }
                        }
                    }
                #endif

                footer
            }
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            if loadsAutomatically { await load(reset: true) }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let errorMessage = selectedContent.errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Try Again") {
                    startLoad()
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
            }
            .padding(.vertical, 12)
        } else if isLoading && !selectedContent.items.isEmpty {
            ProgressView("Loading more…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else if !isLoading && selectedContent.nextPage != nil {
            Button("Load More") {
                startLoad()
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    private func startLoad(reset: Bool = false) {
        guard !isLoading else { return }
        loadTask?.cancel()
        loadTask = Task { await load(reset: reset) }
    }

    @MainActor
    private func load(reset: Bool = false) async {
        guard !isLoading, !Task.isCancelled else { return }
        let kind = selection
        var current = selectedContent
        guard let pageNumber = reset ? 1 : current.nextPage else { return }

        isLoading = true
        current.errorMessage = nil
        content[kind] = current
        defer { isLoading = false }

        do {
            let page = try await authenticationClient.upvotedItems(
                username: username,
                kind: kind,
                page: pageNumber
            )
            let items = try await service.items(ids: page.ids, forceRefresh: reset)
            try Task.checkCancellation()
            guard selection == kind else { return }

            if pageNumber == 1 { current.items = [] }
            var knownIDs = Set(current.items.map(\.id))
            current.items += displayableItems(items, for: kind).filter { knownIDs.insert($0.id).inserted }
            current.nextPage = page.hasMore ? pageNumber + 1 : nil
            content[kind] = current
        } catch {
            guard selection == kind, !Task.isCancelled else { return }
            current.nextPage = pageNumber
            current.errorMessage = error.localizedDescription
            content[kind] = current
        }
    }

    private func displayableItems(_ items: [Item], for kind: HNUpvoteKind) -> [Item] {
        items.filter { item in
            guard item.deleted != true, item.dead != true else { return false }

            switch kind {
            case .submissions:
                return item.type != .comment
                    && !(item.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            case .comments:
                return item.type == .comment
                    && !(item.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
        }
    }
}

#if DEBUG
    #Preview("Upvotes · Mock") {
        NavigationStack {
            UpvotesView(
                username: "mattrighetti",
                initialSubmissions: PreviewData.stories,
                initialComments: PreviewData.comments,
                loadsAutomatically: false
            )
        }
        .environment(PreviewData.appState())
    }
#endif
