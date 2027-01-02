import Foundation

enum ArticleExtractor {
    static let script: String = {
        guard let url = Bundle(for: BundleToken.self).url(
                  forResource: "ArticleExtractor", withExtension: "js"
              ),
              let script = try? String(contentsOf: url, encoding: .utf8)
        else {
            preconditionFailure("Missing ArticleExtractor.js from the app bundle")
        }

        return script
    }()

    private final class BundleToken: NSObject {}
}
