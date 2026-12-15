import Foundation
import Foundation
import Testing
@testable import MadarSnapshots

struct WidgetCatalogTests {
    @Test func queuedHabitCompletionHidesOnlyThatHabitAction() {
        let pendingID = UUID(), availableID = UUID()
        let pending = WidgetCatalogSnapshot.Row(id: "pending", title: "ماء", value: "١ من ٦", glyph: "drop", route: "madar://bahw/habits", habitID: pendingID)
        let available = WidgetCatalogSnapshot.Row(id: "available", title: "قراءة", value: "٠ من ١", glyph: "book", route: "madar://bahw/habits", habitID: availableID)
        let plain = WidgetCatalogSnapshot.Row(id: "plain", title: "سطر", value: "اكتب", glyph: "note", route: "madar://notes")
        var snapshot = WidgetCatalogSnapshot(datePrimary: "اليوم", dateSecondary: "", configs: [
            .init(id: UUID(), name: "يومي", familyID: "medium", styleJSON: Data(), rows: [pending, available, plain])
        ], locked: false)

        snapshot.hideHabitActions(for: [pendingID])

        let rows = snapshot.configs[0].rows
        #expect(rows[0].habitID == nil)
        #expect(rows[0].value == pending.value)
        #expect(rows[1].habitID == availableID)
        #expect(rows[2] == plain)
    }

    @Test func timedFocusChangesAndSavedPriorityReturnsAfterTheWindow() {
        let morning = Date(timeIntervalSince1970: 1000), noon = Date(timeIntervalSince1970: 2000)
        var quran = WidgetCatalogSnapshot.Row(id: "quran", title: "القرآن", value: "وجه", glyph: "book", route: "madar://quran")
        quran.preferredFrom = morning; quran.preferredUntil = noon
        let money = WidgetCatalogSnapshot.Row(id: "money", title: "المال", value: "•••", glyph: "banknote", route: "madar://mal")
        let prayer = WidgetCatalogSnapshot.Row(id: "prayer", title: "الظهر", value: "", glyph: "moon", route: "madar://salah", targetDate: noon)
        let config = WidgetCatalogSnapshot.Config(id: UUID(), name: "صباحي", familyID: "medium", styleJSON: Data(), rows: [money, prayer, quran])
        #expect(config.visibleRows(at: morning, capacity: 3, smart: true).map(\.id) == ["quran", "prayer", "money"])
        #expect(config.visibleRows(at: noon, capacity: 3, smart: true).map(\.id) == ["money", "prayer", "quran"])
        #expect(config.visibleRows(at: morning, capacity: 2, smart: false).map(\.id) == ["money", "prayer"])
        #expect(config.visibleRows(at: morning, capacity: 0, smart: true).isEmpty)
    }

    @Test func selectedFamilyFiltersRowsButKeepsLegacySharedRows() {
        let shared = WidgetCatalogSnapshot.Row(id: "shared", title: "مشترك", value: "١", glyph: "sparkle", route: "madar://bahw")
        let small = WidgetCatalogSnapshot.Row(id: "small", title: "صغيرة", value: "٢", glyph: "sparkle", route: "madar://bahw", familyID: "small")
        let medium = WidgetCatalogSnapshot.Row(id: "medium", title: "متوسطة", value: "٣", glyph: "sparkle", route: "madar://bahw", familyID: "medium")
        let config = WidgetCatalogSnapshot.Config(id: UUID(), name: "أحجامي", familyID: "medium", styleJSON: Data(), rows: [shared, small, medium])
        #expect(config.visibleRows(at: .now, capacity: 3, smart: false, familyID: "small").map(\.id) == ["shared", "small"])
        #expect(config.visibleRows(at: .now, capacity: 3, smart: false, familyID: "medium").map(\.id) == ["shared", "medium"])
        #expect(config.visibleRows(at: .now, capacity: 3, smart: false).map(\.id) == ["shared", "small", "medium"])
    }
}

struct RoomWidgetSnapshotTests {
    private func row(_ id: String) -> RoomWidgetSnapshot.Row {
        .init(id: id, title: id, value: "١", route: "madar://bahw")
    }

    @Test func visibleRowsFollowTheSelectedWidgetTemplate() {
        let habits = RoomWidgetSnapshot(datePrimary: "اليوم", dateSecondary: "", heading: "", emptyTitle: "", periods: [row("weekly")])
        #expect(habits.hasVisibleRows(for: .habits, template: "periods"))
        #expect(!habits.hasVisibleRows(for: .habits, template: "summary"))

        let year = RoomWidgetSnapshot(datePrimary: "السنة", dateSecondary: "", heading: "", emptyTitle: "", rows: [row("hijri")])
        #expect(year.hasVisibleRows(for: .year, template: "hijri"))
        #expect(!year.hasVisibleRows(for: .year, template: "gregorian"))
    }

    @Test func upcomingHabitTemplateReadsLegacySnapshotsWithoutTheOptionalProjection() throws {
        let row=RoomWidgetSnapshot.Row(id:"weekly",title:"ورد الأربعاء",value:"غدًا",detail:"آخر مرة أمس",route:"madar://bahw/habits/weekly")
        let current=RoomWidgetSnapshot(datePrimary:"اليوم",dateSecondary:"",heading:"",emptyTitle:"",upcomingHabits:[row])
        #expect(current.hasVisibleRows(for:.habits,template:"coming"))

        var legacyObject=try #require(JSONSerialization.jsonObject(with:JSONEncoder().encode(current)) as? [String:Any])
        legacyObject.removeValue(forKey:"upcomingHabits")
        let legacyData=try JSONSerialization.data(withJSONObject:legacyObject)
        let legacy=try JSONDecoder().decode(RoomWidgetSnapshot.self,from:legacyData)
        #expect(legacy.upcomingHabits == nil)
        #expect(!legacy.hasVisibleRows(for:.habits,template:"coming"))
    }
}
