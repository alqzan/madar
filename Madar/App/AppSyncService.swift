import CloudKit
import CoreData
import Foundation
import MadarData
import MadarSync

private struct UnprovisionedAccountProvider: CloudAccountProviding {
    func account() async throws -> CloudAccount { throw SyncFailure.notProvisioned }
}

@MainActor final class AppSyncService: SyncUIService {
    /// The CloudKit container this signed build is entitled for, from `MadarCloudKitContainer`
    /// (empty in the default build). Read once before the store opens.
    static let provisionedContainer: String? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "MadarCloudKitContainer") as? String,
              value.hasPrefix("iCloud.") else { return nil }
        return value
    }()
    static var isProvisioned: Bool { provisionedContainer != nil }

    private weak var session: AppSession?
    private let store: ManagedDataStore
    let coordinator: SyncCoordinator
    /// The cloud picture at the top of the app reads this.
    let cloud = SyncCloudModel()
    private var cloudObserver: NSObjectProtocol?
    private var accountObserver: NSObjectProtocol?
    private var arrivalObserver: NSObjectProtocol?
    private var arrivalRefresh: Task<Void, Never>?
    private func scheduleArrivalRefresh() {
        arrivalRefresh?.cancel()
        arrivalRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let session = self?.session else { return }
            do { try session.reload(); try session.publishSnapshot() } catch { }
        }
    }
    init(session: AppSession, store: ManagedDataStore, backup: AppBackupService) {
        self.session = session; self.store = store
        let containerID = store.provisionedContainer
        let adapter = ManagedSyncAdapter(manager: store,
            checkpointAndSuspend: { _ in
                guard try backup.coordinator.hasConfiguredKey() else { throw SyncFailure.backupRequired }
                let receipt = try await backup.coordinator.export(kind: .safety)
                return VerifiedSyncCheckpoint(file: receipt.fileURL, sha256: receipt.sha256, counts: receipt.counts, generationID: receipt.generationID)
            },
            activate: { [weak session] request in
                guard let session else { throw SyncFailure.missingContainer }
                // Taking another account's data replaces this device's generation; it waits for a device trial.
                guard request.dataChoice == .keepDevice else { throw SyncFailure.notProvisioned }
                // A store that mirrored under one account never attaches under another: CloudKit mirroring can purge
                // rows it holds for the old account. The data stays on the device and sync stays off until a device
                // trial proves the switch; the person's account choice is kept.
                // The account is remembered per generation even after sync was switched off (a pointer from before this field falls back to the bound account).
                let mirroredAccount = store.mirroredAccountHash ?? (store.mirrorBound ? store.binding.accountHash : nil)
                let switchingAccount = mirroredAccount != nil && request.accountHash != mirroredAccount
                let mirror = request.cloudEnabled && containerID != nil && !switchingAccount
                let preference = request.requestedDevicePreference && !switchingAccount
                if mirror != store.binding.cloudEnabled || request.accountHash != store.binding.accountHash || switchingAccount {
                    // Before the first upload, keep a verified copy of everything on this device. A store that was
                    // already mirroring re-attaches after launch without a new backup.
                    if mirror && !store.binding.cloudEnabled && !store.mirrorBound {
                        guard try backup.coordinator.hasConfiguredKey() else { throw SyncFailure.backupRequired }
                        _ = try await backup.coordinator.export(kind: .safety)
                    }
                    try await session.quiesceWriters()
                    do {
                        let lease = StoreLease(lockURL: store.commandLockURL); try lease.acquire(); defer { lease.release() }
                        try store.bindCloudMirror(enabled: mirror, accountHash: request.accountHash)
                        session.bindContainer(store.container)
                        try session.reload(); try session.publishSnapshot()
                    } catch { session.resumeWriters(); throw error }
                    session.resumeWriters()
                }
                try await session.applySettingsAndWait(["core.iCloudSync": .bool(preference)])
            },
            publishSnapshots: { [weak session] _ in
                guard let session else { throw SyncFailure.missingContainer }
                try session.reload(); try session.publishSnapshot()
            })
        // CKContainer traps for an identifier the build is not entitled to: only a provisioned build asks iCloud.
        let accounts: any CloudAccountProviding = containerID.map { AppleCloudAccountProvider(containerIdentifier: $0) } ?? UnprovisionedAccountProvider()
        coordinator = SyncCoordinator(adapter: adapter, accountProvider: accounts,
            provisioning: SyncProvisioning(appGroupAvailable: true, verifiedEntitlements: containerID != nil, cloudKitContainerIdentifier: containerID),
            onCloudImportSuccess: { [weak session] in
                guard let session else { return }
                do { try session.reload(); try session.publishSnapshot() }
                catch { session.errorMessage = "وصل تحديث iCloud، لكن تعذّر تحديث واجهة مدار. \(madarUserMessage(error))" }
            })
        coordinator.startObserving()
        // A photo or video another device added finished downloading: show it (a short wait gathers a burst of arrivals into one refresh).
        arrivalObserver = NotificationCenter.default.addObserver(forName: MediaFileStore.didReceiveFile, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleArrivalRefresh() }
        }
        if containerID != nil {
            Task { await coordinator.refreshAccount(); await refreshCloudBadge() }
            cloudObserver = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main) { [weak self] note in
                guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event,
                      event.type != .setup else { return }
                let id = event.identifier, finished = event.endDate != nil, succeeded = event.succeeded, date = event.endDate
                let domain = (event.error as NSError?)?.domain ?? "", code = (event.error as NSError?)?.code ?? 0
                MainActor.assumeIsolated { self?.cloud.record(id: id, finished: finished, succeeded: succeeded, date: date, errorDomain: domain, errorCode: code) }
            }
            accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refreshCloudBadge() }
            }
        }
    }
    /// Re-reads whether sync is on and the iCloud account is usable; events keep the rest of the picture current.
    func refreshCloudBadge() async {
        let status = try? await status()
        cloud.update(enabled: store.binding.cloudEnabled, availability: status?.availability, lastSyncedAt: status?.lastSyncedAt)
    }
    func status() async throws -> SyncUIStatus {
        await coordinator.refreshAccount()
        let availability: SyncUIAvailability
        switch (store.provisionedContainer, coordinator.observedAccount) {
        case (nil, _): availability = .localBuild
        case (_, .available?): availability = coordinator.health.message.contains("ممتلئة") ? .quotaFull : .available
        case (_, .signedOut?): availability = .noAccount
        case (_, .restricted?): availability = .restricted
        default: availability = .unavailable
        }
        let change = coordinator.checkpoint.map { saved in
            SyncUIAccountChange(id: saved.generationID,
                safetyBackupAt: (try? saved.file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date())
        }
        return SyncUIStatus(enabled: store.binding.cloudEnabled, availability: availability,
            lastSyncedAt: coordinator.health.lastObservedImportAt ?? coordinator.health.lastObservedExportAt,
            observedMessage: coordinator.health.phase == .failed ? coordinator.health.message : nil,
            accountChange: coordinator.pendingAccountHash == nil ? nil : change)
    }
    func setEnabled(_ enabled: Bool) async throws {
        try await coordinator.setSyncEnabled(enabled)
        if store.binding.cloudEnabled { AppMediaCloud.attach(to: store.mediaFiles) } else { AppMediaCloud.detach(from: store.mediaFiles) }
        await refreshCloudBadge()
    }
    func resolveAccountChange(id: UUID, choice: SyncUIAccountChoice) async throws {
        guard choice == .keepDeviceData else { throw SyncFailure.notProvisioned }
        try await coordinator.resolveAccountChange(.keepDevice)
    }
    func processLocalHistory() throws {
        do { _ = try coordinator.processHistory() }
        // A sync transition (the account check at launch, switching sync on or off) owns the store for a moment. The drain is cursor-based, so the
        // next ordinary call picks the same changes up; showing «لم تكتمل العملية» for it, as build 94 did on the Mac's first launch, helps nobody.
        catch SyncFailure.transitionInProgress {}
    }
}
