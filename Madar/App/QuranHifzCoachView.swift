import SwiftUI
import MadarDesign
import MadarQuran
import MadarCore
import MadarCommands

/// Temporary UI intent for a timed session; it is not persisted in the Quran model or plan.
struct QuranTimedSessionGoal: Equatable {
    let startedAt: Date
    let durationMinutes: Int
    /// Owner 19 Dec 2026 («مرونة في كل شيء»): a review can start with an amount in faces; once that many faces are graded the
    /// session offers to record them and stop, and the rest stays due. Zero minutes means no timer.
    var faces: Int? = nil

    var deadline: Date { startedAt.addingTimeInterval(TimeInterval(durationMinutes * 60)) }
}

struct QuranHifzCoachView: View {
    let state: QuranUISessionState
    let coach: QuranUICoach
    let busy: Bool
    let action: (QuranUISessionAction) -> Void
    let close: () -> Void
    let timedGoal: QuranTimedSessionGoal?
    /// «معي مصحفي» (owner, 4 Dec 2026): the page is in the reader's hands. The coach shows where to read, the step, a timer
    /// and the grades, and slips are logged by ayah number; no mushaf text is drawn.
    var paper = false
    @Environment(\.roomTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var gradePill
    @State private var sheet: CoachSheet?
    @State private var fullPage = false
    @State private var selectedBridgePage = 0
    private enum CoachSheet: String, Identifiable { case methods, exit, slips; var id: String { rawValue } }
    private var digits: MadarNumberFormatter { MadarNumberFormatter(style: state.numeralLocale.contains("latn") ? .western : .hindi) }
    private func font(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "thmanyahsans-Bold" : "thmanyahsans-Regular", size: size, relativeTo: .body)
    }
    private var displayedBridgePage: QuranUIPage? {
        guard coach.bridge, !state.bridgePages.isEmpty else { return nil }
        return state.bridgePages[min(selectedBridgePage, state.bridgePages.count - 1)]
    }
    private var pageProgressTitle: String {
        guard coach.bridge, state.bridgePages.count > 1 else { return coach.pageProgress }
        return "الوجه " + digits.string(selectedBridgePage + 1) + " من " + digits.string(state.bridgePages.count)
    }
    var body: some View {
        VStack(spacing: 0) {
            if !fullPage { header }
            if !fullPage && !paper && coach.bridge && state.bridgePages.count > 1 { bridgePageControls }
            if paper {
                paperPanel
            } else if let page = displayedBridgePage ?? state.page {
                QuranCoachPage(page: page, coach: coach, stage: state.stage, reveal: { action(.reveal(ayahID: $0, wordIndex: nil)) },
                    markWord: { ayah, word in
                        action(coach.flaggedWords.contains(QuranUICoach.wordKey(ayah, word)) ? .clearMistake(ayahID: ayah, wordIndex: word) : .mistake(ayahID: ayah, wordIndex: word))
                    }, peek: { ayah in
                        // Owner 19 Dec 2026: a peek is a forgotten opening, so it is caught on the ayah's first word (the page's start when
                        // the ayah opens the page), where the drill can ask about it.
                        if !coach.flaggedAyahs.contains(ayah), !coach.flaggedWords.contains(QuranUICoach.wordKey(ayah, 0)) { action(.mistake(ayahID: ayah, wordIndex: 0)) }
                    }, medinaStyle: true)
                    .allowsHitTesting(!fullPage).accessibilityHidden(fullPage)
                    .overlay {
                        if fullPage {
                            Button { fullPage = false } label: { Color.clear.contentShape(Rectangle()) }
                                .buttonStyle(.madarPlain).accessibilityLabel("إظهار أدوات الجلسة")
                                .accessibilityIdentifier("quran-session-show-tools")
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if !fullPage && (state.stage != .grading || coach.review) {
                        Text(coach.caption).font(font(12, bold: true)).multilineTextAlignment(.center)
                            .foregroundStyle(theme.onAccent).padding(.horizontal, 15).padding(.vertical, 10)
                            .background(theme.accent, in: Capsule()).padding(.horizontal, 22).offset(y: 8)
                            .accessibilityLabel(coach.stageTitle + "، " + coach.caption)
                            .accessibilityIdentifier("quran-session-stage")
                        }
                    }
            }
            if !fullPage {
                if state.stage == .grading {
                    if state.method == "readGrade", !coach.pastDay {
                        Button { action(.changeMethod("coach")) } label: {
                            Text("مدرّب آية بآية").font(font(12, bold: true)).foregroundStyle(theme.secondaryInk)
                                .frame(minHeight: 44).padding(.horizontal, 16).contentShape(Capsule())
                        }.buttonStyle(.madarPlain).disabled(busy).accessibilityIdentifier("quran-readgrade-to-coach")
                    }
                    if canStopReviewHere {
                        // Owner, 19 Dec 2026: a review is never all or nothing; stop after any graded face and the rest stays due.
                        Button { action(.commitPartial) } label: {
                            Text(stopHereTitle)
                                .font(font(amountMet ? 14 : 12, bold: true)).foregroundStyle(amountMet ? theme.onAccent : theme.secondaryInk)
                                .frame(minHeight: 44).padding(.horizontal, 16)
                                .background { if amountMet { Capsule().fill(theme.color("accent")) } }
                                .contentShape(Capsule()).padding(.top, amountMet ? 12 : 0)
                        }.buttonStyle(.madarPlain).disabled(busy).accessibilityIdentifier("quran-review-stop-here")
                    }
                    HStack(spacing: 8) {
                        VStack(spacing: 4) {
                            ForEach(state.grades) { grade in
                                HStack(spacing: 4) {
                                    if state.grades.count > 1 { Text(grade.title).font(font(11)) }
                                    ForEach(QuranUIGrade.allCases) { value in
                                        Button { action(.grade(page: grade.page, grade: value)) } label: {
                                            Text(value.title).font(font(11, bold: value == grade.grade))
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity, minHeight: 32)
                                                .foregroundStyle(value == grade.grade ? theme.onAccent : theme.ink)
                                                .background { ZStack { Capsule().fill(theme.surface); if value == grade.grade { Capsule().fill(theme.accent).matchedGeometryEffect(id: "grade-\(grade.page)", in: gradePill) } } }
                                                .frame(minHeight: 44).contentShape(Rectangle())
                                        }.buttonStyle(.madarPlain).accessibilityAddTraits(value == grade.grade ? .isSelected : [])
                                            .accessibilityIdentifier("quran-coach-grade-" + value.rawValue)
                                    }
                                }.animation(reduceMotion ? nil : .snappy(duration: 0.25), value: grade.grade)
                            }
                        }.sensoryFeedback(.selection, trigger: state.grades.map(\.grade)).accessibilityLabel(state.method == "readGrade" ? "تقييمك لهذا الورد" : "تقييمك لهذا الوجه")
                        Button { action(state.primaryAction) } label: {
                            Image(systemName: "arrow.left").font(.system(size: 16, weight: .semibold))
                                .frame(width: 44, height: 36).foregroundStyle(theme.onAccent)
                                .background(theme.accent, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityLabel(state.primaryTitle)
                            .accessibilityIdentifier("quran-session-advance")
                    }.padding(.horizontal, 14).padding(.bottom, 12).disabled(busy)
                } else if paper {
                    paperControls.padding(.top, 12).padding(.horizontal, 12).padding(.bottom, 10)
                } else {
                    VStack(spacing: 4) {
                        if canSkipAyah {
                            HStack(spacing: 4) {
                                // Owner, 19 Dec 2026: an ayah already known moves on in one tap instead of every repetition.
                                Button { action(.skipAyah) } label: {
                                    Label("أحفظها، التالية", systemImage: "forward.end").font(font(12, bold: true))
                                        .foregroundStyle(theme.secondaryInk).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Capsule())
                                }.buttonStyle(.madarPlain).disabled(busy).accessibilityIdentifier("quran-session-skip-ayah")
                                if canRepeatMore {
                                    // …and a hard one takes one more repetition, as many times as needed.
                                    Button { action(.addRepetition) } label: {
                                        Label("كرّر مرة زيادة", systemImage: "plus.circle").font(font(12, bold: true))
                                            .foregroundStyle(theme.secondaryInk).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Capsule())
                                    }.buttonStyle(.madarPlain).disabled(busy).accessibilityIdentifier("quran-session-repeat-more")
                                }
                            }
                        }
                        controls
                    }.padding(.top, canSkipAyah ? 2 : 12).padding(.horizontal, 12).padding(.bottom, 10)
                }
            }
        }
        .padding(.bottom, fullPage ? 14 : 0)
        .background(theme.color("mushafPaper").ignoresSafeArea()).foregroundStyle(theme.ink)
        .ignoresSafeArea(.container, edges: .bottom)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .onAppear { if coach.pastDay { sheet = .exit } }
        .onChange(of: state.bridgePages.map(\.page)) { _, _ in selectedBridgePage = 0 }
        .sheet(item: $sheet) { route in
            if route == .slips { slipsSheet } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(route == .methods ? (coach.review ? "طريقة المراجعة" : "طريقة الحفظ") : "الجلسة")
                        .font(.custom("Amiri-Bold", size: 25, relativeTo: .title2))
                    if route == .methods {
                        if coach.review {
                            if let start = state.startedAt {
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    let seconds = max(0, Int(prayerUITestClock(context.date).timeIntervalSince(start)))
                                    let digits = MadarNumberFormatter(style: state.numeralLocale.contains("latn") ? .western : .hindi)
                                    HStack { Text("مؤقّت المراجعة"); Spacer(); Text(digits.localized(String(format: "%02d:%02d", seconds / 60, seconds % 60))).monospacedDigit() }
                                }.font(font(18, bold: true)).accessibilityIdentifier("quran-review-timer")
                            }
                            Text("سرد متصل").font(font(16, bold: true))
                            Text("سمّع من حفظك ثم اكشف: كل لمسة على الآية تكشف كلمة، والسحبة الجانبية تكشف الآية كاملة. أمسك آية مستورة لتلمحها ما دام إصبعك عليها، ويُحسب ذلك تعثّرًا. بعد الكشف اضغط الكلمة التي أخطأت فيها لتسجيلها، واضغطها مرة أخرى لإلغائها. والتقييم لكل وجه يتبع تعثّرك.").font(font(14)).foregroundStyle(theme.secondaryInk)
                        }
                        ForEach(QuranLearningMethod.allCases.filter { state.availableMethods[$0.rawValue] != nil }, id: \.rawValue) { method in
                            Button {
                                sheet = nil; action(.changeMethod(method.rawValue))
                            } label: {
                                HStack { Text(method.title); Spacer(); if state.method == method.rawValue { Image(systemName: "checkmark") } }
                                    .font(font(14)).frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.madarPlain).accessibilityIdentifier("quran-method-" + method.rawValue)
                        }
                        Button { sheet = nil } label: { Text("تمّ").font(font(14, bold: true)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("quran-method-done")
                    } else {
                        Text(state.method == "readGrade" ? "موضعك محفوظ تلقائيًا. يمكنك متابعة القراءة من هذا الوجه." : coach.pastDay ? "هذه جلسة من يوم سابق. احتفظ بها كمسودة، أو سجّل ما تمّ بيومه، أو احذفها." : "خطواتك محفوظة تلقائيًا كمسودة. احتفظ بها للمتابعة لاحقًا، سجّل ما أنجزته، أو احذفها.")
                            .font(font(14)).foregroundStyle(theme.secondaryInk)
                        sheetButton("احتفظ بها كمسودة", id: "quran-session-keep") { close() }
                        if state.method != "readGrade" && !coach.bridge {
                            sheetButton("سجّل ما أنجزته", id: "quran-session-save-partial") { action(.commitPartial) }
                        }
                        if let line = coach.delayLine {
                            Text(line).font(font(12)).foregroundStyle(theme.secondaryInk)
                                .accessibilityIdentifier("quran-session-delay-line")
                        }
                        Text("«حذف الجلسة» لا يسجّل شيئًا مما أنجزته الآن.")
                            .font(font(12)).foregroundStyle(theme.secondaryInk)
                            .accessibilityIdentifier("quran-session-discard-explanation")
                        sheetButton("احذف الجلسة", id: "quran-session-discard") { action(.discard) }
                        if !coach.pastDay || state.method == "readGrade" {
                            sheetButton("تابع الجلسة", id: "quran-session-continue") { }
                        }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(theme.ink).presentationBackground(theme.background)
            .presentationDetents([.height(route == .methods ? 410 : 460), .large])
            .presentationDragIndicator(.visible).environment(\.layoutDirection, .rightToLeft)
            .interactiveDismissDisabled(coach.pastDay)
            }
        }
    }
    private func sheetButton(_ title: String, id: String, perform: @escaping () -> Void) -> some View {
        Button { sheet = nil; perform() } label: {
            Text(title).font(font(14, bold: true)).frame(maxWidth: .infinity, minHeight: 48)
                .background(theme.surface, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.madarPlain).accessibilityIdentifier(id)
    }
    private var header: some View {
        HStack(spacing: 10) {
            Button { sheet = .exit } label: {
                Image(systemName: "xmark").font(.system(size: 19, weight: .regular))
                    .frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
            }.buttonStyle(.madarPlain).disabled(busy).accessibilityLabel("إغلاق الجلسة").accessibilityIdentifier("quran-session-close")
            VStack(spacing: 4) {
                Text(sessionTitle).font(font(14, bold: true)).lineLimit(1).minimumScaleFactor(0.8)
                Text(pageProgressTitle + "، " + state.segmentTitle).font(font(11)).foregroundStyle(theme.secondaryInk)
                    .multilineTextAlignment(.center).lineLimit(2)
                if let timedGoal, timedGoal.durationMinutes > 0 { timedGoalStatus(timedGoal) }
                if let faces = timedGoal?.faces, coach.review { amountStatus(faces) }
                HStack(spacing: 3) {
                    ForEach(coach.pages, id: \.self) { page in
                        Capsule().fill((coach.pages.firstIndex(of: page) ?? 0) <= (coach.pages.firstIndex(of: displayedBridgePage?.page ?? state.page?.page ?? 0) ?? 0) ? theme.color(coach.review ? "review" : "hifz") : theme.color("track")).frame(height: 3)
                    }
                }.frame(maxWidth: 156)
            }.frame(maxWidth: .infinity)
            if paper {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            } else {
            Button { fullPage = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 15))
                    .frame(width: 44, height: 44)
            }.buttonStyle(.madarPlain).accessibilityLabel("عرض الوجه كاملًا")
                .accessibilityIdentifier("quran-session-full-page")
            }
        }.padding(.horizontal, 12).padding(.bottom, 10)
            .accessibilityElement(children: .contain)
    }
    private var canSkipAyah: Bool {
        !coach.review && !coach.bridge && state.method != "readGrade" && [.repetition, .lineStarts, .recall].contains(state.stage)
    }
    private var canRepeatMore: Bool {
        state.stage == .repetition && state.method == "coach" && !coach.bridge && coach.target > 0
            && coach.target < QuranCoachProgress.repetitionTarget(.intense) + QuranCoachProgress.maxExtraRepetitions
    }
    private var stopHereTitle: String {
        let n = state.grades.count
        return "اكتفِ هنا وسجّل " + (n == 1 ? "هذا الوجه" : n == 2 ? "الوجهين" : digits.string(n) + (n <= 10 ? " أوجه" : " وجهًا"))
    }
    /// The amount chosen before starting is graded: «اكتفِ هنا» becomes the main way out.
    /// A review started with a chosen amount names that amount, not the whole due set.
    private var sessionTitle: String {
        guard let faces = timedGoal?.faces, coach.review else { return state.title }
        return "المراجعة: " + QuranDayCloseCopy.faces(min(faces, max(1, coach.pages.count)), digits: digits) + " من " + QuranDayCloseCopy.faces(coach.pages.count, digits: digits)
    }
    private var amountMet: Bool { timedGoal?.faces.map { state.grades.count >= $0 } ?? false }
    private var canStopReviewHere: Bool {
        guard coach.review, !coach.pastDay, state.method != "readGrade", !state.grades.isEmpty,
              let page = state.page?.page, let last = coach.pages.last else { return false }
        return page != last
    }
    private var wholePageCheck: Bool {
        // Once the reader uncovers an ayah by hand, the page stays ayah by ayah.
        guard coach.review, coach.quickCheck, state.stage == .review, case .reveal = state.primaryAction else { return false }
        return !coach.pageAyahs.contains(where: coach.revealedAyahs.contains)
    }
    private var bridgePageControls: some View {
        HStack(spacing: 18) {
            Button {
                selectedBridgePage = max(0, selectedBridgePage - 1)
            } label: {
                Label("الوجه السابق", systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon).frame(minHeight: 44).contentShape(Capsule())
            }
            .buttonStyle(.madarPlain).disabled(selectedBridgePage == 0 || busy)
            .accessibilityIdentifier("quran-bridge-page-previous")
            Text("الوجه " + digits.string(selectedBridgePage + 1) + " من " + digits.string(state.bridgePages.count))
                .font(font(12, bold: true)).accessibilityIdentifier("quran-bridge-page-progress")
            Button {
                selectedBridgePage = min(state.bridgePages.count - 1, selectedBridgePage + 1)
            } label: {
                Label("الوجه التالي", systemImage: "chevron.left")
                    .labelStyle(.titleAndIcon).frame(minHeight: 44).contentShape(Capsule())
            }
            .buttonStyle(.madarPlain).disabled(selectedBridgePage + 1 >= state.bridgePages.count || busy)
            .accessibilityIdentifier("quran-bridge-page-next")
        }
        .font(font(12, bold: true)).accessibilityElement(children: .contain)
        .accessibilityIdentifier("quran-bridge-page-controls")
    }
    private func amountStatus(_ faces: Int) -> some View {
        let done = min(state.grades.count, faces)
        return Text(done >= faces ? "أتممت مقدارك؛ سجّل وأنهِ، أو أكمل إن شئت" : "مقدارك " + QuranDayCloseCopy.faces(faces, digits: digits) + "؛ قيّمت " + digits.string(done))
            .font(font(11, bold: true)).foregroundStyle(theme.color("reviewText"))
            .accessibilityIdentifier("quran-review-amount-status")
    }
    private func timedGoalStatus(_ goal: QuranTimedSessionGoal) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let secondsRemaining = max(0, Int(ceil(goal.deadline.timeIntervalSince(context.date))))
            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    Text("الورد كاملًا")
                    Spacer(minLength: 8)
                    Text(secondsRemaining == 0 ? "انتهى" : digits.localized(String(format: "%02d:%02d", secondsRemaining / 60, secondsRemaining % 60)))
                        .monospacedDigit()
                }
                if secondsRemaining == 0 {
                    Text("انتهى الوقت؛ أكمل أو أوقف الجلسة بنفسك")
                        .multilineTextAlignment(.center)
                }
            }
        }
        .font(font(11, bold: true))
        .foregroundStyle(theme.color("hifzText"))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quran-timed-session-goal")
    }
    private var controls: some View {
        HStack(spacing: 8) {
            Button { sheet = .methods } label: {
                HStack(spacing: 5) {
                    Image(systemName: coach.review ? "text.justify" : "star")
                    Text(state.availableMethods[state.method] ?? "المدرّب الموجّه").font(font(12, bold: true)).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Capsule())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("quran-session-method")
            Button {
                // A mastered page is checked whole: recite it, then one tap uncovers it and opens grading.
                action(wholePageCheck ? .advance : state.primaryAction)
            } label: {
                Text(wholePageCheck ? "سمّعته كاملًا" : state.primaryTitle).font(font(14, bold: true)).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.onAccent)
                    .background(theme.accent, in: Capsule())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("quran-session-advance")
            // Owner 18 Dec 2026: «تعثّرت» is taken back by a second tap.
            let slipped = coach.review && coach.flaggedAyahs.contains(coach.activeAyahID)
            Button {
                if !coach.review { action(.reveal(ayahID: coach.activeAyahID, wordIndex: nil)) }
                else { action(slipped ? .clearMistake(ayahID: coach.activeAyahID, wordIndex: nil) : .mistake(ayahID: coach.activeAyahID, wordIndex: nil)) }
            } label: {
                Image(systemName: coach.review ? (slipped ? "flag.fill" : "flag") : "chevron.forward.2").font(.system(size: 18)).frame(width: 48, height: 48)
                    .foregroundStyle(slipped ? theme.color("dueText") : theme.ink)
                    .background(slipped ? theme.color("due").opacity(0.16) : theme.color("track").opacity(0.4), in: Circle())
            }.buttonStyle(.madarPlain).accessibilityLabel(coach.review ? (slipped ? "ألغِ التعثّر" : "تعثّرت") : "تلقين الآية").accessibilityIdentifier("quran-session-hint")
                .sensoryFeedback(.impact(weight: .light), trigger: slipped)
                .disabled(coach.bridge || state.stage == .grading)
        }.padding(8).background(theme.surface, in: Capsule()).disabled(busy)
    }

    // MARK: «معي مصحفي»
    /// The session's ayahs on the page in hand (yesterday's ayahs while the bridge runs).
    private var paperAyahs: [Int] {
        if coach.bridge { return coach.plannedAyahs.sorted() }
        if let page = state.page?.page, let catalog = try? QuranResources.catalog() {
            let ids = catalog.ayahs(on: page).map(\.id).filter(coach.plannedAyahs.contains)
            if !ids.isEmpty { return ids }
        }
        return coach.pageAyahs.isEmpty ? coach.plannedAyahs.sorted() : coach.pageAyahs
    }
    private var paperFacts: QuranPassageFacts? {
        guard let first = paperAyahs.first, let last = paperAyahs.last, let range = try? QuranAyahRange(first: first, last: last) else { return nil }
        return QuranPaperCopy.facts(range)
    }
    private var readOnlyPage: Bool { coach.caption.hasPrefix("قراءة فقط") }
    /// Slips are recorded only while reciting covered (the service's rule): hifz «تسميع مستور» and review.
    private var canLogSlip: Bool { !coach.bridge && !readOnlyPage && (state.stage == .covered || state.stage == .review) }
    private var paperCaption: String {
        let ayah = coach.activeAyahNumber
        if coach.bridge { return "اربط خاتمة المقطع السابق ببداية الورد الجديد، ثم ابدأ الحفظ" }
        switch state.stage {
        case .repetition: return "افتح مصحفك على الآية " + ayah + " وكرّرها وهي أمامك"
        case .lineStarts: return "انظر في أوائل الأسطر من مصحفك، ثم سمّع الآية " + ayah
        case .recall: return "أغلق مصحفك وسمّع الآية " + ayah + "، وانظر فيه عند الحاجة"
        case .covered: return "أغلق مصحفك وسمّع الوجه كله، وسجّل كل تعثّر"
        case .review: return readOnlyPage ? coach.caption : "أغلق مصحفك وسمّع هذا الوجه، وسجّل كل تعثّر"
        case .grading: return state.method == "readGrade" ? "اقرأ الورد من مصحفك، ثم قيّم قراءتك" : "تقييم مقترح من تعثّرك؛ يمكنك تغييره"
        default: return coach.caption
        }
    }
    private var slippedNumbers: [Int] {
        guard let catalog = try? QuranResources.catalog() else { return [] }
        return paperAyahs.filter(coach.slipAyahs.contains).compactMap { catalog.ayah(id: $0)?.ayahNumber }
    }
    private var paperPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                QuranPaperCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(coach.bridge ? "ورد أمس من مصحفك" : "من مصحفك", systemImage: "book.closed")
                            .font(font(12, bold: true)).foregroundStyle(theme.secondaryInk)
                        if let facts = paperFacts { QuranPaperPassageView(facts: facts, digits: digits, nameSize: 24) }
                    }
                }
                .accessibilityElement(children: .contain).accessibilityIdentifier("quran-paper-session-card")
                if coach.bridge, let reference = coach.referenceText {
                    QuranPaperCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("اربط بين المقطعين").font(font(12, bold: true)).foregroundStyle(theme.secondaryInk)
                            Text(reference).font(font(14, bold: true)).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("quran-paper-bridge-link")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(coach.stageTitle).font(font(12, bold: true)).foregroundStyle(theme.color(coach.review ? "reviewText" : "hifzText"))
                    Text(paperCaption).font(quranSerif(22)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("quran-session-stage")
                }
                .accessibilityElement(children: .combine)
                if state.stage == .repetition, state.method == "coach", coach.target > 0, !coach.bridge {
                    HStack(spacing: 7) {
                        ForEach(0..<coach.target, id: \.self) { index in
                            Circle().fill(index < coach.repetition ? theme.color("hifz") : theme.color("track")).frame(width: 12, height: 12)
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy, value: coach.repetition)
                    .accessibilityElement().accessibilityLabel("كرّرتها " + digits.string(coach.repetition) + " من " + digits.string(coach.target))
                    .accessibilityIdentifier("quran-paper-repetitions")
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if let start = state.startedAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let seconds = max(0, Int(prayerUITestClock(context.date).timeIntervalSince(start)))
                            Label(digits.localized(String(format: "%02d:%02d", seconds / 60, seconds % 60)), systemImage: "timer").monospacedDigit()
                        }
                        .font(font(15, bold: true)).foregroundStyle(theme.secondaryInk)
                        .accessibilityLabel("مدة الجلسة").accessibilityIdentifier("quran-paper-timer")
                    }
                    Spacer(minLength: 0)
                    if !slippedNumbers.isEmpty {
                        Label("تعثّرت في " + (slippedNumbers.count == 1 ? "الآية " : "الآيات ") + slippedNumbers.map { digits.string($0) }.joined(separator: "، "), systemImage: "flag.fill")
                            .font(font(13, bold: true)).foregroundStyle(theme.color("dueText"))
                            .accessibilityIdentifier("quran-paper-slips")
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 20)
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .frame(maxHeight: .infinity)
    }
    private var paperControls: some View {
        HStack(spacing: 8) {
            if canLogSlip {
                Button { sheet = .slips } label: {
                    Label("تعثّرت", systemImage: "flag").font(font(13, bold: true))
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .background(theme.color("track").opacity(0.4), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.madarPlain).accessibilityHint("سجّل الآية التي تعثّرت فيها").accessibilityIdentifier("quran-paper-slip")
            }
            Button {
                // A covered review page is recited whole from memory; one tap opens its grade, suggested from the slips.
                action(state.stage == .review ? .advance : state.primaryAction)
            } label: {
                Text(state.stage == .review ? "سمّعت الوجه" : state.primaryTitle).font(font(14, bold: true)).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.onAccent)
                    .background(theme.accent, in: Capsule())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("quran-session-advance")
        }.padding(8).background(theme.surface, in: Capsule()).disabled(busy)
    }
    private var slipsSheet: some View {
        let catalog = try? QuranResources.catalog()
        let records = paperAyahs.compactMap { catalog?.ayah(id: $0) }
        var surahs: [Int] = []
        for record in records where surahs.last != record.surahID { surahs.append(record.surahID) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("أين تعثّرت؟").font(.custom("Amiri-Bold", size: 25, relativeTo: .title2))
                Text("اختر رقم الآية في الوجه الذي تسمّعه، واضغطه مرة أخرى لإلغائه.").font(font(14)).foregroundStyle(theme.secondaryInk)
                ForEach(surahs, id: \.self) { surah in
                    let group = records.filter { $0.surahID == surah }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("سورة " + (group.first?.surahNameArabic ?? "")).font(font(14, bold: true))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 8)], spacing: 8) {
                            ForEach(group, id: \.id) { record in
                                let marked = coach.slipAyahs.contains(record.id)
                                Button { action(marked ? .clearMistake(ayahID: record.id, wordIndex: nil) : .mistake(ayahID: record.id, wordIndex: nil)) } label: {
                                    HStack(spacing: 4) {
                                        if marked { Image(systemName: "flag.fill").font(.system(size: 11)) }
                                        Text(digits.string(record.ayahNumber)).font(font(16, bold: true))
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .foregroundStyle(marked ? theme.color("dueText") : theme.ink)
                                    .background(marked ? theme.color("dueTint") : theme.surface, in: .rect(cornerRadius: 14))
                                    .overlay { RoundedRectangle(cornerRadius: 14).stroke(marked ? theme.color("due") : theme.line, lineWidth: 1) }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.madarPlain).disabled(marked || busy)
                                .accessibilityLabel("الآية " + digits.string(record.ayahNumber) + (marked ? "، سُجّل التعثّر" : ""))
                                .accessibilityIdentifier("quran-paper-slip-\(record.id)")
                            }
                        }
                    }
                }
                sheetButton("تمّ", id: "quran-paper-slip-done") { }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: coach.slipAyahs)
        .foregroundStyle(theme.ink).presentationBackground(theme.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible).environment(\.layoutDirection, .rightToLeft)
    }
}
