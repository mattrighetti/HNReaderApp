import SwiftUI
import UIKit

/// Bridges StoryDetail to UIKit. SwiftUI owns the discussion state and navigation.
/// The collection view owns scrolling, cell reuse and row measurement.
struct DiscussionList: UIViewControllerRepresentable {
    /// Capture display values while SwiftUI tracks reads. Successive entries can
    /// share a mutable row, so comparing their state references would miss edits.
    struct Entry {
        let row: DiscussionRow
        let saved: Bool

        let collapsed: Bool
        let expanded: Bool
        let textExpanded: Bool

        let replyCount: Int
        let loadingReplies: Bool
        let text: NSAttributedString
        let error: String?

        @MainActor
        init(_ row: DiscussionRow, saved: Bool) {
            self.row = row
            self.saved = saved

            collapsed = row.state.isCollapsed
            expanded = row.state.repliesExpanded
            textExpanded = row.state.textExpanded

            replyCount = row.replyCount
            loadingReplies = row.isFooter && row.state.showsReplyPlaceholder
            text = row.state.attributedText
            error = row.state.errorMessage
        }

        /// The formatter replaces the attributed string when the HTML changes.
        /// Identity lets us skip a full text comparison on every update.
        func matches(_ other: Entry) -> Bool {
            saved == other.saved
                && collapsed == other.collapsed
                && expanded == other.expanded
                && textExpanded == other.textExpanded
                && replyCount == other.replyCount
                && loadingReplies == other.loadingReplies
                && text === other.text
                && row.lines == other.row.lines
                && row.replyingTo == other.row.replyingTo
                && error == other.error
        }
    }

    // A nil entry reserves the position of a comment still being prepared.
    let rows: [Entry?]
    let threads: CommentThreadStore
    let story: Item
    let appState: AppState

    let header: AnyView
    let footer: AnyView
    var loadMore: (() -> Void)?

    let showProfile: (String) -> Void
    let exportImage: (CommentImageSnapshot) -> Void

    func makeUIViewController(context _: Context) -> DiscussionListController {
        DiscussionListController()
    }

    func updateUIViewController(_ controller: DiscussionListController, context: Context) {
        controller.additionalSafeAreaInsets.bottom = context.environment.readerTabBarInset
        controller.update(self)
    }
}

/// Remeasure on width changes so flow layout never packs two phone-width
/// rows side by side when the display unfolds.
private final class DiscussionFlowLayout: UICollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.width != collectionView?.bounds.width
            || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }

    override func invalidationContext(
        forBoundsChange newBounds: CGRect
    ) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if newBounds.width != collectionView?.bounds.width,
           let flow = context as? UICollectionViewFlowLayoutInvalidationContext
        {
            flow.invalidateFlowLayoutDelegateMetrics = true
            flow.invalidateFlowLayoutAttributes = true
        }
        return context
    }
}

/// One collection section holds the story header, comments in reading order
/// and the retry footer.
final class DiscussionListController: UIViewController, UICollectionViewDelegateFlowLayout {
    /// Each thread's "More replies" control has its own row ID. The footer
    /// below belongs to the entire discussion.
    private enum ID: Hashable {
        case header
        case row(DiscussionRow.ID)
        case placeholder(Int)
        case footer
    }

    private let layout: UICollectionViewFlowLayout = {
        let layout = DiscussionFlowLayout()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        return layout
    }()

    private lazy var collection: UICollectionView = {
        let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.translatesAutoresizingMaskIntoConstraints = false
        collection.backgroundColor = .clear
        collection.alwaysBounceVertical = true
        collection.showsVerticalScrollIndicator = false
        collection.showsHorizontalScrollIndicator = false
        collection.delegate = self
        collection.accessibilityIdentifier = "discussion.list"

        collection.register(DiscussionCommentCell.self, forCellWithReuseIdentifier: "comment")

        for kind in ["header", "footer", "more", "placeholder"] {
            collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: kind)
        }

        return collection
    }()

    private lazy var source = UICollectionViewDiffableDataSource<Int, ID>(
        collectionView: collection
    ) { [weak self] collection, path, id in
        self?.cell(in: collection, path: path, id: id)
    }

    private var list: DiscussionList?
    private var paginationCheckScheduled = false
    private var entries: [DiscussionRow.ID: DiscussionList.Entry] = [:]
    private var revealing: Set<DiscussionRow.ID> = []

    // Expanding a thread shifts index paths. Cache the last measured size by stable ID.
    private var sizes: [DiscussionRow.ID: CGSize] = [:]
    private let measuringText = TextKitCommentText.makeTextView()

    // Measure and display the same hosted views so the story HTML and
    // loading controls survive cell reuse.
    private let header = UIHostingController(rootView: AnyView(EmptyView()))
    private let footer = UIHostingController(rootView: AnyView(EmptyView()))

    // MARK: - Collection setup

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(collection)

        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: view.topAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
        ])

        for host in [header, footer] {
            addChild(host)
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.didMove(toParent: self)
        }

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (controller: DiscussionListController, _: UITraitCollection) in
            controller.sizes.removeAll()
            controller.layout.invalidateLayout()
        }
    }

    // MARK: - Discussion updates

    func update(_ next: DiscussionList) {
        loadViewIfNeeded()

        let previous = entries
        let replacingPlaceholders = list?.rows.contains { $0 == nil || $0?.loadingReplies == true } == true
        let changedStory = list?.story != next.story
        list = next

        // The story's HTML can finish rendering after the first layout pass.
        // Let the header request a new measurement when its height changes.
        header.rootView = AnyView(
            next.header.environment(next.appState)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { [weak self] _ in
                    self?.layout.invalidateLayout()
                }
        )

        footer.rootView = AnyView(next.footer.environment(next.appState))

        // The snapshot sets the order. The cell provider reads the latest
        // entry for each ID, including rows whose position stayed the same.
        let ready = next.rows.compactMap { $0 }
        entries = Dictionary(uniqueKeysWithValues: ready.map { ($0.row.id, $0) })

        var snapshot = NSDiffableDataSourceSnapshot<Int, ID>()
        snapshot.appendSections([0])
        snapshot.appendItems([.header])
        snapshot.appendItems(
            next.rows.enumerated().map { index, entry in
                entry.map { .row($0.row.id) } ?? .placeholder(index)
            }
        )
        snapshot.appendItems([.footer])

        // UIKit handles insertions and removals. Existing IDs need an explicit
        // update when their content changes, for example after "Read more".
        var changed: [ID] = []
        revealing.removeAll()

        for entry in ready {
            let id = entry.row.id
            guard let old = previous[id] else {
                if replacingPlaceholders, !entry.row.isFooter { revealing.insert(id) }
                continue
            }

            if changedStory || !entry.matches(old) {
                sizes[id] = nil
                changed.append(.row(id))
            }
        }

        sizes = sizes.filter { entries[$0.key] != nil }
        snapshot.reconfigureItems(changed)

        if !changed.isEmpty || source.snapshot().itemIdentifiers != snapshot.itemIdentifiers {
            source.apply(snapshot, animatingDifferences: false)
        }

        // The hosted header or footer may have changed size even with identical row IDs.
        layout.invalidateLayout()
        // A short page can finish loading without displaying any new cells.
        schedulePaginationCheck()
    }

    // MARK: - Cell reuse

    private func cell(
        in collection: UICollectionView,
        path: IndexPath,
        id: ID
    ) -> UICollectionViewCell? {
        guard let list else { return nil }

        switch id {
        case .header, .footer:
            let host = id == .header ? header : footer
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: id == .header ? "header" : "footer",
                for: path
            )

            host.view.frame = cell.contentView.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cell.contentView.addSubview(host.view)

            return cell

        case let .placeholder(index):
            let cell = collection.dequeueReusableCell(withReuseIdentifier: "placeholder", for: path)
            let first = index == list.rows.firstIndex(where: { $0 == nil })
            cell.accessibilityIdentifier = "commentPlaceholder.\(index)"
            cell.contentConfiguration = UIHostingConfiguration {
                CommentPlaceholder(index: index, label: first ? "Loading comments" : nil)
            }
            .margins(.all, 0)
            return cell

        case let .row(key):
            guard let entry = entries[key] else { return nil }

            // SwiftUI runs the reply-loading task. Give it the row ID so a
            // reused footer starts with the correct parent and pagination state.
            if entry.row.isFooter {
                let cell = collection.dequeueReusableCell(withReuseIdentifier: "more", for: path)

                cell.contentConfiguration = UIHostingConfiguration {
                    DiscussionCell(
                        row: entry.row,
                        threads: list.threads,
                        storyAuthor: list.story.by,
                        storyTitle: list.story.title
                    )
                    .id(entry.row.id)
                    .environment(list.appState)
                }
                .margins(.all, 0)

                return cell
            }

            let cell =
                collection.dequeueReusableCell(
                    withReuseIdentifier: "comment",
                    for: path
                ) as! DiscussionCommentCell

            cell.configure(
                entry,
                storyAuthor: list.story.by,
                appState: list.appState,
                showProfile: list.showProfile
            )

            return cell
        }
    }

    func collectionView(
        _: UICollectionView, willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if case let .row(id) = source.itemIdentifier(for: indexPath), revealing.remove(id) != nil {
            cell.contentView.revealFromPlaceholder()
        }
        schedulePaginationCheck()
    }

    // MARK: - Top-level comment pagination

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        schedulePaginationCheck()
    }

    private func schedulePaginationCheck() {
        // Defer SwiftUI state changes until the snapshot update has finished.
        guard list?.loadMore != nil, !paginationCheckScheduled else { return }
        paginationCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            paginationCheckScheduled = false
            prefetchComments(at: collection.contentOffset)
        }
    }

    func scrollViewWillEndDragging(
        _: UIScrollView, withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        guard velocity.y > 0 else { return }
        prefetchComments(at: targetContentOffset.pointee)
    }

    private func prefetchComments(at offset: CGPoint) {
        guard viewIfLoaded?.window != nil, let loadMore = list?.loadMore,
              let footer = source.indexPath(for: .footer)
        else { return }

        // Count displayed rows so expanded replies move the trigger down with the footer.
        let start = IndexPath(item: max(1, footer.item - 6), section: footer.section)
        let bottom = offset.y + collection.bounds.height
        guard let frame = collection.layoutAttributesForItem(at: start)?.frame,
              bottom >= frame.minY
        else { return }

        // A fast swipe and willDisplay can both request the same page before SwiftUI updates.
        list?.loadMore = nil
        loadMore()
    }

    // MARK: - Single-column sizing

    /// The header's two 8-point insets leave a 760-point text column on wide screens.
    private func rowMargin(for width: CGFloat) -> CGFloat {
        max(8, (width - 776) / 2)
    }

    func collectionView(
        _ collectionView: UICollectionView, layout _: UICollectionViewLayout,
        insetForSectionAt _: Int
    ) -> UIEdgeInsets {
        let margin = rowMargin(for: collectionView.bounds.width)
        return UIEdgeInsets(top: 16, left: margin, bottom: 16, right: margin)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout _: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let available = collectionView.bounds.width
        let width = max(1, available - 2 * rowMargin(for: available))

        guard let id = source.itemIdentifier(for: indexPath) else {
            return CGSize(width: width, height: 1)
        }

        let height: CGFloat

        switch id {
        case .header, .footer:
            let host = id == .header ? header : footer
            height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height

        case let .placeholder(index):
            height = CommentPlaceholder.height(at: index)

        case let .row(key):
            if let cached = sizes[key], cached.width == width {
                height = cached.height
            } else if let entry = entries[key] {
                height = DiscussionCommentCell.height(for: entry, width: width, using: measuringText)
                sizes[key] = CGSize(width: width, height: height)
            } else {
                height = 1
            }
        }

        return CGSize(width: width, height: max(1, ceil(height)))
    }

    // MARK: - Comment context menu

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point _: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard case let .row(key) = source.itemIdentifier(for: indexPath),
              let row = entries[key]?.row,
              !row.isFooter,
              let list
        else { return nil }

        let item = row.item
        let url = item.discussionURL

        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            let saved = list.appState.isSaved(item)

            var actions = [
                UIAction(
                    title: saved ? "Remove Comment from Saved" : "Save Comment",
                    image: UIImage(systemName: saved ? "bookmark.fill" : "bookmark")
                ) { _ in
                    list.appState.toggleSaved(item)
                },

                UIAction(
                    title: "Reply",
                    image: UIImage(systemName: "arrowshape.turn.up.left")
                ) { _ in
                    UIApplication.shared.open(url)
                },

                UIAction(title: "Share Comment", image: UIImage(systemName: "square.and.arrow.up")) {
                    [weak self] _ in
                    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    if list.appState.appearance != .system {
                        sheet.overrideUserInterfaceStyle = collectionView.traitCollection.userInterfaceStyle
                    }

                    // On iPad the share sheet needs an anchor in the collection view.
                    sheet.popoverPresentationController?.sourceView = collectionView
                    sheet.popoverPresentationController?.sourceRect =
                        collectionView.layoutAttributesForItem(at: indexPath)?.frame ?? collectionView.bounds

                    self?.present(sheet, animated: true)
                },
            ]

            if CommentImageSnapshot.canExport(item) {
                let export = UIAction(title: "Share as Image", image: UIImage(systemName: "photo")) { _ in
                    list.exportImage(CommentImageSnapshot(item: item, articleTitle: list.story.title))
                }

                export.accessibilityIdentifier = "comment.image.export.\(item.id)"
                actions.append(export)
            }

            actions.append(
                UIAction(title: "Copy Comment Link", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.url = url
                }
            )

            actions.append(
                UIAction(
                    title: row.state.isCollapsed ? "Expand Comment" : "Collapse Comment",
                    image: UIImage(systemName: row.state.isCollapsed ? "plus" : "minus")
                ) { _ in
                    row.state.isCollapsed.toggle()
                }
            )

            return UIMenu(children: actions)
        })
    }
}
