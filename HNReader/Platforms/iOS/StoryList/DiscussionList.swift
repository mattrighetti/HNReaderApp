import SwiftUI
import UIKit

struct DiscussionList: UIViewControllerRepresentable {
    // Capture values while SwiftUI is tracking reads. Two snapshots can refer to
    // the same mutable row, so comparing the model references misses edits.
    struct Entry {
        let row: DiscussionRow
        let saved: Bool
        let collapsed: Bool
        let expanded: Bool
        let textExpanded: Bool
        let replyCount: Int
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
            text = row.state.attributedText
            error = row.state.errorMessage
        }

        func matches(_ other: Entry) -> Bool {
            saved == other.saved && collapsed == other.collapsed && expanded == other.expanded
                && textExpanded == other.textExpanded && replyCount == other.replyCount
                && text === other.text && row.lines == other.row.lines && row.replyingTo == other.row.replyingTo
                && error == other.error
        }
    }

    let rows: [Entry]
    let threads: CommentThreadStore
    let story: Item
    let appState: AppState
    let header: AnyView
    let footer: AnyView
    let showProfile: (String) -> Void
    let exportImage: (CommentImageSnapshot) -> Void

    func makeUIViewController(context: Context) -> DiscussionListController {
        DiscussionListController()
    }

    func updateUIViewController(_ controller: DiscussionListController, context: Context) {
        controller.update(self)
    }
}

final class DiscussionListController: UIViewController, UICollectionViewDelegateFlowLayout {
    private enum ID: Hashable {
        case header
        case row(DiscussionRow.ID)
        case footer
    }

    private let layout = UICollectionViewFlowLayout()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private lazy var source = UICollectionViewDiffableDataSource<Int, ID>(
        collectionView: collection
    ) { [weak self] collection, path, id in
        self?.cell(in: collection, path: path, id: id)
    }
    private var list: DiscussionList?
    private var entries: [DiscussionRow.ID: DiscussionList.Entry] = [:]
    private var heights: [DiscussionRow.ID: CGFloat] = [:]
    private let measuringText = TextKitCommentText.makeTextView()
    private var measuredWidth: CGFloat = 0

    // There is only one of each. Keep the same hosts for measurement and display
    // so the story HTML, selection, and loading controls survive cell reuse.
    private let header = UIHostingController(rootView: AnyView(EmptyView()))
    private let footer = UIHostingController(rootView: AnyView(EmptyView()))

    override func viewDidLoad() {
        super.viewDidLoad()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection.backgroundColor = .clear
        collection.alwaysBounceVertical = true
        collection.delegate = self
        collection.accessibilityIdentifier = "discussion.list"
        collection.register(DiscussionCommentCell.self, forCellWithReuseIdentifier: "comment")
        for kind in ["header", "footer", "more"] {
            collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: kind)
        }
        collection.translatesAutoresizingMaskIntoConstraints = false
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
            controller.heights.removeAll()
            controller.layout.invalidateLayout()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = collection.bounds.width
        guard width > 0, measuredWidth != width else { return }
        measuredWidth = width
        heights.removeAll()
        let margin = max(8, (width - 776) / 2)
        layout.sectionInset = UIEdgeInsets(top: 16, left: margin, bottom: 56, right: margin)
        layout.invalidateLayout()
    }

    func update(_ next: DiscussionList) {
        loadViewIfNeeded()
        let previous = entries
        let changedStory = list?.story != next.story
        list = next
        header.rootView = AnyView(
            next.header.environment(next.appState)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { [weak self] _ in
                    self?.layout.invalidateLayout()
                })
        footer.rootView = AnyView(next.footer.environment(next.appState))
        entries = Dictionary(uniqueKeysWithValues: next.rows.map { ($0.row.id, $0) })
        var snapshot = NSDiffableDataSourceSnapshot<Int, ID>()
        snapshot.appendSections([0])
        snapshot.appendItems([.header] + next.rows.map { .row($0.row.id) } + [.footer])
        var changed: [ID] = []
        for entry in next.rows {
            let id = entry.row.id
            guard let old = previous[id] else { continue }
            if changedStory || !entry.matches(old) {
                heights[id] = nil
                changed.append(.row(id))
            }
        }
        heights = heights.filter { entries[$0.key] != nil }
        snapshot.reconfigureItems(changed)
        if !changed.isEmpty || source.snapshot().itemIdentifiers != snapshot.itemIdentifiers {
            source.apply(snapshot, animatingDifferences: false)
        }
        layout.invalidateLayout()
    }

    private func cell(in collection: UICollectionView, path: IndexPath, id: ID)
        -> UICollectionViewCell?
    {
        guard let list else { return nil }
        switch id {
        case .header, .footer:
            let host = id == .header ? header : footer
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: id == .header ? "header" : "footer", for: path)
            host.view.frame = cell.contentView.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cell.contentView.addSubview(host.view)
            return cell
        case .row(let key):
            guard let entry = entries[key] else { return nil }
            if entry.row.isFooter {
                let cell = collection.dequeueReusableCell(withReuseIdentifier: "more", for: path)
                cell.contentConfiguration = UIHostingConfiguration {
                    DiscussionCell(
                        row: entry.row, threads: list.threads,
                        storyAuthor: list.story.by, storyTitle: list.story.title
                    ).id(entry.row.id).environment(list.appState)
                }.margins(.all, 0)
                return cell
            }
            let cell =
                collection.dequeueReusableCell(
                    withReuseIdentifier: "comment", for: path) as! DiscussionCommentCell
            cell.configure(
                entry, storyAuthor: list.story.by, appState: list.appState,
                showProfile: list.showProfile)
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let width = max(
            1, collectionView.bounds.width - layout.sectionInset.left - layout.sectionInset.right)
        guard let id = source.itemIdentifier(for: indexPath) else {
            return CGSize(width: width, height: 1)
        }
        let height: CGFloat
        switch id {
        case .header, .footer:
            let host = id == .header ? header : footer
            height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        case .row(let key):
            if let cached = heights[key] {
                height = cached
            } else if let entry = entries[key] {
                height = DiscussionCommentCell.height(for: entry, width: width, using: measuringText)
                heights[key] = height
            } else {
                height = 1
            }
        }
        return CGSize(width: width, height: max(1, ceil(height)))
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard case .row(let key) = source.itemIdentifier(for: indexPath),
            let row = entries[key]?.row, !row.isFooter, let list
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
                    title: "Reply on Hacker News", image: UIImage(systemName: "arrowshape.turn.up.left")
                ) { _ in
                    UIApplication.shared.open(url)
                },
                UIAction(title: "Share Comment", image: UIImage(systemName: "square.and.arrow.up")) {
                    [weak self] _ in
                    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    sheet.popoverPresentationController?.sourceView = collectionView
                    sheet.popoverPresentationController?.sourceRect =
                        collectionView.layoutAttributesForItem(at: indexPath)?.frame ?? collectionView.bounds
                    self?.present(sheet, animated: true)
                },
            ]
            if CommentImageSnapshot.canExport(item) {
                let export = UIAction(title: "Share as Image…", image: UIImage(systemName: "photo")) { _ in
                    list.exportImage(CommentImageSnapshot(item: item, articleTitle: list.story.title))
                }
                export.accessibilityIdentifier = "comment.image.export.\(item.id)"
                actions.append(export)
            }
            actions.append(
                UIAction(title: "Copy Comment Link", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.url = url
                })
            actions.append(
                UIAction(
                    title: row.state.isCollapsed ? "Expand Comment" : "Collapse Comment",
                    image: UIImage(systemName: row.state.isCollapsed ? "plus" : "minus")
                ) { _ in
                    row.state.isCollapsed.toggle()
                })
            return UIMenu(children: actions)
        })
    }
}
