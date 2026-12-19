import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import MadarPrayer
import MadarQuran

extension AppQuranService {
    func discardUnreadableDrafts() async throws {
        try await command("quran.discardUnreadableDrafts")
    }
    func savedDraft(_ id: UUID) throws -> QuranDraftPayload {
        let context = try repository().context
        guard let row = try context.fetch(FetchDescriptor<SessionDraft>()).first(where: { $0.id == id && $0.deletedAt == nil && $0.mergedInto == nil }) else { throw DataError.invalidValue("تعذّر العثور على المسودة") }
        var value = try JSONDecoder().decode(QuranDraftPayload.self, from: row.provisionalJSON)
        if value.method == "readGrade", value.readGradeRating == nil {
            // Build 60 prefilled both arrays when reading began. Retain the page and
            // selected grade, but let an explicit finish record completion.
            value.readGradeRating = value.draft.grades.first?.rating ?? .good
            value.draft.grades = []
            value.draft.blindPassedAyahs = []
        }
        return value
    }
    func save(_ value: QuranDraftPayload) async throws {
        try await command("quran.saveDraft", ["draft": .string(JSONEncoder().encode(value).base64EncodedString())])
    }
    func start(kind: QuranUIKind, stepID: String?, range: QuranUIRange?, rakaat: Int?, spotID: String?) async throws -> QuranUISessionState {
        await app.waitOutBackupCopy()
        let snapshot = try snapshot(), catalog = try QuranResources.catalog()
        guard snapshot.drafts.isEmpty else { throw DataError.invalidValue("تابع المسودة الحالية أو تجاهلها أولًا") }
        var portions: [QuranAyahRange] = []
        let storedKind: QuranSessionKind
        var drillKey: QuranMistakeKey?
        var nightKey: GregorianDay?
        var bridgeAyahs: [Int] = []
        var reviewSections: [QuranReviewSection]?
        switch kind {
        case .hifz, .bridge:
            guard let portion = kind == .bridge ? snapshot.hifz?.bridge : snapshot.hifz?.portion else { throw DataError.invalidValue("لا يوجد ورد جديد الآن") }
            if kind == .bridge, let wird = snapshot.hifz?.portion {
                bridgeAyahs = Array(portion.first...portion.last)
                portions = [wird]
            } else {
                bridgeAyahs = snapshot.hifz?.bridge.map { Array($0.first...$0.last) } ?? []
                portions = [portion]
            }
            storedKind = .hifz
        case .review:
            try await command("quran.freezeTest")
            let fresh = try self.snapshot()
            let recent = Set(fresh.recentPages)
            let sections = QuranReviewSection.make(regular: fresh.review.regularPages, recent: recent,
                partialRecent: fresh.partialRecent.map(\.page), tests: fresh.review.testPages)
            reviewSections = sections
            let partialByPage = Dictionary(uniqueKeysWithValues: fresh.partialRecent.map { ($0.page, $0.memorizedRanges) })
            for page in sections.flatMap(\.pages) {
                if let ranges = partialByPage[page] { portions += ranges; continue }
                let ids = catalog.ayahs(on: page).map(\.id)
                guard let first = ids.min(), let last = ids.max() else { continue }
                portions.append(try QuranAyahRange(first: first, last: last))
            }
            storedKind = .review
        case .free:
            guard let range, (1...604).contains(range.fromPage), (range.fromPage...604).contains(range.toPage),
                  let first = catalog.ayahs(on: range.fromPage).first?.id, let last = catalog.ayahs(on: range.toPage).last?.id else { throw QuranPlanError.invalidPages }
            portions = [try QuranAyahRange(first: first, last: last)]; storedKind = .free
        case .qiyam:
            let assignment = try QuranQiyamEngine.assignment(rakats: rakaat ?? 2, pages: snapshot.pages)
            for page in assignment.pagesToRecord {
                guard let first = catalog.ayahs(on: page).first?.id, let last = catalog.ayahs(on: page).last?.id else { continue }
                portions.append(try QuranAyahRange(first: first, last: last))
            }
            nightKey = try PrayerRepository(context: repository().context).defaultNight(at: clock()); storedKind = .qiyam
        case .drill:
            // §7.4 order and the shared 3/5/8 allowance: today's spots first, then «أخطائي».
            let queue = snapshot.drillBoard.todayQueue + snapshot.drillBoard.mineQueue
            let spot = queue.first { spotID == nil || Self.spotID($0.key) == spotID }
            guard let spot else { throw DataError.invalidValue("لا يوجد موضع تدريب") }
            drillKey = spot.key
            portions = [try QuranAyahRange(first: spot.key.ayahID, last: spot.key.ayahID)]; storedKind = .drill
        }
        guard let first = portions.first, let firstPage = catalog.ayah(id: first.first)?.page else { throw DataError.invalidValue("لا يوجد مقطع لهذه الجلسة") }
        var draft = QuranSessionDraft(planID: snapshot.plan?.plan.id, kind: storedKind, storedDay: snapshot.day,
            startedAt: clock(), portions: portions, page: firstPage, ayahID: first.first)
        if storedKind != .hifz { draft.coachStage = .blindRecitation }
        var value = QuranDraftPayload(draft: draft, method: storedKind == .hifz ? "coach" : "continuous", nightKey: nightKey, rakats: rakaat, drillKey: drillKey, testPages: storedKind == .review ? snapshot.review.testPages : [])
        if storedKind == .hifz { value.coach = QuranCoachProgress(bridgeAyahs: bridgeAyahs, intensity: snapshot.plan?.plan.intensity ?? .balanced) }
        value.reviewSections = reviewSections
        if storedKind == .qiyam { value.qiyamRakahIndex = 0 }
        try await save(value)
        return try await sessionState(value)
    }
    func resume(draftID: UUID) async throws -> QuranUISessionState { try await sessionState(savedDraft(draftID)) }
    func session(draftID: UUID, action: QuranUISessionAction) async throws -> QuranUISessionResult {
        await app.waitOutBackupCopy()
        var value = try savedDraft(draftID), draft = value.draft
        let catalog = try QuranResources.catalog()
        scopedSnapshot = nil
        scopedSnapshot = try snapshot()
        defer { scopedSnapshot = nil }
        if draft.storedDay.date != (try snapshot().day.date) {
            switch action {
            case .commitPartial, .discard, .saveProgress: break
            case .advance, .grade, .commit:
                guard value.method == "readGrade" else { throw DataError.invalidValue("احفظ ما تمّ من الجلسة السابقة أو تجاهلها") }
            default: throw DataError.invalidValue("احفظ ما تمّ من الجلسة السابقة أو تجاهلها")
            }
        }
        let planned = Set(draft.portions.flatMap { Array($0.first...$0.last) })
        switch action {
        case .discard:
            try await command("quran.discardDraft", ["draftID": .string(draftID.uuidString)]); return .discarded
        case .commit, .commitPartial:
            guard value.coach?.bridgePending != true else {
                throw DataError.invalidValue("أكمل ربط ورد أمس قبل تقييم ورد اليوم أو تسجيله")
            }
            if value.method == "readGrade" {
                guard case .commit = action, draft.page == (try readGradePages(draft, catalog: catalog)).last else {
                    throw DataError.invalidValue("أكمل قراءة الورد قبل تسجيله")
                }
                try await save(value)
            }
            if case .commitPartial = action, draft.grades.isEmpty, draft.blindPassedAyahs.isEmpty, draft.kind != .drill {
                let hasMistakes = draft.mistakes.contains { $0.kind == .mistake }
                guard draft.kind == .free, hasMistakes else {
                    if hasMistakes {
                        throw DataError.invalidValue("لا يوجد ما يمكن تسجيله بعد؛ سهواتك باقية في المسودة. سجّل وجهًا أو اجتز آيةً بالتسميع المستور أولًا.")
                    }
                    try await command("quran.discardDraft", ["draftID": .string(draftID.uuidString)])
                    return .discarded
                }
            }
            let wasKhatm: Bool
            if draft.kind == .hifz { wasKhatm = try snapshot().coverage.isKhatm } else { wasKhatm = false }
            var payload: [String: MadarCore.JSONValue] = ["draftID": .string(draftID.uuidString)]
            if draft.kind == .qiyam, case .commitPartial = action { payload["partial"] = .bool(true) }
            try await command("quran.commitSession", payload)
            let state = try await load()
            let reachedKhatm: Bool
            if draft.kind == .hifz, !wasKhatm { reachedKhatm = try snapshot().coverage.isKhatm } else { reachedKhatm = false }
            return .completed(summary: state.summary, reachedKhatm: reachedKhatm)
        case .saveProgress: break
        case .changeMethod(let method):
            guard draft.kind == .hifz ? (QuranLearningMethod(rawValue: method) != nil || method == "readGrade") : method == "continuous" else { throw DataError.invalidValue("هذه الطريقة غير متاحة للجلسة") }
            if method == "link", draft.page == 1 { throw QuranPlanError.invalidPages }
            if method == "next", draft.ayahID == 1 { throw QuranPlanError.invalidSession }
            let wasReadGrade = value.method == "readGrade"
            value.method = method
            if method == "readGrade" {
                if !wasReadGrade {
                    value.readGradeRating = .good
                    if let first = draft.portions.first, let page = catalog.ayah(id: first.first)?.page {
                        draft.page = page; draft.ayahID = first.first
                    }
                }
                draft.coachStage = .rating; value.revealedAyahs = []
                if var coach = value.coach { coach.repetitions = 0; value.coach = coach }
            } else if wasReadGrade {
                value.readGradeRating = nil
                draft.coachStage = .repetition; value.revealedAyahs = []
                if let first = planned.sorted().first(where: { !draft.blindPassedAyahs.contains($0) }),
                   let page = catalog.ayah(id: first)?.page {
                    draft.page = page; draft.ayahID = first
                }
                let pendingBridge = value.coach?.bridgePending == true ? value.coach?.bridgeAyahs ?? [] : []
                value.coach = QuranCoachProgress(bridgeAyahs: pendingBridge, intensity: try snapshot().plan?.plan.intensity ?? .balanced)
            }
            if value.coach != nil, [.repetition, .lineStarts, .promptedRecall].contains(draft.coachStage) {
                value.coach?.repetitions = 0; draft.coachStage = .repetition; value.revealedAyahs = []
            }
        case .reveal(let ayah, let word), .mistake(let ayah, let word):
            guard planned.contains(ayah), let record = catalog.ayah(id: ayah), word.map({ record.wordTokens.indices.contains($0) }) ?? true else { throw QuranPlanError.invalidSession }
            if case .reveal = action {
                if value.revealedAyahs?.contains(ayah) == true { return .active(try await sessionState(value)) }
                value.revealedAyahs = (value.revealedAyahs ?? []).union([ayah])
                if draft.coachStage != .blindRecitation { value.coach?.learningHints += 1 }
            }
            // Coach learning reveals stay hints. Only blind recitation records a slip.
            let explicitMistake: Bool = if case .mistake = action { true } else { false }
            // A slip is recorded once per session: pressing the same word, or the same ayah in «معي مصحفي», again adds nothing.
            if explicitMistake, draft.mistakes.contains(where: { $0.kind == .mistake && $0.key == QuranMistakeKey(ayahID: ayah, wordIndex: word) }) {
                return .active(try await sessionState(value))
            }
            // Owner 18 Dec 2026: a slip is also logged on the uncovered page while grading, where the reciter compares.
            let logs = draft.coachStage == .blindRecitation ? (draft.kind == .hifz || explicitMistake) : (explicitMistake && draft.coachStage == .rating && value.method != "readGrade")
            if logs {
                let coverage = try snapshot().coverage
                if draft.kind != .free || coverage.completedPages.contains(draft.page) {
                    try rescoringGrade(&draft, planned: planned, catalog: catalog) {
                        $0.mistakes.append(QuranDraftMistake(key: QuranMistakeKey(ayahID: ayah, wordIndex: word), at: clock(), kind: .mistake))
                    }
                }
            }
        case .clearMistake(let ayah, let word):
            guard planned.contains(ayah) else { throw QuranPlanError.invalidSession }
            try rescoringGrade(&draft, planned: planned, catalog: catalog) {
                $0.mistakes.removeAll { $0.kind == .mistake && $0.key == QuranMistakeKey(ayahID: ayah, wordIndex: word) }
            }
        case .skipAyah:
            guard draft.kind == .hifz, var coach = value.coach, !coach.bridgePending,
                  [.repetition, .lineStarts, .promptedRecall].contains(draft.coachStage) else { throw QuranPlanError.invalidSession }
            let pageAyahs = catalog.ayahs(on: draft.page).map(\.id).filter { planned.contains($0) }
            coach.skipAyah(stage: &draft.coachStage, ayahID: &draft.ayahID, pageAyahs: pageAyahs)
            value.coach = coach; value.revealedAyahs = []
        case .addRepetition:
            guard draft.kind == .hifz, var coach = value.coach, !coach.bridgePending, draft.coachStage == .repetition else { throw QuranPlanError.invalidSession }
            coach.addRepetition(stage: draft.coachStage)
            value.coach = coach
        case .chooseAnswer(let answer):
            guard draft.kind == .drill, ["pass", "fail"].contains(answer) else { throw QuranPlanError.invalidSession }
            // One result per drill session: a second tap replaces the first, it never counts as a second success.
            draft.mistakes.removeAll { $0.kind != .mistake }
            draft.mistakes.append(QuranDraftMistake(key: value.drillKey ?? QuranMistakeKey(ayahID: draft.ayahID, wordIndex: nil), at: clock(), kind: answer == "pass" ? .drillPass : .drillFail))
        case .grade(let page, let grade):
            guard value.coach?.bridgePending != true else {
                throw DataError.invalidValue("أكمل ربط ورد أمس قبل تقييم ورد اليوم")
            }
            guard let rating = QuranReviewRating(storedRaw: grade.rawValue),
                  try draft.portions.contains(where: { try QuranPortionEngine.pages(for: $0, catalog: catalog).contains { $0.page == page } }) else { throw QuranPlanError.invalidPages }
            if try draft.kind == .free && !snapshot().coverage.completedPages.contains(page) { throw DataError.invalidValue("هذا الوجه للقراءة فقط؛ لم يُحفظ بعد") }
            let isTest = value.testPages?.contains(page) == true && draft.kind == .review
            if value.method == "readGrade" {
                value.readGradeRating = rating
            } else {
                draft.grades.removeAll { $0.page == page }; draft.grades.append(QuranDraftGrade(page: page, rating: rating, isTest: isTest))
            }
        case .advance:
            if draft.kind == .qiyam {
                let pages = qiyamPages(draft, catalog: catalog), total = value.rakats ?? 2
                let index = value.qiyamRakahIndex ?? draft.grades.count
                guard index < total else { throw QuranPlanError.invalidSession }
                if pages.indices.contains(index), !draft.grades.contains(where: { $0.page == pages[index] }) {
                    draft.grades.append(QuranDraftGrade(page: pages[index], rating: .good))
                }
                value.qiyamRakahIndex = index + 1
                if index + 1 == total { draft.coachStage = .rating }
                else {
                    draft.coachStage = .blindRecitation
                    if pages.indices.contains(index + 1) { draft.page = pages[index + 1]; draft.ayahID = catalog.ayahs(on: draft.page).first!.id }
                }
            } else if draft.kind == .hifz, var coach = value.coach, coach.bridgePending {
                // The bridge is an unrecorded transition: finish its recitation before reading today's planned passage.
                coach.bridgePending = false; value.coach = coach; value.revealedAyahs = []
            } else if draft.kind == .hifz && value.method == "readGrade" {
                // Reading the passage page by page; the grade and «أنهِ وسجّل» wait on the last page.
                let pages = try readGradePages(draft, catalog: catalog)
                if let current = pages.firstIndex(of: draft.page), pages.indices.contains(current + 1) {
                    draft.page = pages[current + 1]
                    draft.ayahID = catalog.ayahs(on: draft.page).first(where: { planned.contains($0.id) })?.id ?? draft.ayahID
                }
                value.revealedAyahs = []
            } else if draft.kind == .hifz {
                if var coach = value.coach, coach.bridgePending {
                    coach.bridgePending = false; value.coach = coach; value.draft = draft
                    try await save(value); return .active(try await sessionState(value))
                }
                if var coach = value.coach, [.repetition, .lineStarts, .promptedRecall].contains(draft.coachStage) {
                    let pageAyahs = catalog.ayahs(on: draft.page).map(\.id).filter { planned.contains($0) }
                    coach.advanceLearning(stage: &draft.coachStage, ayahID: &draft.ayahID, pageAyahs: pageAyahs,
                        intensity: coach.intensity, method: QuranLearningMethod(rawValue: value.method) ?? .coach)
                    value.coach = coach
                } else {
                switch draft.coachStage {
                case .repetition: draft.coachStage = .lineStarts
                case .lineStarts: draft.coachStage = .promptedRecall
                case .promptedRecall: draft.coachStage = .blindRecitation
                case .blindRecitation:
                    let completed = Set(catalog.ayahs(on: draft.page).map(\.id)).intersection(planned)
                    draft.blindPassedAyahs.formUnion(completed)
                    draft.coachStage = .rating
                    for page in [draft.page] {
                        let ayahs = Set(catalog.ayahs(on: page).map(\.id)).intersection(planned)
                        let slips = draft.mistakes.filter { $0.kind == .mistake && ayahs.contains($0.key.ayahID) }.count
                        let rating = QuranMistakeEngine.gradeFromBlindSlips(slips, ayatCount: ayahs.count)
                        if !draft.grades.contains(where: { $0.page == page }) { draft.grades.append(QuranDraftGrade(page: page, rating: rating)) }
                    }
                case .rating:
                    let pages = Set(try draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }).sorted()
                    if let current = pages.firstIndex(of: draft.page), pages.indices.contains(current + 1) {
                        draft.page = pages[current + 1]
                        draft.ayahID = catalog.ayahs(on: draft.page).first(where: { planned.contains($0.id) })?.id ?? draft.ayahID
                        draft.coachStage = .repetition
                        value.coach?.repetitions = 0
                    }
                }
                }
                value.revealedAyahs = []
            } else if draft.kind == .review || draft.kind == .free {
                var seen = Set<Int>()
                let pages = try draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }.filter { seen.insert($0).inserted }
                if draft.coachStage == .blindRecitation {
                    let ayahs = Set(catalog.ayahs(on: draft.page).map(\.id)).intersection(planned)
                    let slips = draft.mistakes.filter { $0.kind == .mistake && ayahs.contains($0.key.ayahID) }.count
                    let canGrade = draft.kind != .free ? true : try snapshot().coverage.completedPages.contains(draft.page)
                    if canGrade && !draft.grades.contains(where: { $0.page == draft.page }) {
                        draft.grades.append(QuranDraftGrade(page: draft.page, rating: QuranMistakeEngine.gradeFromBlindSlips(slips, ayatCount: ayahs.count), isTest: value.testPages?.contains(draft.page) == true))
                    }
                    draft.coachStage = .rating
                    // Grading shows the page it grades: a whole-page check uncovers everything in the same save.
                    value.revealedAyahs = (value.revealedAyahs ?? []).union(ayahs)
                } else if let current = pages.firstIndex(of: draft.page), pages.indices.contains(current + 1) {
                    draft.page = pages[current + 1]
                    draft.ayahID = catalog.ayahs(on: draft.page).first(where: { planned.contains($0.id) })?.id ?? draft.ayahID
                    draft.coachStage = .blindRecitation; value.revealedAyahs = []
                }
            } else if draft.kind != .drill {
                let coverage = try snapshot().coverage
                let covered = Set(catalog.ayahs(on: draft.page).map(\.id)).intersection(planned).intersection(coverage.coveredAyahs)
                if !covered.isEmpty && (draft.kind != .free || coverage.completedPages.contains(draft.page)) && !draft.grades.contains(where: { $0.page == draft.page }) {
                    let slips = draft.mistakes.filter { $0.kind == .mistake && covered.contains($0.key.ayahID) }.count
                    let rating = draft.kind == .qiyam ? QuranReviewRating.good : QuranMistakeEngine.gradeFromBlindSlips(slips, ayatCount: covered.count)
                    draft.grades.append(QuranDraftGrade(page: draft.page, rating: rating, isTest: value.testPages?.contains(draft.page) == true))
                }
                var seen = Set<Int>()
                let pages = try draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }.filter { seen.insert($0).inserted }
                if let current = pages.firstIndex(of: draft.page), pages.indices.contains(current + 1) {
                    draft.page = pages[current + 1]; draft.ayahID = catalog.ayahs(on: draft.page).first?.id ?? draft.ayahID
                } else { draft.coachStage = .rating }
                value.revealedAyahs = []
            }
        }
        value.draft = draft; try await save(value)
        return .active(try await sessionState(value))
    }
    private func readGradePages(_ draft: QuranSessionDraft, catalog: QuranResourceCatalog) throws -> [Int] {
        var seen = Set<Int>()
        return try draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }.filter { seen.insert($0).inserted }
    }
    /// «أتممته كاملًا»: the learner already knows the wird. Every planned ayah counts as recited blind and every page of the
    /// draft's own portions takes the grade the learner just chose. A failure discards the draft so «ابدأ» is never blocked.
    func finishWhole(stepID: String?, range: QuranUIRange?, grade: QuranUIGrade) async throws -> QuranUISessionResult {
        let started = try await start(kind: .hifz, stepID: stepID, range: range, rakaat: nil, spotID: nil)
        do {
            var value = try savedDraft(started.id)
            let catalog = try QuranResources.catalog()
            guard let rating = QuranReviewRating(storedRaw: grade.rawValue) else { throw QuranPlanError.invalidPages }
            let planned = Set(value.draft.portions.flatMap { Array($0.first...$0.last) })
            let pages = try value.draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }
            value.draft.blindPassedAyahs.formUnion(planned)
            for page in Set(pages).sorted() where !value.draft.grades.contains(where: { $0.page == page }) {
                value.draft.grades.append(QuranDraftGrade(page: page, rating: rating))
            }
            if var coach = value.coach {
                // «أتممته كاملًا» applies to today's planned passage; the bridge remains reference-only.
                coach.bridgePending = false
                value.coach = coach
            }
            value.draft.coachStage = .rating
            try await save(value)
            return try await session(draftID: started.id, action: .commit)
        } catch {
            _ = try? await session(draftID: started.id, action: .discard)
            throw error
        }
    }
    /// Changes the session's slips and, while the current page is being graded, keeps its suggested grade in step:
    /// a grade the reciter left as suggested follows the new slip count; one they chose themselves is kept.
    private func rescoringGrade(_ draft: inout QuranSessionDraft, planned: Set<Int>, catalog: QuranResourceCatalog,
                                change: (inout QuranSessionDraft) -> Void) throws {
        let ayahs = Set(catalog.ayahs(on: draft.page).map(\.id)).intersection(planned)
        func suggestion(_ d: QuranSessionDraft) -> QuranReviewRating {
            QuranMistakeEngine.gradeFromBlindSlips(d.mistakes.filter { $0.kind == .mistake && ayahs.contains($0.key.ayahID) }.count, ayatCount: ayahs.count)
        }
        let before = suggestion(draft)
        change(&draft)
        guard draft.coachStage == .rating, let index = draft.grades.firstIndex(where: { $0.page == draft.page }),
              draft.grades[index].rating == before else { return }
        let old = draft.grades[index]
        draft.grades[index] = QuranDraftGrade(page: old.page, rating: suggestion(draft), isTest: old.isTest)
    }
    func sessionState(_ value: QuranDraftPayload) async throws -> QuranUISessionState {
        let draft = value.draft, catalog = try QuranResources.catalog()
        let ids = Set(draft.portions.flatMap { Array($0.first...$0.last) })
        let verses = catalog.ayahs(on: draft.page).filter { ids.contains($0.id) }.map { ayah in
            QuranUIVerse(id: ayah.id, title: ayah.surahNameArabic + " " + numerals.string(ayah.ayahNumber), text: draft.coachStage == .lineStarts ? (ayah.wordTokens.first?.text ?? "") : ayah.uthmaniText,
                hidden: (draft.coachStage == .blindRecitation || draft.coachStage == .promptedRecall) && !(value.revealedAyahs?.contains(ayah.id) ?? false), canReveal: draft.coachStage != .rating)
        }
        let bridgePending = value.coach?.bridgePending == true
        let stage: QuranUISessionStage
        if draft.kind == .hifz, bridgePending {
            stage = .repetition
        } else {
            stage = switch draft.kind {
            case .hifz: switch draft.coachStage { case .repetition: .repetition; case .lineStarts: .lineStarts; case .promptedRecall: .recall; case .blindRecitation: .covered; case .rating: .grading }
            case .drill: .drill
            case .qiyam: draft.coachStage == .rating ? .grading : .qiyam
            default: draft.coachStage == .rating ? .grading : .review
            }
        }
        var displayGrades = draft.grades.filter { $0.page == draft.page }
        let canGrade = draft.kind != .free ? true : try snapshot().coverage.completedPages.contains(draft.page)
        if bridgePending {
            displayGrades = []
        } else if let rating = value.readGradeRating, value.method == "readGrade" {
            displayGrades = [QuranDraftGrade(page: draft.page, rating: rating)]
        } else if displayGrades.isEmpty && draft.kind != .drill && canGrade {
            displayGrades = [QuranDraftGrade(page: draft.page, rating: draft.kind == .qiyam ? .good : .mastered)]
        }
        let grades = displayGrades.map { QuranUIPageGrade(page: $0.page, title: "الوجه " + numerals.string($0.page), grade: (QuranUIGrade(rawValue: $0.rating.storedRaw) ?? .good), explanation: "التقييم المقترح؛ يمكنك تغييره") }
        let hifzComplete = draft.kind == .hifz && ids.isSubset(of: draft.blindPassedAyahs)
        var orderedSeen = Set<Int>()
        let orderedPages = try draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }.filter { orderedSeen.insert($0).inserted }
        let finished: Bool
        if value.method == "readGrade" {
            finished = !bridgePending && draft.page == orderedPages.last
        } else {
            finished = draft.coachStage == .rating && (draft.kind != .hifz || hifzComplete)
                && (![.review, .free].contains(draft.kind) || draft.page == orderedPages.last)
                || draft.kind == .drill && !draft.mistakes.isEmpty
        }
        let readOnlyFinished = finished && draft.kind == .free && draft.grades.isEmpty
        var state = QuranUISessionState(id: draft.id, title: draft.kind == .hifz ? "الورد" : "المراجعة", segmentTitle: "الوجه " + numerals.string(draft.page), stage: stage,
            progress: ids.isEmpty ? 0 : Double(draft.blindPassedAyahs.count) / Double(ids.count), prompt: "أكمل ثم سجّل ما تمّ", verses: verses,
            page: try await page(draft.page), answers: draft.kind == .drill ? [QuranUIAnswer(id: "pass", text: "أتقنت الموضع"), QuranUIAnswer(id: "fail", text: "أحتاج تدريبًا")] : [],
            grades: grades, primaryTitle: readOnlyFinished ? "أغلق القراءة" : finished ? "أنهِ وسجّل" : "تابع", primaryAction: readOnlyFinished ? .discard : finished ? .commit : .advance,
            canAdvance: true, mistakeAyahID: draft.ayahID, method: value.method, availableMethods: [:], similar: nil, resourceError: nil)
        state.startedAt = draft.startedAt; state.numeralLocale = app.string("core.numerals") == "western" ? "ar_SA@numbers=latn" : "ar_SA@numbers=arab"
        if draft.kind == .drill, let card = try await drillCard(value, catalog: catalog) {
            state.title = "اختبار مواضع الخطأ"; state.drill = card
        }
        if let coach = value.coach, let record = catalog.ayah(id: draft.ayahID) {
            let target = QuranCoachProgress.repetitionTarget(coach.intensity) + coach.extraRepetitions
            let ayahNumber = numerals.string(record.ayahNumber)
            var pages = Set(try draft.portions.flatMap { try QuranPortionEngine.pages(for: $0, catalog: catalog).map(\.page) }).sorted()
            let isBridge = coach.bridgePending
            let todayRange = try QuranAyahRange(first: ids.min() ?? draft.ayahID, last: ids.max() ?? draft.ayahID)
            if isBridge, let first = coach.bridgeAyahs.min(), let last = coach.bridgeAyahs.max(),
               let bridgeRange = try? QuranAyahRange(first: first, last: last) {
                let bridgePages = try QuranPortionEngine.pages(for: bridgeRange, catalog: catalog).map(\.page)
                pages = bridgePages
                for pageNumber in bridgePages { state.bridgePages.append(try await page(pageNumber)) }
                state.page = state.bridgePages.first
                state.segmentTitle = MadarInlineText.joined([
                    "ربط ورد أمس: " + portionTitle(bridgeRange, catalog: catalog),
                    "ورد اليوم: " + portionTitle(todayRange, catalog: catalog),
                    value.method == "readGrade" ? "اقرأ ثم قيّم" : QuranLearningMethod(rawValue: value.method)?.title ?? "المدرّب الموجّه"
                ])
            } else {
                state.segmentTitle = MadarInlineText.joined([portionTitle(todayRange, catalog: catalog), value.method == "readGrade" ? "اقرأ ثم قيّم" : QuranLearningMethod(rawValue: value.method)?.title ?? "المدرّب الموجّه"])
            }
            state.title = isBridge ? "ورد أمس" : "ورد اليوم"
            let stageTitle: String
            if isBridge {
                stageTitle = "ربط ورد أمس"
            } else {
                stageTitle = switch draft.coachStage { case .repetition: "التكرار"; case .lineStarts: "أوائل الأسطر"; case .promptedRecall: "استرجاع بالتلقين"; case .blindRecitation: "تسميع مستور"; case .rating: "تقييمك" }
            }
            var caption: String = switch draft.coachStage {
            case .repetition: "كرّر الآية " + ayahNumber + " وهي أمامك"
            case .lineStarts: "استعن بأوائل الأسطر، واللمس يكشف التلقين"
            case .promptedRecall: "سمّع الآية من حفظك؛ التلقين هنا بلا خطأ"
            case .blindRecitation: "سمّع الورد مستورًا؛ اللمس يسجّل تعثّرًا"
            case .rating: "تقييم مقترح من تعثّرك؛ يمكنك تغييره"
            }
            if isBridge { caption = "اربط خاتمة المقطع السابق ببداية الورد الجديد، ثم ابدأ الحفظ" }
            else if draft.coachStage == .repetition {
                switch value.method {
                case "completeAyah": caption = "أكمل الآية من كلمتيها الأوليين؛ اللمس تلقين"
                case "next": caption = "ما الآية التي تلي هذا الموضع؟"
                case "gradual": caption = "أُخفي " + ["ربع الآية", "نصف الآية", "ثلاثة أرباع الآية", "الآية كلها"][min(3, coach.repetitions)] + "؛ اللمس تلقين"
                case "link": caption = "صل آخر سطر من الوجه السابق بأول هذا الوجه"
                default: break
                }
            }
            let reference: String?
            if isBridge {
                let previousTail = Array(coach.bridgeAyahs.sorted().suffix(2))
                let newHead = Array(ids.sorted().prefix(2))
                if let oldFirst = previousTail.first, let oldLast = previousTail.last,
                   let newFirst = newHead.first, let newLast = newHead.last,
                   let oldRange = try? QuranAyahRange(first: oldFirst, last: oldLast),
                   let newRange = try? QuranAyahRange(first: newFirst, last: newLast) {
                    if QuranMushafMode.isPaper(app) {
                        reference = "آخر ما حُفظ: " + portionTitle(oldRange, catalog: catalog)
                            + " ← أول الورد الجديد: " + portionTitle(newRange, catalog: catalog)
                    } else {
                        let oldTexts = previousTail.compactMap { catalog.ayah(id: $0)?.uthmaniText }.joined(separator: " ")
                        let newTexts = newHead.compactMap { catalog.ayah(id: $0)?.uthmaniText }.joined(separator: " ")
                        let oldLabel = previousTail.count == 1 ? "آخر آية من المقطع السابق" : "آخر آيتين من المقطع السابق"
                        let newLabel = newHead.count == 1 ? "أول آية من الورد الجديد" : "أول آيتين من الورد الجديد"
                        reference = oldLabel + ":\n" + oldTexts + "\n" + newLabel + ":\n" + newTexts
                    }
                } else { reference = nil }
            } else if value.method == "link", draft.page > 1 { reference = try await page(draft.page - 1).lines.last?.glyphs }
            else if value.method == "next", draft.ayahID > 1 { reference = catalog.ayah(id: draft.ayahID - 1)?.uthmaniText }
            else { reference = nil }
            state.coach = QuranUICoach(activeAyahID: draft.ayahID, activeAyahNumber: ayahNumber,
                plannedAyahs: isBridge ? Set(coach.bridgeAyahs) : ids, revealedAyahs: value.revealedAyahs ?? [],
                repetition: coach.repetitions, target: target, bridge: isBridge, method: value.method, stageTitle: stageTitle,
                pageProgress: "الوجه " + numerals.string((pages.firstIndex(of: state.page?.page ?? draft.page) ?? 0) + 1) + " من " + numerals.string(pages.count), caption: caption, pages: pages, referenceText: reference, pastDay: draft.storedDay.date != (try snapshot().day.date))
            if draft.kind == .hifz, state.coach?.pastDay == false {
                let snap = try snapshot()
                if let days = try? forecast(planInput(from: snap), snapshot: snap, resourceCatalog: catalog).skipDelayDays, days > 0 {
                    state.coach?.delayLine = "تأجيل ورد اليوم يؤخر الختمة " + arabicCount(days, ["يومًا", "يومين", "أيام", "يومًا"], numerals)
                }
            }
            state.availableMethods = Dictionary(uniqueKeysWithValues: QuranLearningMethod.allCases.filter { ($0 != .link || draft.page > 1) && ($0 != .next || draft.ayahID > 1) }.map { ($0.rawValue, $0.title) })
            if isBridge { state.primaryTitle = "ابدأ الورد" }
            else if !finished { state.primaryTitle = switch draft.coachStage {
            case .repetition: value.method == "coach" ? "كرّرتها " + numerals.string(coach.repetitions) + " من " + numerals.string(target) : "سمّعتها"
            case .lineStarts: "عرفت أوائل الأسطر"
            case .promptedRecall: "سمّعت الآية"
            case .blindRecitation: "سمّعت الورد"
            case .rating: "الوجه التالي"
            } }
            if value.method == "gradual", draft.coachStage == .repetition, coach.repetitions < 3 { state.primaryTitle = "أخفِ المزيد" }
        }
        if draft.kind == .review || draft.kind == .free {
            let sections = value.reviewSections ?? [QuranReviewSection(kind: .due, pages: orderedPages)]
            let sectionIndex = sections.firstIndex { $0.pages.contains(draft.page) } ?? 0
            let section = sections[sectionIndex]
            let currentAyahs = catalog.ayahs(on: draft.page).filter { ids.contains($0.id) }
            let revealed = value.revealedAyahs ?? []
            let next = currentAyahs.first { !revealed.contains($0.id) }
            let revealedCount = currentAyahs.filter { revealed.contains($0.id) }.count
            state.title = draft.kind == .free ? "مراجعة حرة" : "المراجعة: " + faceCount(orderedPages.count) + " في خطوة واحدة"
            let range = section.pages.first == section.pages.last ? numerals.string(section.pages.first ?? draft.page) : numerals.string(section.pages.first ?? draft.page) + "–" + numerals.string(section.pages.last ?? draft.page)
            state.segmentTitle = section.title + " " + range + "، الوجه " + numerals.string(draft.page)
            let record = try snapshot().pages.first { $0.page == draft.page }
            let far = record?.isFar == true, quick = canGrade && record.map { $0.grade == .mastered && !$0.isFar } == true
            let progressLine = "كشفت " + numerals.string(revealedCount) + " من " + numerals.string(currentAyahs.count)
            // Owner 18 Dec 2026: the caption says where a slip is logged and how many this face has.
            let pageIDs = Set(currentAyahs.map(\.id))
            let pageSlips = draft.mistakes.filter { $0.kind == .mistake && pageIDs.contains($0.key.ayahID) }.count
            let slipLine = pageSlips == 0 ? "بلا تعثّر" : pageSlips == 1 ? "تعثّرت مرة" : pageSlips == 2 ? "تعثّرت مرتين" : "تعثّرت " + numerals.string(pageSlips) + (pageSlips <= 10 ? " مرات" : " مرة")
            let caption = draft.kind == .free && !canGrade ? "قراءة فقط؛ هذا الوجه غير مكتمل في صدرك" : stage == .grading ? slipLine + "؛ اضغط كلمة أخطأت فيها لتسجّلها أو تلغيها"
                : revealedCount > 0 ? progressLine + "؛ اضغط كلمة أخطأت فيها" : quick ? "وجه متقن؛ سمّعه كله ثم اكشفه مرة واحدة" : far ? "وجه بعُد عهدك به؛ خذه آية آية" : "المس الآية لتكشفها كلمة كلمة، أو اسحب جانبًا لتكشفها كاملة"
            state.coach = QuranUICoach(activeAyahID: next?.id ?? currentAyahs.last?.id ?? draft.ayahID, activeAyahNumber: numerals.string(next?.ayahNumber ?? 0),
                plannedAyahs: ids, revealedAyahs: revealed, repetition: 0, target: 0, bridge: false, method: "continuous", stageTitle: stage == .grading ? "تقييمك" : "المراجعة المستورة",
                pageProgress: "المقطع " + numerals.string(sectionIndex + 1) + " من " + numerals.string(sections.count), caption: caption, pages: orderedPages, referenceText: nil,
                pastDay: draft.storedDay.date != (try snapshot().day.date), review: true, flaggedAyahs: Set(draft.mistakes.filter { $0.key.wordIndex == nil }.map { $0.key.ayahID }), quickCheck: quick, farPage: far, pageAyahs: currentAyahs.map(\.id))
            state.availableMethods = ["continuous": "سرد متصل"]
            if stage == .review {
                if let next { state.primaryTitle = "كشفت التالية"; state.primaryAction = .reveal(ayahID: next.id, wordIndex: nil) }
                else { state.primaryTitle = "قيّم هذا الوجه"; state.primaryAction = .advance }
            } else if !finished { state.primaryTitle = "تابع" }
        }
        if draft.kind == .qiyam {
            state.qiyam = try qiyamSession(value, catalog: catalog)
            state.title = "ورد القيام"
            state.grades = draft.grades.map { QuranUIPageGrade(page: $0.page, title: "الوجه " + numerals.string($0.page), grade: (QuranUIGrade(rawValue: $0.rating.storedRaw) ?? .good), explanation: "جيد مقترح؛ عدّل تقييمك") }
        }
        state.coach?.flaggedWords = Set(draft.mistakes.compactMap { mistake in mistake.key.wordIndex.map { QuranUICoach.wordKey(mistake.key.ayahID, $0) } })
        state.coach?.slipAyahs = Set(draft.mistakes.filter { $0.kind == .mistake && $0.key.wordIndex == nil }.map(\.key.ayahID))
        return state
    }
}
