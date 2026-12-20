import SwiftUI

struct StoryRowConfiguration: Equatable {
    var showsRank = true

    static let standard = Self()
    static let saved = Self(showsRank: false)
}

/// Decode comment HTML into an excerpt that each platform can style independently.
struct StoryRowTitle: View {
    let item: Item

    @State private var commentPreview = ""

    var body: some View {
        if item.type == .comment {
            Text(commentPreview)
                .task(id: item.text) {
                    let rendered = await HTMLText.renderNative(item.text ?? "Comment text unavailable.")
                    guard !Task.isCancelled else { return }
                    commentPreview = rendered.string.split(whereSeparator: \.isWhitespace)
                        .joined(separator: " ")
                }
        } else {
            Text(item.title ?? "Untitled story")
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
