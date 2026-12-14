import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import MadarSnapshots
import MadarInbox
@testable import Madar

@MainActor final class WidgetMakerSnapshotTests: XCTestCase {
    func testSnapshotPublicationSharesHabitReadAndPreservesFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SharedWidgetHabits-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppSession(container: MadarContainerFactory.makeLocal(at: root), groupDirectory: root)
        var first = WidgetMakerDraft(); first.name = "أولى"; first.items = ["habitsToday"]
        var second = WidgetMakerDraft(); second.name = "ثانية"; second.items = ["habitsToday"]
        try await app.saveWidget(first); try await app.saveWidget(second)
        var calls = 0
        try app.publishSnapshotNow(readHabitReadings: { calls += 1; return [] })
        XCTAssertEqual(calls, 1, "A publication with multiple widgets must read habits only once")
        let at = app.prayerNow()
        let catalog = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: at))
        XCTAssertEqual(catalog.payload.configs.count, 2)
        calls = 0
        try app.publishSnapshotNow(readHabitReadings: { calls += 1; throw CocoaError(.fileReadUnknown) })
        XCTAssertEqual(calls, 1, "A failed read is shared only for the current publication")
        let habits = try XCTUnwrap(app.snapshotStore.read("habits", as: RoomWidgetSnapshot.self, now: app.prayerNow()))
        XCTAssertEqual(habits.payload.heading, "تعذّر تحديث العادات")
        XCTAssertTrue(habits.payload.rows.isEmpty)
    }
    func testMoneyWidgetBytesMatchTheImmediateAndBackgroundRead() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyWidgetBytes-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData() // the app opens the store at launch; a bare session reads nothing
        let context = ModelContext(container), now = app.prayerNow()
        let account = Account()
        account.balanceMinor = 500037
        account.balanceAt = now.addingTimeInterval(-86400)
        context.insert(account)
        try context.save()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for hidden in [true, false] {
            try await app.applySettingsAndWait(["core.hideMoneyOutside": .bool(hidden)])
            let immediate = try XCTUnwrap(app.roomWidgetPayloads(locked: false, at: now)[.money])
            let background = await app.moneyWidgetPayloadOffMain(hidden: hidden, at: now)
            XCTAssertEqual(try encoder.encode(background), try encoder.encode(immediate))
            XCTAssertFalse(background.rows.isEmpty)
            XCTAssertEqual(background.rows.allSatisfy { $0.value == "•••" }, hidden)
        }
    }

    func testIndividualHabitIdentitySurvivesTheWidgetJSON() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "WidgetHabitIdentity-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        let context = ModelContext(container), today = AppBahwService(session: app).today
        let habit = Habit(); habit.name = "الماء"; habit.startDate = today.date(in: app.activePlace.timeZone); context.insert(habit)
        let policy = HabitPolicy(); policy.habitID = habit.id; policy.effectiveFrom = today.description; policy.measure = "count"; policy.target = 8; policy.unit = "كوب"; context.insert(policy)
        try context.save()
        var draft = WidgetMakerDraft(); draft.name = "مائي"; draft.items = ["habit:" + habit.id.uuidString]
        try await app.saveWidget(draft)
        let value = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: app.prayerNow()))
        let row = try XCTUnwrap(value.payload.configs.first?.rows.first)
        XCTAssertEqual(row.title, "الماء"); XCTAssertEqual(row.glyph, "drop")
        XCTAssertEqual(row.habitID, habit.id)
    }
    func testQuitHabitNeverExposesAWidgetQuickLogActionAfterASlip() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "WidgetQuitHabit-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        let now = app.prayerNow(), today = AppBahwService(session: app).today, context = ModelContext(container)
        let habit = Habit(); habit.name = "عادة تركتها"; habit.startDate = today.adding(days: -1).date(in: app.activePlace.timeZone); context.insert(habit)
        let policy = HabitPolicy(); policy.habitID = habit.id; policy.effectiveFrom = today.adding(days: -1).description
        policy.frequency = "daily"; policy.measure = "abstain"; policy.target = 1; context.insert(policy)
        let slip = HabitEvent(); slip.habitID = habit.id; slip.dayKey = today.description; slip.periodKey = today.description; slip.delta = 1
        slip.eventAt = now; slip.tzID = app.activePlace.timeZoneID; slip.dayPolicy = "midnight@1"; context.insert(slip)
        try context.save()

        var draft = WidgetMakerDraft(); draft.name = "عادة"; draft.items = ["habit:" + habit.id.uuidString]
        let defaultRows = app.widgetMakerRows(draft, at: now, readHabitReadings: {
            try HabitRepository(context: ModelContext(container)).readings(at: now)
        })
        XCTAssertTrue(defaultRows.isEmpty, "The regular widget read excludes abstinence habits.")

        let quittingReadings = try HabitRepository(context: ModelContext(container)).readings(at: now, includeQuitting: true)
        XCTAssertEqual(quittingReadings.first?.summary.current?.met, false, "The fixture must represent an active, slipped habit.")
        let rowsIncludingQuitHabits = app.widgetMakerRows(draft, at: now, readHabitReadings: { quittingReadings })
        let row = try XCTUnwrap(rowsIncludingQuitHabits.first)
        XCTAssertEqual(row.title, "عادة تركتها", "The status remains available in the widget.")
        XCTAssertNil(row.habitID, "A quit habit requires its explicit slip action in the app, never a blind widget completion.")
        let shortcuts = app.habitShortcutPayload(locked: false, at: now, periodsValidUntil: now.addingTimeInterval(900), readHabitReadings: { quittingReadings })
        XCTAssertFalse(shortcuts.items.contains { $0.id == habit.id }, "Siri and widget shortcuts must not offer a generic completion for abstinence.")
    }
    func testCatalogHasMetadataOnlyAndValuesRespectPrivacyAndExpiry() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "WidgetMakerSnapshot-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        let now = app.prayerNow(), today = AppBahwService(session: app).today, context = ModelContext(container)
        let entry = Entry(); entry.dayKey = today.description; entry.text = "VISIBLE-ONLY-WITH-OPT-IN"; entry.eventAt = now; context.insert(entry)
        let letter = Letter(); letter.text = "SECRET-SEALED-LETTER"; context.insert(letter)
        let account = Account(); account.balanceMinor = 500037; account.balanceAt = now.addingTimeInterval(-86400); context.insert(account)
        try context.save()
        var draft = WidgetMakerDraft(); draft.name = "ودجة تجريبية"; draft.items = ["moneyNow", "diaryLine", "hijriClock"]
        try await app.saveWidget(draft)
        let metadata = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.name, as: WidgetCatalogSnapshot.self, now: app.prayerNow()))
        XCTAssertEqual(metadata.payload.configs.count, 1); XCTAssertTrue(metadata.payload.configs.allSatisfy { $0.rows.isEmpty })
        let hidden = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: app.prayerNow()))
        let rows = try XCTUnwrap(hidden.payload.configs.first?.rows)
        XCTAssertEqual(rows.first { $0.id == "moneyNow" }?.value, "•••")
        XCTAssertEqual(rows.first { $0.id == "diaryLine" }?.value, "اكتب", "Without the diary opt-in, the widget stays a writing shortcut.")
        let json = String(decoding: try JSONEncoder().encode(hidden), as: UTF8.self)
        XCTAssertFalse(json.contains("VISIBLE-ONLY")); XCTAssertFalse(json.contains("SECRET-SEALED"))
        // T14 item 17: the seeded balance (500037 minor units = 5000.37) appears nowhere in the hidden snapshot, in any digit form.
        for needle in ["500037", "5000", "٥٠٠٠", "5,000", "٥٬٠٠٠", "5000.37", "٥٠٠٠٫٣٧"] { XCTAssertFalse(json.contains(needle), "hidden snapshot leaks the balance as \(needle)") }
        XCTAssertNil(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: app.prayerNow().addingTimeInterval(4000)))
        XCTAssertNotNil(app.snapshotStore.read(WidgetCatalogSnapshot.name, as: WidgetCatalogSnapshot.self, now: app.prayerNow().addingTimeInterval(4000)), "The system picker may still name a saved preset after its facts expire.")
        try await app.applySettingsAndWait(["notes.widgetContent": .bool(true)])
        let optedIn = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: app.prayerNow()))
        XCTAssertEqual(optedIn.payload.configs.first?.rows.first { $0.id == "diaryLine" }?.value, "VISIBLE-ONLY-WITH-OPT-IN")
    }
    func testFamilyCapacitiesComeFromTheOutsideSurfacesTable() {
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "small"), 2)
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "medium"), 3)
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "large"), 5)
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "extraLargePortrait"), 7)
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "accessoryCircular"), 1)
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "accessoryRectangular"), 2)
        XCTAssertEqual(WidgetMakerStyle.capacity(for: "accessoryInline"), 1)
    }
    func testOlderCatalogRowWithoutActionIdentityDecodesAsReadOnly() throws {
        let old = ["id": "habit-row", "title": "الماء", "value": "١ من كوبين", "detail": "", "secondDate": "",
                   "glyph": "drop", "route": "madar://bahw/habits", "share": 0.5, "money": false] as [String: Any]
        let row = try JSONDecoder().decode(WidgetCatalogSnapshot.Row.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(row.habitID, "An old snapshot has no current action identity, so it cannot invent an interactive habit button.")
        XCTAssertNil(row.preferredFrom); XCTAssertNil(row.preferredUntil); XCTAssertNil(row.targetDate)
    }
    func testMakerOmitsItemsWhoseCurrentRoomSnapshotIsUnavailable() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "WidgetUnavailableRooms-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppSession(container: MadarContainerFactory.makeLocal(at: root), groupDirectory: root)
        var draft = WidgetMakerDraft(); draft.items = ["quranCoverage", "quranReview", "moneyNow", "book"]
        let inputs = WidgetMakerInputs(quran: nil, rooms: [:], book: .init(), prayer: nil)
        let rows = app.widgetMakerRows(draft, at: app.prayerNow(), readHabitReadings: { [] }, inputs: inputs)
        XCTAssertTrue(rows.isEmpty, "Without current JSON room values, a refreshed widget must not keep stale rows.")
    }
    func testWidgetHabitActionQueuesOnceAndNeedsAppDrainBeforeTheHabitChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "WidgetHabitTap-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        let now = app.prayerNow(), today = AppBahwService(session: app).today
        let context = ModelContext(container), habit = Habit()
        habit.name = "الماء"; habit.startDate = today.date(in: app.activePlace.timeZone)
        context.insert(habit)
        let policy = HabitPolicy(); policy.habitID = habit.id; policy.effectiveFrom = today.description
        policy.measure = "count"; policy.target = 2; policy.unit = "كوب"; context.insert(policy)
        try context.save()

        var draft = WidgetMakerDraft(); draft.name = "مائي"; draft.items = ["habit:" + habit.id.uuidString]
        try await app.saveWidget(draft)
        try app.publishSnapshotNow(at: now)
        let published = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: now))
        let publishedRow = try XCTUnwrap(published.payload.configs.first?.rows.first)
        XCTAssertEqual(publishedRow.habitID, habit.id)
        XCTAssertEqual(try HabitRepository(context: ModelContext(container)).readings(at: now).first?.summary.current?.value, 0)

        var chosenStep = try XCTUnwrap(app.snapshotStore.read(HabitShortcutSnapshot.name, as: HabitShortcutSnapshot.self, now: now))
        let stepIndex = try XCTUnwrap(chosenStep.payload.items.firstIndex { $0.id == habit.id })
        XCTAssertEqual(chosenStep.payload.items[stepIndex].step, 1, "A count habit's current one-tap amount is the same single unit as its in-app action.")
        chosenStep.payload.items[stepIndex].step = 3
        chosenStep.payload.items[stepIndex].stepTitle = "+٣ أكواب"
        try app.snapshotStore.write(chosenStep)

        let inbox = PendingInbox(directory: root.appending(path: "PendingInbox", directoryHint: .isDirectory))
        try WidgetCompleteHabitIntent.enqueue(habitID: habit.id, root: root, now: now)
        XCTAssertThrowsError(try WidgetCompleteHabitIntent.enqueue(habitID: habit.id, root: root, now: now.addingTimeInterval(1)),
                             "A second tap before republishing must be rejected while the first command is pending.")
        let claimed = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: now.addingTimeInterval(2)))
        XCTAssertNil(claimed.payload.configs.first?.rows.first?.habitID, "The stale action is claimed, but the progress is not presented as applied.")
        XCTAssertEqual(try inbox.pendingCommandIDs().count, 1)
        XCTAssertEqual(try HabitRepository(context: ModelContext(container)).readings(at: now).first?.summary.current?.value, 0)

        let drained = try await app.drainInbox()
        XCTAssertTrue(drained)
        XCTAssertEqual(try HabitRepository(context: ModelContext(container)).readings(at: app.prayerNow()).first?.summary.current?.value, 3,
                       "The widget must queue the amount saved in its current JSON shortcut snapshot.")
        XCTAssertFalse(try inbox.unacknowledgedHabitIDs().contains(habit.id))

        try await app.executeDiaryCommand("habit.archive", payload: ["id": .string(habit.id.uuidString), "archived": .bool(true)])
        try app.publishSnapshotNow()
        let refreshed = try XCTUnwrap(app.snapshotStore.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: app.prayerNow()))
        XCTAssertTrue(refreshed.payload.configs.first?.rows.isEmpty == true, "An archived item must disappear from the next published widget snapshot.")
        let shortcuts = try XCTUnwrap(app.snapshotStore.read(HabitShortcutSnapshot.name, as: HabitShortcutSnapshot.self, now: app.prayerNow()))
        XCTAssertFalse(shortcuts.payload.items.contains { $0.id == habit.id })
    }
    func testHabitWidgetNowScopeHidesLaterAndTomorrowButKeepsFullDayCount() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "HabitWidgetScope-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppSession(container: MadarContainerFactory.makeLocal(at: root), groupDirectory: root)
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        let today = AppBahwService(session: app).today, at = today.date(in: app.activePlace.timeZone).addingTimeInterval(20 * 3600)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = app.activePlace.timeZone
        var anytime: UUID?
        for (index, name) in ["وقتها الآن", "في آخر اليوم", "بلا نافذة", "عادة الغد"].enumerated() {
            let id = UUID(); if index == 2 { anytime = id }
            var rule = HabitRule(effectiveFrom: today)
            if index < 2 { rule.windowStart = index == 0 ? 19 * 60 : 22 * 60; rule.windowEnd = index == 0 ? 21 * 60 : 23 * 60 }
            if index == 3 { rule.frequency = .weekly; rule.weekdays = [calendar.component(.weekday, from: today.adding(days: 1).date(in: calendar.timeZone))] }
            let encoded = try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(rule))
            try await app.executeDiaryCommand("habit.save", payload: ["id": .string(id.uuidString), "name": .string(name), "rule": encoded])
        }
        try await app.executeDiaryCommand("habit.complete", payload: ["id": .string(try XCTUnwrap(anytime).uuidString)])
        let full = try XCTUnwrap(app.roomWidgetPayloads(locked: false, at: at)[.habits])
        XCTAssertEqual(Set(full.rows.map(\.title)), ["وقتها الآن", "في آخر اليوم", "بلا نافذة"])
        try await app.applySettingsAndWait(["bahw.widgetScope": .string("todayOnly")])
        let current = try XCTUnwrap(app.roomWidgetPayloads(locked: false, at: at)[.habits])
        XCTAssertEqual(Set(current.rows.map(\.title)), ["وقتها الآن", "بلا نافذة"])
        var draft = WidgetMakerDraft(); draft.items = ["habitsToday"]
        let composed = try XCTUnwrap(app.widgetMakerRows(draft, at: at).first)
        XCTAssertEqual(try XCTUnwrap(composed.share), 1.0 / 3.0, accuracy: 0.000001)
        XCTAssertEqual(current.heading, full.heading)
        XCTAssertEqual(current.periods, full.periods)
    }

}
