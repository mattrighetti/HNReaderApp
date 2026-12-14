import SwiftUI

struct IOSRootView: View {
    #if DEBUG
        private let fixture = ProcessInfo.processInfo.environment[UITestFixture.environmentKey]
            .flatMap(UITestFixture.init(rawValue:))
    #endif

    var body: some View {
        #if DEBUG
            if let fixture {
                CommentImageExportTestScene(fixture: fixture)
            } else {
                UIKitHomeRoot()
            }
        #else
            UIKitHomeRoot()
        #endif
    }
}
