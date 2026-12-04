//
// Created by Mattia Righetti on 13/06/21.
//

import XCTest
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
        let state = AppState(defaults: defaults)
        state.toggleSaved(item)
        state.markRead(item)
        state.markRead(item)

        let restored = AppState(defaults: defaults)

        XCTAssertEqual(restored.savedItems, [item])
        XCTAssertEqual(restored.readIDs, [42])

        restored.toggleSaved(item)

        XCTAssertTrue(AppState(defaults: defaults).savedItems.isEmpty)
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

        let state = AppState(defaults: defaults)
        state.toggleSaved(comment)

        let restored = AppState(defaults: defaults)
        XCTAssertEqual(restored.savedItems, [comment, story])
        XCTAssertTrue(restored.isSaved(comment))
        XCTAssertEqual(restored.savedItems.first?.text, comment.text)
        XCTAssertEqual(restored.savedItems.first?.parent, story.id)
        XCTAssertEqual(restored.savedItems.first?.kids, [44])
        XCTAssertEqual(restored.savedItems.first?.discussionURL.absoluteString,
                       "https://news.ycombinator.com/item?id=43")

        restored.toggleSaved(comment)
        XCTAssertEqual(AppState(defaults: defaults).savedItems, [story])
    }

    @MainActor
    func testArticleSyncMergesLegacyLibrariesAndKeepsOfflineRemovals() throws {
        let firstSuite = "HNReaderTests.\(UUID())"
        let secondSuite = "HNReaderTests.\(UUID())"
        let first = try XCTUnwrap(UserDefaults(suiteName: firstSuite))
        let second = try XCTUnwrap(UserDefaults(suiteName: secondSuite))
        defer {
            first.removePersistentDomain(forName: firstSuite)
            second.removePersistentDomain(forName: secondSuite)
        }

        let story = try decode(#"{"id":1,"type":"story","title":"First story"}"#)
        let other = try decode(#"{"id":2,"type":"story","title":"Other story"}"#)
        let comment = try decode(#"{"id":3,"type":"comment","parent":1,"text":"Device only"}"#)
        first.set(try JSONEncoder().encode([comment, story]), forKey: "savedStories")
        second.set(try JSONEncoder().encode([story, other]), forKey: "savedStories")

        let store = try SavedArticleStore(inMemory: true)
        let phone = AppState(defaults: first, articleStore: store, syncEnabled: true)
        XCTAssertEqual(phone.savedItems, [comment, story])
        // Queue an unsave with the store unavailable, then reconnect after a relaunch.
        AppState(defaults: first).toggleSaved(story)
        let reconnected = AppState(defaults: first, articleStore: store, syncEnabled: true)
        XCTAssertEqual(reconnected.savedItems, [comment])

        let mac = AppState(defaults: second, articleStore: store, syncEnabled: true)
        XCTAssertEqual(mac.savedItems, [other])
        mac.toggleSaved(story)
        reconnected.refreshSavedArticles()
        XCTAssertEqual(reconnected.savedItems, [story, comment, other])
        XCTAssertEqual(AppState(defaults: second, articleStore: store, syncEnabled: true).savedItems,
                       [story, other])
    }

    @MainActor
    func testICloudSyncIsOptInAndRemembersChangesMadeWhileDisabled() throws {
        let suite = "HNReaderTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let story = try decode(#"{"id":1,"type":"story","title":"Local story"}"#)
        defaults.set(try JSONEncoder().encode([story]), forKey: "savedStories")
        let store = try SavedArticleStore(inMemory: true)
        let state = AppState(defaults: defaults, articleStore: store, syncEnabled: false)

        XCTAssertFalse(state.isICloudSyncEnabled)
        XCTAssertTrue(try store.reconcile([:]).isEmpty)

        state.isICloudSyncEnabled = true
        XCTAssertEqual(try store.reconcile([:])[story.id]?.item, story)

        state.isICloudSyncEnabled = false
        state.toggleSaved(story)
        XCTAssertEqual(try store.reconcile([:])[story.id]?.item, story)

        state.isICloudSyncEnabled = true
        XCTAssertNil(try store.reconcile([:])[story.id]?.item)
        XCTAssertTrue(AppState(defaults: defaults).isICloudSyncEnabled)
    }

    @MainActor
    func testLogicalVersionsWinDespiteClockSkew() throws {
        let story = try decode(#"{"id":1,"type":"story","title":"Restored"}"#)
        let store = try SavedArticleStore(inMemory: true)
        let futureRemoval = ArticleChange(
            id: story.id, item: nil, date: .distantFuture, version: 1,
            revision: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        )
        let laterSave = ArticleChange(
            id: story.id, item: story, date: .distantPast, version: 2,
            revision: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        )

        _ = try store.reconcile([story.id: futureRemoval])
        let result = try store.reconcile([story.id: laterSave])

        XCTAssertEqual(result[story.id]?.item, story)
    }

    @MainActor
    func testMalformedSyncRecordDoesNotBlockValidChanges() throws {
        let story = try decode(#"{"id":1,"type":"story","title":"Valid"}"#)
        let store = try SavedArticleStore(inMemory: true)
        try store.insertRawPayloadForTesting(Data("not json".utf8))
        let change = ArticleChange(
            id: story.id, item: story, date: Date(), version: 1, revision: UUID()
        )

        let result = try store.reconcile([story.id: change])

        XCTAssertEqual(result[story.id]?.item, story)
    }

    @MainActor
    func testCorruptSavedDataDoesNotPreventStartup() throws {
        let suite = "HNReaderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.set(Data("invalid json".utf8), forKey: "savedStories")

        XCTAssertTrue(AppState(defaults: defaults).savedItems.isEmpty)
    }
}
