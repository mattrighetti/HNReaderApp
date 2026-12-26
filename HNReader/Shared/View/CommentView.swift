import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

enum CommentThreadLayout {
    #if os(macOS)
        static let bodyFontSize: CGFloat = 13
        static let bodyLineSpacing: CGFloat = 3
        static let avatarSize: CGFloat = 20
        static let headerHeight: CGFloat = 22
        static let contentSpacing: CGFloat = 8
        static let childIndent: CGFloat = 24
        static let headerFontSize: CGFloat = 11
        static let metadataFontSize: CGFloat = 10
        static let actionFontSize: CGFloat = 10
        static let touchTarget: CGFloat = 22
    #else
        static let bodyFontSize: CGFloat = 16
        static let bodyLineSpacing: CGFloat = 5
        static let avatarSize: CGFloat = 22
        static let headerHeight: CGFloat = 36
        static let contentSpacing: CGFloat = 10
        static let childIndent: CGFloat = 20
        static let headerFontSize: CGFloat = 13
        static let metadataFontSize: CGFloat = 12
        static let actionFontSize: CGFloat = 13
        static let touchTarget: CGFloat = 32
    #endif

    static let verticalPadding: CGFloat = 10
    static let collapsedLineLimit = 8
    static let expansionThreshold = 800
    static let maximumIndentDepth = 5
    static let lineWidth: CGFloat = 1

    static var bodyIndent: CGFloat {
        childIndent + 4
    }

    static var spineX: CGFloat {
        avatarSize / 2
    }

    static var childAvatarCenterY: CGFloat {
        verticalPadding + headerHeight / 2
    }

    static func avatarColor(for author: String) -> Color {
        let hue = author.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }
        return Color(hue: Double(hue) / 360, saturation: 0.45, brightness: 0.8)
    }

    static func lineColor(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.27, green: 0.28, blue: 0.30)
            : Color(red: 0.79, green: 0.80, blue: 0.82)
    }
}

// MARK: - Discussion state

/// Owns the state for one discussion. Both platforms look up comments by ID
/// so a view can disappear and return without losing its expanded replies.
@MainActor
@Observable
final class CommentThreadStore {
    @ObservationIgnored private var rows: [Int: CommentRowState] = [:]
    let replyPage: ([Int], Int) async throws -> CommentPage

    /// Apply the global toggle to existing rows and use it as the default for new ones.
    var collapsed: Bool {
        didSet {
            for row in rows.values { row.isCollapsed = collapsed }
        }
    }

    init(
        collapsed: Bool = false,
        replyPage: @escaping ([Int], Int) async throws -> CommentPage = { ids, offset in
            try await NewsService.shared.commentPage(ids: ids, offset: offset, pageSize: 15)
        }
    ) {
        self.collapsed = collapsed
        self.replyPage = replyPage
    }

    /// Format text before inserting a page. Otherwise the list first measures
    /// empty rows and shifts the scroll position as each comment fills in.
    func prepare(_ comments: [Item]) async {
        for comment in comments {
            guard !Task.isCancelled else { return }

            if let html = comment.text {
                await state(for: comment).prepareText(html)
            }
        }
    }

    func state(
        for item: Item,
        initialReplies: [Item]? = nil,
        expanded: Bool = false
    ) -> CommentRowState {
        if let row = rows[item.id] { return row }

        let row = CommentRowState()
        row.isCollapsed = collapsed
        row.repliesExpanded = expanded

        if let initialReplies {
            row.replies = initialReplies.filter(\.isVisibleComment)
            row.nextOffset = item.kids?.count ?? 0
        }

        rows[item.id] = row
        return row
    }
}

@MainActor
@Observable
final class CommentRowState {
    // Collapsing the whole comment hides its contents but preserves both
    // the reader's text expansion and their choice to show replies.
    var isCollapsed = false
    var repliesExpanded = false
    var textExpanded = false

    var replies: [Item] = []
    var nextOffset = 0
    var errorMessage: String?

    // A button tap advances the attempt. A recycled footer can start a new
    // task for that same attempt, so each in-flight request also has a UUID.
    var replyAttempt = 0
    private var completedAttempt = 0
    private var activeRequest: UUID?

    var isLoading: Bool { activeRequest != nil }
    var showsReplyPlaceholder: Bool { isLoading || (nextOffset == 0 && errorMessage == nil) }

    private(set) var attributedText = NSAttributedString(string: "")
    @ObservationIgnored private var renderedHTML: String?

    func prepareText(_ html: String) async {
        guard renderedHTML != html, !Task.isCancelled else { return }

        let rendered = await CommentTextFormatter.render(
            html: html,
            fontSize: CommentThreadLayout.bodyFontSize,
            lineSpacing: CommentThreadLayout.bodyLineSpacing
        )

        guard !Task.isCancelled else { return }

        renderedHTML = html
        attributedText = rendered
    }

    /// Opening a thread requests its first page. After that, redisplaying the
    /// footer should only resume unfinished work or honor an explicit request.
    func needsReplyPage(for item: Item) -> Bool {
        !isCollapsed
            && repliesExpanded
            && nextOffset < (item.kids?.count ?? 0)
            && (nextOffset == 0 || completedAttempt != replyAttempt)
    }

    func loadReplies(for item: Item, threads: CommentThreadStore) async {
        guard needsReplyPage(for: item) else { return }

        let attempt = replyAttempt
        let request = UUID()
        activeRequest = request
        errorMessage = nil

        defer {
            if activeRequest == request { activeRequest = nil }
        }

        do {
            let page = try await threads.replyPage(item.kids ?? [], nextOffset)
            await threads.prepare(page.comments)

            // The thread may have closed or a newer task may have taken over
            // while we were fetching and formatting the replies.
            guard activeRequest == request,
                  replyAttempt == attempt,
                  repliesExpanded,
                  !isCollapsed,
                  !Task.isCancelled
            else { return }

            replies += page.comments
            nextOffset = page.nextOffset
            completedAttempt = attempt
        } catch {
            guard activeRequest == request, !Task.isCancelled else { return }

            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Visible rows

/// A comment and its reply footer share state but need distinct list identities.
struct DiscussionRow: Identifiable {
    enum ID: Hashable {
        case comment(Int)
        case more(Int)
    }

    let item: Item
    let state: CommentRowState

    let depth: Int
    let parentAuthor: String?

    // Each flag corresponds to one indentation column. A true flag keeps
    // that column's line open for another sibling or a reply footer.
    let branches: [Bool]
    let isFooter: Bool
    let continuesBelow: Bool

    var id: ID { isFooter ? .more(item.id) : .comment(item.id) }

    var indent: CGFloat { CGFloat(branches.count) * CommentThreadLayout.childIndent }
    var replyingTo: String? { depth > CommentThreadLayout.maximumIndentDepth ? parentAuthor : nil }

    /// The cursor counts every fetched ID, including deleted or hidden replies.
    @MainActor var replyCount: Int {
        state.replies.count + max(0, (item.kids?.count ?? 0) - state.nextOffset)
    }

    static func replyLabel(count: Int, expanded: Bool) -> String {
        if expanded { return "Hide replies" }
        return "\(count) \(count == 1 ? "reply" : "replies")"
    }

    var lines: ThreadLines {
        ThreadLines(branches: branches, depth: depth, isFooter: isFooter, continuesBelow: continuesBelow)
    }
}

extension CommentThreadStore {
    /// Walk expanded threads in reading order. Emit each parent's pagination
    /// control after its last visible descendant so it stays with that thread.
    func visibleRows(
        _ roots: [Item],
        previewThreads: [Int: [Item]]? = nil,
        expandPreview: Bool = false
    ) -> [DiscussionRow] {
        var result: [DiscussionRow] = []

        func append(
            _ item: Item,
            depth: Int,
            parent: String?,
            branches: [Bool],
            followsAtLimit: Bool = false
        ) {
            let row = state(for: item, initialReplies: previewThreads?[item.id], expanded: expandPreview)
            let more = row.nextOffset < (item.kids?.count ?? 0)
            let expanded = !row.isCollapsed && row.repliesExpanded && (more || !row.replies.isEmpty)
            let atLimit = depth >= CommentThreadLayout.maximumIndentDepth

            result.append(
                DiscussionRow(
                    item: item, state: row,
                    depth: depth, parentAuthor: parent,
                    branches: branches, isFooter: false,
                    continuesBelow: expanded || followsAtLimit
                )
            )

            guard expanded else { return }

            // Depth keeps increasing after indentation stops. Carry the remaining
            // siblings forward so the line between aligned avatars ends only once.
            for (index, child) in row.replies.enumerated() {
                let continues = more || index < row.replies.count - 1

                append(
                    child,
                    depth: depth + 1,
                    parent: item.by ?? "Deleted user",
                    branches: atLimit ? branches : branches + [continues],
                    followsAtLimit: atLimit && (continues || followsAtLimit)
                )
            }

            if more {
                result.append(
                    DiscussionRow(
                        item: item, state: row,
                        depth: depth, parentAuthor: parent,
                        branches: branches, isFooter: true,
                        continuesBelow: followsAtLimit
                    )
                )
            }
        }

        for root in roots {
            append(root, depth: 0, parent: nil, branches: [])
        }

        return result
    }
}

// MARK: - SwiftUI comments

/// Renders a thread in the macOS discussion or a standalone comment view.
struct CommentView: View {
    let item: Item
    var storyAuthor: String? = nil
    var storyTitle: String? = nil
    var threads: CommentThreadStore? = nil
    var previewThreads: [Int: [Item]]? = nil
    var expandPreview = false
    var showsContextAction = false

    @State private var localThreads = CommentThreadStore()

    var body: some View {
        let store = threads ?? localThreads
        VStack(alignment: .leading, spacing: 0) {
            ForEach(store.visibleRows([item], previewThreads: previewThreads, expandPreview: expandPreview)) { row in
                DiscussionCell(
                    row: row, threads: store, storyAuthor: storyAuthor, storyTitle: storyTitle,
                    showsContextAction: showsContextAction && row.depth == 0
                )
            }
        }
    }
}

/// Renders one SwiftUI row. The iOS collection view also hosts this view
/// for reply pagination, keeping the load and retry behavior shared.
struct DiscussionCell: View {
    let row: DiscussionRow
    let threads: CommentThreadStore
    let storyAuthor: String?
    let storyTitle: String?
    var showsContextAction = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppState.self) private var appState
    #if os(iOS)
        @State private var imageExport: CommentImageSnapshot?
    #endif

    private var item: Item { row.item }
    private var state: CommentRowState { row.state }
    private var authorAccessibilityLabel: String {
        guard let username = item.by else { return "Deleted user" }
        let suffix = item.isByOriginalPoster(storyAuthor) ? ", original poster" : ""
        return "View \(username)’s profile\(suffix)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if row.isFooter {
                footer
                    .task(id: state.replyAttempt) {
                        await state.loadReplies(for: item, threads: threads)
                    }
            } else {
                comment
                    .padding(.vertical, CommentThreadLayout.verticalPadding)
            }
        }
        .padding(.leading, row.indent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            row.lines
                .stroke(
                    CommentThreadLayout.lineColor(for: colorScheme),
                    style: StrokeStyle(
                        lineWidth: CommentThreadLayout.lineWidth, lineCap: .butt, lineJoin: .round
                    )
                )
                .allowsHitTesting(false)
        }
    }

    private var comment: some View {
        VStack(alignment: .leading, spacing: CommentThreadLayout.contentSpacing) {
            // Header
            HStack(spacing: 8) {
                let isOP = item.isByOriginalPoster(storyAuthor)
                let authorIdentity = CommentAuthor(item: item, isOriginalPoster: isOP)
                if let username = item.by {
                    NavigationLink {
                        UserDetailView(username: username)
                    } label: {
                        authorIdentity
                    }
                    .clickableCursor()
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .accessibilityLabel(authorAccessibilityLabel)
                } else {
                    authorIdentity
                }

                if let time = item.timeStringRepresentation {
                    Text("· \(time)")
                        .font(.system(size: CommentThreadLayout.metadataFontSize))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                Spacer(minLength: 4)

                Button {
                    appState.toggleSaved(item)
                } label: {
                    Label(
                        appState.isSaved(item) ? "Saved" : "Save",
                        systemImage: appState.isSaved(item) ? "bookmark.fill" : "bookmark"
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: CommentThreadLayout.touchTarget)
                    .contentShape(Rectangle())
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .font(.system(size: CommentThreadLayout.actionFontSize, weight: .semibold))
                .foregroundStyle(appState.isSaved(item) ? Color.accentColor : .secondary)
                .accessibilityLabel(appState.isSaved(item) ? "Remove Comment from Saved" : "Save Comment")
                .accessibilityIdentifier("comment.save.\(item.id)")

                Button {
                    state.isCollapsed.toggle()
                } label: {
                    Image(systemName: state.isCollapsed ? "plus" : "minus")
                        .font(
                            .system(size: CommentThreadLayout.metadataFontSize, weight: .semibold)
                        )
                        .foregroundStyle(.secondary)
                        .frame(
                            width: CommentThreadLayout.touchTarget,
                            height: CommentThreadLayout.touchTarget
                        )
                        .accessibilityHidden(true)
                        .contentShape(Rectangle())
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .help(state.isCollapsed ? "Expand comment" : "Collapse comment and replies")
                .accessibilityLabel(state.isCollapsed ? "Expand comment" : "Collapse comment and replies")
                .accessibilityHint(
                    state.isCollapsed ? "Expands this comment" : "Collapses this comment and its replies"
                )
            }
            .frame(height: CommentThreadLayout.headerHeight)

            // Comment and actions
            if !state.isCollapsed {
                let actions = CommentActions(row: row, showsContextAction: showsContextAction)
                Group {
                    if let text = item.text {
                        CommentTextView(
                            html: text, state: state, replyingTo: row.replyingTo,
                            showsActions: hasActions, actions: actions
                        )
                    } else {
                        actions
                    }
                }
                .padding(.leading, CommentThreadLayout.bodyIndent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button(
                appState.isSaved(item) ? "Remove Comment from Saved" : "Save Comment",
                systemImage: appState.isSaved(item) ? "bookmark.fill" : "bookmark"
            ) {
                appState.toggleSaved(item)
            }

            Link(destination: item.discussionURL) {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }

            ShareLink(item: item.discussionURL) {
                Label("Share Comment", systemImage: "square.and.arrow.up")
            }

            #if os(iOS)
                if CommentImageSnapshot.canExport(item) {
                    Button("Share as Image", systemImage: "photo") {
                        imageExport = CommentImageSnapshot(item: item, articleTitle: storyTitle)
                    }
                    .accessibilityIdentifier("comment.image.export.\(item.id)")
                }
            #endif

            Button {
                #if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.discussionURL.absoluteString, forType: .string)
                #else
                    UIPasteboard.general.url = item.discussionURL
                #endif
            } label: {
                Label("Copy Comment Link", systemImage: "doc.on.doc")
            }

            Divider()

            Button {
                state.isCollapsed.toggle()
            } label: {
                Label(
                    state.isCollapsed ? "Expand Comment" : "Collapse Comment",
                    systemImage: state.isCollapsed ? "plus" : "minus"
                )
            }
        }
        #if os(iOS)
        .sheet(item: $imageExport) { snapshot in
            CommentImageExportView(snapshot: snapshot)
        }
        #endif
    }

    @ViewBuilder
    private var footer: some View {
        if state.showsReplyPlaceholder {
            #if os(iOS)
                CommentPlaceholder(index: 1, label: "Loading replies")
                    .padding(.leading, CommentThreadLayout.childIndent)
            #else
                ProgressView("Loading replies…")
                    .font(.system(size: CommentThreadLayout.metadataFontSize))
                    .controlSize(.small)
                    .padding(.leading, CommentThreadLayout.bodyIndent)
                    .padding(.vertical, 12)
            #endif
        } else if let error = state.errorMessage {
            VStack(alignment: .leading, spacing: 6) {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Retry Replies") {
                    state.replyAttempt += 1
                }
                .clickableCursor()
                .font(.system(size: CommentThreadLayout.actionFontSize, weight: .medium))
                .buttonStyle(.plain)
                .frame(minHeight: CommentThreadLayout.touchTarget)
            }
            .padding(.leading, CommentThreadLayout.bodyIndent)
            .padding(.vertical, 10)
        } else {
            Button {
                state.replyAttempt += 1
            } label: {
                Label("More replies", systemImage: "arrow.turn.down.right")
                    .font(.system(size: CommentThreadLayout.actionFontSize, weight: .medium))
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .padding(.leading, CommentThreadLayout.bodyIndent)
            .frame(minHeight: CommentThreadLayout.touchTarget)
        }
    }

    private var hasActions: Bool {
        #if os(macOS)
            true
        #else
            row.replyCount > 0
        #endif
    }
}

private struct CommentAuthor: View {
    let item: Item
    let isOriginalPoster: Bool

    private var avatar: some View {
        let author = item.by ?? "Deleted user"
        let color = CommentThreadLayout.avatarColor(for: author)
        return Text(String(author.prefix(1)).uppercased())
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: CommentThreadLayout.avatarSize, height: CommentThreadLayout.avatarSize)
            .background(color.opacity(0.13), in: Circle())
            .overlay {
                Circle()
                    .strokeBorder(color.opacity(0.2), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 8) {
            avatar

            AuthorName(item: item, fallback: "Deleted user")
                .font(.system(size: CommentThreadLayout.headerFontSize, weight: .semibold))
                .lineLimit(1)

            if isOriginalPoster {
                Text("OP")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .fixedSize()
            }
        }
    }
}

private struct CommentActions: View {
    let row: DiscussionRow
    let showsContextAction: Bool

    private var replyButton: some View {
        let expanded = row.state.repliesExpanded
        let label = DiscussionRow.replyLabel(count: row.replyCount, expanded: expanded)
        return Button {
            row.state.repliesExpanded.toggle()
        } label: {
            Label(label, systemImage: expanded ? "chevron.up" : "bubble.left")
                .frame(minHeight: CommentThreadLayout.touchTarget)
                .contentShape(Rectangle())
        }
        .clickableCursor()
        .foregroundStyle(Color.accentColor)
        .accessibilityHint(expanded ? "Collapses this comment thread" : "Expands this comment thread")
    }

    var body: some View {
        #if os(macOS)
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                if row.replyCount > 0 { replyButton }

                Link(destination: row.item.discussionURL) {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                .clickableCursor()
                .help("Open this comment on Hacker News to reply")

                ShareLink(item: row.item.discussionURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .clickableCursor()

                if showsContextAction {
                    NavigationLink {
                        HNCommentContextView(comment: row.item)
                    } label: {
                        Label("Context", systemImage: "arrow.turn.up.left")
                    }
                    .clickableCursor()
                }

                Spacer(minLength: 0)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        #else
            if row.replyCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    replyButton
                    Spacer(minLength: 0)
                }
                .font(.system(size: CommentThreadLayout.actionFontSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            if showsContextAction {
                NavigationLink {
                    HNCommentContextView(comment: row.item)
                } label: {
                    Label("Context", systemImage: "arrow.turn.up.left")
                        .frame(minHeight: CommentThreadLayout.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(size: CommentThreadLayout.actionFontSize, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            }
        #endif
    }
}

// MARK: - Thread connectors

/// Shared by SwiftUI's overlay and the iOS cell's shape layer. Each row draws
/// its own segment so the lines stay connected as neighboring cells are reused.
struct ThreadLines: Shape, Equatable {
    let branches: [Bool]
    let depth: Int
    let isFooter: Bool
    let continuesBelow: Bool

    func path(in rect: CGRect) -> Path {
        typealias Metrics = CommentThreadLayout
        var path = Path()

        // Continue ancestor lines across the row. Only the immediate parent's
        // column turns toward this avatar.
        for (index, continues) in branches.enumerated() {
            let joinsChild = !isFooter && index == depth - 1
            guard continues || joinsChild else { continue }

            let left = CGFloat(index) * Metrics.childIndent
            let spine = left + Metrics.spineX
            let elbow = min(Metrics.childAvatarCenterY, rect.height)
            let radius = min(8, elbow)

            path.move(to: CGPoint(x: spine, y: 0))
            path.addLine(to: CGPoint(x: spine, y: continues ? rect.height : elbow - radius))

            if joinsChild {
                path.move(to: CGPoint(x: spine, y: elbow - radius))
                path.addQuadCurve(
                    to: CGPoint(x: spine + radius, y: elbow),
                    control: CGPoint(x: spine, y: elbow)
                )
                path.addLine(to: CGPoint(x: left + Metrics.childIndent - 2, y: elbow))
            }
        }

        // At the indent limit, deeper replies share the avatar column. Leave
        // a gap around each avatar and draw straight through a footer if needed.
        let x = CGFloat(branches.count) * Metrics.childIndent + Metrics.spineX
        let center = Metrics.childAvatarCenterY
        let gap = Metrics.avatarSize / 2 + 3

        if isFooter {
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: continuesBelow ? rect.height : rect.midY))
        } else {
            if depth > Metrics.maximumIndentDepth {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: center - gap))
            }

            if continuesBelow {
                path.move(to: CGPoint(x: x, y: center + gap))
                path.addLine(to: CGPoint(x: x, y: rect.height))
            }
        }

        return path
    }
}

#if DEBUG
    struct CommentsPreview: View {
        @State private var store: CommentThreadStore
        @State private var appState = PreviewData.appState()

        private let comments: [Item]
        private let threads: [Int: [Item]]

        init(collapsed: Bool = false) {
            _store = State(initialValue: CommentThreadStore(collapsed: collapsed))

            comments = PreviewData.comments
            threads = PreviewData.threads
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Discussion")
                        .font(.system(size: 15, weight: .semibold))

                    Text("6 comments")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button(store.collapsed ? "Expand threads" : "Collapse threads") {
                        store.collapsed.toggle()
                    }
                    .clickableCursor()
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(comments.filter { $0.parent == nil }) { comment in
                        CommentView(
                            item: comment,
                            storyAuthor: "alex",
                            threads: store,
                            previewThreads: threads,
                            expandPreview: true
                        )

                        Divider()
                            .padding(.vertical, 4)
                    }
                }
            }
            .padding(20)
            .background(PlatformColors.textBackground)
            .environment(appState)
        }
    }

    #Preview("Comment threads · Dark", traits: .fixedLayout(width: 640, height: 780)) {
        ScrollView {
            CommentsPreview()
        }
        .preferredColorScheme(.dark)
    }

    #Preview("Comment threads · Light", traits: .fixedLayout(width: 640, height: 780)) {
        ScrollView {
            CommentsPreview()
        }
        .preferredColorScheme(.light)
    }

    #Preview("Comment threads · Deep replies", traits: .fixedLayout(width: 640, height: 800)) {
        ScrollView {
            if let root = PreviewData.deepComments.first {
                CommentView(
                    item: root,
                    storyAuthor: root.by,
                    previewThreads: PreviewData.deepThreads,
                    expandPreview: true
                )
                .padding(20)
                .environment(PreviewData.appState())
            }
        }
        .preferredColorScheme(.dark)
    }

    #Preview("Comment threads · Collapsed", traits: .fixedLayout(width: 640, height: 240)) {
        CommentsPreview(collapsed: true)
            .preferredColorScheme(.dark)
    }

    #Preview("Comment · Read more and replies", traits: .fixedLayout(width: 390, height: 600)) {
        let text = String(
            repeating: "<p>A longer comment keeps the discussion readable, with text expansion and replies available together below the message.</p>",
            count: 10
        )
        let fixture: [String: Any] = [
            "id": 800, "type": "comment", "by": "alex", "text": text,
            "kids": [401, 402], "time": Int(Date().addingTimeInterval(-3600).timeIntervalSince1970),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: fixture),
           let item = try? JSONDecoder().decode(Item.self, from: data)
        {
            ScrollView {
                CommentView(
                    item: item,
                    previewThreads: PreviewData.threads.merging([
                        800: PreviewData.threads[400] ?? [],
                    ]) { _, latest in latest }
                )
                .padding(20)
            }
            .environment(PreviewData.appState())
            .preferredColorScheme(.dark)
        }
    }

    #Preview("Saved comment", traits: .fixedLayout(width: 390, height: 600)) {
        if let comment = PreviewData.comments.first {
            NavigationStack {
                SavedCommentDetail(item: comment, previewThreads: PreviewData.threads)
            }
            .environment(PreviewData.appState())
        }
    }
#endif
