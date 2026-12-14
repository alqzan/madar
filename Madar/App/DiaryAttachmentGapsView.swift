import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import MadarCore
import MadarData
import MadarDesign
import MadarCommands

// Owner's first priority (13 Dec 2026): «استكمال المرفقات» — the one place that lists every attachment the diary is missing, grouped by
// why, with a way from each to its day and to a source that can bring it back. Reached from the Day One import screen and from the
// place of a missing attachment on its page; nowhere else.

@MainActor struct AppDiaryAttachmentService {
    let app: AppSession
    private static let writer = "madar.app.attachmentRestore"
    private var diary: AppDiaryService { .init(app: app) }
    var files: MediaFileStore? { app.managedStore?.mediaFiles ?? MediaFileStore.shared }

    func gaps() throws -> [MediaGap] {
        try diary.authorizeRead()
        return try MediaGaps.list(ModelContext(app.container), store: files)
    }
    func ledger() -> MediaHealthLedger { files.map(MediaHealthLedger.load) ?? MediaHealthLedger() }
    func setLeftAsIs(_ id: UUID, _ left: Bool) {
        guard let files else { return }
        var ledger = MediaHealthLedger.load(files)
        if left { ledger.leftAsIs.insert(id) } else { ledger.leftAsIs.remove(id) }
        try? ledger.save(files)
    }
    /// What a chosen export can bring back of `gaps` (or of `only`).
    func plan(_ draft: DayOneImportDraft, gaps: [MediaGap], only: Set<UUID>? = nil) -> DayOneMediaRestore.Plan {
        DayOneMediaRestore.plan(gaps, source: draft.plan, only: only)
    }
    /// Restores in place, then opens what came back so the list and the page reflect what really opens.
    func restore(_ draft: DayOneImportDraft, plan: DayOneMediaRestore.Plan, progress: @escaping @MainActor @Sendable (DayOneImportProgress) -> Void) async throws -> DayOneMediaRestore.Report {
        try diary.authorizeRead()
        guard let files else { throw DayOneSourceError.storeNotReady }
        let pipeline = DayOneMediaPipeline(store: files, transcoder: DiaryMediaTranscoder()), verifier = SystemMediaOpenVerifier()
        let report = try await app.performLongDiaryImport { lease in
            try await DayOneMediaRestore.restore(plan, archive: draft.archive, media: pipeline, verifier: verifier,
                                                 control: DayOneImportControl(lease: lease, progress: progress), writer: Self.writer)
        }
        var ledger = MediaHealthLedger.load(files)
        _ = try? await MediaHealthCheck.check(ids: report.restored, context: ModelContext(app.container), store: files, verifier: verifier, ledger: &ledger)
        return report
    }
    /// The check after an import: only what that import brought in. It is remembered until it finishes, so closing the screen first
    /// only defers it to the next visit (`batch == nil` continues a remembered one).
    func checkImported(batch: UUID?) async -> MediaHealthCheck.Tally? {
        guard let files, let batch = batch ?? MediaHealthLedger.load(files).pendingImport else { return nil }
        guard let ids = try? MediaHealthCheck.importedIDs(batch: batch, context: ModelContext(app.container)), !ids.isEmpty else { return nil }
        try? MediaHealthLedger.update(files) { $0.pendingImport = batch }
        var ledger = MediaHealthLedger.load(files)
        // Already checked files (same bytes) are not opened again when a deferred check continues.
        let unchecked = ids.filter { id in ledger.checks[id] == nil }
        let tally = try? await MediaHealthCheck.check(ids: unchecked, context: ModelContext(app.container), store: files, verifier: SystemMediaOpenVerifier(), ledger: &ledger)
        guard !Task.isCancelled, tally != nil else { return nil }
        try? MediaHealthLedger.update(files) { if $0.pendingImport == batch { $0.pendingImport = nil } }
        var total = MediaHealthCheck.Tally()
        for id in ids { if let check = ledger.checks[id] { if check.opens { total.opened += 1 } else { total.failed += 1 } } }
        return total
    }
    /// One step of the full check; the cursor is saved after it.
    func scanStep() async throws -> MediaHealthCheck.ScanProgress {
        try diary.authorizeRead()
        guard let files else { throw DayOneSourceError.storeNotReady }
        var ledger = MediaHealthLedger.load(files)
        MediaHealthCheck.startScan(&ledger, now: Date())
        return try await MediaHealthCheck.scanStep(context: ModelContext(app.container), store: files, verifier: SystemMediaOpenVerifier(), ledger: &ledger, now: Date())
    }
    static func kindName(_ kind: String) -> String { ["photo": "صورة", "video": "مقطع", "audio": "تسجيل صوتي", "doc": "ملف"][kind] ?? "مرفق" }
    static func restoreTitle(_ kind: String) -> String { ["photo": "استعد الصورة", "video": "استعد المقطع", "audio": "استعد التسجيل"][kind] ?? "استعد المرفق" }
    static func icon(_ kind: String) -> String { ["photo": "photo", "video": "video", "audio": "waveform", "doc": "doc"][kind] ?? "paperclip" }
}

/// Choosing an export, its preview (how many can come back, how many it does not hold, how many are ambiguous), the restore and its
/// result. Shared by the gaps list (every gap) and a page's missing attachment (that one only).
@MainActor @Observable final class DiaryRestoreFlow {
    enum Phase { case idle, reading, ready(DayOneImportDraft, DayOneMediaRestore.Plan), restoring(DayOneImportProgress), done(DayOneMediaRestore.Report, notInSource: Int), failed(String) }
    var phase: Phase = .idle
    func read(_ url: URL, app: AppSession, gaps: [MediaGap], only: Set<UUID>?) {
        phase = .reading
        Task {
            do {
                let draft = try await AppDiaryImportService(app: app).open(url)
                phase = .ready(draft, AppDiaryAttachmentService(app: app).plan(draft, gaps: gaps, only: only))
            } catch { phase = .failed(AppDiaryImportService.message(error)) }
        }
    }
    func restore(app: AppSession) {
        guard case .ready(let draft, let plan) = phase else { return }
        phase = .restoring(.init())
        Task {
            defer { draft.access.close() }
            do {
                let report = try await AppDiaryAttachmentService(app: app).restore(draft, plan: plan) { [weak self] value in self?.phase = .restoring(value) }
                phase = .done(report, notInSource: plan.notInSource.count + plan.ambiguous.count)
            } catch { phase = .failed("توقّف الاستعادة. ما عاد قبلها بقي في مكانه، واختر الملف مرة أخرى لتكمل.") }
        }
    }
    func cancel() { if case .ready(let draft, _) = phase { draft.access.close() }; phase = .idle }
}

struct DiaryRestoreFlowCard: View {
    @Bindable var app: AppSession
    @Bindable var flow: DiaryRestoreFlow
    let gaps: [MediaGap]
    var only: Set<UUID>? = nil
    let finished: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var choosing = false
    private var digits: MadarNumberFormatter { AppDiaryService(app: app).digits }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch flow.phase {
            case .idle, .failed:
                Button { choose() } label: {
                    Label(only == nil ? "استعد من ملف تصدير داي ون" : "من ملف تصدير داي ون", systemImage: "doc.zipper")
                        .font(MadarTypography.body()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.madarPlain).accessibilityIdentifier("gaps-restore-choose")
                if case .failed(let message) = flow.phase { Text(message).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true) }
            case .reading:
                HStack(spacing: 10) { ProgressView(); Text("يقرأ الملف…").font(MadarTypography.caption()) }.frame(minHeight: 44)
            case .ready(_, let plan):
                VStack(alignment: .leading, spacing: 6) {
                    if plan.restorable > 0 { line(plan.restorable, "يمكن استعادتها من هذا الملف") }
                    if !plan.notInSource.isEmpty { line(plan.notInSource.count, "ليست في هذا الملف") }
                    if !plan.ambiguous.isEmpty { line(plan.ambiguous.count, "يذكرها الملف بأكثر من ملف، فتُركت") }
                }.accessibilityElement(children: .combine).accessibilityIdentifier("gaps-restore-preview")
                HStack(spacing: 12) {
                    if plan.restorable > 0 {
                        Button { flow.restore(app: app) } label: {
                            Text("استعد " + digits.string(plan.restorable)).font(MadarTypography.body()).padding(.horizontal, 18).frame(minHeight: 44)
                                .foregroundStyle(theme.background).background(theme.ink, in: .capsule)
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("gaps-restore-confirm")
                    }
                    Button { flow.cancel() } label: { Text(plan.restorable > 0 ? "ليس الآن" : "اختر ملفًا آخر").font(MadarTypography.caption()).frame(minHeight: 44) }
                        .buttonStyle(.madarPlain)
                }
            case .restoring(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    Text("يستعيد \(digits.string(progress.done)) من \(digits.string(progress.total))").font(MadarTypography.caption()).monospacedDigit()
                }.accessibilityIdentifier("gaps-restoring")
            case .done(let report, let notInSource):
                VStack(alignment: .leading, spacing: 6) {
                    line(report.restored.count, "عادت إلى مكانها وتُفتح")
                    ForEach(MediaGapReason.allCases.filter { report.rejected.values.contains($0) }, id: \.self) { reason in
                        line(report.rejected.values.filter { $0 == reason }.count, reason.text)
                    }
                    if notInSource > 0 { line(notInSource, "تحتاج ملفًا آخر") }
                }.accessibilityElement(children: .combine).accessibilityIdentifier("gaps-restore-done")
                    .task { finished() }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): flow.read(url, app: app, gaps: gaps, only: only)
            case .failure(let error): if !DiaryDayOnePickerFailure.isCancellation(error) { flow.phase = .failed("لم يُفتح الملف. جرّب اختياره مرة أخرى.") }
            }
        }
    }
    private func line(_ count: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(digits.string(count)).font(MadarTypography.section()).monospacedDigit()
            Text(text).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
        }
    }
    private func choose() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["MADAR_UI_STORE_ID"] != nil, let encoded = env["MADAR_UI_DAYONE_ZIP_B64"], let bytes = Data(base64Encoded: encoded) {
            let url = FileManager.default.temporaryDirectory.appending(path: "Restore.zip")
            if (try? bytes.write(to: url, options: .atomic)) != nil { flow.read(url, app: app, gaps: gaps, only: only); return }
        }
        #endif
        choosing = true
    }
}

/// «استكمال المرفقات».
struct DiaryAttachmentGapsView: View {
    @Bindable var app: AppSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @State private var gaps: [MediaGap] = []
    @State private var loaded = false
    @State private var flow = DiaryRestoreFlow()
    @State private var scan: MediaHealthCheck.ScanProgress?
    @State private var scanning: Task<Void, Never>?
    @State private var scanPaused = false
    @State private var openDay: GregorianDay?
    @State private var finding: DiaryDisplayMedia?
    private var service: AppDiaryAttachmentService { .init(app: app) }
    private var digits: MadarNumberFormatter { AppDiaryService(app: app).digits }
    private var open: [MediaGap] { gaps.filter { !$0.leftAsIs && $0.reason.restorable } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("استكمال المرفقات").font(.custom("thmanyahserifdisplay-Bold", size: 30, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                    if loaded {
                        Text(open.isEmpty ? "كل مرفقات دفترك في مكانها." : "ينقص دفترك " + arabicCount(open.count, ["مرفق واحد", "مرفقان", "مرفقات", "مرفقًا"], digits) + ". كل واحد تحت سببه، ومنه إلى يومه.")
                            .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("gaps-summary")
                    }
                    if !open.isEmpty { card { DiaryRestoreFlowCard(app: app, flow: flow, gaps: open) { reload() } } }
                    card { scanCard }
                    ForEach(groups, id: \.0) { reason, items in section(reason, items) }
                    let left = gaps.filter(\.leftAsIs)
                    if !left.isEmpty { leftSection(left) }
                }.padding(.horizontal, 21).padding(.top, 4).padding(.bottom, 32)
            }
            .background(theme.background).foregroundStyle(theme.ink).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { HStack(spacing: 6) { Image(systemName: "chevron.backward"); Text("رجوع").font(MadarTypography.body()) } }.accessibilityIdentifier("gaps-close") } }
            .tint(theme.accent).toolbarBackground(theme.background, for: .navigationBar)
            .task {
                reload(); if service.ledger().scanning { scanPaused = true }
                if service.ledger().pendingImport != nil { _ = await service.checkImported(batch: nil); reload() }
            }
            .onDisappear { scanning?.cancel() }
            .sheet(isPresented: Binding(get: { openDay != nil }, set: { if !$0 { openDay = nil; reload() } })) {
                if let openDay { DiaryDayView(app: app, day: openDay).environment(\.roomTheme, theme).madarSheetErrorAlert(app) }
            }
            .sheet(item: $finding, onDismiss: reload) { media in DiaryMissingPhotoSheet(app: app, media: media, filled: reload).environment(\.roomTheme, theme) }
        }
    }
    private var groups: [(MediaGapReason, [MediaGap])] {
        Dictionary(grouping: gaps.filter { !$0.leftAsIs }, by: \.reason).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    @ViewBuilder private var scanCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let scanning, !scanning.isCancelled, let scan {
                ProgressView(value: Double(scan.done), total: Double(max(scan.total, 1)))
                HStack {
                    Text("فُحص \(digits.string(scan.done)) من \(digits.string(scan.total))").font(MadarTypography.caption()).monospacedDigit()
                    Spacer()
                    Button { pauseScan() } label: { Text("أوقف مؤقتًا").font(MadarTypography.caption()).frame(minHeight: 44) }.buttonStyle(.madarPlain).accessibilityIdentifier("gaps-scan-pause")
                }
            } else {
                Button { startScan() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(scanPaused ? "تابع فحص المرفقات" : "افحص كل المرفقات", systemImage: "checkmark.shield").font(MadarTypography.body())
                        Text(scanPaused ? "يكمل من حيث توقّف." : "يفتح كل ملف ليتأكد أنه يُعرض. يمكن إيقافه ومتابعته لاحقًا.")
                            .font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.madarPlain).accessibilityIdentifier("gaps-scan")
            }
        }
    }
    private func section(_ reason: MediaGapReason, _ items: [MediaGap]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(reason.text).font(MadarTypography.section())
                Spacer()
                Text(digits.string(items.count)).font(MadarTypography.caption()).monospacedDigit().foregroundStyle(theme.color("ink3Text"))
            }.padding(.bottom, 4)
            ForEach(items) { gap in row(gap) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("gaps-group-" + reason.rawValue)
    }
    private func row(_ gap: MediaGap, left: Bool = false) -> some View {
        HStack(spacing: 12) {
            Button { openDay = try? GregorianDay(gap.dayKey) } label: {
                HStack(spacing: 12) {
                    Image(systemName: AppDiaryAttachmentService.icon(gap.kind)).frame(width: 24).foregroundStyle(theme.color("ink3Text"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppDiaryAttachmentService.kindName(gap.kind)).font(MadarTypography.body())
                        if let day = try? GregorianDay(gap.dayKey) { MadarDateLabel(app.dateLabels(day, first: app.diaryFirstCalendar), primaryFont: DiaryType.label, secondaryFont: MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")) }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 52).contentShape(.rect)
            }.buttonStyle(.madarPlain).accessibilityIdentifier("gaps-open-day")
            Menu {
                Button { openDay = try? GregorianDay(gap.dayKey) } label: { Label("افتح اليوم", systemImage: "book") }
                if gap.kind == "photo", gap.reason != .waitingForCloud, gap.reason != .doesNotOpen, gap.reason != .lostOnDevice {
                    Button { finding = .init(id: gap.id, entryID: gap.entryID.uuidString, kind: "missing", contentType: "photo", data: Data(), duration: nil) } label: { Label("ابحث عنها في صورك", systemImage: "photo.on.rectangle") }
                }
                if left { Button { service.setLeftAsIs(gap.id, false); reload() } label: { Label("أعِده إلى القائمة", systemImage: "arrow.uturn.backward") } }
                else { Button { service.setLeftAsIs(gap.id, true); reload() } label: { Label("اتركه كما هو", systemImage: "checkmark") } }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("خيارات " + AppDiaryAttachmentService.kindName(gap.kind)).accessibilityIdentifier("gaps-row-menu")
        }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private func leftSection(_ items: [MediaGap]) -> some View {
        DisclosureGroup {
            ForEach(items) { gap in row(gap, left: true) }
        } label: {
            Text("تركتها كما هي: " + digits.string(items.count)).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).frame(minHeight: 44)
        }.accessibilityIdentifier("gaps-left")
    }
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).stroke(theme.line) }
    }
    private func reload() {
        gaps = (try? service.gaps()) ?? []
        loaded = true
    }
    private func startScan() {
        scanPaused = false
        scanning = Task {
            while !Task.isCancelled {
                guard let step = try? await service.scanStep() else { break }
                scan = step
                if step.finished { break }
            }
            if !Task.isCancelled { scanning = nil; scan = nil; reload() }
        }
    }
    private func pauseScan() { scanning?.cancel(); scanning = nil; scan = nil; scanPaused = true; reload() }
}

/// A missing or unreadable attachment in its own place on the page: what it was, why it is not here, and one way to bring it back.
/// No repeated warning: the rest of the entry reads as it is.
struct DiaryMediaGapSlot: View {
    @Bindable var app: AppSession
    let media: DiaryDisplayMedia
    var onRetry: (() -> Void)? = nil
    var onFilled: (() -> Void)? = nil
    @Environment(\.roomTheme) private var theme
    @State private var restoring = false
    /// `contentType` carries the medium's kind for a gap (it has no bytes and no type of its own).
    private var kind: String { media.contentType }
    private var reason: MediaGapReason {
        MediaGapReason(rawValue: media.availability) ?? (media.availability == "waitingCloud" ? .waitingForCloud : media.kind == "missing" ? .unknown : .lostOnDevice)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(reason.text).font(MadarTypography.caption()).fixedSize(horizontal: false, vertical: true) }
                icon: { Image(systemName: reason == .waitingForCloud ? "icloud.and.arrow.down" : AppDiaryAttachmentService.icon(kind)) }
                .foregroundStyle(theme.secondaryInk)
            if reason == .waitingForCloud {
                if let onRetry {
                    Button { onRetry() } label: {
                        Label("أعِد المحاولة", systemImage: "arrow.clockwise").font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-media-retry-" + media.id.uuidString)
                }
            } else {
                Button { restoring = true } label: {
                    Label(AppDiaryAttachmentService.restoreTitle(kind), systemImage: "arrow.down.doc").font(DiaryType.label).foregroundStyle(theme.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-media-restore")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("diary-media-gap-" + reason.rawValue)
        .sheet(isPresented: $restoring) {
            DiaryRestoreAttachmentSheet(app: app, media: media, reason: reason, filled: { onFilled?() }).environment(\.roomTheme, theme)
        }
    }
}

/// Bringing back one attachment: from the Day One export (this one only), from the Photos library (a photo the export never carried),
/// or leaving it as it is.
struct DiaryRestoreAttachmentSheet: View {
    @Bindable var app: AppSession
    let media: DiaryDisplayMedia
    let reason: MediaGapReason
    let filled: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var flow = DiaryRestoreFlow()
    @State private var gap: [MediaGap] = []
    @State private var findingPhoto = false
    private var kind: String { media.contentType }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(AppDiaryAttachmentService.restoreTitle(kind)).font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
                    Text(reason.text).font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        DiaryRestoreFlowCard(app: app, flow: flow, gaps: gap, only: [media.id]) { filled() }
                        if media.kind == "missing", kind == "photo" {
                            Divider().overlay(theme.line)
                            Button { findingPhoto = true } label: {
                                Label("من صورك", systemImage: "photo.on.rectangle").font(MadarTypography.body()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-restore-photos")
                        }
                        Divider().overlay(theme.line)
                        Button { AppDiaryAttachmentService(app: app).setLeftAsIs(media.id, true); dismiss() } label: {
                            Label("اتركه كما هو", systemImage: "checkmark").font(MadarTypography.body()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-restore-leave")
                    }.padding(16).background(theme.surface, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).stroke(theme.line) }
                }.padding(21)
            }
            .background(theme.background).foregroundStyle(theme.ink)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("تمّ") { dismiss() }.accessibilityIdentifier("diary-restore-close") } }
            .task { gap = ((try? AppDiaryAttachmentService(app: app).gaps()) ?? []).filter { $0.id == media.id } }
            .sheet(isPresented: $findingPhoto) {
                DiaryMissingPhotoSheet(app: app, media: media, filled: { filled(); dismiss() }).environment(\.roomTheme, theme)
            }
        }.presentationDetents([.medium, .large])
    }
}

/// The way into «استكمال المرفقات» from the Day One import screen, shown only when there is something to complete. Under a finished
/// import it first opens what that import brought in and says how many opened (owner, 13 Dec 2026: after an import, check the new files).
struct DiaryAttachmentGapsEntry: View {
    @Bindable var app: AppSession
    var batch: UUID? = nil
    @Environment(\.roomTheme) private var theme
    @State private var count: Int?
    @State private var tally: MediaHealthCheck.Tally?
    @State private var checking = false
    @State private var open = false
    private var service: AppDiaryAttachmentService { .init(app: app) }
    private var digits: MadarNumberFormatter { AppDiaryService(app: app).digits }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if checking {
                HStack(spacing: 10) { ProgressView(); Text("يتأكد أن المرفقات الجديدة تُفتح…").font(MadarTypography.caption()) }.frame(minHeight: 30)
            } else if let tally, tally.opened + tally.failed > 0 {
                Text("تُفتح \(digits.string(tally.opened)) من \(digits.string(tally.opened + tally.failed)) من المرفقات الجديدة" + (tally.failed > 0 ? "، و\(digits.string(tally.failed)) لا يُفتح" : ""))
                    .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dayone-done-opened")
            }
            if let count, count > 0 {
                Button { open = true } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("استكمال المرفقات").font(MadarTypography.body())
                            Text("ينقص دفترك " + arabicCount(count, ["مرفق واحد", "مرفقان", "مرفقات", "مرفقًا"], digits))
                                .font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.backward").font(.caption)
                    }.frame(minHeight: 52).contentShape(.rect)
                }.buttonStyle(.madarPlain).accessibilityElement(children: .combine).accessibilityIdentifier("dayone-gaps")
            }
        }
        .task(id: batch) {
            if batch != nil || service.ledger().pendingImport != nil {
                checking = true
                tally = await service.checkImported(batch: batch)
                checking = false
            }
            reload()
        }
        .sheet(isPresented: $open, onDismiss: reload) { DiaryAttachmentGapsView(app: app).environment(\.roomTheme, theme).presentationDetents([.large]) }
    }
    private func reload() { count = ((try? service.gaps()) ?? []).filter { !$0.leftAsIs && $0.reason.restorable }.count }
}
