import SwiftUI
import UIKit

/// UIKit-owned home shell. SwiftUI is hosted only for screens that have not migrated yet.
struct UIKitHomeRoot: UIViewControllerRepresentable {
    enum AppTab: String, Hashable {
        case stories
        case search
        case saved
        case profile
    }

    @Environment(AppState.self) private var appState
    @State private var selectedFeed: AppState.SidebarSelection = .top
    @State private var storyLink: AppState.StoryLink?

    private let initialRows: [StoryRow]
    private let repository: FeedRepository
    private let loadsAutomatically: Bool
    private let previewComments: [Item]?
    private let previewThreads: [Int: [Item]]?
    private let initialTab: AppTab
    private let profileAccount: HNAuthenticatedAccount?
    private let profileUser: User?
    private let incomingStoryLink: AppState.StoryLink?

    init(
        initialRows: [StoryRow] = [],
        repository: FeedRepository = .shared,
        loadsAutomatically: Bool = true,
        previewComments: [Item]? = nil,
        previewThreads: [Int: [Item]]? = nil,
        initialTab: AppTab = .stories,
        profileAccount: HNAuthenticatedAccount? = nil,
        profileUser: User? = nil,
        incomingStoryLink: AppState.StoryLink? = nil
    ) {
        self.initialRows = initialRows
        self.repository = repository
        self.loadsAutomatically = loadsAutomatically
        self.previewComments = previewComments
        self.previewThreads = previewThreads
        self.initialTab = initialTab
        self.profileAccount = profileAccount
        self.profileUser = profileUser
        self.incomingStoryLink = incomingStoryLink
    }

    func makeUIViewController(context: Context) -> UITabBarController {
        let stories = UIHostingController(
            rootView:
                IOSStoryList(
                    selection: $selectedFeed,
                    showsSavedStories: false,
                    initialRows: initialRows,
                    repository: repository,
                    loadsAutomatically: loadsAutomatically,
                    previewComments: previewComments,
                    previewThreads: previewThreads,
                    storyLink: $storyLink
                )
                .environment(appState)
        )
        let search = UIHostingController(
            rootView: NavigationStack { StorySearchView() }.environment(appState)
        )
        let saved = UIHostingController(
            rootView:
                IOSStoryList(
                    selection: .constant(.saved),
                    showsSavedStories: true,
                    repository: repository,
                    loadsAutomatically: loadsAutomatically,
                    previewComments: previewComments,
                    previewThreads: previewThreads
                )
                .environment(appState)
        )
        let profile = UIHostingController(
            rootView:
                NavigationStack {
                    HNAccountView(
                        account: profileAccount,
                        previewUser: profileUser,
                        loadsAutomatically: loadsAutomatically
                    )
                }
                .environment(appState)
        )

        let tabs = [
            UITab(
                title: "Stories",
                image: UIImage(systemName: "newspaper.fill"),
                identifier: AppTab.stories.rawValue
            ) { _ in stories },
            UITab(
                title: "Search",
                image: UIImage(systemName: "magnifyingglass"),
                identifier: AppTab.search.rawValue
            ) { _ in search },
            UITab(
                title: "Saved",
                image: UIImage(systemName: "bookmark.fill"),
                identifier: AppTab.saved.rawValue
            ) { _ in saved },
            UITab(
                title: "Profile",
                image: UIImage(systemName: "person.fill"),
                identifier: AppTab.profile.rawValue
            ) { _ in profile },
        ]

        let controller = UITabBarController(tabs: tabs)
        controller.mode = .tabBar
        controller.selectedTab = controller.tab(forIdentifier: initialTab.rawValue)
        return controller
    }

    func updateUIViewController(_ controller: UITabBarController, context: Context) {
        if let link = incomingStoryLink {
            storyLink = link
            appState.incomingStoryLink = nil
        }

        if storyLink != nil {
            controller.selectedTab = controller.tab(forIdentifier: AppTab.stories.rawValue)
        }
    }
}
