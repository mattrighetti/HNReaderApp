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

    /// Keep results in document order, with one shared deadline for optional images.
    private func images(for urls: [String]) async -> [String] {
        guard !urls.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, String)?.self) { group in
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            defer { group.cancelAll() }
            for (index, string) in urls.enumerated() {
                group.addTask {
                    guard let url = URL(string: string) else { return (index, "") }
                    return (index, await image(url))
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
            Self.extractArticle,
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

    /// Parse in an inert document and copy only structural markup, text and HTTP(S) links.
    /// Creating fresh elements drops event handlers, remote styles and embedded content.
    private static let extractArticle = #"""
        if (plainText) {
            if (!source.trim()) return null;
            const pre = document.createElement("pre");
            pre.textContent = source;
            document.body.append(pre);
            return [];
        }

        const doc = document.implementation.createHTMLDocument();
        doc.documentElement.innerHTML = source;
        const candidates = 'article,main,[role="main"],[itemprop="articleBody"]';
        const password = doc.querySelector('input[type="password"]');
        const loginRoot = password && (password.closest(candidates) || doc.body);
        doc.querySelectorAll("script,style,template,nav,aside,footer,form,iframe,object,embed,svg,video,audio," +
                             "button,select,textarea,[hidden],[aria-hidden=true]")
            .forEach(el => el.remove());
        if (!doc.body) return null;

        // Score each text node only for its closest candidate. Otherwise a main
        // containing a full article and several related cards always wins.
        const scores = new Map();
        const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) {
            const parent = walker.currentNode.parentElement;
            const text = walker.currentNode.data.trim();
            if (!text || parent.closest("noscript,a,h1,h2,h3,h4,h5,h6")) continue;
            const candidate = parent.closest(candidates) || doc.body;
            const weight = parent.closest("p,pre,blockquote") ? 2 : 1;
            scores.set(candidate, (scores.get(candidate) || 0) + weight * text.length);
        }
        // Outside text (often comments) is a fallback, never a competitor
        // for a semantic container with its own readable prose.
        let root = doc.body;
        for (const [candidate, score] of scores) {
            if (candidate !== doc.body && (root === doc.body || score > scores.get(root))) root = candidate;
        }
        const best = scores.get(root) || 0;

        // Prune only short, standalone teasers. A wrapper can score zero
        // when all its prose belongs to a nested articleBody.
        if (root !== doc.body) {
            const teaserLimit = Math.min(best / 4, 160);
            for (const article of root.querySelectorAll("article")) {
                if ((scores.get(article) || 0) < teaserLimit && !article.querySelector(candidates)) article.remove();
            }
        }

        // Keep short posts, but reject obvious sign-in forms and teaser pages.
        const text = root.textContent.trim().replace(/\s+/g, " ");
        const prompt = /(sign ?in|log ?in|subscribe|register) to (continue|keep reading|read|access|unlock)\b/i;
        const paywall = /(subscribers|members)[ -]only\b|this (post|article|content) is (only )?for (paid )?(subscribers|members)\b/i;
        if (text.length < 1000 && (prompt.test(text) || paywall.test(text))) return "restricted";
        if (/^(sign ?in|log ?in|subscribe)$/i.test(text) || (loginRoot === root && text.length < 200)) return "restricted";
        if (!best || /^(loading|just a moment)[.…]*$/i.test(text) ||
            (text.length < 200 && /enable javascript to (continue|view|run)/i.test(text))) return null;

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
            if (!value?.trim()) return null;
            try {
                const url = new URL(value, base);
                if (["https:", "http:"].includes(url.protocol) && !url.username && !url.password) return url.href;
            } catch {}
            return null;
        }
        function bestSource(set) {
            if (!set) return null;
            // Read the URL as a token so a comma inside a data URL never turns
            // its payload into a relative URL. Prefer up to 1600w or 2x.
            let best = null, score = -Infinity;
            for (const [, token, descriptor] of set.matchAll(/([^\s,]\S*)(?:(?<!,)\s+([^,]*))?/g)) {
                const url = resolve(token.replace(/,+$/, ""));
                const match = /^(\d+(?:\.\d+)?|\.\d+)(w|x)$/.exec(descriptor?.trim() || "1x");
                if (!url || !match) continue;
                const width = Number(match[1]) * (match[2] === "x" ? 800 : 1);
                // If every variant is oversized, take the smallest one.
                const rank = width <= 1600 ? width : -width;
                if (width > 0 && rank > score) {
                    best = url;
                    score = rank;
                }
            }
            return best;
        }
        function imageURL(img) {
            if (img.parentElement?.localName === "picture") {
                for (const source of img.parentElement.querySelectorAll("source")) {
                    if (source.media && !matchMedia(source.media).matches) continue;
                    if (source.type && !/^image\/(jpeg|png|gif|webp|avif)$/i.test(source.type)) continue;
                    const url = bestSource(source.dataset.srcset) || bestSource(source.getAttribute("srcset")) ||
                        resolve(source.dataset.src) || resolve(source.getAttribute("src"));
                    if (url) return url;
                }
            }
            return bestSource(img.dataset.srcset) || bestSource(img.getAttribute("srcset")) ||
                resolve(img.dataset.src) || resolve(img.getAttribute("src"));
        }

        // Some parsers leave noscript contents as raw text. Parse those only in
        // the inert document, and send just the images through the same whitelist.
        for (const fallback of root.querySelectorAll("noscript")) {
            const template = doc.createElement("template");
            template.innerHTML = fallback.innerHTML;
            const pictures = [...template.content.querySelectorAll("img")].map(img => {
                const replacement = doc.createElement("img");
                replacement.dataset.src = imageURL(img) || "";
                replacement.alt = img.alt;
                return replacement;
            });
            const previous = fallback.previousElementSibling;
            if (pictures.length && previous?.matches("img")) {
                const url = imageURL(previous);
                if (!url || url === pictures[0].dataset.src || /\/(placeholder|spacer|blank)\./i.test(url)) {
                    if (!pictures[0].alt) pictures[0].alt = previous.alt;
                    previous.remove();
                }
            }
            fallback.replaceWith(...pictures);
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
                    const src = imageURL(node);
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
        """#
}
