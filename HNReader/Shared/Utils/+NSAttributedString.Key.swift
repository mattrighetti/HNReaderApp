import Foundation

extension NSAttributedString.Key {
    /// Marks ranges parsed as Hacker News quotations.
    /// Written and read by `CommentTextFormatter`, then consumed by `CommentImageRenderer`.
    static let hackerNewsQuote = NSAttributedString.Key("HNReader.HackerNewsQuote")
}
