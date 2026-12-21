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

    func testPrefetchStartsBeforeFooterAndRequestsPageOnce() async throws {
        try await checkPrefetch(projected: false)
    }

    func testFastSwipePrefetchesAtReleaseWithoutEndingIdleRefresh() async throws {
        try await checkPrefetch(projected: true)
    }

    private final class RefreshControl: UIRefreshControl {
        var endCount = 0

        override func endRefreshing() {
            endCount += 1
            super.endRefreshing()
        }
    }

    private func checkPrefetch(projected: Bool) async throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

        let rows = try (1...30).map { rank in
            let data = Data(#"{"id":\#(rank),"type":"story","title":"Story"}"#.utf8)
            let item = try JSONDecoder().decode(Item.self, from: data)
            return StoryRow(rank: rank, item: item)
        }
        let state = AppState(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let request = expectation(description: "Prefetch with six stories left")
        var requests = 0
        let pagination = StoryList.Pagination(
            trigger: .automatic(revision: UUID(), position: 30, prefetchDistance: 6)
        ) {
            requests += 1
            request.fulfill()
        }
        var list = StoryList(rows: rows, pagination: pagination, onRefresh: {}, onSelect: { _ in })
        controller.update(list, appState: state)
        controller.view.layoutIfNeeded()
        let table = try XCTUnwrap(storyTable(in: controller.view))
        await Task.yield()
        XCTAssertEqual(requests, 0)

        let control = RefreshControl()
        table.refreshControl = control
        let initialEndCount = control.endCount
        if projected {
            let velocity = CGPoint(x: 0, y: 4)
            var target = CGPoint(x: 0, y: 50)
            controller.scrollViewWillEndDragging(table, withVelocity: velocity, targetContentOffset: &target)
            XCTAssertEqual(requests, 0)
            target.y = table.contentSize.height - table.bounds.height
            controller.scrollViewWillEndDragging(table, withVelocity: velocity, targetContentOffset: &target)
            XCTAssertEqual(requests, 1)
        }
        table.scrollToRow(at: IndexPath(row: 24, section: 0), at: .bottom, animated: false)
        table.layoutIfNeeded()
        await fulfillment(of: [request], timeout: 3)
        XCTAssertNil(table.indexPathsForVisibleRows?.first { $0.row == 30 })

        list.pagination?.isLoading = true
        controller.update(list, appState: state)
        list.pagination?.isLoading = false
        controller.update(list, appState: state)
        await Task.yield()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(control.endCount, initialEndCount)
    }

    func testOpeningAnUpvotedStoryMarksItRead() async throws {
        let story = try XCTUnwrap(PreviewData.stories.first)
        let state = AppState(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let host = UIHostingController(
            rootView: NavigationStack {
                UpvotesView(username: "reader", initialSubmissions: [story], loadsAutomatically: false)
            }
            .environment(state)
        )
        let window = try show(host)
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        let table = try XCTUnwrap(storyTable(in: host.view))
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1)
        let read = expectation(description: "Opening the discussion marks the story read")
        withObservationTracking {
            _ = state.readIDs
        } onChange: {
            read.fulfill()
        }
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        await fulfillment(of: [read], timeout: 3)
        XCTAssertTrue(state.readIDs.contains(story.id))
    }

    private func storyTable(in view: UIView) -> UITableView? {
        if let table = view as? UITableView, table.delegate is StoryListViewController {
            return table
        }
        for child in view.subviews {
            if let table = storyTable(in: child) { return table }
        }
        return nil
    }

    func testManualPaginationWaitsForUserAndAllowsStorySelection() async throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

        let state = PreviewData.appState()
        let rows = Array(PreviewData.rows.prefix(1))
        var selected: Item?
        let page = StoryList.Pagination(trigger: .manual) {
            XCTFail("Upvotes should load only when Load More is tapped")
        }
        let list = StoryList(rows: rows, pagination: page) { selected = $0 }
        controller.update(list, appState: state)
        controller.view.layoutIfNeeded()
        let table = try XCTUnwrap(storyTable(in: controller.view))
        XCTAssertEqual(table.numberOfRows(inSection: 0), 2)
        XCTAssertNil(table.refreshControl)
        var target = CGPoint(x: 0, y: 500)
        controller.scrollViewWillEndDragging(
            table, withVelocity: CGPoint(x: 0, y: 4), targetContentOffset: &target
        )
        await Task.yield()
        controller.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertNil(selected)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(selected, rows.first?.item)
    }

    func testChangingConfigurationHidesAndRestoresRankOnVisibleStory() throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

        let story = try XCTUnwrap(PreviewData.stories.first)
        let state = PreviewData.appState(savedItems: [story])
        let table = try XCTUnwrap(storyTable(in: controller.view))

        // Compare the same cell within this run so no device-specific reference image is needed.
        func render(rank: Int, configuration: StoryRowConfiguration) throws -> Data {
            let list = StoryList(rows: [StoryRow(rank: rank, item: story)], rowConfiguration: configuration) { _ in }
            controller.update(list, appState: state)
            controller.view.layoutIfNeeded()
            table.layoutIfNeeded()
            let cell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)))
            return UIGraphicsImageRenderer(bounds: cell.bounds).pngData { _ in
                XCTAssertTrue(cell.drawHierarchy(in: cell.bounds, afterScreenUpdates: true))
            }
        }

        let ranked = try render(rank: 1, configuration: .standard)
        let saved = try render(rank: 1, configuration: .saved)
        XCTAssertNotEqual(ranked, saved)
        XCTAssertEqual(try render(rank: 999, configuration: .saved), saved)
        let reranked = try render(rank: 999, configuration: .standard)
        XCTAssertNotEqual(reranked, saved)
        XCTAssertNotEqual(reranked, ranked)
    }

    func testMixedSavedRowsKeepStoryRanksAndSelectComments() throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

        let comment = try XCTUnwrap(PreviewData.comments.first)
        let stories = PreviewData.stories
        let items = [stories[0], comment, stories[1]]
        let rows = StoryRow.ranked(items)
        XCTAssertEqual(rows.map(\.rank), [1, 0, 2])

        var selected: Item?
        let list = StoryList(rows: rows, rowConfiguration: .saved) { selected = $0 }
        controller.update(list, appState: PreviewData.appState(savedItems: items))
        controller.view.layoutIfNeeded()
        let table = try XCTUnwrap(storyTable(in: controller.view))
        XCTAssertEqual(table.numberOfRows(inSection: 0), 3)
        let path = IndexPath(row: 1, section: 0)
        XCTAssertEqual(table.cellForRow(at: path)?.accessibilityIdentifier, "savedComment.\(comment.id)")
        controller.tableView(table, didSelectRowAt: path)
        XCTAssertEqual(selected, comment)
    }

    func testRefreshErrorKeepsRowsSelectableAndRetryUsesLatestAction() throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

        let state = PreviewData.appState()
        let rows = Array(PreviewData.rows.prefix(1))
        var selected: Item?
        var refreshes = 0
        var list = StoryList(
            rows: rows, status: .loading,
            onRefresh: { XCTFail("Stale refresh handler") },
            onSelect: { selected = $0 }
        )
        controller.update(list, appState: state)
        controller.view.layoutIfNeeded()
        let table = try XCTUnwrap(storyTable(in: controller.view))
        let refresh = try XCTUnwrap(table.refreshControl)
        refresh.beginRefreshing()

        list.status = .failed("Offline")
        list.onRefresh = { refreshes += 1 }
        controller.update(list, appState: state)
        XCTAssertFalse(refresh.isRefreshing)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 2)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(selected, rows.first?.item)
        refresh.sendActions(for: .valueChanged)
        XCTAssertEqual(refreshes, 1)

        list.status = nil
        controller.update(list, appState: state)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1)
    }

    func testPaginationContinuesWhenNextPageAddsNoVisibleRows() async throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }

        let first = expectation(description: "Initial visible pagination request")
        let next = expectation(description: "Continue past a fully filtered page")
        var requests = 0
        let revision = UUID()
        let state = AppState(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        func list(offset: Int) -> StoryList {
            let pagination = StoryList.Pagination(
                trigger: .automatic(revision: revision, position: offset)
            ) {
                requests += 1
                if requests == 1 { first.fulfill() }
                if requests == 2 { next.fulfill() }
            }
            return StoryList(
                rows: [],
                status: .empty(title: "No unread stories", message: "", systemImage: "newspaper"),
                pagination: pagination, onSelect: { _ in }
            )
        }

        controller.update(list(offset: 30), appState: state)
        controller.view.layoutIfNeeded()
        await fulfillment(of: [first], timeout: 3)

        let table = try XCTUnwrap(storyTable(in: controller.view))
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1, "Only show the pagination row")

        // No insertion or visibility transition: only the consumed page offset changes.
        controller.update(list(offset: 60), appState: state)
        await fulfillment(of: [next], timeout: 3)

        controller.update(list(offset: 60), appState: state)
        await Task.yield()
        XCTAssertEqual(requests, 2)
    }
}
