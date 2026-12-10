import CloudKit
import SQLiteData
import XCTest

@testable import HNReader

@MainActor
final class BookmarkSyncTests: XCTestCase {
    func testStartupFailuresRetryAndRespectServerDelay() async throws {
        let clock = RetryClock()
        defer { clock.advance() }
        let firstRetry = expectation(description: "Network retry scheduled")
        let secondRetry = expectation(description: "Throttled retry scheduled")
        let recovered = expectation(description: "Account lookup recovered")
        clock.onSleep = { clock.delays.count == 1 ? firstRetry.fulfill() : secondRetry.fulfill() }
        var attempts = 0

        try await withSync(fetchAccount: {
            attempts += 1
            switch attempts {
            case 1: throw CKError(.networkUnavailable)
            case 2: throw CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: 12.0])
            default:
                recovered.fulfill()
                return .available("owner")
            }
        }, initiallyEnabled: true, clock: clock) { sync, _ in
            sync.setApplicationActive(true)
            await fulfillment(of: [firstRetry], timeout: 2)
            XCTAssertNotNil(sync.message)
            // Foreground/settings events must not bypass the scheduled delay.
            await sync.ensureStarted()
            XCTAssertEqual(attempts, 1)
            clock.advance()
            await fulfillment(of: [secondRetry], timeout: 2)
            XCTAssertEqual(clock.delays, [.seconds(2), .seconds(12)])
            clock.advance()
            await fulfillment(of: [recovered], timeout: 2)
            await sync.ensureStarted()
            XCTAssertNil(sync.message)
            await sync.ensureStarted()
            XCTAssertEqual(attempts, 3)
        }
    }

    func testConcurrentTriggersShareOneStartupAttempt() async throws {
        let requested = expectation(description: "Account requested")
        var complete: CheckedContinuation<BookmarkSync.Account, Never>?
        var attempts = 0
        try await withSync(fetchAccount: {
            attempts += 1
            return await withCheckedContinuation {
                complete = $0
                requested.fulfill()
            }
        }) { sync, _ in
            sync.enabled = true
            await fulfillment(of: [requested], timeout: 2)
            let first = Task { await sync.ensureStarted() }
            let second = Task { await sync.ensureStarted() }
            sync.setApplicationActive(true)
            complete?.resume(returning: .available("owner"))
            await first.value
            await second.value
            await sync.ensureStarted()
            XCTAssertEqual(attempts, 1)
            XCTAssertNil(sync.message)
        }
    }

    func testDisableCancelsPendingRetry() async throws {
        let clock = RetryClock()
        defer { clock.advance() }
        let scheduled = expectation(description: "Retry scheduled")
        let released = expectation(description: "Cancelled sleep released")
        clock.onSleep = { scheduled.fulfill() }
        clock.onWake = { released.fulfill() }
        var attempts = 0
        try await withSync(fetchAccount: {
            attempts += 1
            throw CKError(.networkFailure)
        }, clock: clock) { sync, _ in
            sync.setApplicationActive(true)
            sync.enabled = true
            await fulfillment(of: [scheduled], timeout: 2)
            sync.enabled = false
            clock.advance()
            await fulfillment(of: [released], timeout: 2)
            await sync.ensureStarted()
            XCTAssertEqual(attempts, 1)
            XCTAssertNil(sync.message)
        }
    }

    func testRapidOffOnDiscardsTheCancelledAccountLookup() async throws {
        let requested = expectation(description: "First account lookup started")
        var complete: CheckedContinuation<BookmarkSync.Account, Never>?
        var attempts = 0
        try await withSync(fetchAccount: {
            attempts += 1
            if attempts > 1 { return .available("current-owner") }
            return await withCheckedContinuation {
                complete = $0
                requested.fulfill()
            }
        }) { sync, store in
            sync.enabled = true
            await fulfillment(of: [requested], timeout: 2)
            sync.enabled = false
            sync.enabled = true
            complete?.resume(returning: .available("stale-owner"))
            await sync.ensureStarted()
            XCTAssertEqual(attempts, 2)
            XCTAssertNil(sync.message)
            XCTAssertEqual(try store.authorizeSync(account: "current-owner"), .authorized)
        }
    }

    func testAccountNotificationRecoversBeforeEngineHasStarted() async throws {
        let notifications = NotificationCenter()
        let signedIn = expectation(description: "Account change rechecked")
        var account = BookmarkSync.Account.unavailable(.noAccount)
        var attempts = 0
        try await withSync(fetchAccount: {
            attempts += 1
            if attempts == 2 { signedIn.fulfill() }
            return account
        }, notifications: notifications) { sync, _ in
            sync.enabled = true
            await sync.ensureStarted()
            XCTAssertNotNil(sync.message)
            account = .available("owner")
            notifications.post(name: .CKAccountChanged, object: nil)
            await fulfillment(of: [signedIn], timeout: 2)
            await sync.ensureStarted()
            XCTAssertNil(sync.message)
            XCTAssertEqual(attempts, 2)
        }
    }

    func testInactiveAppWaitsForForegroundBeforeRetrying() async throws {
        let clock = RetryClock()
        defer { clock.advance() }
        let scheduled = expectation(description: "Retry scheduled")
        let released = expectation(description: "Retry delay elapsed")
        let backgroundRequest = expectation(description: "No request while inactive")
        backgroundRequest.isInverted = true
        let foregroundRequest = expectation(description: "Foreground retries startup")
        clock.onSleep = { scheduled.fulfill() }
        clock.onWake = { released.fulfill() }
        var active = true
        var attempts = 0
        try await withSync(fetchAccount: {
            attempts += 1
            if attempts == 1 { throw CKError(.networkUnavailable) }
            if active { foregroundRequest.fulfill() } else { backgroundRequest.fulfill() }
            return .available("owner")
        }, clock: clock) { sync, _ in
            sync.setApplicationActive(true)
            sync.enabled = true
            await fulfillment(of: [scheduled], timeout: 2)
            active = false
            sync.setApplicationActive(false)
            clock.advance()
            await fulfillment(of: [released], timeout: 2)
            await fulfillment(of: [backgroundRequest], timeout: 0.05)
            XCTAssertEqual(attempts, 1)
            active = true
            sync.setApplicationActive(true)
            await fulfillment(of: [foregroundRequest], timeout: 2)
            await sync.ensureStarted()
            XCTAssertNil(sync.message)
        }
    }

    func testDifferentAccountRemainsBlockedWithoutTimedRetries() async throws {
        let clock = RetryClock()
        defer { clock.advance() }
        var attempts = 0
        try await withSync(fetchAccount: {
            attempts += 1
            return .available("other-owner")
        }, clock: clock) { sync, store in
            XCTAssertEqual(try store.authorizeSync(account: "original-owner"), .authorized)
            sync.enabled = true
            await sync.ensureStarted()
            XCTAssertNotNil(sync.message)
            XCTAssertTrue(clock.delays.isEmpty)
            // Another startup trigger still has to pass the ownership check.
            await sync.ensureStarted()
            XCTAssertEqual(attempts, 2)
            XCTAssertEqual(try store.authorizeSync(account: "other-owner"), .differentAccount)
        }
    }

    private func withSync(
        fetchAccount: @escaping () async throws -> BookmarkSync.Account,
        initiallyEnabled: Bool = false,
        clock: RetryClock? = nil,
        notifications: NotificationCenter = NotificationCenter(),
        operation: (BookmarkSync, BookmarkStore) async throws -> Void
    ) async throws {
        try await withDependencies {
            $0.context = .preview
        } operation: {
            let suite = "HNReaderTests.Startup.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(initiallyEnabled, forKey: "iCloudSavedArticlesEnabled")
            let store = try BookmarkStore(path: nil, defaults: defaults)
            let sync = BookmarkSync(
                store: store, defaults: defaults, fetchAccount: fetchAccount,
                sleep: { delay in
                    if let clock { try await clock.sleep(for: delay) }
                    else { try await Task.sleep(for: delay) }
                },
                notifications: notifications
            )
            defer { sync.enabled = false }
            try await operation(sync, store)
        }
    }
}

@MainActor
private final class RetryClock {
    var delays: [Duration] = []
    var onSleep: (() -> Void)?
    var onWake: (() -> Void)?
    private var continuation: CheckedContinuation<Void, Never>?

    func sleep(for delay: Duration) async throws {
        delays.append(delay)
        await withCheckedContinuation {
            continuation = $0
            onSleep?()
        }
        onWake?()
        try Task.checkCancellation()
    }

    func advance() {
        let pending = continuation
        continuation = nil
        pending?.resume()
    }
}
