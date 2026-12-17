import SwiftUI
import MadarData

/// Shown when the store cannot be opened (T03). It lists the backups it can find without a session, lets the user
/// share them or the error text, and can set the unreadable store aside (never delete it) to open a clean one
/// and restore from Settings.
struct StartupRecoveryView: View {
    let error: String
    var diagnostic: String? = nil
    let groupDirectory: URL?
    let retry: () -> Void
    let startFresh: () async -> Void
    var restoreAside: (() async -> Void)? = nil
    @State private var candidates: [StartupRecovery.Candidate] = []
    @State private var copied = false
    @State private var confirming = false
    @State private var working = false
    @State private var asideCount = 0
    static let supportAddress = "alqazan.u@gmail.com"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("تعذّر فتح مدار").font(.title2.bold())
                Text("تعذّر على مدار فتح بياناته. لم يحذف هذا الإجراء شيئًا. أعِد المحاولة أولًا، وإن تكرّر فلديك نسخ محفوظة أدناه.")
                    .font(.body).foregroundStyle(.secondary)
                Text(error).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button("أعِد المحاولة", action: retry).buttonStyle(.borderedProminent)
                    Button(copied ? "نُسخ" : "انسخ تفاصيل الخطأ") {
                        UIPasteboard.general.string = details
                        copied = true
                    }.buttonStyle(.bordered)
                }
                if !candidates.isEmpty {
                    Divider()
                    Text("نسخ وجدها مدار على هذا الجهاز").font(.headline)
                    ForEach(candidates) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title(item)).font(.subheadline.weight(.semibold))
                                Text(item.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "ar"))) + "، " + Self.hijri(item.date) + "، " + ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.source != .preMigration { ShareLink(item: item.url) { Image(systemName: "square.and.arrow.up") } }
                        }
                    }
                    Button("ابدأ بمخزن جديد ثم استعد من نسخة") { confirming = true }.buttonStyle(.bordered).disabled(working)
                    Text("يُنقل المخزن الذي تعذّر فتحه إلى مجلد بجانبه ولا يُحذف. بعد فتح مدار تجد الاستعادة في الإعدادات ← النسخ الاحتياطي.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if asideCount > 0, let restoreAside {
                    Divider()
                    Button("أرجع المخزن الذي وُضع جانبًا") { Task { working = true; await restoreAside(); working = false } }
                        .buttonStyle(.bordered).disabled(working).accessibilityIdentifier("startup-restore-aside")
                    Text("إن كان ما فُتح بعد «مخزن جديد» ليس ما تريده، يرجع المخزن القديم مكانه، ويُنقل الحالي بجانبه دون حذف.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                Text("للمساعدة راسل: \(Self.supportAddress)").font(.footnote).textSelection(.enabled)
            }.padding(24)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .task { if let groupDirectory { candidates = StartupRecovery.candidates(groupDirectory: groupDirectory); asideCount = StartupRecovery.asideStores(groupDirectory: groupDirectory).count } }
        .confirmationDialog("ابدأ بمخزن جديد؟", isPresented: $confirming, titleVisibility: .visible) {
            Button("انقل القديم وابدأ") { Task { working = true; await startFresh(); working = false } }
            Button("إلغاء", role: .cancel) {}
        } message: { Text("لا يُحذف شيء. يبقى المخزن القديم في مجلد جانبي.") }
    }
    private var details: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "Madar \(version) (\(build)) · \(MadarPlatform.systemDescription)\n\(error)" + (diagnostic.map { "\n\($0)" } ?? "")
    }
    private func title(_ item: StartupRecovery.Candidate) -> String {
        switch item.source {
        case .manual: "نسخة يدوية"
        case .automatic: "نسخة تلقائية"
        case .safety: "نسخة أمان"
        case .preMigration: "نسخة قبل الترحيل"
        }
    }
    /// Both calendars always, even here where no store is open yet (so no settings): the Umm al-Qura date beside the Gregorian one.
    private static func hijri(_ date: Date) -> String {
        var calendar = Calendar(identifier: .islamicUmmAlQura); calendar.locale = Locale(identifier: "ar")
        return date.formatted(Date.FormatStyle(date: .abbreviated, locale: Locale(identifier: "ar"), calendar: calendar))
    }
}
