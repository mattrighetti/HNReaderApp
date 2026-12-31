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

    private var headingStyle: StoryHeadingStyle { isCompact ? .compact : .row }
    private var visibleRank: Int? { configuration.showsRank ? row.rank : nil }

    var body: some View {
        StoryHeading(
            item: row.item,
            style: headingStyle,
            rank: visibleRank,
            isSelected: isSelected
        ) {
            AuthorName(item: row.item, isSelected: isSelected)
        }
    }
}

enum StoryHeadingStyle {
    case compact, row, detail

    var spacing: CGFloat {
        switch self {
        case .compact: 4
        case .row: 5
        case .detail: 10
        }
    }
}

struct StoryHeading<Submitter: View>: View {
    let item: Item
    let style: StoryHeadingStyle
    var rank: Int?
    var isSelected = false
    @ViewBuilder var submitter: () -> Submitter

    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var detailTitleSize: CGFloat = 30
    @ScaledMetric(relativeTo: .caption2) private var sourceSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var metadataSize: CGFloat = 13

    /// Compact rows use fixed sizes. Other headings follow Dynamic Type.
    private var titleFont: Font {
        switch style {
        case .compact: .storyTitle(size: 15)
        case .row: .storyTitle(size: titleSize)
        case .detail: .storyTitle(size: detailTitleSize)
        }
    }

    private var sourceFont: Font {
        .storyMetadata(size: style == .compact ? 11 : sourceSize)
    }

    private var metadataFont: Font {
        .storyMetadata(size: style == .compact ? 12 : metadataSize)
    }

    private var sourceColor: Color {
        if isSelected { return .white }
        return Color(hue: 0.06, saturation: 0.88, brightness: colorScheme == .dark ? 1 : 0.73)
    }

    /// The detail toolbar already shows the saved state.
    private var savedItem: Item? {
        guard style != .detail else { return nil }
        return appState.savedItems.first { $0.id == item.id }
    }

    private var titleColor: Color {
        if isSelected { return .white }
        return appState.readIDs.contains(item.id) ? .secondary : .primary
    }

    private var secondaryColor: Color {
        isSelected ? .white.opacity(0.8) : .primary.opacity(0.6)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let rank {
                Text("\(rank)")
                    .foregroundStyle(secondaryColor)
                    .fixedSize()
                    .frame(minWidth: metadataSize * 1.25, alignment: .trailing)
            }

            VStack(alignment: .leading, spacing: style.spacing) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.urlHost ?? "news.ycombinator.com")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let savedItem {
                        #if os(iOS)
                            if appState.offlineArticles?.status(for: savedItem) == .available {
                                Image(systemName: "arrow.down.circle.fill")
                                    .accessibilityLabel("Available offline")
                                    .allowsHitTesting(false)
                            }
                        #endif
                        Image(systemName: "bookmark.fill")
                            .accessibilityLabel("Saved")
                    }
                }
                .foregroundStyle(sourceColor)

                title

                metadata
                    .font(metadataFont)
                    .foregroundStyle(secondaryColor)
            }
        }
        .font(sourceFont)
    }

    @ViewBuilder
    private var title: some View {
        let text = Text(item.title ?? "Untitled story").font(titleFont)
        if style == .detail {
            text.textSelection(.enabled)
        } else {
            text
                .foregroundStyle(titleColor)
                .lineSpacing(1)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var metadata: some View {
        // Keep counts first and wrap the whole byline when space is tight.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                counts
                byline
            }
            VStack(alignment: .leading, spacing: 4) {
                counts
                byline
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var byline: some View {
        let showsUsername = appState.showsStoryUsername
        let time = item.timeStringRepresentation
        if showsUsername || time != nil {
            HStack(spacing: 5) {
                if showsUsername {
                    submitter().truncationMode(.middle)
                }
                if let time {
                    if showsUsername { Text("·") }
                    Text(time).fixedSize()
                }
            }
        }
    }

    private var counts: some View {
        HStack(spacing: 12) {
            if appState.showsStoryPoints {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up")
                        .accessibilityHidden(true)
                    Text("\(item.score ?? 0)")
                        .accessibilityLabel("\(item.score ?? 0) points")
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "bubble.left")
                    .accessibilityHidden(true)
                Text("\(item.descendants ?? 0)")
                    .accessibilityLabel("\(item.descendants ?? 0) comments")
            }
        }
        .imageScale(.small)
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

    private var articleDestination: URL? {
        guard item.type != .comment else { return nil }
        return item.articleURL ?? item.discussionURL
    }

    var body: some View {
        Button(saveTitle, systemImage: "bookmark") {
            appState.toggleSaved(item)
        }
        if let articleDestination {
            Link(destination: articleDestination) {
                Label("Open Article", systemImage: "safari")
            }
        }
        Link(destination: item.discussionURL) {
            Label("Open Discussion", systemImage: "bubble.left.and.bubble.right")
        }
        ShareLink(item: articleDestination ?? item.discussionURL)
    }
}
