import Foundation
import Observation

@MainActor
@Observable
final class AppState {
    private(set) var savedItems: [Item]
    private(set) var readIDs: Set<Int>

    var showsStoryUsername: Bool {
        didSet { defaults.set(showsStoryUsername, forKey: "showsStoryUsername") }
    }

    var showsStoryPoints: Bool {
        didSet { defaults.set(showsStoryPoints, forKey: "showsStoryPoints") }
    }

    #if os(iOS)
        enum Appearance: String, CaseIterable {
            case system, white, black, charcoal
        }

        var appearance: Appearance {
            didSet { defaults.set(appearance.rawValue, forKey: "appearance") }
        }

        struct StoryLink: Equatable {
            let id = UUID()
            let itemID: Int
        }

        var incomingStoryLink: StoryLink?

        private let restoredSavedItems: Bool
        var offlineArticles: OfflineArticles? {
            didSet {
                // Never treat unreadable bookmark data as an intentionally empty list.
                if restoredSavedItems {
                    offlineArticles?.removeUnsaved(keeping: Set(savedItems.map(\.id)))
                }
            }
        }
    #endif

    private let defaults: UserDefaults

    let isNewAuthor: @Sendable (Item) async -> Bool

    init(
        defaults: UserDefaults = .standard,
        isNewAuthor: @escaping @Sendable (Item) async -> Bool = { await NewsService.shared.isNewAuthor(of: $0) }
    ) {
        self.defaults = defaults
        self.isNewAuthor = isNewAuthor

        showsStoryUsername = defaults.object(forKey: "showsStoryUsername") as? Bool ?? true
        showsStoryPoints = defaults.object(forKey: "showsStoryPoints") as? Bool ?? true

        // Keep the existing key for compatibility; Item stores stories and comments.
        let restored = defaults.data(forKey: "savedStories")
            .flatMap { try? JSONDecoder().decode([Item].self, from: $0) }
        savedItems = restored ?? []
        #if os(iOS)
            let savedAppearance = defaults.string(forKey: "appearance") ?? defaults.string(forKey: "darkBackground")
            appearance = savedAppearance.flatMap(Appearance.init(rawValue:)) ?? .system
            restoredSavedItems = restored != nil
        #endif

        readIDs = Set(defaults.array(forKey: "readStories") as? [Int] ?? [])
    }

    func isSaved(_ item: Item) -> Bool {
        savedItems.contains { $0.id == item.id }
    }

    /// Saving leaves offline downloads up to the reader. On iOS, removing the bookmark
    /// also cancels any pending transfer and discards the offline copy.
    func toggleSaved(_ item: Item) {
        if isSaved(item) {
            savedItems.removeAll { $0.id == item.id }

            #if os(iOS)
                offlineArticles?.remove(id: item.id)
            #endif
        } else {
            savedItems.insert(item, at: 0)
        }

        if let data = try? JSONEncoder().encode(savedItems) {
            defaults.set(data, forKey: "savedStories")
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
