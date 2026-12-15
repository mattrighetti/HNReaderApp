import SwiftUI

#if DEBUG
    /// Local fixtures for exercising the real long-press and sharing flow without
    /// network requests or changing the user's saved items.
    struct CommentImageExportTestScene: View {
        let fixture: CommentImageExportFixture
        @State private var appState = PreviewData.appState(includeSavedStories: false)

        private var comment: Item {
            let text = fixture == .longCommentImage ? String(repeating: "<p>A longer conversation.</p>", count: 100)
                : "<p>A thoughtful comment worth sharing.</p><p>&gt; Keep the context.</p><p>Credit <i>the author</i>.</p>"
            let data = try! JSONSerialization.data(withJSONObject: [
                "id": 8863, "type": "comment", "by": "fixture_author", "text": text, "kids": [8864],
            ])
            return try! JSONDecoder().decode(Item.self, from: data)
        }

        private var reply: Item {
            try! JSONDecoder().decode(Item.self, from: Data(#"{"id":8864,"type":"comment","by":"fixture_reply","text":"<p>A reply worth sharing too.</p>"}"#.utf8))
        }

        var body: some View {
            NavigationStack {
                ScrollView {
                    CommentView(
                        item: comment, storyTitle: "Building tools people want",
                        previewThreads: [8863: [reply]], expandPreview: true)
                        .padding()
                }
                .navigationTitle("Comment fixture")
            }
            .environment(appState)
        }
    }
#endif
