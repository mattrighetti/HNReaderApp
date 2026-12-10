import CloudKit
import Foundation
import Observation
import SQLiteData

/// Owns the CloudKit transport. Bookmark actions only write to the local database.
@MainActor
@Observable
final class BookmarkSync {
    nonisolated static let containerID = "iCloud.com.mattrighetti.HNReader"
    private static let preference = "iCloudSavedArticlesEnabled"
    private let defaults: UserDefaults
    private let store: BookmarkStore
    private let fetchAccount: () async throws -> Account
    private let sleep: (Duration) async throws -> Void
    private var engine: SyncEngine?
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var accountChanges: Task<Void, Never>?
    private var applicationIsActive = false
    private var nextRetryDelay: Double = 2
    private(set) var message: String?
    var enabled: Bool {
        didSet {
            guard oldValue != enabled else { return }
            defaults.set(enabled, forKey: Self.preference)
            message = nil
            if enabled {
                prepareEngine()
                Task { await ensureStarted() }
            } else {
                transition?.cancel()
                retry?.cancel()
                retry = nil
                nextRetryDelay = 2
                engine?.stop()
            }
        }
    }

    enum Account {
        case available(String)
        case unavailable(CKAccountStatus)
    }

    init(
        store: BookmarkStore,
        defaults: UserDefaults,
        fetchAccount: @escaping () async throws -> Account = { try await currentAccount() },
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        notifications: NotificationCenter = .default
    ) {
        self.store = store
        self.defaults = defaults
        self.fetchAccount = fetchAccount
        self.sleep = sleep
        enabled = defaults.bool(forKey: Self.preference)
        // Install SQLiteData's local change tracking before bookmarks can be edited.
        if defaults.object(forKey: Self.preference) != nil { prepareEngine() }
        // Observe the container even while the transport has not started yet.
        let changes = notifications.notifications(named: .CKAccountChanged)
        accountChanges = Task { [weak self] in
            for await _ in changes {
                guard !Task.isCancelled else { return }
                await self?.ensureStarted()
            }
        }
        if enabled { Task { await ensureStarted() } }
    }

    deinit {
        transition?.cancel()
        retry?.cancel()
        accountChanges?.cancel()
    }

    static func makeEngine(for store: BookmarkStore, delegate: (any SyncEngineDelegate)? = nil) throws -> SyncEngine {
        try SyncEngine(for: store.database,
                       privateTables: StoryBookmarkEdit.self, ImportedStoryBookmark.self,
                       containerIdentifier: containerID, startImmediately: false, delegate: delegate)
    }

    private func prepareEngine() {
        do {
            if engine == nil {
                engine = try Self.makeEngine(for: store, delegate: AccountEvents(sync: self))
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func setApplicationActive(_ active: Bool) {
        applicationIsActive = active
        if active { Task { await ensureStarted() } }
    }

    func ensureStarted() async {
        guard enabled else { return }
        if let transition {
            await transition.value
            // A rapid off/on must wait for the cancelled start to finish stopping its engine.
            if transition.isCancelled { await ensureStarted() }
            return
        }
        guard engine?.isRunning != true, retry == nil else { return }
        prepareEngine()
        guard engine != nil else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            defer { transition = nil }
            await startForCurrentAccount()
        }
        transition = task
        await task.value
    }

    private static func currentAccount() async throws -> Account {
        let container = CKContainer(identifier: containerID)
        let status = try await container.accountStatus()
        try Task.checkCancellation()
        guard status == .available else { return .unavailable(status) }
        return .available(try await container.userRecordID().recordName)
    }

    private func startForCurrentAccount() async {
        do {
            let account = try await fetchAccount()
            try Task.checkCancellation()
            let accountID: String
            switch account {
            case .available(let id):
                accountID = id
            case .unavailable(let status):
                message = status == .noAccount
                    ? "Sign in to iCloud to sync your saved stories."
                    : "iCloud is unavailable. Your bookmarks are saved on this device."
                if status == .couldNotDetermine { scheduleRetry() }
                return
            }
            guard enabled else { return }
            switch try store.authorizeSync(account: accountID) {
            case .authorized:
                break
            case .differentAccount:
                engine?.stop()
                message = "Sign in to the original iCloud account to resume bookmark sync."
                return
            case .unknownAccount:
                engine?.stop()
                message = "This library has earlier sync data whose iCloud account could not be verified."
                return
            }
            try await engine?.start()
            if Task.isCancelled || !enabled {
                engine?.stop()
            } else {
                message = nil
                nextRetryDelay = 2
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            engine?.stop()
            message = error.localizedDescription
            if let error = error as? CKError {
                switch error.code {
                case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                    scheduleRetry(after: error.retryAfterSeconds)
                default:
                    break
                }
            }
        }
    }

    private func scheduleRetry(after serverDelay: Double? = nil) {
        let delay = max(nextRetryDelay, serverDelay ?? 0)
        nextRetryDelay = min(nextRetryDelay * 2, 60)
        retry = Task { [weak self, sleep] in
            do {
                try await sleep(.seconds(delay))
                try Task.checkCancellation()
            } catch {
                return
            }
            guard let self else { return }
            retry = nil
            // Keep the delay across inactivity, but make no new requests until active again.
            if applicationIsActive { await ensureStarted() }
        }
    }

    // SQLiteData's default account handler deletes synced rows at sign-out.
    // Our local library also contains bookmarks made before the first opt-in.
    @MainActor
    private final class AccountEvents: SyncEngineDelegate {
        weak var sync: BookmarkSync?

        init(sync: BookmarkSync) {
            self.sync = sync
        }

        func syncEngine(
            _ syncEngine: SyncEngine,
            accountChanged change: CKSyncEngine.Event.AccountChange.ChangeType
        ) async {
            switch change {
            case .signOut, .switchAccounts:
                await MainActor.run {
                    guard let sync, sync.enabled else { return }
                    sync.enabled = false
                    sync.message = "Sync paused after your iCloud account changed."
                }
            case .signIn:
                break
            @unknown default:
                break
            }
        }
    }
}
