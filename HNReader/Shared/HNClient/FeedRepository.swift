import Foundation

/// Shared feed data/cache, independent of any screen's selection or presentation state.
actor FeedRepository {
    static let shared = FeedRepository()
    static let pageSize = 30
    typealias StoryProgress = @Sendable (StoryRow, Int) async -> Void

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

    private func loadBatch(
        _ batch: [Int], offset: Int, forceRefresh: Bool = false, onStory: StoryProgress?
    ) async throws -> [Item] {
        try await service.items(ids: batch, forceRefresh: forceRefresh) { index, item in
            guard let onStory, item.id == batch[index], item.deleted != true, item.dead != true else { return }
            await onStory(StoryRow(rank: offset + index + 1, item: item), batch.count)
        }
    }

    /// Refreshes keep the previous page visible. Only complete pages enter the cache.
    func feed(
        _ category: HackerNews.API.Stories,
        forceRefresh: Bool = false,
        onStory: StoryProgress? = nil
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
        let items = try await loadBatch(
            batch, offset: 0, forceRefresh: forceRefresh, onStory: feeds[category] == nil ? onStory : nil
        )
        try Task.checkCancellation()
        let page = FeedPage(
            ids: ids, items: items, nextOffset: batch.count,
            fetchedAt: now(), generation: generation
        )
        if generations[category] == generation { feeds[category] = page }
        return page
    }

    func nextPage(
        after page: FeedPage, category: HackerNews.API.Stories, onStory: StoryProgress? = nil
    ) async throws -> FeedPage {
        try Task.checkCancellation()
        guard page.hasMore else { return page }
        let batch = Array(page.ids.dropFirst(page.nextOffset).prefix(Self.pageSize))
        let items = try await loadBatch(batch, offset: page.nextOffset, onStory: onStory)
        try Task.checkCancellation()
        let result = FeedPage(
            ids: page.ids, items: page.items + items,
            nextOffset: page.nextOffset + batch.count,
            fetchedAt: page.fetchedAt, generation: page.generation
        )
        if feeds[category]?.generation == page.generation,
           (feeds[category]?.nextOffset ?? 0) <= result.nextOffset
        {
            feeds[category] = result
        }
        return result
    }
}
