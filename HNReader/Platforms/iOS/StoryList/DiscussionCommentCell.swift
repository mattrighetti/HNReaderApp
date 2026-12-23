import SwiftUI
import UIKit

/// Displays one comment at any depth. The discussion keeps the expansion
/// state and loaded replies when this cell scrolls offscreen.
final class DiscussionCommentCell: UICollectionViewCell {
    private typealias Metrics = CommentThreadLayout

    private var entry: DiscussionList.Entry?
    private var authorTask: Task<Void, Never>?
    private var openProfile: ((String) -> Void)?
    private weak var appState: AppState?

    // MARK: - Header

    private let avatar: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 9, weight: .semibold)
        label.layer.cornerRadius = Metrics.avatarSize / 2
        label.clipsToBounds = true
        label.isAccessibilityElement = false
        return label
    }()

    // Each button reads the current entry at tap time because the collection
    // view can reuse the cell for a different comment.
    private lazy var author: UIButton = {
        let button = UIButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: Metrics.headerFontSize, weight: .semibold)
        button.setTitleColor(.label, for: .normal)
        button.titleLabel?.lineBreakMode = .byTruncatingTail

        let action = UIAction { [weak self] _ in
            guard let name = self?.entry?.row.item.by else { return }
            self?.openProfile?(name)
        }
        button.addAction(action, for: .touchUpInside)

        return button
    }()

    private let opBadge: UILabel = {
        let label = UILabel()
        label.text = "OP"
        label.font = .systemFont(ofSize: 9, weight: .bold)
        label.textAlignment = .center
        label.textColor = .tintColor
        label.backgroundColor = UIColor.tintColor.withAlphaComponent(0.12)
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        label.isAccessibilityElement = false
        return label
    }()

    private let timestamp = DiscussionCommentCell.metadataLabel

    private lazy var save = Self.makeActionButton { [weak self] _ in
        guard let item = self?.entry?.row.item else { return }
        self?.appState?.toggleSaved(item)
    }

    private lazy var collapse: UIButton = {
        let button = UIButton(type: .system)
        button.tintColor = .secondaryLabel

        let action = UIAction { [weak self] _ in
            self?.entry?.row.state.isCollapsed.toggle()
        }
        button.addAction(action, for: .touchUpInside)

        return button
    }()

    // MARK: - Comment body

    private let context = DiscussionCommentCell.metadataLabel
    private let text = TextKitCommentText.makeTextView()

    private lazy var readMore = Self.makeActionButton { [weak self] _ in
        self?.entry?.row.state.textExpanded.toggle()
    }

    private lazy var replies = Self.makeActionButton { [weak self] _ in
        self?.entry?.row.state.repliesExpanded.toggle()
    }

    private let lines: CAShapeLayer = {
        let layer = CAShapeLayer()
        layer.fillColor = nil
        layer.lineWidth = Metrics.lineWidth
        layer.lineJoin = .round
        return layer
    }()

    // MARK: - Shared controls

    private static var metadataLabel: UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: Metrics.metadataFontSize)
        label.textColor = .secondaryLabel
        return label
    }

    private static func makeActionButton(_ handler: @escaping UIActionHandler) -> UIButton {
        let button = UIButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: Metrics.actionFontSize, weight: .semibold)
        button.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: Metrics.actionFontSize),
            forImageIn: .normal
        )
        button.addAction(UIAction(handler: handler), for: .touchUpInside)
        return button
    }

    // MARK: - Cell setup

    override init(frame: CGRect) {
        super.init(frame: frame)

        contentView.layer.addSublayer(lines)

        for child in [avatar, author, opBadge, timestamp, save, collapse, context, text, readMore, replies] {
            contentView.addSubview(child)
        }

        // The shape layer stores a resolved CGColor. Refresh it when appearance changes.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (cell: DiscussionCommentCell, _: UITraitCollection) in
            cell.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Reuse and configuration

    override func prepareForReuse() {
        super.prepareForReuse()

        authorTask?.cancel()
        entry = nil
        openProfile = nil
        text.selectedRange = NSRange(location: 0, length: 0)
    }

    /// Set each control's content and visibility on every update. UIKit can
    /// reconfigure a visible cell without calling prepareForReuse().
    func configure(
        _ entry: DiscussionList.Entry,
        storyAuthor: String?,
        appState: AppState,
        showProfile: @escaping (String) -> Void
    ) {
        let item = entry.row.item
        let needsAuthorUpdate = self.entry?.row.item != item || self.appState !== appState
        self.entry = entry
        self.appState = appState
        openProfile = showProfile

        let name = item.by ?? "Deleted user"
        let op = item.isByOriginalPoster(storyAuthor)
        accessibilityIdentifier = "comment.\(item.id)"

        let color = UIColor(Metrics.avatarColor(for: name))
        avatar.text = String(name.prefix(1)).uppercased()
        avatar.textColor = color
        avatar.backgroundColor = color.withAlphaComponent(0.13)

        opBadge.isHidden = !op
        if needsAuthorUpdate {
            configureAuthor(item, name: name, appState: appState)
        }
        author.accessibilityLabel = op ? "View \(name)’s profile, original poster" : "View \(name)’s profile"
        if item.by == nil { author.accessibilityLabel = name }
        timestamp.text = item.timeStringRepresentation.map { "· \($0)" }

        save.tintColor = entry.saved ? tintColor : .secondaryLabel
        save.setTitle(entry.saved ? " Saved" : " Save", for: .normal)
        save.setImage(UIImage(systemName: entry.saved ? "bookmark.fill" : "bookmark"), for: .normal)
        save.accessibilityIdentifier = "comment.save.\(item.id)"
        save.accessibilityLabel = entry.saved ? "Remove Comment from Saved" : "Save Comment"

        collapse.setImage(UIImage(systemName: entry.collapsed ? "plus" : "minus"), for: .normal)
        collapse.accessibilityLabel =
            entry.collapsed ? "Expand comment" : "Collapse comment and replies"
        collapse.accessibilityIdentifier = "comment.collapse.\(item.id)"

        // Once indentation stops increasing, the parent label identifies the reply target.
        context.text = entry.row.replyingTo.map { "Replying to \($0)" }
        context.isHidden = entry.collapsed || !entry.showsParent

        text.isHidden = entry.collapsed || entry.text.length == 0
        TextKitCommentText.configure(
            text,
            attributed: entry.text,
            maximumNumberOfLines: entry.lineLimit
        )

        readMore.isHidden = entry.collapsed || !entry.canExpand
        readMore.accessibilityIdentifier = "comment.text.\(item.id)"
        readMore.setTitle(entry.textExpanded ? "Show less" : "Read more", for: .normal)

        replies.isHidden = entry.collapsed || entry.replyCount == 0
        let label = DiscussionRow.replyLabel(count: entry.replyCount, expanded: entry.expanded)
        replies.setTitle(" " + label, for: .normal)
        replies.setImage(
            UIImage(systemName: entry.expanded ? "chevron.up" : "bubble.left"),
            for: .normal
        )
        replies.accessibilityIdentifier = "comment.replies.\(item.id)"

        setNeedsLayout()
    }

    private func configureAuthor(_ item: Item, name: String, appState: AppState) {
        authorTask?.cancel()
        // The entire comment already fades in. Avoid a second crossfade on the system button.
        UIView.performWithoutAnimation {
            author.setTitle(name, for: .normal)
            author.isEnabled = item.by != nil
            author.setTitleColor(.label, for: .normal)
            author.accessibilityValue = nil
            author.layoutIfNeeded()
        }

        authorTask = Task { [weak self] in
            guard await appState.isNewAuthor(item), !Task.isCancelled, let self else { return }
            UIView.performWithoutAnimation {
                self.author.setTitleColor(.newAccount, for: .normal)
                self.author.layoutIfNeeded()
            }
            author.accessibilityValue = "New account when posted"
        }
    }

    // MARK: - Measurement and layout

    /// Measure rows before they scroll into view. Keep the text width, line limit
    /// and space for optional controls in sync with configure() and layoutSubviews().
    static func height(
        for entry: DiscussionList.Entry,
        width: CGFloat,
        using measuringText: UITextView
    ) -> CGFloat {
        if entry.loadingReplies { return CommentPlaceholder.height(at: 1) }
        // The reply footer needs room for both the error message and retry button.
        if entry.row.isFooter { return entry.error == nil ? 48 : 96 }

        var height = Metrics.verticalPadding * 2 + Metrics.headerHeight
        if entry.collapsed { return height }

        height += Metrics.contentSpacing
        if entry.showsParent { height += 24 }

        if entry.text.length > 0 {
            TextKitCommentText.configure(
                measuringText,
                attributed: entry.text,
                maximumNumberOfLines: entry.lineLimit
            )

            let available = max(1, width - entry.row.indent - Metrics.bodyIndent)
            height += ceil(
                measuringText.sizeThatFits(
                    CGSize(width: available, height: .greatestFiniteMagnitude)
                ).height
            )
        }

        if entry.hasActions { height += 8 + Metrics.touchTarget }

        return height
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        guard let entry else { return }

        let width = contentView.bounds.width
        let top = Metrics.verticalPadding
        let h = Metrics.headerHeight
        let x = entry.row.indent
        let target = Metrics.touchTarget

        // Place the header controls at both edges before fitting the author and time.
        avatar.frame = CGRect(
            x: x, y: top + (h - Metrics.avatarSize) / 2,
            width: Metrics.avatarSize, height: Metrics.avatarSize
        )

        collapse.frame = CGRect(x: width - target, y: top, width: target, height: h)
        let saveWidth = ceil(save.intrinsicContentSize.width) + 8
        save.frame = CGRect(x: collapse.frame.minX - saveWidth, y: top, width: saveWidth, height: h)

        // Keep the OP badge visible even if a deeply nested name truncates.
        let authorX = avatar.frame.maxX + 8
        let badgeWidth = opBadge.isHidden ? 0 : ceil(opBadge.intrinsicContentSize.width) + 10
        let badgeSpace = opBadge.isHidden ? 0 : badgeWidth + 6
        let space = max(0, save.frame.minX - authorX - 4 - badgeSpace)
        let timeWidth = ceil(timestamp.intrinsicContentSize.width)
        timestamp.isHidden = space < timeWidth + 56

        let authorWidth = min(
            ceil(author.intrinsicContentSize.width),
            timestamp.isHidden ? space : space - timeWidth - 8
        )
        author.frame = CGRect(x: authorX, y: top, width: authorWidth, height: h)
        opBadge.frame = CGRect(x: author.frame.maxX + 6, y: top + (h - 16) / 2, width: badgeWidth, height: 16)
        timestamp.frame = CGRect(x: author.frame.maxX + badgeSpace + 8, y: top, width: max(0, timeWidth), height: h)

        // The text fills the gap between the optional parent label and the action row.
        let left = x + Metrics.bodyIndent
        let available = max(1, width - left)
        let bodyY = top + h + Metrics.contentSpacing
        context.frame = CGRect(x: left, y: bodyY, width: available, height: 16)

        let textY = bodyY + (entry.showsParent ? 24 : 0)
        let bottom = contentView.bounds.height - top
        let textBottom = bottom - (entry.hasActions ? target + 8 : 0)
        text.frame = CGRect(x: left, y: textY, width: available, height: max(0, textBottom - textY))

        let moreWidth = ceil(readMore.intrinsicContentSize.width)
        readMore.frame = CGRect(x: left, y: bottom - target, width: moreWidth, height: target)

        let replyX = readMore.isHidden ? left : readMore.frame.maxX + 16
        replies.frame = CGRect(
            x: replyX, y: bottom - target,
            width: min(ceil(replies.intrinsicContentSize.width) + 4, max(0, width - replyX)),
            height: target
        )

        drawBranches(entry)
    }

    /// Draw the shared SwiftUI path at the cell's final size. Disable implicit
    /// animations so a reused layer never animates from the previous thread's shape.
    private func drawBranches(_ entry: DiscussionList.Entry) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        lines.frame = contentView.bounds
        lines.contentsScale = traitCollection.displayScale
        lines.path = entry.row.lines.path(in: lines.bounds).cgPath
        lines.strokeColor = UIColor.separator.cgColor

        CATransaction.commit()
    }
}

extension DiscussionList.Entry {
    fileprivate var showsParent: Bool { row.replyingTo != nil }

    fileprivate var canExpand: Bool {
        (row.item.text?.count ?? 0) > CommentThreadLayout.expansionThreshold
    }

    fileprivate var hasActions: Bool { canExpand || replyCount > 0 }

    fileprivate var lineLimit: Int? {
        canExpand && !textExpanded ? CommentThreadLayout.collapsedLineLimit : nil
    }
}
