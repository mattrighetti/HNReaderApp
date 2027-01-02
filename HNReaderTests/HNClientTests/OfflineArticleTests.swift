@testable import HNReader
import PDFKit
import UIKit
import WebKit
import XCTest

@MainActor
final class OfflineArticleTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let suite = UUID().uuidString

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func makeState(savedStories: Data? = nil) throws -> AppState {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        if let savedStories { defaults.set(savedStories, forKey: "savedStories") }
        return AppState(defaults: defaults)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testDeletingRestoredDownloadKeepsBookmark() async throws {
        let item = PreviewData.stories[0]
        let state = try makeState()
        let articles = OfflineArticles(directory: directory) { url in
            XCTAssertEqual(url, item.articleURL)
            return .html("<p>Stored locally</p>")
        }
        state.offlineArticles = articles

        state.toggleSaved(item)
        XCTAssertTrue(state.isSaved(item))
        XCTAssertEqual(articles.status(for: item), .notDownloaded)

        articles.download(item)
        XCTAssertEqual(articles.status(for: item), .downloading)
        try await waitUntil { articles.status(for: item) == .available }

        let restored = try makeState()
        let offline = OfflineArticles(directory: directory) { _ in
            XCTFail("Opening Saved must not require a connection")
            throw URLError(.notConnectedToInternet)
        }
        restored.offlineArticles = offline
        XCTAssertEqual(restored.savedItems, [item])
        XCTAssertEqual(offline.status(for: item), .available)

        guard case let .html(body) = try await offline.read(id: item.id) else {
            return XCTFail("Expected HTML")
        }
        XCTAssertEqual(body, "<p>Stored locally</p>")

        offline.remove(id: item.id)
        // The checkmark stays until the file is gone.
        XCTAssertEqual(offline.status(for: item), .available)
        try await waitUntil { offline.status(for: item) == .notDownloaded }
        XCTAssertTrue(try makeState().isSaved(item))
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)
    }

    func testRelaunchFinishesInterruptedUnsaveAndKeepsOtherDownloads() async throws {
        let removed = PreviewData.stories[0]
        let kept = PreviewData.stories[1]
        let articles = OfflineArticles(directory: directory) { _ in .html("Saved copy") }

        articles.download(removed)
        articles.download(kept)
        try await waitUntil {
            articles.status(for: removed) == .available && articles.status(for: kept) == .available
        }

        let restored = OfflineArticles(directory: directory)
        // A corrupt saved list must never schedule deletion of either copy.
        let invalid = try makeState(savedStories: Data("invalid".utf8))
        invalid.offlineArticles = restored

        // Simulate termination after saving the updated list but before deleting the file.
        let state = try makeState(savedStories: JSONEncoder().encode([kept]))
        state.offlineArticles = restored

        try await waitUntil { restored.status(for: removed) == .notDownloaded }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["\(kept.id).article"])
        XCTAssertEqual(restored.status(for: kept), .available)

        state.toggleSaved(kept)
        try await waitUntil { restored.status(for: kept) == .notDownloaded }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testFailedDownloadKeepsBookmarkAndCanRetry() async throws {
        let state = try makeState()
        let item = PreviewData.stories[0]
        let attempts = Attempts()

        let articles = OfflineArticles(directory: directory) { _ in
            if await attempts.next() == 1 { throw URLError(.notConnectedToInternet) }
            return .html("Recovered")
        }

        state.offlineArticles = articles
        state.toggleSaved(item)
        articles.download(item)

        try await waitUntil { articles.status(for: item) == .failed(.offline) }
        XCTAssertTrue(state.isSaved(item))
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)

        articles.download(item)
        articles.download(item)
        try await waitUntil { articles.status(for: item) == .available }
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .available)

        let count = await attempts.count
        XCTAssertEqual(count, 2)
    }

    func testPermanentFailureKeepsBookmarkAndDoesNotRetry() async throws {
        let state = try makeState()
        let item = PreviewData.stories[0]
        let attempts = Attempts()
        let articles = OfflineArticles(directory: directory) { _ in
            _ = await attempts.next()
            throw OfflineArticleFailure.unsupportedType
        }
        state.offlineArticles = articles
        state.toggleSaved(item)
        articles.download(item)
        try await waitUntil { articles.status(for: item) == .failed(.unsupportedType) }
        articles.download(item)
        XCTAssertEqual(articles.status(for: item), .failed(.unsupportedType))
        XCTAssertTrue(state.isSaved(item))
        let count = await attempts.count
        XCTAssertEqual(count, 1)
    }

    func testOlderBookmarkCanDownloadAndRecoverFromMissingFile() async throws {
        let item = PreviewData.stories[0]
        let state = try makeState(savedStories: JSONEncoder().encode([item]))
        let articles = OfflineArticles(directory: directory) { _ in .html("Recovered") }
        state.offlineArticles = articles

        let saved = try XCTUnwrap(state.savedItems.first)
        XCTAssertEqual(articles.status(for: saved), .notDownloaded)

        articles.download(saved)
        try await waitUntil { articles.status(for: saved) == .available }

        try FileManager.default.removeItem(at: directory)
        do {
            _ = try await articles.read(id: saved.id)
            XCTFail("The copy no longer exists")
        } catch let failure as OfflineArticleFailure {
            XCTAssertEqual(failure, .missingCopy)
            XCTAssertEqual(articles.status(for: saved), .failed(.missingCopy))
        }

        articles.download(saved)
        try await waitUntil { articles.status(for: saved) == .available }
        XCTAssertTrue(state.isSaved(saved))
    }

    func testCorruptCopyIsNotRestoredAfterFailedRead() async throws {
        let item = PreviewData.stories[0]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("invalid".utf8).write(to: directory.appending(path: "\(item.id).article"))
        let articles = OfflineArticles(directory: directory)

        do {
            _ = try await articles.read(id: item.id)
            XCTFail("The copy is corrupt")
        } catch let failure as OfflineArticleFailure {
            XCTAssertEqual(failure, .missingCopy)
            XCTAssertEqual(articles.status(for: item), .failed(.missingCopy))
            XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)
        }
    }

    func testUnsaveCancelsDownloadAndDoesNotOverwriteANewSave() async throws {
        let state = try makeState()
        let item = PreviewData.stories[0]
        let attempts = Attempts()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let cancelled = expectation(description: "Previous task was cancelled")

        let articles = OfflineArticles(directory: directory) { _ in
            if await attempts.next() == 1 {
                continuation.yield()
                do { try await Task.sleep(for: .seconds(10)) } catch { cancelled.fulfill() }
                return .html("Old")
            }

            return .html("New")
        }
        state.offlineArticles = articles

        state.toggleSaved(item)
        articles.download(item)
        for await _ in stream { break }

        // A relaunch during the transfer has no completed file to restore.
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)

        state.toggleSaved(item)
        XCTAssertFalse(state.isSaved(item))
        XCTAssertEqual(articles.status(for: item), .notDownloaded)

        state.toggleSaved(item)
        XCTAssertEqual(articles.status(for: item), .notDownloaded)
        articles.download(item)

        // Cancel again while the first removal is still pending, then keep the final copy.
        state.toggleSaved(item)
        state.toggleSaved(item)
        articles.download(item)
        await fulfillment(of: [cancelled], timeout: 2)
        try await waitUntil { articles.status(for: item) == .available }

        guard case let .html(body) = try await articles.read(id: item.id) else {
            return XCTFail("Expected HTML")
        }
        XCTAssertEqual(body, "New")
    }

    func testIgnoresCommentsAndPostsWithoutAnArticle() throws {
        let articles = OfflineArticles(directory: directory) { _ in
            XCTFail("No article to download")
            throw URLError(.badURL)
        }

        for json in [
            #"{"id":11,"type":"comment","url":"https://example.org"}"#,
            #"{"id":12,"type":"story","text":"Ask HN"}"#,
            #"{"id":13,"type":"story","url":"file:///tmp/test"}"#,
            #"{"id":14,"type":"story","url":"https://user:pass@example.org/"}"#,
        ] {
            let item = try JSONDecoder().decode(Item.self, from: Data(json.utf8))
            articles.download(item)
            XCTAssertNil(articles.status(for: item))
        }
    }

    private func download(_ path: String) async throws -> OfflineArticle {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 10
        config.protocolClasses = [OfflineArticleProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        return try await ArticleDownloader(session: session).download(
            XCTUnwrap(URL(string: "https://article.test/\(path)"))
        )
    }

    func testChoosesProseOverRelatedArticles() async throws {
        for path in ["one-card", "multiple-cards", "with-login-widget"] {
            guard case let .html(body) = try await download(path) else { return XCTFail("Expected HTML") }
            XCTAssertTrue(body.contains("The full story"), body)
            XCTAssertFalse(body.contains("Related"), body)
        }
    }

    func testArticleWinsOverLongCommentsOutsideIt() async throws {
        guard case let .html(body) = try await download("comments") else { return XCTFail("Expected HTML") }
        XCTAssertTrue(body.contains("Full story"), body)
        XCTAssertFalse(body.contains("Long comment"), body)
    }

    func testMainKeepsSubstantialNestedArticlesAndSkipsTeasers() async throws {
        guard case let .html(body) = try await download("nested") else { return XCTFail("Expected HTML") }
        XCTAssertTrue(body.contains("Introduction"), body)
        XCTAssertTrue(body.contains("Full story"), body)
        XCTAssertTrue(body.contains("Nested conclusion"), body)
        XCTAssertFalse(body.contains("Related"), body)
    }

    func testBodyFallbackKeepsNestedLinksWhenNoCandidateHasProse() async throws {
        guard case let .html(body) = try await download("fallback") else { return XCTFail("Expected HTML") }
        XCTAssertTrue(body.contains("Reading list"), body)
        XCTAssertTrue(body.contains("https://article.test/related"), body)
    }

    func testFollowsOnlySecureRedirectsWithoutCredentials() async throws {
        try await assertFailure("redirect-http", .unavailable)
        try await assertFailure("redirect-credentials", .unavailable)
        guard case let .html(body) = try await download("redirect-https") else { return XCTFail("Expected HTML") }
        XCTAssertTrue(body.contains("Redirect target"), body)
    }

    func testResponsiveAndNoscriptImagesUseOnlySafeCandidates() async throws {
        guard case let .html(body) = try await download("responsive") else { return XCTFail("Expected HTML") }
        XCTAssertEqual(body.components(separatedBy: "data:image/png;base64,").count - 1, 5, body)
        for alt in ["Width", "Density", "Picture", "Fallback", "Lazy"] {
            XCTAssertTrue(body.contains("alt=\"\(alt)\""), body)
        }
        XCTAssertTrue(body.contains("Unsafe image"), body)
        for removed in ["placeholder", "tracking", "javascript:", "srcset", "onerror", "https://user", "noscript"] {
            XCTAssertFalse(body.contains(removed), body)
        }
    }

    func testImageLimitUsesAltTextForRemainingImages() async throws {
        guard case let .html(body) = try await download("many-images") else { return XCTFail("Expected HTML") }
        XCTAssertEqual(body.components(separatedBy: "<img").count - 1, 8)
        XCTAssertTrue(body.contains(">Figure 9</p>"), body)
    }

    func testStalledImageDoesNotHoldUpTextOrCompletedImages() async throws {
        let start = ContinuousClock.now
        guard case let .html(body) = try await download("slow-image") else { return XCTFail("Expected HTML") }
        XCTAssertLessThan(start.duration(to: .now), .seconds(7))
        XCTAssertTrue(body.contains("Readable immediately"))
        XCTAssertTrue(body.contains("data:image/png;base64,"))
        XCTAssertTrue(body.contains("Stalled figure"))
    }

    func testHTMLCharsetWhenHTTPHeaderIsAbsent() async throws {
        for path in ["meta-charset", "compact-charset", "header-charset"] {
            guard case let .html(body) = try await download(path) else { return XCTFail("Expected HTML") }
            XCTAssertTrue(body.contains("Привет"), body)
        }
    }

    func testExtractsReadableArticleWithInlineImageAndLoadsItLocally() async throws {
        let article = try await download("story")
        guard case let .html(body) = article else { return XCTFail("Expected HTML") }

        XCTAssertTrue(body.contains("<strong>Offline</strong>"))
        XCTAssertTrue(body.contains("https://article.test/more"))
        XCTAssertTrue(body.contains("data:image/png;base64,"))
        XCTAssertTrue(body.contains("Missing figure"))

        for removed in ["onsubmit", "onclick", "javascript:", "script", "iframe", "Navigation", "tracking"] {
            XCTAssertFalse(body.contains(removed), body)
        }

        guard case let .html(page) = try await OfflineReader.load(article) else { return XCTFail("Expected HTML") }

        let text = try await page.callJavaScript("return document.body.innerText", contentWorld: .defaultClient)
        XCTAssertTrue(try XCTUnwrap(text as? String).contains("Offline reading"))
        let width = try await page.callJavaScript(
            "return document.images[0].naturalWidth", contentWorld: .defaultClient)
        XCTAssertEqual(width as? Int, 1)
    }

    func testSystemOfflineHTMLUsesWebKitColorsInBothSchemes() async throws {
        let article = OfflineArticle.html("<p>Text <a href='https://example.com'>Link</a></p>")
        guard case let .html(page) = try await OfflineReader.load(article, appearance: .system) else {
            return XCTFail("Expected HTML")
        }
        let result = try await page.callJavaScript(
            """
            const root = document.documentElement;
            const scheme = getComputedStyle(root).colorScheme;
            const sample = document.body.appendChild(document.createElement('span'));
            sample.style.cssText = 'background: Canvas; color: CanvasText; border-color: -apple-system-blue';
            const expected = getComputedStyle(sample);
            return ['light', 'dark'].map(mode => {
                root.style.colorScheme = mode;
                return [scheme, getComputedStyle(root).backgroundColor,
                        getComputedStyle(document.querySelector('p')).color,
                        getComputedStyle(document.querySelector('a')).color,
                        expected.backgroundColor, expected.color, expected.borderTopColor];
            });
            """,
            contentWorld: .defaultClient
        )
        let styles = try XCTUnwrap(result as? [[String]])
        XCTAssertEqual(styles.count, 2)
        for values in styles {
            XCTAssertEqual(values.first, "light dark")
            XCTAssertEqual(values.dropFirst().prefix(3), values.suffix(3))
        }
        XCTAssertNotEqual(styles.first, styles.last, "Canvas should follow the active scheme")
    }

    func testOfflineHTMLResolvesBackgroundTextAndLinksTogether() async throws {
        let article = OfflineArticle.html("<p>Text <a href='https://example.com'>Link</a></p>")
        for appearance in AppState.Appearance.allCases {
            let expected: [String]
            switch appearance {
            case .system: continue // Covered in both schemes above.
            case .white: expected = ["light", "rgb(255, 255, 255)", "rgb(28, 28, 30)", "rgb(0, 91, 187)"]
            case .black: expected = ["dark", "rgb(0, 0, 0)", "rgb(245, 245, 247)", "rgb(131, 191, 255)"]
            case .charcoal: expected = ["dark", "rgb(32, 33, 36)", "rgb(245, 245, 247)", "rgb(131, 191, 255)"]
            }
            guard case let .html(page) = try await OfflineReader.load(article, appearance: appearance) else {
                return XCTFail("Expected HTML")
            }
            let result = try await page.callJavaScript(
                """
                const root = getComputedStyle(document.documentElement);
                return [root.colorScheme, root.backgroundColor,
                        getComputedStyle(document.querySelector('p')).color,
                        getComputedStyle(document.querySelector('a')).color];
                """,
                contentWorld: .defaultClient
            )
            XCTAssertEqual(result as? [String], expected, appearance.rawValue)
        }
    }

    func testPlainTextCannotInjectMarkup() async throws {
        guard case let .html(body) = try await download("plain") else { return XCTFail("Expected HTML") }
        XCTAssertEqual(body, "<pre>&lt;b&gt;plain text&lt;/b&gt;</pre>")
    }

    func testPDFLoadsFromLocalBytes() async throws {
        let article = try await download("pdf")
        guard case let .pdf(document) = try await OfflineReader.load(article, appearance: .charcoal) else {
            return XCTFail("Expected a PDF")
        }
        XCTAssertNil(document.documentURL)
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertEqual(document.page(at: 0)?.string, "Offline PDF")
    }

    func testOfflineDocumentLinksOnlyOpenWebURLsWithoutCredentials() throws {
        XCTAssertTrue(OfflineReader.canOpen(try XCTUnwrap(URL(string: "https://example.com"))))
        for link in ["file:///tmp/document", "custom:action", "https://user:pass@example.com"] {
            XCTAssertFalse(OfflineReader.canOpen(try XCTUnwrap(URL(string: link))))
        }
    }

    private func assertFailure(_ path: String, _ expected: OfflineArticleFailure) async throws {
        do {
            _ = try await download(path)
            XCTFail("Unexpected success for \(path)")
        } catch let failure as OfflineArticleFailure {
            XCTAssertEqual(failure, expected, path)
        }
    }

    func testRejectsPermanentDownloadFailuresWithReasons() async throws {
        let cases: [(String, OfflineArticleFailure)] = [
            ("missing", .unavailable), ("video", .unsupportedType), ("big", .tooLarge),
            ("empty", .noReadableContent), ("heading", .noReadableContent), ("blank", .noReadableContent),
            ("loading", .noReadableContent), ("zero", .noReadableContent),
            ("login", .restricted), ("paywall", .restricted), ("forbidden", .restricted),
            ("invalid-pdf", .invalidPDF), ("encrypted-pdf", .invalidPDF),
        ]
        for (path, reason) in cases {
            try await assertFailure(path, reason)
            XCTAssertFalse(reason.canRetry)
        }
    }

    func testTransientFailuresCanRetry() async throws {
        try await assertFailure("busy", .server)
        XCTAssertTrue(OfflineArticleFailure.server.canRetry)
        XCTAssertEqual(OfflineArticleFailure(URLError(.timedOut)), .network)
        XCTAssertTrue(OfflineArticleFailure.network.canRetry)
    }

    func testStreamingLimitWithoutContentLengthAndAfterDecompression() async throws {
        try await assertFailure("chunked", .tooLarge)
        try await assertFailure("compressed", .tooLarge)
    }
}

private actor Attempts {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}

private final class OfflineArticleProtocol: URLProtocol {
    private static let redirects = [
        "/redirect-http": "http://article.test/target",
        "/redirect-credentials": "https://user:pass@article.test/target",
        "/redirect-https": "https://article.test/target",
    ]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            try sendResponse()
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    private func sendResponse() throws {
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertNil(url.user)
        XCTAssertNil(url.password)
        let path = url.path
        var status = 200
        var headers = ["Content-Type": "text/html; charset=utf-8"]
        var data = Data()

        if let location = Self.redirects[path] {
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": location]
            ))
            let redirect = URLRequest(url: try XCTUnwrap(URL(string: location)))
            client?.urlProtocol(self, wasRedirectedTo: redirect, redirectResponse: response)
            // A declined redirect leaves the client waiting for the original 302.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        switch path {
        case "/target":
            data = Data("<p>Redirect target</p>".utf8)
        case "/story":
            data = Data("""
                <nav>Navigation</nav><main><article>
                <p onclick="tracking()"><strong>Offline</strong> reading</p>
                <a href="/more">More</a><a href="javascript:tracking()">Blocked</a>
                <script>tracking()</script><iframe src="/tracking"></iframe>
                <img src="/image"><img src="/missing" alt="Missing figure">
                </article></main>
                """.utf8)
        case "/one-card":
            data = Data("""
                <main><p>The full story is here, outside the single article element.</p>
                <article>Related card</article></main>
                """.utf8)
        case "/comments":
            let comments = String(repeating: "Long comment outside the article. ", count: 40)
            data = Data("<article><p>Full story</p></article><div>\(comments)</div>".utf8)
        case "/fallback":
            data = Data("<p>Reading list</p><article><a href='/related'>More</a></article>".utf8)
        case "/nested":
            data = Data("""
                <main>
                <p>Introduction to a series of dispatches, with some extra context about how they were collected.</p>
                <article><p>Full story with details from the first dispatch.</p></article>
                <article><div itemprop="articleBody"><p>Nested conclusion to the series of dispatches.</p></div></article>
                <article><p>Related</p></article>
                </main>
                """.utf8)
        case "/multiple-cards":
            data = Data("""
                <main><article><a href="/more">Related card</a></article>
                <article><p>The full story is in the middle article.</p></article>
                <article><h2>Related links</h2><p>Another card</p></article></main>
                """.utf8)
        case "/with-login-widget":
            data = Data("""
                <header><form><input type="password"></form></header>
                <article><p>The full story is public.</p></article>
                """.utf8)
        case "/responsive":
            data = Data("""
                <p>Illustrations</p>
                <img src="/missing" srcset="/missing 320w, /image 1200w, /missing 3000w" alt="Width">
                <img data-srcset="data:image/png;base64,abc 1x, /image 2x" alt="Density">
                <picture><source type="image/svg+xml" srcset="/missing">
                    <source srcset="/missing 1x, /image 2x"><img src="/missing" alt="Picture"></picture>
                <noscript><picture><source srcset="/image 2x"><img src="/missing" alt="Lazy"></picture></noscript>
                <img src="data:image/gif;base64,abc" alt="placeholder">
                <noscript><img src="/image" alt="Fallback" onerror="tracking()"><script>tracking()</script></noscript>
                <a href="https://user:pass@article.test">Blocked</a>
                <img srcset="javascript:tracking() 2x, https://user:pass@article.test/image 1x" alt="Unsafe image">
                """.utf8)
        case "/many-images":
            let images = (1...9).map { "<img src='/image' alt='Figure \($0)'>" }.joined()
            data = Data("<p>Figures \(images)</p>".utf8)
        case "/slow-image":
            data = Data("<p>Readable immediately</p><img src='/image'><img src='/stall' alt='Stalled figure'>".utf8)
        case "/image", "/stall":
            headers["Content-Type"] = "image/png"
            data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        case "/plain":
            headers["Content-Type"] = "text/plain"
            data = Data("<b>plain text</b>".utf8)
        case "/meta-charset":
            headers["Content-Type"] = "text/html"
            data = try XCTUnwrap("<META charset='windows-1251'><p>Привет</p>".data(using: .windowsCP1251))
        case "/compact-charset":
            headers["Content-Type"] = "text/html"
            let html = #"<meta http-equiv="Content-Type" content="text/html;charset=windows-1251"><p>Привет</p>"#
            data = try XCTUnwrap(html.data(using: .windowsCP1251))
        case "/header-charset":
            data = Data("<meta charset=windows-1251><p>Привет</p>".utf8)
        case "/pdf", "/encrypted-pdf":
            headers["Content-Type"] = "application/pdf"
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
            data = renderer.pdfData { context in
                context.beginPage()
                ("Offline PDF" as NSString).draw(at: CGPoint(x: 10, y: 10), withAttributes: nil)
            }
            if path == "/encrypted-pdf" {
                let pdf = try XCTUnwrap(PDFDocument(data: data))
                data = try XCTUnwrap(pdf.dataRepresentation(options: [
                    PDFDocumentWriteOption.ownerPasswordOption: "owner",
                    PDFDocumentWriteOption.userPasswordOption: "reader",
                ]))
                XCTAssertTrue(try XCTUnwrap(PDFDocument(data: data)).isEncrypted)
            }
        case "/invalid-pdf":
            headers["Content-Type"] = "application/pdf"
            data = Data("%PDF-placeholder".utf8)
        case "/video":
            headers["Content-Type"] = "video/mp4"
            data = Data("not an article".utf8)
        case "/big":
            headers["Content-Length"] = "5000000"
            data = Data("too big".utf8)
        case "/chunked":
            headers["Transfer-Encoding"] = "chunked"
            data = Data(repeating: 65, count: 4_000_001)
        case "/compressed":
            // A custom URLProtocol delivers decoded bytes to its client, just
            // as HTTP does after inflating a response with a small wire length.
            let original = Data(repeating: 65, count: 4_000_001)
            let compressed = try (original as NSData).compressed(using: .zlib)
            XCTAssertLessThan(compressed.length, 4_000_000)
            headers["Content-Encoding"] = "deflate"
            headers["Content-Length"] = String(compressed.length)
            data = try compressed.decompressed(using: .zlib) as Data
        case "/empty":
            data = Data("<script>tracking()</script>".utf8)
        case "/zero":
            break
        case "/loading":
            data = Data("<p>Please enable JavaScript to continue.</p>".utf8)
        case "/heading":
            data = Data("<h1>A title without an article</h1><nav>Menu</nav>".utf8)
        case "/blank":
            headers["Content-Type"] = "text/plain"
            data = Data("  \n".utf8)
        case "/login":
            data = Data("<p>Welcome back</p><form><input type=password></form>".utf8)
        case "/paywall":
            data = Data("<article><h1>Preview</h1><p>Subscribe to keep reading.</p></article>".utf8)
        case "/forbidden":
            status = 403
        case "/busy":
            status = 503
        default:
            status = 404
            data = Data("not found".utf8)
        }

        let response = HTTPURLResponse(
            url: url, statusCode: status,
            httpVersion: nil, headerFields: headers
        )!

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if path == "/stall" { return }
        if path == "/chunked" || path == "/compressed" {
            XCTAssertLessThan(response.expectedContentLength, 4_000_000)
            XCTAssertEqual(data.count, 4_000_001)
            client?.urlProtocol(self, didLoad: data.prefix(4_000_000))
            client?.urlProtocol(self, didLoad: data.suffix(1))
        } else {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}
