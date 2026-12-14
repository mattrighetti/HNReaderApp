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

    var initialRows: [StoryRow] = []
    var repository: FeedRepository = .shared
    var loadsAutomatically = true
    var previewComments: [Item]?
    var previewThreads: [Int: [Item]]?
    var initialTab: AppTab = .stories
    var profileAccount: HNAuthenticatedAccount?
    var profileUser: User?

    func makeUIViewController(context: Context) -> UITabBarController {
        @Bindable var state = appState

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
                    storyLink: $state.incomingStoryLink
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
                image: UIImage(systemName: "newspaper"),
                identifier: AppTab.stories.rawValue
            ) { _ in stories },
            UITab(
                title: "Search",
                image: UIImage(systemName: "magnifyingglass"),
                identifier: AppTab.search.rawValue
            ) { _ in search },
            UITab(
                title: "Saved",
                image: UIImage(systemName: "bookmark"),
                identifier: AppTab.saved.rawValue
            ) { _ in saved },
            UITab(
                title: "Profile",
                image: UIImage(systemName: "person"),
                identifier: AppTab.profile.rawValue
            ) { _ in profile },
        ]

        let controller = UITabBarController(tabs: tabs)
        controller.mode = .tabBar
        controller.tabBarMinimizeBehavior = .never
        configureTabBar(controller.tabBar)
        controller.selectedTab = controller.tab(forIdentifier: initialTab.rawValue)
        return controller
    }

    private func configureTabBar(_ tabBar: UITabBar) {
        let accent = UIColor(hue: 0.06, saturation: 0.88, brightness: 0.78, alpha: 1)
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.shadowColor = .clear

        for items in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance,
        ] {
            items.normal.iconColor = .secondaryLabel
            items.normal.titleTextAttributes = [
                .foregroundColor: UIColor.secondaryLabel,
                .font: UIFont.systemFont(ofSize: 10, weight: .regular),
            ]
            items.selected.iconColor = accent
            items.selected.titleTextAttributes = [
                .foregroundColor: accent,
                .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
            ]
        }

        tabBar.tintColor = accent
        tabBar.unselectedItemTintColor = .secondaryLabel
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
    }

    func updateUIViewController(_ controller: UITabBarController, context: Context) {
        if appState.incomingStoryLink != nil {
            controller.selectedTab = controller.tab(forIdentifier: AppTab.stories.rawValue)
        }
    }
}
