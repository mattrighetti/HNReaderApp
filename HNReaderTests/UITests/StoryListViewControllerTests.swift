import SwiftUI
import UIKit
import XCTest

@testable import HNReader

@MainActor
final class StoryListViewControllerTests: XCTestCase {
    private func show(_ controller: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        return window
    }

    func testIncomingLinkSelectsStoriesWithoutConsumingTheLink() throws {
        let state = AppState(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let host = UIHostingController(
            rootView: UIKitHomeRoot(loadsAutomatically: false, initialTab: .saved)
                .environment(state)
        )
        let window = try show(host)
        defer {
            state.incomingStoryLink = nil
            window.isHidden = true
        }

        host.view.layoutIfNeeded()
        let tabs = try XCTUnwrap(host.children.first as? UITabBarController)
        XCTAssertEqual(tabs.selectedTab?.identifier, "saved")

        let link = AppState.StoryLink(itemID: 8863)
        state.incomingStoryLink = link
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        XCTAssertEqual(tabs.selectedTab?.identifier, "stories")
        XCTAssertEqual(state.incomingStoryLink, link)
    }

    func testPaginationContinuesWhenNextPageAddsNoVisibleRows() async throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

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
                paginationKey: StoryPaginationKey(revision: revision, nextOffset: offset)
            )
        }

        controller.update(presentation: presentation(offset: 30), actions: actions)
        controller.view.layoutIfNeeded()
        await fulfillment(of: [first], timeout: 3)

        let table = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1, "Only show the pagination row")

        // No insertion or visibility transition: only the consumed page offset changes.
        controller.update(presentation: presentation(offset: 60), actions: actions)
        await fulfillment(of: [next], timeout: 3)

        controller.update(presentation: presentation(offset: 60), actions: actions)
        await Task.yield()
        XCTAssertEqual(requests, 2)
    }
}
