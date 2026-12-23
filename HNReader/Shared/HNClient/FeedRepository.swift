import Foundation

/// Shared feed data/cache, independent of any screen's selection or presentation state.
actor FeedRepository {
    static let shared = FeedRepository()
    static let pageSize = 30

    private let service: NewsService
    private let lifetime: TimeInterval
    private let now: @Sendable () -> Date
    private var feeds: [HackerNews.API.Stories: FeedPage] = [:]
    private var generations: [HackerNews.API.Stories: UUID] = [:]

    init(
        service: NewsService = .shared, lifetime: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.service = service
        self.lifetime = lifetime
        self.now = now
    }

    func cached(_ category: HackerNews.API.Stories) -> FeedPage? { feeds[category] }

    /// Only an uncached first page reports individual stories. Refreshes keep
    /// the previous page visible, and the cache always contains complete pages.
    func feed(
        _ category: HackerNews.API.Stories,
        forceRefresh: Bool = false,
        onStory: (@Sendable (StoryRow, Int) async -> Void)? = nil
    ) async throws -> FeedPage {
        try Task.checkCancellation()
        if !forceRefresh, let cached = feeds[category],
            now().timeIntervalSince(cached.fetchedAt) < lifetime
        {
            return cached
        }

        let generation = UUID()
        generations[category] = generation
        let response = try await service.storyIDs(for: category, forceRefresh: forceRefresh)
        var seen: Set<Int> = []
        let ids = response.filter { seen.insert($0).inserted }
        let batch = Array(ids.prefix(Self.pageSize))
        let progress = feeds[category] == nil ? onStory : nil
        let items = try await service.items(ids: batch, forceRefresh: forceRefresh) { index, item in
            guard let progress, item.id == batch[index], item.deleted != true, item.dead != true else { return }
            await progress(StoryRow(rank: index + 1, item: item), batch.count)
        }
        try Task.checkCancellation()
        let page = FeedPage(
            ids: ids, items: items, nextOffset: batch.count,
            fetchedAt: now(), generation: generation)
        if generations[category] == generation { feeds[category] = page }
        return page
    }

    func nextPage(after page: FeedPage, category: HackerNews.API.Stories) async throws -> FeedPage {
        try Task.checkCancellation()
        guard page.hasMore else { return page }
        let batch = Array(page.ids.dropFirst(page.nextOffset).prefix(Self.pageSize))
        let items = try await service.items(ids: batch)
        try Task.checkCancellation()
        let result = FeedPage(
            ids: page.ids, items: page.items + items,
            nextOffset: page.nextOffset + batch.count,
            fetchedAt: page.fetchedAt, generation: page.generation)
        if feeds[category]?.generation == page.generation,
            (feeds[category]?.nextOffset ?? 0) <= result.nextOffset
        {
            feeds[category] = result
        }
        return result
    }
}
