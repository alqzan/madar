import SwiftUI
import UniformTypeIdentifiers
import MadarCore
import MadarDesign
import MadarCommands

/// notes-app/12-import «من داي ون»: choose the export → preview → «استورد» → result with one undo.
struct DiaryDayOneImportView: View {
    @Bindable var app: AppSession
    /// A file already chosen (the old app's diary, converted); read once on appear instead of asking for one.
    var initialURL: URL? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var choosing = false
    @State private var reading = false
    @State private var draft: DayOneImportDraft?
    @State private var preview: DayOnePreview?
    @State private var choice = DayOneMerge.Choice.automatic
    /// The running import (P5): progress, pauses and controls. Nil before «استورد» and after it ends.
    @State private var run: DayOneImportRun?
    @State private var rootBlockerID = UUID()
    @State private var receipt: DayOneReceipt?
    @State private var undone = false
    @State private var failure: String?
    @State private var openDay: GregorianDay?
    /// A stopped import of an earlier visit, offered as «تابع الاستيراد».
    @State private var saved: DayOneImportSessionRecord?
    /// The batch to continue when the chosen file is the one `saved` names (same fileHash).
    @State private var resuming: UUID?
    @State private var freeBytes: Int?
    @State private var confirmCancel = false
    private var service: AppDiaryImportService { .init(app: app) }
    private var diary: AppDiaryService { .init(app: app) }
    private var digits: MadarNumberFormatter { diary.digits }
    private var first: FirstCalendar { FirstCalendar(rawValue: app.string("notes.calendarFirst")) ?? .gregorian }
    private var running: Bool { run != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("من داي ون").font(.custom("thmanyahserifdisplay-Bold", size: 32, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                    Text("صدّر دفترك من داي ون بصيغة JSON، واختر الملف. تُوضع كل صفحة في يومها، وفي مكانها بين الصلوات بحسب وقتها.")
                        .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).lineSpacing(6).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
                    if let receipt { result(receipt) }
                    else if undone { undoneCard }
                    else if let run { DayOneImportRunningView(run: run, digits: digits, confirmCancel: $confirmCancel) }
                    else if let draft, let preview { previewCards(draft, preview) }
                    else {
                        if let saved { resumeCard(saved) }
                        picker
                        DiaryAttachmentGapsEntry(app: app)
                    }
                    if let failure { Text(failure).font(MadarTypography.caption()).foregroundStyle(theme.ink).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(theme.surface, in: .rect(cornerRadius: 14)).accessibilityIdentifier("dayone-failure") }
                }.padding(.horizontal, 21).padding(.top, 4).padding(.bottom, 32)
            }
            .background(theme.background).foregroundStyle(theme.ink).navigationBarTitleDisplayMode(.inline)
            // While it runs there is no way out but pause or cancel: the back button is hidden, not greyed.
            .toolbar { if !running { ToolbarItem(placement: .topBarLeading) { Button { close() } label: { HStack(spacing: 6) { Image(systemName: "chevron.backward"); Text("رجوع").font(MadarTypography.body()) } }.accessibilityIdentifier("dayone-close") } } }
            .tint(theme.accent).toolbarBackground(theme.background, for: .navigationBar)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
                switch result {
                case .success(let url): read(url)
                case .failure(let error):
                    if DiaryDayOnePickerFailure.isCancellation(error) { failure = nil }
                    else { failure = "لم يُفتح الملف. جرّب اختياره مرة أخرى." }
                }
            }
            .task {
                saved = service.continuableRecord()
                if let initialURL, draft == nil, preview == nil { read(initialURL) }
            }
            .onChange(of: choice) { _, value in
                guard let draft else { return }
                do { preview = try service.preview(draft, choice: value); failure = nil }
                catch { failure = "تعذّرت قراءة المعاينة بهذا الاختيار. جرّب اختيارًا آخر." }
            }
            // P5: leaving the app pauses the import (it continues on return); a chosen file and its preview stay as they were.
            .onChange(of: phase) { _, value in
                if let run, value != .inactive { run.setBackground(value == .background) }
                if value == .active, run == nil, draft != nil { freeBytes = service.availableBytes() }
            }
            // Mid-import the folder is still being read: no swipe away, and nothing is discarded under it.
            .madarSheetLock(saving: running)
            // A «madar://notes» link during the import waits: closing the cover would drop its receipt and undo.
            .onChange(of: running, initial: true) { _, running in app.setDiaryRootDraftBlocker(rootBlockerID, active: running) }
            .onDisappear { app.setDiaryRootDraftBlocker(rootBlockerID, active: false); if run == nil { service.discard(draft) } }
            .confirmationDialog("إيقاف الاستيراد؟", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("أوقف الاستيراد", role: .destructive) { run?.cancel() }
                Button("تابع النقل", role: .cancel) {}
            } message: {
                Text("ما نُقل حتى الآن يبقى في دفترك. تستطيع متابعته لاحقًا من الملف نفسه دون تكرار، أو التراجع عنه.")
            }
            .sheet(isPresented: Binding(get: { openDay != nil }, set: { if !$0 { openDay = nil } })) { if let openDay { DiaryDayView(app: app, day: openDay).environment(\.roomTheme, theme).madarSheetErrorAlert(app) } }
        }
    }

    // MARK: canonical first state
    private var picker: some View {
        Button { choose() } label: {
            HStack(spacing: 14) {
                Image(systemName: reading ? "hourglass" : "doc").font(.system(size: 20, weight: .regular)).frame(width: 28)
                VStack(alignment: .leading, spacing: 5) {
                    Text(reading ? "يقرأ الملف…" : "اختر ملف التصدير").font(MadarTypography.section())
                    Text("Journal.zip").font(MadarTypography.caption()).foregroundStyle(theme.color("ink3Text")).environment(\.layoutDirection, .leftToRight)
                }
                Spacer(minLength: 0)
                if reading { ProgressView() }
            }
            .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            .background(theme.surface.opacity(0.55), in: .rect(cornerRadius: 3))
            .overlay { RoundedRectangle(cornerRadius: 3).stroke(theme.color("ink3Text").opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            .contentShape(.rect)
        }.buttonStyle(.madarPlain).disabled(reading).accessibilityIdentifier("dayone-choose")
    }

    // MARK: preview (N01: counts, days, media, missing, duplicates — nothing written before «استورد»)
    private func previewCards(_ draft: DayOneImportDraft, _ p: DayOnePreview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                HStack(spacing: 10) { Image(systemName: "doc.zipper"); Text(draft.fileName).font(MadarTypography.caption()).lineLimit(1).truncationMode(.middle).environment(\.layoutDirection, .leftToRight); Spacer(minLength: 0); Text(journalsLabel(draft)).font(MadarTypography.caption()).foregroundStyle(theme.color("ink3Text")) }
                Divider().overlay(theme.line)
                HStack(alignment: .firstTextBaseline, spacing: 26) {
                    metric(p.writes, "المدخلات", id: "dayone-preview-entries")
                    metric(p.days.count, "الأيام", id: "dayone-preview-days")
                    metric(p.mediaFound.values.reduce(0, +), "المرفقات", id: "dayone-preview-media")
                }
                if let from = p.days.first, let to = p.days.last {
                    Divider().overlay(theme.line)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) { Text("من").font(DiaryType.label).foregroundStyle(theme.color("ink3Text")); MadarDateLabel(diary.dateLabels(from, first: first)) }
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 4) { Text("إلى").font(DiaryType.label).foregroundStyle(theme.color("ink3Text")); MadarDateLabel(diary.dateLabels(to, first: first)) }
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("dayone-preview-range")
                }
            }
            if !p.mediaFound.isEmpty || !p.mediaMissing.isEmpty || !p.mediaTooLarge.isEmpty {
                card {
                    sectionTitle("المرفقات")
                    ForEach(["photo", "audio", "video", "doc"], id: \.self) { kind in
                        if let n = p.mediaFound[kind] { row(kindName(kind), digits.string(n)) }
                    }
                    if !p.mediaMissing.isEmpty {
                        Divider().overlay(theme.line)
                        Label { Text(missingSentence(p.mediaMissing)).font(MadarTypography.caption()) } icon: { Image(systemName: "exclamationmark.circle") }
                            .foregroundStyle(theme.color("accentText")).accessibilityIdentifier("dayone-preview-missing")
                    }
                    if !p.mediaTooLarge.isEmpty {
                        Divider().overlay(theme.line)
                        Label { Text(missingSentence(p.mediaTooLarge, lead: "أكبر من أن يُنقل: ")).font(MadarTypography.caption()) } icon: { Image(systemName: "externaldrive.badge.exclamationmark") }
                            .foregroundStyle(theme.color("accentText")).accessibilityIdentifier("dayone-preview-too-large")
                    }
                    if !p.mediaMissing.isEmpty || !p.mediaTooLarge.isEmpty {
                        Text("تدخل المدخلة كما هي بعلامة «مرفق ناقص»، ولا يُختلق ملف.").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                    }
                }
            }
            if !p.tags.isEmpty {
                card {
                    sectionTitle("الوسوم")
                    Text(p.tags.map { "#" + $0 }.joined(separator: "  ")).font(MadarTypography.body()).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("dayone-preview-tags")
                    Text(p.tagBackfill > 0 ? "تُستعاد وسوم المدخلات القديمة من الملف الأصلي، وتبقى كتاباتك كما هي." : "تبقى كل الوسوم مع النجمة والطقس في ملف داي ون الأصلي المحفوظ معها.")
                        .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).fixedSize(horizontal: false, vertical: true)
                }
            }
            if p.tagBackfill > 0 {
                card {
                    sectionTitle("استعادة الوسوم المحفوظة")
                    row("مدخلات", digits.string(p.tagBackfill))
                    Text("سيُضاف حقل الوسوم فقط؛ نصوصك ومرفقاتك تبقى كما هي، ويمكنك التراجع عن الاستعادة.")
                        .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dayone-preview-tag-backfill")
                }
            }
            let skippedRows = skipped(p)
            if !skippedRows.isEmpty {
                card {
                    sectionTitle("لن يُستورد")
                    ForEach(skippedRows, id: \.0) { row($0.0, digits.string($0.1)) }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("dayone-preview-skipped")
            }
            if p.changed > 0 {
                card {
                    sectionTitle("عُدّلت في داي ون بعد استيرادها")
                    row("مدخلات", digits.string(p.changed))
                    ForEach([(DayOneMerge.Choice.automatic, "حدّثها إن لم أعدّلها هنا، وإلا أبقِ الاثنتين"), (.update, "حدّثها"), (.keepMine, "أبقِ نسختي"), (.keepBoth, "احتفظ بالاثنتين")], id: \.0) { value, title in
                        Button { choice = value } label: { HStack { Text(title).font(MadarTypography.body()); Spacer(); Image(systemName: choice == value ? "checkmark.circle.fill" : "circle").foregroundStyle(choice == value ? theme.accent : theme.line) }.frame(minHeight: 44).contentShape(.rect) }
                            .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-choice-" + value.rawValue)
                    }
                }
            }
            if let estimate = p.estimate, p.writes > 0 { estimateCard(estimate, alreadyHere: p.mediaAlreadyHere) }
            let short = p.writes > 0 && spaceShort(p.estimate)
            if short, let estimate = p.estimate {
                card {
                    Label { Text("المساحة الحرة في الآيفون \(DayOneImportText.bytes(freeBytes ?? 0, digits: digits))، ويحتاج الاستيراد قرابة \(DayOneImportText.bytes(estimate.requiredFreeBytes, digits: digits)) ليعمل مطمئنًا. أفرغ مساحة ثم افحصها مرة أخرى.").font(MadarTypography.caption()).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "externaldrive.badge.exclamationmark") }
                        .foregroundStyle(theme.color("accentText")).accessibilityIdentifier("dayone-space-short")
                    Button { freeBytes = service.availableBytes() } label: { Text("أعد فحص المساحة").font(MadarTypography.body()).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                        .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-space-recheck")
                }
            } else if p.writes > 0 {
                Button { commit(draft) } label: { Text(resuming == nil ? "استورد" : "تابع الاستيراد").font(DiaryType.heading).frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(theme.background).background(theme.ink, in: .capsule) }
                    .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-confirm")
                Text(resuming == nil ? "لا يُكتب شيء في دفترك قبل أن تضغط «استورد»، ويمكنك التراجع بعده." : "يكمل من حيث توقّف، فلا يُنقل مرفق مرتين، ويبقى للاستيراد كله تراجع واحد.")
                    .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).frame(maxWidth: .infinity).multilineTextAlignment(.center)
            } else {
                Text("كل ما في هذا الملف موجود في دفترك من قبل. لا شيء جديد.").font(MadarTypography.body()).accessibilityIdentifier("dayone-nothing-new")
            }
            Button { reset(); choose() } label: { Text("اختر ملفًا آخر").font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("dayone-choose-again")
        }
    }

    // MARK: result + one undo
    private func result(_ r: DayOneReceipt) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                let restoredTags = r.summary.restoredTags ?? 0
                let importedEntries = r.summary.added + r.summary.keptBoth + r.summary.updated
                let title = r.status == "partial" ? "دخلت صفحاتك، وبعض المرفقات ناقصة" : restoredTags > 0 && importedEntries == 0 ? "استُعيدت وسوم مذكراتك" : "دخلت صفحاتك إلى دفترك"
                HStack(spacing: 10) { Image(systemName: "checkmark.seal"); Text(title).font(MadarTypography.section()) }.accessibilityIdentifier("dayone-done")
                Divider().overlay(theme.line)
                if importedEntries > 0 || r.summary.days > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 26) {
                        if r.summary.added + r.summary.keptBoth > 0 { metric(r.summary.added + r.summary.keptBoth, "الجديدة", id: "dayone-done-added") }
                        if r.summary.updated > 0 { metric(r.summary.updated, "المحدَّثة", id: "dayone-done-updated") }
                        if r.summary.days > 0 { metric(r.summary.days, "الأيام", id: "dayone-done-days") }
                    }
                }
                if restoredTags > 0 {
                    Divider().overlay(theme.line)
                    metric(restoredTags, "استُعيدت وسومها", id: "dayone-done-tags-restored")
                }
                if !r.summary.missing.isEmpty {
                    Divider().overlay(theme.line)
                    Text(missingSentence(Dictionary(grouping: r.summary.missing, by: \.kind).mapValues(\.count))).font(MadarTypography.caption()).foregroundStyle(theme.color("accentText"))
                }
                if !r.summary.tooLarge.isEmpty {
                    Text(missingSentence(Dictionary(grouping: r.summary.tooLarge, by: \.kind).mapValues(\.count), lead: "أكبر من أن يُنقل: ")).font(MadarTypography.caption()).foregroundStyle(theme.color("accentText"))
                }
                if let left = r.summary.leftInExport, !left.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(missingSentence(Dictionary(grouping: left, by: \.kind).mapValues(\.count), lead: "بقي في تصدير داي ون: ")).font(MadarTypography.caption()).foregroundStyle(theme.color("accentText"))
                        Text("كل واحد منها أكبر من \(DayOneImportText.bytes(MediaTranscodeSettings().failureKeepMaxBytes, digits: digits)) وتعذّر تصغيره، فلم يُنسخ. احتفظ بملف التصدير، وأعد الاستيراد منه لاحقًا ليحاول مرة أخرى.")
                            .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("dayone-done-left-in-export")
                }
                DiaryAttachmentGapsEntry(app: app, batch: r.batchID)
                if let read = r.summary.mediaBytesRead, let stored = r.summary.mediaBytesStored, read > 0 {
                    Divider().overlay(theme.line)
                    row("المرفقات في دفترك", read - stored >= 1_000_000 ? "\(DayOneImportText.bytes(stored, digits: digits)) بدل \(DayOneImportText.bytes(read, digits: digits))" : DayOneImportText.bytes(stored, digits: digits))
                        .accessibilityIdentifier("dayone-done-bytes")
                }
                if let last = r.summary.lastDay.flatMap({ try? GregorianDay($0) }) {
                    Divider().overlay(theme.line)
                    Button { openDay = last } label: {
                        HStack { VStack(alignment: .leading, spacing: 4) { Text("افتح آخر يوم وصل").font(MadarTypography.body()); MadarDateLabel(diary.dateLabels(last, first: first)) }; Spacer(); Image(systemName: "chevron.backward").font(.caption) }.contentShape(.rect)
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("dayone-open-day")
                }
            }
            Button { dismiss() } label: { Text("تمّ").font(DiaryType.heading).frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(theme.background).background(theme.ink, in: .capsule) }.buttonStyle(.madarPlain).accessibilityIdentifier("dayone-finish")
            Button { undo(r.batchID) } label: { Label("تراجع عن هذا الاستيراد", systemImage: "arrow.uturn.backward").font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 44) }.accessibilityIdentifier("dayone-undo")
        }
    }
    private var undoneCard: some View {
        card {
            Text("أُلغي الاستيراد. لم يبقَ منه شيء في دفترك، وما كتبته بنفسك لم يُمسّ.").font(MadarTypography.body()).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("dayone-undone")
            Button { undone = false; choose() } label: { Text("اختر ملفًا").font(MadarTypography.caption()).frame(minHeight: 44).contentShape(Rectangle()) }
        }
    }

    // MARK: pieces
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).stroke(theme.line) }
    }
    private func sectionTitle(_ text: String) -> some View { Text(text).font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")) }
    private func metric(_ value: Int, _ label: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(digits.string(value)).font(.custom("thmanyahserifdisplay-Bold", size: 28, relativeTo: .title)).monospacedDigit()
            Text(label).font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
        }.accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }
    private func row(_ title: String, _ value: String) -> some View {
        HStack { Text(title).font(MadarTypography.body()); Spacer(); Text(value).font(MadarTypography.body()).monospacedDigit() }.frame(minHeight: 30)
    }
    private func kindName(_ kind: String) -> String { ["photo": "صور", "audio": "تسجيلات صوتية", "video": "مقاطع", "doc": "ملفات PDF"][kind] ?? "مرفقات" }
    private func missingSentence(_ missing: [String: Int], lead: String = "لم توجد في الملف: ") -> String {
        let parts = ["photo", "audio", "video", "doc"].compactMap { kind in missing[kind].map { kindName(kind) + ": " + digits.string($0) } }
        return lead + parts.joined(separator: "، ")
    }
    private func journalsLabel(_ draft: DayOneImportDraft) -> String {
        arabicCount(draft.plan.journals.count, ["دفتر واحد", "دفتران", "دفاتر", "دفترًا"], digits)
    }
    private func skipped(_ p: DayOnePreview) -> [(String, Int)] {
        let count = { (reason: DayOneSkip.Reason) in p.skipped.filter { $0.reason == reason }.count }
        return [("موجودة في دفترك كما هي", p.same), ("أبقيت نسختك منها", p.keepMine), ("حذفتها من دفترك من قبل", p.deletedHere),("مكررة داخل الملف", count(.duplicateInFile)), ("من تصدير مدار نفسه", count(.madarExport)),
                ("فارغة بلا نص ولا مرفق", count(.empty)), ("بلا معرّف أو تاريخ", count(.noIdentity) + count(.noDate))].filter { $0.1 > 0 }
    }

    // MARK: P4 estimate and P5 resume
    /// What the import will cost: the export's attachments, what they become in the diary, how long and how much free space.
    private func estimateCard(_ e: ImportEstimate, alreadyHere: Int) -> some View {
        card {
            sectionTitle("حجم النقل")
            row("المرفقات في الملف", DayOneImportText.bytes(e.sourceBytes, digits: digits))
            row("تصير في دفترك قرابة", DayOneImportText.bytes(e.estimatedOutputBytes, digits: digits))
            row("المدة", DayOneImportText.duration(e.estimatedSeconds, digits: digits))
            if alreadyHere > 0 { row("في دفترك من قبل فلا تُنقل", digits.string(alreadyHere)) }
            Text("تُضغط الصور (إلى \(digits.string(MediaTranscodeSettings().photoMaxLongSide)) نقطة في ضلعها الأطول) والمقاطع (إلى دقة \(digits.string(540)))، ويبقى ما هو صغير كما هو. أبقِ مدار مفتوحًا والآيفون على الشاحن.")
                .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("dayone-preview-estimate")
    }
    private func spaceShort(_ estimate: ImportEstimate?) -> Bool {
        guard let estimate, let freeBytes else { return false }
        return freeBytes < estimate.requiredFreeBytes
    }
    private func resumeCard(_ record: DayOneImportSessionRecord) -> some View {
        card {
            HStack(spacing: 10) { Image(systemName: "arrow.clockwise"); Text("استيراد لم يكتمل").font(MadarTypography.section()) }
            Text(record.fileName).font(MadarTypography.caption()).lineLimit(1).truncationMode(.middle).environment(\.layoutDirection, .leftToRight).frame(maxWidth: .infinity, alignment: .leading)
            if record.total > 0 {
                ProgressView(value: Double(min(record.done, record.total)), total: Double(record.total)).tint(theme.accent)
                Text("نُقل \(digits.string(record.done)) من \(digits.string(record.total)) مرفقًا. يكمل الباقي دون تكرار.").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
            }
            Button { continueSaved(record) } label: { Text("تابع الاستيراد").font(DiaryType.heading).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(theme.background).background(theme.ink, in: .capsule) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-resume")
            Button { DayOneImportSessionRecord.clear(); saved = nil } label: { Text("لا أريد متابعته").font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-resume-forget")
        }.accessibilityIdentifier("dayone-resume-card")
    }

    // MARK: actions
    private func choose() {
        failure = nil
        #if DEBUG
        // UI tests hand the bundled synthetic export straight in; the system picker is never driven.
        let env = ProcessInfo.processInfo.environment
        if env["MADAR_UI_STORE_ID"] != nil, let encoded = env["MADAR_UI_DAYONE_ZIP_B64"], let bytes = Data(base64Encoded: encoded) {
            let url = FileManager.default.temporaryDirectory.appending(path: "Journal.zip")
            if (try? bytes.write(to: url, options: .atomic)) != nil { read(url); return }
        }
        #endif
        choosing = true
    }
    /// The saved file when it can still be reached; otherwise the picker, and choosing the same export continues it.
    private func continueSaved(_ record: DayOneImportSessionRecord) {
        if let url = service.resolve(record) { read(url) } else { choose() }
    }
    private func read(_ url: URL) {
        reading = true; failure = nil
        Task { @MainActor in
            defer { reading = false }
            do {
                let opened = try await service.open(url)
                service.discard(draft); draft = opened; choice = .automatic
                // The same export (same central directory) as the stopped import: continue its batch.
                resuming = saved?.fileHash == opened.fileHash ? saved?.batchID : nil
                freeBytes = service.availableBytes()
                preview = try service.preview(opened, choice: .automatic)
            }
            catch { failure = AppDiaryImportService.message(error) }
        }
    }
    private func commit(_ draft: DayOneImportDraft) {
        failure = nil
        let record = service.startRecord(for: draft, resuming: resuming)
        record.save()
        let run = DayOneImportRun(record: record, estimatedSeconds: preview?.estimate?.estimatedSeconds)
        self.run = run
        Task { @MainActor in
            defer { run.stopObserving(); self.run = nil }
            do {
                receipt = try await service.commit(draft, choice: choice, run: run, resuming: resuming)
                DayOneImportSessionRecord.clear(); saved = nil
                service.discard(draft); self.draft = nil; preview = nil; resuming = nil
            } catch {
                // What was saved stays, and the record offers «تابع الاستيراد» from the same file.
                saved = service.continuableRecord()
                failure = run.cancelled ? "أوقفت الاستيراد. ما نُقل منه صار في دفترك، وتستطيع متابعته من الملف نفسه متى شئت." : AppDiaryImportService.message(error)
                service.discard(draft); self.draft = nil; preview = nil; resuming = nil
            }
        }
    }
    private func undo(_ batch: UUID) {
        Task { @MainActor in
            do { try await service.undo(batch); receipt = nil; undone = true; saved = service.continuableRecord() }
            catch { failure = "لم يتم التراجع. أعد المحاولة." }
        }
    }
    private func reset() { service.discard(draft); draft = nil; preview = nil; choice = .automatic; resuming = nil }
    private func close() { if run == nil { reset(); dismiss() } }
}

/// P5: the import while it runs. The screen stays on (only here) and says what it is doing, what it saved and how long is left.
private struct DayOneImportRunningView: View {
    let run: DayOneImportRun
    let digits: MadarNumberFormatter
    @Binding var confirmCancel: Bool
    @Environment(\.roomTheme) private var theme

    var body: some View {
        let p = run.progress
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: run.isPaused ? "pause.circle" : "arrow.down.doc")
                    Text(run.isPaused ? "متوقّف مؤقتًا" : "ينقل دفترك").font(MadarTypography.section())
                }
                if p.total > 0 { ProgressView(value: Double(min(p.done, p.total)), total: Double(p.total)).tint(theme.accent) } else { ProgressView().tint(theme.accent) }
                if p.total > 0 {
                    Text("\(digits.string(p.done)) من \(digits.string(p.total)) مرفقًا").font(MadarTypography.body()).monospacedDigit()
                }
                if p.totalBytes > 0 {
                    Text("\(DayOneImportText.bytes(p.bytesRead, digits: digits)) من \(DayOneImportText.bytes(p.totalBytes, digits: digits))").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                }
                if p.bytesRead - p.bytesStored >= 1_000_000 {
                    Text("وفّر التصغير حتى الآن \(DayOneImportText.bytes(p.bytesRead - p.bytesStored, digits: digits))").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                }
                if !run.isPaused {
                    Text(stepText(p)).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).monospacedDigit()
                    if let left = run.secondsLeft, p.total > 0 {
                        Text("بقي " + DayOneImportText.duration(left, digits: digits)).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).stroke(theme.line) }
            .accessibilityElement(children: .combine).accessibilityIdentifier("dayone-importing")

            if let pause = run.pause {
                Label { Text(pauseText(pause)).font(MadarTypography.caption()).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: pauseIcon(pause)) }
                    .foregroundStyle(theme.color("accentText")).accessibilityIdentifier("dayone-paused")
            } else {
                Text("أبقِ مدار مفتوحًا وصِل الآيفون بالشاحن. تبقى الشاشة مضيئة ما دامت هذه الصفحة أمامك.")
                    .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).fixedSize(horizontal: false, vertical: true)
            }
            switch run.pause {
            case nil:
                Button { run.pauseByUser() } label: { Text("إيقاف مؤقت").font(DiaryType.heading).frame(maxWidth: .infinity, minHeight: 52).overlay { Capsule().stroke(theme.ink) }.contentShape(.capsule) }
                    .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-pause")
            case .user?, .lowDisk?:
                Button { run.resumeByUser() } label: { Text("تابع").font(DiaryType.heading).frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(theme.background).background(theme.ink, in: .capsule) }
                    .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-continue")
            default:
                EmptyView()
            }
            Button { confirmCancel = true } label: { Text("أوقف الاستيراد").font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("dayone-cancel")
        }
        .onAppear { setIdleTimer(true) }
        .onDisappear { setIdleTimer(false) }
    }

    private func setIdleTimer(_ off: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = off
        #endif
    }
    private func stepText(_ p: DayOneImportProgress) -> String {
        switch p.step {
        case .preparing: "يستعدّ…"
        case .photo: "يصغّر صورة…"
        case .video: p.stepFraction.map { "يضغط مقطعًا: \(digits.string(Int(($0 * 100).rounded())))٪" } ?? "يضغط مقطعًا…"
        case .audio: "يحوّل تسجيلًا صوتيًا…"
        case .document: "ينسخ ملفًا…"
        case .missing: "يتجاوز مرفقًا ناقصًا…"
        case .saving: "يحفظ في دفترك…"
        case .finishing: "يضع الصفحات في أيامها…"
        }
    }
    private func pauseText(_ pause: DayOneImportRun.Pause) -> String {
        switch pause {
        case .user: "أوقفته مؤقتًا. ما نُقل محفوظ، ويكمل من حيث توقّف حين تضغط «تابع»."
        case .background: "توقّف حين خرجت من مدار، ويكمل حين تعود. المقطع الذي كان يُضغط يبدأ من أوله."
        case .heat: "الآيفون ساخن، فتوقّف الضغط حتى يبرد، ثم يكمل وحده."
        case .lowPower: "وضع توفير الطاقة يعمل، فتوقّف الاستيراد. يكمل وحده حين تطفئه."
        case let .lowDisk(needed, available): "المساحة الحرة \(DayOneImportText.bytes(available, digits: digits))، ويحتاج \(DayOneImportText.bytes(needed, digits: digits)) ليكمل. أفرغ مساحة ثم اضغط «تابع»."
        }
    }
    private func pauseIcon(_ pause: DayOneImportRun.Pause) -> String {
        switch pause {
        case .user: "pause.circle"
        case .background: "moon"
        case .heat: "thermometer.high"
        case .lowPower: "battery.25percent"
        case .lowDisk: "externaldrive.badge.exclamationmark"
        }
    }
}

enum DiaryDayOnePickerFailure {
    static func isCancellation(_ error: Error) -> Bool {
        let value = error as NSError
        return (value.domain == NSCocoaErrorDomain && value.code == CocoaError.userCancelled.rawValue)
            || (value.domain == NSURLErrorDomain && value.code == NSURLErrorCancelled)
    }
}
