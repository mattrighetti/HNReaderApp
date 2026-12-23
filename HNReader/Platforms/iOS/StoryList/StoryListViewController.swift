import SwiftUI
import UIKit

@MainActor
final class StoryListViewController: UIViewController, UITableViewDelegate {
    private final class ListCell: UITableViewCell {
        var itemID: Int?
    }

    private enum CellKind: String, CaseIterable {
        case story, comment, placeholder, status, pagination
    }

    private enum RowID: Hashable {
        case story(Int)
        case comment(Int)
        case placeholder(Int)
        case status
        case pagination

        init(_ row: StoryRow) {
            self = row.item.type == .comment ? .comment(row.id) : .story(row.id)
        }

        var itemID: Int? {
            switch self {
            case let .story(id), let .comment(id): id
            case .placeholder, .status, .pagination: nil
            }
        }

        var selectionStyle: UITableViewCell.SelectionStyle {
            itemID == nil ? .none : .default
        }

        var accessibilityIdentifier: String? {
            switch self {
            case let .story(id): "story.\(id)"
            case let .comment(id): "savedComment.\(id)"
            case let .placeholder(rank): "storyPlaceholder.\(rank)"
            case .status, .pagination: nil
            }
        }

        var cellKind: CellKind {
            switch self {
            case .story: .story
            case .comment: .comment
            case .placeholder: .placeholder
            case .status: .status
            case .pagination: .pagination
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

        for kind in CellKind.allCases {
            tableView.register(ListCell.self, forCellReuseIdentifier: kind.rawValue)
        }

        return tableView
    }()

    private lazy var dataSource = makeDataSource()

    private var list: StoryList?
    private var appState: AppState?
    private var rowsByID: [Int: StoryRow] = [:]
    private var paginationCheckScheduled = false
    private var requestedPage: StoryList.Pagination.Trigger?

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

    private func makeDataSource() -> UITableViewDiffableDataSource<Int, RowID> {
        UITableViewDiffableDataSource<Int, RowID>(tableView: tableView) {
            [weak self] table, indexPath, id in
            guard let self, let list = self.list, let appState = self.appState,
                  let cell = table.dequeueReusableCell(
                      withIdentifier: id.cellKind.rawValue, for: indexPath
                  ) as? ListCell
            else { return UITableViewCell() }

            cell.itemID = id.itemID
            cell.selectionStyle = id.selectionStyle
            cell.accessibilityIdentifier = id.accessibilityIdentifier

            switch id {
            case let .story(itemID), let .comment(itemID):
                guard let row = self.rowsByID[itemID] else { return cell }
                cell.contentConfiguration = UIHostingConfiguration {
                    StoryRowView(row: row, configuration: list.rowConfiguration).environment(appState)
                }.margins(.all, 0)
            case let .placeholder(rank):
                cell.contentConfiguration = UIHostingConfiguration {
                    StoryRowPlaceholder(rank: rank, announcesLoading: rank == list.reservedRanks.lowerBound)
                        .environment(appState)
                }.margins(.all, 0)
            case .status:
                guard let status = list.statusRow else { return cell }
                cell.contentConfiguration = UIHostingConfiguration {
                    self.statusView(for: status)
                        .frame(maxWidth: .infinity, minHeight: 80)
                        .padding(24)
                }.margins(.all, 0)
            case .pagination:
                guard let pagination = list.pagination else { return cell }
                cell.contentConfiguration = UIHostingConfiguration {
                    self.paginationView(for: pagination)
                        .frame(maxWidth: .infinity)
                }.margins(.all, 0)
            }

            return cell
        }
    }

    func update(_ list: StoryList, appState: AppState) {
        loadViewIfNeeded()

        let previous = self.list
        let stateChanged = self.appState !== appState
        self.list = list
        self.appState = appState

        updateRefreshControl(for: list)
        applySnapshot(for: list, previous: previous, stateChanged: stateChanged)
    }

    private func updateRefreshControl(for list: StoryList) {
        if list.onRefresh == nil {
            tableView.refreshControl = nil
        } else if tableView.refreshControl == nil {
            let control = UIRefreshControl()
            control.addTarget(self, action: #selector(refresh), for: .valueChanged)
            tableView.refreshControl = control
        }

        // Ending an idle refresh control can cancel an in-progress fling.
        if list.status != .loading, let control = tableView.refreshControl, control.isRefreshing {
            control.endRefreshing()
        }
    }

    private func applySnapshot(
        for list: StoryList,
        previous: StoryList?,
        stateChanged: Bool
    ) {
        // Loading and retry updates often change only the footer. Reuse the rows
        // and their measurements when the page hasn't changed.
        let reconfigureAll = stateChanged || previous?.rowConfiguration != list.rowConfiguration
        let rowsChanged = reconfigureAll || previous?.rows != list.rows
        var snapshot: NSDiffableDataSourceSnapshot<Int, RowID>
        var changed: [RowID] = []
        let rebuild = rowsChanged || previous?.reservedRanks != list.reservedRanks
            || (previous?.statusRow == nil) != (list.statusRow == nil)
            || (previous?.pagination == nil) != (list.pagination == nil)
        if rebuild {
            snapshot = NSDiffableDataSourceSnapshot<Int, RowID>()
            snapshot.appendSections([0])
            if list.statusRow != nil { snapshot.appendItems([.status]) }
            let ranks = list.reservedRanks
            if ranks.isEmpty {
                snapshot.appendItems(list.rows.map(RowID.init))
            } else {
                let loaded = list.rows.prefix { $0.rank < ranks.lowerBound }
                snapshot.appendItems(loaded.map(RowID.init))
                var slots = ranks.map(RowID.placeholder)
                for row in list.rows.dropFirst(loaded.count) {
                    slots[row.rank - ranks.lowerBound] = RowID(row)
                }
                snapshot.appendItems(slots)
            }
            if list.pagination != nil { snapshot.appendItems([.pagination]) }
        } else {
            snapshot = dataSource.snapshot()
        }
        if rowsChanged {
            for row in list.rows {
                guard let old = rowsByID[row.id], reconfigureAll || old != row else { continue }
                rowMeasurements[row.id] = nil
                if RowID(old) == RowID(row) { changed.append(RowID(row)) }
            }
            rowsByID = Dictionary(uniqueKeysWithValues: list.rows.lazy.map { ($0.id, $0) })
            rowMeasurements = rowMeasurements.filter { rowsByID[$0.key] != nil }
        }
        if let status = list.statusRow, let old = previous?.statusRow, old != status {
            changed.append(.status)
        }
        if let page = list.pagination, let old = previous?.pagination,
           old.isLoading != page.isLoading || old.errorMessage != page.errorMessage
           || old.trigger != page.trigger
        {
            changed.append(.pagination)
        }
        guard rebuild || !changed.isEmpty else {
            schedulePaginationCheck()
            return
        }
        snapshot.reconfigureItems(changed)

        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.schedulePaginationCheck()
        }
    }

    @objc private func refresh() { list?.onRefresh?() }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let id = dataSource.itemIdentifier(for: indexPath)?.itemID,
              let item = rowsByID[id]?.item
        else { return }

        list?.onSelect(item)
    }

    func tableView(
        _: UITableView, willDisplay cell: UITableViewCell, forRowAt _: IndexPath
    ) {
        if let list, let id = (cell as? ListCell)?.itemID, let row = rowsByID[id],
            list.reservedRanks.contains(row.rank), !UIAccessibility.isReduceMotionEnabled
        {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.3
            fade.toValue = 1
            fade.duration = 0.18
            cell.contentView.layer.add(fade, forKey: "storyReveal")
        }
        schedulePaginationCheck()
    }

    func tableView(
        _: UITableView, didEndDisplaying cell: UITableViewCell,
        forRowAt _: IndexPath
    ) {
        guard let itemID = (cell as? ListCell)?.itemID, rowsByID[itemID] != nil else { return }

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
        schedulePaginationCheck()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        requestedPage = nil
    }

    private func prefetchStart(projected: Bool) -> IndexPath? {
        guard let list, list.status != .loading, let pagination = list.pagination,
              case let .automatic(_, _, distance) = pagination.trigger,
              !projected || distance > 0,
              !pagination.isLoading, pagination.errorMessage == nil,
              requestedPage != pagination.trigger,
              let footer = dataSource.indexPath(for: .pagination)
        else { return nil }
        return IndexPath(row: max(0, footer.row - distance), section: footer.section)
    }

    private func schedulePaginationCheck() {
        // Avoid changing SwiftUI state synchronously during a representable update.
        guard !paginationCheckScheduled, case .automatic = list?.pagination?.trigger else { return }
        paginationCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            paginationCheckScheduled = false
            guard let start = prefetchStart(projected: false),
                  let last = tableView.indexPathsForVisibleRows?.last, last.row >= start.row
            else { return }
            requestPage()
        }
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        // A quick flick can cross the entire prefetch window before the page arrives.
        guard velocity.y > 0, let start = prefetchStart(projected: true) else { return }
        let bottom = targetContentOffset.pointee.y + scrollView.bounds.height
            - scrollView.adjustedContentInset.bottom
        guard bottom >= tableView.rectForRow(at: start).minY else { return }
        requestPage()
    }

    private func requestPage() {
        guard viewIfLoaded?.window != nil, let pagination = list?.pagination else { return }
        requestedPage = pagination.trigger
        pagination.loadMore()
    }

    @ViewBuilder private func statusView(for status: StoryList.Status) -> some View {
        switch status {
        case let .failed(error):
            ContentUnavailableView {
                Label("Couldn’t load stories", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again", action: { [weak self] in self?.refresh() })
            }
        case .loading:
            EmptyView() // The snapshot reserves individual rows for the initial page.
        case let .empty(title, message, systemImage):
            ContentUnavailableView(title, systemImage: systemImage, description: Text(message))
        }
    }

    @ViewBuilder private func paginationView(for pagination: StoryList.Pagination) -> some View {
        if let error = pagination.errorMessage {
            VStack(spacing: 8) {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("Retry", action: { [weak self] in self?.requestPage() })
            }
            .frame(minHeight: 60)
        } else if pagination.trigger == .manual && !pagination.isLoading {
            Button("Load More", action: { [weak self] in self?.requestPage() })
                .frame(minHeight: 60)
        } else {
            // Keep the prefetch trigger in the table without a visible footer.
            Color.clear.frame(height: 1).accessibilityHidden(true)
        }
    }
}
