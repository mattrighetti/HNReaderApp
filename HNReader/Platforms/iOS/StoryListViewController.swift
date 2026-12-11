import SwiftUI
import UIKit

/// The iOS list's two content layouts share a table and loading behavior.
enum StoryListRow: Identifiable, Equatable {
    case story(StoryRow)
    case comment(Item)

    init(_ row: StoryRow) {
        self = row.item.type == .comment ? .comment(row.item) : .story(row)
    }

    var id: Int { item.id }

    var item: Item {
        switch self {
        case .story(let row): row.item
        case .comment(let item): item
        }
    }
}

struct StoryListPresentation {
    let rows: [StoryListRow]
    let appState: AppState
    let isLoading: Bool
    let errorMessage: String?
    let paginationError: String?
    let hasMore: Bool
    let isLoadingMore: Bool
    let emptyTitle: String
    let emptyMessage: String
    let emptySymbol: String
    let allowsRefresh: Bool
    let paginationKey: StoryPaginationKey
}

struct StoryPaginationKey: Equatable {
    let revision: UUID
    let nextOffset: Int
}

struct StoryListActions {
    let onSelect: (Item) -> Void
    let onRefresh: () -> Void
    let onLoadMore: () -> Void
}

struct IOSStoryTable: UIViewControllerRepresentable {
    let presentation: StoryListPresentation
    let actions: StoryListActions

    func makeUIViewController(context: Context) -> StoryListViewController {
        StoryListViewController()
    }

    func updateUIViewController(_ controller: StoryListViewController, context: Context) {
        controller.update(presentation: presentation, actions: actions)
    }
}

@MainActor
final class StoryListViewController: UIViewController, UITableViewDelegate {
    private enum RowID: Hashable {
        case story(Int)
        case comment(Int)
        case status
        case pagination

        init(_ row: StoryListRow) {
            switch row {
            case .story: self = .story(row.id)
            case .comment: self = .comment(row.id)
            }
        }

        var itemID: Int? {
            switch self {
            case .story(let id), .comment(let id): id
            case .status, .pagination: nil
            }
        }

        var reuseIdentifier: String {
            switch self {
            case .story:
                return "story-cell"
            case .comment:
                return "comment-cell"
            case .status:
                return "status-cell"
            case .pagination:
                return "pagination-cell"
            }
        }
    }

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.backgroundColor = .systemBackground
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 88
        tableView.alwaysBounceVertical = true
        tableView.separatorColor = .clear
        return tableView
    }()

    private lazy var dataSource = makeDataSource()

    private var model: StoryListPresentation?
    private var rowsByID: [Int: StoryListRow] = [:]
    private var refreshControl: UIRefreshControl?
    private var actions: StoryListActions?
    private var requestedPage: StoryPaginationKey?

    private struct RowMeasurement {
        let width: CGFloat
        let contentSizeCategory: UIContentSizeCategory
        let height: CGFloat
    }
    private var rowMeasurements: [Int: RowMeasurement] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground
        configureTableView()
        configureDataSource()
    }

    private func configureTableView() {
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func configureDataSource() {
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "story-cell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "comment-cell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "status-cell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "pagination-cell")

        _ = dataSource
    }

    private func makeDataSource() -> UITableViewDiffableDataSource<Int, RowID> {
        UITableViewDiffableDataSource<Int, RowID>(tableView: tableView) {
            [weak self] table, indexPath, id in
            guard let self, let model = self.model else { return UITableViewCell() }

            let cell = table.dequeueReusableCell(withIdentifier: id.reuseIdentifier, for: indexPath)
            cell.selectionStyle = id.itemID == nil ? .none : .default
            cell.accessibilityIdentifier = switch id {
            case .story(let itemID): "story.\(itemID)"
            case .comment(let itemID): "savedComment.\(itemID)"
            case .status, .pagination: nil
            }

            switch id {
            case .story(let itemID), .comment(let itemID):
                guard let row = self.rowsByID[itemID] else { return cell }
                cell.contentConfiguration = UIHostingConfiguration {
                    StoryTableRow(row: row)
                        .environment(model.appState)
                }.margins(.all, 0)
            case .status:
                cell.contentConfiguration = UIHostingConfiguration {
                    self.statusView(for: model)
                        .frame(maxWidth: .infinity, minHeight: 80)
                        .padding(24)
                }.margins(.all, 0)
            case .pagination:
                cell.contentConfiguration = UIHostingConfiguration {
                    self.paginationView(for: model)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }.margins(.all, 0)
            }

            return cell
        }
    }

    func update(presentation model: StoryListPresentation, actions: StoryListActions) {
        loadViewIfNeeded()

        let previous = self.model
        let previousRows = rowsByID

        self.model = model
        self.actions = actions
        rowsByID = Dictionary(uniqueKeysWithValues: model.rows.map { ($0.id, $0) })

        updateRefreshControl(for: model)
        applySnapshot(for: model, previous: previous, previousRows: previousRows)
    }

    private func updateRefreshControl(for model: StoryListPresentation) {
        if model.allowsRefresh {
            if refreshControl == nil {
                let control = UIRefreshControl()
                control.addTarget(self, action: #selector(refresh), for: .valueChanged)
                refreshControl = control
                tableView.refreshControl = control
            }
        } else {
            tableView.refreshControl = nil
            refreshControl = nil
        }

        if !model.isLoading { refreshControl?.endRefreshing() }
    }

    private func applySnapshot(
        for model: StoryListPresentation,
        previous: StoryListPresentation?,
        previousRows: [Int: StoryListRow]
    ) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, RowID>()
        snapshot.appendSections([0])
        if model.errorMessage != nil || model.rows.isEmpty {
            snapshot.appendItems([.status])
        }
        snapshot.appendItems(model.rows.map(RowID.init))
        if model.hasMore { snapshot.appendItems([.pagination]) }

        // Hosted rows observe saved/read state themselves; only changed content needs reconfiguration.
        let current = dataSource.snapshot()
        let existing = Set(current.itemIdentifiers)
        let changed = snapshot.itemIdentifiers.filter { id in
            guard existing.contains(id) else { return false }
            switch id {
            case .story(let itemID), .comment(let itemID):
                return previousRows[itemID] != rowsByID[itemID]
            case .status:
                return previous?.isLoading != model.isLoading
                    || previous?.errorMessage != model.errorMessage
                    || previous?.emptyTitle != model.emptyTitle
                    || previous?.emptyMessage != model.emptyMessage
            case .pagination:
                return previous?.isLoadingMore != model.isLoadingMore
                    || previous?.paginationError != model.paginationError
            }
        }

        guard current.itemIdentifiers != snapshot.itemIdentifiers || !changed.isEmpty else {
            schedulePaginationCheck()
            return
        }
        snapshot.reconfigureItems(changed)
        for id in changed {
            if let itemID = id.itemID { rowMeasurements[itemID] = nil }
        }
        for id in current.itemIdentifiers where !snapshot.itemIdentifiers.contains(id) {
            if let itemID = id.itemID { rowMeasurements[itemID] = nil }
        }
        rowMeasurements = rowMeasurements.filter { rowsByID[$0.key] != nil }

        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.schedulePaginationCheck()
        }
    }

    @objc private func refresh() { actions?.onRefresh() }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let id = dataSource.itemIdentifier(for: indexPath)?.itemID,
            let item = rowsByID[id]?.item
        else { return }

        actions?.onSelect(item)
    }

    func tableView(
        _ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath
    ) {
        schedulePaginationCheck()
    }

    func tableView(
        _ tableView: UITableView, didEndDisplaying cell: UITableViewCell,
        forRowAt indexPath: IndexPath
    ) {
        guard let identifier = cell.accessibilityIdentifier,
            let itemID = identifier.split(separator: ".").last.flatMap({ Int($0) }),
            identifier.hasPrefix("story.") || identifier.hasPrefix("savedComment."),
            rowsByID[itemID] != nil
        else { return }

        rowMeasurements[itemID] = RowMeasurement(
            width: cell.bounds.width,
            contentSizeCategory: cell.traitCollection.preferredContentSizeCategory,
            height: cell.bounds.height
        )
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath)
        -> CGFloat
    {
        guard let id = dataSource.itemIdentifier(for: indexPath)?.itemID else { return 60 }
        guard let measurement = rowMeasurements[id],
            measurement.width == tableView.bounds.width,
            measurement.contentSizeCategory == traitCollection.preferredContentSizeCategory
        else { return 88 }
        return measurement.height
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        requestedPage = nil
        schedulePaginationCheck()
    }

    private func schedulePaginationCheck() {
        // Avoid changing SwiftUI state synchronously during a representable update.
        DispatchQueue.main.async { [weak self] in self?.loadNextVisiblePage() }
    }

    private func loadNextVisiblePage() {
        guard viewIfLoaded?.window != nil, let model,
            model.hasMore, !model.isLoading, !model.isLoadingMore,
            model.paginationError == nil,
            requestedPage != model.paginationKey,
            let indexPath = dataSource.indexPath(for: .pagination),
            tableView.indexPathsForVisibleRows?.contains(indexPath) == true
        else { return }
        requestedPage = model.paginationKey

        actions?.onLoadMore()
    }

    @ViewBuilder private func statusView(for model: StoryListPresentation) -> some View {
        if let error = model.errorMessage {
            ContentUnavailableView {
                Label("Couldn’t load stories", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again", action: { [weak self] in self?.actions?.onRefresh() })
            }

        } else if model.isLoading {
            ProgressView("Loading stories…")
        } else {
            ContentUnavailableView(
                model.emptyTitle, systemImage: model.emptySymbol,
                description: Text(model.emptyMessage))
        }
    }

    @ViewBuilder private func paginationView(for model: StoryListPresentation) -> some View {
        VStack(spacing: 8) {
            if let error = model.paginationError {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("Retry", action: { [weak self] in self?.actions?.onLoadMore() })

            } else if model.isLoadingMore {
                ProgressView("Loading more stories…")
            } else {
                Text("More stories").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct StoryTableRow: View {
    let row: StoryListRow
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            switch row {
            case .story(let story):
                IOSStoryRow(row: story)
            case .comment(let item):
                IOSCommentRow(item: item)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, horizontalSizeClass == .regular ? 12 : 8)
    }
}
