import Foundation
import GRDB
import Observation
import OSLog
import SQLiteData

// Each edit is immutable. CloudKit can deliver edits in any order.
@Table("storyBookmarkEdits")
struct StoryBookmarkEdit {
    let id: String
    let storyID: String
    let generation: Int
    let savedAt: Double?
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
    @ObservationIgnored private var metadataRefresh: Task<Void, Error>?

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
        migrator.registerMigration("Order bookmark edits independently of device clocks") { db in
            try BookmarkMigration.repairEarlierImports(db, previous: previous)
            try db.execute(sql: """
                CREATE TABLE storyBookmarkEdits (
                    id TEXT PRIMARY KEY NOT NULL,
                    storyID TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
                    generation INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
                    savedAt REAL
                ) STRICT;
                CREATE INDEX storyBookmarkEditsByStory ON storyBookmarkEdits(storyID, generation DESC);
                """)
            try BookmarkMigration.importExplicitEdits(db, previous: previous)
            try db.execute(sql: """
                DROP VIEW savedBookmarks;
                CREATE VIEW latestStoryBookmarkEdits AS
                    SELECT edit.* FROM storyBookmarkEdits AS edit
                    JOIN (SELECT DISTINCT storyID FROM storyBookmarkEdits) AS stories
                    ON edit.id = (
                        SELECT candidate.id FROM storyBookmarkEdits AS candidate
                        WHERE candidate.storyID = stories.storyID
                        ORDER BY candidate.generation DESC, candidate.savedAt IS NOT NULL, candidate.id DESC
                        LIMIT 1
                    );
                CREATE VIEW savedBookmarks AS
                    SELECT storyID AS id, savedAt, 1 AS isStory FROM latestStoryBookmarkEdits
                    WHERE savedAt IS NOT NULL
                    UNION ALL
                    SELECT imported.id, imported.savedAt, 1 FROM importedStoryBookmarks AS imported
                    WHERE NOT EXISTS (SELECT 1 FROM storyBookmarkEdits WHERE storyID = imported.id)
                    UNION ALL
                    SELECT id, localSavedAt, 0 FROM bookmarkItems WHERE localSavedAt IS NOT NULL;
                DROP TABLE storyBookmarks;
                """)
        }
        let oldAccount = BookmarkMigration.accountID(from: previous)
        let hadUnscopedSync = path.map(Self.hasSyncMetadata) ?? false
        migrator.registerMigration("Bind bookmark sync to an iCloud account") { db in
            try db.execute(sql: "CREATE TABLE bookmarkSyncOwner (accountID TEXT NOT NULL) STRICT")
            if hadUnscopedSync {
                // The earlier build persisted sync metadata without identifying the account.
                try db.execute(sql: "INSERT INTO bookmarkSyncOwner VALUES ('')")
            } else if let oldAccount {
                try db.execute(sql: "INSERT INTO bookmarkSyncOwner VALUES (?)", arguments: [oldAccount])
            }
        }
        try migrator.migrate(database)
        observation = ValueObservation.tracking { db in try Self.readSnapshot(db) }
            .start(in: database, scheduling: .immediate, onError: { [weak self] error in
                self?.errorMessage = error.localizedDescription
            }, onChange: { [weak self] value in
                guard let self, snapshot != value else { return }
                snapshot = value
            })
    }

    enum SyncOwnership: Equatable {
        case authorized, differentAccount, unknownAccount
    }

    func authorizeSync(account: String) throws -> SyncOwnership {
        try database.write { db in
            if let owner = try String.fetchOne(db, sql: "SELECT accountID FROM bookmarkSyncOwner") {
                if owner.isEmpty { return .unknownAccount }
                return owner == account ? .authorized : .differentAccount
            }
            try db.execute(sql: "INSERT INTO bookmarkSyncOwner VALUES (?)", arguments: [account])
            return .authorized
        }
    }

    nonisolated private static func hasSyncMetadata(for path: String) -> Bool {
        let database = URL(filePath: path)
        let name = database.deletingPathExtension().lastPathComponent
        let metadata = database.deletingLastPathComponent().appendingPathComponent(
            ".\(name).metadata-\(BookmarkSync.containerID).sqlite"
        )
        return FileManager.default.fileExists(atPath: metadata.path)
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
        snapshot = try database.write { db in
            let id = String(item.id)
            if try Self.removeIfSaved(id, in: db) { return try Self.readSnapshot(db) }
            let date = Date().timeIntervalSince1970
            // A sparse HN response can omit type and title on a known story.
            let knownStory = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM storyBookmarkEdits WHERE storyID = ?
                              UNION ALL SELECT 1 FROM importedStoryBookmarks WHERE id = ?)
                """, arguments: [id, id]) == true
            let isStory = knownStory || item.isBookmarkableStory
            try Self.cache(item, localSavedAt: isStory ? nil : date, in: db)
            if isStory { try Self.recordEdit(id, savedAt: date, in: db) }
            return try Self.readSnapshot(db)
        }
    }

    func remove(id: Int) throws {
        let updated = try database.write { db in
            try Self.removeIfSaved(String(id), in: db) ? Self.readSnapshot(db) : nil
        }
        if let updated { snapshot = updated }
    }

    nonisolated private static func removeIfSaved(_ id: String, in db: Database) throws -> Bool {
        guard let story = try Bool.fetchOne(db, sql: "SELECT isStory FROM savedBookmarks WHERE id = ?",
                                            arguments: [id]) else { return false }
        if story { try recordEdit(id, savedAt: nil, in: db) }
        try db.execute(sql: "DELETE FROM bookmarkItems WHERE id = ?", arguments: [id])
        return true
    }

    nonisolated private static func recordEdit(_ storyID: String, savedAt: Double?, in db: Database) throws {
        let generation = try Int.fetchOne(db, sql: """
            SELECT coalesce(max(generation), 0) + 1 FROM storyBookmarkEdits WHERE storyID = ?
            """, arguments: [storyID]) ?? 1
        try db.execute(sql: "INSERT INTO storyBookmarkEdits VALUES (?, ?, ?, ?)",
                       arguments: [UUID().uuidString, storyID, generation, savedAt])
    }

    nonisolated fileprivate static func cache(_ item: Item, localSavedAt: Double?, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO bookmarkItems(id, payload, localSavedAt) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, localSavedAt = excluded.localSavedAt
            """, arguments: [String(item.id), try JSONEncoder().encode(item), localSavedAt])
    }

    func refreshMetadata(
        forceRefresh: Bool, load: @escaping @MainActor ([Int], Bool) async throws -> [Item]
    ) async throws {
        while let running = metadataRefresh {
            _ = await running.result
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        let task = Task {
            defer { metadataRefresh = nil }
            try await loadMetadata(forceRefresh: forceRefresh, load: load)
        }
        metadataRefresh = task
        try await task.value
    }

    private func loadMetadata(forceRefresh: Bool, load: ([Int], Bool) async throws -> [Item]) async throws {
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
            for item in items where item.title?.isEmpty == false && item.deleted != true {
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
    private static let logger = Logger(subsystem: "HNReader", category: "Bookmarks")

    private struct PreviousLibrary: Decodable {
        struct Change: Decodable {
            var version: Int?
            var date: Date?
            var isSaved: Bool?
            var item: Item?

            func restoredVersion(savedDate: Date?) -> Int {
                let version = version ?? 0
                guard version > 0, isSaved ?? (item != nil || savedDate != nil),
                      let date = date ?? savedDate else { return version }
                let index = -date.timeIntervalSince1970
                return index >= 0 && index.rounded(.down) == index ? -1 : version
            }
        }

        var items: [Item]
        var dates: [Int: Date]
        var pending: [Int: Change]
        var confirmed: [Int: Change]?
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data?, key: String) -> Value? {
        guard let data else { return nil }
        do { return try JSONDecoder().decode(type, from: data) }
        catch {
            logger.error("Could not decode \(key): \(error.localizedDescription)")
            return nil
        }
    }

    // Both the old migration and the repair of already migrated stores use the same classification.
    private static func legacySaveIDs(_ library: PreviousLibrary) -> Set<Int> {
        Set(revisions(in: library).compactMap { id, change in
            change.restoredVersion(savedDate: library.dates[id]) < 0 ? id : nil
        })
    }

    private static func revisions(in library: PreviousLibrary) -> [Int: PreviousLibrary.Change] {
        (library.confirmed ?? [:]).merging(library.pending) { _, pending in pending }
    }

    static func accountID(from data: Data?) -> String? {
        struct Account: Decodable { let accountID: String? }
        return data.flatMap { try? JSONDecoder().decode(Account.self, from: $0).accountID }
    }

    static func importExplicitEdits(_ db: Database, previous: Data?) throws {
        let library = decode(PreviousLibrary.self, from: previous, key: "savedLibraryV1")
        let archived = library.map(revisions(in:)) ?? [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, savedAt FROM storyBookmarks") {
            let id: String = row["id"]
            let savedAt: Double? = row["savedAt"]
            let generation: Int
            if let storyID = Int(id), let change = archived[storyID],
               library?.dates[storyID]?.timeIntervalSince1970 == savedAt {
                generation = max(0, change.version ?? 0)
            } else {
                generation = 0
            }
            let editID = "migration-\(id)-\(generation)-\(savedAt.map { String($0.bitPattern) } ?? "removed")"
            try db.execute(sql: "INSERT INTO storyBookmarkEdits VALUES (?, ?, ?, ?)",
                           arguments: [editID, id, generation, savedAt])
        }
    }

    static func repairEarlierImports(_ db: Database, previous: Data?) throws {
        guard let library = decode(PreviousLibrary.self, from: previous, key: "savedLibraryV1") else { return }
        for id in legacySaveIDs(library) {
            guard let date = library.dates[id]?.timeIntervalSince1970 else { continue }
            let arguments: StatementArguments = [String(id), date]
            // A later explicit save or removal has a different value and must survive the repair.
            try db.execute(sql: """
                INSERT OR IGNORE INTO importedStoryBookmarks(id, savedAt)
                SELECT id, savedAt FROM storyBookmarks WHERE id = ? AND savedAt = ?
                """, arguments: arguments)
            try db.execute(sql: "DELETE FROM storyBookmarks WHERE id = ? AND savedAt = ?", arguments: arguments)
        }
    }

    static func run(_ db: Database, legacy: Data?, previous: Data?) throws {
        let items: [Item]
        let dates: [Int: Date]
        var explicit = Set<Int>()
        var knownStories = Set<Int>()
        if let library = decode(PreviousLibrary.self, from: previous, key: "savedLibraryV1") {
            items = library.items
            dates = library.dates
            knownStories = Set(revisions(in: library).keys)
            explicit = knownStories.subtracting(legacySaveIDs(library))
        } else {
            items = decode([Item].self, from: legacy, key: "savedStories") ?? []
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
            try db.execute(sql: "INSERT INTO storyBookmarks VALUES (?, ?)",
                           arguments: [String(id), dates[id]?.timeIntervalSince1970])
        }
    }
}
