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

        let trigger: Trigger
        var isLoading = false
        var errorMessage: String?
        let loadMore: () -> Void
    }

    @Environment(AppState.self) private var appState

    let rows: [StoryRow]
    var rowConfiguration = StoryRowConfiguration.standard
    var status: Status?
    var pagination: Pagination?
    var onRefresh: (() -> Void)?
    let onSelect: (Item) -> Void

    // Keep cached stories visible on refresh failure. An empty filtered page can
    // still advance through its pagination row without showing an empty state.
    var statusRow: Status? {
        if case .failed = status { return status }
        return rows.isEmpty && pagination == nil ? status : nil
    }

    func makeUIViewController(context: Context) -> StoryListViewController {
        StoryListViewController()
    }

    func updateUIViewController(_ controller: StoryListViewController, context: Context) {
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
    }
}
