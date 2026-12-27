@testable import HNReader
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

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testSaveThenDownloadRestoreReadAndRemove() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let item = PreviewData.stories[0]
        let state = AppState(defaults: defaults)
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

        let restored = AppState(defaults: defaults)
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

        restored.toggleSaved(item)
        try await waitUntil { offline.status(for: item) == .notDownloaded }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testDeleteDownloadKeepsBookmarkAndOnlyReportsSuccessAfterRemoval() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let state = AppState(defaults: defaults)
        let item = PreviewData.stories[0]
        let articles = OfflineArticles(directory: directory) { _ in .html("Saved copy") }
        state.offlineArticles = articles
        state.toggleSaved(item)
        articles.download(item)
        try await waitUntil { articles.status(for: item) == .available }

        articles.remove(id: item.id)
        // Until the queued removal runs, the UI must agree with what a relaunch would restore.
        XCTAssertEqual(articles.status(for: item), .available)
        try await waitUntil { articles.status(for: item) == .notDownloaded }
        XCTAssertTrue(AppState(defaults: defaults).isSaved(item))
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)
    }

    func testRelaunchFinishesInterruptedUnsaveAndKeepsOtherDownloads() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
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
        defaults.set(Data("invalid".utf8), forKey: "savedStories")
        let invalid = AppState(defaults: defaults)
        invalid.offlineArticles = restored

        // Simulate termination after saving the updated list but before deleting the file.
        defaults.set(try JSONEncoder().encode([kept]), forKey: "savedStories")
        let state = AppState(defaults: defaults)
        state.offlineArticles = restored

        try await waitUntil { restored.status(for: removed) == .notDownloaded }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["\(kept.id).article"])
        XCTAssertEqual(restored.status(for: kept), .available)

        state.toggleSaved(kept)
        try await waitUntil { restored.status(for: kept) == .notDownloaded }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testFailedDownloadKeepsBookmarkAndCanRetry() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let state = AppState(defaults: defaults)
        let item = PreviewData.stories[0]
        let attempts = Attempts()

        let articles = OfflineArticles(directory: directory) { _ in
            if await attempts.next() == 1 { throw URLError(.notConnectedToInternet) }
            return .html("Recovered")
        }

        state.offlineArticles = articles
        state.toggleSaved(item)
        articles.download(item)

        // Neither an interrupted transfer nor a failed one leaves a file to restore.
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)
        try await waitUntil { articles.status(for: item) == .failed }
        XCTAssertTrue(state.isSaved(item))
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)

        articles.download(item)
        articles.download(item)
        try await waitUntil { articles.status(for: item) == .available }
        XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .available)

        let count = await attempts.count
        XCTAssertEqual(count, 2)
    }

    func testOlderBookmarkCanDownloadAndRecoverFromMissingFile() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let item = PreviewData.stories[0]
        defaults.set(try JSONEncoder().encode([item]), forKey: "savedStories")

        let state = AppState(defaults: defaults)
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
        } catch {
            XCTAssertEqual(articles.status(for: saved), .failed)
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
        } catch {
            XCTAssertEqual(articles.status(for: item), .failed)
            XCTAssertEqual(OfflineArticles(directory: directory).status(for: item), .notDownloaded)
        }
    }

    func testUnsaveCancelsDownloadAndDoesNotOverwriteANewSave() async throws {
        let state = try AppState(defaults: XCTUnwrap(UserDefaults(suiteName: suite)))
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
        ] {
            let item = try JSONDecoder().decode(Item.self, from: Data(json.utf8))
            articles.download(item)
            XCTAssertNil(articles.status(for: item))
        }
    }

    private func download(_ path: String) async throws -> OfflineArticle {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineArticleProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        return try await ArticleDownloader(session: session).download(
            XCTUnwrap(URL(string: "https://article.test/\(path)"))
        )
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

        let page = OfflineReader.makePage()
        try await OfflineReader.load(article, in: page)

        let text = try await page.callJavaScript("return document.body.innerText", contentWorld: .defaultClient)
        XCTAssertTrue(try XCTUnwrap(text as? String).contains("Offline reading"))
        let width = try await page.callJavaScript(
            "return document.images[0].naturalWidth", contentWorld: .defaultClient)
        XCTAssertEqual(width as? Int, 1)
    }

    func testPlainTextCannotInjectMarkup() async throws {
        guard case let .html(body) = try await download("plain") else { return XCTFail("Expected HTML") }
        XCTAssertEqual(body, "<pre>&lt;b&gt;plain text&lt;/b&gt;</pre>")
    }

    func testPDFLoadsFromLocalBytes() async throws {
        let article = try await download("pdf")
        guard case .pdf = article else { return XCTFail("Expected a PDF") }

        let page = OfflineReader.makePage()
        try await OfflineReader.load(article, in: page)
        XCTAssertEqual(page.url?.absoluteString, "about:blank")
    }

    func testRejectsHTTPFailuresUnsupportedOversizedAndEmptyPages() async throws {
        for path in ["missing", "video", "big", "empty", "invalid-pdf"] {
            do {
                _ = try await download(path)
                XCTFail("Unexpected success for \(path)")
            } catch is URLError {}
        }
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
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let path = url.path
        var headers = ["Content-Type": "text/html; charset=utf-8"]
        var data = Data()

        switch path {
        case "/story":
            data = Data("""
                <nav>Navigation</nav><main><article>
                <p onclick="tracking()"><strong>Offline</strong> reading</p>
                <a href="/more">More</a><a href="javascript:tracking()">Blocked</a>
                <script>tracking()</script><iframe src="/tracking"></iframe>
                <img src="/image"><img src="/missing" alt="Missing figure">
                </article></main>
                """.utf8)
        case "/image":
            headers["Content-Type"] = "image/png"
            data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        case "/plain":
            headers["Content-Type"] = "text/plain"
            data = Data("<b>plain text</b>".utf8)
        case "/pdf":
            headers["Content-Type"] = "application/pdf"
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
            data = renderer.pdfData { context in
                context.beginPage()
                context.cgContext.fill(CGRect(x: 5, y: 5, width: 20, height: 20))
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
        case "/empty":
            data = Data("<script>tracking()</script>".utf8)
        default:
            data = Data("not found".utf8)
        }

        let response = HTTPURLResponse(
            url: url, statusCode: path == "/missing" ? 404 : 200,
            httpVersion: nil, headerFields: headers
        )!

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
