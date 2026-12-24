struct StoryFeedState {
    enum Phase: Equatable {
        case loaded, loading, loadingMore
        case failed(String)
        case paginationFailed(String)
    }

    let page: FeedPage
    private(set) var phase: Phase = .loaded
    private(set) var incoming: [StoryRow?] = []

    var rows: [StoryRow] { page.rows + incoming.compactMap { $0 } }
    private var isLoading: Bool { phase == .loading || phase == .loadingMore }
    var loadingPageSize: Int { isLoading ? incoming.count : 0 }

    mutating func receive(_ row: StoryRow, count: Int) {
        // A refresh replaces the cached page only once the entire batch arrives.
        guard phase == .loadingMore || (phase == .loading && page.nextOffset == 0) else { return }
        if incoming.isEmpty { incoming = Array(repeating: nil, count: count) }
        // The offset includes deleted and filtered stories, unlike the visible row count.
        incoming[row.rank - page.nextOffset - 1] = row
    }

    mutating func beginPagination() -> FeedPage? {
        guard !isLoading, page.hasMore else { return nil }
        if incoming.isEmpty {
            let count = min(FeedRepository.pageSize, page.ids.count - page.nextOffset)
            incoming = Array(repeating: nil, count: count)
        }
        phase = .loadingMore
        return page
    }

    mutating func fail(_ message: String) {
        phase = phase == .loadingMore ? .paginationFailed(message) : .failed(message)
    }
}
