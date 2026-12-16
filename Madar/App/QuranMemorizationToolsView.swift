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
    @State private var tab = 0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                QuranScreenHeader(title: "أدوات الحفظ", close: close)
                Picker("", selection: $tab) { Text("عدّاد التكرار").tag(0); Text("المتشابهات").tag(1) }.pickerStyle(.segmented)
                if tab == 0 { RepeatLockPanel(digits: service.numerals) } else { MutashabihatQuizPanel() }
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
                Button("ابدأ من جديد") { state.reset(); save() }.font(quranFont(13)).foregroundStyle(theme.secondaryInk).frame(minHeight: 44)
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
