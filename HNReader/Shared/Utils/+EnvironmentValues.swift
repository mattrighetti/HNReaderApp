import SwiftUI

extension EnvironmentValues {
    /// Bottom inset reserved for the floating iOS tab bar.
    /// Set by `ReaderView` and consumed by the iOS story and discussion lists.
    @Entry var readerTabBarInset: CGFloat = 0
}
