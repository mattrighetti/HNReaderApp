import SwiftUI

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
