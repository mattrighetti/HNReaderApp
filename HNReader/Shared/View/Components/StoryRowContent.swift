import CoreText
import SwiftUI

struct StoryRowConfiguration: Equatable {
    var showsRank = true

    static let standard = Self()
    static let saved = Self(showsRank: false)
}

struct StoryRowContent: View {
    let row: StoryRow
    let configuration: StoryRowConfiguration
    var isSelected = false
    var isCompact = false

    @Environment(AppState.self) private var appState
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .caption2) private var headerSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption) private var metadataSize: CGFloat = 12

    private var item: Item { row.item }
    private let orange = Color(hue: 0.06, saturation: 0.88, brightness: 0.78)

    private var titleColor: Color {
        if isSelected { return .white }
        return appState.readIDs.contains(item.id) ? .secondary : .primary
    }

    private var secondaryColor: Color {
        isSelected ? .white.opacity(0.8) : .secondary
    }

    // Load the bundled face once and set its OpenType weight axis ("wght").
    private static let titleDescriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "SpaceGrotesk", withExtension: "ttf"),
            let faces = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
            let face = faces.first
        else { return nil }
        return CTFontDescriptorCreateCopyWithVariation(face, 0x77676874 as NSNumber, 550)
    }()

    private var titleFont: Font {
        let size = isCompact ? 15 : titleSize
        guard let descriptor = Self.titleDescriptor else {
            return .system(size: size, weight: .medium)
        }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if configuration.showsRank {
                Text("\(row.rank)")
                    .font(.system(size: headerSize, design: .monospaced))
                    .foregroundStyle(secondaryColor.opacity(0.82))
                    .fixedSize()
            }

            VStack(alignment: .leading, spacing: isCompact ? 5 : 6) {
                HStack(spacing: 7) {
                    Text(item.urlHost ?? "news.ycombinator.com")
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 0)

                    if appState.isSaved(item) {
                        Image(systemName: "bookmark.fill")
                            .font(.subheadline)
                            .foregroundStyle(isSelected ? .white : orange)
                            .accessibilityLabel("Saved")
                    }
                }
                .font(.system(size: headerSize, design: .monospaced))
                .foregroundStyle(secondaryColor)

                Text(item.title ?? "Untitled story")
                    .font(titleFont)
                    .foregroundStyle(titleColor)
                    .lineSpacing(1)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        counts
                        Spacer(minLength: 0)
                        byline
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        counts
                        byline
                    }
                }
                .font(.system(size: metadataSize, design: .monospaced))
                .foregroundStyle(secondaryColor)
            }
        }
    }

    private var counts: some View {
        HStack(spacing: 14) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up")
                Text("\(item.score ?? 0)")
            }

            HStack(spacing: 4) {
                Image(systemName: "bubble.left")
                Text("\(item.descendants ?? 0)")
            }
        }
        .fontWeight(.semibold)
        .imageScale(.small)
    }

    private var byline: some View {
        HStack(spacing: 4) {
            Text(item.by ?? "unknown")
                .truncationMode(.middle)
            if let time = item.timeStringRepresentation {
                Text("· \(time)")
                    .fixedSize()
            }
        }
        .lineLimit(1)
    }
}

struct SavedCommentExcerpt: View {
    let item: Item
    @State private var commentPreview = ""

    var body: some View {
        Text(commentPreview)
            .task(id: item.text) {
                let rendered = await HTMLText.renderNative(item.text ?? "Comment text unavailable.")
                guard !Task.isCancelled else { return }
                commentPreview = rendered.string.split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
            }
    }
}

struct StoryRowMenu: View {
    let item: Item
    @Environment(AppState.self) private var appState

    private var saveTitle: String {
        let saved = appState.isSaved(item)
        if item.type == .comment {
            return saved ? "Remove Comment from Saved" : "Save Comment"
        }
        return saved ? "Remove from Saved" : "Save for Later"
    }

    var body: some View {
        let articleURL = item.type == .comment ? nil : item.articleURL
        Button(saveTitle, systemImage: "bookmark") {
            appState.toggleSaved(item)
        }
        if item.type != .comment {
            Link("Open Article", destination: articleURL ?? item.discussionURL)
        }
        Link("Open Discussion", destination: item.discussionURL)
        ShareLink(item: articleURL ?? item.discussionURL)
    }
}
