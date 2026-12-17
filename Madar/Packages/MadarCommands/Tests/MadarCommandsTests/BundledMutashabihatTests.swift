import Foundation
import Testing
import MadarQuran
@testable import MadarCommands

struct BundledMutashabihatTests {
    @Test func everyBundledReferenceIsARealAyah() throws {
        let catalog = try QuranResources.catalog()
        let groups = MutashabihatCatalog.bundled().groups
        #expect(groups.count >= 11)
        for group in groups {
            #expect(group.refs.count >= 2)
            for ref in group.refs { #expect(catalog.ayahs.contains { $0.surahID == ref.surah && $0.ayahNumber == ref.ayah }, "missing \(ref.surah):\(ref.ayah)") }
        }
    }
}
