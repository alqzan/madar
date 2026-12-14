import Foundation
import Testing
@testable import MadarCore
struct DiarySearchTests {
    private func parser(_ week:Int=7,tags:[String]=[]) throws -> DiarySearchParser { try .init(today:GregorianDay("2026-10-15"),zone:TimeZone(identifier:"Asia/Riyadh")!,weekStart:week,tags:tags) }
    @Test func previousCalendarPeriodsAndAgoWindow() throws {
        let p=try parser()
        #expect(p.parse("ماذا كتبت العام الماضي؟").map(\.rule)==[.year(2025,.gregorian)])
        #expect(p.parse("الأسبوع الماضي").map(\.rule)==[.range(try GregorianDay("2026-10-03"),try GregorianDay("2026-10-09"))])
        #expect(try parser(1).parse("الأسبوع الماضي").map(\.rule)==[.range(try GregorianDay("2026-10-04"),try GregorianDay("2026-10-10"))])
        #expect(p.parse("الشهر الماضي").map(\.rule)==[.range(try GregorianDay("2026-09-01"),try GregorianDay("2026-09-30"))])
        #expect(p.parse("قبل ٣ أشهر").map(\.rule)==[.range(try GregorianDay("2026-07-12"),try GregorianDay("2026-07-18"))])
        #expect(p.parse("أول أمس").map(\.rule)==[.range(try GregorianDay("2026-10-13"),try GregorianDay("2026-10-13"))])
    }
    @Test func monthsYearsRangesAndFiller() throws {
        let p=try parser()
        #expect(p.parse("أكتوبر ٢٠٢٤").map(\.rule)==[.month(10,2024,.gregorian)])
        #expect(p.parse("في رمضان").map(\.rule)==[.month(9,nil,.hijri)])
        #expect(p.parse("ماذا كتبت عن أمي في رمضان الماضي؟").map(\.rule)==[.month(9,1447,.hijri),.words("امي")])
        #expect(p.parse("١٤٤٥").map(\.rule)==[.year(1445,.hijri)])
        #expect(p.parse("من ١ رمضان ١٤٤٥ إلى ١٠ شوال ١٤٤٥").map(\.rule)==[.range(try GregorianDay("2024-03-11"),try GregorianDay("2024-04-19"))])
        #expect(p.parse("من ١ رمضان ١٤٤٥ إلى 2024-04-19").map(\.rule)==[.range(try GregorianDay("2024-03-11"),try GregorianDay("2024-04-19"))])
    }
    @Test func localProjectPlaceWeekdayAndTypes() throws {
        let id=UUID(),p=try DiarySearchParser(today:GregorianDay("2026-10-15"),zone:TimeZone(identifier:"Asia/Riyadh")!,places:["جدة"],projects:["البيت":id])
        #expect(p.parse("⌗البيت").map(\.rule)==[.project(id)])
        #expect(p.parse("مشروع البيت في جدة").map(\.rule).contains(.place("جدة")))
        #expect(p.parse("في الجمعات صور").map(\.rule)==[.weekday(6),.kind("photo")])
        #expect(p.parse("تسجيلات هوامش لِغد رسائل").count==4)
    }
    @Test func hashtagsFilterTagsIndependentlyFromProjects() throws {
        let p=try parser(tags:["سفر","سفر حول العالم","عائلة"]), document=DiarySearchDocument(id:"day-one",day:try GregorianDay("2025-10-15"),text:"مساء في لندن",tags:["سَفَر","عائلة","سفر حول العالم"])
        #expect(p.parse("#سفر").map(\.rule)==[.tag("سفر")])
        #expect(p.parse("#سفر حول العالم").map(\.rule)==[.tag("سفر حول العالم")])
        #expect(p.matches(document,chips:p.parse("#سفر")))
        #expect(p.matches(document,chips:p.parse("#سفر حول العالم")))
        #expect(p.matches(document,chips:p.parse("#عائلة")))
        #expect(!p.matches(document,chips:p.parse("#بيت")))
    }
    /// Review plan 02 §٥: a known tag is read before dates (longest first), so «#رمضان» is the tag, «رمضان» the month,
    /// a tag result is not mixed with untagged text that only mentions the word, and a bare symbol finds nothing.
    @Test func knownTagsAreReadBeforeDatesAndABareSymbolFindsNothing() throws {
        let p = try parser(tags: ["رمضان", "اليوم", "سفر", "سفر رمضان"])
        let tagged = DiarySearchDocument(id: "tagged", day: try GregorianDay("2026-03-01"), text: "ذكرى", tags: ["رمضان", "سفر"])
        let untagged = DiarySearchDocument(id: "untagged", day: try GregorianDay("2026-03-01"), text: "سفر قصير في رمضان")
        let other = DiarySearchDocument(id: "today", day: try GregorianDay("2026-10-15"), text: "مساء")
        let docs = [tagged, untagged, other]
        #expect(p.parse("#رمضان").map(\.rule) == [.tag("رمضان")])
        #expect(try p.matching(docs, chips: p.parse("#رمضان")).map(\.id) == ["tagged"])
        #expect(p.parse("رمضان").map(\.rule) == [.month(9, nil, .hijri)])
        #expect(try p.matching(docs, chips: p.parse("رمضان")).map(\.id) == ["tagged", "untagged"])
        #expect(p.parse("#اليوم").map(\.rule) == [.tag("اليوم")])
        #expect(p.parse("#سفر رمضان").map(\.rule) == [.tag("سفر رمضان")])
        let travel = p.parse("#سفر في رمضان").map(\.rule)
        #expect(travel.count == 2 && travel.contains(.tag("سفر")) && travel.contains(.month(9, nil, .hijri)))
        #expect(try p.matching(docs, chips: p.parse("#سفر في رمضان")).map(\.id) == ["tagged"])
        #expect(p.parse("#").isEmpty)
        #expect(p.parse("# - .").isEmpty)
        #expect(try p.matching(docs, chips: [.init(label: "#", rule: .words("#"))]).isEmpty)
    }
    @Test func aProjectNamedLikeAMonthIsReadBeforeTheMonth() throws {
        let id = UUID(), p = try DiarySearchParser(today: GregorianDay("2026-10-15"), zone: TimeZone(identifier: "Asia/Riyadh")!, projects: ["رمضان": id])
        #expect(p.parse("⌗رمضان").map(\.rule) == [.project(id)])
        #expect(p.parse("مشروع رمضان").map(\.rule) == [.project(id)])
    }
    @Test func documentWordsAreFoundByPrefixedAndPlainForms() throws {
        let doc = DiarySearchDocument(id: "a", day: try GregorianDay("2026-10-01"), text: "قرأت في الكتاب وبالصبر صبرت")
        let p = try parser()
        func hit(_ q: String) -> Bool { p.matches(doc, chips: [.init(label: q, rule: .words(q))]) }
        #expect(hit("كتاب") && hit("والكتاب") && hit("صبر") && hit("الكتاب صبر"))
        #expect(!hit("قلم") && !hit("كتاب قلم"))
    }
    @Test func bulkSearchKeepsArabicWordsDateAndTagFilters() throws {
        let p = try parser(tags: ["سفر"])
        let docs = [
            DiarySearchDocument(id: "match", day: try GregorianDay("2025-10-15"), text: "بالصبر أسافر", tags: ["سَفَر"]),
            DiarySearchDocument(id: "wrong-year", day: try GregorianDay("2026-10-15"), text: "الصبر أسافر", tags: ["سفر"]),
            DiarySearchDocument(id: "wrong-tag", day: try GregorianDay("2025-10-15"), text: "الصبر أسافر", tags: ["بيت"]),
            DiarySearchDocument(id: "wrong-word", day: try GregorianDay("2025-10-15"), text: "رحلة سعيدة", tags: ["سفر"])
        ]
        let chips: [DiarySearchChip] = [.init(label: "2025", rule: .year(2025, .gregorian)), .init(label: "سفر", rule: .tag("سفر")), .init(label: "صبر", rule: .words("صبر"))]
        #expect(try p.matching(docs, chips: chips).map(\.id) == ["match"])
    }
    @Test func cancelledBulkSearchDoesNotReturnOldResults() async throws {
        let p = try parser()
        let docs = [DiarySearchDocument(id: "old", day: try GregorianDay("2026-10-15"), text: "الصبر")]
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try p.matching(docs, chips: [.init(label: "الصبر", rule: .words("الصبر"))])
        }
        do { _ = try await task.value; Issue.record("A canceled search must not publish its results") }
        catch is CancellationError { }
    }
    @Test func monthOnlyRangeRunsFromTheFirstToTheLastDay() throws {
        #expect(try parser().parse("من مايو إلى يونيو").map(\.rule)==[.range(try GregorianDay("2026-05-01"),try GregorianDay("2026-06-30"))])
        #expect(try parser().parse("من فبراير ٢٠٢٤ إلى فبراير ٢٠٢٤").map(\.rule)==[.range(try GregorianDay("2024-02-01"),try GregorianDay("2024-02-29"))])
    }

    @Test func ArabicNormalizationAndNoInventedAnswer() throws {
        #expect(DiarySearchParser.contains("بالصبر والصلاة",words:"الصَّبر الصلاة"))
        #expect(DiarySearchParser.contains("أمي في مكـة ١٤٤٥",words:"امي مكه 1445"))
        #expect(!DiarySearchParser.contains("يوم في جدة",words:"معنى حياتي"))
        // Hamza seats, wasla alef and Persian digits fold too.
        #expect(DiarySearchParser.contains("مسؤولية كبيرة",words:"مسئوليه"))
        #expect(DiarySearchParser.contains("ٱلحمد لله ۲۰۲۴",words:"الحمد 2024"))
        #expect(try parser().parse("ما معنى حياتي؟").map(\.rule)==[.words("ما معني حياتي")])
        #expect(try parser().parse("عنان").map(\.rule)==[.words("عنان")])
    }
}
