import AppIntents
import Foundation
import WidgetKit
import MadarCore
import MadarInbox
import MadarSnapshots

/// A widget may queue the existing blind-write habit command only while its period is current.
struct WidgetCompleteHabitIntent: AppIntent {
    static let title: LocalizedStringResource = "سجّل خطوة من العادة"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background
    static var allowedExecutionTargets: ExecutionTargets { .main }
    @Parameter(title: "العادة") var habitID: String
    @Parameter(title: "المقدار") var step: Int
    init() {}
    init(habitID: UUID, step: Int = 0) { self.habitID = habitID.uuidString; self.step = step }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.alqzan.madar2"), let id = UUID(uuidString: habitID) else { throw WidgetHabitError.openApp }
        try Self.enqueue(habitID: id, root: root, now: Date(), step: step > 0 ? step : nil)
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "أُضيفت الخطوة لقائمة مدار؛ افتحه لإتمام التسجيل.")
    }

    static func enqueue(habitID id: UUID, root: URL, now: Date, step requestedStep: Int? = nil) throws {
        let store = SnapshotStore(directory: root.appending(path: "Snapshots", directoryHint: .isDirectory))
        let inbox = PendingInbox(directory: root.appending(path: "PendingInbox", directoryHint: .isDirectory))
        try store.withExclusiveAccess(for: WidgetCatalogSnapshot.valuesName) {
            let values = store.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: now)
            let actionRows = values?.payload.configs.flatMap(\.rows).filter { $0.habitID == id } ?? []
            guard let values,
                  !values.payload.locked,
                  let day = try? GregorianDay(values.dayKey),
                  let shortcut = store.read(HabitShortcutSnapshot.name, as: HabitShortcutSnapshot.self, now: now),
                  shortcut.dayKey == values.dayKey,
                  shortcut.payload.periodsValidUntil > now,
                  let item = shortcut.payload.items.first(where: { $0.id == id }), !item.done,
                  !actionRows.isEmpty else {
                throw WidgetHabitError.openApp
            }

            let amount = requestedStep ?? actionRows.first?.habitStep ?? item.step
            guard (1...100_000).contains(amount), actionRows.contains(where: { ($0.habitStep ?? item.step) == amount }) else {
                throw WidgetHabitError.openApp
            }

            var claimed = values
            claimed.payload.hideHabitActions(for: [id])
            do { try store.write(claimed) }
            catch { try? store.write(values); throw error }
            do {
                try HabitInboxCommandWriter.complete(inbox: inbox, habitID: id, delta: amount,
                                                     periodKey: item.periodKey, source: .widget,
                                                     issuedAt: now, day: day)
            } catch {
                // enqueue can fail after atomic publication (for example, a directory fsync
                // failure). Keep the action claimed whenever its command is visible in the inbox.
                do {
                    let pendingIDs = try inbox.unacknowledgedHabitIDs()
                    if !pendingIDs.contains(id) { try store.write(values) }
                }
                catch { /* An unreadable inbox is uncertain; keep the action claimed. */ }
                throw error
            }
        }
    }
}
private enum WidgetHabitError: LocalizedError {
    case openApp
    var errorDescription: String? { "افتح مدار لتحديث يوم العادة ثم أعد المحاولة." }
}
