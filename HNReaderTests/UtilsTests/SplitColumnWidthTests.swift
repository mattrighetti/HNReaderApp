@testable import HNReader
import SwiftUI
import XCTest

final class SplitColumnWidthTests: XCTestCase {
    @MainActor
    func testStoryColumnResistsDividerDraggingAndWindowResizing() async throws {
        let suite = "HNReaderTests.SplitWidth.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(defaults: defaults)

        let host = NSHostingController(
            rootView: HomeView(initialSelection: .saved)
                .environment(state)
                .frame(minWidth: 864, minHeight: 600)
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1600, height: 800),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = host

        defer { window.close() }
        window.setContentSize(NSSize(width: 1600, height: 800))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(200))

        // NavigationSplitView owns the sidebar. Its detail contains the HSplitView
        // with the story list and the selected discussion.
        let navigation = try XCTUnwrap(Self.splitController(in: host.view))
        let sidebar = try XCTUnwrap(navigation.splitViewItems.first { $0.behavior == .sidebar })
        let detail = try XCTUnwrap(navigation.splitViewItems.last)
        let controller = try XCTUnwrap(Self.splitController(in: detail.viewController.view))
        let pane = try XCTUnwrap(controller.splitViewItems.first)
        let split = controller.splitView

        XCTAssertFalse(pane.canCollapse)
        XCTAssertFalse(pane.canCollapseFromWindowResize)
        XCTAssertFalse(controller.splitView(split, canCollapseSubview: pane.viewController.view))
        XCTAssertGreaterThanOrEqual(Self.usableWidth(of: pane), 311.5)

        // Move the right divider far enough left to reproduce the clipped rows.
        let left = pane.viewController.view.frame.minX
        split.setPosition(left + 140, ofDividerAt: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(Self.usableWidth(of: pane), 312, accuracy: 0.5)

        window.setContentSize(NSSize(width: 864, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertGreaterThanOrEqual(Self.usableWidth(of: pane), 311.5)
        XCTAssertFalse(pane.isCollapsed)

        sidebar.isCollapsed = true
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertGreaterThanOrEqual(Self.usableWidth(of: pane), 311.5)

        sidebar.isCollapsed = false
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertGreaterThanOrEqual(Self.usableWidth(of: pane), 311.5)
    }

    @MainActor
    private static func usableWidth(of pane: NSSplitViewItem) -> CGFloat {
        let view = pane.viewController.view

        return view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
    }

    @MainActor
    private static func splitController(in view: NSView) -> NSSplitViewController? {
        if let split = view as? NSSplitView, let controller = split.delegate as? NSSplitViewController {
            return controller
        }
        for child in view.subviews {
            if let match = splitController(in: child) { return match }
        }
        return nil
    }
}
