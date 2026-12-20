import SwiftUI

struct StoryRowView: View {
    let row: StoryRow
    var configuration = StoryRowConfiguration.standard
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var item: Item { row.item }
    private let orange = Color(hue: 0.06, saturation: 0.88, brightness: 0.78)

    var body: some View {
        Group {
            if item.type == .comment {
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

                    StoryRowTitle(item: item)
                        .font(.system(size: 15, design: .rounded))
                        .foregroundStyle(appState.readIDs.contains(item.id) ? .secondary : .primary)
                        .lineLimit(4)

                    Text(item.timeStringRepresentation ?? "")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            } else {
                let isSaved = appState.isSaved(item)
                HStack(alignment: .firstTextBaseline) {
                    if configuration.showsRank {
                        Text("\(row.rank)")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary.opacity(0.82))
                    }

                    VStack(alignment: .leading) {
                        Text(item.urlHost ?? "news.ycombinator.com")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.bottom, 1)

                        StoryRowTitle(item: item)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(appState.readIDs.contains(item.id) ? .secondary : .primary)
                            .lineLimit(3)

                        HStack(spacing: 9) {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up")
                                Text("\(item.score ?? 0)")
                            }
                            .foregroundStyle(orange)

                            HStack(spacing: 3) {
                                Image(systemName: "bubble.left")
                                Text("\(item.descendants ?? 0)")
                            }
                            .padding(.vertical, 1)

                            Text("\(item.by ?? "unknown") · \(item.timeStringRepresentation ?? "")")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    }

                    Spacer()

                    Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isSaved ? orange : .secondary)
                }
            }
        }
        .contextMenu { StoryRowMenu(item: item) }
        .padding(.horizontal, 24)
        .padding(.vertical, horizontalSizeClass == .regular ? 12 : 8)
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
