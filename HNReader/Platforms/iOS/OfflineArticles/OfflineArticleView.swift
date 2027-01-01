import PDFKit
import SwiftUI
import WebKit

struct OfflineArticleToolbarButton: View {
    let status: OfflineArticles.Status
    let download: () -> Void
    let read: () -> Void
    let deleteDownload: () -> Void
    @State private var showsFailure = false

    var body: some View {
        switch status {
        case .available:
            Menu {
                Button("Read Offline", systemImage: "book", action: read)
                Button("Delete Download", systemImage: "trash", role: .destructive, action: deleteDownload)
            } label: {
                Label("Offline Article", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
            }
        case .failed(let reason):
            Button("Download Failed", systemImage: "exclamationmark.circle") { showsFailure = true }
                .labelStyle(.iconOnly)
                .accessibilityValue(reason.message)
                .tint(.red)
                .alert("Download Failed", isPresented: $showsFailure) {
                    if reason.canRetry {
                        Button("Retry Download", action: download)
                        Button("Cancel", role: .cancel) {}
                    } else {
                        Button("OK", role: .cancel) {}
                    }
                } message: {
                    Text(reason.message)
                }
        case .notDownloaded, .downloading:
            Button(action: download) {
                if status == .downloading {
                    ProgressView()
                        .frame(width: 26, height: 26)
                        .accessibilityLabel("Downloading for offline reading")
                } else {
                    Label("Download for Offline Reading", systemImage: "arrow.down.circle")
                }
            }
            .labelStyle(.iconOnly)
            .disabled(status == .downloading)
        }
    }
}

struct OfflineArticleView: View {
    let item: Item
    let articles: OfflineArticles
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.loading

    private enum Phase {
        case loading
        case loaded(OfflineReader.Document)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .loading:
                    ProgressView()
                case .loaded(.html(let page)):
                    WebView(page)
                        .scrollContentBackground(.hidden)
                        .webViewLinkPreviews(.disabled)
                case .loaded(.pdf(let document)):
                    OfflinePDFView(document: document, background: appState.readerBackground)
                case .failed(let message):
                    ContentUnavailableView(
                        "Couldn’t open the offline copy", systemImage: "doc.badge.ellipsis",
                        description: Text(message)
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(appState.readerBackground)
            .navigationTitle(item.urlHost ?? "Offline Article")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    if let url = item.articleURL {
                        Link(destination: url) {
                            Label("Open article in browser", systemImage: "safari")
                        }
                        ShareLink(item: url)
                    }
                }
            }
            .task {
                guard case .loading = phase else { return }
                do {
                    let article = try await articles.read(id: item.id)
                    try Task.checkCancellation()
                    let document = try await OfflineReader.load(article, appearance: appState.appearance)
                    try Task.checkCancellation()
                    phase = .loaded(document)
                } catch {
                    guard !Task.isCancelled else { return }

                    if case .failed(let reason) = articles.status(for: item) {
                        phase = .failed(reason.message)
                    } else {
                        phase = .failed("Close the reader and try opening the article again.")
                    }
                }
            }
        }
        .preferredColorScheme(appState.appearance.colorScheme)
    }
}

/// PDFKit lets us color the space around each page without changing the printed content.
private struct OfflinePDFView: UIViewRepresentable {
    let document: PDFDocument
    let background: Color

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.accessibilityIdentifier = "offline.pdf"
        view.delegate = context.coordinator
        view.autoScales = true
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context _: Context) {
        view.backgroundColor = UIColor(background)
    }

    final class Coordinator: NSObject, PDFViewDelegate {
        func pdfViewWillClick(onLink _: PDFView, with url: URL) {
            guard OfflineReader.canOpen(url) else { return }
            Task { @MainActor in await UIApplication.shared.open(url) }
        }
    }
}

#if DEBUG
    private actor PreviewDownload {
        private let simulateRetry = ProcessInfo.processInfo.arguments.contains("--fail-first-download")
        private var hasFailed = false

        func fetch() async throws -> OfflineArticle {
            if ProcessInfo.processInfo.arguments.contains("--offline-pdf") {
                return await MainActor.run {
                    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 190))
                    let data = renderer.pdfData { context in
                        context.beginPage()
                        ("Reading an offline PDF" as NSString).draw(
                            at: CGPoint(x: 18, y: 25), withAttributes: [.foregroundColor: UIColor.black]
                        )
                    }
                    return .pdf(data)
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--unsupported-download") {
                throw OfflineArticleFailure.unsupportedType
            }
            if simulateRetry {
                if !hasFailed {
                    hasFailed = true
                    throw URLError(.notConnectedToInternet)
                }

                // Leave the toolbar progress indicator visible for UI tests.
                try await Task.sleep(for: .seconds(4))
            }

            return .html("<h1>Reading offline</h1><p>This article is saved on your device.</p>")
        }
    }

    extension OfflineArticles {
        static func preview() -> OfflineArticles {
            let request = PreviewDownload()
            return OfflineArticles(directory: URL.temporaryDirectory.appending(path: UUID().uuidString)) { _ in
                try await request.fetch()
            }
        }
    }
#endif

@MainActor
enum OfflineReader {
    enum Document {
        case html(WebPage)
        case pdf(PDFDocument)
    }

    nonisolated static func canOpen(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme) && url.user == nil && url.password == nil
    }

    /// Gives each reader a private WebKit session with page scripts disabled.
    private static func makePage() -> WebPage {
        var config = WebPage.Configuration()
        config.websiteDataStore = .nonPersistent()
        config.defaultNavigationPreferences.allowsContentJavaScript = false

        return WebPage(configuration: config, navigationDecider: NavigationPolicy())
    }

    /// Keep the local document in place. Only an explicit link tap can open the browser.
    private struct NavigationPolicy: WebPage.NavigationDeciding {
        func decidePolicy(
            for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences
        ) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            // WebKit uses about:blank for the document we supply from memory.
            if url.absoluteString == "about:blank" { return .allow }

            if action.navigationType == .linkActivated, OfflineReader.canOpen(url) {
                await UIApplication.shared.open(url)
            }

            return .cancel
        }
    }

    // WebKit can resolve the document before the sheet has inherited its appearance.
    // Keep foreground, background and links together for each forced scheme.
    private static func articleStyle(for appearance: AppState.Appearance) -> String {
        guard let (red, green, blue) = appearance.rgb else {
            return "color-scheme: light dark; background: Canvas; color: CanvasText; --link: -apple-system-blue;"
        }
        let colors =
            appearance.colorScheme == .dark
            ? "color-scheme: dark; color: #f5f5f7; --link: #83bfff;"
            : "color-scheme: light; color: #1c1c1e; --link: #005bbb;"
        return "\(colors) background-color: rgb(\(red), \(green), \(blue));"
    }

    /// Loads the stored bytes directly. The HTML wrapper allows embedded images and inline
    /// styles while blocking remote resources. Wait for WebKit to finish before showing the page.
    static func load(_ article: OfflineArticle, appearance: AppState.Appearance = .system) async throws -> Document {
        switch article {
        case let .pdf(data):
            guard let document = PDFDocument(data: data), !document.isEncrypted, document.pageCount > 0 else {
                throw OfflineArticleFailure.invalidPDF
            }
            return .pdf(document)

        case let .html(body):
            let page = makePage()
            for try await _ in page.load(html: """
                <!doctype html>
                <meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>
                    :root { font: -apple-system-body; \(articleStyle(for: appearance)) }
                    body { max-width: 38em; padding: 0 1.15em 3em; margin: auto;
                           font: 1.1rem/1.6 Georgia, serif; overflow-wrap: anywhere; }
                    h1,h2,h3,h4,h5,h6 { font-family: system-ui; line-height: 1.2; }
                    h1 { font-size: 1.65em; }
                    a { color: var(--link); }
                    img { max-width: 100%; height: auto; }
                    figure { margin: 1em 0; }
                    figcaption { font-size: 0.88em; }
                    blockquote { margin: 1em 0; border-left: 3px solid gray; padding-left: 1em; }
                    pre { white-space: pre-wrap; font-size: 0.9em; }
                    table { display: block; overflow: auto; }
                </style>
                <body>\(body)</body>
                """) {}
            return .html(page)
        }
    }
}
