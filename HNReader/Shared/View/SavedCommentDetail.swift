import SwiftUI

/// Open the saved snapshot immediately, including when the device is offline.
struct SavedCommentDetail: View {
    let item: Item
    var previewThreads: [Int: [Item]]? = nil

    @Environment(AppState.self) private var appState

    private var saveLabel: some View {
        appState.isSaved(item)
            ? Label("Remove Comment from Saved", systemImage: "bookmark.fill")
            : Label("Save Comment", systemImage: "bookmark")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CommentView(item: item, previewThreads: previewThreads)

                Link("View Comment on Hacker News", destination: item.discussionURL)
                    .clickableCursor()
                    .font(.callout)
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(PlatformColors.textBackground)
        .toolbar {
            Button {
                appState.toggleSaved(item)
            } label: {
                saveLabel
            }
            .clickableCursor()

            ShareLink(item: item.discussionURL)
                .clickableCursor()
        }
        .task {
            appState.markRead(item)
        }
    }
}
