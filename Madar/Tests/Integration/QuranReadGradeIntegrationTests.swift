import XCTest
import SwiftData
import MadarData
import MadarCore
import MadarCommands
import MadarQuran
@testable import Madar

/// Owner 22 Nov 2026: a wird starts as «اقرأ ثم قيّم»: the passage is read, one grade covers every page, and the commit records
/// the same shape «أتممته كاملًا» records. The ayah-by-ayah coach stays one tap away.
@MainActor final class QuranReadGradeIntegrationTests: XCTestCase {
    private var riyadh: TimeZone { TimeZone(identifier: "Asia/Riyadh")! }
    private func fixture() throws -> (AppSession, AppQuranService, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarQuranReadGrade-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), settings = try SettingsStore(context: context)
        _ = try settings.stage(["core.dayStart": .string("midnight")]); try context.save()
        let app = try AppSession(container: container, groupDirectory: root)
        return (app, AppQuranService(session: app), root)
    }
    func testReadGradeAppliesOneGradeToEveryPageAndCommitsWholePassage() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 149, unit: .page, amount: 2, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        guard case .active(let state) = try await service.session(draftID: started.id, action: .changeMethod("readGrade")) else { return XCTFail("session must stay active") }
        XCTAssertEqual(state.method, "readGrade")
        XCTAssertEqual(state.stage, .grading)
        XCTAssertTrue(state.verses.allSatisfy { !$0.hidden }, "the whole passage is visible")
        guard case .active(let graded) = try await service.session(draftID: started.id, action: .grade(page: state.page?.page ?? 22, grade: .mastered)) else { return XCTFail() }
        let pending = try service.savedDraft(started.id)
        XCTAssertEqual(pending.readGradeRating, .mastered)
        XCTAssertTrue(pending.draft.grades.isEmpty)
        XCTAssertTrue(pending.draft.blindPassedAyahs.isEmpty)
        let context = ModelContext(app.container)
        for action in [QuranUISessionAction.commit, .commitPartial] {
            do {
                _ = try await service.session(draftID: started.id, action: action)
                XCTFail("The first of two pages cannot record the passage")
            } catch DataError.invalidValue(_) { }
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HifzSession>()), 0)
        XCTAssertEqual(graded.primaryTitle, "الوجه التالي", "the commit waits on the last page")
        let readingDay = pending.draft.storedDay.dayKey
        let tomorrow = AppQuranService(session: app, clock: { pending.draft.startedAt.addingTimeInterval(86_400) })
        let resumed = try await tomorrow.resume(draftID: started.id)
        XCTAssertTrue(resumed.coach?.pastDay == true)
        _ = try await tomorrow.session(draftID: started.id, action: .advance)
        let last = try await tomorrow.resume(draftID: started.id)
        XCTAssertEqual(last.primaryTitle, "أنهِ وسجّل")
        _ = try await tomorrow.session(draftID: started.id, action: .commit)
        let session = try XCTUnwrap(context.fetch(FetchDescriptor<HifzSession>()).first)
        XCTAssertEqual(session.pages, [22, 23]); XCTAssertEqual(session.fromAyah, 149)
        XCTAssertEqual(session.dayKey, readingDay)
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<PageGrade>()).map(\.page)), [22, 23])
        XCTAssertTrue(try context.fetch(FetchDescriptor<PageGrade>()).allSatisfy { $0.grade == "mastered" })
        XCTAssertEqual(session.mistakes, 0)
    }
    func testSwitchingBackToTheCoachRestartsItLikeToday() async throws {
        // The service holds its session unowned: keep the session alive for the whole test.
        let (app, service, root) = try fixture(); defer { withExtendedLifetime(app) { try? FileManager.default.removeItem(at: root) } }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 149, unit: .page, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(started.method, "coach", "a bare start is still the coach")
        _ = try await service.session(draftID: started.id, action: .changeMethod("readGrade"))
        guard case .active(let back) = try await service.session(draftID: started.id, action: .changeMethod("coach")) else { return XCTFail() }
        XCTAssertEqual(back.method, "coach"); XCTAssertEqual(back.stage, .repetition)
        let draft = try service.savedDraft(started.id)
        XCTAssertTrue(draft.draft.grades.isEmpty); XCTAssertTrue(draft.draft.blindPassedAyahs.isEmpty)
        XCTAssertEqual(draft.draft.ayahID, 149); XCTAssertEqual(draft.coach?.repetitions, 0)
    }
    func testDailyWirdBridgePrecedesNewPortionWithoutExpandingTheCommittedRange() async throws {
        let (app, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(), today = GregorianDay.containing(now, in: riyadh)
        let service = AppQuranService(session: app)
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .ayah, amount: 2, rhythm: .light, restDay: "none", missPolicy: "ask")))

        let context = ModelContext(app.container)
        let previous = HifzSession()
        previous.kind = "hifz"; previous.fromAyah = 1; previous.toAyah = 2; previous.pages = [1]
        previous.dayKey = today.adding(days: -1).description
        previous.endedAt = today.adding(days: -1).date(in: riyadh).addingTimeInterval(12 * 3600)
        context.insert(previous); try context.save()

        let diagnostic = try service.snapshot()
        XCTAssertEqual(diagnostic.day.date, today)
        XCTAssertEqual(diagnostic.restDay, .none)
        XCTAssertNotNil(diagnostic.plan, "The synthetic plan must be active at the injected test instant.")
        XCTAssertNotNil(diagnostic.hifz?.portion,
                        "balance=\(String(describing: diagnostic.hifz?.balance)), covered=\(diagnostic.coverage.coveredAyahs.count), start=\(diagnostic.plan?.plan.startAyah ?? -1)")
        let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        let initialDraft = try service.savedDraft(started.id)
        let plannedPortion = try XCTUnwrap(initialDraft.draft.portions.first)
        let initialCoach = try XCTUnwrap(started.coach)
        XCTAssertEqual(plannedPortion.first, 3)
        XCTAssertEqual(initialDraft.coach?.bridgeAyahs, [1, 2])
        XCTAssertEqual(initialCoach.plannedAyahs, Set([1, 2]))
        XCTAssertTrue(initialCoach.bridge)

        guard case .active(let readingBridge) = try await service.session(draftID: started.id, action: .changeMethod("readGrade")) else {
            return XCTFail("The connected reading step must stay active")
        }
        XCTAssertTrue(readingBridge.coach?.bridge == true, "Changing to the default read-then-grade mode must preserve the bridge.")
        XCTAssertEqual(readingBridge.stage, .repetition, "A pending bridge is reading/recitation, never today's grading stage.")
        XCTAssertTrue(readingBridge.grades.isEmpty, "A bridge must not expose grade choices for today's planned passage.")
        for action in [QuranUISessionAction.grade(page: 1, grade: .mastered), .commit] {
            do {
                _ = try await service.session(draftID: started.id, action: action)
                XCTFail("The bridge cannot be graded or committed")
            } catch DataError.invalidValue(_) { }
        }
        XCTAssertTrue(try service.savedDraft(started.id).coach?.bridgePending == true, "Rejected bridge actions leave the session unchanged.")
        guard case .active(let newWird) = try await service.session(draftID: started.id, action: .advance) else {
            return XCTFail("Finishing the bridge must start today's actual portion")
        }
        let newCoach = try XCTUnwrap(newWird.coach)
        XCTAssertFalse(newCoach.bridge)
        XCTAssertEqual(newCoach.plannedAyahs, initialDraft.draft.portions.reduce(into: Set<Int>()) { result, range in
            result.formUnion(range.first...range.last)
        })

        _ = try await service.session(draftID: started.id, action: .commit)
        let committed = try XCTUnwrap(context.fetch(FetchDescriptor<HifzSession>()).first { $0.dayKey == today.description && $0.id != previous.id })
        XCTAssertEqual(committed.fromAyah, plannedPortion.first)
        XCTAssertEqual(committed.toAyah, plannedPortion.last)
        XCTAssertTrue(try context.fetch(FetchDescriptor<SessionDraft>()).filter { $0.deletedAt == nil }.isEmpty)
    }

    func testTwoPageBridgeDisplaysItsWholeRangeInCoachAndReadGrade() async throws {
        let (app, _, root) = try fixture(); defer { withExtendedLifetime(app) { try? FileManager.default.removeItem(at: root) } }
        let now = Date(), today = GregorianDay.containing(now, in: riyadh)
        let service = AppQuranService(session: app)
        let catalog = try QuranResources.catalog()
        let boundary = try XCTUnwrap(catalog.ayahs(on: 3).first?.id)
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: boundary - 2, unit: .ayah, amount: 1, rhythm: .light, restDay: "none", missPolicy: "ask")))

        let context = ModelContext(app.container)
        let previous = HifzSession()
        previous.kind = "hifz"; previous.fromAyah = boundary - 2; previous.toAyah = boundary + 1; previous.pages = [2, 3]
        previous.dayKey = today.adding(days: -1).description
        previous.endedAt = today.adding(days: -1).date(in: riyadh).addingTimeInterval(12 * 3600)
        context.insert(previous); try context.save()

        let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        let expectedBridge = try QuranAyahRange(first: boundary - 2, last: boundary + 1)
        let expectedPages = try QuranPortionEngine.pages(for: expectedBridge, catalog: catalog).map(\.page)
        XCTAssertEqual(expectedPages, [2, 3])
        XCTAssertEqual(started.bridgePages.map(\.page), expectedPages)
        XCTAssertTrue(started.segmentTitle.contains("ربط ورد أمس"))
        XCTAssertTrue(started.segmentTitle.contains("ورد اليوم"))
        let linkPreview = try XCTUnwrap(started.coach?.referenceText)
        for ayahID in [boundary, boundary + 1, boundary + 2] {
            let expectedText = try XCTUnwrap(catalog.ayah(id: ayahID)?.uthmaniText)
            XCTAssertTrue(linkPreview.contains(expectedText), "The link follows the bundled ayah sequence through the new portion.")
        }

        guard case .active(let reading) = try await service.session(draftID: started.id, action: .changeMethod("readGrade")) else {
            return XCTFail("The connected reading step must stay active")
        }
        XCTAssertEqual(reading.bridgePages.map(\.page), expectedPages, "Read-then-grade must retain both bridge pages before today starts.")
        XCTAssertTrue(reading.segmentTitle.contains("ربط ورد أمس"))
        XCTAssertEqual(reading.coach?.referenceText, linkPreview, "Read-then-grade keeps the previous-to-new link before the user starts today's portion.")
    }

    func testFinishWholeCommitsOnlyTodaysPlannedWirdWhenBridgeIsPending() async throws {
        let (app, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(), today = GregorianDay.containing(now, in: riyadh)
        let service = AppQuranService(session: app)
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .ayah, amount: 2, rhythm: .light, restDay: "none", missPolicy: "ask")))

        let context = ModelContext(app.container)
        let previous = HifzSession()
        previous.kind = "hifz"; previous.fromAyah = 1; previous.toAyah = 2; previous.pages = [1]
        previous.dayKey = today.adding(days: -1).description
        previous.endedAt = today.adding(days: -1).date(in: riyadh).addingTimeInterval(12 * 3600)
        context.insert(previous); try context.save()

        guard case .completed(_, _) = try await service.finishWhole(stepID: "hifz", range: nil, grade: .mastered) else {
            return XCTFail("The actual planned portion should complete")
        }
        let committed = try XCTUnwrap(context.fetch(FetchDescriptor<HifzSession>()).first { $0.dayKey == today.description })
        XCTAssertEqual(committed.fromAyah, 3)
        XCTAssertEqual(committed.toAyah, 4)
        XCTAssertEqual(committed.pages, [1])
    }

    func testFinishWholeReturnsKhatmaEventWhenTheFinalAyahCompletesCoverage() async throws {
        let (app, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(), today = GregorianDay.containing(now, in: riyadh)
        let service = AppQuranService(session: app)
        let catalog = try QuranResources.catalog()
        let finalAyah = try XCTUnwrap(catalog.ayahs(on: 604).last?.id)
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: finalAyah, unit: .ayah, amount: 1, rhythm: .light, restDay: "none", missPolicy: "ask")))

        let context = ModelContext(app.container)
        let previous = HifzSession()
        previous.kind = "hifz"; previous.fromAyah = 1; previous.toAyah = finalAyah - 1; previous.pages = Array(1...603)
        previous.dayKey = today.adding(days: -1).description
        previous.endedAt = today.adding(days: -1).date(in: riyadh).addingTimeInterval(12 * 3600)
        context.insert(previous); try context.save()

        guard case .completed(_, let reachedKhatm) = try await service.finishWhole(stepID: "hifz", range: nil, grade: .mastered) else {
            return XCTFail("The final portion should complete")
        }
        XCTAssertTrue(reachedKhatm)
    }
}
