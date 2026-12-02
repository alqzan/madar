import Foundation
import MadarCore
import MadarInbox

/// One coordinator per app session. Extensions never link this writable command package.
@MainActor public final class InboxDrainer {
    public private(set) var isDraining = false
    /// A habit delivery or unreadable record reached a terminal state in the most recent drain.
    /// App publishers use this to reconcile snapshot actions after acknowledgement or rejection.
    public private(set) var needsWidgetHabitRefresh = false
    public private(set) var needsReviewRefresh = false
    private let inbox: PendingInbox
    private let bus: CommandBus
    private let generation: @MainActor () throws -> InboxGeneration
    private let hasReceipt: @MainActor (UUID) throws -> Bool
    private let refresh: @MainActor () async throws -> Void
    private let shouldPause: @MainActor () -> Bool
    private let authorization: @MainActor (CommandEnvelope) -> CommandOutcome?
    public init(inbox: PendingInbox, bus: CommandBus, generation: @escaping @MainActor () throws -> InboxGeneration,
                hasReceipt: @escaping @MainActor (UUID) throws -> Bool, refresh: @escaping @MainActor () async throws -> Void,
                shouldPause: @escaping @MainActor () -> Bool = { false },
                authorization: @escaping @MainActor (CommandEnvelope) -> CommandOutcome? = { _ in nil }) {
        self.inbox = inbox; self.bus = bus; self.generation = generation
        self.hasReceipt = hasReceipt; self.refresh = refresh; self.shouldPause = shouldPause; self.authorization = authorization
    }
    @discardableResult
    public func drain(now: Date = Date()) async throws -> Bool {
        guard !isDraining, !shouldPause() else { return false }
        isDraining = true
        needsWidgetHabitRefresh = false
        needsReviewRefresh = false
        defer { isDraining = false }
        try Task.checkCancellation()
        let recovering = Set(try inbox.processingFiles().map(\.path))
        let files = try inbox.claimBatch()
        var records: [(URL, InboxRecord)] = []
        for file in files {
            do { records.append((file, try inbox.read(file))) }
            catch InboxError.malformedRecord { try quarantine(file, reason: "malformedRecord"); needsWidgetHabitRefresh = true }
            catch InboxError.unknownVersion { try quarantine(file, reason: "unknownVersion"); needsWidgetHabitRefresh = true }
        }
        // Preserve processing recovery priority, then deterministic order inside each batch.
        records.sort {
            let leftRecovery = recovering.contains($0.0.path), rightRecovery = recovering.contains($1.0.path)
            if leftRecovery != rightRecovery { return leftRecovery }
            if $0.1.command.issuedAt != $1.1.command.issuedAt { return $0.1.command.issuedAt < $1.1.command.issuedAt }
            if $0.1.command.commandID != $1.1.command.commandID { return $0.1.command.commandID.uuidString < $1.1.command.commandID.uuidString }
            return $0.1.deliveryID.uuidString < $1.1.deliveryID.uuidString
        }
        for (file, record) in records {
            try Task.checkCancellation()
            guard !shouldPause() else { return false }
            let active = try generation()
            guard active.permits(record) else {
                try unresolved(file, record: record, reason: "generationChanged"); continue
            }
            // The embedded source is a value, never proof of a user-authorized app call.
            // Foundation app-only writes use the direct UI bus; transport cannot disable locks.
            guard CommandBus.supportedCommandNames.contains(record.command.name) else {
                try quarantine(file, reason: "invalidCommand")
                if habitID(in: record.command) != nil { needsWidgetHabitRefresh = true }
                continue
            }
            if CommandBus.appOnlyCommandNames.contains(record.command.name) { continue } // needsApp; retain for explicit app resolution
            if let denial = authorization(record.command) {
                if denial.status == .rejected {
                    try quarantine(file, reason: "invalidCommand")
                    if habitID(in: record.command) != nil { needsWidgetHabitRefresh = true }
                }
                continue // needsUnlock/needsApp preserve the accepted delivery
            }
            // A collected receipt can leave completion provenance in any prior generation.
            // Check only when no receipt survives: scoped receipt replay remains authoritative
            // during recovery after save but before the refresh/completion-marker checkpoint.
            if !(try hasReceipt(record.command.commandID)), try inbox.wasCommitted(commandID: record.command.commandID) {
                try unresolved(file, record: record, reason: "legacyIdentityAmbiguous"); continue
            }
            let outcome = try await bus.execute(record.command, now: now, generationID: active.generationID)
            switch outcome.status {
            case .needsApp, .needsUnlock:
                if outcome.reason == "receiptGenerationMismatch" { try unresolved(file, record: record, reason: "generationChanged") }
                else if outcome.reason == "receiptGenerationUnknown" { try unresolved(file, record: record, reason: "legacyIdentityAmbiguous") }
                continue // recoverable; no deletion or false success
            case .rejected:
                try quarantine(file, reason: "invalidCommand")
                if habitID(in: record.command) != nil { needsWidgetHabitRefresh = true }
            case .applied, .duplicate:
                try Task.checkCancellation()
                try await refresh()
                try Task.checkCancellation()
                // Restore cannot run during an app drain, but guard unexpected rebinding too.
                guard try generation().generationID == active.generationID else {
                    try unresolved(file, record: record, reason: "generationChanged"); continue
                }
                try inbox.markCommitted(commandID: record.command.commandID, generationID: active.generationID)
                try inbox.acknowledge(file)
                if habitID(in: record.command) != nil { needsWidgetHabitRefresh = true }
            }
        }
        return true
    }

    private func quarantine(_ file: URL, reason: String) throws {
        try inbox.quarantine(file, reason: reason)
        needsReviewRefresh = true
    }

    private func unresolved(_ file: URL, record: InboxRecord, reason: String) throws {
        try inbox.retainForResolution(file, reason: reason)
        needsReviewRefresh = true
        if habitID(in: record.command) != nil { needsWidgetHabitRefresh = true }
    }

    private func habitID(in command: CommandEnvelope) -> UUID? {
        guard command.name == "habit.complete", case .object(let fields) = command.payload,
              case .string(let rawID)? = fields["id"] else { return nil }
        return UUID(uuidString: rawID)
    }
}
