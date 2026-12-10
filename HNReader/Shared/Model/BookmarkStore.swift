import Foundation
import GRDB
import Observation
import OSLog
import SQLiteData

// Both devices derive the same CloudKit record name from the Hacker News ID.
// A nil date is an explicit removal. Membership changes touch a single field.
@Table("storyBookmarks")
struct StoryBookmark {
    let id: String
    var savedAt: Double?
}

@Table("importedStoryBookmarks")
struct ImportedStoryBookmark {
    let id: String
    var savedAt: Double
}

struct BookmarkSnapshot: Equatable {
    var items: [Item] = []
    var ids: Set<Int> = []
    var missing: [Int] = []
}

@MainActor
@Observable
final class BookmarkStore {
    let database: any DatabaseWriter
    private(set) var snapshot = BookmarkSnapshot()
    var errorMessage: String?
    @ObservationIgnored private var observation: AnyDatabaseCancellable?

    init(path: String?, defaults: UserDefaults) throws {
        database = try DatabaseQueue(path: path ?? ":memory:")
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Create bookmark library") { db in
            try db.execute(sql: """
                CREATE TABLE storyBookmarks (id TEXT PRIMARY KEY NOT NULL, savedAt REAL) STRICT;
                CREATE TABLE importedStoryBookmarks (
                    id TEXT PRIMARY KEY NOT NULL, savedAt REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0
                ) STRICT;
                CREATE TABLE bookmarkItems (
                    id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL, localSavedAt REAL
                ) STRICT;
                CREATE VIEW savedBookmarks AS
                    SELECT id, savedAt, 1 AS isStory FROM storyBookmarks WHERE savedAt IS NOT NULL
                    UNION ALL
                    SELECT id, savedAt, 1 FROM importedStoryBookmarks AS imported
                    WHERE NOT EXISTS (SELECT 1 FROM storyBookmarks WHERE id = imported.id)
                    UNION ALL
                    SELECT id, localSavedAt, 0 FROM bookmarkItems WHERE localSavedAt IS NOT NULL;
                """)
        }
        let legacy = defaults.data(forKey: "savedStories")
        let previous = defaults.data(forKey: "savedLibraryV1")
        migrator.registerMigration("Import saved items") { db in
            try BookmarkMigration.run(db, legacy: legacy, previous: previous)
        }
        try migrator.migrate(database)
        observation = ValueObservation.tracking { db in try Self.readSnapshot(db) }
            .start(in: database, scheduling: .immediate, onError: { [weak self] error in
                self?.errorMessage = error.localizedDescription
            }, onChange: { [weak self] in self?.snapshot = $0 })
    }

    nonisolated private static func readSnapshot(_ db: Database) throws -> BookmarkSnapshot {
        var result = BookmarkSnapshot()
        let rows = try Row.fetchCursor(db, sql: """
            SELECT saved.id, item.payload FROM savedBookmarks AS saved
            LEFT JOIN bookmarkItems AS item ON item.id = saved.id
            ORDER BY saved.savedAt DESC, saved.id DESC
            """)
        let decoder = JSONDecoder()
        while let row = try rows.next() {
            guard let id = Int(row["id"] as String) else { continue }
            result.ids.insert(id)
            if let data: Data = row["payload"], let item = try? decoder.decode(Item.self, from: data) {
                result.items.append(item)
            } else {
                result.missing.append(id)
            }
        }
        return result
    }

    func toggle(_ item: Item) throws {
        try database.write { db in
            let id = String(item.id)
            if try Self.removeIfSaved(id, in: db) { return }
            let date = Date().timeIntervalSince1970
            // A sparse HN response can omit type and title on a known story.
            let knownStory = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM storyBookmarks WHERE id = ?
                              UNION ALL SELECT 1 FROM importedStoryBookmarks WHERE id = ?)
                """, arguments: [id, id]) == true
            let isStory = knownStory || item.isBookmarkableStory
            try Self.cache(item, localSavedAt: isStory ? nil : date, in: db)
            if isStory { try Self.setStory(id, savedAt: date, in: db) }
        }
    }

    func remove(id: Int) throws {
        try database.write { db in _ = try Self.removeIfSaved(String(id), in: db) }
    }

    nonisolated private static func removeIfSaved(_ id: String, in db: Database) throws -> Bool {
        guard let story = try Bool.fetchOne(db, sql: "SELECT isStory FROM savedBookmarks WHERE id = ?",
                                            arguments: [id]) else { return false }
        if story { try setStory(id, savedAt: nil, in: db) }
        try db.execute(sql: "DELETE FROM bookmarkItems WHERE id = ?", arguments: [id])
        return true
    }

    nonisolated fileprivate static func setStory(_ id: String, savedAt: Double?, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO storyBookmarks(id, savedAt) VALUES (?, ?)
            ON CONFLICT(id) DO UPDATE SET savedAt = excluded.savedAt
            """, arguments: [id, savedAt])
    }

    nonisolated fileprivate static func cache(_ item: Item, localSavedAt: Double?, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO bookmarkItems(id, payload, localSavedAt) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, localSavedAt = excluded.localSavedAt
            """, arguments: [String(item.id), try JSONEncoder().encode(item), localSavedAt])
    }

    func refreshMetadata(forceRefresh: Bool, load: ([Int], Bool) async throws -> [Item]) async throws {
        let ids = try await database.read { db in
            try String.fetchAll(db, sql: """
                SELECT saved.id FROM savedBookmarks AS saved
                LEFT JOIN bookmarkItems AS item ON item.id = saved.id
                WHERE saved.isStory AND (? OR item.id IS NULL)
                """, arguments: [forceRefresh]).compactMap(Int.init)
        }
        guard !ids.isEmpty else { return }
        let items = try await load(ids, forceRefresh)
        try Task.checkCancellation()
        try await database.write { db in
            for item in items {
                // Check membership inside the write transaction. An unsave can happen during the fetch.
                try db.execute(sql: """
                    INSERT INTO bookmarkItems(id, payload)
                    SELECT id, ? FROM savedBookmarks WHERE id = ? AND isStory
                    ON CONFLICT(id) DO UPDATE SET payload = excluded.payload WHERE ?
                    """, arguments: [try JSONEncoder().encode(item), String(item.id), forceRefresh])
            }
        }
    }
}

private extension Item {
    var isBookmarkableStory: Bool {
        switch type {
        case .story, .job, .poll: true
        case nil: title != nil && parent == nil
        case .comment, .pollopt: false
        }
    }
}

// GRDB commits this import and its migration marker in the same transaction.
private enum BookmarkMigration {
    private struct PreviousLibrary: Decodable {
        struct Change: Decodable { var version: Int? }
        var items: [Item]
        var dates: [Int: Date]
        var pending: [Int: Change]
        var confirmed: [Int: Change]?
    }

    static func run(_ db: Database, legacy: Data?, previous: Data?) throws {
        let items: [Item]
        let dates: [Int: Date]
        var explicit = Set<Int>()
        var knownStories = Set<Int>()
        if let previous {
            let library = try JSONDecoder().decode(PreviousLibrary.self, from: previous)
            items = library.items
            dates = library.dates
            let revisions = (library.confirmed ?? [:]).merging(library.pending) { _, pending in pending }
            knownStories = Set(revisions.keys)
            explicit = Set(revisions.compactMap { id, change in (change.version ?? 0) >= 0 ? id : nil })
        } else {
            do {
                items = try legacy.map { try JSONDecoder().decode([Item].self, from: $0) } ?? []
            } catch {
                // Preserve the unreadable defaults blob, as well as the ability to save new items.
                Logger(subsystem: "HNReader", category: "Bookmarks").error("Could not decode savedStories: \(error.localizedDescription)")
                return
            }
            dates = Dictionary(items.enumerated().map { index, item in
                (item.id, Date(timeIntervalSince1970: -Double(index)))
            }, uniquingKeysWith: { first, _ in first })
        }

        var localIDs = Set<Int>()
        for item in items {
            guard let date = dates[item.id]?.timeIntervalSince1970 else { continue }
            let local = !item.isBookmarkableStory && !knownStories.contains(item.id)
            try BookmarkStore.cache(item, localSavedAt: local ? date : nil, in: db)
            if local { localIDs.insert(item.id) }
        }
        for (id, date) in dates where !localIDs.contains(id) && !explicit.contains(id) {
            try db.execute(sql: "INSERT INTO importedStoryBookmarks VALUES (?, ?)",
                           arguments: [String(id), date.timeIntervalSince1970])
        }
        for id in explicit {
            try BookmarkStore.setStory(String(id), savedAt: dates[id]?.timeIntervalSince1970, in: db)
        }
    }
}
