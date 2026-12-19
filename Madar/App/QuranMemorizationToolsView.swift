import SwiftUI
import MadarDesign
import MadarQuran
import MadarCore
import MadarCommands

/// Owner, 17 Dec 2026: the repeat counter with its lock, and «المتشابهات» as an «أي آية هذه؟» quiz. Device-local state; no data model.
struct QuranMemorizationToolsView: View {
    let service: AppQuranService
    let close: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var tab = 2
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                QuranScreenHeader(title: "أدوات الحفظ", close: close)
                Picker("", selection: $tab) { Text("ملخّص").tag(2); Text("التسميع").tag(0); Text("التالية").tag(3); Text("الخطط").tag(4) }.pickerStyle(.segmented)
                switch tab {
                case 0: RepeatLockPanel(digits: service.numerals); MutashabihatQuizPanel()
                case 3: NextAyahQuizPanel()
                case 4: ReadyPlansPanel(digits: service.numerals)
                default: ToolsOverviewPanel(service: service)
                }
            }.padding(20)
        }.background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink)
    }
}

private struct RepeatLockPanel: View {
    let digits: MadarNumberFormatter
    @Environment(\.roomTheme) private var theme
    @State private var state = RepeatLockStore.load()
    var body: some View {
        QuranPaperCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(state.unlocked ? (state.unlockedByHand ? "فُتح القفل يدويًا" : "انفتح القفل: ثلاث تسميعات غيبًا بلا خطأ") : (state.stage == .sight ? "نظرًا: كرّر وأنت تنظر في المصحف" : "غيبًا: ثلاث مرات متتالية بلا خطأ"))
                    .font(quranFont(15, bold: true)).accessibilityIdentifier("quran-repeat-status")
                HStack(spacing: 18) {
                    VStack { Text(digits.string(state.sightCount)).font(quranSerif(40)); Text("نظرًا").font(quranFont(12)) }
                    VStack { Text(digits.string(RepeatLockState.cleanRecitationsToUnlock - state.remainingToUnlock)).font(quranSerif(40)).foregroundStyle(theme.color("hifzText"))
                        Text("غيبًا بلا خطأ").font(quranFont(12)) }
                }
                if !state.unlocked {
                    if state.stage == .sight {
                        button("كرّرتها", id: "quran-repeat-sight") { state.recite() }
                        button("انتقل إلى الغيب", id: "quran-repeat-heart") { state.startHeart() }
                    } else {
                        button("سمّعتها بلا خطأ", id: "quran-repeat-clean") { state.recite() }
                        button("أخطأت", id: "quran-repeat-mistake") { state.recite(mistake: true) }
                        button("عودة إلى النظر", id: "quran-repeat-back") { state.backToSight() }
                    }
                    Button("افتح القفل يدويًا") { state.unlockByHand(); save() }.font(quranFont(13)).frame(minHeight: 44).accessibilityIdentifier("quran-repeat-hand")
                }
                if state.sightCount > 0 || state.stage == .heart || state.unlocked { Button("ابدأ من جديد") { state.reset(); save() }.font(quranFont(13)).foregroundStyle(theme.secondaryInk).frame(minHeight: 44) }
            }
        }
    }
    private func button(_ title: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); save() } label: { Text(title).font(quranFont(16, bold: true)).frame(maxWidth: .infinity, minHeight: 48) }
            .buttonStyle(.borderedProminent).tint(theme.color("hifz")).accessibilityIdentifier(id)
    }
    private func save() { RepeatLockStore.save(state) }
}

enum RepeatLockStore {
    private static let key = "quran.repeatLock.v1"
    static func load() -> RepeatLockState {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(RepeatLockState.self, from: $0) } ?? RepeatLockState()
    }
    static func save(_ state: RepeatLockState) { UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: key) }
}

private struct MutashabihatQuizPanel: View {
    @Environment(\.roomTheme) private var theme
    private let catalog = MutashabihatCatalog.bundled()
    @State private var seed = Int.random(in: 0..<1000)
    @State private var chosen: MutashabihatGroup.Ref?
    private func ayah(_ ref: MutashabihatGroup.Ref) -> QuranAyahResourceRecord? {
        (try? QuranResources.catalog())?.ayahs.first { $0.surahID == ref.surah && $0.ayahNumber == ref.ayah }
    }
    var body: some View {
        if let q = catalog.question(seed: seed), let asked = ayah(q.asked) {
            QuranPaperCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("أي آية هذه؟").font(quranFont(13)).foregroundStyle(theme.secondaryInk)
                    Text(asked.wordTokens.prefix(6).map(\.text).joined(separator: " ") + " …").font(quranSerif(26)).accessibilityIdentifier("quran-similar-prompt")
                    ForEach(q.group.refs, id: \.self) { ref in
                        let label = ayah(ref).map { $0.surahNameArabic + " " + String($0.ayahNumber) } ?? ""
                        Button { chosen = ref } label: {
                            Text(label).font(quranFont(16)).frame(maxWidth: .infinity, minHeight: 48).background(
                                chosen == nil ? theme.surface : (ref == q.asked ? theme.color("hifzTint") : (ref == chosen ? theme.color("dueTint") : theme.surface)), in: .rect(cornerRadius: 14))
                        }.buttonStyle(.madarPlain).disabled(chosen != nil)
                    }
                    if chosen != nil {
                        Text(asked.uthmaniText).font(quranSerif(22))
                        Button("التالي") { chosen = nil; seed += 1 }.font(quranFont(16, bold: true)).frame(minHeight: 48).accessibilityIdentifier("quran-similar-next")
                    }
                }
            }
        } else {
            QuranPaperCard { Text("لا توجد مجموعات متشابهات في ملف البيانات الحالي.").font(quranFont(14)) }
        }
    }
}

private struct ToolsOverviewPanel: View {
    let service: AppQuranService
    @Environment(\.roomTheme) private var theme
    @AppStorage("quran.streak.hidden") private var hideStreak = false
    @AppStorage("quran.streak.grace") private var grace = true
    @State private var overview: QuranToolsOverview?
    @State private var failed = false
    @State private var randomPage: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let overview {
                if !hideStreak {
                    QuranPaperCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(overview.streak == 0 ? "ابدأ وردك اليوم" : "وردك متواصل " + service.numerals.string(overview.streak) + (overview.streak == 1 ? " يوم" : " أيام")).font(quranFont(18, bold: true))
                                .accessibilityIdentifier("quran-tools-streak")
                            if grace { Text("يوم واحد في الأسبوع لا يكسر السلسلة").font(quranFont(12)).foregroundStyle(theme.secondaryInk) }
                        }
                    }
                }
                if !overview.overdue.isEmpty {
                    QuranPaperCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("تنبيه: " + QuranDayCloseCopy.faces(overview.overdue.count, digits: service.numerals) + " مضى على مراجعتها أسبوع أو أكثر").font(quranFont(15, bold: true)).foregroundStyle(theme.color("dueText"))
                            Text(overview.overdue.prefix(7).map { "الوجه " + service.numerals.string($0) }.joined(separator: "، ")).font(quranFont(13))
                        }
                    }.accessibilityIdentifier("quran-tools-overdue")
                }
                QuranPaperCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("طبقات الحفظ").font(quranFont(15, bold: true))
                        layer("قريب: حُفظ في آخر ٣٠ يومًا", overview.layers[.near])
                        layer("وسط: حتى ستة أشهر", overview.layers[.middle])
                        layer("بعيد: أقدم من ذلك", overview.layers[.far])
                    }
                }
                QuranPaperCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("المراجعة الصغرى: آخر " + QuranDayCloseCopy.faces(overview.minorPages.count, digits: service.numerals) + " حفظتها").font(quranFont(15, bold: true))
                        Text(overview.minorPages.isEmpty ? "لا أوجه محفوظة بعد." : overview.minorPages.map { service.numerals.string($0) }.joined(separator: "، ")).font(quranFont(13)).accessibilityIdentifier("quran-tools-minor")
                        if overview.memorizedCount > 0 {
                            Button(randomPage.map { "الوجه " + service.numerals.string($0) + ": اقرأه من الذاكرة" } ?? "ابدأ من وجه عشوائي") {
                                randomPage = overview.layers.values.flatMap { $0 }.randomElement()
                            }.font(quranFont(15, bold: true)).frame(minHeight: 48).accessibilityIdentifier("quran-tools-random")
                        }
                    }
                }
                if !hideStreak { Toggle("يوم سماح أسبوعي", isOn: $grace).font(quranFont(14)).onChange(of: grace) { load() } }
                Toggle("أخفِ السلسلة", isOn: $hideStreak).font(quranFont(14))
            } else if failed {
                QuranPaperCard { Text("تعذّر قراءة بيانات الورد.").font(quranFont(14)) }
            } else { ProgressView().frame(maxWidth: .infinity) }
        }.task { load() }
    }
    @ViewBuilder private func layer(_ title: String, _ pages: [Int]?) -> some View {
        HStack { Text(title).font(quranFont(13)); Spacer(); Text(QuranDayCloseCopy.faces(pages?.count ?? 0, digits: service.numerals)).font(quranFont(13, bold: true)) }
    }
    private func load() {
        Task { do { overview = try await service.toolsOverview(graceDay: grace) } catch { failed = true } }
    }
}

private struct ReadyPlansPanel: View {
    let digits: MadarNumberFormatter
    @Environment(\.roomTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("خطط جاهزة: اختر ما يناسبك ثم اضبطها من «خطّتك»").font(quranFont(13)).foregroundStyle(theme.secondaryInk)
            ForEach(QuranReadyPlan.all) { plan in
                QuranPaperCard {
                    HStack {
                        Text(plan.title).font(quranFont(16, bold: true))
                        Spacer()
                        Text(plan.pagesPerDay == 20 ? "جزء كل يوم" : (plan.pagesPerDay == 1 ? "وجه" : QuranDayCloseCopy.faces(plan.pagesPerDay, digits: digits)) + " كل يوم").font(quranFont(13)).foregroundStyle(theme.secondaryInk)
                    }
                }.accessibilityIdentifier("quran-ready-plan-" + plan.id)
            }
        }
    }
}

private struct NextAyahQuizPanel: View {
    @Environment(\.roomTheme) private var theme
    @State private var round: QuranNextAyahRound? = QuranNextAyahRound.make()
    @State private var chosen: Int?
    var body: some View {
        if let round {
            QuranPaperCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("ما الآية التي بعد هذه؟").font(quranFont(13)).foregroundStyle(theme.secondaryInk)
                    Text(round.prompt).font(quranSerif(24)).accessibilityIdentifier("quran-next-prompt")
                    ForEach(Array(round.options.enumerated()), id: \.offset) { index, text in
                        Button { chosen = index } label: {
                            Text(text).font(quranSerif(18)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 48).padding(.vertical, 6).background(
                                chosen == nil ? theme.surface : (index == round.correct ? theme.color("hifzTint") : (index == chosen ? theme.color("dueTint") : theme.surface)), in: .rect(cornerRadius: 14))
                        }.buttonStyle(.madarPlain).disabled(chosen != nil)
                    }
                    if chosen != nil { Button("التالي") { chosen = nil; self.round = QuranNextAyahRound.make() }.font(quranFont(16, bold: true)).frame(minHeight: 48).accessibilityIdentifier("quran-next-again") }
                }
            }
        } else { QuranPaperCard { Text("تعذّر تحميل نص القرآن.").font(quranFont(14)) } }
    }
}

struct QuranNextAyahRound {
    let prompt: String, options: [String], correct: Int
    static func make() -> QuranNextAyahRound? {
        guard let ayahs = (try? QuranResources.catalog())?.ayahs, ayahs.count > 10 else { return nil }
        for _ in 0..<20 {
            guard let at = ayahs.indices.randomElement(), at + 1 < ayahs.count, ayahs[at].surahID == ayahs[at + 1].surahID else { continue }
            let right = ayahs[at + 1].uthmaniText
            var wrong = Set<String>()
            while wrong.count < 2, let other = ayahs.randomElement() { if other.uthmaniText != right { wrong.insert(other.uthmaniText) } }
            var options = Array(wrong) + [right]; options.shuffle()
            return .init(prompt: ayahs[at].uthmaniText, options: options, correct: options.firstIndex(of: right) ?? 0)
        }
        return nil
    }
}
