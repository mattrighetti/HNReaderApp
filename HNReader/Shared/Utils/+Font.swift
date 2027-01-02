import CoreText
import SwiftUI

extension Font {
    private static let storyFace: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "SpaceGrotesk", withExtension: "ttf"),
              let faces = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
        else { return nil }
        return faces.first
    }()

    private static let storyTitleDescriptor = storyDescriptor(weight: 550)
    private static let storyMetadataDescriptor = storyDescriptor(weight: 450)

    private static func storyDescriptor(weight: CGFloat) -> CTFontDescriptor? {
        guard let storyFace else { return nil }
        // Space Grotesk's OpenType weight axis ("wght").
        return CTFontDescriptorCreateCopyWithVariation(storyFace, 0x7767_6874 as NSNumber, weight)
    }

    /// Uses the bundled Space Grotesk face for story headlines, with a system fallback.
    /// Used by `StoryRowContent` and the iOS settings preview.
    static func storyTitle(size: CGFloat) -> Font {
        guard let descriptor = storyTitleDescriptor else {
            return .system(size: size, weight: .medium)
        }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    /// Uses the bundled Space Grotesk face for story metadata, with a system fallback.
    /// Used by `StoryRowContent` for author, score, and age labels.
    static func storyMetadata(size: CGFloat) -> Font {
        guard let descriptor = storyMetadataDescriptor else {
            return .system(size: size)
        }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }
}
