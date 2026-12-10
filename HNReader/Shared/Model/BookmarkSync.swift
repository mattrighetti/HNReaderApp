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
    private var engine: SyncEngine?
    @ObservationIgnored private var transition: Task<Void, Never>?
    private(set) var message: String?
    var enabled: Bool {
        didSet {
            guard oldValue != enabled else { return }
            defaults.set(enabled, forKey: Self.preference)
            configure()
        }
    }

    init(store: BookmarkStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.preference)
        // Install SQLiteData's local change tracking before bookmarks can be edited.
        if defaults.object(forKey: Self.preference) != nil { configure() }
    }

    static func makeEngine(for store: BookmarkStore, delegate: (any SyncEngineDelegate)? = nil) throws -> SyncEngine {
        try SyncEngine(for: store.database,
                       privateTables: StoryBookmarkEdit.self, ImportedStoryBookmark.self,
                       containerIdentifier: containerID, startImmediately: false, delegate: delegate)
    }

    private func configure() {
        message = nil
        let previous = transition
        previous?.cancel()
        do {
            if engine == nil {
                engine = try Self.makeEngine(for: store, delegate: AccountEvents(sync: self))
            }
        } catch {
            message = error.localizedDescription
            return
        }
        guard enabled else {
            engine?.stop()
            return
        }

        transition = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, enabled else { return }
            await startForCurrentAccount()
        }
    }

    private func startForCurrentAccount() async {
        do {
            let container = CKContainer(identifier: Self.containerID)
            let status = try await container.accountStatus()
            try Task.checkCancellation()
            guard status == .available else {
                message = status == .noAccount
                    ? "Sign in to iCloud to sync your saved stories."
                    : "iCloud is unavailable. Your bookmarks are saved on this device."
                return
            }
            let account = try await container.userRecordID()
            try Task.checkCancellation()
            guard enabled else { return }
            switch try store.authorizeSync(account: account.recordName) {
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
            if Task.isCancelled || !enabled { engine?.stop() }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            engine?.stop()
            message = error.localizedDescription
        }
    }

    func checkAvailability() async {
        guard enabled, engine?.isRunning != true else { return }
        configure()
        await transition?.value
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
