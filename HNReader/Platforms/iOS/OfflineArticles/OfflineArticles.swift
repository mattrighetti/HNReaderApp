import Foundation
import Observation

enum OfflineArticle: Codable, Sendable {
    case html(String)
    case pdf(Data)
}

@MainActor
@Observable
final class OfflineArticles {
    enum Status {
        case notDownloaded, downloading, available, failed
    }

    private var statuses: [Int: Status] = [:]
    @ObservationIgnored private var tasks: [Int: Task<Void, Never>] = [:]

    private static let retryKey = "offlineArticlesNeedingRetry"
    private let defaults: UserDefaults?
    private let files: ArticleFiles
    private let fetch: @Sendable (URL) async throws -> OfflineArticle

    init(
        directory: URL = URL.applicationSupportDirectory.appending(path: "OfflineArticles"),
        defaults: UserDefaults? = nil,
        fetch: @escaping @Sendable (URL) async throws -> OfflineArticle = {
            try await ArticleDownloader.shared.download($0)
        }
    ) {
        files = ArticleFiles(directory: directory)
        self.defaults = defaults
        self.fetch = fetch

        // Index only filenames. Article bodies are read on demand.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasSuffix(".article") {
            if let id = Int(name.dropLast(".article".count)) {
                statuses[id] = .available
            }
        }

        // A task interrupted by termination won't resume on its own.
        for id in defaults?.array(forKey: Self.retryKey) as? [Int] ?? [] {
            statuses[id] = .failed
        }
    }

    /// Persists pending and failed IDs so both offer a retry after relaunch.
    /// The files on disk tell us which other downloads completed.
    private func setStatus(_ status: Status?, id: Int) {
        statuses[id] = status

        defaults?.set(
            statuses.compactMap { id, status in
                status == .downloading || status == .failed ? id : nil
            },
            forKey: Self.retryKey
        )
    }

    /// Returns `nil` when the UI should hide download controls and `.notDownloaded`
    /// when the reader can start a download.
    func status(for item: Item) -> Status? {
        guard item.type != .comment, item.type != .pollopt, let url = item.articleURL,
            url.user == nil, url.password == nil, url.host?.isEmpty == false
        else { return nil }

        return statuses[item.id] ?? .notDownloaded
    }

    /// Starts a new download or retries a failure. Repeated taps during a transfer have no effect.
    func download(_ item: Item) {
        guard let status = status(for: item), status == .notDownloaded || status == .failed,
            let url = item.articleURL
        else { return }

        let id = item.id
        setStatus(.downloading, id: id)

        // A rapid re-save must wait for the previous copy to be removed.
        let removal = tasks[id]
        tasks[id] = Task { [weak self, files, fetch] in
            await removal?.value

            do {
                try Task.checkCancellation()
                let article = try await fetch(url)
                try await files.write(article, id: id)

                // An unsave may have replaced this task while the write was in progress.
                // Leave the replacement task and its status alone.
                guard !Task.isCancelled else { return }
                self?.setStatus(.available, id: id)
            } catch {
                guard !Task.isCancelled else { return }
                self?.setStatus(.failed, id: id)
            }

            self?.tasks[id] = nil
        }
    }

    /// Finish deletions interrupted between persisting the bookmark list and removing the files.
    func removeUnsaved(keeping savedIDs: Set<Int>) {
        for id in statuses.keys where !savedIDs.contains(id) {
            remove(id: id)
        }
    }

    /// Clears the download state immediately and queues file deletion. The caller owns the bookmark.
    func remove(id: Int) {
        guard statuses[id] != nil else { return }

        setStatus(nil, id: id)
        tasks[id]?.cancel()

        tasks[id] = Task { [weak self, files] in
            await files.remove(id: id)
            if self?.statuses[id] == nil { self?.tasks[id] = nil }
        }
    }

    /// Only mark an available copy as failed so a late read error cannot interrupt a retry.
    func markUnavailable(id: Int) {
        if statuses[id] == .available { setStatus(.failed, id: id) }
    }

    /// Reads only from disk. A missing or corrupt copy can be downloaded again from the saved item.
    func read(id: Int) async throws -> OfflineArticle {
        do {
            return try await files.read(id: id)
        } catch {
            markUnavailable(id: id)
            throw error
        }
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

    func read(id: Int) throws -> OfflineArticle {
        try PropertyListDecoder().decode(OfflineArticle.self, from: Data(contentsOf: file(id)))
    }

    func remove(id: Int) {
        try? FileManager.default.removeItem(at: file(id))
    }
}
