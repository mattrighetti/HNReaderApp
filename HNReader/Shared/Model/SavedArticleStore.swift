import Foundation
import SwiftData

struct ArticleChange: Codable {
    let id: Int
    let isSaved: Bool
    let date: Date
    let version: Int
    let revision: UUID

    func isNewer(than other: ArticleChange) -> Bool {
        version == other.version ? revision.uuidString > other.revision.uuidString : version > other.version
    }

    private enum CodingKeys: String, CodingKey {
        case id, isSaved, item, date, version, revision
    }

    init(id: Int, isSaved: Bool, date: Date, version: Int, revision: UUID) {
        self.id = id
        self.isSaved = isSaved
        self.date = date
        self.version = version
        self.revision = revision
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        // Older records stored the full Item and represented removals with nil.
        isSaved = try container.decodeIfPresent(Bool.self, forKey: .isSaved)
            ?? (try container.decodeIfPresent(Item.self, forKey: .item) != nil)
        date = try container.decode(Date.self, forKey: .date)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
        revision = try container.decode(UUID.self, forKey: .revision)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(isSaved, forKey: .isSaved)
        try container.encode(date, forKey: .date)
        try container.encode(version, forKey: .version)
        try container.encode(revision, forKey: .revision)
    }
}

@Model
final class SavedArticleRecord {
    var articleID: Int?
    var isSaved: Bool?
    var savedAt: Date?
    var version: Int?
    var revision: String?

    /// Retained only to decode and migrate records made by earlier app versions.
    var payload: Data?

    init(_ change: ArticleChange) {
        articleID = change.id
        isSaved = change.isSaved
        savedAt = change.date
        version = change.version
        revision = change.revision.uuidString
    }

    init(payload: Data) {
        self.payload = payload
    }

    fileprivate var decodedChange: ArticleChange? {
        if let articleID, let isSaved, let savedAt, let version, let revision,
           let revision = UUID(uuidString: revision) {
            return ArticleChange(id: articleID, isSaved: isSaved, date: savedAt,
                                 version: version, revision: revision)
        }
        guard let payload else { return nil }
        return try? JSONDecoder().decode(ArticleChange.self, from: payload)
    }

    fileprivate var usesLegacyPayload: Bool { articleID == nil && payload != nil }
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
            guard let change = record.decodedChange else { continue }
            records[change.id, default: []].append(record)
            if latest[change.id].map({ change.isNewer(than: $0) }) ?? true {
                latest[change.id] = change
            }
        }
        // Replace only observed revisions. Concurrent offline changes may arrive later.
        for change in pending.values {
            if let previous = latest[change.id], !change.isNewer(than: previous) { continue }
            context.insert(SavedArticleRecord(change))
            for record in records[change.id] ?? [] { context.delete(record) }
            latest[change.id] = change
        }
        // Replace legacy blobs with compact, readable fields after decoding them.
        for (id, legacyRecords) in records {
            guard pending[id] == nil,
                  let change = latest[id],
                  legacyRecords.contains(where: \.usesLegacyPayload)
            else { continue }
            context.insert(SavedArticleRecord(change))
            for record in legacyRecords { context.delete(record) }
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
