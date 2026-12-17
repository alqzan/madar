import Testing
@testable import MadarQuran

struct WirdPlansAndStreakTests {
    @Test func aThirtyDayKhatmaNeedsTwentyOnePagesADay() {
        // 604 / 30 = 20.13 → 21 so the plan never finishes late.
        #expect(QuranReadyPlan.all.first { $0.id == "khatma-30" }?.pagesPerDay == 21)
        #expect(QuranReadyPlan.all.first { $0.id == "juz-day" }?.pagesPerDay == 20)
        #expect(QuranReadyPlan.all.first { $0.id == "khatma-365" }?.pagesPerDay == 2)
    }
    @Test func todayStillOpenDoesNotBreakTheStreak() {
        #expect(WirdStreak.current(done: [8, 9, 10], today: 11) == 3)
        #expect(WirdStreak.current(done: [8, 9, 10, 11], today: 11) == 4)
    }
    @Test func oneMissedDayInAWeekIsForgiven() {
        // 5,6,_,8,9,10: day 7 is forgiven → 5 counted days.
        #expect(WirdStreak.current(done: [5, 6, 8, 9, 10], today: 10) == 5)
        #expect(WirdStreak.current(done: [5, 6, 8, 9, 10], today: 10, grace: false) == 3)
    }
    @Test func twoMissesInOneWeekBreakIt() {
        // done 1,2,4,6,7: gaps at 3 and 5 are less than 7 days apart → streak stops at the second gap: 6,7,(5 forgiven),4 = 3.
        #expect(WirdStreak.current(done: [1, 2, 4, 6, 7], today: 7) == 3)
    }
    @Test func layersFollowThePageAge() {
        let pages = [ThreeLayerReview.Page(page: 1, memorizedOn: 990), .init(page: 2, memorizedOn: 900), .init(page: 3, memorizedOn: 500)]
        let layers = ThreeLayerReview.layers(pages, today: 1000)
        #expect(layers[.near] == [1]); #expect(layers[.middle] == [2]); #expect(layers[.far] == [3])
    }
    @Test func aPageUnreviewedForSevenDaysRaisesTheAlert() {
        let pages = [ThreeLayerReview.Page(page: 1, memorizedOn: 100, lastReviewedOn: 994), .init(page: 2, memorizedOn: 100, lastReviewedOn: 993), .init(page: 3, memorizedOn: 990)]
        // today 1000: page 1 was 6 days ago (fine), page 2 7 days (alert), page 3 never reviewed, memorized 10 days ago (alert, waits longest? no: 993 < 990? 990 is older).
        #expect(ThreeLayerReview.overdue(pages, today: 1000) == [3, 2])
    }
}
