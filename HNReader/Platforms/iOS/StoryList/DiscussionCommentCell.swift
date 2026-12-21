import SwiftUI
import UIKit

final class DiscussionCommentCell: UICollectionViewCell {
    private typealias Metrics = CommentThreadLayout
    private let avatar = UILabel()
    private let author = UIButton(type: .system)
    private let timestamp = UILabel()
    private let save = UIButton(type: .system)
    private let collapse = UIButton(type: .system)
    private let context = UILabel()
    private let text = TextKitCommentText.makeTextView()
    private let readMore = UIButton(type: .system)
    private let replies = UIButton(type: .system)
    private let lines = CAShapeLayer()
    private var entry: DiscussionList.Entry?
    private var openProfile: ((String) -> Void)?
    private weak var appState: AppState?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.addSublayer(lines)
        lines.fillColor = nil
        lines.lineWidth = Metrics.lineWidth
        lines.lineJoin = .round
        avatar.textAlignment = .center
        avatar.font = .systemFont(ofSize: 9, weight: .semibold)
        avatar.layer.cornerRadius = Metrics.avatarSize / 2
        avatar.clipsToBounds = true
        avatar.isAccessibilityElement = false
        author.titleLabel?.font = .systemFont(ofSize: Metrics.headerFontSize, weight: .semibold)
        author.setTitleColor(.label, for: .normal)
        author.titleLabel?.lineBreakMode = .byTruncatingTail
        timestamp.font = .systemFont(ofSize: Metrics.metadataFontSize)
        timestamp.textColor = .secondaryLabel
        collapse.tintColor = .secondaryLabel
        context.font = .systemFont(ofSize: Metrics.metadataFontSize)
        context.textColor = .secondaryLabel
        for button in [save, readMore, replies] {
            button.titleLabel?.font = .systemFont(ofSize: Metrics.actionFontSize, weight: .semibold)
            button.setPreferredSymbolConfiguration(
                UIImage.SymbolConfiguration(pointSize: Metrics.actionFontSize), forImageIn: .normal)
        }
        for child in [avatar, author, timestamp, save, collapse, context, text, readMore, replies] {
            contentView.addSubview(child)
        }
        author.addAction(
            UIAction { [weak self] _ in
                if let name = self?.entry?.row.item.by { self?.openProfile?(name) }
            }, for: .touchUpInside)
        save.addAction(
            UIAction { [weak self] _ in
                if let item = self?.entry?.row.item { self?.appState?.toggleSaved(item) }
            }, for: .touchUpInside)
        collapse.addAction(
            UIAction { [weak self] _ in
                self?.entry?.row.state.isCollapsed.toggle()
            }, for: .touchUpInside)
        readMore.addAction(
            UIAction { [weak self] _ in
                self?.entry?.row.state.textExpanded.toggle()
            }, for: .touchUpInside)
        replies.addAction(
            UIAction { [weak self] _ in
                self?.entry?.row.state.repliesExpanded.toggle()
            }, for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (cell: DiscussionCommentCell, _: UITraitCollection) in cell.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        entry = nil
        openProfile = nil
        text.selectedRange = NSRange(location: 0, length: 0)
    }

    func configure(
        _ entry: DiscussionList.Entry, storyAuthor: String?, appState: AppState,
        showProfile: @escaping (String) -> Void
    ) {
        self.entry = entry
        self.appState = appState
        openProfile = showProfile
        let item = entry.row.item
        let name = item.by ?? "Deleted user"
        let op = item.by != nil && item.by == storyAuthor
        accessibilityIdentifier = "comment.\(item.id)"
        let color = UIColor(Metrics.avatarColor(for: name))
        avatar.text = String(name.prefix(1)).uppercased()
        avatar.textColor = color
        avatar.backgroundColor = color.withAlphaComponent(0.13)
        author.setTitle(op ? "\(name)  OP" : name, for: .normal)
        author.isEnabled = item.by != nil
        author.accessibilityLabel = item.by == nil ? name : "View \(name)’s profile"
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
        context.text = entry.row.replyingTo.map { "Replying to \($0)" }
        context.isHidden = entry.collapsed || !entry.showsParent
        text.isHidden = entry.collapsed || entry.text.length == 0
        TextKitCommentText.configure(
            text, attributed: entry.text, maximumNumberOfLines: entry.lineLimit)
        readMore.isHidden = entry.collapsed || !entry.canExpand
        readMore.accessibilityIdentifier = "comment.text.\(item.id)"
        readMore.setTitle(entry.textExpanded ? "Show less" : "Read more", for: .normal)
        replies.isHidden = entry.collapsed || entry.replyCount == 0
        let label = DiscussionRow.replyLabel(count: entry.replyCount, expanded: entry.expanded)
        replies.setTitle(" " + label, for: .normal)
        replies.setImage(
            UIImage(systemName: entry.expanded ? "chevron.up" : "bubble.left"), for: .normal)
        replies.accessibilityIdentifier = "comment.replies.\(item.id)"
        setNeedsLayout()
    }

    static func height(
        for entry: DiscussionList.Entry, width: CGFloat, using measuringText: UITextView
    ) -> CGFloat {
        if entry.row.isFooter { return entry.error == nil ? 48 : 96 }
        var height = Metrics.verticalPadding * 2 + Metrics.headerHeight
        if entry.collapsed { return height }
        height += Metrics.contentSpacing
        if entry.showsParent { height += 24 }
        if entry.text.length > 0 {
            TextKitCommentText.configure(
                measuringText, attributed: entry.text, maximumNumberOfLines: entry.lineLimit)
            let available = max(1, width - entry.row.indent - Metrics.bodyIndent)
            height += ceil(
                measuringText.sizeThatFits(
                    CGSize(width: available, height: .greatestFiniteMagnitude)
                ).height)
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
        avatar.frame = CGRect(
            x: x, y: top + (h - Metrics.avatarSize) / 2,
            width: Metrics.avatarSize, height: Metrics.avatarSize)
        collapse.frame = CGRect(x: width - target, y: top, width: target, height: h)
        let saveWidth = ceil(save.intrinsicContentSize.width) + 8
        save.frame = CGRect(x: collapse.frame.minX - saveWidth, y: top, width: saveWidth, height: h)
        let authorX = avatar.frame.maxX + 8
        let space = max(0, save.frame.minX - authorX - 4)
        let timeWidth = ceil(timestamp.intrinsicContentSize.width)
        timestamp.isHidden = space < timeWidth + 56
        let authorWidth = min(
            ceil(author.intrinsicContentSize.width),
            timestamp.isHidden ? space : space - timeWidth - 8)
        author.frame = CGRect(x: authorX, y: top, width: authorWidth, height: h)
        timestamp.frame = CGRect(x: author.frame.maxX + 8, y: top, width: max(0, timeWidth), height: h)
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
            height: target)
        drawBranches(entry)
    }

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
