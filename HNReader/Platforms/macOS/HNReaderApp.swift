import SwiftUI

@main
struct HNReaderApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .frame(minWidth: 864, minHeight: 600)
                .environment(appState)
        }
        .defaultSize(width: 1600, height: 820)
        .windowResizability(.contentMinSize)
        .onChange(of: scenePhase, initial: true) { _, phase in
            appState.bookmarkSync?.setApplicationActive(phase == .active)
        }
        .commands {
            CommandGroup(replacing: .help) {
                Link("Hacker News", destination: URL(string: "https://news.ycombinator.com")!)
            }
        }

        Settings {
            SettingsView()
                .environment(appState)
        }
    }
}
