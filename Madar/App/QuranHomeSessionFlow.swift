import Foundation
import SwiftUI
import MadarDesign
import MadarCore

/// The home needs a durable entry/exit flow. V02 owns the detailed coach's canonical visual acceptance.
struct QuranHomeSessionFlow: View {
    let service: AppQuranService
    // The presenting cover owns the launch value. The live session stays here so a late save cannot present it again.
    @State private var state: QuranUISessionState
    @State private var timedGoal: QuranTimedSessionGoal?
    let close: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var showExit = false
    @State private var busy = false
    @State private var queuedReveals: [Int] = []
    /// A slip long-pressed while another save is running waits its turn; it is never dropped.
    @State private var queuedMistakes: [QuranUISessionAction] = []
    /// AU-95: «أنهِ وسجّل» or «تجاهل» tapped while a reveal or grade is still saving runs once it lands, instead of
    /// closing the sheet and silently doing nothing.
    @State private var queuedFinish: QuranUISessionAction?
    @State private var finishing = false
    @State private var keepingDraft = false
    @State private var autoAdvance: UUID?
    @State private var error: String?
    @State private var showDayClose = false
    @State private var showKhatmaMoment = false
    @State private var nextStep: QuranUIStep?
    @State private var showContinuation = false
    @State private var celebrateOnStop = false
#if DEBUG
    @State private var injectedNextStepStartFailure = false
#endif
    /// «معي مصحفي» (owner, 4 Dec 2026): the session keeps its steps, timer and grades but shows no mushaf text.
    private var paper: Bool { QuranMushafMode.isPaper(service.app) }

    init(service: AppQuranService, state: QuranUISessionState, timedGoal: QuranTimedSessionGoal? = nil, khatmaPending: Bool = false, close: @escaping () -> Void) {
        self.service = service
        _state = State(initialValue: state)
        _timedGoal = State(initialValue: timedGoal)
        _celebrateOnStop = State(initialValue: khatmaPending)
        self.close = close
    }

    var body: some View {
        Group {
            if showDayClose {
                QuranDayCloseView(service: service, close: closeSession)
            } else if let qiyam = state.qiyam {
                QuranQiyamSessionView(state: state, qiyam: qiyam, busy: busy, action: perform, close: keepDraft)
            } else if state.drill != nil {
                QuranDrillView(service: service, initial: state, close: closeSession, paper: paper)
            } else if let coach = state.coach {
                QuranHifzCoachView(state: state, coach: coach, busy: busy, action: perform, close: keepDraft, timedGoal: timedGoal, paper: paper)
            } else { legacyBody }
        }
        .onAppear { QuranSessionActivity.begin(title: state.coach != nil ? "الحفظ" : state.drill != nil ? "مواضع الخطأ" : state.qiyam != nil ? "القيام" : "المراجعة", numerals: nil) }
        .onDisappear { QuranSessionActivity.end() }
        .alert("لم تكتمل العملية", isPresented: Binding(get: { error != nil }, set: { if !$0 { acknowledgeError() } })) { Button("تمّ", action: acknowledgeError) } message: { Text(error ?? "") }
        .confirmationDialog("انتهت هذه الخطوة", isPresented: $showContinuation, titleVisibility: .visible) {
            if let nextStep {
                Button("تابع " + nextStep.title, action: continueWithNextStep)
                    .accessibilityIdentifier("quran-continue-next-step")
            }
            Button("اكتفِ الآن", action: stopAfterStep)
                .accessibilityIdentifier("quran-stop-after-step")
        } message: {
            if let nextStep { Text("الخطوة التالية: " + nextStep.title) }
        }
        .onChange(of: showContinuation) { wasPresented, isPresented in
            guard wasPresented, !isPresented, nextStep != nil else { return }
            stopAfterStep()
        }
        .sheet(isPresented: $showKhatmaMoment) {
            QuranKhatmaMomentSheet(service: service, close: { showKhatmaMoment = false })
                .environment(\.roomTheme, theme)
                .environment(\.layoutDirection, .rightToLeft)
        }
        .disabled(keepingDraft)
        .onDisappear { autoAdvance = nil }
        .interactiveDismissDisabled()
    }
    private var legacyBody: some View {
        VStack(spacing: 18) {
            HStack { Text(state.title).font(MadarTypography.cardTitle()); Spacer(); Button("إغلاق", systemImage: "xmark") { showExit = true }.labelStyle(.iconOnly).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle).disabled(busy) }
            Text(state.segmentTitle).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
            Text(stageTitle).font(MadarTypography.section()).accessibilityIdentifier("quran-session-stage")
            ScrollView {
                VStack(spacing: 20) { ForEach(state.verses) { verse in
                    if verse.hidden {
                        Button("اكشف " + verse.title) { perform(.reveal(ayahID: verse.id, wordIndex: nil)) }
                            .font(MadarTypography.body()).frame(maxWidth: .infinity, minHeight: 50).background(theme.color("hifzTint"), in: .rect(cornerRadius: 14))
                    } else if paper { Text(verse.title).font(MadarTypography.body()).frame(maxWidth: .infinity, alignment: .leading) }
                    else if let name = state.page?.postScriptName { Text(verse.text).font(.custom(name, size: 23.3)).lineSpacing(14).frame(maxWidth: .infinity, alignment: .leading) }
                    else { Text("تعذّر تحميل هذا الوجه").font(MadarTypography.body()) }
                } }
            }
            if state.stage == .grading || state.stage == .review || state.stage == .qiyam {
                ForEach(state.grades) { grade in
                    Picker(grade.title, selection: Binding(get: { grade.grade }, set: { perform(.grade(page: grade.page, grade: $0)) })) {
                        ForEach(QuranUIGrade.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
            }
            ForEach(state.answers) { answer in Button { perform(.chooseAnswer(answer.id)) } label: { Text(answer.text).font(MadarTypography.body()).frame(minHeight: 44).contentShape(Rectangle()) } }
            Button(state.primaryTitle) { perform(state.primaryAction) }.buttonStyle(MadarPrimaryButton()).accessibilityIdentifier("quran-session-advance")
        }.padding(20).foregroundStyle(theme.ink).background(theme.background.ignoresSafeArea())
        .confirmationDialog("تخرج من الجلسة؟", isPresented: $showExit, titleVisibility: .visible) {
            Button("احتفظ بها كمسودة", action: keepDraft)
                .accessibilityIdentifier("quran-session-keep")
            Button("سجّل ما أنجزته") { perform(.commitPartial) }
            Button("احذف الجلسة", role: .destructive) { perform(.discard) }
            Button("تابع الجلسة", role: .cancel) { }
        } message: { Text("خطواتك محفوظة تلقائيًا كمسودة، لكنها لا تدخل في سجلّك حتى تسجّل ما أنجزته. يمكنك الاحتفاظ بها أو حذفها.") }
    }
    private var stageTitle: String {
        switch state.stage { case .repetition: "التكرار"; case .lineStarts: "أوائل الأسطر"; case .recall: "استرجاع بالتلقين"; case .covered: "تسميع مستور"; case .grading: "تقييمك"; default: "المراجعة" }
    }
    /// Owner 20 Oct: review had too many taps per page. In review only: the last uncovered ayah opens
    /// grading at once (the suggested grade is already chosen), and a grade moves on to the next page after
    /// a short beat; another grade in that beat replaces the pending move. Saving the session stays explicit.
    private func autoStep(after action: QuranUISessionAction, _ next: QuranUISessionState) {
        autoAdvance = nil
        guard !keepingDraft, next.coach?.review == true else { return }
        var delay: Double
        switch action {
        case .reveal where next.stage != .grading && queuedReveals.isEmpty:
            guard case .advance = next.primaryAction else { return }
            delay = 0.35
        case .grade where next.stage == .grading && next.primaryTitle == "تابع":
            delay = 0.7
        default: return
        }
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
           let raw = environment["MADAR_UI_QURAN_AUTO_ADVANCE_HOLD_MS"],
           let milliseconds = Int(raw), (1...10000).contains(milliseconds) {
            delay = max(delay, Double(milliseconds) / 1000)
        }
#endif
        let token = UUID()
        autoAdvance = token
        schedule(token, after: delay)
    }
    /// Only ayahs still covered on the page in front of the reader; anything else is stale.
    private func drainReveals() {
        if !queuedMistakes.isEmpty { perform(queuedMistakes.removeFirst()); return }
        if let finish = queuedFinish { queuedFinish = nil; queuedReveals = []; perform(finish); return }
        let open = (state.coach?.plannedAyahs ?? []).subtracting(state.coach?.revealedAyahs ?? [])
        queuedReveals.removeAll { !open.contains($0) }
        if state.stage != .grading, !queuedReveals.isEmpty {
            perform(.reveal(ayahID: queuedReveals.removeFirst(), wordIndex: nil))
        } else {
            queuedReveals = []
            if keepingDraft { closeSession() }
        }
    }
    private func keepDraft() {
        autoAdvance = nil
        queuedFinish = nil
        keepingDraft = true
        if !busy { drainReveals() }
    }
    private func closeSession() {
        autoAdvance = nil
        keepingDraft = false
        if celebrateOnStop {
            showDayClose = true
            showKhatmaMoment = true
            celebrateOnStop = false
            return
        }
        close()
    }
    private func acknowledgeError() {
        error = nil
        if showDayClose, celebrateOnStop {
            showKhatmaMoment = true
            celebrateOnStop = false
        }
    }
    private func stopAfterStep() {
        nextStep = nil
        showContinuation = false
        showDayClose = true
        if celebrateOnStop { showKhatmaMoment = true; celebrateOnStop = false }
    }
    private func continueWithNextStep() {
        guard let nextStep else { stopAfterStep(); return }
        self.nextStep = nil
        showContinuation = false
        timedGoal = nil
        busy = true
        Task {
            defer { busy = false }
            do {
#if DEBUG
                let environment = ProcessInfo.processInfo.environment
                if !injectedNextStepStartFailure,
                   environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
                   environment["MADAR_UI_QURAN_NEXT_STEP_START_FAILURE_ONCE"] == "1" {
                    injectedNextStepStartFailure = true
                    throw NSError(domain: "QuranNextStepTest", code: 1)
                }
#endif
                let started = try await service.start(kind: nextStep.kind, stepID: nextStep.id, range: nextStep.range, rakaat: nil, spotID: nil)
                if nextStep.kind == .hifz,
                   case .active(let readGrade) = try await service.session(draftID: started.id, action: .changeMethod("readGrade")) {
                    state = readGrade
                } else {
                    state = started
                }
            } catch {
                self.error = quranUserMessage(error)
                showDayClose = true
            }
        }
    }
    private func presentContinuation(reachedKhatm: Bool) async {
        celebrateOnStop = celebrateOnStop || reachedKhatm
        do {
            let room = try await service.load()
            if let step = room.steps.first(where: { $0.available && !$0.completed }) {
                nextStep = step
                showContinuation = true
            } else {
                showDayClose = true
                if celebrateOnStop { showKhatmaMoment = true; celebrateOnStop = false }
            }
        } catch {
            self.error = quranUserMessage(error)
            showDayClose = true
        }
    }
    private func schedule(_ token: UUID, after seconds: Double) {
        Task { try? await Task.sleep(for: .seconds(seconds)); guard autoAdvance == token else { return }
            // A save still running would drop the advance and leave the page waiting; try again shortly.
            if busy { schedule(token, after: 0.3) } else { autoAdvance = nil; perform(.advance) } }
    }
    private func perform(_ action: QuranUISessionAction) {
        // A finger dragged across the covered page reveals several ayahs in a row: queue them
        // instead of dropping the ones that arrive while the previous reveal is still saving.
        if busy {
            switch action {
            case .reveal(let ayah, nil) where !queuedReveals.contains(ayah): queuedReveals.append(ayah)
            case .mistake(let ayah, let word):
                let queued = queuedMistakes.contains { if case .mistake(ayah, word) = $0 { true } else { false } }
                if !queued { queuedMistakes.append(action) }
            case .clearMistake(let ayah, let word):
                // Marking and unmarking the same word while a save runs cancel out.
                if let index = queuedMistakes.firstIndex(where: { if case .mistake(ayah, word) = $0 { true } else { false } }) { queuedMistakes.remove(at: index) }
                else { queuedMistakes.append(action) }
            case .commit where !finishing, .commitPartial where !finishing, .discard where !finishing: queuedFinish = action
            default: break
            }
            return
        }
        busy = true
        switch action { case .commit, .commitPartial, .discard: finishing = true; default: break }
        switch action { case .reveal, .mistake, .clearMistake: break; default: queuedReveals = []; queuedMistakes = [] }
        Task { defer { busy = false; finishing = false; drainReveals() }; do { switch try await service.session(draftID: state.id, action: action) {
        case .active(let next): state = next; autoStep(after: action, next)
        case .completed(_, let reachedKhatm):
            queuedReveals = []; queuedMistakes = []; autoAdvance = nil
            if case .commit = action, state.coach?.pastDay != true {
                await presentContinuation(reachedKhatm: reachedKhatm)
            } else { closeSession() }
        case .discarded: queuedReveals = []; queuedMistakes = []; closeSession()
        } } catch {
            keepingDraft = false
            self.error = quranUserMessage(error)
        } }
    }
}

/// What the keepsake card shows, read from the Quran snapshot the moment already has access to; nothing is stored.
private struct QuranKhatmaCardFacts {
    let start: MadarDateLabels
    let end: MadarDateLabels
    let days: String
    let sessions: String?
}

struct QuranKhatmaMomentSheet: View {
    let service: AppQuranService
    let close: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var facts: QuranKhatmaCardFacts?
    @State private var shareImage: Image?
    @State private var revealed = false

    init(service: AppQuranService, close: @escaping () -> Void) {
        self.service = service
        self.close = close
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text("أتممت حفظ القرآن، تقبّل الله منك.")
                    .font(.custom("Amiri-Bold", size: 27, relativeTo: .title2))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("quran-khatma-moment-message")
                if let facts {
                    QuranKhatmaCard(facts: facts, theme: theme)
                        .scaleEffect(revealed || reduceMotion ? 1 : 0.94).opacity(revealed || reduceMotion ? 1 : 0)
                        .animation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.25), value: revealed)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("quran-khatma-card")
                    if let shareImage {
                        ShareLink(item: shareImage, preview: SharePreview("ختمة", image: shareImage)) {
                            Label("شارك البطاقة", systemImage: "square.and.arrow.up")
                                .font(.custom("thmanyahsans-Bold", size: 15, relativeTo: .body))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("quran-khatma-share")
                    }
                }
                doneButton
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 30)
        }
        .foregroundStyle(theme.ink)
        .background(theme.background.ignoresSafeArea())
        .presentationDetents(facts == nil && !dynamicType.isAccessibilitySize ? [.height(250), .large] : [.large])
        .presentationDragIndicator(.visible)
        .task { load() }
    }

    @MainActor private func load() {
        guard facts == nil, let value = try? service.snapshot(), let first = value.completedOn.values.min(), let last = value.completedOn.values.max() else { return }
        let app = service.app
        let span = MadarCalendarDays.distance(from: first, to: last) + 1
        let count = value.sessions.filter { $0.kind == .hifz }.count
        let loaded = QuranKhatmaCardFacts(
            start: app.dateLabels(first), end: app.dateLabels(last),
            days: "على مدى " + app.digits(span) + (span == 1 ? " يوم" : " يومًا"),
            sessions: count > 0 ? "عدد جلسات الحفظ: " + app.digits(count) : nil)
        facts = loaded
        let renderer = ImageRenderer(content: QuranKhatmaCard(facts: loaded, theme: theme).environment(\.layoutDirection, .rightToLeft).environment(\.roomTheme, theme))
        renderer.scale = displayScale
        renderer.isOpaque = true
        if let image = renderer.cgImage { shareImage = Image(decorative: image, scale: displayScale) }
        revealed = true
    }

    @ViewBuilder private var doneButton: some View {
        Button("تمّ", action: close)
            .font(.custom("thmanyahsans-Bold", size: 15, relativeTo: .body))
            .frame(maxWidth: .infinity, minHeight: 48)
            .buttonStyle(.glass)
            .accessibilityIdentifier("quran-khatma-moment-dismiss")
    }
}

/// The keepsake: the Quran room's paper, its gold completion seal and its Amiri/thmanyah type. Fixed size so the shared image is stable.
private struct QuranKhatmaCard: View {
    let facts: QuranKhatmaCardFacts
    let theme: RoomTheme

    var body: some View {
        VStack(spacing: 14) {
            QuranCompletionSeal().fill(theme.color("gold")).frame(width: 54, height: 54)
                .overlay { Image(systemName: "checkmark").font(.system(size: 24, weight: .bold)).foregroundStyle(theme.color("onGold")) }
            Text("ختمة").font(.custom("Amiri-Bold", size: 36)).foregroundStyle(theme.ink)
            HStack(alignment: .top, spacing: 12) {
                dateColumn("البداية", facts.start)
                Rectangle().fill(theme.secondaryInk.opacity(0.3)).frame(width: 1)
                dateColumn("الإتمام", facts.end)
            }.fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 4) {
                Text(facts.days).font(.custom("thmanyahsans-Bold", size: 15)).foregroundStyle(theme.ink)
                if let sessions = facts.sessions { Text(sessions).font(.custom("thmanyahsans-Regular", size: 13)).foregroundStyle(theme.secondaryInk) }
            }
            Text("تقبّل الله منك").font(.custom("Amiri-Regular", size: 17)).foregroundStyle(theme.secondaryInk)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 320)
        .background(theme.surface, in: .rect(cornerRadius: 24))
        .padding(12)
        .background(theme.background)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func dateColumn(_ title: String, _ labels: MadarDateLabels) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.custom("thmanyahsans-Regular", size: 12)).foregroundStyle(theme.secondaryInk)
            Text(labels.primary).font(.custom("thmanyahsans-Bold", size: 14)).foregroundStyle(theme.ink)
            Text(labels.secondary).font(.custom("thmanyahsans-Regular", size: 12)).foregroundStyle(theme.secondaryInk)
        }.frame(maxWidth: .infinity)
    }
}
