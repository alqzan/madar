import XCTest
import SwiftData
import MadarData
import MadarCore
import MadarCommands
import MadarQuran
@testable import Madar

@MainActor final class QuranServiceIntegrationTests: XCTestCase {
    private func fixture() throws -> (AppSession, AppQuranService, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarQuranService-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), settings = try SettingsStore(context: context)
        _ = try settings.stage(["core.dayStart": .string("midnight")]); try context.save()
        let app = try AppSession(container: container, groupDirectory: root)
        return (app, AppQuranService(session: app), root)
    }
    func testDayCloseArabicPluralsFollowNumeralPreference() throws {
        let (_, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let digits = MadarNumberFormatter(style: .hindi)
        func plain(_ value: String) -> String { String(value.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) }) }
        XCTAssertEqual(plain(QuranDayCloseCopy.faces(0, digits: digits)), "٠ أوجه")
        XCTAssertEqual(QuranDayCloseCopy.faces(1, digits: digits), "وجه واحد")
        XCTAssertEqual(QuranDayCloseCopy.faces(2, digits: digits), "وجهان")
        XCTAssertEqual(plain(QuranDayCloseCopy.faces(3, digits: digits)), "٣ أوجه")
        XCTAssertEqual(plain(QuranDayCloseCopy.faces(11, digits: digits)), "١١ وجهًا")
        XCTAssertEqual(plain(QuranDayCloseCopy.faces(12, digits: MadarNumberFormatter(style: .western))), "12 وجهًا")
        XCTAssertEqual(QuranDayCloseCopy.ayahs(2, digits: digits), "آيتان محفوظتان")
        XCTAssertEqual(service.faceCount(1), "وجه واحد")
        XCTAssertEqual(service.faceCount(2), "وجهان")
        XCTAssertEqual(service.faceCount(1, accusative: true), "وجهًا واحدًا")
        XCTAssertEqual(service.faceCount(2, accusative: true), "وجهين")
    }
    /// Q07 golden: mastered at its due date = 71; reviewed today = 100 (balanced initial interval: 3 days).
    func testDayCloseReplaysBeforeAtSameDayDedupesReviewsAndPreviewsRestDay() throws {
        let (app, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let now = ISO8601DateFormatter().date(from: "2026-10-15T15:00:00+03:00")!
        let service = AppQuranService(session: app, clock: { now })
        let context = ModelContext(app.container), settings = try SettingsStore(context: context)
        _ = try settings.stage(["quran.restDay": .string("friday")])
        func append(_ kind: String, day: String, at: Date) {
            let row = HifzSession(); row.kind = kind; row.fromAyah = 1; row.toAyah = 7; row.pages = [1]
            row.dayKey = day; row.endedAt = at; context.insert(row)
            let grade = PageGrade(); grade.sessionID = row.id; grade.page = 1; grade.grade = "mastered"; context.insert(grade)
        }
        append("hifz", day: "2026-10-12", at: now.addingTimeInterval(-3 * 86400))
        append("review", day: "2026-10-15", at: now.addingTimeInterval(-3600))
        append("free", day: "2026-10-15", at: now.addingTimeInterval(-1800))
        try context.save()
        let result = try service.dayClose()
        XCTAssertEqual(result.beforeFaces, 1); XCTAssertEqual(result.afterFaces, 1)
        XCTAssertEqual(result.addedFaces, 0); XCTAssertEqual(result.addedAyahs, 0)
        XCTAssertEqual(result.reviewedFaces, 1, "a page reviewed twice counts once")
        XCTAssertEqual(result.strengthBefore, 71); XCTAssertEqual(result.strengthAfter, 100)
        XCTAssertEqual(result.strengths.first?.before, 71); XCTAssertEqual(result.strengths.first?.after, 100)
        XCTAssertTrue(result.tomorrow.contains("يوم راحة، مراجعة فقط"), result.tomorrow)
        XCTAssertFalse(result.isKhatm)
        _ = try service.dayClose()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HifzSession>()), 3, "opening twice writes nothing")
    }
    func testDayClosePartialHifzAndEmptyStrengthNeverInventFullFacesOrKhatm() throws {
        let (app, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let now = ISO8601DateFormatter().date(from: "2026-10-15T15:00:00+03:00")!
        let service = AppQuranService(session: app, clock: { now })
        let empty = try service.dayClose()
        XCTAssertEqual(empty.title, "حصيلة يومك"); XCTAssertNil(empty.strengthBefore); XCTAssertNil(empty.strengthAfter)
        let context = ModelContext(app.container)
        for _ in 0..<2 {
            let row = HifzSession(); row.kind = "hifz"; row.fromAyah = 1; row.toAyah = 3; row.pages = [1]
            row.dayKey = "2026-10-15"; row.endedAt = now.addingTimeInterval(-3600); context.insert(row)
        }
        try context.save()
        let partial = try service.dayClose()
        XCTAssertEqual(partial.addedFaces, 0); XCTAssertEqual(partial.addedAyahs, 3)
        XCTAssertEqual(partial.beforeFaces, 0); XCTAssertEqual(partial.afterFaces, 0)
        XCTAssertNil(partial.strengthBefore); XCTAssertNil(partial.strengthAfter); XCTAssertFalse(partial.isKhatm)
    }
    func testEmptyThenRealPlanLevelsAndResourcesUseDomainValues() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let empty = try await service.load()
        XCTAssertNil(empty.plan); XCTAssertEqual(empty.coverageFraction, 0); XCTAssertTrue(empty.availableTools.isEmpty)
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 149, unit: .half, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let planned = try await service.load()
        XCTAssertEqual(planned.plan?.nextAyah, 149); XCTAssertEqual(planned.steps.first(where: { $0.id == "hifz" })?.range?.fromPage, 22)
        try await service.perform(.setTodayLevel(kind: .hifz, level: .deep))
        let updated = try await service.load()
        XCTAssertEqual(updated.hifzLevel, .deep)
        let page = try await service.page(22)
        XCTAssertEqual(page.lines.count, 15); XCTAssertFalse(page.postScriptName.isEmpty); XCTAssertFalse(page.lines[0].glyphs.isEmpty)
        XCTAssertNotNil(app.undoToken)
    }
    /// §7.4 «لو فاتك يوم» (every missed day since the plan began, up to 14, not only yesterday): a plan policy of «وزّعه» is applied without asking (+⅓ face over three days, RQ6); «اسألني» shows the card.
    func testMissedDayPolicyIsAppliedOnceWithoutAsking() async throws {
        for policy in ["spread", "ask"] {
            let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .page, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: policy)))
            let context = ModelContext(app.container)
            let plan = try XCTUnwrap(context.fetch(FetchDescriptor<HifzPlan>()).first)
            plan.activeFrom = plan.activeFrom.addingTimeInterval(-3 * 86400); try context.save()
            let state = try await service.load()
            let missed = try ModelContext(app.container).fetch(FetchDescriptor<QuranAllotment>()).filter { $0.origin == "missPolicy" && $0.deletedAt == nil }
            if policy == "spread" {
                XCTAssertNil(state.missedDayKey)
                XCTAssertEqual(missed.count, 9, "three missed days, a third of a face over three days each")
                for row in missed { XCTAssertEqual(row.amount, 1.0 / 3, accuracy: 0.0001) }
                _ = try await service.load()
                XCTAssertEqual(try ModelContext(app.container).fetch(FetchDescriptor<QuranAllotment>()).filter { $0.origin == "missPolicy" }.count, 9, "applied once")
            } else {
                XCTAssertNotNil(state.missedDayKey); XCTAssertTrue(missed.isEmpty)
            }
        }
    }
    /// Audit (11 Nov 2026): once the plan's range is fully memorised there is no wird to miss. The look-back shows no card, writes no
    /// allotment under «وزّعه», and the command itself refuses.
    func testACompletedPlanHasNoMissedWird() async throws {
        for policy in ["spread", "ask"] {
            let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            // The plan is the last surah, all six ayahs in one wird.
            try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 6231, unit: .ayah, amount: 6, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
            let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
            try await learnPage(service, id: started.id)
            _ = try await service.session(draftID: started.id, action: .advance)
            _ = try await service.session(draftID: started.id, action: .commit)
            let done = try await service.load()
            XCTAssertNil(done.draft)
            XCTAssertEqual(done.balanceTitle, "اكتمل نطاق الخطّة", "the fixture must finish the plan")
            try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 6231, unit: .ayah, amount: 6, rhythm: .balanced, restDay: "none", missPolicy: policy)))
            let context = ModelContext(app.container)
            for plan in try context.fetch(FetchDescriptor<HifzPlan>()) { plan.activeFrom = plan.activeFrom.addingTimeInterval(-3 * 86400) }
            try context.save()
            let state = try await service.load()
            XCTAssertNil(state.missedDayKey, policy)
            XCTAssertTrue(try ModelContext(app.container).fetch(FetchDescriptor<QuranAllotment>()).filter { $0.origin == "missPolicy" && $0.deletedAt == nil }.isEmpty, policy)
        }
    }
    /// §7.4: a word slip keeps its wordIndex, counts once, and becomes a word spot for «مواضع الخطأ».
    func testWordSlipInReviewIsStoredOnceAndBecomesAWordDrillSpot() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .page, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let hifz = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        try await learnPage(service, id: hifz.id)
        _ = try await service.session(draftID: hifz.id, action: .mistake(ayahID: 2, wordIndex: 1))
        _ = try await service.session(draftID: hifz.id, action: .mistake(ayahID: 2, wordIndex: 1))
        let state = try await service.resume(draftID: hifz.id)
        XCTAssertTrue(state.coach?.flaggedWords.contains(QuranUICoach.wordKey(2, 1)) == true)
        _ = try await service.session(draftID: hifz.id, action: .advance)
        _ = try await service.session(draftID: hifz.id, action: .commitPartial)
        let events = try ModelContext(app.container).fetch(FetchDescriptor<MistakeEvent>()).filter { $0.deletedAt == nil }
        XCTAssertEqual(events.map(\.wordIndex), [1], "one slip on the exact word")
        let board = try service.drillBoard()
        XCTAssertEqual(board.today, ["2:1"])

        let reference = try service.sessionLog()
        let background = try await service.sessionLogOffMain()
        XCTAssertEqual(background.coverage, reference.coverage)
        XCTAssertEqual(background.fraction, reference.fraction)
        XCTAssertEqual(background.nextDue, reference.nextDue)
        XCTAssertEqual(background.gap, reference.gap)
        XCTAssertEqual(background.records.map(\.id), reference.records.map(\.id))
        XCTAssertEqual(background.records.map(\.day), reference.records.map(\.day))
        XCTAssertEqual(background.records.map(\.relative), reference.records.map(\.relative))
        XCTAssertEqual(background.records.map(\.title), reference.records.map(\.title))
        XCTAssertEqual(background.records.map(\.detail), reference.records.map(\.detail))
        XCTAssertEqual(background.records.map(\.kind), reference.records.map(\.kind))
        XCTAssertEqual(background.records.map { $0.grades.map(\.grade) }, reference.records.map { $0.grades.map(\.grade) })
        XCTAssertEqual(background.records.flatMap { $0.mistakes.map(\.id) }, reference.records.flatMap { $0.mistakes.map(\.id) })
        XCTAssertEqual(background.records.flatMap { $0.mistakes.map(\.title) }, reference.records.flatMap { $0.mistakes.map(\.title) })
        XCTAssertEqual(background.records.flatMap { $0.mistakes.map(\.detail) }, reference.records.flatMap { $0.mistakes.map(\.detail) })
    }
    func testPartialHifzCommitContainsOnlyThePageBlindRecited() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 149, unit: .page, amount: 2, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        try await learnPage(service, id: started.id)
        _ = try await service.session(draftID: started.id, action: .advance)
        _ = try await service.session(draftID: started.id, action: .commitPartial)
        let session = try XCTUnwrap(ModelContext(app.container).fetch(FetchDescriptor<HifzSession>()).first)
        XCTAssertEqual(session.fromAyah, 149); XCTAssertEqual(session.toAyah, 152)
        XCTAssertEqual(session.pages, [22])
    }

    func testCoachLearningHintDoesNotWriteMistakeResumeAndCommitUsePersistedDraft() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .ayah, amount: 7, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: "hifz", range: nil, rakaat: nil, spotID: nil)
        _ = try await service.session(draftID: started.id, action: .reveal(ayahID: 1, wordIndex: nil))
        let context = ModelContext(app.container)
        XCTAssertEqual(try context.fetch(FetchDescriptor<MistakeEvent>()).count, 0)
        XCTAssertEqual(try service.savedDraft(started.id).coach?.learningHints, 1)
        let reopened = AppQuranService(session: app)
        let resumed = try await reopened.resume(draftID: started.id)
        XCTAssertEqual(resumed.stage, .repetition)
        _ = try await reopened.session(draftID: started.id, action: .advance)
        XCTAssertEqual(try reopened.savedDraft(started.id).coach?.repetitions, 1)
        try await learnPage(reopened, id: started.id)
        _ = try await reopened.session(draftID: started.id, action: .reveal(ayahID: 3, wordIndex: nil))
        _ = try await reopened.session(draftID: started.id, action: .reveal(ayahID: 3, wordIndex: nil))
        _ = try await reopened.session(draftID: started.id, action: .advance)
        _ = try await reopened.session(draftID: started.id, action: .commit)
        let result = try await reopened.load()
        XCTAssertEqual(result.coverageFraction, 1.0 / 604); XCTAssertNil(result.draft)
        XCTAssertTrue(result.history.weekSummary.first?.contains("هذا الأسبوع: حفظت") == true)
        XCTAssertEqual(result.recentDays.count, 1)
        let nextDay = AppQuranService(session: app, clock: { service.clock().addingTimeInterval(86_400) })
        let tomorrow = try await nextDay.load()
        XCTAssertTrue(tomorrow.history.weekSummary.first?.contains("أيام الورد المتمّة: ١ من ٢") == true)
        let sessions = try ModelContext(app.container).fetch(FetchDescriptor<HifzSession>())
        XCTAssertEqual(sessions.filter { $0.deletedAt == nil }.count, 1)
        XCTAssertEqual(sessions.first?.mistakes, 1)
    }
    func testWeeklySummaryShowsOnlySupportedImprovementAndGentleFollowUp() async throws {
        let (app, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let now = ISO8601DateFormatter().date(from: "2026-10-15T15:00:00+03:00")!
        let service = AppQuranService(session: app, clock: { now })
        let empty = try await service.load()
        XCTAssertEqual(empty.history.weekSummary.first, "تظهر ملامح الأسبوع بعد أول جلسة مسجّلة")
        let context = ModelContext(app.container), catalog = try QuranResources.catalog()
        func append(_ kind: String, page: Int, day: String, gradeValue: String?) {
            let row = HifzSession(); row.kind = kind; row.pages = [page]; row.dayKey = day
            row.fromAyah = catalog.ayahs(on: page).first!.id; row.toAyah = catalog.ayahs(on: page).last!.id
            row.endedAt = try! GregorianDay(day).date(in: TimeZone(identifier: "Asia/Riyadh")!).addingTimeInterval(12 * 3600)
            context.insert(row)
            if let gradeValue {
                let grade = PageGrade(); grade.sessionID = row.id; grade.page = page; grade.grade = gradeValue; context.insert(grade)
            }
        }
        append("hifz", page: 1, day: "2026-10-03", gradeValue: nil)
        append("review", page: 3, day: "2026-10-04", gradeValue: "needs")
        append("review", page: 3, day: "2026-10-14", gradeValue: "mastered")
        append("review", page: 4, day: "2026-10-05", gradeValue: "mastered")
        append("review", page: 4, day: "2026-10-14", gradeValue: "needs")
        try context.save()

        let loaded = try await service.load()
        let summary = try XCTUnwrap(loaded.history.weekSummary.first)
        XCTAssertTrue(summary.contains("حفظت"), summary)
        XCTAssertTrue(summary.contains("راجعت"), summary)
        XCTAssertTrue(summary.contains("تحسّن تقييمك في وجه واحد"), summary)
        XCTAssertTrue(summary.contains("يمكن العودة إلى وجه واحد بهدوء"), summary)
    }
    func testMistakeFrequencyCopyStaysSpecificToTheAyahSpot() throws {
        let (_, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let today = try GregorianDay("2026-10-15")
        let recentID = UUID(uuidString: "00000000-0000-0000-0000-000000000031")!
        let secondRecentID = UUID(uuidString: "00000000-0000-0000-0000-000000000032")!
        let otherSpot = QuranMistakeKey(ayahID: 17, wordIndex: 1)
        let repeatedSpot = QuranMistakeKey(ayahID: 18, wordIndex: 2)
        let summaries = QuranMistakeEngine.summaries(seeds: [QuranMistakeSpotSeed(key: otherSpot, legacyHits: 3)], events: [
            QuranMistakeEvent(key: repeatedSpot, sessionID: recentID, at: Date(), kind: .mistake),
            QuranMistakeEvent(key: repeatedSpot, sessionID: secondRecentID, at: Date(), kind: .mistake),
        ], sessions: [
            QuranMistakeSession(id: recentID, dayKey: today.adding(days: -1)),
            QuranMistakeSession(id: secondRecentID, dayKey: today),
        ], throughDay: today)

        let repeated = try XCTUnwrap(summaries.first { $0.key == repeatedSpot })
        let other = try XCTUnwrap(summaries.first { $0.key == otherSpot })
        XCTAssertEqual(service.timesLabel(repeated), "خلال آخر أسبوعين: مرتين")
        XCTAssertEqual(service.timesLabel(other), "لا تعثّر مسجّل لهذا الموضع خلال آخر أسبوعين")
    }
    func testMethodsAndEmptyPartialExitPreserveFacts() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 149, unit: .ayah, amount: 1, rhythm: .light, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        _ = try await service.session(draftID: started.id, action: .changeMethod("link"))
        let linked = try await service.resume(draftID: started.id)
        XCTAssertNotNil(linked.coach?.referenceText)
        _ = try await service.session(draftID: started.id, action: .commitPartial)
        XCTAssertEqual(try ModelContext(app.container).fetchCount(FetchDescriptor<HifzSession>()), 0)
        let after = try await service.load(); XCTAssertNil(after.draft)
    }
    func testCoachKeepsItsOriginalIntensityWhenPlanChanges() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .ayah, amount: 7, rhythm: .light, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .ayah, amount: 7, rhythm: .intense, restDay: "none", missPolicy: "ask")))
        let resumed = try await AppQuranService(session: app).resume(draftID: started.id)
        XCTAssertEqual(resumed.coach?.target, 3)
        for _ in 0..<3 { _ = try await service.session(draftID: started.id, action: .advance) }
        let after = try await service.resume(draftID: started.id)
        XCTAssertEqual(after.stage, .lineStarts)
    }
    func testPastDayCoachOnlyAllowsSavingCompletedWorkOrDiscarding() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .ayah, amount: 7, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let started = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        let tomorrow = AppQuranService(session: app, clock: { service.clock().addingTimeInterval(86_400) })
        let resumed = try await tomorrow.resume(draftID: started.id)
        XCTAssertEqual(resumed.coach?.pastDay, true)
        do {
            _ = try await tomorrow.session(draftID: started.id, action: .advance)
            XCTFail("An old-day draft must not continue on another day")
        } catch { XCTAssertEqual(error as? DataError, .invalidValue("احفظ ما تمّ من الجلسة السابقة أو تجاهلها")) }
        _ = try await tomorrow.session(draftID: started.id, action: .commitPartial)
        XCTAssertEqual(try ModelContext(app.container).fetchCount(FetchDescriptor<HifzSession>()), 0)
        let after = try await tomorrow.load(); XCTAssertNil(after.draft)
    }
    func testReviewRevealsDoNotPenalizeAndPartialExitOnlyCommitsTheRatedPage() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await seedTwoPages(service)
        let review = AppQuranService(session: app, clock: service.clock)
        var state = try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        // With only two memorized pages, the old-test fallback selects page 1 last.
        XCTAssertEqual(state.coach?.pages, [2, 1])
        XCTAssertEqual(state.coach?.review, true)
        _ = try await review.session(draftID: state.id, action: .mistake(ayahID: 8, wordIndex: nil))
        for _ in 0..<5 {
            guard case .active(let next) = try await review.session(draftID: state.id, action: state.primaryAction) else { return XCTFail("Reveal must keep the draft") }
            state = next
        }
        XCTAssertEqual(try review.savedDraft(state.id).draft.mistakes.count, 1)
        XCTAssertEqual(state.primaryTitle, "قيّم هذا الوجه")
        guard case .active(let graded) = try await review.session(draftID: state.id, action: state.primaryAction) else { return XCTFail("Rate before moving") }
        XCTAssertEqual(graded.stage, .grading); XCTAssertEqual(graded.page?.page, 2)
        XCTAssertEqual(graded.grades.first?.grade, .good)
        _ = try await review.session(draftID: state.id, action: .grade(page: 2, grade: .needs))
        guard case .active(let second) = try await review.session(draftID: state.id, action: .advance) else { return XCTFail("Next page must stay active") }
        XCTAssertEqual(second.page?.page, 1); XCTAssertEqual(second.stage, .review)
        XCTAssertEqual(second.coach?.revealedAyahs, [])
        let resumed = try await AppQuranService(session: app, clock: review.clock).resume(draftID: state.id)
        XCTAssertEqual(resumed.page?.page, 1)
        _ = try await review.session(draftID: state.id, action: .commitPartial)
        let rows = try ModelContext(app.container).fetch(FetchDescriptor<HifzSession>()).filter { $0.kind == "review" }
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?.pages, [2])
        XCTAssertEqual(rows.first?.mistakes, 1)
        let coverage = try await review.load(); XCTAssertEqual(coverage.coverageFraction, 2.0 / 604)
    }
    /// «معي مصحفي» (owner, 4 Dec 2026): a slip is logged by ayah, with no word tapped on a page. Pressing the same ayah
    /// again adds nothing, the ayah is marked, and «سمّعت الوجه» (advance without reveals) grades the page from that one slip,
    /// as the reveal path above does.
    func testPaperAyahSlipIsStoredOnceMarkedAndGradesThePage() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await seedTwoPages(service)
        let review = AppQuranService(session: app, clock: service.clock)
        let state = try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(state.page?.page, 2)
        _ = try await review.session(draftID: state.id, action: .mistake(ayahID: 8, wordIndex: nil))
        guard case .active(let marked) = try await review.session(draftID: state.id, action: .mistake(ayahID: 8, wordIndex: nil)) else { return XCTFail("A slip keeps the draft") }
        XCTAssertEqual(try review.savedDraft(state.id).draft.mistakes.count, 1, "the same ayah counts once")
        XCTAssertEqual(marked.coach?.slipAyahs, [8])
        guard case .active(let graded) = try await review.session(draftID: state.id, action: .advance) else { return XCTFail("Recited page opens its grade") }
        XCTAssertEqual(graded.stage, .grading); XCTAssertEqual(graded.page?.page, 2)
        XCTAssertEqual(graded.grades.first?.grade, .good)
        _ = try await review.session(draftID: state.id, action: .commitPartial)
        let rows = try ModelContext(app.container).fetch(FetchDescriptor<HifzSession>()).filter { $0.kind == "review" }
        XCTAssertEqual(rows.first?.mistakes, 1)
        let events = try ModelContext(app.container).fetch(FetchDescriptor<MistakeEvent>()).filter { $0.deletedAt == nil && $0.kind == "mistake" }
        XCTAssertEqual(events.map(\.ayahId), [8]); XCTAssertEqual(events.map(\.wordIndex), [nil])
    }
    /// Owner 18 Dec 2026: a slip is logged on a word of the uncovered page while grading (where the reciter compares),
    /// the suggested grade follows it, and it can be taken back; a grade the reciter chose is never overwritten.
    func testSlipOnTheGradedPageMovesTheSuggestedGradeAndCanBeTakenBack() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await seedTwoPages(service)
        let review = AppQuranService(session: app, clock: service.clock)
        let state = try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(state.page?.page, 2)
        guard case .active(let grading) = try await review.session(draftID: state.id, action: .advance) else { return XCTFail("Recited page opens its grade") }
        XCTAssertEqual(grading.stage, .grading); XCTAssertEqual(grading.grades.first?.grade, .mastered)
        XCTAssertTrue(grading.coach?.caption.contains("بلا تعثّر") == true, grading.coach?.caption ?? "")
        guard case .active(let slipped) = try await review.session(draftID: state.id, action: .mistake(ayahID: 9, wordIndex: 1)) else { return XCTFail("A slip keeps the draft") }
        XCTAssertEqual(slipped.grades.first?.grade, .good, "the suggestion follows the slip")
        XCTAssertEqual(slipped.coach?.flaggedWords, [QuranUICoach.wordKey(9, 1)])
        XCTAssertTrue(slipped.coach?.caption.contains("تعثّرت مرة") == true, slipped.coach?.caption ?? "")
        guard case .active(let cleared) = try await review.session(draftID: state.id, action: .clearMistake(ayahID: 9, wordIndex: 1)) else { return XCTFail("Taking a slip back keeps the draft") }
        XCTAssertEqual(cleared.grades.first?.grade, .mastered)
        XCTAssertEqual(cleared.coach?.flaggedWords, [])
        XCTAssertTrue(try review.savedDraft(state.id).draft.mistakes.isEmpty)
        // A grade chosen by hand stays when a slip is added afterwards.
        _ = try await review.session(draftID: state.id, action: .grade(page: 2, grade: .needs))
        guard case .active(let kept) = try await review.session(draftID: state.id, action: .mistake(ayahID: 9, wordIndex: 2)) else { return XCTFail("A slip keeps the draft") }
        XCTAssertEqual(kept.grades.first?.grade, .needs)
        _ = try await review.session(draftID: state.id, action: .commitPartial)
        let events = try ModelContext(app.container).fetch(FetchDescriptor<MistakeEvent>()).filter { $0.deletedAt == nil && $0.kind == "mistake" }
        XCTAssertEqual(events.map(\.ayahId), [9]); XCTAssertEqual(events.map(\.wordIndex), [2])
    }
    func testKnownAyahSkipsToTheNextOneButNeverTheCoveredRecitation() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root); withExtendedLifetime(app) {} }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .page, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let start = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(start.stage, .repetition)
        let first = try service.savedDraft(start.id).draft.ayahID
        guard case .active(let skipped) = try await service.session(draftID: start.id, action: .skipAyah) else { return XCTFail("Skipping keeps the session") }
        XCTAssertEqual(skipped.stage, .repetition)
        XCTAssertEqual(try service.savedDraft(start.id).draft.ayahID, first + 1)
        var state = skipped
        for _ in 0..<10 where state.stage != .covered {
            guard case .active(let next) = try await service.session(draftID: start.id, action: .skipAyah) else { return XCTFail("Skipping keeps the session") }
            state = next
        }
        XCTAssertEqual(state.stage, .covered, "after the last ayah the page is recited covered")
        do { _ = try await service.session(draftID: start.id, action: .skipAyah); XCTFail("The covered recitation is not skipped") } catch {}
    }
    /// UI tests stop at the grade after read-then-grade → coach → «أكمل الآية»; the service path must reach a saved session.
    func testCompleteAyahAfterReadThenGradeCommits() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root); withExtendedLifetime(app) {} }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .page, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let start = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        for method in ["readGrade", "coach", "completeAyah"] {
            guard case .active = try await service.session(draftID: start.id, action: .changeMethod(method)) else { return XCTFail(method) }
        }
        var state = start
        for _ in 0..<40 where state.stage != .grading {
            guard case .active(let next) = try await service.session(draftID: start.id, action: .advance) else { return XCTFail("advance") }
            state = next
        }
        XCTAssertEqual(state.stage, .grading, state.primaryTitle)
        XCTAssertEqual(state.primaryTitle, "أنهِ وسجّل")
        guard case .completed = try await service.session(draftID: start.id, action: state.primaryAction) else { return XCTFail("the wird is saved") }
    }
    /// Owner, 19 Dec 2026: a drill names where the slip sits: the page's start, an ayah's opening or its end.
    func testDrillSpotsNameTheirPlace() throws {
        let catalog = try QuranResources.catalog()
        let last9 = try XCTUnwrap(catalog.ayah(id: 9)).wordTokens.count - 1
        XCTAssertEqual(AppQuranService.placeLabel(QuranMistakeKey(ayahID: 8, wordIndex: 0), catalog: catalog), "بداية الوجه")
        XCTAssertEqual(AppQuranService.placeLabel(QuranMistakeKey(ayahID: 8, wordIndex: nil), catalog: catalog), "بداية الوجه")
        XCTAssertEqual(AppQuranService.placeLabel(QuranMistakeKey(ayahID: 9, wordIndex: 0), catalog: catalog), "فتحة الآية")
        XCTAssertEqual(AppQuranService.placeLabel(QuranMistakeKey(ayahID: 9, wordIndex: last9), catalog: catalog), "خاتمة الآية")
        XCTAssertNil(AppQuranService.placeLabel(QuranMistakeKey(ayahID: 9, wordIndex: 1), catalog: catalog))
        XCTAssertNil(AppQuranService.placeLabel(QuranMistakeKey(ayahID: 9, wordIndex: nil), catalog: catalog))
    }
    private func seedTwoPages(_ service: AppQuranService) async throws {
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 1, unit: .page, amount: 2, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let start = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        _ = try await service.session(draftID: start.id, action: .changeMethod("completeAyah"))
        for page in 1...2 {
            try await learnPage(service, id: start.id)
            _ = try await service.session(draftID: start.id, action: .advance)
            if page == 1 { _ = try await service.session(draftID: start.id, action: .advance) }
        }
        _ = try await service.session(draftID: start.id, action: .commit)
    }
    func testReviewFullCommitWaitsForTheFinalPageRating() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await seedTwoPages(service)
        let review = AppQuranService(session: app, clock: service.clock)
        var state = try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        let sections = try review.savedDraft(state.id).reviewSections
        for page in [2, 1] {
            for _ in 0..<(page == 1 ? 7 : 5) {
                guard case .active(let next) = try await review.session(draftID: state.id, action: state.primaryAction) else { return XCTFail("Reveal must stay active") }; state = next
            }
            guard case .active(let graded) = try await review.session(draftID: state.id, action: state.primaryAction) else { return XCTFail("Grade must stay active") }; state = graded
            XCTAssertEqual(state.stage, .grading)
            if page == 2 {
                XCTAssertEqual(state.primaryTitle, "تابع")
                guard case .active(let next) = try await review.session(draftID: state.id, action: state.primaryAction) else { return XCTFail("Page one cannot complete the session") }; state = next
            }
        }
        XCTAssertEqual(state.primaryTitle, "أنهِ وسجّل")
        XCTAssertEqual(try review.savedDraft(state.id).reviewSections, sections)
        guard case .completed = try await review.session(draftID: state.id, action: state.primaryAction) else { return XCTFail("Final rating should commit") }
        let rows = try ModelContext(app.container).fetch(FetchDescriptor<HifzSession>()).filter { $0.kind == "review" }
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows.first?.pages, [1, 2]); XCTAssertEqual(rows.first?.mistakes, 0)
    }
    func testReviewedPartialFaceDoesNotReappearInTodaysQueueOrCompleteCoverage() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await service.perform(.savePlan(QuranUIPlanInput(startAyah: 149, unit: .ayah, amount: 1, rhythm: .balanced, restDay: "none", missPolicy: "ask")))
        let start = try await service.start(kind: .hifz, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        _ = try await service.session(draftID: start.id, action: .changeMethod("completeAyah"))
        try await learnPage(service, id: start.id)
        _ = try await service.session(draftID: start.id, action: .advance)
        _ = try await service.session(draftID: start.id, action: .commit)
        let review = try await service.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(review.coach?.plannedAyahs, [149])
        _ = try await service.session(draftID: review.id, action: review.primaryAction)
        _ = try await service.session(draftID: review.id, action: .advance)
        _ = try await service.session(draftID: review.id, action: .commit)
        let result = try await service.load()
        XCTAssertFalse(result.steps.contains { $0.kind == .review && !$0.completed })
        XCTAssertEqual(result.coverageFraction, 0)
        XCTAssertEqual(try ModelContext(app.container).fetch(FetchDescriptor<HifzSession>()).filter { $0.kind == "review" }.first?.pages, [22])
    }
    private func learnPage(_ service: AppQuranService, id: UUID) async throws {
        var state = try await service.resume(draftID: id)
        for _ in 0..<100 {
            if state.stage == .covered { return }
            guard case .active(let next) = try await service.session(draftID: id, action: .advance) else { XCTFail("Learning must not commit"); return }
            state = next
        }
        XCTFail("The page never reached blind recitation")
    }

    /// Owner, 19 Dec 2026: the Quran room sat on a spinner for minutes while the weekly backup copied the store at launch.
    /// A copy only reads, so the room reads with it; a restore still holds every read until it ends.
    func testRoomReadsWhileABackupCopiesButNotWhileTheStoreIsReplaced() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await seedTwoPages(service)
        let review = AppQuranService(session: app, clock: service.clock)
        var started: Task<QuranUISessionState, Error>?
        try await app.copyingBackup {
            try await app.quiesceWriters()
            XCTAssertFalse(app.storeReadsBlocked)
            XCTAssertFalse(app.roomReadBlocked)
            let state = try await review.load()
            XCTAssertFalse(state.steps.isEmpty, "the room shows today's path during the copy")
            // A session begun during the copy waits for it, then starts; it never fails with «busy».
            started = Task { try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil) }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(try review.snapshot().drafts.isEmpty, "nothing is written while the copy runs")
            app.resumeWriters()
        }
        let session = try await XCTUnwrap(started).value
        XCTAssertEqual(session.page?.page, 2)
        try await app.quiesceWriters()
        XCTAssertTrue(app.storeReadsBlocked)
        do { _ = try await review.load(); XCTFail("A restore must hold room reads.") }
        catch { XCTAssertEqual(error as? BackupOperationError, .busy) }
        app.resumeWriters()
        XCTAssertFalse(app.storeReadsBlocked)
    }
    /// Owner, 19 Dec 2026: «اكتفِ هنا» records the graded face only; the other face stays due and opens the next review.
    func testStoppingAReviewAfterOneFaceKeepsTheRestDue() async throws {
        let (app, service, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try await seedTwoPages(service)
        let review = AppQuranService(session: app, clock: service.clock)
        let state = try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(state.page?.page, 2)
        let before = try ModelContext(app.container).fetchCount(FetchDescriptor<PageGrade>())
        guard case .active(let grading) = try await review.session(draftID: state.id, action: .advance) else { return XCTFail("grading opens") }
        XCTAssertEqual(grading.grades.map(\.page), [2])
        _ = try await review.session(draftID: state.id, action: .commitPartial)
        let grades = try ModelContext(app.container).fetch(FetchDescriptor<PageGrade>())
        XCTAssertEqual(grades.count - before, 1, "only the graded face is recorded")
        let again = try await review.start(kind: .review, stepID: nil, range: nil, rakaat: nil, spotID: nil)
        XCTAssertEqual(again.page?.page, 1, "the face not reviewed is still due")
    }
}
