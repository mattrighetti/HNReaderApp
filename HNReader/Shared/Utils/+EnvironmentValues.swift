import SwiftUI

extension EnvironmentValues {
    /// UIKit lists extend under the tabs and only need clearance at the end of the scroll.
    @Entry var readerTabBarInset: CGFloat = 0
}
