import Foundation
import SwiftData

/// Exact V19 media shape, frozen before `Media.storage` (the media file store, owner 3 Dec 2026) was added in V20. Every V2…V19 schema
/// that lists a Media row uses this class, so a store written by any earlier build still identifies its version.
public enum MadarFrozenMediaV19 {
    @Model public final class Media {
        public var id: UUID = UUID()
        public var createdAt: Date = Date()
        public var updatedAt: Date = Date()
        public var deletedAt: Date? = nil
        public var writerID: String = ""
        public var mergedInto: UUID? = nil
        public var deletionBarrierAt: Date? = nil
        public var restoredAt: Date? = nil
        public var kind: String = "photo"
        public var contentType: String = ""
        @Attribute(.externalStorage) public var data: Data? = nil
        public var sizeBytes: Int = 0
        public var sha256: String = ""
        public var durationS: Int? = nil
        public var sourceID: String? = nil
        public var state: String = "ok"
        public var importBatchID: UUID? = nil
        public var title: String? = nil
        public var voiceTone: String? = nil
        public var audioLevelsJSON: Data? = nil
        public init() {}
    }
}

/// Exact V19 model list: V20 adds only the defaulted `Media.storage` field, so every other model is the live class.
public enum MadarSchemaV19: VersionedSchema {
    public static let versionIdentifier = Schema.Version(19, 0, 0)
    public static var models: [any PersistentModel.Type] { syncedTypes + deviceTypes }
    public static let version = 19
    public static let syncedTypes: [any PersistentModel.Type] = [Setting.self, LayoutState.self, Preset.self, Trip.self, UpcomingDay.self, ImportBatch.self, ImportLink.self, PrayerLog.self, QadaItem.self, QiyamNight.self, HifzPlan.self, HifzSession.self, PageGrade.self, MistakeSpot.self, MistakeEvent.self, QuranDayState.self, QuranAllotment.self, RecoveryPlan.self, DayPage.self, Niyya.self, Entry.self, HiddenAutoLine.self, MarginNote.self, Letter.self, Project.self, MadarFrozenMediaV19.Media.self, Account.self, Card.self, Statement.self, CashbackEntry.self, MoneyTransaction.self, Allocation.self, Reconciliation.self, BankMessage.self, Cycle.self, CyclePolicy.self, Envelope.self, EnvelopePlan.self, Obligation.self, InstallmentItem.self, Category.self, CategoryLimit.self, MerchantRule.self, ZakatProfile.self, Book.self, ReadingSession.self, Highlight.self, NotebookNote.self, HadithProgress.self, UserWord.self, Habit.self, HabitPolicy.self, HabitPause.self, HabitLog.self, HabitEvent.self, WidgetConfig.self, AccountTail.self, BankReading.self, UpcomingDue.self, MushafBookmark.self, CurrencyRate.self]
    public static let deviceTypes: [any PersistentModel.Type] = [DeviceSetting.self, NotificationLedger.self, CommandReceipt.self, PageSchedule.self, SessionDraft.self, ProcessingJob.self]
    public static let syncedNames: [String] = ["Setting", "LayoutState", "Preset", "Trip", "UpcomingDay", "ImportBatch", "ImportLink", "PrayerLog", "QadaItem", "QiyamNight", "HifzPlan", "HifzSession", "PageGrade", "MistakeSpot", "MistakeEvent", "QuranDayState", "QuranAllotment", "RecoveryPlan", "DayPage", "Niyya", "Entry", "HiddenAutoLine", "MarginNote", "Letter", "Project", "Media", "Account", "Card", "Statement", "CashbackEntry", "MoneyTransaction", "Allocation", "Reconciliation", "BankMessage", "Cycle", "CyclePolicy", "Envelope", "EnvelopePlan", "Obligation", "InstallmentItem", "Category", "CategoryLimit", "MerchantRule", "ZakatProfile", "Book", "ReadingSession", "Highlight", "NotebookNote", "HadithProgress", "UserWord", "Habit", "HabitPolicy", "HabitPause", "HabitLog", "HabitEvent", "WidgetConfig", "AccountTail", "BankReading", "UpcomingDue", "MushafBookmark", "CurrencyRate"]
    public static var schema: Schema { Schema(versionedSchema: Self.self) }
}
