import Foundation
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
    private let bookmarks: BookmarkStore?
    let bookmarkSync: BookmarkSync?
    private var operationError: String?
    private let openError: String?
    var bookmarkError: String? {
        get { operationError ?? bookmarks?.errorMessage }
        set { operationError = newValue; bookmarks?.errorMessage = nil }
    }
    var savedItems: [Item] { bookmarks?.snapshot.items ?? [] }
    var savedIDs: Set<Int> { bookmarks?.snapshot.ids ?? [] }
    var savedIDsWithoutMetadata: [Int] { bookmarks?.snapshot.missing ?? [] }
    private(set) var readIDs: Set<Int>
    var articleFont: ArticleFont {
        didSet { defaults.set(articleFont.rawValue, forKey: "articleFont") }
    }

    #if os(iOS)
        struct StoryLink: Equatable {
            let id = UUID()
            let itemID: Int
        }

        var incomingStoryLink: StoryLink?
    #endif

    private let defaults: UserDefaults

    convenience init() {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            ProcessInfo.processInfo.arguments.contains("--comment-image-fixture") {
            self.init(defaults: UserDefaults(suiteName: "HNReader.TestHost")!)
        } else {
            self.init(defaults: .standard, cloud: true) {
                let directory = try FileManager.default.url(for: .applicationSupportDirectory,
                    in: .userDomainMask, appropriateFor: nil, create: true)
                return directory.appendingPathComponent("HNReaderBookmarks.sqlite").path
            }
        }
    }

    // Tests and previews can supply an isolated database, or use an in-memory library.
    convenience init(defaults: UserDefaults, databaseURL: URL? = nil) {
        self.init(defaults: defaults, cloud: false) { databaseURL?.path }
    }

    private init(defaults: UserDefaults, cloud: Bool, path: () throws -> String?) {
        self.defaults = defaults
        do {
            let store = try BookmarkStore(path: path(), defaults: defaults)
            openError = nil
            bookmarks = store
            bookmarkSync = cloud ? BookmarkSync(store: store, defaults: defaults) : nil
        } catch {
            bookmarks = nil
            bookmarkSync = nil
            openError = error.localizedDescription
            operationError = error.localizedDescription
        }
        readIDs = Set(defaults.array(forKey: "readStories") as? [Int] ?? [])
        articleFont = ArticleFont(
            rawValue: defaults.string(forKey: "articleFont") ?? "charis"
        ) ?? .charis
    }

    func isSaved(_ item: Item) -> Bool {
        savedIDs.contains(item.id)
    }

    func toggleSaved(_ item: Item) {
        guard let bookmarks else { bookmarkError = openError; return }
        do { try bookmarks.toggle(item) }
        catch { bookmarkError = error.localizedDescription }
    }

    func removeSaved(id: Int) {
        do { try bookmarks?.remove(id: id) }
        catch { bookmarkError = error.localizedDescription }
    }

    func refreshSavedArticleMetadata(forceRefresh: Bool) async {
        do {
            try await bookmarks?.refreshMetadata(forceRefresh: forceRefresh) { ids, force in
                try await NewsService.shared.items(ids: ids, forceRefresh: force, skippingFailedItems: true)
            }
        } catch {
            if !Task.isCancelled { bookmarkError = error.localizedDescription }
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
