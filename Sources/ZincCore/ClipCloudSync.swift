import CloudKit
import Foundation
#if os(macOS)
    import Security
#endif

@available(macOS 14.0, iOS 17.0, *)
@MainActor
public final class ClipCloudSync: NSObject, ObservableObject {
    public enum Status: Equatable {
        case disabled
        case unavailable(String)
        case idle
        case syncing
        case error(String)

        public var label: String {
            switch self {
            case .disabled:
                "Off"
            case let .unavailable(message):
                message
            case .idle:
                "Up to date"
            case .syncing:
                "Syncing…"
            case let .error(message):
                message
            }
        }
    }

    public static let shared = ClipCloudSync()

    @Published public private(set) var status: Status = .disabled
    @Published public private(set) var lastSyncedAt: Date?

    public var onRemoteUpserts: (([Clip]) -> Void)?
    public var onRemoteDeletes: ((Set<UUID>) -> Void)?

    private var container: CKContainer?
    private var syncEngine: CKSyncEngine?
    private var pendingSaves: [UUID: Clip] = [:]
    private var pendingDeletes: Set<UUID> = []
    private var isRunning = false
    private let stateDefaultsKey = "zinc.cloudKitSyncEngineState"
    private var sendBackoffUntil: Date?
    private var sendBackoffSeconds: TimeInterval = 5
    private var sendTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?

    override private init() {
        // Do not create CKContainer here — missing iCloud entitlements traps (SIGTRAP)
        // and kills launch on local builds signed without a provisioning profile.
        super.init()
    }

    public func setEnabled(_ enabled: Bool) async {
        if enabled {
            await start()
        } else {
            stop()
        }
    }

    public func start() async {
        guard !isRunning else { return }

        guard Self.hasCloudKitEntitlement else {
            status = .unavailable("iCloud entitlements unavailable (rebuild with a provisioning profile)")
            return
        }

        let container = CKContainer(identifier: ClipRecord.containerIdentifier)
        self.container = container

        do {
            let accountStatus = try await container.accountStatus()
            guard accountStatus == .available else {
                status = .unavailable(accountStatusMessage(accountStatus))
                return
            }

            try await ensureZoneExists()
            let configuration = CKSyncEngine.Configuration(
                database: container.privateCloudDatabase,
                stateSerialization: loadStateSerialization(),
                delegate: self
            )
            syncEngine = CKSyncEngine(configuration)
            isRunning = true
            status = .syncing
            try await syncEngine?.fetchChanges()
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    public func stop() {
        sendTask?.cancel()
        sendTask = nil
        retryTask?.cancel()
        retryTask = nil
        sendBackoffUntil = nil
        sendBackoffSeconds = 5
        syncEngine = nil
        container = nil
        isRunning = false
        pendingSaves.removeAll()
        pendingDeletes.removeAll()
        status = .disabled
    }

    public func enqueueSave(_ clip: Clip) {
        guard isRunning else { return }
        pendingDeletes.remove(clip.id)
        pendingSaves[clip.id] = clip
        requestSend()
    }

    public func enqueueDelete(ids: Set<UUID>) {
        guard isRunning, !ids.isEmpty else { return }
        for id in ids {
            pendingSaves.removeValue(forKey: id)
            pendingDeletes.insert(id)
        }
        requestSend()
    }

    public func uploadAll(_ clips: [Clip]) {
        guard isRunning else { return }
        for clip in clips {
            pendingSaves[clip.id] = clip
        }
        requestSend()
    }

    public func fetchChanges() {
        guard isRunning, let syncEngine else { return }
        status = .syncing
        Task {
            do {
                try await syncEngine.fetchChanges()
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }

    private func requestSend() {
        guard isRunning, let syncEngine else { return }
        guard !pendingSaves.isEmpty || !pendingDeletes.isEmpty else { return }

        if let backoff = sendBackoffUntil, Date() < backoff {
            scheduleRetryAfterBackoff()
            return
        }

        guard sendTask == nil else { return }

        syncEngine.state.hasPendingUntrackedChanges = true
        status = .syncing

        sendTask = Task { @MainActor in
            defer { self.sendTask = nil }
            do {
                try await syncEngine.sendChanges()
                self.sendBackoffUntil = nil
                self.sendBackoffSeconds = 5
            } catch {
                self.status = .error(error.localizedDescription)
                let delay = self.sendBackoffSeconds
                self.sendBackoffSeconds = min(self.sendBackoffSeconds * 2, 300)
                self.sendBackoffUntil = Date().addingTimeInterval(delay)
                self.scheduleRetryAfterBackoff()
            }
        }
    }

    private func scheduleRetryAfterBackoff() {
        guard retryTask == nil else { return }
        guard let backoff = sendBackoffUntil else { return }
        let delay = max(0, backoff.timeIntervalSinceNow)

        retryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            self.retryTask = nil
            if !self.pendingSaves.isEmpty || !self.pendingDeletes.isEmpty {
                self.requestSend()
            }
        }
    }

    private func ensureZoneExists() async throws {
        guard let container else { return }
        let zone = CKRecordZone(zoneID: ClipRecord.zoneID)
        _ = try await container.privateCloudDatabase.modifyRecordZones(saving: [zone], deleting: [])
    }

    /// True when the running binary was signed with CloudKit iCloud entitlements.
    /// Creating `CKContainer` without them traps the process (SIGTRAP) on macOS.
    private static var hasCloudKitEntitlement: Bool {
        #if os(macOS)
            var code: SecCode?
            guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }

            var staticCode: SecStaticCode?
            guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
                return false
            }

            var info: CFDictionary?
            let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
            guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
                  let info = info as NSDictionary?,
                  let entitlements = info[kSecCodeInfoEntitlementsDict] as? [String: Any]
            else {
                return false
            }

            return entitlements["com.apple.developer.icloud-services"] != nil
        #else
            return true
        #endif
    }

    private func accountStatusMessage(_ status: CKAccountStatus) -> String {
        switch status {
        case .noAccount:
            return "Sign in to iCloud"
        case .restricted:
            return "iCloud restricted"
        case .couldNotDetermine:
            return "iCloud unavailable"
        case .temporarilyUnavailable:
            return "iCloud temporarily unavailable"
        case .available:
            return "Available"
        @unknown default:
            return "iCloud unavailable"
        }
    }

    private func loadStateSerialization() -> CKSyncEngine.State.Serialization? {
        guard let data = UserDefaults.standard.data(forKey: stateDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func persistStateSerialization(_ state: CKSyncEngine.State.Serialization) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: stateDefaultsKey)
    }

    private func handleFetchedRecords(_ records: [CKRecord], deletedIDs: [CKRecord.ID]) {
        let upserts = records.compactMap(ClipRecord.clip(from:))
        let deletedClipIDs = Set(
            deletedIDs.compactMap { UUID(uuidString: $0.recordName) }
        )

        if !upserts.isEmpty {
            onRemoteUpserts?(upserts)
        }
        if !deletedClipIDs.isEmpty {
            onRemoteDeletes?(deletedClipIDs)
        }

        if !upserts.isEmpty || !deletedClipIDs.isEmpty {
            lastSyncedAt = Date()
            status = .idle
        }
    }

    private func clearSentChanges(savedRecords: [CKRecord], deletedRecordIDs: [CKRecord.ID]) {
        for record in savedRecords {
            if let id = UUID(uuidString: record.recordID.recordName) {
                pendingSaves.removeValue(forKey: id)
            }
        }
        for recordID in deletedRecordIDs {
            if let id = UUID(uuidString: recordID.recordName) {
                pendingDeletes.remove(id)
            }
        }

        if pendingSaves.isEmpty, pendingDeletes.isEmpty {
            syncEngine?.state.hasPendingUntrackedChanges = false
            lastSyncedAt = Date()
            status = .idle
        }
    }
}

@available(macOS 14.0, iOS 17.0, *)
extension ClipCloudSync: CKSyncEngineDelegate {
    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case let .stateUpdate(stateUpdate):
            persistStateSerialization(stateUpdate.stateSerialization)

        case let .fetchedRecordZoneChanges(changes):
            handleFetchedRecords(
                changes.modifications.map(\.record),
                deletedIDs: changes.deletions.map(\.recordID)
            )

        case let .sentRecordZoneChanges(changes):
            clearSentChanges(
                savedRecords: changes.savedRecords,
                deletedRecordIDs: changes.deletedRecordIDs
            )

        case .didFetchChanges, .didSendChanges:
            if pendingSaves.isEmpty, pendingDeletes.isEmpty {
                lastSyncedAt = Date()
                status = .idle
            }

        case .willFetchChanges, .willSendChanges, .fetchedDatabaseChanges, .sentDatabaseChanges,
             .willFetchRecordZoneChanges, .didFetchRecordZoneChanges, .accountChange:
            break

        @unknown default:
            break
        }
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard !pendingSaves.isEmpty || !pendingDeletes.isEmpty else {
            syncEngine.state.hasPendingUntrackedChanges = false
            return nil
        }

        let records = pendingSaves.values.map { ClipRecord.makeRecord(from: $0) }
        let deleteIDs = pendingDeletes.map { ClipRecord.recordID(for: $0) }

        return CKSyncEngine.RecordZoneChangeBatch(
            recordsToSave: records,
            recordIDsToDelete: deleteIDs,
            atomicByZone: true
        )
    }
}
