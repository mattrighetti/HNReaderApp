//
// Created by Mattia Righetti on 13/06/21.
//

import XCTest
import Observation
import SQLiteData
@testable import HNReader

class ItemTests: XCTestCase {
    func testItemDateIntervalFormatter() {
        let yesterday = Date(timeIntervalSinceNow: -(60 * 60 * 24))
        let item1 = Item(
            id: 213412,
            deleted: false,
            type: .story,
            by: nil,
            time: Int(yesterday.timeIntervalSince1970),
            text: nil,
            dead: nil,
            parent: nil,
            poll: nil,
            kids: nil,
            url: "https://www.reddit.com/r/MechanicalKeyboards",
            score: nil,
            title: nil,
            parts: nil,
            descendants: nil
        )

        XCTAssertEqual("1d", item1.timeStringRepresentation)
        XCTAssertEqual("reddit.com", item1.urlHost)
    }
}

extension ItemTests {
    private func decode(_ json: String) throws -> Item {
        try JSONDecoder().decode(Item.self, from: Data(json.utf8))
    }

    func testDiscussionIDFromHackerNewsLinks() throws {
        let item = try decode(#"{"id":8863,"type":"story"}"#)
        XCTAssertEqual(Item.discussionID(from: item.discussionURL), 8863)

        let links = [
            "https://news.ycombinator.com/item?ref=shared&id=8863#8952",
            "http://NEWS.YCOMBINATOR.COM:80/item?id=8863",
        ]
        for link in links {
            let url = try XCTUnwrap(URL(string: link))
            XCTAssertEqual(Item.discussionID(from: url), 8863, link)
        }
    }

    func testDiscussionIDRejectsUnsupportedLinks() throws {
        let links = [
            "https://news.ycombinator.com.example.com/item?id=8863",
            "https://news.ycombinator.com@example.com/item?id=8863",
            "https://news.ycombinator.com:8443/item?id=8863",
            "https://news.ycombinator.com/user?id=8863",
            "https://news.ycombinator.com/item",
            "https://news.ycombinator.com/item?id=0",
            "https://news.ycombinator.com/item?id=-1",
            "https://news.ycombinator.com/item?id=+8863",
            "https://news.ycombinator.com/item?id=8863&id=8952",
            "https://news.ycombinator.com/item?id=99999999999999999999999",
            "hnreader://news.ycombinator.com/item?id=8863",
        ]
        for link in links {
            let url = try XCTUnwrap(URL(string: link))
            XCTAssertNil(Item.discussionID(from: url), link)
        }
    }

    func testMissingMetadataAndInvalidLinksAreSafe() throws {
        let item = try decode(#"{"id":1,"url":"not a web address"}"#)

        XCTAssertNil(item.urlHost)
        XCTAssertNil(item.articleURL)
        XCTAssertNil(item.timeStringRepresentation)
        XCTAssertEqual(item.discussionURL.absoluteString, "https://news.ycombinator.com/item?id=1")

        let unsafe = try decode(#"{"id":2,"url":"javascript:alert(1)"}"#)

        XCTAssertNil(unsafe.articleURL)

        let host = try decode(#"{"id":3,"url":"https://example.com/www.test"}"#)

        XCTAssertEqual(host.urlHost, "example.com")
    }

    @MainActor
    func testSavedStoriesAndReadStateSurviveRelaunch() throws {
        let suite = "HNReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
        }
        let item = try decode(#"{"id":42,"title":"Keep this story","kids":[43,44]}"#)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("bookmarks.sqlite")
        let state = AppState(defaults: defaults, databaseURL: url)
        state.toggleSaved(item)
        state.markRead(item)
        state.markRead(item)

        let restored = AppState(defaults: defaults, databaseURL: url)

        XCTAssertNil(state.bookmarkError)
        XCTAssertNil(restored.bookmarkError)
        XCTAssertEqual(restored.savedItems, [item])
        XCTAssertEqual(restored.readIDs, [42])

        restored.toggleSaved(item)

        XCTAssertTrue(AppState(defaults: defaults, databaseURL: url).savedItems.isEmpty)
        XCTAssertEqual(AppState(defaults: defaults).readIDs, [42])
    }

    @MainActor
    func testSavedCommentsPreserveTheirContentAlongsideExistingStories() throws {
        let suite = "HNReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Start with the existing on-disk format so upgrades keep saved stories.
        let story = try decode(#"{"id":42,"type":"story","title":"Keep this story"}"#)
        defaults.set(try JSONEncoder().encode([story]), forKey: "savedStories")
        let comment = try decode(#"{"id":43,"type":"comment","by":"reader","parent":42,"text":"A useful <i>comment</i> &amp; its context.","kids":[44],"time":1700000000}"#)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("bookmarks.sqlite")
        let state = AppState(defaults: defaults, databaseURL: url)
        state.toggleSaved(comment)

        let restored = AppState(defaults: defaults, databaseURL: url)
        XCTAssertEqual(restored.savedItems, [comment, story])
        XCTAssertTrue(restored.isSaved(comment))
        XCTAssertEqual(restored.savedItems.first?.text, comment.text)
        XCTAssertEqual(restored.savedItems.first?.parent, story.id)
        XCTAssertEqual(restored.savedItems.first?.kids, [44])
        XCTAssertEqual(restored.savedItems.first?.discussionURL.absoluteString,
                       "https://news.ycombinator.com/item?id=43")

        restored.toggleSaved(comment)
        XCTAssertEqual(AppState(defaults: defaults, databaseURL: url).savedItems, [story])
    }

    @MainActor
    func testCorruptSavedDataDoesNotPreventStartup() throws {
        let suite = "HNReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.set(Data("invalid json".utf8), forKey: "savedStories")

        let state = AppState(defaults: defaults)
        XCTAssertNil(state.bookmarkError)
        XCTAssertTrue(state.savedItems.isEmpty)
        state.toggleSaved(try decode(#"{"id":42,"type":"story","title":"After recovery"}"#))
        XCTAssertNil(state.bookmarkError)
        XCTAssertEqual(defaults.data(forKey: "savedStories"), Data("invalid json".utf8))
    }
}

extension ItemTests {
    @MainActor
    func testExplicitRemovalWinsAgainstLateImportsAndCanBeResaved() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = try BookmarkStore(path: nil, defaults: defaults)
        let story = try decode(#"{"id":42,"type":"story","title":"Offline"}"#)
        try store.toggle(story)
        try store.remove(id: 42)

        // The old phone uploads its legacy list after the removal.
        try store.database.write { db in
            try db.execute(sql: "INSERT INTO importedStoryBookmarks VALUES ('42', 0)")
            XCTAssertNil(try String.fetchOne(db, sql: "SELECT id FROM savedBookmarks"))
        }
        try store.toggle(story)
        try store.database.read { db in
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks"), ["42"])
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT count(*) FROM latestStoryBookmarkEdits"), 1)
        }
    }

    @MainActor
    func testMetadataArrivalCannotUndoRemovalOrSyncComments() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = try BookmarkStore(path: nil, defaults: defaults)
        let story = try decode(#"{"id":42,"type":"story","title":"Remote"}"#)
        let comment = try decode(#"{"id":43,"type":"comment","text":"Local comment"}"#)
        try store.toggle(comment)
        try await store.database.write { db in
            try db.execute(sql: "INSERT INTO storyBookmarkEdits VALUES ('remote-save', '42', 1, 100)")
        }
        try await store.refreshMetadata(forceRefresh: false) { ids, _ in
            XCTAssertEqual(ids, [42])
            try store.remove(id: 42)
            return [story]
        }
        try await store.database.read { db in
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks"), ["43"])
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM bookmarkItems"), ["43"])
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT storyID FROM latestStoryBookmarkEdits"), ["42"])
        }
    }

    @MainActor
    func testImportedBookmarkAppearsInTheObservedLibrary() async throws {
        let store = try BookmarkStore(path: nil, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let bookmarkChanged = expectation(description: "Saved library observed a new bookmark")
        withObservationTracking {
            _ = store.snapshot
        } onChange: {
            bookmarkChanged.fulfill()
        }

        try await store.database.write { db in
            try db.execute(sql: "INSERT INTO storyBookmarkEdits VALUES ('remote-save', '42', 1, 100)")
        }

        await fulfillment(of: [bookmarkChanged], timeout: 2)
        XCTAssertEqual(store.snapshot.ids, [42])
        XCTAssertEqual(store.snapshot.missing, [42])
    }

    @MainActor
    func testEarlierBranchMigratesPendingRemovalAndUnfetchedBookmark() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(Data(#"{"items":[],"dates":{"42":120},"pending":{"43":{"version":3}},"confirmed":{"42":{"version":2}}}"#.utf8), forKey: "savedLibraryV1")
        let store = try BookmarkStore(path: nil, defaults: defaults)
        XCTAssertEqual(store.snapshot.missing, [42])
        try store.database.read { db in
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT storyID FROM latestStoryBookmarkEdits WHERE savedAt IS NULL"), ["43"])
        }
    }

    @MainActor
    func testEarlierPendingImportYieldsToRemoteRemovalAfterRelaunch() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let date = Date(timeIntervalSince1970: -20).timeIntervalSinceReferenceDate
        defaults.set(Data("""
            {"items":[{"id":42,"type":"story","title":"Imported"}],"dates":{"42":\(date)},
             "pending":{"42":{"isSaved":true,"date":\(date),"version":50}}}
            """.utf8), forKey: "savedLibraryV1")
        let store = try BookmarkStore(path: nil, defaults: defaults)
        XCTAssertEqual(store.snapshot.ids, [42])
        try store.database.write { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT count(*) FROM storyBookmarkEdits"), 0)
            try db.execute(sql: "INSERT INTO storyBookmarkEdits VALUES ('remote-removal', '42', 1, NULL)")
            XCTAssertTrue(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks").isEmpty)
        }
    }

    @MainActor
    func testAlreadyMigratedLegacySaveIsDemotedWithoutUndoingLaterEdit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("bookmarks.sqlite").path
        try DatabaseQueue(path: path).write { db in
            try db.execute(sql: """
                CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
                INSERT INTO grdb_migrations VALUES ('Create bookmark library'), ('Import saved items');
                CREATE TABLE storyBookmarks (id TEXT PRIMARY KEY NOT NULL, savedAt REAL) STRICT;
                CREATE TABLE importedStoryBookmarks (id TEXT PRIMARY KEY NOT NULL, savedAt REAL) STRICT;
                CREATE TABLE bookmarkItems (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL, localSavedAt REAL) STRICT;
                CREATE VIEW savedBookmarks AS SELECT id, savedAt, 1 AS isStory FROM storyBookmarks;
                INSERT INTO storyBookmarks VALUES ('42', -20), ('43', 100);
                """)
        }
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let date = Date(timeIntervalSince1970: -20).timeIntervalSinceReferenceDate
        defaults.set(Data("""
            {"items":[],"dates":{"42":\(date),"43":\(date)},
             "pending":{"42":{"isSaved":true,"date":\(date),"version":50},
                        "43":{"isSaved":true,"date":\(date),"version":50}}}
            """.utf8), forKey: "savedLibraryV1")

        let store = try BookmarkStore(path: path, defaults: defaults)
        try store.database.read { db in
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM importedStoryBookmarks"), ["42"])
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT storyID FROM latestStoryBookmarkEdits"), ["43"])
        }
        XCTAssertEqual(store.snapshot.ids, [42, 43])
    }

    @MainActor
    func testStoreStaysWithFirstVerifiedAccountAfterRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("bookmarks.sqlite").path
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let story = try decode(#"{"id":42,"type":"story","title":"Save on account A"}"#)
        let first = try BookmarkStore(path: path, defaults: defaults)
        XCTAssertEqual(try first.authorizeSync(account: "A"), .authorized)
        try first.toggle(story)
        XCTAssertEqual(first.snapshot.ids, [42])

        let restarted = try BookmarkStore(path: path, defaults: defaults)
        XCTAssertEqual(try restarted.authorizeSync(account: "B"), .differentAccount)
        XCTAssertEqual(restarted.snapshot.items, [story])
        XCTAssertEqual(try restarted.authorizeSync(account: "A"), .authorized)
    }

    @MainActor
    func testSlowClockRemovalWinsAgainstLateSaveAndCanBeExplicitlyUndone() throws {
        let store = try BookmarkStore(path: nil, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        try store.database.write { db in
            try db.execute(sql: """
                INSERT INTO storyBookmarkEdits VALUES ('remote-removal', '42', 2, NULL);
                INSERT INTO storyBookmarkEdits VALUES ('stale-save', '42', 1, 9999999999);
                INSERT INTO storyBookmarkEdits VALUES ('concurrent-save', '42', 2, 9999999999);
                """)
            XCTAssertTrue(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks").isEmpty)
        }
        try store.toggle(decode(#"{"id":42,"type":"story","title":"Save again"}"#))
        XCTAssertEqual(store.snapshot.ids, [42])
        try store.database.read { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT generation FROM latestStoryBookmarkEdits"), 3)
        }
    }

    @MainActor
    func testCorruptBranchLibraryFallsBackToLegacyBookmarks() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let broken = Data("broken".utf8)
        defaults.set(broken, forKey: "savedLibraryV1")
        let cached = try decode(#"{"id":42,"type":"story","title":"Recover"}"#)
        defaults.set(try JSONEncoder().encode([cached]), forKey: "savedStories")

        let store = try BookmarkStore(path: nil, defaults: defaults)
        XCTAssertEqual(store.snapshot.items, [cached])
        try store.remove(id: 42)
        XCTAssertTrue(store.snapshot.ids.isEmpty)
        XCTAssertEqual(defaults.data(forKey: "savedLibraryV1"), broken)
    }

    @MainActor
    func testManualRefreshWaitsForAnAutomaticFetch() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = try BookmarkStore(path: nil, defaults: defaults)
        let story = try decode(#"{"id":42,"type":"story","title":"Imported"}"#)
        try await store.database.write { db in
            try db.execute(sql: "INSERT INTO importedStoryBookmarks VALUES ('42', 0)")
        }

        let automaticStarted = expectation(description: "Automatic refresh started")
        var releaseAutomatic: CheckedContinuation<Void, Never>?
        var automaticFinished = false
        let automatic = Task {
            try await store.refreshMetadata(forceRefresh: false) { _, _ in
                await withCheckedContinuation { continuation in
                    releaseAutomatic = continuation
                    automaticStarted.fulfill()
                }
                automaticFinished = true
                return [story]
            }
        }
        await fulfillment(of: [automaticStarted], timeout: 2)
        let manual = Task {
            try await store.refreshMetadata(forceRefresh: true) { ids, forced in
                XCTAssertTrue(automaticFinished)
                XCTAssertTrue(forced)
                XCTAssertEqual(ids, [42])
                return [story]
            }
        }

        // Give a competing request time to reach the loader before finishing the first.
        try await Task.sleep(for: .milliseconds(30))
        releaseAutomatic?.resume()
        try await automatic.value
        try await manual.value
    }

    @MainActor
    func testEarlierUnscopedMirrorCannotClaimCurrentAccount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("bookmarks.sqlite").path
        let metadata = directory.appendingPathComponent(".bookmarks.metadata-\(BookmarkSync.containerID).sqlite")
        try Data().write(to: metadata)
        let store = try BookmarkStore(path: path, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        XCTAssertEqual(try store.authorizeSync(account: "current"), .unknownAccount)
        try store.toggle(decode(#"{"id":42,"type":"story","title":"Still saved locally"}"#))
        XCTAssertEqual(store.snapshot.ids, [42])
    }

    @MainActor
    func testSparseRefreshKeepsCachedStory() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let store = try BookmarkStore(path: nil, defaults: defaults)
        let cached = try decode(#"{"id":42,"type":"story","title":"Cached"}"#)
        let sparse = try decode(#"{"id":42,"deleted":true}"#)
        try store.toggle(cached)
        try await store.refreshMetadata(forceRefresh: true) { _, _ in [sparse] }
        let restored = try await store.database.read { db in
            try XCTUnwrap(Data.fetchOne(db, sql: "SELECT payload FROM bookmarkItems WHERE id = '42'"))
        }
        XCTAssertEqual(try JSONDecoder().decode(Item.self, from: restored), cached)
    }

    func testPollOptionsAcceptLegacyNumberArrayAndMissingField() throws {
        XCTAssertEqual(try decode(#"{"id":42,"parts":7}"#).parts, [7])
        XCTAssertEqual(try decode(#"{"id":42,"parts":[7,8]}"#).parts, [7, 8])
        XCTAssertNil(try decode(#"{"id":42}"#).parts)
    }

    @MainActor
    func testSyncEngineCanResumeWithOfflineRemoval() async throws {
        // SQLiteData uses its in-process CloudKit implementation in preview dependency context.
        try await withDependencies {
            $0.context = .preview
        } operation: {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            addTeardownBlock { try FileManager.default.removeItem(at: directory) }
            let store = try BookmarkStore(path: directory.appendingPathComponent("store.sqlite").path,
                                          defaults: UserDefaults(suiteName: UUID().uuidString)!)
            let engine = try BookmarkSync.makeEngine(for: store)
            let story = try self.decode(#"{"id":42,"type":"story","title":"First save"}"#)
            XCTAssertFalse(engine.isRunning)
            try store.toggle(story)
            try await engine.start()
            try await engine.syncChanges()
            let firstRecordID = try await store.database.read { db in
                let record = try XCTUnwrap(SyncMetadata.all.fetchOne(db)?._lastKnownServerRecordAllFields)
                XCTAssertTrue(record.recordID.recordName.hasSuffix(":storyBookmarkEdits"))
                XCTAssertNotNil(record.encryptedValues["savedAt"])
                return record.recordID
            }
            engine.stop()
            try store.remove(id: 42)
            XCTAssertFalse(engine.isRunning)
            try await engine.start()
            try await engine.syncChanges()
            engine.stop()
            try await store.database.read { db in
                let records = try SyncMetadata.all.fetchAll(db).compactMap(\._lastKnownServerRecordAllFields)
                XCTAssertEqual(records.count, 2)
                let removed = try XCTUnwrap(records.first { $0.recordID != firstRecordID })
                XCTAssertNil(removed.encryptedValues["savedAt"])
                XCTAssertEqual(try String.fetchAll(db, sql: "SELECT storyID FROM latestStoryBookmarkEdits WHERE savedAt IS NULL"), ["42"])
                XCTAssertTrue(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks").isEmpty)
            }
        }
    }
}
