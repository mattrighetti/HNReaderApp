import AppIntents
import SwiftUI

@main
struct HNReaderiOSApp: App {
    @State private var appState: AppState

    #if DEBUG
        // The UI test runner cannot clear preferences in the app's container.
        private enum AppearanceFixture: String {
            case start, restore, cleanup
            static let suite = "HNReader.Canvas.ReaderAppearance"
        }

        private let fixture = ProcessInfo.processInfo.environment["HNREADER_APPEARANCE_TEST"]
            .flatMap(AppearanceFixture.init(rawValue:))
    #endif

    init() {
        #if DEBUG
            if fixture == .start || fixture == .cleanup {
                UserDefaults.standard.removePersistentDomain(forName: AppearanceFixture.suite)
            }
        #endif

        let appState = AppState()
        appState.offlineArticles = OfflineArticles()
        _appState = State(initialValue: appState)
        AppDependencyManager.shared.add(dependency: appState)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                    if fixture == .cleanup {
                        let values = UserDefaults.standard.persistentDomain(forName: AppearanceFixture.suite)
                        Text(values?.isEmpty == false ? "Reader fixture cleanup failed" : "Reader fixture cleared")
                    } else if fixture != nil {
                        HomeMockCanvas(suiteName: AppearanceFixture.suite)
                    } else if ProcessInfo.processInfo.arguments.contains("--comment-image-fixture") {
                        CommentImageExportTestScene()
                    } else if ProcessInfo.processInfo.arguments.contains("--reader-tabs-fixture") {
                        HomeMockCanvas()
                    } else if ProcessInfo.processInfo.arguments.contains("--story-list-fixture") {
                        StoryListCanvas()
                    } else {
                        HomeView()
                            .environment(appState)
                    }
                #else
                    HomeView()
                        .environment(appState)
                #endif
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct OpenHackerNewsLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in HNReader"
    static let description = IntentDescription("Open a Hacker News story or comment link in HNReader.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Hacker News URL", inputConnectionBehavior: .connectToPreviousIntentResult)
    var url: URL

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$url) in HNReader")
    }

    @Dependency private var appState: AppState

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = Item.discussionID(from: url) else {
            throw InvalidHackerNewsLink()
        }

        appState.incomingStoryLink = AppState.StoryLink(itemID: id)
        return .result()
    }

    private struct InvalidHackerNewsLink: LocalizedError {
        var errorDescription: String? {
            String(localized: "Use a Hacker News story or comment link.")
        }
    }
}
