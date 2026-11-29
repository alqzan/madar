import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import MadarMoney
import MadarInbox
import MadarSnapshots
@testable import Madar

/// M4-F01: Siri/Shortcuts requests that need the app run through the app's own command path,
/// wait behind the diary lock, and never write twice for one request (§9, §14, §16, RA2).
@MainActor final class CaptureIntentIntegrationTests: XCTestCase {
    func testExpenseShortcutRejectsAmbiguousGroupingAndKeepsArabicDecimal() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ExpenseShortcut-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = PendingInbox(directory: root)
        XCTAssertThrowsError(try LogExpenseIntent(amount: "12,50").enqueue(in: inbox, defaultCurrency: "SAR"))
        XCTAssertTrue(try inbox.claimBatch().isEmpty)

        let expense = LogExpenseIntent(amount: "١٬٢٣٤٫٥٠", method: .cash)
        try expense.enqueue(in: inbox, defaultCurrency: "SAR")
        let record = try inbox.read(XCTUnwrap(try inbox.claimBatch().first))
        guard case .object(let payload) = record.command.payload else { return XCTFail("Expected expense payload") }
        XCTAssertEqual(payload["amountMinor"], .string("123450"))
        XCTAssertEqual(payload["currency"], .string("SAR"))
        XCTAssertEqual(payload["method"], .string("cash"))
    }

    private func session() throws -> (AppSession, ModelContainer) {
        let root = FileManager.default.temporaryDirectory.appending(path: "CaptureIntent-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), today = GregorianDay.containing(.now, in: TimeZone(identifier: "Asia/Riyadh")!)
        _ = try SettingsStore(context: context).stage(["salah.trackingStart": .object(["dayKey": .string(today.adding(days: -7).description), "edits": .number(0)])])
        try context.save()
        return (try AppSession(container: container, groupDirectory: root), container)
    }

    func testCaptureWaitsForTheDiaryLockAndWritesOnce() async throws {
        let (app, container) = try session()
        let id = UUID()
        let held = await app.handleIntentRequest(.capture(text: "اتصلت بخالتي", id: id))
        XCTAssertFalse(held, "A diary line waits while the diary is locked")
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<Entry>()), 0)
        app.authorizeProtectedData()
        let applied = await app.handleIntentRequest(.capture(text: "اتصلت بخالتي", id: id))
        XCTAssertTrue(applied)
        let again = await app.handleIntentRequest(.capture(text: "اتصلت بخالتي", id: id))
        XCTAssertTrue(again)
        let lines = try AppDiaryService(app: app, clock: { .now }).home().todayPage.lines.filter { $0.kind == "normal" }.map(\.text)
        XCTAssertEqual(lines, ["اتصلت بخالتي"], "Unclassified text is a diary line, written once per request")
        XCTAssertEqual(app.selectedTab, "notes")
        _ = await app.handleIntentRequest(.diaryLine(text: "فكرة: كتاب عن الجيران", day: "today", id: UUID()))
        XCTAssertTrue(try AppDiaryService(app: app, clock: { .now }).home().todayPage.lines.contains { $0.text == "فكرة: كتاب عن الجيران" })
    }

    func testWidgetHabitActionQueuesOnlyOnceAndRestoresAfterQueueFailure() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "WidgetHabitAction-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(), day = GregorianDay.containing(now, in: TimeZone(identifier: "Asia/Riyadh")!), habitID = UUID()
        let store = SnapshotStore(directory: root.appending(path: "Snapshots", directoryHint: .isDirectory))
        let row = WidgetCatalogSnapshot.Row(id: "habit:\(habitID.uuidString)", title: "شرب الماء", value: "٠ من ٦", glyph: "drop", route: "madar://bahw/habits/\(habitID.uuidString)", habitID: habitID)
        let config = WidgetCatalogSnapshot.Config(id: UUID(), name: "يومي", familyID: "medium", styleJSON: Data(), rows: [row])
        let values = WidgetCatalogSnapshot(datePrimary: "اليوم", dateSecondary: "", configs: [config], locked: false)
        try store.write(.init(name: WidgetCatalogSnapshot.valuesName, generatedAt: now, validUntil: now.addingTimeInterval(3600), dayKey: day.description, tzID: "Asia/Riyadh", privacy: .init(), payload: values))
        let shortcut = HabitShortcutSnapshot(items: [.init(id: habitID, title: "شرب الماء", stepTitle: "+١ كوب", step: 1, periodKey: "2026-W44", done: false)], periodsValidUntil: now.addingTimeInterval(1800))
        try store.write(.init(name: HabitShortcutSnapshot.name, generatedAt: now, validUntil: now.addingTimeInterval(3600), dayKey: day.description, tzID: "Asia/Riyadh", privacy: .init(), payload: shortcut))

        let inboxRoot = root.appending(path: "PendingInbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inboxRoot, withIntermediateDirectories: true)
        try Data("{malformed".utf8).write(to: inboxRoot.appending(path: "Generation.json"))
        XCTAssertThrowsError(try WidgetCompleteHabitIntent.enqueue(habitID: habitID, root: root, now: now))
        XCTAssertEqual(store.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: now)?.payload.configs[0].rows[0].habitID, habitID,
                       "A failed inbox write releases the action claim.")

        try FileManager.default.removeItem(at: inboxRoot.appending(path: "Generation.json"))
        try WidgetCompleteHabitIntent.enqueue(habitID: habitID, root: root, now: now)
        XCTAssertNil(store.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: now)?.payload.configs[0].rows[0].habitID)
        let inbox = PendingInbox(directory: inboxRoot)
        XCTAssertEqual(try inbox.unacknowledgedHabitIDs(), [habitID])
        XCTAssertThrowsError(try WidgetCompleteHabitIntent.enqueue(habitID: habitID, root: root, now: now),
                             "The second tap sees the claimed snapshot and cannot enqueue a duplicate.")
        XCTAssertEqual(try inbox.unacknowledgedHabitIDs(), [habitID])
    }

    func testSiriHabitQueueClaimsTheMatchingWidgetAction() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SiriHabitWidgetClaim-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(), day = GregorianDay.containing(now, in: TimeZone(identifier: "Asia/Riyadh")!), habitID = UUID()
        let store = SnapshotStore(directory: root.appending(path: "Snapshots", directoryHint: .isDirectory))
        let row = WidgetCatalogSnapshot.Row(id: "habit:\(habitID.uuidString)", title: "شرب الماء", value: "٠ من ٦", glyph: "drop", route: "madar://bahw/habits/\(habitID.uuidString)", habitID: habitID)
        let config = WidgetCatalogSnapshot.Config(id: UUID(), name: "يومي", familyID: "medium", styleJSON: Data(), rows: [row])
        let values = WidgetCatalogSnapshot(datePrimary: "اليوم", dateSecondary: "", configs: [config], locked: false)
        try store.write(.init(name: WidgetCatalogSnapshot.valuesName, generatedAt: now, validUntil: now.addingTimeInterval(3600), dayKey: day.description, tzID: "Asia/Riyadh", privacy: .init(), payload: values))

        let item = HabitShortcutSnapshot.Item(id: habitID, title: "شرب الماء", stepTitle: "+١ كوب", step: 1, periodKey: "2026-W44", done: false)
        try CompleteHabitIntent.enqueue(item: item, day: day, root: root, now: now)

        XCTAssertNil(store.read(WidgetCatalogSnapshot.valuesName, as: WidgetCatalogSnapshot.self, now: now)?.payload.configs[0].rows[0].habitID)
        XCTAssertEqual(try PendingInbox(directory: root.appending(path: "PendingInbox", directoryHint: .isDirectory)).unacknowledgedHabitIDs(), [habitID])

        // Siri or an automation running again before Madar opens must not record the step twice.
        XCTAssertThrowsError(try CompleteHabitIntent.enqueue(item: item, day: day, root: root, now: now))
        XCTAssertEqual(try PendingInbox(directory: root.appending(path: "PendingInbox", directoryHint: .isDirectory)).unacknowledgedHabitIDs(), [habitID])
    }


    func testConcurrentIntentSubmissionWaitsUntilItsRequestIsHandled() async throws {
        let handoff = MadarIntentHandoff()
        let first = MadarIntentRequest.capture(text: "مصروف أول", id: UUID())
        let second = MadarIntentRequest.diaryLine(text: "سطر ثان", day: "today", id: UUID())
        var handled: [MadarIntentRequest] = []
        await handoff.attach { request in
            if request == first { try? await Task.sleep(for: .milliseconds(100)) }
            handled.append(request)
            return true
        }
        let firstSubmission = Task { await handoff.submit(first) }
        try await Task.sleep(for: .milliseconds(10))
        let secondApplied = await handoff.submit(second)
        let firstApplied = await firstSubmission.value
        XCTAssertTrue(firstApplied)
        XCTAssertTrue(secondApplied, "A request handled by the active flush must not be reported as merely queued.")
        XCTAssertEqual(handled, [first, second])
    }
    func testYesterdayDiaryIntentOpensThePageItWrites() async throws {
        let (app, container) = try session()
        app.authorizeProtectedData()
        let today = try DiaryLineRenderer.today(context: ModelContext(container), now: app.prayerNow())
        let yesterday = today.adding(days: -1)
        let applied = await app.handleIntentRequest(.diaryLine(text: "سطر عن الأمس", day: "yesterday", id: UUID()))
        XCTAssertTrue(applied)
        XCTAssertEqual(app.diaryRoute?.path, ["day", yesterday.description])
        let saved = try ModelContext(container).fetch(FetchDescriptor<Entry>()).first { $0.text == "سطر عن الأمس" }
        XCTAssertEqual(saved?.dayKey, yesterday.description)
    }

    func testIdeaCaptureWritesOneDiaryLineNotAHiddenNotebookNote() async throws {
        let (app,container)=try session(),id=UUID()
        app.authorizeProtectedData()
        let applied=await app.handleIntentRequest(.capture(text:"فكرة: خطة قراءة جديدة",id:id))
        XCTAssertTrue(applied)
        XCTAssertEqual(app.selectedTab,"notes")
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<Entry>()).filter{$0.text=="فكرة: خطة قراءة جديدة"}.count,1)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<NotebookNote>()),0)
        XCTAssertEqual(CaptureIntentResponse.make(route:CaptureRouter.route("فكرة: خطة"),handled:true),.added)
    }

    func testMoneyCaptureOpensConfirmationWithoutWritingOrRequiringDiaryUnlock() async throws {
        let (app, container) = try session(), id = UUID(), secondID = UUID()
        let applied = await app.handleIntentRequest(.capture(text: "قهوة ١٨", id: id)); XCTAssertTrue(applied)
        XCTAssertEqual(app.moneyExpenseSeed?.amount, "١٨"); XCTAssertEqual(app.moneyExpenseSeed?.merchant, "قهوة"); XCTAssertEqual(app.moneyExpenseSeed?.id, id)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<Entry>()), 0)
        let secondApplied = await app.handleIntentRequest(.capture(text: "مصروف: شاي ٧", id: secondID))
        XCTAssertTrue(secondApplied)
        let secondReplay = await app.handleIntentRequest(.capture(text: "مصروف: شاي ٧", id: secondID))
        XCTAssertTrue(secondReplay, "A replayed request with the same id is handled without duplicating the queued expense.")
        XCTAssertEqual(app.moneyExpenseSeed?.id, id, "A later Capture request must not replace the open expense draft.")
        let requestedMethod = "card:" + UUID().uuidString
        app.open(URL(string: "madar://mal/add?amount=1800&merchant=coffee&method=" + requestedMethod)!)
        XCTAssertEqual(app.moneyExpenseSeed?.id, id, "A later add link must not replace the open expense draft.")
        app.moneyExpenseSeed = nil
        app.presentNextMoneyExpenseSeed()
        XCTAssertEqual(app.moneyExpenseSeed?.id, secondID, "Queued Capture requests are presented first in FIFO order.")
        XCTAssertEqual(app.moneyExpenseSeed?.amount, "٧"); XCTAssertEqual(app.moneyExpenseSeed?.merchant, "شاي")
        app.moneyExpenseSeed = nil
        app.presentNextMoneyExpenseSeed()
        XCTAssertEqual(MoneyAmountInput.minor(app.moneyExpenseSeed?.amount ?? "", exponent: 2), 1800)
        XCTAssertEqual(app.moneyExpenseSeed?.method, requestedMethod)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "A public link can prefill but never write")
    }

    func testCaptureNeverSaysAPrayerWasRecordedBecauseMadarNoLongerRecordsPrayer() {
        for text in ["صليت المغرب", "صليت الفجر جماعة"] {
            let route = CaptureRouter.route(text)
            XCTAssertEqual(CaptureIntentResponse.make(route: route, handled: true), .prayerRetired)
            XCTAssertEqual(CaptureIntentResponse.make(route: route, handled: false), .prayerRetired)
        }
    }

    func testHabitShortcutsListOnlyCustomHabitsAndHideUnderAppLock() async throws {
        let (app, _) = try session()
        app.authorizeProtectedData()
        let water = UUID(), reading = UUID(), today = GregorianDay.containing(app.prayerNow(), in: app.activePlace.timeZone)
        func rule(_ measure: HabitMeasure, unit: String?, target: Int) throws -> MadarCore.JSONValue {
            var r = HabitRule(effectiveFrom: today); r.measure = measure; r.unit = unit; r.target = target
            return try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(r))
        }
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        try await app.executeDiaryCommand("habit.save", payload: ["id": .string(water.uuidString), "name": .string("ماء"), "rule": try rule(.count, unit: nil, target: 8)])
        try await app.executeDiaryCommand("habit.save", payload: ["id": .string(reading.uuidString), "name": .string("قراءة"), "rule": try rule(.duration, unit: "minutes", target: 30)])
        let until = Date().addingTimeInterval(3600)
        let payload = app.habitShortcutPayload(locked: false, at: app.prayerNow(), periodsValidUntil: until)
        XCTAssertEqual(Set(payload.items.map(\.title)), ["ماء", "قراءة"])
        XCTAssertEqual(payload.items.first { $0.id == water }?.step, 1)
        XCTAssertEqual(payload.items.first { $0.id == reading }?.step, 15, "Same step as the in-app button")
        XCTAssertEqual(payload.items.first { $0.id == water }?.periodKey, today.description)
        XCTAssertEqual(payload.periodsValidUntil, until)
        XCTAssertTrue(app.habitShortcutPayload(locked: true, at: app.prayerNow(), periodsValidUntil: until).items.isEmpty)
    }
}
