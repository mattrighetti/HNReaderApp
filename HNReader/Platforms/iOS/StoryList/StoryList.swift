import SwiftUI

/// The iOS table shared by feeds, saved items, search results and upvoted stories.
struct StoryList: UIViewControllerRepresentable {
    enum Status: Equatable {
        case loading
        case failed(String)
        case empty(title: String, message: String, systemImage: String)
    }

    struct Pagination {
        enum Trigger: Equatable {
            case automatic(revision: UUID, position: Int, prefetchDistance: Int = 0)
            case manual
        }

        enum Phase: Equatable {
            case idle
            case loading
            case failed(String)
        }

        let trigger: Trigger
        var phase: Phase = .idle
        let loadMore: () -> Void
    }

    @Environment(AppState.self) private var appState

    let rows: [StoryRow]
    var rowConfiguration = StoryRowConfiguration.standard
    var status: Status?
    var loadingPageSize = 0
    var pagination: Pagination?
    var onRefresh: (() -> Void)?
    let onSelect: (Item) -> Void

    // Keep cached stories visible on refresh failure. An empty filtered page can
    // still advance through its pagination row without showing an empty state.
    var statusRow: Status? {
        if status == .loading { return nil }
        if case .failed = status { return status }
        return rows.isEmpty && pagination == nil ? status : nil
    }

    var reservedRanks: Range<Int> {
        if let page = pagination, page.phase == .loading {
            // Feed offsets include filtered and deleted stories, so counting
            // visible rows would give the next page the wrong starting rank.
            if loadingPageSize > 0, case .automatic(_, let offset, _) = page.trigger {
                let start = offset + 1
                return start..<(start + loadingPageSize)
            }
            // Search and upvotes receive a whole page at once.
            let start = (rows.last?.rank ?? 0) + 1
            return start..<(start + 3)
        }
        guard status == .loading, pagination == nil else { return 0..<0 }
        let count = loadingPageSize > 0 ? loadingPageSize : (rows.isEmpty ? FeedRepository.pageSize : 0)
        return 1..<(1 + count)
    }

    func makeUIViewController(context: Context) -> StoryListViewController {
        StoryListViewController()
    }

    func updateUIViewController(_ controller: StoryListViewController, context: Context) {
        controller.additionalSafeAreaInsets.bottom = context.environment.readerTabBarInset
        controller.update(self, appState: appState)
    }
}

struct StoryListDestination: View {
    let item: Item
    var initialComments: [Item]?
    var previewThreads: [Int: [Item]]?
    var loadsAutomatically = true

    @Environment(AppState.self) private var appState

    var body: some View {
        Group {
            if item.type == .comment {
                SavedCommentDetail(item: item, previewThreads: previewThreads)
            } else {
                StoryDetail(
                    item: item, initialComments: initialComments,
                    previewThreads: previewThreads, loadsAutomatically: loadsAutomatically
                )
                .task { appState.markRead(item) }
            }
        }
        .id(item.id)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}

#if DEBUG
    #Preview("Stories arriving out of order") {
        StoryList(
            rows: [PreviewData.rows[1]], status: .loading,
            loadingPageSize: FeedRepository.pageSize, onSelect: { _ in }
        )
        .environment(PreviewData.appState())
    }
#endif
