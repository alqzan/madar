import Testing
import Foundation
@testable import MadarQuran

struct MemorizationAidsTests {
    @Test func threeCleanRecitationsByHeartUnlock() {
        var state = RepeatLockState()
        for _ in 0..<10 { state.recite() }
        #expect(state.sightCount == 10); #expect(!state.unlocked)   // looking never unlocks
        state.startHeart()
        state.recite(); state.recite(mistake: true)                  // a mistake restarts the streak
        #expect(state.remainingToUnlock == 3)
        state.recite(); state.recite(); #expect(!state.unlocked)
        state.recite(); #expect(state.unlocked); #expect(!state.unlockedByHand)
    }
    @Test func handUnlockWorksAtAnyTimeAndIsRemembered() {
        var state = RepeatLockState(); state.unlockByHand()
        #expect(state.unlocked && state.unlockedByHand && state.remainingToUnlock == 0)
        state.reset(); #expect(!state.unlocked)
    }
    @Test func catalogDecodesAndPicksDeterministically() throws {
        let json = #"{"groups":[{"id":"a","refs":[{"surah":2,"ayah":35},{"surah":7,"ayah":19}]},{"id":"lonely","refs":[{"surah":1,"ayah":1}]}]}"#
        let catalog = try MutashabihatCatalog.decode(Data(json.utf8))
        #expect(catalog.groups.count == 1)                           // a group needs two verses to confuse
        let q = try #require(catalog.question(seed: 0)); let q2 = try #require(catalog.question(seed: 1))
        #expect(q.asked == .init(surah: 2, ayah: 35)); #expect(q.others == [.init(surah: 7, ayah: 19)])
        #expect(q2.asked == .init(surah: 7, ayah: 19))
        #expect(!MutashabihatCatalog.bundled().groups.isEmpty)
    }
    @Test func minorReviewIsTheLatestTwentyPages() {
        var done: [Int: Date] = [:]
        for page in 1...30 { done[page] = Date(timeIntervalSince1970: Double(page) * 86_400) }
        let pages = MinorReview.pages(completedOn: done)
        #expect(pages.count == 20); #expect(pages.first == 30); #expect(pages.last == 11)
    }
}
