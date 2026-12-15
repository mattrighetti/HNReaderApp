import SwiftUI

struct RootView: View {
    #if DEBUG
        private let fixture = ProcessInfo.processInfo.environment[CommentImageExportFixture.environmentKey]
            .flatMap(CommentImageExportFixture.init(rawValue:))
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
