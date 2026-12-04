import Foundation
import SwiftData

/// A nil snapshot records an explicit removal, including while offline.
struct ArticleChange: Codable {
    let id: Int
    let item: Item?
    let date: Date
    let version: Int
    let revision: UUID

    func isNewer(than other: ArticleChange) -> Bool {
        version == other.version ? revision.uuidString > other.revision.uuidString : version > other.version
    }

    private enum CodingKeys: String, CodingKey {
        case id, item, date, version, revision
    }

    init(id: Int, item: Item?, date: Date, version: Int, revision: UUID) {
        self.id = id
        self.item = item
        self.date = date
        self.version = version
        self.revision = revision
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        item = try container.decodeIfPresent(Item.self, forKey: .item)
        date = try container.decode(Date.self, forKey: .date)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
        revision = try container.decode(UUID.self, forKey: .revision)
    }
}

@Model
final class SavedArticleRecord {
    var payload: Data = Data()

    init(_ change: ArticleChange) throws {
        payload = try JSONEncoder().encode(change)
    }

    init(payload: Data) {
        self.payload = payload
    }
}

@MainActor
final class SavedArticleStore {
    private let container: ModelContainer

    init(inMemory: Bool = false) throws {
        let configuration = ModelConfiguration("SavedArticles", isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: inMemory ? .none : .private("iCloud.com.mattrighetti.HNReader"))
        container = try ModelContainer(for: SavedArticleRecord.self, configurations: configuration)
    }

    /// Use a fresh context so imports from the CloudKit mirroring delegate are visible.
    func reconcile(_ pending: [Int: ArticleChange]) throws -> [Int: ArticleChange] {
        let context = ModelContext(container)
        var latest = [Int: ArticleChange]()
        var records = [Int: [SavedArticleRecord]]()
        for record in try context.fetch(FetchDescriptor<SavedArticleRecord>()) {
            guard let change = try? JSONDecoder().decode(ArticleChange.self, from: record.payload) else {
                continue
            }
            records[change.id, default: []].append(record)
            if latest[change.id].map({ change.isNewer(than: $0) }) ?? true {
                latest[change.id] = change
            }
        }
        // Replace only observed revisions. Concurrent offline changes may arrive later.
        for change in pending.values {
            if let previous = latest[change.id], !change.isNewer(than: previous) { continue }
            context.insert(try SavedArticleRecord(change))
            for record in records[change.id] ?? [] { context.delete(record) }
            latest[change.id] = change
        }
        if context.hasChanges { try context.save() }
        return latest
    }

    #if DEBUG
        func insertRawPayloadForTesting(_ payload: Data) throws {
            let context = ModelContext(container)
            context.insert(SavedArticleRecord(payload: payload))
            try context.save()
        }
    #endif
}
