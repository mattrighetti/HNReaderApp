import Foundation

struct NewsService: Sendable {
    static let shared = NewsService()

    private let session: URLSession
    private let cache: ItemCache
    private let creationDates = AccountCreationDates()

    init(
        session: URLSession = .shared,
        cacheLifetime: TimeInterval = 120,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.session = session
        cache = ItemCache(lifetime: cacheLifetime, now: now)
    }

    private func fetch<T: Decodable>(url: String, forceRefresh: Bool = false) async throws -> T {
        guard let url = URL(string: url) else {
            throw URLError(.badURL)
        }

        let request = URLRequest(
            url: url,
            cachePolicy: forceRefresh ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy,
            timeoutInterval: 20
        )

        let (data, response) = try await session.data(for: request)

        guard
            let response = response as? HTTPURLResponse,
            (200 ..< 300).contains(response.statusCode)
        else {
            throw URLError(.badServerResponse)
        }

        return try JSONDecoder().decode(T.self, from: data)
    }

    func storyIDs(
        for category: HackerNews.API.Stories,
        forceRefresh: Bool = false
    ) async throws -> [Int] {
        try await fetch(url: category.urlString, forceRefresh: forceRefresh)
    }

    func searchStories(query: String, sort: HackerNews.API.Search, page: Int) async throws
        -> StorySearchPage
    {
        try Task.checkCancellation()
        guard let url = sort.urlString(query: query, page: page) else {
            throw URLError(.badURL)
        }
        let result: StorySearchPage = try await fetch(url: url)
        try Task.checkCancellation()
        return result
    }

    func user(id: String, forceRefresh: Bool = false) async throws -> User? {
        try Task.checkCancellation()

        let user: User? = try await fetch(
            url: HackerNews.API.User.id(id).urlString,
            forceRefresh: forceRefresh
        )

        if let user { await creationDates.store(user.created, for: user.id) }
        try Task.checkCancellation()
        return user
    }

    /// Judge account age when the author posted, including in archived threads.
    func isNewAuthor(of item: Item) async -> Bool {
        guard let name = item.by, !name.isEmpty, let time = item.time, time > 0,
            item.deleted != true, item.dead != true, !Task.isCancelled
        else { return false }

        let created = await creationDates.date(for: name) {
            try? await fetch(url: HackerNews.API.User.created(name).urlString)
        }
        guard let created else { return false }
        return User.isNew(created: created, at: time)
    }

    func cachedItem(id: Int) -> Item? {
        cache.item(id: id)
    }

    func item(id: Int, forceRefresh: Bool = false) async throws -> Item? {
        try Task.checkCancellation()

        if !forceRefresh, let item = cache.item(id: id) {
            return item
        }

        let request = cache.beginRequest(id: id)

        defer {
            cache.cancelRequest(id: id, request: request)
        }

        let item: Item? = try await fetch(
            url: HackerNews.API.Item.id(id).urlString,
            forceRefresh: forceRefresh
        )
        try Task.checkCancellation()

        cache.finishRequest(id: id, request: request, item: item)

        return item
    }

    /// Fetch a whole page with at most eight requests in flight, preserving HN order.
    /// Progress reports the original index, even when requests finish out of order.
    func items(
        ids: [Int],
        forceRefresh: Bool = false,
        onItem: (@Sendable (Int, Item) async -> Void)? = nil
    ) async throws -> [Item] {
        try await withThrowingTaskGroup(of: (Int, Item?).self) { group in
            var nextIndex = 0
            var received: [Int: Item] = [:]

            for index in 0 ..< min(8, ids.count) {
                group.addTask {
                    (index, try await item(id: ids[index], forceRefresh: forceRefresh))
                }

                nextIndex += 1
            }

            while let (index, item) = try await group.next() {
                try Task.checkCancellation()
                // Refill before notifying the UI to keep networking moving.
                if nextIndex < ids.count {
                    let next = nextIndex
                    group.addTask {
                        (
                            next,
                            try await self.item(id: ids[next], forceRefresh: forceRefresh)
                        )
                    }

                    nextIndex += 1
                }

                if let item {
                    received[index] = item
                    await onItem?(index, item)
                }
            }

            return received.keys.sorted().compactMap { received[$0] }
        }
    }
}

/// Creation dates are immutable. Share pending lookups across rows and keep
/// only the timestamp, since full user profiles can include thousands of IDs.
private actor AccountCreationDates {
    private let dates = NSCache<NSString, NSNumber>()
    private var pending: [String: Task<Int?, Never>] = [:]

    init() {
        dates.countLimit = 2000
    }

    func store(_ created: Int, for name: String) {
        guard created > 0 else { return }
        dates.setObject(NSNumber(value: created), forKey: name as NSString)
    }

    func date(for name: String, load: @escaping @Sendable () async -> Int?) async -> Int? {
        // Give fast-scrolling rows a chance to disappear before starting a request.
        if dates.object(forKey: name as NSString) == nil, pending[name] == nil {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return nil }
        }
        if let cached = dates.object(forKey: name as NSString) { return cached.intValue }
        if let request = pending[name] { return await request.value }

        let request = Task(priority: .utility, operation: load)
        pending[name] = request
        let created = await request.value
        pending[name] = nil
        if let created { store(created, for: name) }
        return created
    }
}
