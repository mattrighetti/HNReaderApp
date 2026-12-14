import AppIntents
import SwiftUI

@main
struct HNReaderiOSApp: App {
    @State private var appState: AppState

    init() {
        let appState = AppState()
        _appState = State(initialValue: appState)
        AppDependencyManager.shared.add(dependency: appState)
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .environment(appState)
        }
    }
}
