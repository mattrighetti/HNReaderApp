import SwiftUI

struct CommentTextView<Actions: View>: View {
    let html: String
    let state: CommentRowState
    let replyingTo: String?
    let showsActions: Bool
    let actions: Actions

    private var canExpand: Bool {
        html.count > CommentThreadLayout.expansionThreshold
    }

    private var maximumNumberOfLines: Int? {
        canExpand && !state.textExpanded ? CommentThreadLayout.collapsedLineLimit : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let replyingTo {
                Text("Replying to \(replyingTo)")
                    .font(.system(size: CommentThreadLayout.metadataFontSize))
                    .foregroundStyle(.secondary)
            }

            TextKitCommentText(
                attributed: state.attributedText,
                maximumNumberOfLines: maximumNumberOfLines
            )

            if canExpand || showsActions {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    if canExpand {
                        Button(state.textExpanded ? "Show less" : "Read more") {
                            state.textExpanded.toggle()
                        }
                        .clickableCursor()
                        .buttonStyle(.plain)
                        .font(.system(size: CommentThreadLayout.actionFontSize, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        #if os(iOS)
                            .frame(minHeight: CommentThreadLayout.touchTarget)
                            .contentShape(Rectangle())
                        #endif
                    }

                    actions
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: html) {
            await state.prepareText(html)
        }
    }
}

private struct CommentTextPreview: View {
    let html: String
    var replyingTo: String?
    @State private var state = CommentRowState()

    var body: some View {
        CommentTextView(
            html: html, state: state, replyingTo: replyingTo, showsActions: false, actions: EmptyView())
    }
}

#Preview("Comment text · Quotes", traits: .fixedLayout(width: 390, height: 430)) {
    CommentTextPreview(
        html: """
            <p>&gt; The best interfaces make the conversation easy to follow, even when the quoted passage wraps onto another line.</p>
            <p>I agree. A restrained rule is enough to distinguish the quoted material without turning it into a card.</p>
            <p>&gt; A second quote should receive its own marker.</p>
            <p>And paragraphs should have a little breathing room between them.</p>
            """
    )
    .padding(20)
}

#Preview("Comment text · HN formatting", traits: .fixedLayout(width: 390, height: 560)) {
    ScrollView {
        CommentTextPreview(
            html: #"""
                <p>Hacker News comments are mostly plain text, but they can contain <i>emphasis</i>, <b>strong text</b>, and <a href="https://news.ycombinator.com/formatdoc">links</a>.</p>
                <p>Paragraphs should keep their breathing room, while escaped characters such as <code>&lt;T&gt;</code> remain readable.</p>
                <pre><code>struct Story {
                    let id: Int
                    let title: String

                    func summary() -&gt; String {
                        "\(id): \(title)"
                    }
                }</code></pre>
                <p>&gt; Quoted text receives a compact rule without losing selection.</p>
                """#
        )
        .padding(20)
    }
}

#Preview("Comment text · Code and links", traits: .fixedLayout(width: 640, height: 420)) {
    CommentTextPreview(
        html: """
            <p>I reduced the example to this:</p>
            <pre><code>let values = [1, 2, 3]
                .map { $0 * 2 }
                .filter { $0 &gt; 2 }

            print(values) // [4, 6]</code></pre>
            <p>The relevant behavior is described in <a href="https://developer.apple.com/documentation/swift">the Swift documentation</a>.</p>
            """
    )
    .padding(24)
}

#Preview("Comment text · Dark", traits: .fixedLayout(width: 390, height: 360)) {
    CommentTextPreview(
        html: """
            <p>&gt; Quotes should remain visible in dark mode.</p>
            <p>A dark-mode sample with <i>emphasis</i>, <code>inline code</code>, and a preformatted block:</p>
            <pre><code>if isReadable {
                render(comment)
            }</code></pre>
            """,
        replyingTo: "pg"
    )
    .padding(20)
    .preferredColorScheme(.dark)
}
