import SwiftUI
import XCTest

@testable import HNReader

final class CommentThreadStoreTests: XCTestCase {
    @MainActor
    func testVisibleRowsKeepPaginationAfterTheLastDescendant() throws {
        let store = CommentThreadStore()
        let parent = try comment(1, kids: [2, 4])
        let reply = try comment(2, kids: [3])
        let roots = [parent, try comment(5)]
        let row = store.state(for: parent)
        row.replies = [reply]
        row.nextOffset = 1
        row.repliesExpanded = true
        let nested = store.state(for: reply, initialReplies: [try comment(3)], expanded: true)
        let visible = store.visibleRows(roots)
        XCTAssertEqual(visible.map(\.id), [.comment(1), .comment(2), .comment(3), .more(1), .comment(5)])
        XCTAssertEqual(visible.map(\.depth), [0, 1, 2, 0, 0])
        row.isCollapsed = true
        XCTAssertEqual(store.visibleRows(roots).map(\.id), [.comment(1), .comment(5)])
        row.isCollapsed = false
        XCTAssertEqual(store.visibleRows(roots).map(\.id), visible.map(\.id))
        XCTAssertTrue(nested.repliesExpanded)
    }

    @MainActor
    func testRevisitingThreadPreservesNestedExpansionAndPageCursor() throws {
        let parent = try comment(1, kids: [2, 3, 4])
        let reply = try comment(2, kids: [5])
        let store = CommentThreadStore()
        let row = store.state(for: parent)
        row.repliesExpanded = true
        XCTAssertTrue(row.needsReplyPage(for: parent))
        row.replies = [reply]
        row.nextOffset = 2
        let nested = store.state(for: reply)
        nested.textExpanded = true
        nested.repliesExpanded = true

        let revisited = store.state(for: try comment(1, kids: [2, 3, 4]))
        XCTAssertTrue(revisited.repliesExpanded)
        XCTAssertEqual(revisited.nextOffset, 2)
        XCTAssertEqual(revisited.replies, [reply])
        XCTAssertFalse(revisited.needsReplyPage(for: parent))
        revisited.replyAttempt += 1
        XCTAssertTrue(revisited.needsReplyPage(for: parent))
        let child = store.state(for: try XCTUnwrap(revisited.replies.first))
        XCTAssertTrue(child.textExpanded)
        XCTAssertTrue(child.repliesExpanded)
        XCTAssertFalse(CommentThreadStore().state(for: parent).repliesExpanded)
    }

    @MainActor
    func testBulkCollapseAppliesToExistingAndNewRows() throws {
        let store = CommentThreadStore()
        let parent = try comment(1, kids: [2])
        let row = store.state(for: parent)
        row.repliesExpanded = true
        store.collapsed = true
        XCTAssertTrue(row.isCollapsed)
        let child = store.state(for: try comment(2))
        XCTAssertTrue(child.isCollapsed)
        row.isCollapsed = false
        XCTAssertFalse(store.state(for: parent).isCollapsed)
        store.collapsed = false
        XCTAssertFalse(child.isCollapsed)
        XCTAssertTrue(row.repliesExpanded)
    }

    private func comment(_ id: Int, kids: [Int] = []) throws -> Item {
        let data = try JSONSerialization.data(withJSONObject: [
            "id": id, "type": "comment", "kids": kids,
        ])
        return try JSONDecoder().decode(Item.self, from: data)
    }
}

final class CommentNavigationTests: XCTestCase {
    func testBeforeDiscussionStartsAtFirstTopLevelComment() {
        let navigation = CommentNavigation(
            ids: [1, 2, 3],
            frames: [1: frame(y: 300), 2: frame(y: 600)]
        )

        XCTAssertNil(navigation.target(for: .previous))
        XCTAssertEqual(navigation.target(for: .next), 1)
    }

    func testReadingRepliesReturnsToParentHeaderOrSkipsToNextParent() {
        let navigation = CommentNavigation(
            ids: [1, 2, 3],
            frames: [1: frame(y: -400, height: 900), 2: frame(y: 500), 99: frame(y: 0)]
        )

        XCTAssertEqual(navigation.target(for: .previous), 1)
        XCTAssertEqual(navigation.target(for: .next), 2)
    }

    func testAtCommentHeaderMovesToAdjacentTopLevelComments() {
        let navigation = CommentNavigation(
            ids: [1, 2, 3],
            frames: [1: frame(y: -400), 2: frame(y: -2), 3: frame(y: 400)]
        )

        XCTAssertEqual(navigation.target(for: .previous), 1)
        XCTAssertEqual(navigation.target(for: .next), 3)
    }

    func testEmptyAndFinalBoundaries() {
        let empty = CommentNavigation(ids: [], frames: [:])

        XCTAssertNil(empty.target(for: .previous))
        XCTAssertNil(empty.target(for: .next))

        let final = CommentNavigation(ids: [1, 2], frames: [2: frame(y: 0)])

        XCTAssertEqual(final.target(for: .previous), 1)
        XCTAssertNil(final.target(for: .next))
    }

    func testShortFinalThreadDoesNotRemainANextTargetAtBottom() {
        let navigation = CommentNavigation(
            ids: [1, 2, 3],
            frames: [2: frame(y: -300, height: 500), 3: frame(y: 200, height: 150)],
            viewportHeight: 500
        )

        XCTAssertEqual(navigation.target(for: .previous), 2)
        XCTAssertNil(navigation.target(for: .next))
    }

    func testReleasedPreviousRowIsInferredFromNextVisibleHeader() {
        let navigation = CommentNavigation(ids: [1, 2, 3], frames: [3: frame(y: 20)])

        XCTAssertEqual(navigation.target(for: .previous), 2)
        XCTAssertEqual(navigation.target(for: .next), 3)
    }

    @MainActor
    func testNativeScrollJumpsOverLongRepliesAndBackToPreviousParent() async throws {
        let model = NavigationHarnessModel()
        let initial = expectation(description: "First thread laid out")
        let second = expectation(description: "Second thread aligned at top")
        let third = expectation(description: "Third thread aligned at top")
        let back = expectation(description: "Back to second thread")

        var stage = 0
        let observation = model.$frames.sink { frames in
            switch stage {
            case 0 where abs(frames[1]?.minY ?? .infinity) < 8:
                stage = 1
                initial.fulfill()

            case 1 where abs(frames[2]?.minY ?? .infinity) < 8:
                stage = 2
                second.fulfill()

            case 2 where abs(frames[3]?.minY ?? .infinity) < 8:
                stage = 3
                third.fulfill()

            case 3 where abs(frames[2]?.minY ?? .infinity) < 8:
                stage = 4
                back.fulfill()

            default:
                break
            }
        }
        defer { observation.cancel() }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NavigationHarness(model: model))

        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        await fulfillment(of: [initial], timeout: 3)

        XCTAssertEqual(model.viewportHeight, 500, accuracy: 1)

        model.target = model.navigation.target(for: .next)
        await fulfillment(of: [second], timeout: 3)

        model.target = model.navigation.target(for: .next)
        await fulfillment(of: [third], timeout: 3)

        model.target = model.navigation.target(for: .previous)
        await fulfillment(of: [back], timeout: 3)
    }

    private func frame(y: CGFloat, height: CGFloat = 200) -> CGRect {
        CGRect(x: 0, y: y, width: 500, height: height)
    }
}

@MainActor
private final class NavigationHarnessModel: ObservableObject {
    @Published var frames: [Int: CGRect] = [:]
    @Published var target: Int?
    @Published var viewportHeight: CGFloat = 0

    var navigation: CommentNavigation {
        CommentNavigation(ids: [1, 2, 3], frames: frames, viewportHeight: viewportHeight)
    }
}

private struct NavigationHarness: View {
    @ObservedObject var model: NavigationHarnessModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(1...3, id: \.self) { id in
                        VStack(alignment: .leading) {
                            Text("Top-level comment \(id)")

                            if id == 1 {
                                Text("A nested reply, skipped by navigation")
                                    .padding(.top, 300)
                                    .id(99)
                            }

                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: id == 1 ? 1400 : 600)
                        .id(id)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: CommentPositions.self,
                                    value: [id: geometry.frame(in: .named("testDiscussion"))]
                                )
                            }
                        }
                    }
                }
            }
            .coordinateSpace(name: "testDiscussion")
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.containerSize.height
            } action: { _, height in
                model.viewportHeight = height
            }
            .onPreferenceChange(CommentPositions.self) { frames in
                model.frames = frames
            }
            .onChange(of: model.target) { _, id in
                if let id {
                    proxy.scrollTo(id, anchor: .top)
                }
            }
        }
    }
}
