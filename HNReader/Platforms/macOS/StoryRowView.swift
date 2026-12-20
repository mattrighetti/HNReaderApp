import SwiftUI

struct StoryRowView: View {
    static let minimumHeight: CGFloat = 64

    let row: StoryRow
    var configuration = StoryRowConfiguration.standard
    private var item: Item { row.item }
    var isSelected = false
    var isCompact = false

    @Environment(AppState.self) private var appState

    var body: some View {
        Group {
            if item.type == .comment {
                savedComment
            } else {
                StoryRowContent(
                    row: row, configuration: configuration, isSelected: isSelected, isCompact: isCompact
                )
            }
        }
        .padding(.vertical, isCompact ? 6 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .clickableCursor()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(
            item.type == .comment ? "savedComment.\(item.id)" : "story.\(item.id)"
        )
        .frame(minHeight: Self.minimumHeight)
        .contextMenu { StoryRowMenu(item: item) }
    }

    private var savedComment: some View {
        let secondaryColor: Color = isSelected ? .white.opacity(0.8) : .secondary
        let isRead = appState.readIDs.contains(item.id)
        return VStack(alignment: .leading, spacing: isCompact ? 5 : 7) {
            HStack(spacing: isCompact ? 5 : 7) {
                Image(systemName: "bubble.left")
                    .font(.system(size: isCompact ? 11 : 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.55) : Color.secondary)
                    .accessibilityHidden(true)
                Text("Comment by \(item.by ?? "Deleted user")")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if appState.isSaved(item) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: isCompact ? 10 : 12))
                        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                        .accessibilityLabel("Saved")
                }
            }
            .font(.system(size: isCompact ? 12 : 14, weight: .medium))
            .foregroundStyle(secondaryColor)

            SavedCommentExcerpt(item: item)
                .font(.system(size: isCompact ? 13 : 15))
                .lineSpacing(1)
                .lineLimit(3)
                .foregroundStyle(isSelected ? Color.white : (isRead ? Color.secondary : Color.primary))

            Text(item.timeStringRepresentation.map { "\($0) ago" } ?? "")
                .lineLimit(1)

            HStack(spacing: 3) {
                Image(systemName: "bubble.left")
                    .font(.system(size: isCompact ? 10 : 12, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.65) : Color.secondary.opacity(0.8))
                Text("\(item.kids?.count ?? 0)")
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
            .fixedSize()
        }
        .font(.system(size: isCompact ? 12 : 14))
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

        items = includesComment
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
