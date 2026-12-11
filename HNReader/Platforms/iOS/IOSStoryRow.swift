import SwiftUI

/// A compact iOS row for stories and comments.
struct IOSStoryRow: View {
    let row: StoryRow
    @Environment(AppState.self) private var appState

    private let orange = Color(hue: 0.06, saturation: 0.88, brightness: 0.78)

    var body: some View {
        let item = row.item
        let isComment = item.type == .comment
        let timestamp = item.timeStringRepresentation ?? ""
        let replyCount = isComment ? item.kids?.count : item.descendants

        HStack(alignment: .firstTextBaseline) {
            Group {
                if isComment {
                    Image(systemName: "bubble.left")
                        .accessibilityHidden(true)
                } else {
                    Text("\(row.rank)")
                }
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary.opacity(0.82))

            VStack(alignment: .leading) {
                Text(
                    isComment
                        ? "Comment by \(item.by ?? "Deleted user")"
                        : item.urlHost ?? "news.ycombinator.com"
                )
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.bottom, 1)

                ItemRowTitle(item: item)
                    .font(.system(size: 15, weight: isComment ? .regular : .bold, design: .rounded))
                    .foregroundStyle(appState.readIDs.contains(item.id) ? .secondary : .primary)
                    .lineLimit(3)

                HStack(spacing: 9) {
                    if !isComment {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up")
                            Text("\(item.score ?? 0)")
                        }
                        .foregroundStyle(orange)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    }

                    HStack(spacing: 3) {
                        Image(systemName: "bubble.left")
                        Text("\(replyCount ?? 0)")
                    }
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .padding(.vertical, 1)

                    Text(isComment ? timestamp : "\(item.by ?? "unknown") · \(timestamp)")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .truncationMode(.tail)
                }
                .font(.system(size: 15, weight: .medium, design: .rounded))

            }

            Spacer()

            Image(systemName: appState.isSaved(item) ? "bookmark.fill" : "bookmark")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(appState.isSaved(item) ? orange : .secondary)
        }
        .contextMenu {
            Button(
                appState.isSaved(item) ? "Remove from Saved" : "Save for Later",
                systemImage: "bookmark"
            ) {
                appState.toggleSaved(item)
            }
            if !isComment {
                Link("Open Article", destination: item.articleURL ?? item.discussionURL)
            }
            Link("Open Discussion", destination: item.discussionURL)
            ShareLink(item: item.articleURL ?? item.discussionURL)
        }
    }
}

/// A compact row for a saved comment. Comments do not have a rank, score, or
/// article host, so they get a focused layout while sharing the table shell
/// with stories.
struct IOSCommentRow: View {
    let item: Item

    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left")
                    .accessibilityHidden(true)

                Text("Comment by \(item.by ?? "Deleted user")")
                    .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: "bookmark.fill")
                    .accessibilityLabel("Saved")
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)

            ItemRowTitle(item: item)
                .font(.system(size: 15, design: .rounded))
                .foregroundStyle(appState.readIDs.contains(item.id) ? .secondary : .primary)
                .lineLimit(4)

            Text(item.timeStringRepresentation ?? "")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button(
                appState.isSaved(item) ? "Remove Comment from Saved" : "Save Comment",
                systemImage: "bookmark"
            ) {
                appState.toggleSaved(item)
            }

            Link("Open Discussion", destination: item.discussionURL)
            ShareLink(item: item.discussionURL)
        }
    }
}

#if DEBUG
    #Preview("iOS story row", traits: .fixedLayout(width: 390, height: 150)) {
        IOSStoryRow(row: PreviewData.rows[0])
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .background(Color(.systemBackground))
            .environment(PreviewData.appState())
            .preferredColorScheme(.light)
    }

    #Preview("iOS story row · long title", traits: .fixedLayout(width: 390, height: 190)) {
        IOSStoryRow(row: PreviewData.rows[1])
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .background(Color(.systemBackground))
            .environment(PreviewData.appState())
            .preferredColorScheme(.light)
    }
#endif
