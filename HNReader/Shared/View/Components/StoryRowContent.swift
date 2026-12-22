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

    var body: some View {
        StoryHeading(
            item: row.item,
            style: isCompact ? .compact : .row,
            rank: configuration.showsRank ? row.rank : nil,
            isSelected: isSelected
        ) {
            Text(row.item.by ?? "unknown")
        }
    }
}

struct StoryHeading<Submitter: View>: View {
    enum Style {
        case compact, row, detail
    }

    let item: Item
    let style: Style
    var rank: Int?
    var isSelected = false
    @ViewBuilder var submitter: () -> Submitter

    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var detailTitleSize: CGFloat = 30
    @ScaledMetric(relativeTo: .caption2) private var sourceSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var metadataSize: CGFloat = 13

    private var spacing: CGFloat {
        switch style {
        case .compact: 4
        case .row: 5
        case .detail: 10
        }
    }

    private var orange: Color {
        Color(hue: 0.06, saturation: 0.88, brightness: colorScheme == .dark ? 1 : 0.73)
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

            VStack(alignment: .leading, spacing: spacing) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.urlHost ?? "news.ycombinator.com")
                        .foregroundStyle(isSelected ? .white : orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if style != .detail && appState.isSaved(item) {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(isSelected ? .white : orange)
                            .accessibilityLabel("Saved")
                    }
                }

                let title = Text(item.title ?? "Untitled story")
                if style == .detail {
                    title
                        .font(.storyTitle(size: detailTitleSize))
                        .textSelection(.enabled)
                } else {
                    title
                        .font(.storyTitle(size: style == .compact ? 15 : titleSize))
                        .foregroundStyle(titleColor)
                        .lineSpacing(1)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                metadata
                    .font(.storyMetadata(size: style == .compact ? 12 : metadataSize))
                    .foregroundStyle(secondaryColor)
            }
        }
        .font(.storyMetadata(size: style == .compact ? 11 : sourceSize))
    }

    private var metadata: some View {
        let showsUsername = appState.showsStoryUsername
        let time = item.timeStringRepresentation
        let hasByline = showsUsername || time != nil

        let byline = HStack(spacing: 5) {
            if showsUsername {
                submitter().truncationMode(.middle)
            }
            if let time {
                if showsUsername { Text("·") }
                Text(time).fixedSize()
            }
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                counts
                if hasByline { byline }
            }
            VStack(alignment: .leading, spacing: 4) {
                counts
                if hasByline { byline }
            }
        }
        .lineLimit(1)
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
