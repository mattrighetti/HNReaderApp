import CoreGraphics
import Foundation
import WebKit

struct ArticleDownloader: Sendable {
    static let shared: ArticleDownloader = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 30

        return ArticleDownloader(session: URLSession(configuration: config))
    }()

    let session: URLSession

    /// Keeps validated PDFs as raw bytes and converts web pages and plain text to self-contained HTML.
    func download(_ url: URL) async throws -> OfflineArticle {
        let (data, response) = try await request(
            url,
            limits: [
                "text/html": 4_000_000, "application/xhtml+xml": 4_000_000,
                "text/plain": 4_000_000, "application/pdf": 12_000_000,
            ]
        )

        if response.mimeType == "application/pdf" {
            guard let provider = CGDataProvider(data: data as CFData),
                let pdf = CGPDFDocument(provider), !pdf.isEncrypted, pdf.numberOfPages > 0,
                pdf.page(at: 1) != nil
            else { throw OfflineArticleFailure.invalidPDF }

            return .pdf(data)
        }

        let plainText = response.mimeType == "text/plain"
        let name = response.textEncodingName ?? (plainText ? nil : Self.metaCharset(in: data))
        let encoding = CFStringConvertIANACharSetNameToEncoding((name ?? "utf-8") as CFString)
        let charset = encoding == kCFStringEncodingInvalidId
            ? String.Encoding.utf8 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
        guard let source = String(data: data, encoding: charset) ?? String(data: data, encoding: .windowsCP1252)
        else { throw OfflineArticleFailure.noReadableContent }

        return try await readerCopy(source, baseURL: response.url ?? url, plainText: plainText)
    }

    /// Look for an ASCII charset declaration before decoding the rest of the HTML.
    private static func metaCharset(in data: Data) -> String? {
        let prefix = String(decoding: data.prefix(1024), as: UTF8.self)
        let pattern = #/<meta\b[^>]*[;\s]charset\s*=\s*["']?([a-z0-9._-]+)/#.ignoresCase()
        return prefix.firstMatch(of: pattern).map { String($0.1) }
    }

    /// Enforce the limit even when the server omits Content-Length or compresses the response.
    private func request(_ url: URL, limits: [String: Int]) async throws -> (Data, HTTPURLResponse) {
        // Older HN submissions often have HTTP links. Keep transport security enabled.
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if components?.scheme?.lowercased() == "http" {
            components?.scheme = "https"
            if components?.port == 80 { components?.port = nil }
        }
        guard let secureURL = components?.url, Self.canRequest(secureURL) else {
            throw OfflineArticleFailure.unavailable
        }

        let (bytes, response) = try await session.bytes(from: secureURL, delegate: RedirectPolicy())
        defer { bytes.task.cancel() }

        guard let response = response as? HTTPURLResponse else { throw OfflineArticleFailure.unavailable }
        switch response.statusCode {
        case 200: break
        case 204: throw OfflineArticleFailure.noReadableContent
        case 401...403: throw OfflineArticleFailure.restricted
        case 408, 425, 429, 500...599: throw OfflineArticleFailure.server
        default: throw OfflineArticleFailure.unavailable
        }
        guard let limit = limits[response.mimeType ?? ""] else { throw OfflineArticleFailure.unsupportedType }
        guard response.expectedContentLength <= limit else { throw OfflineArticleFailure.tooLarge }

        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw OfflineArticleFailure.tooLarge }
            data.append(byte)
        }

        guard !data.isEmpty else { throw OfflineArticleFailure.noReadableContent }
        return (data, response)
    }

    private static func canRequest(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let url = request.url, ArticleDownloader.canRequest(url) else { return nil }
            return request
        }
    }

    /// Keep results in document order, with one shared deadline for optional images.
    private func images(for urls: [String]) async -> [String] {
        guard !urls.isEmpty else { return [] }
        let limits = [
            "image/jpeg": 1_000_000, "image/png": 1_000_000, "image/webp": 1_000_000,
            "image/gif": 1_000_000, "image/avif": 1_000_000,
        ]

        return await withTaskGroup(of: (Int, String)?.self) { group in
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            defer { group.cancelAll() }
            for (index, string) in urls.enumerated() {
                group.addTask {
                    guard let url = URL(string: string),
                        let (data, response) = try? await request(url, limits: limits),
                        let type = response.mimeType
                    else { return (index, "") }
                    return (index, "data:\(type);base64,\(data.base64EncodedString())")
                }
            }

            var images = Array(repeating: "", count: urls.count)
            for _ in urls {
                guard let result = await group.next(), let (index, image) = result else { break }
                images[index] = image
            }
            return images
        }
    }

    /// Extract into a fresh document, then fill its image placeholders by index.
    @MainActor
    private func readerCopy(_ source: String, baseURL: URL, plainText: Bool) async throws -> OfflineArticle {
        // Only our parser runs. Never navigate to the supplied page or load its subresources.
        var config = WebPage.Configuration()
        config.websiteDataStore = .nonPersistent()
        config.loadsSubresources = false
        config.defaultNavigationPreferences.allowsContentJavaScript = false

        let page = WebPage(configuration: config)
        for try await _ in page.load(html: "<!doctype html><body></body>") {}
        try Task.checkCancellation()

        let result = try await page.callJavaScript(
            ArticleExtractor.script,
            arguments: ["source": source, "base": baseURL.absoluteString, "plainText": plainText],
            contentWorld: .defaultClient
        )

        try Task.checkCancellation()
        if result as? String == "restricted" { throw OfflineArticleFailure.restricted }
        guard let urls = result as? [String] else { throw OfflineArticleFailure.noReadableContent }

        let images = await images(for: urls)
        try Task.checkCancellation()

        let body = try await page.callJavaScript(
            """
            document.querySelectorAll("img").forEach((img, i) => {
                if (images[i]) img.src = images[i];
                else img.replaceWith(img.alt);
            });
            return document.body.innerHTML;
            """, arguments: ["images": images], contentWorld: .defaultClient
        )

        try Task.checkCancellation()
        guard let html = body as? String else { throw OfflineArticleFailure.noReadableContent }
        return .html(html)
    }
}
