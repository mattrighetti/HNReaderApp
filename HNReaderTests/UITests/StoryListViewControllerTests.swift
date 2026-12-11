import UIKit
import XCTest

@testable import HNReader

@MainActor
final class StoryListViewControllerTests: XCTestCase {
    func testPaginationContinuesWhenNextPageAddsNoVisibleRows() async throws {
        let controller = StoryListViewController()
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let previousWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousWindow?.makeKey()
        }

        let first = expectation(description: "Initial visible pagination request")
        let next = expectation(description: "Continue past a fully filtered page")
        var requests = 0
        let actions = StoryListActions(
            onSelect: { _ in }, onRefresh: {},
            onLoadMore: {
                requests += 1
                if requests == 1 { first.fulfill() }
                if requests == 2 { next.fulfill() }
            })
        let revision = UUID()
        let state = AppState(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        func presentation(offset: Int) -> StoryListPresentation {
            StoryListPresentation(
                rows: [], appState: state, isLoading: false, errorMessage: nil,
                paginationError: nil, hasMore: true, isLoadingMore: false,
                emptyTitle: "No unread stories", emptyMessage: "", emptySymbol: "newspaper",
                allowsRefresh: true,
                paginationKey: StoryPaginationKey(revision: revision, nextOffset: offset)
            )
        }

        controller.update(presentation: presentation(offset: 30), actions: actions)
        controller.view.layoutIfNeeded()
        await fulfillment(of: [first], timeout: 3)

        // No insertion or visibility transition: only the consumed page offset changes.
        controller.update(presentation: presentation(offset: 60), actions: actions)
        await fulfillment(of: [next], timeout: 3)

        controller.update(presentation: presentation(offset: 60), actions: actions)
        await Task.yield()
        XCTAssertEqual(requests, 2)
    }
}
