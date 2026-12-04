import Combine
import CoreData
import Foundation
import OSLog
import Observation

enum ArticleFont: String, CaseIterable, Hashable, Identifiable {
    case charis = "charis"
    case ibmPlexSerif = "ibm-plex-serif"
    case sourceSerif = "source-serif-4"
    case literata = "literata"
    case notoSerif = "noto-serif"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .charis:
            return "Charis SIL"
        case .ibmPlexSerif:
            return "IBM Plex Serif"
        case .sourceSerif:
            return "Source Serif 4"
        case .literata:
            return "Literata"
        case .notoSerif:
            return "Noto Serif"
        }
    }

    /// PostScript font name used by the native HTML renderer.
    var fontName: String {
        switch self {
        case .charis:
            return "Charis-Regular"
        case .ibmPlexSerif:
            return "IBMPlexSerif-Regular"
        case .sourceSerif:
            return "SourceSerif4Roman-Regular"
        case .literata:
            return "Literata-Regular"
        case .notoSerif:
            return "NotoSerif-Regular"
        }
    }

    /// Explicit heading faces avoid requesting weights that a bundled font does not support.
    var titleFontName: String {
        switch self {
        case .charis:
            return "Charis-Bold"
        case .ibmPlexSerif:
            return "IBMPlexSerif-SemiBold"
        case .sourceSerif:
            return "SourceSerif4Roman-SemiBold"
        case .literata:
            return "Literata-Regular_SemiBold"
        case .notoSerif:
            return "NotoSerif-SemiBold"
        }
    }
}

@MainActor
@Observable
final class AppState {
    private(set) var savedItems: [Item]
    private(set) var readIDs: Set<Int>
    var articleFont: ArticleFont {
        didSet { defaults.set(articleFont.rawValue, forKey: "articleFont") }
    }
    var isICloudSyncEnabled: Bool {
        didSet {
            guard isICloudSyncEnabled != oldValue else { return }
            defaults.set(isICloudSyncEnabled, forKey: Self.iCloudSyncEnabledKey)
            configureCloudSync()
        }
    }

    #if os(iOS)
        struct StoryLink: Equatable {
            let id = UUID()
            let itemID: Int
        }

        var incomingStoryLink: StoryLink?
    #endif

    private let defaults: UserDefaults

    private struct Library: Codable {
        var items: [Item]
        var dates: [Int: Date]
        var pending: [Int: ArticleChange]
    }

    private static let libraryKey = "savedLibraryV1"
    private static let iCloudSyncEnabledKey = "iCloudSavedArticlesEnabled"
    private static let syncClockKey = "savedArticleSyncClock"
    @ObservationIgnored private var library: Library
    @ObservationIgnored private var articleStore: SavedArticleStore?
    @ObservationIgnored private var importObserver: AnyCancellable?
    @ObservationIgnored private var syncedArticleIDs = Set<Int>()
    @ObservationIgnored private var articleFetchTask: Task<Void, Never>?
    private let cloudAvailable: Bool
    private let articleLoader: @Sendable ([Int], Bool) async throws -> [Item]

    convenience init() {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            ProcessInfo.processInfo.arguments.contains("--comment-image-fixture") {
            self.init(defaults: UserDefaults(suiteName: "HNReader.TestHost")!)
        } else {
            self.init(defaults: .standard, cloudAvailable: true)
        }
    }

    init(defaults: UserDefaults, articleStore: SavedArticleStore? = nil,
         cloudAvailable: Bool = false, syncEnabled: Bool? = nil,
         articleLoader: @escaping @Sendable ([Int], Bool) async throws -> [Item] = {
             try await NewsService.shared.items(ids: $0, forceRefresh: $1)
         }) {
        self.defaults = defaults
        self.articleStore = articleStore
        self.cloudAvailable = cloudAvailable
        self.articleLoader = articleLoader
        isICloudSyncEnabled = syncEnabled ?? defaults.bool(forKey: Self.iCloudSyncEnabledKey)
        var syncClock = defaults.integer(forKey: Self.syncClockKey)
        if let data = defaults.data(forKey: Self.libraryKey),
           let existing = try? JSONDecoder().decode(Library.self, from: data) {
            library = existing
        } else {
            let items = defaults.data(forKey: "savedStories")
                .flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
            var migrated = Library(items: items, dates: [:], pending: [:])
            for (index, item) in items.enumerated() {
                // Preserve legacy ordering, below all explicit saves and removals.
                let date = Date(timeIntervalSince1970: -Double(index))
                migrated.dates[item.id] = date
                if Self.syncsArticle(item) {
                    syncClock += 1
                    migrated.pending[item.id] = ArticleChange(
                        id: item.id, isSaved: true, date: date, version: syncClock, revision: UUID()
                    )
                }
            }
            library = migrated
        }
        syncClock = max(syncClock, library.pending.values.map(\.version).max() ?? 0)
        defaults.set(syncClock, forKey: Self.syncClockKey)
        savedItems = library.items
        readIDs = Set(defaults.array(forKey: "readStories") as? [Int] ?? [])
        articleFont = ArticleFont(
            rawValue: defaults.string(forKey: "articleFont") ?? "charis"
        ) ?? .charis

        configureCloudSync()
    }

    private static func syncsArticle(_ item: Item) -> Bool {
        switch item.type {
        case .story, .job, .poll: true
        case nil: item.title != nil && item.parent == nil
        case .comment, .pollopt: false
        }
    }

    func isSaved(_ item: Item) -> Bool {
        savedItems.contains { $0.id == item.id }
    }

    func toggleSaved(_ item: Item) {
        let previous = library.items.first { $0.id == item.id }
        let date = Date()
        if previous != nil {
            library.items.removeAll { $0.id == item.id }
            library.dates.removeValue(forKey: item.id)
        } else {
            library.items.insert(item, at: 0)
            library.dates[item.id] = date
        }
        if Self.syncsArticle(previous ?? item) {
            library.pending[item.id] = ArticleChange(id: item.id, isSaved: previous == nil,
                                                     date: date, version: nextSyncVersion(), revision: UUID())
        }
        savedItems = library.items
        persistLibrary()
        refreshSavedArticles()
    }

    func refreshSavedArticles() {
        guard isICloudSyncEnabled else { return }
        do {
            if articleStore == nil && cloudAvailable {
                articleStore = try SavedArticleStore()
            }
            guard let articleStore else { return }
            let changes = try articleStore.reconcile(library.pending)
            observeSyncVersion(changes.values.map(\.version).max() ?? 0)
            let localItems = library.items.filter { !Self.syncsArticle($0) }
            let localIDs = Set(localItems.map(\.id))
            var dates = library.dates.filter { localIDs.contains($0.key) }
            let savedChanges = changes.values.filter(\.isSaved)
            syncedArticleIDs = Set(savedChanges.map(\.id))
            let cachedArticles = library.items.filter { syncedArticleIDs.contains($0.id) }
            for change in savedChanges { dates[change.id] = change.date }
            let cachedIDs = Set(cachedArticles.map(\.id))
            let missingIDs = syncedArticleIDs.subtracting(cachedIDs)
            library.items = (localItems + cachedArticles).sorted {
                let lhs = dates[$0.id] ?? .distantPast
                let rhs = dates[$1.id] ?? .distantPast
                return lhs == rhs ? $0.id > $1.id : lhs > rhs
            }
            library.dates = dates
            library.pending.removeAll()
            if savedItems != library.items { savedItems = library.items }
            persistLibrary()
            fetchArticles(missingIDs, forceRefresh: false)
        } catch {
            Logger().error("Could not refresh saved articles: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Keep CloudKit authoritative for membership and Hacker News authoritative for metadata.
    func refreshSavedArticleMetadata() async {
        refreshSavedArticles()
        articleFetchTask?.cancel()
        let ids = isICloudSyncEnabled
            ? syncedArticleIDs
            : Set(library.items.filter(Self.syncsArticle).map(\.id))
        await loadArticles(ids, forceRefresh: true)
    }

    private func fetchArticles(_ ids: Set<Int>, forceRefresh: Bool) {
        guard !ids.isEmpty else { return }
        articleFetchTask?.cancel()
        articleFetchTask = Task { [weak self] in
            await self?.loadArticles(ids, forceRefresh: forceRefresh)
        }
    }

    private func loadArticles(_ ids: Set<Int>, forceRefresh: Bool) async {
        guard !ids.isEmpty else { return }
        do {
            let items = try await articleLoader(Array(ids), forceRefresh)
            guard !Task.isCancelled else { return }
            let currentIDs = isICloudSyncEnabled
                ? syncedArticleIDs
                : Set(library.items.filter(Self.syncsArticle).map(\.id))
            let receivedIDs = Set(items.map(\.id)).intersection(currentIDs)
            library.items.removeAll { receivedIDs.contains($0.id) }
            library.items.append(contentsOf: items.filter { currentIDs.contains($0.id) })
            let dates = library.dates
            library.items.sort {
                let lhs = dates[$0.id] ?? .distantPast
                let rhs = dates[$1.id] ?? .distantPast
                return lhs == rhs ? $0.id > $1.id : lhs > rhs
            }
            savedItems = library.items
            persistLibrary()
        } catch is CancellationError {
            return
        } catch {
            Logger().error("Could not refresh saved articles from Hacker News: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func configureCloudSync() {
        guard isICloudSyncEnabled else {
            importObserver = nil
            return
        }
        if cloudAvailable && importObserver == nil {
            importObserver = NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)
                .sink { [weak self] _ in
                    Task { @MainActor in self?.refreshSavedArticles() }
                }
        }
        refreshSavedArticles()
    }

    private func nextSyncVersion() -> Int {
        let next = defaults.integer(forKey: Self.syncClockKey) + 1
        defaults.set(next, forKey: Self.syncClockKey)
        return next
    }

    private func observeSyncVersion(_ version: Int) {
        guard version > defaults.integer(forKey: Self.syncClockKey) else { return }
        defaults.set(version, forKey: Self.syncClockKey)
    }

    private func persistLibrary() {
        if let data = try? JSONEncoder().encode(library) {
            defaults.set(data, forKey: Self.libraryKey)
        }
    }

    func markRead(_ item: Item) {
        guard readIDs.insert(item.id).inserted else {
            return
        }

        defaults.set(Array(readIDs), forKey: "readStories")
    }

    enum SidebarSelection: String, CaseIterable, Identifiable {
        case top = "Top Stories"
        case new = "Latest"
        case best = "Best"
        case ask = "Ask HN"
        case show = "Show HN"
        case job = "Jobs"
        case search = "Search"
        case saved = "Saved"
        #if os(macOS)
            case profile = "Profile"
        #endif

        var id: String {
            rawValue
        }

        var category: HackerNews.API.Stories? {
            switch self {
            case .top:
                return .top
            case .new:
                return .new
            case .best:
                return .best
            case .ask:
                return .ask
            case .show:
                return .show
            case .job:
                return .job
            #if os(macOS)
                case .profile:
                    return nil
            #endif
            case .search, .saved:
                return nil
            }
        }

        var subtitle: String {
            switch self {
            case .top:
                return "What the community is reading"
            case .new:
                return "Fresh from the community"
            case .best:
                return "Stories worth your time"
            case .ask:
                return "Questions, ideas, and conversations"
            case .show:
                return "Made by the community"
            case .job:
                return "Find your next chapter"
            case .search:
                return "Find stories by keyword"
            #if os(macOS)
                case .profile:
                    return "Your Hacker News account"
            #endif
            case .saved:
                return "Good reads, kept for later"
            }
        }

        var iconName: String {
            switch self {
            case .top:
                return "flame"
            case .new:
                return "clock"
            case .best:
                return "star"
            case .ask:
                return "bubble.left.and.bubble.right"
            case .show:
                return "sparkles"
            case .job:
                return "briefcase"
            case .search:
                return "magnifyingglass"
            #if os(macOS)
                case .profile:
                    return "person.crop.circle"
            #endif
            case .saved:
                return "bookmark"
            }
        }
    }
}
