import Foundation
import Observation

enum OfflineArticle: Codable, Sendable {
    case html(String)
    case pdf(Data)
}

enum OfflineArticleFailure: Error, Equatable, Sendable {
    case offline, network, server, storage, missingCopy, unexpected
    case unavailable, restricted, unsupportedType, tooLarge, noReadableContent, invalidPDF

    init(_ error: Error) {
        switch error {
        case let failure as Self: self = failure
        case URLError.notConnectedToInternet: self = .offline
        case URLError.badURL, URLError.unsupportedURL, URLError.appTransportSecurityRequiresSecureConnection,
             URLError.httpTooManyRedirects, URLError.resourceUnavailable:
            self = .unavailable
        case URLError.userAuthenticationRequired: self = .restricted
        case URLError.zeroByteResource: self = .noReadableContent
        case URLError.dataLengthExceedsMaximum: self = .tooLarge
        case is URLError: self = .network
        case is CocoaError: self = .storage
        default: self = .unexpected
        }
    }

    var canRetry: Bool {
        switch self {
        case .offline, .network, .server, .storage, .missingCopy, .unexpected: true
        case .unavailable, .restricted, .unsupportedType, .tooLarge, .noReadableContent, .invalidPDF: false
        }
    }

    var message: String {
        switch self {
        case .offline: "You’re offline. Reconnect to the internet and try again."
        case .network: "Couldn’t connect to the site. Check your connection and try again."
        case .server: "The site is temporarily unavailable. Try again later."
        case .storage: "Couldn’t save the article. Check the available space on your device."
        case .missingCopy: "The offline copy is missing or damaged. Download the article again."
        case .unexpected: "Couldn’t finish preparing the offline copy. Try again."
        case .unavailable: "This article isn’t available for download."
        case .restricted: "This site may require a login or subscription. Open the article in your browser."
        case .unsupportedType: "Only web pages, plain text and PDFs can be saved offline."
        case .tooLarge: "This file exceeds the download limit of 4 MB for text or web pages and 12 MB for PDFs."
        case .noReadableContent: "No readable text was found. Open the article in your browser."
        case .invalidPDF: "This PDF is damaged, empty or encrypted."
        }
    }
}

@MainActor
@Observable
final class OfflineArticles {
    enum Status: Equatable {
        case notDownloaded, downloading, available, failed(OfflineArticleFailure)

        var canDownload: Bool {
            switch self {
            case .notDownloaded: true
            case .downloading, .available: false
            case let .failed(reason): reason.canRetry
            }
        }
    }

    private var statuses: [Int: Status] = [:]
    @ObservationIgnored private var downloads: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var removals: [Int: Task<Void, Never>] = [:]

    private let files: ArticleFiles
    private let fetch: @Sendable (URL) async throws -> OfflineArticle

    init(
        directory: URL = URL.applicationSupportDirectory.appending(path: "OfflineArticles"),
        fetch: @escaping @Sendable (URL) async throws -> OfflineArticle = {
            try await ArticleDownloader.shared.download($0)
        }
    ) {
        files = ArticleFiles(directory: directory)
        self.fetch = fetch

        // Only completed files survive a relaunch. Article bodies are read on demand.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasSuffix(".article") {
            if let id = Int(name.dropLast(".article".count)) {
                statuses[id] = .available
            }
        }
    }

    /// Returns `nil` when the UI should hide download controls and `.notDownloaded`
    /// when the reader can start a download.
    func status(for item: Item) -> Status? {
        guard item.type != .comment, item.type != .pollopt, let url = item.articleURL,
              url.user == nil, url.password == nil, url.host?.isEmpty == false
        else { return nil }

        return statuses[item.id] ?? .notDownloaded
    }

    /// Only start a fresh download or retry a temporary failure.
    func download(_ item: Item) {
        guard status(for: item)?.canDownload == true, let url = item.articleURL else { return }

        let id = item.id
        statuses[id] = .downloading

        // A rapid re-save must wait for the previous copy to be removed.
        let removal = removals[id]
        downloads[id] = Task { [weak self, files, fetch] in
            await removal?.value

            do {
                try Task.checkCancellation()
                let article = try await fetch(url)
                try await files.write(article, id: id)

                // An unsave may have replaced this task while the write was in progress.
                // Leave the replacement task and its status alone.
                guard !Task.isCancelled else { return }
                self?.statuses[id] = .available
            } catch {
                guard !Task.isCancelled else { return }
                self?.statuses[id] = .failed(OfflineArticleFailure(error))
            }

            self?.downloads[id] = nil
        }
    }

    /// Finish deletions interrupted between persisting the bookmark list and removing the files.
    func removeUnsaved(keeping savedIDs: Set<Int>) {
        for id in statuses.keys where !savedIDs.contains(id) {
            remove(id: id)
        }
    }

    /// Cancel transfers immediately, but keep a completed copy available until deletion succeeds.
    func remove(id: Int) {
        guard statuses[id] != nil else { return }

        if let download = downloads.removeValue(forKey: id) {
            download.cancel()
            statuses[id] = nil
        }

        // A second unsave can cancel a download still waiting on this same removal.
        guard removals[id] == nil else { return }
        removals[id] = Task { [weak self, files] in
            let removed = await files.remove(id: id)
            if removed, self?.downloads[id] == nil { self?.statuses[id] = nil }
            self?.removals[id] = nil
        }
    }

    /// Only a missing or corrupt file requires a new download.
    func read(id: Int) async throws -> OfflineArticle {
        guard let article = try await files.read(id: id) else {
            if statuses[id] == .available { statuses[id] = .failed(.missingCopy) }
            throw OfflineArticleFailure.missingCopy
        }
        return article
    }
}

/// Serialize deletion with the final cancellation check and atomic write.
private actor ArticleFiles {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    private func file(_ id: Int) -> URL {
        directory.appending(path: "\(id).article")
    }

    /// Excludes replaceable downloads from backups and publishes each complete file atomically.
    func write(_ article: OfflineArticle, id: Int) throws {
        try Task.checkCancellation()

        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        let data = try PropertyListEncoder().encode(article)

        // Encoding can outlive the bookmark. Check again before committing the file.
        try Task.checkCancellation()
        try data.write(to: file(id), options: .atomic)
    }

    func read(id: Int) throws -> OfflineArticle? {
        do {
            let data = try Data(contentsOf: file(id))
            return try PropertyListDecoder().decode(OfflineArticle.self, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch is DecodingError {
            // Don't index an unreadable copy as available on the next launch.
            _ = remove(id: id)
            return nil
        }
    }

    func remove(id: Int) -> Bool {
        do {
            try FileManager.default.removeItem(at: file(id))
            return true
        } catch CocoaError.fileNoSuchFile {
            return true
        } catch {
            return false
        }
    }
}
