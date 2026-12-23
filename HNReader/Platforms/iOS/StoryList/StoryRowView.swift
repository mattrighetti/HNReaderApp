import SwiftUI

/// Use the feed typography and metadata settings without starting author
/// lookups or exposing a story menu for placeholder content.
struct StoryRowPlaceholder: View {
    let rank: Int
    let announcesLoading: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let titles = [
        "Building a small compiler from first principles in a weekend",
        "A guide to typography",
        "How a database stores and retrieves millions of records without using an index",
        "An illustrated history of the web",
        "Exploring the night sky",
        "A closer look at how text is drawn on high resolution screens",
    ]

    private var sample: Item {
        Item(
            id: 0, deleted: nil, type: .story, by: nil, time: 1, text: nil, dead: nil,
            parent: nil, poll: nil, kids: nil, url: rank.isMultiple(of: 2) ? nil : "https://example.org",
            score: 123, title: Self.titles[(rank - 1) % Self.titles.count], parts: nil, descendants: 42
        )
    }

    var body: some View {
        StoryHeading(item: sample, style: .row, rank: rank) {
            Text("username")
        }
        .redacted(reason: .placeholder)
        .padding(.leading, 8)
        .padding(.trailing, 24)
        .padding(.vertical, horizontalSizeClass == .regular ? 12 : 10)
        .phaseAnimator(reduceMotion ? [false] : [false, true]) { content, dimmed in
            content.opacity(dimmed ? 0.72 : 1)
        } animation: { _ in
            .easeInOut(duration: 1.15)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading stories")
        .accessibilityHidden(!announcesLoading)
    }
}

struct StoryRowView: View {
    let row: StoryRow
    var configuration = StoryRowConfiguration.standard
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var item: Item { row.item }
    private var isComment: Bool { item.type == .comment }

    /// Saved rows have no rank column, so align them with the heading on wide screens.
    private var leadingInset: CGFloat {
        configuration == .saved && horizontalSizeClass == .regular ? 20 : 8
    }

    private var verticalInset: CGFloat {
        if horizontalSizeClass == .regular { return 12 }
        return isComment ? 8 : 10
    }

    private var excerptStyle: HierarchicalShapeStyle {
        appState.readIDs.contains(item.id) ? .secondary : .primary
    }

    var body: some View {
        Group {
            if isComment {
                savedComment
            } else {
                StoryRowContent(row: row, configuration: configuration)
            }
        }
        .contentShape(Rectangle())
        .contextMenu { StoryRowMenu(item: item) }
        .padding(.leading, leadingInset)
        .padding(.trailing, 24)
        .padding(.vertical, verticalInset)
    }

    private var savedComment: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left")
                    .accessibilityHidden(true)

                AuthorName(item: item, fallback: "Deleted user", isSavedComment: true)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: "bookmark.fill")
                    .accessibilityLabel("Saved")
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)

            SavedCommentExcerpt(item: item)
                .font(.system(size: 15, design: .rounded))
                .foregroundStyle(excerptStyle)
                .lineLimit(4)

            Text(item.timeStringRepresentation ?? "")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview("iOS story row", traits: .fixedLayout(width: 390, height: 150)) {
        StoryRowView(row: PreviewData.rows[0])
            .background(Color(.systemBackground))
            .environment(PreviewData.appState())
            .preferredColorScheme(.light)
    }

    #Preview("iOS story row · long title", traits: .fixedLayout(width: 390, height: 190)) {
        StoryRowView(row: PreviewData.rows[1])
            .background(Color(.systemBackground))
            .environment(PreviewData.appState())
            .preferredColorScheme(.light)
    }
#endif
