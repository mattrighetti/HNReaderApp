@testable import HNReader
import SwiftUI
import UIKit
import XCTest

@MainActor
final class StoryListViewControllerTests: XCTestCase {
    func testAppearancePersistsAndDefaultsToSystem() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(defaults: defaults)
        XCTAssertEqual(state.appearance, .system)
        for choice in AppState.Appearance.allCases {
            state.appearance = choice
            XCTAssertEqual(defaults.string(forKey: "appearance"), choice.rawValue)
            XCTAssertEqual(AppState(defaults: defaults).appearance, choice)
        }
        defaults.set("unknown", forKey: "appearance")
        XCTAssertEqual(AppState(defaults: defaults).appearance, .system)
    }

    func testAppearanceMatchesBackgroundAndTextScheme() {
        typealias Appearance = AppState.Appearance
        XCTAssertNil(Appearance.system.colorScheme)
        XCTAssertEqual(Appearance.system.background, PlatformColors.textBackground)
        XCTAssertEqual(Appearance.white.colorScheme, .light)
        XCTAssertEqual(Appearance.black.colorScheme, .dark)
        XCTAssertEqual(Appearance.charcoal.colorScheme, .dark)
        XCTAssertEqual(Appearance.white.background, Color(red: 1, green: 1, blue: 1))
        XCTAssertEqual(Appearance.black.background, Color(red: 0, green: 0, blue: 0))
        XCTAssertEqual(Appearance.charcoal.background, Color(red: 32 / 255, green: 33 / 255, blue: 36 / 255))
    }

    private func show(_ controller: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        return window
    }

    func testCommentAuthorKeepsHighlightUntilCellDisplaysAnotherComment() async throws {
        let host = UIViewController()
        let window = try show(host)
        defer { window.isHidden = true }
        let rows = CommentThreadStore().visibleRows(
            PreviewData.rootComments, previewThreads: PreviewData.threads, expandPreview: true
        )
        let cell = DiscussionCommentCell(frame: CGRect(x: 0, y: 0, width: 390, height: 140))
        host.view.addSubview(cell)
        let appState = PreviewData.appState()
        func configure(_ row: DiscussionRow, saved: Bool = false) {
            cell.configure(
                DiscussionList.Entry(row, saved: saved), storyAuthor: "alex",
                appState: appState, showProfile: { _ in }
            )
            cell.layoutIfNeeded()
        }

        let original = try XCTUnwrap(rows.first { $0.item.by == "alex" && $0.depth > 0 && !$0.isFooter })
        configure(original)
        let author = try XCTUnwrap(
            cell.contentView.subviews.compactMap { $0 as? UIButton }
                .first { $0.accessibilityLabel == "View alex’s profile, original poster" }
        )
        let badge = try XCTUnwrap(
            cell.contentView.subviews.compactMap { $0 as? UILabel }
                .first { $0.text == "OP" }
        )
        XCTAssertFalse(badge.isHidden)
        XCTAssertGreaterThan(badge.frame.minX, author.frame.maxX)
        let highlighted = expectation(
            for: NSPredicate { _, _ in
                author.accessibilityValue == "New account when posted"
            }, evaluatedWith: author
        )
        await fulfillment(of: [highlighted], timeout: 2)
        XCTAssertEqual(author.title(for: .normal), "alex")
        XCTAssertEqual(author.titleColor(for: .normal), .newAccount)

        let title = try XCTUnwrap(author.titleLabel)
        XCTAssertNil(title.layer.animation(forKey: "opacity"))

        // Saving a visible comment should preserve the resolved account color.
        configure(original, saved: true)
        XCTAssertEqual(author.titleColor(for: .normal), .newAccount)
        XCTAssertEqual(author.accessibilityValue, "New account when posted")

        try configure(XCTUnwrap(rows.first { $0.item.by == "taylor" }))
        XCTAssertNil(title.layer.animation(forKey: "opacity"))
        XCTAssertEqual(author.title(for: .normal), "taylor")
        XCTAssertTrue(badge.isHidden)
        XCTAssertEqual(author.titleColor(for: .normal), .label)
        XCTAssertEqual(author.accessibilityLabel, "View taylor’s profile")
        XCTAssertNil(author.accessibilityValue)
    }

    func testReusedCommentCellConnectsRepliesBeyondIndentLimit() throws {
        let limit = CommentThreadLayout.maximumIndentDepth
        let items = try (0 ... (limit + 3)).map { depth -> Item in
            let data = try JSONSerialization.data(withJSONObject: [
                "id": depth + 1, "type": "comment", "by": "reader\(depth)",
                "kids": depth < limit + 3 ? [depth + 2] : [],
            ])
            return try JSONDecoder().decode(Item.self, from: data)
        }
        let store = CommentThreadStore()
        for (parent, child) in zip(items, items.dropFirst()) {
            _ = store.state(for: parent, initialReplies: [child], expanded: true)
        }
        let rows = store.visibleRows([items[0]])
        XCTAssertEqual(rows.count, items.count)
        let appState = PreviewData.appState()
        let cell = DiscussionCommentCell(frame: CGRect(x: 0, y: 0, width: 390, height: 140))
        func hasInk(x: CGFloat, y: CGFloat) throws -> Bool {
            let pixel = try XCTUnwrap(
                CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            )
            pixel.translateBy(x: 0.5 - x, y: 0.5 - y)
            cell.contentView.layer.render(in: pixel)
            return try XCTUnwrap(pixel.data).load(fromByteOffset: 3, as: UInt8.self) > 0
        }
        for row in rows.dropFirst() {
            cell.prepareForReuse()
            cell.configure(
                DiscussionList.Entry(row, saved: false), storyAuthor: nil,
                appState: appState, showProfile: { _ in }
            )
            cell.layoutIfNeeded()
            let layer = try XCTUnwrap(cell.contentView.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
            XCTAssertEqual(layer.frame, cell.contentView.bounds)
            let stroke = try XCTUnwrap(layer.path).copy(
                strokingWithWidth: 2, lineCap: .butt, lineJoin: .round, miterLimit: 1
            )
            let indent = CGFloat(min(row.depth, limit)) * CommentThreadLayout.childIndent
            let x = indent + CommentThreadLayout.spineX
            let labels = cell.contentView.subviews.compactMap { $0 as? UILabel }
            let avatar = try XCTUnwrap(labels.first { $0.text == "R" })
            XCTAssertEqual(avatar.frame.midX, x)
            if row.depth <= limit {
                XCTAssertTrue(
                    stroke.contains(
                        CGPoint(
                            x: indent - 3, y: CommentThreadLayout.childAvatarCenterY
                        )
                    )
                )
            } else {
                XCTAssertTrue(try hasInk(x: x, y: 4), "Missing incoming line at depth \(row.depth)")
                XCTAssertTrue(
                    labels.contains {
                        !$0.isHidden && $0.text == "Replying to reader\(row.depth - 1)"
                    }
                )
            }
            XCTAssertEqual(
                try hasInk(x: x, y: 136), row.depth < items.count - 1,
                "Incorrect outgoing line at depth \(row.depth)"
            )
        }
    }

    func testDiscussionStaysInOneColumnAfterFoldingAndUnfolding() async throws {
        let controller = DiscussionListController()
        controller.view.frame = CGRect(x: 0, y: 0, width: 867, height: 669)
        let collection = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let threads = CommentThreadStore()
        let comments = PreviewData.rootComments
        await threads.prepare(comments)
        let rows = threads.visibleRows(comments).map { DiscussionList.Entry($0, saved: false) }
        let list = DiscussionList(
            rows: rows, threads: threads, story: PreviewData.stories[0], appState: PreviewData.appState(),
            header: AnyView(Text("Discussion")), footer: AnyView(EmptyView()),
            showProfile: { _ in }, exportImage: { _ in }
        )
        controller.update(list)
        controller.view.layoutIfNeeded()

        func frames() throws -> [CGRect] {
            collection.layoutIfNeeded()
            return try (0 ..< collection.numberOfItems(inSection: 0)).map { item in
                let path = IndexPath(item: item, section: 0)
                return try XCTUnwrap(collection.layoutAttributesForItem(at: path)).frame
            }
        }

        let open = try frames()
        XCTAssertEqual(open.count, rows.count + 2)

        controller.view.bounds.size.width = 375
        controller.view.layoutIfNeeded()
        controller.update(list)
        let folded = try frames()
        XCTAssertEqual(folded[1].width, 359, accuracy: 1)
        XCTAssertGreaterThan(folded[1].height, open[1].height)

        // On unfold the collection can lay out before the next controller layout pass.
        collection.bounds.size.width = 867
        let reopened = try frames()
        XCTAssertEqual(reopened, open)
        for frame in reopened {
            XCTAssertEqual(frame.width, 776, accuracy: 1)
            XCTAssertEqual(frame.midX, collection.bounds.width / 2, accuracy: 1)
        }
        for (previous, next) in zip(reopened, reopened.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next.minY, previous.maxY)
        }
    }

    func testDiscussionFillsPendingSlotsWithoutMakingPlaceholdersInteractive() async throws {
        let controller = DiscussionListController()
        let window = try show(controller)
        defer { window.isHidden = true }
        let collection = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let threads = CommentThreadStore()
        let comments = PreviewData.rootComments
        await threads.prepare(comments)
        let entries = threads.visibleRows(comments).map { DiscussionList.Entry($0, saved: false) }
        let appState = PreviewData.appState()
        func update(_ rows: [DiscussionList.Entry?]) {
            controller.update(
                DiscussionList(
                    rows: rows, threads: threads, story: PreviewData.stories[0], appState: appState,
                    header: AnyView(Text("Discussion")), footer: AnyView(EmptyView()),
                    showProfile: { _ in }, exportImage: { _ in }
                )
            )
            controller.view.layoutIfNeeded()
            collection.layoutIfNeeded()
        }
        let first = IndexPath(item: 1, section: 0)
        let second = IndexPath(item: 2, section: 0)
        update([nil, nil, nil])
        XCTAssertEqual(collection.numberOfItems(inSection: 0), 5)
        XCTAssertNil(controller.collectionView(collection, contextMenuConfigurationForItemAt: first, point: .zero))
        let height = try XCTUnwrap(collection.layoutAttributesForItem(at: first)).size.height
        XCTAssertEqual(height, CommentPlaceholder.height(at: 0), accuracy: 1)

        update([nil, entries[1], nil])
        XCTAssertEqual(collection.cellForItem(at: first)?.accessibilityIdentifier, "commentPlaceholder.0")
        XCTAssertEqual(collection.cellForItem(at: second)?.accessibilityIdentifier, "comment.\(comments[1].id)")
        XCTAssertNotNil(controller.collectionView(collection, contextMenuConfigurationForItemAt: second, point: .zero))

        update([entries[0], entries[1]])
        XCTAssertEqual(collection.numberOfItems(inSection: 0), 4)
        XCTAssertEqual(collection.cellForItem(at: first)?.accessibilityIdentifier, "comment.\(comments[0].id)")
        update([entries[0], entries[1], nil])
        XCTAssertEqual(collection.numberOfItems(inSection: 0), 5)
        XCTAssertEqual(collection.cellForItem(at: first)?.accessibilityIdentifier, "comment.\(comments[0].id)")
    }

    func testDiscussionPrefetchesOnceBeforeFooterAndOnFastSwipe() async throws {
        let controller = DiscussionListController()
        let window = try show(controller)
        defer { window.isHidden = true }
        let collection = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let comments = try (1 ... 40).map { id in
            // Keep the last six rows offscreen initially even on a large iPad.
            let data = Data(#"{"id":\#(id),"type":"comment","by":"reader","text":"One<p>Two<p>Three"}"#.utf8)
            return try JSONDecoder().decode(Item.self, from: data)
        }
        let threads = CommentThreadStore()
        await threads.prepare(comments)
        let rows = threads.visibleRows(comments).map { DiscussionList.Entry($0, saved: false) }
        let appState = PreviewData.appState()
        var requests = 0
        let first = expectation(description: "Prefetch before the footer appears")
        func update(count: Int) {
            controller.update(
                DiscussionList(
                    rows: Array(rows.prefix(count)), threads: threads, story: PreviewData.stories[0],
                    appState: appState, header: AnyView(Text("Discussion")), footer: AnyView(EmptyView()),
                    loadMore: {
                        requests += 1
                        if requests == 1 { first.fulfill() }
                    },
                    showProfile: { _ in }, exportImage: { _ in }
                )
            )
            controller.view.layoutIfNeeded()
            collection.layoutIfNeeded()
        }
        update(count: 20)
        await Task.yield()
        XCTAssertEqual(requests, 0)
        collection.scrollToItem(at: IndexPath(item: 16, section: 0), at: .bottom, animated: false)
        collection.layoutIfNeeded()
        await fulfillment(of: [first], timeout: 3)
        XCTAssertFalse(collection.indexPathsForVisibleItems.contains(IndexPath(item: 21, section: 0)))

        func flickToEnd() {
            var target = CGPoint(x: 0, y: collection.contentSize.height - collection.bounds.height)
            controller.scrollViewWillEndDragging(
                collection, withVelocity: CGPoint(x: 0, y: 4), targetContentOffset: &target
            )
        }
        flickToEnd()
        XCTAssertEqual(requests, 1)
        update(count: 40)
        await Task.yield()
        XCTAssertEqual(requests, 1)
        flickToEnd()
        flickToEnd()
        XCTAssertEqual(requests, 2)
    }

    func testLongDiscussionKeepsItsPlaceWhenRepliesReturn() async throws {
        let threads = CommentThreadStore()
        let comments = try (1 ... 80).map { id -> Item in
            let data = try JSONSerialization.data(withJSONObject: [
                "id": id, "type": "comment", "by": "reader",
                "text": "Comment \(id) " + String(repeating: "Some longer text. ", count: id % 17),
                "kids": id == 1 ? Array(2 ... 41) : [],
            ])
            return try JSONDecoder().decode(Item.self, from: data)
        }
        await threads.prepare(comments)
        let first = threads.state(for: comments[0])
        first.replies = Array(comments[1 ... 40])
        first.nextOffset = 40
        first.repliesExpanded = true
        let appState = PreviewData.appState(includeSavedStories: false)
        let detail = try StoryDetail(
            item: XCTUnwrap(PreviewData.stories.first),
            initialComments: [comments[0]] + comments.dropFirst(41),
            threads: threads, loadsAutomatically: false
        ).environment(appState)
        let window = try show(UIHostingController(rootView: NavigationStack { detail }))
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        func descendants(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        let scroll = try XCTUnwrap(
            descendants(window).compactMap { $0 as? UICollectionView }
                .first { $0.accessibilityIdentifier == "discussion.list" }
        )
        XCTAssertEqual(scroll.numberOfItems(inSection: 0), 82)
        XCTAssertLessThan(scroll.visibleCells.count, 40)
        let originalHeight = scroll.contentSize.height
        func visibleText() -> [String] {
            scroll.visibleCells
                .sorted { $0.frame.minY < $1.frame.minY }
                .flatMap { descendants($0) }
                .compactMap { view in
                    guard let text = view as? UITextView, !text.isHidden,
                          text.convert(text.bounds, to: scroll).intersects(scroll.bounds)
                    else { return nil }
                    return text.text
                }
        }
        let start = -scroll.adjustedContentInset.top
        let original = visibleText()
        XCTAssertFalse(original.isEmpty)
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNotEqual(visibleText(), original)
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.bounds.height * 2), animated: false)
        try await Task.sleep(for: .milliseconds(100))
        let middle = visibleText()
        XCTAssertFalse(middle.isEmpty)
        XCTAssertNotEqual(middle, original)
        let offset = scroll.contentOffset.y
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(scroll.contentOffset.y, offset, accuracy: 1)
        XCTAssertEqual(visibleText(), middle)
        scroll.setContentOffset(CGPoint(x: 0, y: start), animated: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(visibleText(), original)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(scroll.contentOffset.y, start, accuracy: 1)
        XCTAssertEqual(visibleText(), original)
        XCTAssertTrue(first.repliesExpanded)

        // Check the actual rows as well as the offset. A changing height estimate
        // can move text under a stationary viewport.
        let step = scroll.bounds.height / 3
        var previous = original
        for index in Array(1 ... 12) + Array((0 ... 11).reversed()) {
            scroll.setContentOffset(CGPoint(x: 0, y: start + CGFloat(index) * step), animated: false)
            try await Task.sleep(for: .milliseconds(80))
            let current = visibleText()
            XCTAssertFalse(Set(current).isDisjoint(with: previous), "Lost the visible rows at step \(index)")
            previous = current
        }
        XCTAssertEqual(previous, original)
        XCTAssertEqual(scroll.contentSize.height, originalHeight, accuracy: 1)

        func tap(_ id: String) async throws {
            let button = try XCTUnwrap(
                descendants(scroll).compactMap { $0 as? UIButton }
                    .first { $0.accessibilityIdentifier == id }
            )
            button.sendActions(for: .touchUpInside)
            try await Task.sleep(for: .milliseconds(100))
        }
        try await tap("comment.save.1")
        XCTAssertTrue(appState.isSaved(comments[0]))
        try await tap("comment.replies.1")
        XCTAssertFalse(first.repliesExpanded)
        XCTAssertEqual(scroll.numberOfItems(inSection: 0), 42)
        try await tap("comment.replies.1")
        XCTAssertEqual(scroll.numberOfItems(inSection: 0), 82)
        try await tap("comment.collapse.1")
        XCTAssertTrue(first.isCollapsed)
        XCTAssertEqual(scroll.numberOfItems(inSection: 0), 42)
        try await tap("comment.collapse.1")
        XCTAssertEqual(scroll.numberOfItems(inSection: 0), 82)
        XCTAssertEqual(scroll.contentSize.height, originalHeight, accuracy: 1)
    }

    func testDiscussionResizesLongTextAndLoadsReplyPagesOnce() async throws {
        let items = try (1 ... 3).map { id -> Item in
            let data = try JSONSerialization.data(withJSONObject: [
                "id": id, "type": "comment", "by": "reader",
                "text": id == 1 ? String(repeating: "A long comment. ", count: 100) : "Reply \(id)",
                "kids": id == 1 ? [2, 3] : [],
            ])
            return try JSONDecoder().decode(Item.self, from: data)
        }
        var offsets: [Int] = []
        let store = CommentThreadStore { ids, offset in
            XCTAssertEqual(ids, [2, 3])
            offsets.append(offset)
            return CommentPage(comments: [items[offset + 1]], nextOffset: offset + 1)
        }
        await store.prepare([items[0]])
        let state = store.state(for: items[0])
        let detail = try StoryDetail(
            item: XCTUnwrap(PreviewData.stories.first), initialComments: [items[0]],
            threads: store, loadsAutomatically: false
        ).environment(PreviewData.appState())
        let window = try show(UIHostingController(rootView: NavigationStack { detail }))
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        func find(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for child in view.subviews {
                if let result = find(id, in: child) { return result }
            }
            return nil
        }
        let list = try XCTUnwrap(find("discussion.list", in: window) as? UICollectionView)
        let start = list.contentSize.height
        func tap(_ id: String) async throws {
            let button = try XCTUnwrap(find(id, in: list) as? UIButton)
            button.sendActions(for: .touchUpInside)
            try await Task.sleep(for: .milliseconds(150))
        }
        try await tap("comment.text.1")
        XCTAssertGreaterThan(list.contentSize.height, start)
        try await tap("comment.text.1")
        XCTAssertEqual(list.contentSize.height, start, accuracy: 1)
        try await tap("comment.replies.1")
        guard list.numberOfItems(inSection: 0) > 3 else {
            return XCTFail("Expanding replies did not insert the loading row")
        }
        list.scrollToItem(at: IndexPath(item: 2, section: 0), at: .bottom, animated: false)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(offsets, [0])
        XCTAssertEqual(state.replies.map(\.id), [2])
        guard list.numberOfItems(inSection: 0) == 5 else {
            return XCTFail("Expected the first reply and its pagination control")
        }
        state.replyAttempt += 1
        list.scrollToItem(at: IndexPath(item: 3, section: 0), at: .bottom, animated: false)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(offsets, [0, 1])
        XCTAssertEqual(state.replies.map(\.id), [2, 3])
        store.collapsed = true
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(list.numberOfItems(inSection: 0), 3)
        store.collapsed = false
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(list.numberOfItems(inSection: 0), 5)
        XCTAssertEqual(offsets, [0, 1])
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

        let rows = try (1 ... 30).map { rank in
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

        let anchor = IndexPath(row: 24, section: 0)
        let screenY = table.rectForRow(at: anchor).minY - table.contentOffset.y
        list.loadingPageSize = FeedRepository.pageSize
        list.pagination?.phase = .loading
        controller.update(list, appState: state)
        table.layoutIfNeeded()
        XCTAssertEqual(table.rectForRow(at: anchor).minY - table.contentOffset.y, screenY, accuracy: 1)
        list.pagination?.phase = .idle
        controller.update(list, appState: state)
        await Task.yield()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(control.endCount, initialEndCount)
    }

    func testFeedAndDiscussionScrollBehindFloatingTabs() async throws {
        let host = UIHostingController(rootView: HomeMockCanvas())
        let window = try show(host)
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let table = try XCTUnwrap(storyTable(in: host.view))
        func checkBounds(_ scroll: UIScrollView) {
            // A hidden system tab bar can reappear as a vertical rail on iPhone Duo.
            XCTAssertNil((scroll.delegate as? UIViewController)?.tabBarController)
            let frame = scroll.convert(scroll.bounds, to: window)
            XCTAssertEqual(frame.maxY, window.bounds.maxY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(scroll.adjustedContentInset.bottom, window.safeAreaInsets.bottom + 68)
        }
        checkBounds(table)
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        try await Task.sleep(for: .milliseconds(600))
        func discussion(in view: UIView) -> UICollectionView? {
            if view.accessibilityIdentifier == "discussion.list" { return view as? UICollectionView }
            return view.subviews.lazy.compactMap { discussion(in: $0) }.first
        }
        try checkBounds(XCTUnwrap(discussion(in: host.view)))
    }

    func testOpeningAnUpvotedStoryMarksItRead() async throws {
        let story = try XCTUnwrap(PreviewData.stories.first)
        let state = try AppState(defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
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

    func testLoadingRowsFillAtTheirRanksAndOnlyStoriesCanBeSelected() throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }
        let table = try XCTUnwrap(storyTable(in: controller.view))
        let state = PreviewData.appState()
        let rows = PreviewData.rows
        let first = IndexPath(row: 0, section: 0)
        let second = IndexPath(row: 1, section: 0)
        var selected: Item?
        var list = StoryList(rows: [], status: .loading) { selected = $0 }

        func update(_ list: StoryList) {
            controller.update(list, appState: state)
            controller.view.layoutIfNeeded()
            table.layoutIfNeeded()
        }

        update(list)
        XCTAssertEqual(table.numberOfRows(inSection: 0), FeedRepository.pageSize)
        XCTAssertEqual(table.cellForRow(at: first)?.accessibilityIdentifier, "storyPlaceholder.1")
        XCTAssertEqual(table.cellForRow(at: second)?.selectionStyle, UITableViewCell.SelectionStyle.none)

        list = StoryList(rows: [rows[1]], status: .loading, loadingPageSize: 3) { selected = $0 }
        update(list)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 3)
        XCTAssertEqual(table.cellForRow(at: first)?.accessibilityIdentifier, "storyPlaceholder.1")
        XCTAssertEqual(table.cellForRow(at: second)?.accessibilityIdentifier, "story.\(rows[1].id)")
        controller.tableView(table, didSelectRowAt: first)
        XCTAssertNil(selected)
        controller.tableView(table, didSelectRowAt: second)
        XCTAssertEqual(selected, rows[1].item)

        list.status = .failed("Offline")
        update(list)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 2, "Retry and the story that already loaded")
        XCTAssertEqual(table.cellForRow(at: second)?.accessibilityIdentifier, "story.\(rows[1].id)")

        update(StoryList(rows: rows, status: .loading) { _ in })
        XCTAssertEqual(table.numberOfRows(inSection: 0), rows.count)
        XCTAssertEqual(table.cellForRow(at: first)?.accessibilityIdentifier, "story.\(rows[0].id)")
        update(StoryList(rows: rows) { _ in })
        XCTAssertEqual(table.numberOfRows(inSection: 0), rows.count)
    }

    func testPaginationKeepsFilteredRowsAndFillsOnlyTheNextRanks() throws {
        let controller = StoryListViewController()
        let window = try show(controller)
        defer { window.isHidden = true }
        let table = try XCTUnwrap(storyTable(in: controller.view))
        let state = PreviewData.appState()
        let previous = StoryRow(rank: 25, item: PreviewData.stories[0])
        let arriving = StoryRow(rank: 32, item: PreviewData.stories[1])
        var selected: Item?
        var page = StoryList.Pagination(
            trigger: .automatic(revision: UUID(), position: 30, prefetchDistance: 6),
            phase: .loading, loadMore: { XCTFail("Page already in flight") }
        )
        func update(_ rows: [StoryRow]) {
            let list = StoryList(rows: rows, loadingPageSize: 2, pagination: page) { selected = $0 }
            controller.update(list, appState: state)
            controller.view.layoutIfNeeded()
            table.layoutIfNeeded()
        }
        let first = IndexPath(row: 0, section: 0)
        let pending = IndexPath(row: 1, section: 0)
        let ready = IndexPath(row: 2, section: 0)
        update([previous])
        XCTAssertEqual(table.numberOfRows(inSection: 0), 4)
        XCTAssertEqual(table.cellForRow(at: pending)?.accessibilityIdentifier, "storyPlaceholder.31")
        XCTAssertEqual(table.cellForRow(at: ready)?.accessibilityIdentifier, "storyPlaceholder.32")
        update([previous, arriving])
        XCTAssertEqual(table.cellForRow(at: first)?.accessibilityIdentifier, "story.\(previous.id)")
        XCTAssertEqual(table.cellForRow(at: ready)?.accessibilityIdentifier, "story.\(arriving.id)")
        controller.tableView(table, didSelectRowAt: pending)
        XCTAssertNil(selected)
        controller.tableView(table, didSelectRowAt: ready)
        XCTAssertEqual(selected, arriving.item)

        page.phase = .failed("Offline")
        update([previous, arriving])
        XCTAssertEqual(table.numberOfRows(inSection: 0), 3)
        XCTAssertEqual(table.cellForRow(at: pending)?.accessibilityIdentifier, "story.\(arriving.id)")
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
        let state = try AppState(defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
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

@MainActor
final class StoryFeedStateTests: XCTestCase {
    func testInitialLoadPreservesRankAndPartialResultsOnFailure() {
        var feed = StoryFeedState(page: FeedPage(), phase: .loading)
        let rows = PreviewData.rows
        feed.receive(rows[2], count: 3)
        feed.receive(rows[0], count: 3)

        XCTAssertEqual(feed.rows, [rows[0], rows[2]])
        XCTAssertEqual(feed.loadingPageSize, 3)
        XCTAssertNil(feed.beginPagination())

        feed.fail("Offline")
        XCTAssertEqual(feed.phase, .failed("Offline"))
        XCTAssertEqual(feed.rows, [rows[0], rows[2]])
        XCTAssertEqual(feed.loadingPageSize, 0)
        XCTAssertNil(feed.beginPagination())
    }

    func testRefreshKeepsCachedPageAndBlocksPaginationUntilFinished() {
        let items = Array(PreviewData.stories.prefix(3))
        let page = FeedPage(ids: items.map(\.id), items: [items[0]], nextOffset: 1)
        var feed = StoryFeedState(page: page, phase: .loading)
        feed.receive(StoryRow(rank: 1, item: items[1]), count: 3)
        XCTAssertEqual(feed.rows, page.rows)
        XCTAssertNil(feed.beginPagination())

        feed.fail("Offline")
        XCTAssertEqual(feed.phase, .failed("Offline"))
        XCTAssertEqual(feed.rows, page.rows)
        XCTAssertEqual(feed.beginPagination()?.nextOffset, 1)
    }

    func testPaginationRetryReusesSlotsAndPreventsDuplicateLoads() {
        let items = PreviewData.stories
        // The second ID was consumed but produced no visible row.
        let ids = [items[0].id, 999, items[1].id, items[2].id]
        let page = FeedPage(ids: ids, items: [items[0]], nextOffset: 2)
        var feed = StoryFeedState(page: page)
        XCTAssertEqual(feed.beginPagination()?.nextOffset, 2)
        XCTAssertEqual(feed.loadingPageSize, 2)
        XCTAssertNil(feed.beginPagination())
        let last = StoryRow(rank: 4, item: items[2])
        feed.receive(last, count: 2)
        feed.fail("Offline")
        XCTAssertEqual(feed.phase, .paginationFailed("Offline"))
        XCTAssertEqual(feed.rows, page.rows + [last])
        XCTAssertEqual(feed.loadingPageSize, 0)

        XCTAssertEqual(feed.beginPagination()?.nextOffset, 2)
        XCTAssertEqual(feed.loadingPageSize, 2)
        let third = StoryRow(rank: 3, item: items[1])
        feed.receive(third, count: 2)
        XCTAssertEqual(feed.rows, page.rows + [third, last])

        feed = StoryFeedState(page: FeedPage(ids: ids, items: items, nextOffset: ids.count))
        XCTAssertEqual(feed.rows, page.rows + [third, last])
        XCTAssertEqual(feed.loadingPageSize, 0)
        XCTAssertNil(feed.beginPagination())
    }
}
