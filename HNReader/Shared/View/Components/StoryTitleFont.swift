import CoreText
import SwiftUI

extension Font {
    // Both story lists and detail headers use the same OpenType weight axis ("wght").
    private static let storyTitleDescriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "SpaceGrotesk", withExtension: "ttf"),
            let faces = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
            let face = faces.first
        else { return nil }
        return CTFontDescriptorCreateCopyWithVariation(face, 0x77676874 as NSNumber, 550)
    }()

    static func storyTitle(size: CGFloat) -> Font {
        guard let descriptor = storyTitleDescriptor else {
            return .system(size: size, weight: .medium)
        }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }
}
