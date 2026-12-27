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
                let pdf = CGPDFDocument(provider), pdf.isUnlocked, pdf.numberOfPages > 0
            else { throw URLError(.cannotDecodeContentData) }

            return .pdf(data)
        }

        var charset = String.Encoding.utf8
        if let name = response.textEncodingName {
            let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if encoding != kCFStringEncodingInvalidId {
                charset = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
            }
        }

        guard let source = String(data: data, encoding: charset) ?? String(data: data, encoding: .windowsCP1252)
        else { throw URLError(.cannotDecodeContentData) }

        return try await readerCopy(
            source, baseURL: response.url ?? url, plainText: response.mimeType == "text/plain"
        )
    }

    /// Enforce the limit even when the server omits Content-Length or compresses the response.
    private func request(_ url: URL, limits: [String: Int]) async throws -> (Data, HTTPURLResponse) {
        // Older HN submissions often have HTTP links. Keep transport security enabled.
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if components?.scheme?.lowercased() == "http" {
            components?.scheme = "https"
            if components?.port == 80 { components?.port = nil }
        }
        guard let secureURL = components?.url else { throw URLError(.badURL) }

        let (bytes, response) = try await session.bytes(from: secureURL)
        defer { bytes.task.cancel() }

        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
            let limit = limits[response.mimeType ?? ""], response.expectedContentLength <= limit
        else { throw URLError(.badServerResponse) }

        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }

        guard !data.isEmpty else { throw URLError(.zeroByteResource) }
        return (data, response)
    }

    /// Returns a data URL for an inline image. An empty string tells the parser to use the alt text.
    private func image(_ url: URL) async -> String {
        let limits = [
            "image/jpeg": 1_000_000, "image/png": 1_000_000, "image/webp": 1_000_000,
            "image/gif": 1_000_000, "image/avif": 1_000_000,
        ]

        guard let (data, response) = try? await request(url, limits: limits),
            let type = response.mimeType
        else { return "" }

        return "data:\(type);base64,\(data.base64EncodedString())"
    }

    /// Builds the article in two passes. The first leaves image placeholders in document order.
    /// The second fills them by index because image requests can finish in any order.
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
            Self.extractArticle,
            arguments: ["source": source, "base": baseURL.absoluteString, "plainText": plainText],
            contentWorld: .defaultClient
        )

        guard let urls = result as? [String] else { throw URLError(.cannotDecodeContentData) }

        // Images are optional. A broken illustration should never cost the reader the text.
        var images = Array(repeating: "", count: urls.count)
        await withTaskGroup(of: (Int, String).self) { group in
            for (index, string) in urls.enumerated() {
                guard let url = URL(string: string) else { continue }
                group.addTask { (index, await image(url)) }
            }

            for await (index, image) in group { images[index] = image }
        }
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

        guard let html = body as? String else { throw URLError(.cannotDecodeContentData) }
        return .html(html)
    }

    /// Parse in an inert document and copy only structural markup, text and HTTP(S) links.
    /// Creating fresh elements drops event handlers, remote styles and embedded content.
    private static let extractArticle = """
        if (plainText) {
            if (!source.trim()) return null;
            const pre = document.createElement("pre");
            pre.textContent = source;
            document.body.append(pre);
            return [];
        }

        const doc = document.implementation.createHTMLDocument();
        doc.documentElement.innerHTML = source;
        doc.querySelectorAll("script,style,noscript,template,nav,aside,footer,form,iframe,object,svg,video,audio,[hidden]")
            .forEach(el => el.remove());
        const main = doc.querySelector("main,[role=main]") || doc.body;
        const articles = main.querySelectorAll("article");
        const root = articles.length === 1 ? articles[0] : main;
        if (!root.textContent.trim()) return null;

        if (!root.querySelector("h1") && doc.title) {
            const title = document.createElement("h1");
            title.textContent = doc.title;
            document.body.append(title);
        }
        const tags = new Set((
            "p div section article header h1 h2 h3 h4 h5 h6 blockquote br hr ol ul li dl dt dd b strong " +
            "i em code pre kbd sub sup del mark figure figcaption table thead tbody tr th td details summary a img"
        ).split(" "));
        const images = [];
        function resolve(value) {
            if (!value) return null;
            try {
                const url = new URL(value, base);
                if (["https:", "http:"].includes(url.protocol) && !url.username && !url.password) return url.href;
            } catch {}
            return null;
        }
        function copy(node, parent) {
            if (node.nodeType === Node.TEXT_NODE) {
                parent.append(node.data);
                return;
            }
            if (node.nodeType !== Node.ELEMENT_NODE) return;
            const tag = node.localName;
            if (tags.has(tag)) {
                const el = document.createElement(tag);
                if (tag === "a") {
                    const href = resolve(node.getAttribute("href"));
                    if (href) el.href = href;
                } else if (tag === "img") {
                    const src = resolve(node.getAttribute("data-src") || node.getAttribute("src"));
                    el.alt = node.getAttribute("alt") || "";
                    if (!src || images.length >= 8) {
                        parent.append(el.alt);
                        return;
                    }
                    images.push(src);
                }
                parent.append(el);
                parent = el;
            }
            for (const child of node.childNodes) copy(child, parent);
        }
        copy(root, document.body);
        return images;
        """
}
