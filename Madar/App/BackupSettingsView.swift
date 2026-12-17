import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import MadarDesign
import MadarCore
import MadarData

// UI contracts intentionally expose verified backend facts, never simulated success.
enum BackupUISchedule: String, CaseIterable, Identifiable, Sendable {
    case weekly, daily, manual
    var id: Self { self }
    var title: String { switch self { case .weekly: "أسبوعيًا"; case .daily: "يوميًا"; case .manual: "يدويًا" } }
}
struct BackupUIStatus: Sendable {
    let schedule: BackupUISchedule
    let lastSuccess: Date?
    let lastResult: String?
    let localOnly: Bool
    let automaticCount: Int
    let manualCount: Int
    let keyConfigured: Bool
    var estimatedBytes: Int? = nil
    var excludedBooks: [BackupUIExcludedBook] = []
    var mediaLost: Int? = nil
    var mediaCloudOnly: Int? = nil
    var folderName: String? = nil
    var folderCopiedAt: Date? = nil
    var folderUploadConfirmed: Bool? = nil
    var folderMessage: String? = nil
    var canUndoFolderChange = false
    /// False: the encryption key exists on this phone only (iCloud Keychain is off), so a new phone could not open the backups.
    var keySynced: Bool? = nil
}
struct BackupUIExcludedBook: Sendable, Hashable { let title: String; let bytes: Int; let fromTurath: Bool }
struct BackupUIProgress: Sendable {
    let message: String
    let completedUnits: Int64?
    let totalUnits: Int64?
    init(message: String, completedUnits: Int64? = nil, totalUnits: Int64? = nil) {
        self.message = message; self.completedUnits = completedUnits; self.totalUnits = totalUnits
    }
}
struct BackupRestoreCount: Identifiable, Sendable {
    let id: String
    let title: String
    let current: Int
    let saved: Int
}
struct BackupRestorePreview: Identifiable, Sendable {
    let id: UUID
    let fileName: String
    let createdAt: Date
    let counts: [BackupRestoreCount]
    let additions: Int
    let updates: Int
    let deletions: Int
    let earliestDate: Date?
    let latestDate: Date?
    let skippedCount: Int
    let warnings: [String]
}
enum BackupUIRestoreMode: String, CaseIterable, Sendable { case merge, replace }
struct BackupRestoreResult: Sendable { let restoredCount: Int; let skippedCount: Int; let warnings: [String] }

struct BackupUIFile: Identifiable, Sendable, Hashable {
    let id: String
    let url: URL
    let createdAt: Date
    /// False when only the day is known (a file from iCloud whose time this phone has not read yet).
    let exactTime: Bool
    let inICloud: Bool
}

/// Owner, 29 Nov 2026: «في مليون إعداد… كلمة مرور… أحذفها كلها». Two buttons: «انسخ الآن» and «استعد نسخة».
/// Backups run weekly on their own with no password (a key in iCloud Keychain) and are copied to iCloud Drive.
@MainActor protocol BackupUIService: AnyObject {
    func status() async throws -> BackupUIStatus
    var iCloudFolder: URL? { get }
    func prepareAutomaticBackups() async
    /// True when the copy also reached the iCloud Drive folder (or there is none to reach).
    @discardableResult func backupNow(progress: @escaping @MainActor @Sendable (BackupUIProgress) -> Void) async throws -> Bool
    func restorableBackups() async throws -> [BackupUIFile]
    func restore(file: BackupUIFile, progress: @escaping @MainActor @Sendable (BackupUIProgress) -> Void) async throws -> BackupRestoreResult
    func cancel() async
    /// Hidden problem 7: the key written as text, and a way to add one typed back in.
    func recoveryKey() async throws -> String?
    func useRecoveryKey(_ text: String) async throws
}
extension BackupUIService {
    func recoveryKey() async throws -> String? { nil }
    func useRecoveryKey(_ text: String) async throws {}
}

struct BackupSettingsView: View {
    let service: any BackupUIService
    let numerals: NumeralStyle
    /// Both calendars for every date shown here (owner rule); the caller supplies the app's labels.
    let dates: (Date) -> MadarDateLabels
    let time: (Date) -> String
    @State private var status: BackupUIStatus?
    @State private var inICloud = false
    @State private var progress: String?
    /// The running restore, so «إلغاء» (or leaving the page) stops a slow iCloud download instead of waiting it out.
    @State private var restoring: Task<Void, Never>?
    @State private var message: String?
    @State private var errorMessage: String?
    @State private var choosing = false
    @State private var files: [BackupUIFile]?
    @State private var confirming: BackupUIFile?
    @State private var recoveryKeyShown: String?
    @State private var enteringKey = false
    @State private var typedKey = ""
    @State private var importing = false
    @State private var latestFile: URL?
    @Environment(\.roomTheme) private var theme

    init(service: any BackupUIService, numerals: NumeralStyle = .hindi,
         dates: @escaping (Date) -> MadarDateLabels,
         time: @escaping (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) },
         hidesAdvanced: Bool = false) {
        self.service = service; self.numerals = numerals; self.dates = dates; self.time = time
    }

    var body: some View {
        content
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "madarbackup") ?? .data, .data]) { result in
                guard case .success(let url) = result else { return }
                importPicked(url)
            }
            .task { latestFile = (try? await service.restorableBackups())?.first(where: { !$0.inICloud })?.url }
    }
    private func importPicked(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appending(path: "import-" + UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            let target = copy.appending(path: url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: target)
            confirming = BackupUIFile(id: target.lastPathComponent, url: target, createdAt: Date(), exactTime: false, inICloud: false)
        } catch { errorMessage = "تعذّر قراءة الملف. " + madarUserMessage(error) }
    }
    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("النسخ الاحتياطي").font(.custom("thmanyahserifdisplay-Bold", size: 32, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                    Text(inICloud ? "نسخة كل أسبوع وحدها في iCloud Drive، بلا كلمة مرور، وتُستعاد على أي آيفون بحسابك."
                                  : "نسخة كل أسبوع وحدها على هذا الجهاز. شغّل iCloud Drive لتصل نسخك إلى أي آيفون بحسابك.")
                        .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("backup-storage-location")
                }
                statusCard
                VStack(spacing: 10) {
                    Button { backupNow() } label: {
                        Label("انسخ الآن", systemImage: "arrow.clockwise.icloud").font(MadarTypography.section())
                            .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.onAccent).background(theme.accentFill, in: .capsule)
                    }.buttonStyle(.madarPlain).disabled(progress != nil).accessibilityIdentifier("backup-now")
                    Button { openRestore() } label: {
                        Label("استعد نسخة", systemImage: "clock.arrow.circlepath").font(MadarTypography.section())
                            .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.ink).background(theme.surface, in: .capsule)
                            .overlay { Capsule().stroke(theme.line) }
                    }.buttonStyle(.madarPlain).disabled(progress != nil).accessibilityIdentifier("backup-restore")
                    // Owner order, 17 Dec: a manual copy out of the app and back in, with no iCloud in between.
                    if let latestFile {
                        ShareLink(item: latestFile) {
                            Label("شارك آخر نسخة", systemImage: "square.and.arrow.up").font(MadarTypography.section())
                                .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.ink).background(theme.surface, in: .capsule)
                                .overlay { Capsule().stroke(theme.line) }
                        }.accessibilityIdentifier("backup-share-latest")
                    }
                    Button { importing = true } label: {
                        Label("استعد من ملف", systemImage: "doc.badge.arrow.up").font(MadarTypography.section())
                            .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.ink).background(theme.surface, in: .capsule)
                            .overlay { Capsule().stroke(theme.line) }
                    }.buttonStyle(.madarPlain).disabled(progress != nil).accessibilityIdentifier("backup-import-file")
                }
                keySection
                if let progress {
                    HStack(spacing: 10) {
                        ProgressView(); Text(progress).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                        if restoring != nil {
                            Spacer(minLength: 6)
                            Button("إلغاء") { cancelRestore() }.font(MadarTypography.caption()).frame(minWidth: 44, minHeight: 44)
                                .accessibilityIdentifier("backup-restore-cancel")
                        }
                    }
                        .accessibilityElement(children: .combine).accessibilityIdentifier("backup-progress")
                }
                if let message {
                    Label(message, systemImage: "checkmark.circle.fill").font(MadarTypography.caption()).foregroundStyle(theme.ink)
                        .accessibilityIdentifier("backup-result")
                }
                if let errorMessage {
                    Text(errorMessage).font(MadarTypography.caption()).foregroundStyle(theme.color("late")).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("backup-error")
                }
            }
            .padding(20).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(theme.background.ignoresSafeArea())
        .task { await service.prepareAutomaticBackups(); await refresh() }
        .onDisappear { restoring?.cancel() }
        .sheet(isPresented: $choosing) { restoreSheet }
    }

    /// The key is one phone's Keychain item. Say so when iCloud Keychain is not carrying it, and offer the key as text.
    private var keySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if status?.keySynced == false {
                Label("مفتاح تشفير نسخك على هذا الجهاز فقط. شغّل «سلسلة مفاتيح iCloud» في إعدادات آبل، أو احفظ مفتاح الاستعادة، وإلا لن تُفتح النسخ على آيفون جديد.", systemImage: "exclamationmark.triangle")
                    .font(MadarTypography.caption()).foregroundStyle(theme.color("dueText")).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("backup-key-warning")
            }
            HStack(spacing: 10) {
                Button("مفتاح الاستعادة") { Task { recoveryKeyShown = try? await service.recoveryKey() } }
                    .accessibilityIdentifier("backup-recovery-key")
                Button("عندي مفتاح") { typedKey = ""; enteringKey = true }.accessibilityIdentifier("backup-use-key")
            }.font(MadarTypography.caption()).buttonStyle(.bordered).frame(minHeight: 44)
        }
        .sheet(isPresented: Binding(get: { recoveryKeyShown != nil }, set: { if !$0 { recoveryKeyShown = nil } })) {
            VStack(alignment: .leading, spacing: 14) {
                Text("مفتاح الاستعادة").font(MadarTypography.section())
                Text("احفظه خارج الجوال (ملاحظة سرية أو مدير كلمات مرور). به وحده تُفتح نسخك على أي آيفون.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                Text(recoveryKeyShown ?? "").font(.system(.body, design: .monospaced)).textSelection(.enabled).environment(\.layoutDirection, .leftToRight)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(theme.surface, in: .rect(cornerRadius: 14))
                if let key = recoveryKeyShown { ShareLink(item: key) { Label("انسخه أو شاركه", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("backup-key-share") }
                Spacer(minLength: 0)
            }.padding(20).presentationDetents([.medium])
        }
        .alert("أدخل مفتاح الاستعادة", isPresented: $enteringKey) {
            TextField("المفتاح", text: $typedKey).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("أضِف") { let key = typedKey; Task {
                do { try await service.useRecoveryKey(key); await refresh(); message = "أُضيف المفتاح؛ تُفتح به النسخ المشفرة به." }
                catch { errorMessage = madarUserMessage(error) }
            } }
            Button("إلغاء", role: .cancel) {}
        }
    }

    private var statusCard: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: status?.lastSuccess == nil ? "icloud" : "checkmark.icloud").font(.system(size: 24)).foregroundStyle(theme.accent).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                if let last = status?.lastSuccess {
                    Text("آخر نسخة").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    let labels = dates(last)
                    MadarDateLabel(.init(primary: labels.primary + "، " + time(last), secondary: labels.secondary), primaryFont: MadarTypography.section())
                } else {
                    Text(status == nil ? "يقرأ حالة النسخ…" : "لا نسخة بعد").font(MadarTypography.section())
                    if status != nil { Text("اضغط «انسخ الآن» لتحفظ أول نسخة.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk) }
                }
                if let lost = status?.mediaLost, lost > 0 {
                    Text("ينقص النسخة " + counted(lost, "مرفق", "مرفقان", "مرفقات", "مرفقًا") + " لم يعد ملفه على هذا الجهاز.")
                        .font(MadarTypography.fine()).foregroundStyle(theme.color("dueText")).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("backup-media-lost")
                }
                if let cloud = status?.mediaCloudOnly, cloud > 0 {
                    Text(counted(cloud, "مرفق", "مرفقان", "مرفقات", "مرفقًا") + " في iCloud لم يُنزَّل بعد؛ النسخة تحتاج ذلك المجلد كاملًا.")
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("backup-media-cloud-only")
                }
                if let books = status?.excludedBooks, !books.isEmpty {
                    Text(books.count == 1 ? "ملف كتاب كبير لم يدخل النسخة؛ يُعاد تنزيله من مصدره." : "ملفات كتب كبيرة (" + counted(books.count, "كتاب", "كتابان", "كتب", "كتابًا") + ") لم تدخل النسخة؛ تُعاد من مصدرها.")
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: .rect(cornerRadius: 22)).overlay { RoundedRectangle(cornerRadius: 22).stroke(theme.line) }
        .accessibilityElement(children: .combine).accessibilityIdentifier("backup-status")
    }

    private var restoreSheet: some View {
        NavigationStack {
            Group {
                if let files, files.isEmpty {
                    ContentUnavailableView("لا نسخ بعد", systemImage: "icloud", description: Text("أول نسخة تُحفظ حين تضغط «انسخ الآن» أو خلال هذا الأسبوع وحدها."))
                } else if let files {
                    List(files) { file in
                        Button { confirming = file } label: {
                            HStack(spacing: 12) {
                                Image(systemName: file.inICloud ? "icloud" : "iphone").foregroundStyle(theme.accent).frame(width: 26)
                                let labels = dates(file.createdAt)
                                MadarDateLabel(.init(primary: file.exactTime ? labels.primary + "، " + time(file.createdAt) : labels.primary, secondary: labels.secondary),
                                               primaryFont: MadarTypography.body().bold())
                                Spacer(minLength: 6)
                                Text(file.inICloud ? "في iCloud" : "على هذا الجهاز").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                            }.frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("backup-file-" + file.id)
                    }
                } else { ProgressView() }
            }
            .navigationTitle("استعد نسخة").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { choosing = false }.accessibilityIdentifier("backup-restore-close") } }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { file in
                Button("استعد") { restore(file) }.accessibilityIdentifier("backup-restore-confirm")
            } message: { _ in Text("يُضاف ما فيها مما ليس عندك، ولا يُحذف شيء مما عندك الآن.") }
        }
        .presentationDetents([.medium, .large])
    }
    private var confirmTitle: String {
        guard let file = confirming else { return "" }
        let labels = dates(file.createdAt)
        return "استعد نسخة " + labels.primary + " (" + labels.secondary + ")؟"
    }

    /// Arabic counting: one, two, three to ten (plural), eleven and more (singular accusative).
    private func counted(_ n: Int, _ one: String, _ two: String, _ few: String, _ many: String) -> String {
        let digits = MadarNumberFormatter(style: numerals)
        switch n { case 1: return one; case 2: return two; case 3...10: return digits.string(n) + " " + few; default: return digits.string(n) + " " + many }
    }
    private func refresh() async {
        inICloud = service.iCloudFolder != nil
        do { status = try await service.status() } catch { errorMessage = "تعذّر قراءة حالة النسخ. " + madarUserMessage(error) }
    }
    private func report() -> @MainActor @Sendable (BackupUIProgress) -> Void { { update in progress = update.message } }
    private func backupNow() {
        message = nil; errorMessage = nil; progress = "يحفظ نسخة…"
        Task {
            defer { progress = nil }
            do {
                let delivered = try await service.backupNow(progress: report()); await refresh()
                message = !inICloud ? "حُفظت نسخة الآن على هذا الجهاز." : delivered ? "حُفظت نسخة الآن، وتُرفع إلى iCloud." : "حُفظت نسخة على هذا الجهاز، وتعذّر نسخها إلى iCloud الآن؛ تُعاد المحاولة وحدها."
            }
            catch { errorMessage = "لم تكتمل النسخة. " + madarUserMessage(error) }
        }
    }
    private func openRestore() {
        message = nil; errorMessage = nil; files = nil; choosing = true
        Task {
            do { files = try await service.restorableBackups() }
            catch { choosing = false; errorMessage = "تعذّر قراءة النسخ. " + madarUserMessage(error) }
        }
    }
    private func restore(_ file: BackupUIFile) {
        choosing = false; confirming = nil; message = nil; errorMessage = nil; progress = "يقرأ النسخة…"
        restoring = Task {
            defer { progress = nil; restoring = nil }
            do {
                let result = try await service.restore(file: file, progress: report())
                await refresh()
                message = result.restoredCount == 0 ? "كل ما في النسخة عندك أصلًا." : "رجع من النسخة " + counted(result.restoredCount, "سجل واحد", "سجلان", "سجلات", "سجلًا") + "."
            } catch {
                if Task.isCancelled || error is CancellationError { message = "أُلغيت الاستعادة، وبقيت بياناتك كما هي." }
                else { errorMessage = "لم تكتمل الاستعادة، وبقيت بياناتك كما هي. " + madarUserMessage(error) }
            }
        }
    }
    private func cancelRestore() {
        restoring?.cancel()
        Task { await service.cancel() }
    }
}
