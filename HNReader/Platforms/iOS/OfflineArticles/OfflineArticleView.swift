import SwiftUI
import WebKit

struct OfflineArticleBadge: View {
    let item: Item
    let articles: OfflineArticles

    var body: some View {
        // A Label inherits the hosted table cell's list style, which can
        // reserve an entire row for the icon. Keep this on the source line.
        Group {
            switch articles.status(for: item) {
            case .available:
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                    Text("Offline")
                }

            case .downloading:
                Text("Downloading…")
                    .padding(.leading, 18)
                    .overlay(alignment: .leading) {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityHidden(true)
                    }

            case .failed:
                downloadButton("Retry Download", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityValue("Download failed")

            case .notDownloaded:
                downloadButton("Download", systemImage: "arrow.down.circle")

            case nil:
                EmptyView()
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .layoutPriority(1)
    }

    private func downloadButton(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Button {
            articles.download(item)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: systemImage).accessibilityHidden(true)
                Text(title).underline()
            }
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct OfflineArticleToolbarButton: View {
    let status: OfflineArticles.Status
    let download: () -> Void
    let read: () -> Void
    let deleteDownload: () -> Void

    var body: some View {
        if status == .available {
            Menu {
                Button("Read Offline", systemImage: "book", action: read)
                Button("Delete Download", systemImage: "trash", role: .destructive, action: deleteDownload)
            } label: {
                Label("Offline Article", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
            }
        } else {
            Button(action: download) {
                if status == .downloading {
                    DownloadProgressRing()
                        .accessibilityLabel("Downloading for offline reading")
                } else if status == .failed {
                    Label("Retry Download", systemImage: "arrow.clockwise.circle")
                        .accessibilityValue("Download failed")
                } else {
                    Label("Download for Offline Reading", systemImage: "arrow.down.circle")
                }
            }
            .labelStyle(.iconOnly)
            .tint(status == .failed ? .red : nil)
            .disabled(status == .downloading)
        }
    }
}

private struct DownloadProgressRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    var body: some View {
        Circle()
            .stroke(.tertiary, lineWidth: 2)
            .overlay {
                Circle()
                    .trim(from: 0, to: 0.7)
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .animation(
                        reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false),
                        value: spinning
                    )
            }
            .frame(width: 20, height: 20)
            // Match the optical padding of the circled toolbar symbols.
            .padding(3)
            .onAppear { spinning = true }
            .accessibilityElement(children: .ignore)
    }
}

struct OfflineArticleView: View {
    let item: Item
    let articles: OfflineArticles
    @Environment(\.dismiss) private var dismiss
    @State private var page = OfflineReader.makePage()
    @State private var phase = Phase.loading

    private enum Phase { case loading, loaded, failed }

    var body: some View {
        NavigationStack {
            Group {
                if phase == .failed {
                    ContentUnavailableView(
                        "Couldn’t open the offline copy", systemImage: "doc.badge.ellipsis",
                        description: Text("Close the reader and try downloading the article again.")
                    )
                } else {
                    WebView(page)
                        .webViewLinkPreviews(.disabled)
                        .overlay { if phase == .loading { ProgressView() } }
                }
            }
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
                do {
                    let article = try await articles.read(id: item.id)
                    try await OfflineReader.load(article, in: page)
                    phase = .loaded
                } catch {
                    guard !Task.isCancelled else { return }

                    articles.markUnavailable(id: item.id)
                    phase = .failed
                }
            }
        }
    }
}

#if DEBUG
    private actor PreviewDownload {
        private let simulateRetry = ProcessInfo.processInfo.arguments.contains("--fail-first-download")
        private var hasFailed = false

        func fetch() async throws -> OfflineArticle {
            if simulateRetry {
                if !hasFailed {
                    hasFailed = true
                    throw URLError(.notConnectedToInternet)
                }

                // Leave the in-progress state visible for the row layout check.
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

    #Preview("Offline reader") {
        @Previewable @State var articles = OfflineArticles.preview()
        let story = PreviewData.stories[0]

        Group {
            if articles.status(for: story) == .available {
                OfflineArticleView(item: story, articles: articles)
            } else {
                ProgressView()
            }
        }
        .task { articles.download(story) }
    }
#endif

@MainActor
enum OfflineReader {
    /// Gives each reader a private WebKit session with page scripts disabled.
    static func makePage() -> WebPage {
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

            if action.navigationType == .linkActivated, ["http", "https"].contains(url.scheme) {
                await UIApplication.shared.open(url)
            }

            return .cancel
        }
    }

    /// Loads the stored bytes directly. The HTML wrapper allows embedded images and inline
    /// styles while blocking remote resources. Wait for WebKit to finish before showing the page.
    static func load(_ article: OfflineArticle, in page: WebPage) async throws {
        switch article {
        case let .pdf(data):
            for try await _ in page.load(
                data, mimeType: "application/pdf", characterEncoding: .utf8,
                baseURL: URL(string: "about:blank")!
            ) {}

        case let .html(body):
            for try await _ in page.load(html: """
                <!doctype html>
                <meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>
                    :root { color-scheme: light dark; font: -apple-system-body; }
                    body { max-width: 38em; padding: 0 1.15em 3em; margin: auto;
                           font: 1.1rem/1.6 Georgia, serif; overflow-wrap: anywhere; }
                    h1,h2,h3,h4,h5,h6 { font-family: system-ui; line-height: 1.2; }
                    h1 { font-size: 1.65em; }
                    a { color: -apple-system-blue; }
                    img { max-width: 100%; height: auto; }
                    figure { margin: 1em 0; }
                    figcaption { font-size: 0.88em; }
                    blockquote { margin: 1em 0; border-left: 3px solid gray; padding-left: 1em; }
                    pre { white-space: pre-wrap; font-size: 0.9em; }
                    table { display: block; overflow: auto; }
                </style>
                <body>\(body)</body>
                """) {}
        }
    }
}
