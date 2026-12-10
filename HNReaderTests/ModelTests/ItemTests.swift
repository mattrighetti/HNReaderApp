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
        defer { try? FileManager.default.removeItem(at: directory) }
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
        defer { try? FileManager.default.removeItem(at: directory) }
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
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT count(*) FROM storyBookmarks"), 1)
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
            try db.execute(sql: "INSERT INTO storyBookmarks VALUES ('42', 100)")
        }
        try await store.refreshMetadata(forceRefresh: false) { ids, _ in
            XCTAssertEqual(ids, [42])
            try store.remove(id: 42)
            return [story]
        }
        try await store.database.read { db in
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks"), ["43"])
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM bookmarkItems"), ["43"])
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM storyBookmarks"), ["42"])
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
            try db.execute(sql: "INSERT INTO storyBookmarks VALUES ('42', 100)")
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
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM storyBookmarks WHERE savedAt IS NULL"), ["43"])
        }
    }

    @MainActor
    func testSyncEngineCanResumeWithOfflineRemoval() async throws {
        // SQLiteData uses its in-process CloudKit implementation in preview dependency context.
        try await withDependencies {
            $0.context = .preview
        } operation: {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = try BookmarkStore(path: directory.appendingPathComponent("store.sqlite").path,
                                          defaults: UserDefaults(suiteName: UUID().uuidString)!)
            let engine = try BookmarkSync.makeEngine(for: store)
            let story = try self.decode(#"{"id":42,"type":"story","title":"First save"}"#)
            XCTAssertFalse(engine.isRunning)
            try store.toggle(story)
            try await engine.start()
            try await engine.syncChanges()
            let firstRecord = try await store.database.read { db in
                try XCTUnwrap(SyncMetadata.all.fetchOne(db)?._lastKnownServerRecordAllFields)
            }
            XCTAssertEqual(firstRecord.recordID.recordName, "42:storyBookmarks")
            XCTAssertNotNil(firstRecord.encryptedValues["savedAt"])
            engine.stop()
            try store.remove(id: 42)
            XCTAssertFalse(engine.isRunning)
            try await engine.start()
            try await engine.syncChanges()
            engine.stop()
            try await store.database.read { db in
                let removed = try XCTUnwrap(SyncMetadata.all.fetchOne(db)?._lastKnownServerRecordAllFields)
                XCTAssertEqual(removed.recordID, firstRecord.recordID)
                XCTAssertNil(removed.encryptedValues["savedAt"])
                XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM storyBookmarks WHERE savedAt IS NULL"), ["42"])
                XCTAssertTrue(try String.fetchAll(db, sql: "SELECT id FROM savedBookmarks").isEmpty)
            }
        }
    }
}
