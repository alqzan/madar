import Foundation
import Testing
@testable import MadarCore

/// Owner, 29 Nov 2026: «يوم يشبه هذا اليوم». The expected days below are chosen by hand from the meaning of each text.
struct DiarySimilarDaysTests {
    private func day(_ key: String) -> GregorianDay { try! GregorianDay(key) }
    private var diary: [GregorianDay: String] {
        [
            day("2025-03-12"): "سافرنا إلى جدة مع أبي، ومشينا على البحر حتى الغروب.",
            day("2025-06-02"): "اجتماع العمل كان طويلًا ومتعبًا، والمدير طلب تقريرًا جديدًا قبل الخميس.",
            day("2025-09-20"): "زرت المستشفى بسبب الحمّى، والطبيب كتب لي دواء.",
            day("2026-01-05"): "قرأت نصف الكتاب في المقهى، ثم رجعت إلى البيت.",
        ]
    }

    @Test func aTripToTheSeaFindsTheJeddahDay() {
        let match = DiarySimilarDays.best(for: "رحلة إلى جدة اليوم، والبحر كان جميلًا والغروب هادئ", among: diary)
        #expect(match?.day == day("2025-03-12"))
        #expect(match?.shared.contains("جده") == true)
    }

    @Test func workDraftFindsTheMeetingDay() {
        let match = DiarySimilarDays.best(for: "المدير طلب اجتماعًا ثانيًا في العمل، والتقرير ما خلص", among: diary)
        #expect(match?.day == day("2025-06-02"))
    }

    @Test func alefAndHamzaVariantsStillMatch() {
        // «ابي» without hamza and «الحمى» without the shadda are the same words as in the stored days.
        let match = DiarySimilarDays.best(for: "رجعت الحمى والطبيب قال ارتاح، وأمي جابت الدواء", among: diary)
        #expect(match?.day == day("2025-09-20"))
    }

    @Test func anUnrelatedDraftHasNoMatch() {
        #expect(DiarySimilarDays.best(for: "لعبت كرة القدم مع الأصدقاء في الملعب الجديد", among: diary) == nil)
    }

    @Test func oneSharedWordIsNotEnough() {
        // Only «جدة» is shared: a single name never makes two days similar.
        #expect(DiarySimilarDays.best(for: "اتصلت بخالي في جدة وسألته عن صحته وأخباره", among: diary) == nil)
    }

    @Test func aDraftTooShortIsNotCompared() {
        #expect(DiarySimilarDays.best(for: "جدة البحر", among: diary) == nil)
    }

    @Test func excludedDaysAreNeverReturned() {
        let draft = "رحلة إلى جدة اليوم، والبحر كان جميلًا والغروب هادئ"
        #expect(DiarySimilarDays.best(for: draft, among: diary, excluding: [day("2025-03-12")]) == nil)
    }

    @Test func articleAndJoinedParticlesAreStripped() {
        #expect(DiarySimilarDays.words("والبحر بالسيارة للمدرسة") == ["بحر", "سيار", "مدرس"])
        #expect(DiarySimilarDays.words("في هذا اليوم كان") == [])
    }

    // People and places weigh double (owner, 29 Nov 2026).
    @Test func aSharedPersonCountsLikeTwoWords() {
        let days = [day("2025-11-01"): "تعشينا عند خالد وتكلمنا طويلًا عن السفر", day("2025-11-08"): "نظفت السيارة وغيرت الزيت"]
        // Only «خالد» and nothing else is shared, but he is a person in the stored day («عند خالد»).
        let match = DiarySimilarDays.best(for: "اتصل خالد وقال نطلع بكرة نتمشى", among: days)
        #expect(match?.day == day("2025-11-01"))
        #expect(DiarySimilarDays.entities("طلعنا مع سارة ورحنا بيت جدتي") == ["سار", "جدتي"])
    }

    @Test func aSavedPlaceMatchesADraftThatNamesIt() {
        let days = [day("2025-04-10"): "مشينا ساعتين والجو بارد", day("2025-04-20"): "اشتريت قهوة جديدة"]
        let draft = "رحت الدرعية مع العيال وصورنا صور حلوة"
        #expect(DiarySimilarDays.best(for: draft, among: days, places: [day("2025-04-10"): ["الدرعية"]])?.day == day("2025-04-10"))
        // The same draft without the saved place shares nothing.
        #expect(DiarySimilarDays.best(for: draft, among: days) == nil)
    }
}
