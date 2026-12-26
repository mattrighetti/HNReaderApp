import SwiftUI

struct StoryRowView: View {
    static let minimumHeight: CGFloat = 64

    let row: StoryRow
    var configuration = StoryRowConfiguration.standard
    var isSelected = false
    var isCompact = false

    @Environment(AppState.self) private var appState

    private var item: Item { row.item }
    private var isComment: Bool { item.type == .comment }
    private var verticalInset: CGFloat { isCompact ? 6 : 9 }

    private var rowIdentifier: String {
        isComment ? "savedComment.\(item.id)" : "story.\(item.id)"
    }

    var body: some View {
        Group {
            if isComment {
                savedComment
            } else {
                StoryRowContent(
                    row: row, configuration: configuration, isSelected: isSelected, isCompact: isCompact
                )
            }
        }
        .padding(.vertical, verticalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .clickableCursor()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(rowIdentifier)
        .frame(minHeight: Self.minimumHeight)
        .contextMenu { StoryRowMenu(item: item) }
    }

    private var commentSpacing: CGFloat { isCompact ? 5 : 7 }
    private var commentIconSize: CGFloat { isCompact ? 11 : 12 }
    private var accessorySize: CGFloat { isCompact ? 10 : 12 }
    private var metadataSize: CGFloat { isCompact ? 12 : 14 }
    private var excerptSize: CGFloat { isCompact ? 13 : 15 }

    /// Keep the excerpt legible against the selection highlight, even when read.
    private var excerptColor: Color {
        if isSelected { return .white }
        return appState.readIDs.contains(item.id) ? .secondary : .primary
    }

    private var secondaryColor: Color { isSelected ? .white.opacity(0.8) : .secondary }
    private var commentIconColor: Color { isSelected ? .white.opacity(0.55) : .secondary }
    private var bookmarkColor: Color { isSelected ? .white : .accentColor }
    private var replyIconColor: Color { isSelected ? .white.opacity(0.65) : .secondary.opacity(0.8) }

    private var savedComment: some View {
        VStack(alignment: .leading, spacing: commentSpacing) {
            HStack(spacing: commentSpacing) {
                Image(systemName: "bubble.left")
                    .font(.system(size: commentIconSize, weight: .medium))
                    .foregroundStyle(commentIconColor)
                    .accessibilityHidden(true)
                AuthorName(item: item, fallback: "Deleted user", isSelected: isSelected, isSavedComment: true)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if appState.isSaved(item) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: accessorySize))
                        .foregroundStyle(bookmarkColor)
                        .accessibilityLabel("Saved")
                }
            }
            .font(.system(size: metadataSize, weight: .medium))
            .foregroundStyle(secondaryColor)

            SavedCommentExcerpt(item: item)
                .font(.system(size: excerptSize))
                .lineSpacing(1)
                .lineLimit(3)
                .foregroundStyle(excerptColor)

            Text(item.timeStringRepresentation.map { "\($0) ago" } ?? "")
                .lineLimit(1)

            HStack(spacing: 3) {
                Image(systemName: "bubble.left")
                    .font(.system(size: accessorySize, weight: .semibold))
                    .foregroundStyle(replyIconColor)
                Text("\(item.kids?.count ?? 0)")
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
            .fixedSize()
        }
        .font(.system(size: metadataSize))
        .foregroundStyle(secondaryColor)
    }
}

#if DEBUG
    struct CompactStoryPreview: View {
        @State private var appState: AppState

        private let items: [Item]
        private let selectedID: Int?

        init(selectedID: Int? = nil, includesComment: Bool = false) {
            self.selectedID = selectedID

            items =
                includesComment
                    ? Array(PreviewData.comments.prefix(1)) + Array(PreviewData.stories.prefix(2))
                    : PreviewData.stories
            let state = PreviewData.appState()
            if includesComment, let comment = PreviewData.comments.first {
                state.toggleSaved(comment)
                state.markRead(comment)
            }
            _appState = State(initialValue: state)
        }

        var body: some View {
            VStack(spacing: 0) {
                ForEach(StoryRow.ranked(items)) { row in
                    StoryRowView(row: row, isSelected: row.id == selectedID, isCompact: true)
                        .background(row.id == selectedID ? Color.accentColor : Color.clear)
                }
            }
            .padding(.horizontal, 12)
            .background(PlatformColors.controlBackground)
            .environment(appState)
        }
    }

    #Preview("Compact stories · Light", traits: .fixedLayout(width: 520, height: 240)) {
        CompactStoryPreview()
            .preferredColorScheme(.light)
    }

    #Preview("Compact stories · Dark", traits: .fixedLayout(width: 520, height: 240)) {
        CompactStoryPreview()
            .preferredColorScheme(.dark)
    }

    #Preview("Compact stories · Narrow", traits: .fixedLayout(width: 312, height: 240)) {
        CompactStoryPreview()
            .preferredColorScheme(.dark)
    }

    #Preview("Compact stories · Selected", traits: .fixedLayout(width: 520, height: 240)) {
        CompactStoryPreview(selectedID: 1)
            .preferredColorScheme(.dark)
    }

    #Preview("Compact stories · Wide", traits: .fixedLayout(width: 1200, height: 220)) {
        CompactStoryPreview()
            .preferredColorScheme(.dark)
    }

    #Preview("Saved stories and comments · Dark", traits: .fixedLayout(width: 520, height: 280)) {
        CompactStoryPreview(includesComment: true)
            .preferredColorScheme(.dark)
    }

    #Preview("Saved stories and comments · Light", traits: .fixedLayout(width: 520, height: 280)) {
        CompactStoryPreview(includesComment: true)
            .preferredColorScheme(.light)
    }

    #Preview("Saved comment · Selected", traits: .fixedLayout(width: 312, height: 280)) {
        CompactStoryPreview(selectedID: PreviewData.comments.first?.id, includesComment: true)
            .preferredColorScheme(.dark)
    }
#endif
