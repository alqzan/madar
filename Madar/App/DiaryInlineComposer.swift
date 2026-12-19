import MadarCore
import MadarDesign
import Photos
import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import UniformTypeIdentifiers

enum DiaryReturnBoundary {
    /// Return inserts exactly one newline into the existing text, wherever the caret is. A replacement or multiline paste stays a draft.
    static func insertedSingleNewline(previous: String, current: String) -> Bool {
        let before = Array(previous), after = Array(current)
        guard after.count == before.count + 1 else { return false }
        for index in after.indices where after[index] == "\n" {
            guard index <= before.count else { continue }
            if after[..<index].elementsEqual(before[..<index]) && after[(index + 1)...].elementsEqual(before[index...]) {
                return true
            }
        }
        return false
    }

    static func shouldCommit(previous: String, current: String, editing: Bool) -> Bool {
        !editing && insertedSingleNewline(previous: previous, current: current)
            && !previous.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Attributed text is also replaced when an edit or restored draft is loaded. Only process changes that differ from that explicit baseline.
    static func shouldHandleChange(currentMarkdown: String, baseline: String) -> Bool {
        currentMarkdown != baseline
    }
}

enum DiaryPhotoRetrySelection {
    /// Preserve selection order while retaining only the items that failed to load or save.
    static func failedItems<Item>(from items: [Item], at indices: IndexSet) -> [Item] {
        indices.compactMap { items.indices.contains($0) ? items[$0] : nil }
    }
}

/// A draft write begun as a page closes or the day tab changes. The next composer or the full page waits for it before it reads the draft,
/// so leaving a page never shows an older draft for a moment (or loses the last words).
@MainActor enum DiaryDraftFlush {
    private static var pending: Task<Void, Never>?
    static func run(_ work: @escaping @MainActor () async -> Void) {
        let previous = pending
        pending = Task { await previous?.value; await work() }
    }
    static func settle() async { await pending?.value }
    /// Writing pages still on screen. A swipe back starts the pop long before the page's own flush is queued, so a composer
    /// waits for the page to be gone (never longer than a second) instead of guessing with a fixed sleep.
    static var livePages = 0
    static func settleAfterPages() async {
        var waited = 0
        while livePages > 0, waited < 40 { try? await Task.sleep(for: .milliseconds(25)); waited += 1 }
        await settle()
    }
}

/// What the shared voice controller does to the page around the composer: refresh after a take, host the consent ask and the title task.
private struct InlineVoiceEvents: ViewModifier {
    @Bindable var voice: DiaryVoiceController
    let saved: () -> Void
    @Binding var notice: String?
    func body(content: Content) -> some View {
        content
            .task { await voice.recoverRecordings() }
            .onChange(of: voice.lastMedia?.id) { _, id in if id != nil { saved() } }
            .onChange(of: voice.converting) { _, busy in if !busy { saved() } }
            .onChange(of: voice.message) { _, value in
                // While a take is saved or converted its own row already says so; only the outcome becomes the one faint line.
                if !voice.recording, !voice.converting, !voice.savingAudio, !voice.microphoneDenied, !value.isEmpty { notice = value }
            }
            .modifier(DiaryVoiceConsentAlert(controller: voice))
            .background { DiaryVoiceInsightTask(controller: voice).frame(width: 1, height: 1).accessibilityHidden(true) }
    }
}

/// 10 Nov owner: writing in the diary is direct. One quiet field at the foot of today's page — type and send, pick a photo, change a line or write
/// after one right here. 12 Nov: the same field grows in place into the full writing surface (tools, voice, formatting) and folds back with the
/// same words and the same draft; there is no second page to push.
/// A one-shot request from the dock: the composer starts recording or opens the photo picker at once, without raising the keyboard.
struct DiaryComposerLaunch: Equatable {
    enum Kind: Equatable { case voice, photo }
    let kind: Kind
    let id = UUID()
}

struct DiaryInlineComposer: View {
    @Bindable var app: AppSession
    @Binding var insertAt: Date?
    @Binding var anchor: String?
    @Binding var edit: DiaryLineEdit?
    @Binding var focusTick: Int
    /// The composer fills the page (drag the grabber up, or the expand button); «تمّ» or a drag down folds it back.
    @Binding var expanded: Bool
    /// The page behind the grown field, so the surface can say what is already written there.
    var page: DiaryDisplayDay? = nil
    /// An older page: its words become a note in its margin (own draft); a photo, a camera shot, a file or a recording is added to THAT day
    /// (owner, 13 Dec 2026), keeps its real add time, and never lands on today's page.
    var margin: GregorianDay? = nil
    /// The dock's voice or photo glyph (see `DiaryComposerLaunch`).
    var launch: DiaryComposerLaunch? = nil
    /// Told when the cursor enters or leaves the folded field, so the page can step its cards aside while the keyboard is up.
    var onFocusChange: (Bool) -> Void = { _ in }
    let saved: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var text = ""
    @State private var editText = ""
    /// Review plan 02 §٢: the line being changed, kept here too so leaving the page (when the binding is already cleared) still saves it.
    @State private var activeEdit: DiaryLineEdit?
    /// Words put back into a change whose save failed.
    @State private var restoreEditText: String?
    @State private var confirmDiscard = false
    @State private var discardFolds = false
    @State private var draftID = UUID()
    /// The command identity of the next approval attempt. The bus replays the stored result of a command id it has applied, so a line
    /// restored by undo is approved under a fresh id (report 13 Dec 2026, row 2). It is kept across retries of one attempt and renewed
    /// only after an approval is applied.
    @State private var approvalID = UUID()
    @State private var hasDraftRecord = false
    @State private var draftDay = "today"
    @State private var draftWritingDay: GregorianDay?
    @State private var saving = false
    /// «Paper Plane» (owner, 23 Nov): each line that lands on the day's page sends a small paper plane up to it.
    @State private var flights = 0
    @State private var failure: String?
    /// A quiet, non-error line (for example where a photo went).
    @State private var notice: String?
    @State private var draftTask: Task<Void, Never>?
    @State private var photos: [PhotosPickerItem] = []
    /// Only failed selections are held so a retry cannot duplicate photos already added.
    @State private var photoRetryItems: [PhotosPickerItem] = []
    @State private var importingPhotos = false
    @State private var loaded = false
    /// The text last written to the store, so reopening or leaving never rewrites an unchanged draft.
    @State private var lastSaved = ""
    @State private var rich = AttributedString()
    @State private var richSelection = AttributedTextSelection()
    @State private var cameraOpen = false
    @State private var choosingFile = false
    @State private var draftStatus = ""
    @State private var photoPickerOpen = false
    /// The Markdown the formatted field started from; a change that leaves it equal is not the user's.
    @State private var richBaseline = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var scenePhase
    /// True while the field is being folded out or the keyboard bar is used: losing focus then is not a boundary.
    @State private var holdCommit = false
    @State private var resumeRichFocusAfterEditBackground = false
    /// Only words typed in this view since the draft loaded are committed at a boundary; an untouched restored draft or a hidden composer never is.
    @State private var visible = false
    @State private var touchedSinceLoad = false
    @State private var loadedText = ""
    /// «يوم يشبه هذا اليوم» (owner, 29 Nov 2026): the past day closest to what is being written, found on the device.
    @State private var similar: DiarySimilarDays.Match?
    /// The words the shown match was found for.
    @State private var similarFor: String?
    @State private var similarCorpus: [GregorianDay: String]?
    @State private var similarPlaces: [GregorianDay: [String]] = [:]
    @State private var similarOpen: DiarySimilarRoute?

    /// The day a photo, file or recording is saved on: the older page being shown, otherwise today's writing day.
    private func mediaDay() throws -> GregorianDay {
        if let margin { return margin }
        return try service.currentDay()
    }
    private var voice: DiaryVoiceController { app.diaryVoice }
    private var voiceBusy: Bool { voice.recording || voice.savingAudio || voice.converting }
    private var voiceShown: Bool { voice.recording || voice.savingAudio || voice.converting || voice.needsConsent || voice.microphoneDenied || voice.pendingAudioCount > 0 }
    private var service: AppDiaryService { AppDiaryService(app: app, clock: { app.prayerNow() }) }
    private var field: Binding<String> { edit == nil ? $text : $editText }
    private var trimmed: String { field.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !trimmed.isEmpty && !saving && (edit == nil || editText != edit?.text) }
    private var hasPendingBlankDraft: Bool {
        trimmedText.isEmpty && (draftTask != nil || (hasDraftRecord && text != lastSaved))
    }
    /// Words that carry formatting are never shown as raw marks: the folded field shows them formatted (read-only) and a tap opens the full surface.
    private var formatted: Bool { DiaryRichText.hasFormatting(field.wrappedValue) }
    private var words: Int { field.wrappedValue.split(whereSeparator: { $0.isWhitespace }).count }
    private var chipShown: Bool { edit != nil || (insertAt != nil && anchor != nil) }

    /// One quiet line under the words, never a pop-up: a tap opens that day to read, and the words stay as they are.
    private func similarLine(_ match: DiarySimilarDays.Match) -> some View {
        Button { similarOpen = DiarySimilarRoute(day: match.day) } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold))
                Text("يشبه يومًا كتبته في " + app.dateLabels(match.day, first: FirstCalendar(rawValue: app.string("notes.calendarFirst")) ?? .gregorian).combined)
                    .font(MadarTypography.fine()).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.backward").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(theme.color("accentText")).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.madarPlain).transition(.opacity)
        .accessibilityIdentifier("diary-similar-day")
    }

    /// After a pause in typing; the diary's words are read once per composer, off the main thread, and today and the two days
    /// before it are never offered (they are the same days, not a memory).
    private func findSimilar() async {
        guard edit == nil, margin == nil else { similar = nil; return }
        let draft = text
        guard DiarySimilarDays.words(draft).count >= DiarySimilarDays.minimumDraftWords else { similar = nil; return }
        // A match found for words that are now gone (a name deleted) leaves at once; typing on keeps it in place until the pause.
        if let shown = similarFor, !draft.hasPrefix(shown) { similarFor = nil; if reduceMotion { similar = nil } else { withAnimation(.easeOut(duration: 0.2)) { similar = nil } } }
        do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
        if similarCorpus == nil {
            guard let index = try? await service.searchIndexOffMain() else { return }
            var corpus: [GregorianDay: String] = [:], places: [GregorianDay: [String]] = [:]
            for document in index.documents where document.kind == "writing" || document.kind == "margin" || document.kind == "tomorrow" {
                corpus[document.day, default: ""] += "\n" + document.text
                if let place = document.place, !place.isEmpty { places[document.day, default: []].append(place) }
            }
            similarCorpus = corpus; similarPlaces = places
        }
        guard let corpus = similarCorpus, let today = try? service.currentDay(), !Task.isCancelled else { return }
        let excluded: Set<GregorianDay> = [today, today.adding(days: -1), today.adding(days: -2)]
        let places = similarPlaces
        let match = await Task.detached(priority: .utility) { DiarySimilarDays.best(for: draft, among: corpus, places: places, excluding: excluded) }.value
        guard !Task.isCancelled else { return }
        similarFor = draft
        if reduceMotion { similar = match } else { withAnimation(.easeOut(duration: 0.25)) { similar = match } }
    }

    private func toggle(_ open: Bool) {
        if reduceMotion { expanded = open } else { withAnimation(.snappy(duration: 0.28)) { expanded = open } }
    }

    var body: some View {
        VStack(spacing: 6) {
            if expanded { grabber; expandedHeader; harnessIfRequested }
            if let margin, edit == nil {
                Text("أضف إلى يوم " + service.diaryDates(margin)).font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text"))
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("diary-add-to-day-label")
            }
            if let note = staleDayNote { Text(note).font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("diary-draft-day-note") }
            if chipShown { chip }
            // One faint line at most: what just happened (a take saved, a photo added) or what went wrong. It fades by itself.
            if let failure {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(failure).font(MadarTypography.fine()).foregroundStyle(theme.color("late"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("diary-inline-failure")
                    if !photoRetryItems.isEmpty {
                        Button { retryFailedPhotos() } label: {
                            Text(importingPhotos ? "يُعاد الحفظ…" : "أعد المحاولة")
                                .font(MadarTypography.fine()).foregroundStyle(theme.color("accentText"))
                                .fixedSize()
                        }
                        .buttonStyle(.madarPlain).disabled(importingPhotos)
                        .accessibilityIdentifier("diary-inline-photo-retry")
                    }
                }
            } else if let notice {
                Text(notice).font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")).frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity).accessibilityIdentifier("diary-inline-notice")
            }
            if voiceShown {
                DiaryVoiceFeedback(controller: voice, showsTranscriptEditor: false, compact: true).accessibilityIdentifier("diary-inline-voice")
            }
            if let similar, edit == nil, margin == nil, !trimmedText.isEmpty { similarLine(similar) }
            if expanded {
                richField
                if edit == nil, let day = margin ?? currentDay {
                    DiaryDayPhotos(app: app, day: day) { asset in await linkLibraryPhoto(asset) }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("diary-composer-photo-strip")
                }
                if voiceBusy { voiceRow } else { toolsRow }
            } else if voiceBusy {
                voiceRow
            } else {
                collapsedRow
                if focused, edit == nil { accessoryBar }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: 680, maxHeight: expanded ? .infinity : nil).frame(maxWidth: .infinity).background(theme.background)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: chipShown)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: notice)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: focused)
        .photosPicker(isPresented: $photoPickerOpen, selection: $photos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images)
        .onChange(of: notice) { _, value in
            guard let value else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                if notice == value { notice = nil }
            }
        }
        .task {
            // The shared draft is read once the page is up (a page that was just left flushes its draft first). What the field holds when the wait
            // begins is remembered: anything different afterwards was typed by the user in the meantime and is never overwritten.
            let before = text
            await DiaryDraftFlush.settleAfterPages()
            await loadDraft(typedSince: before)
        }
        .task {
            while !Task.isCancelled {
                currentDay = try? service.currentDay()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
#if DEBUG
        .task(id: app.diaryBoundaryUITestClockOverride) { currentDay = try? service.currentDay() }
#endif
        .task(id: text) { await findSimilar() }
        .sheet(item: $similarOpen) { route in DiaryReadingView(app: app, start: route.day).environment(\.roomTheme, theme) }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            // A change still open when the page goes (another day, the page closed) is saved, never dropped.
            if let activeEdit { self.activeEdit = nil; keepEdit(activeEdit, words: editText); return }
            guard loaded, edit == nil else { return }
            DiaryDraftFlush.run { await keepDraft(); app.diaryComposerEpoch += 1 }
        }
        // A sheet that also wrote today's draft has closed: this field, still on screen beneath it, takes the shared draft again (never over typing).
        .onChange(of: app.diaryComposerEpoch) { _, _ in
            // Nothing unsaved here: the field matches its last save, or it is empty with no draft record (a line was just sent).
            guard visible, loaded, edit == nil, !focused, !saving, !expanded, !voiceBusy, text == lastSaved || (!hasDraftRecord && trimmedText.isEmpty) else { return }
            let before = text
            Task { await loadDraft(typedSince: before) }
        }
        .onChange(of: cameraOpen) { _, open in if !open { holdCommit = false } }
        .onChange(of: photoPickerOpen) { _, open in if !open, photos.isEmpty { holdCommit = false } }
        // Finish a paragraph in the inline field when leaving. The expanded surface keeps its draft and flushes it before suspension.
        .onChange(of: scenePhase) { _, phase in
            // A change open when the app goes to the background is saved (through the edit boundary below).
            if phase == .background, visible, edit != nil, !saving {
                resumeRichFocusAfterEditBackground = expanded && focused
                edit = nil
                return
            }
            if phase == .active, resumeRichFocusAfterEditBackground {
                resumeRichFocusAfterEditBackground = false
                focusRich()
            }
            guard phase == .background, visible, loaded, edit == nil, !saving else { return }
            if hasPendingBlankDraft || (expanded && text != lastSaved) {
                DiaryDraftFlush.run { await keepDraft() }
            } else if touchedSinceLoad, canSend, !expanded, !voiceBusy {
                Task { await send() }
            }
        }
        .onChange(of: focused) { old, new in
            onFocusChange(new || expanded)
            // Leaving the field (a tap on the page, another room) is a boundary; folding out or the keyboard bar are not.
            if new { holdCommit = false }
            guard old, !new, !holdCommit, visible, touchedSinceLoad, loaded, edit == nil, canSend, !expanded, !voiceBusy, !cameraOpen, !choosingFile else { return }
            Task { await send() }
        }
        .onChange(of: text) { old, value in
            guard edit == nil else { return }
            failure = nil; notice = nil
            if loaded, value != loadedText { touchedSinceLoad = true }
            if DiaryReturnBoundary.insertedSingleNewline(previous: old, current: value) {
                // The folded field sends the same one-entry boundary as the expanded editor; pasted text stays untouched.
                text = old
                if DiaryReturnBoundary.shouldCommit(previous: old, current: value, editing: false) {
                    Task { await send(keepWriting: true) }
                }
                return
            }
            scheduleDraft()
        }
        .onChange(of: editText) { _, _ in failure = nil }
        .onChange(of: edit) { old, value in
            // Review plan 02 §٢: a change left without «احفظ» (a tap on another line, «اكتب بعده», another day, the background) is saved.
            if let old, old.id != value?.id { keepEdit(old, words: editText) }
            activeEdit = value
            if let value, value.id != old?.id {
                editText = restoreEditText ?? value.text; restoreEditText = nil; failure = nil
                // A line with formatting is edited on the full surface, where it shows formatted instead of as raw marks.
                if expanded { loadRichField(from: editText) }
                if DiaryRichText.hasFormatting(value.text) { toggle(true) } else { focused = true }
            } else if old != nil, value == nil, expanded {
                // Leaving a formatted correction (including on background) returns the editor to its independent text draft.
                loadRichField(from: text)
            }
        }
        .onChange(of: launch) { _, request in
            guard let request, edit == nil else { return }
            switch request.kind {
            case .voice: Task { await startRecording() }
            case .photo: photoPickerOpen = true
            }
        }
        .onChange(of: focusTick) { _, _ in if !expanded { focused = true } else { focusRich() } }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty, !importingPhotos else { return }
            importingPhotos = true
            failure = nil
            photoRetryItems = []
            Task { await addPhotos(items) }
        }
        .onChange(of: expanded) { _, open in
            if open {
                loadRichField(from: field.wrappedValue)
                focusRich()
            } else { focused = false }
        }
        .onChange(of: rich) { old, new in
            let previousText = String(old.characters)
            let currentText = String(new.characters)
            let markdown = DiaryRichText.markdown(from: new)
            guard DiaryReturnBoundary.shouldHandleChange(currentMarkdown: markdown, baseline: richBaseline) else { return }
            if edit == nil, DiaryReturnBoundary.insertedSingleNewline(previous: previousText, current: currentText) {
                // Empty/repeated Return never makes an Entry. One newline added to the existing text commits; replacing
                // selected text with a newline or pasting multiple lines stays in the draft.
                let previousMarkdown = DiaryRichText.markdown(from: old)
                richBaseline = previousMarkdown; rich = old
                if field.wrappedValue != previousMarkdown { field.wrappedValue = previousMarkdown }
                if DiaryReturnBoundary.shouldCommit(previous: previousText, current: currentText, editing: false) {
                    Task { await send(keepWriting: true) }
                }
                return
            }
            // The words are kept as Markdown: the draft, the commit and the collapsed field all read this one string.
            richBaseline = markdown
            if markdown != field.wrappedValue { field.wrappedValue = markdown }
        }
        .fullScreenCover(isPresented: $cameraOpen) {
            DiaryCameraCapture(captured: cameraCaptured, cancelled: { cameraOpen = false; holdCommit = false }).ignoresSafeArea()
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in Task { await addFile(result) } }
        .modifier(InlineVoiceEvents(voice: voice, saved: saved, notice: $notice))
        .alert("تتجاهل تعديلك؟", isPresented: $confirmDiscard) {
            Button("تجاهل التعديل", role: .destructive) { discardEdit(fold: discardFolds) }
            Button("أكمل التعديل", role: .cancel) {}
        }
        .overlay(alignment: .bottom) { DiaryPaperPlane(trigger: flights, tint: theme.accent).allowsHitTesting(false) }
    }

    private func loadRichField(from markdown: String) {
        let attributed = DiaryRichText.attributed(fromMarkdown: markdown)
        richBaseline = DiaryRichText.markdown(from: attributed)
        rich = attributed
        richSelection = AttributedTextSelection(insertionPoint: rich.endIndex)
    }

    private func focusRich() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            if expanded { focused = true }
        }
    }

    // MARK: Pieces

    /// A small handle: drag it up to grow the field, down to fold it.
    private var grabber: some View {
        Capsule().fill(theme.line).frame(width: 38, height: 4).frame(maxWidth: .infinity, minHeight: 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                if value.translation.height < -24, !expanded { toggle(true) }
                else if value.translation.height > 24, expanded { toggle(false) }
            })
            .accessibilityHidden(true).accessibilityIdentifier("diary-inline-grabber")
    }

    private var expandedHeader: some View {
        HStack(spacing: 10) {
            // 14 Nov owner (T10): no send button for new words. Autosave keeps the draft; «تمّ» (or leaving the field or the app) makes it the line.
            if edit != nil {
                Button { requestCancel(fold: true) } label: { Text("إلغاء").font(DiaryType.label).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.madarPlain).foregroundStyle(theme.accent).accessibilityIdentifier("diary-editor-cancel")
            }
            Text(MadarInlineText.joined([wordCount(words), draftStatus].filter { !$0.isEmpty })).font(MadarTypography.fine())
                .foregroundStyle(theme.color("ink3Text")).lineLimit(1).accessibilityIdentifier("diary-draft-status")
            Spacer(minLength: 4)
        }
    }
    /// The one «تمّ» of the grown surface (owner, 5 Dec 2026): plain accent text at the end of the tools row, never a filled capsule.
    private var doneButton: some View {
        Button { finish() } label: {
            Text(saving ? "يُحفظ…" : edit != nil ? "احفظ التعديل" : "تمّ").font(.custom("thmanyahsans-Bold", size: 15, relativeTo: .body))
                .padding(.horizontal, 12).frame(minHeight: 44).foregroundStyle(theme.accent).contentShape(Rectangle())
                .opacity(edit != nil && !canSend ? 0.4 : 1)
        }.buttonStyle(.madarPlain).disabled(saving || (edit != nil && !canSend)).accessibilityIdentifier("diary-editor-save")
    }
    /// «تمّ»: commit written words, or finish clearing the draft before folding.
    private func finish() {
        if edit == nil, !canSend {
            guard !saving else { return }
            guard hasPendingBlankDraft else { toggle(false); return }
            saving = true; failure = nil
            Task {
                defer { saving = false }
                await settleDraftTask()
                do { try await persistDraft(); toggle(false) }
                catch { failure = madarUserMessage(error) }
            }
            return
        }
        Task { await send() }
    }

    @State private var currentDay: GregorianDay?
    private var placeholder: String { margin != nil ? "اكتب في هامش هذه الصفحة…" : "اكتب ما تيسّر…" }
    /// A draft begun on an earlier day (the day turned at Fajr while it was open, or an old «أمس» draft) keeps that day's page; the writer is told.
    private var staleDayNote: String? {
        guard edit == nil, margin == nil, let writing = draftWritingDay, let today = currentDay, writing < today else { return nil }
        return MadarInlineText.joined(["مسودة عن " + service.diaryDates(writing), "تُحفظ في صفحتها الأصلية"])
    }
    /// UI tests only (never shown to a person): the buttons that drive diary routes while the grown surface is open.
    @ViewBuilder private var harnessIfRequested: some View {
#if DEBUG
        if edit == nil, margin == nil, ProcessInfo.processInfo.environment["MADAR_UI_DIARY_ROOT_ROUTE_HARNESS"] == "1" { harness }
#endif
    }
#if DEBUG
    private var harness: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button("اختبر الجذر مع مسودة") { app.open(URL(string: "madar://notes")!) }.accessibilityIdentifier("ui-test-open-diary-root")
                Button("اختبر الكتابة اليوم") { app.open(URL(string: "madar://notes/write")!) }.accessibilityIdentifier("ui-test-open-diary-today")
                Button("اختبر الكتابة في أمس") { app.open(URL(string: "madar://notes/write?day=yesterday")!) }.accessibilityIdentifier("ui-test-open-diary-yesterday")
                if ProcessInfo.processInfo.environment["MADAR_UI_DIARY_DAY_BOUNDARY_HARNESS"] == "1" {
                    Button("قدّم الساعة ٦ ساعات") { app.advanceDiaryBoundaryUITestClock(hours: 6) }.accessibilityIdentifier("ui-test-advance-diary-clock")
                    Button("اختبر صفحة يوم المسودة") { if let day = draftWritingDay { app.open(URL(string: "madar://notes/day/\(day.description)")!) } }.accessibilityIdentifier("ui-test-open-diary-original-day")
                }
            }.font(MadarTypography.fine())
        }.frame(minHeight: 40)
    }
#endif
    private var richField: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $rich, selection: $richSelection).scrollContentBackground(.hidden)
                .font(DiaryRichText.regular).lineSpacing(10).focused($focused).disabled(saving)
                .accessibilityIdentifier("diary-editor-text")
            if field.wrappedValue.isEmpty {
                Text(edit != nil ? "عدّل السطر…" : placeholder).font(DiaryType.writing).foregroundStyle(theme.color("ink3Text"))
                    .padding(.horizontal, 8).padding(.top, 8).allowsHitTesting(false)
            }
        }.padding(.leading, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            // Owner 19 Dec 2026 («الكتابة… أبيها أحلى»): the open page keeps the day page's red margin on the right, so writing happens
            // on the same notebook page instead of a blank sheet. No ruled grid: rich text and headings would cut through it.
            .overlay(alignment: .leading) { Rectangle().fill(theme.color("margin")).frame(width: 1).padding(.vertical, 6).accessibilityHidden(true) }
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 0.7) }
    }

    private var voiceRow: some View {
        // One tap records and one tap stops, right here on the page; nothing opens, nothing moves.
        HStack(spacing: 12) {
            Text(voice.recording ? "يُسجَّل صوتك…" : voice.converting ? "يُفرّغ التسجيل…" : "يُحفظ التسجيل…").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
            Spacer(minLength: 4)
            if voice.recording {
                Button { Task { await voice.stop() } } label: {
                    Image(systemName: "stop.fill").font(.system(size: 18)).frame(width: 44, height: 44)
                        .foregroundStyle(theme.background).background(theme.color("late"), in: .circle).contentShape(Circle())
                }.buttonStyle(.madarPlain).disabled(voice.savingAudio)
                    .accessibilityLabel("أوقف التسجيل واحفظه").accessibilityIdentifier("diary-inline-stop")
            } else if voice.converting {
                ProgressView().frame(width: 44, height: 44).accessibilityLabel("يُفرّغ التسجيل")
            }
        }.padding(.horizontal, 8).frame(minHeight: 44)
    }

    /// The folded field: a hairline under the words, not a box. At rest the photo, the grow button and the microphone sit beside it;
    /// with the cursor in it they move to the bar above the keyboard, so the field has the whole width.
    private var collapsedRow: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if !focused {
                Button { holdCommit = true; photoPickerOpen = true } label: {
                    Image(systemName: "photo").font(.system(size: 19)).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).foregroundStyle(theme.color("ink3Text")).disabled(edit != nil || saving || importingPhotos)
                    .accessibilityLabel("أضف صورة").accessibilityIdentifier("diary-inline-photo")
            }
            Group {
                if formatted {
                    Text(DiaryRichText.attributed(fromMarkdown: field.wrappedValue)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle()).onTapGesture { toggle(true) }.accessibilityIdentifier("diary-inline-field-formatted")
                } else {
                    TextField(edit != nil ? "عدّل السطر…" : placeholder, text: field, axis: .vertical)
                        .font(DiaryType.writing).lineLimit(1...5).focused($focused).accessibilityIdentifier("diary-inline-field")
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 10).frame(minHeight: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(focused ? theme.accent.opacity(0.6) : theme.line).frame(height: 0.8) }
            .disabled(saving)
            if edit == nil, !focused {
                // The full surface stays one tap away (camera, files, formatting, a longer text); the identifiers keep their old meaning.
                expandButton
            }
            if trimmed.isEmpty && edit == nil && !focused {
                Button { Task { await startRecording() } } label: {
                    Image(systemName: "mic").font(.system(size: 19)).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).foregroundStyle(theme.color("ink3Text"))
                    .accessibilityLabel("سجّل صوتًا").accessibilityIdentifier("diary-inline-record")
            } else if edit != nil {
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold)).frame(width: 44, height: 44)
                        .foregroundStyle(theme.background).background(theme.dark ? theme.accent : theme.ink, in: .circle)
                        .contentShape(Circle())
                }.buttonStyle(.madarPlain).disabled(!canSend)
                    .accessibilityLabel("احفظ التعديل").accessibilityIdentifier("diary-inline-send")
            }
        }
    }

    private var expandButton: some View {
        Button { holdCommit = true; Task { await keepDraft(); toggle(true); holdCommit = false } } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 15)).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.madarPlain).foregroundStyle(theme.color("ink3Text"))
            .accessibilityLabel("كبّر الحقل: كاميرا وملفات وتنسيق").accessibilityIdentifier(trimmed.isEmpty ? "diary-day-write" : "diary-inline-expand")
    }

    /// The bar right above the keyboard while the cursor is in the folded field (owner, 5 Dec 2026): photo, camera, microphone, a file and the
    /// grown surface on one side, one «تمّ» on the other. It lives in the page's own layout, so it never depends on the system keyboard toolbar.
    private var accessoryBar: some View {
        HStack(spacing: 2) {
            if edit == nil {
                Button { holdCommit = true; photoPickerOpen = true } label: { Image(systemName: "photo").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.madarPlain).disabled(importingPhotos).accessibilityLabel("أضف صورة").accessibilityIdentifier("diary-keyboard-photo")
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { holdCommit = true; focused = false; cameraOpen = true } label: { Image(systemName: "camera").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.madarPlain).accessibilityLabel("التقط صورة").accessibilityIdentifier("diary-keyboard-camera")
                }
                if trimmed.isEmpty {
                    Button { holdCommit = true; Task { await startRecording(); holdCommit = false } } label: { Image(systemName: "mic").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.madarPlain).accessibilityLabel("سجّل صوتًا").accessibilityIdentifier("diary-keyboard-record")
                }
                Button { holdCommit = true; focused = false; choosingFile = true } label: { Image(systemName: "paperclip").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.madarPlain).accessibilityLabel("أرفق ملفًا").accessibilityIdentifier("diary-keyboard-file")
            }
            expandButton
            Spacer(minLength: 4)
            Button { focused = false } label: {
                Text("تمّ").font(.custom("thmanyahsans-Bold", size: 15, relativeTo: .body)).foregroundStyle(theme.accent)
                    .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-keyboard-done")
        }
        .foregroundStyle(theme.color("ink3Text")).font(.system(size: 19))
        .transition(.opacity)
    }

    /// Tools on the full surface (owner, 29 Nov 2026): photo and recording stay in sight beside the words; the camera, a file,
    /// the recording language and formatting wait behind «المزيد».
    private var toolsRow: some View {
        let dictationFirst = app.bool("notes.dictationFirst")
        return HStack(spacing: 6) {
            if dictationFirst { editorRecord(primary: true) }
            if edit == nil {
                PhotosPicker(selection: $photos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "photo").frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).disabled(edit != nil || saving || importingPhotos).accessibilityLabel("أضف صورة").accessibilityIdentifier("diary-editor-photo")
            }
            if !dictationFirst { editorRecord(primary: false) }
            Spacer(minLength: 0)
            if focused {
                Button { focused = false } label: { Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.madarPlain).accessibilityLabel("أخفِ لوحة الكتابة").accessibilityIdentifier("diary-editor-hide-keyboard")
            }
            moreMenu
            doneButton
        }.foregroundStyle(theme.color("ink3Text"))
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button { toggleEmphasis(bold: true) } label: { Label("عريض", systemImage: "bold") }.accessibilityIdentifier("diary-editor-bold")
                Button { toggleEmphasis(bold: false) } label: { Label("مائل", systemImage: "italic") }.accessibilityIdentifier("diary-editor-italic")
                Button { toggleHeading() } label: { Label("عنوان", systemImage: "textformat.size") }.accessibilityIdentifier("diary-editor-heading")
                Button { insertAtCursor("• ", ownLine: true) } label: { Label("سطر في قائمة", systemImage: "list.bullet") }.accessibilityIdentifier("diary-editor-list")
                Button { insertAtCursor(service.time(app.prayerNow()) + " ") } label: { Label("أدرج الوقت", systemImage: "clock") }.accessibilityIdentifier("diary-editor-time")
            }
            if edit == nil, !saving {
                Section {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { focused = false; cameraOpen = true } label: { Label("التقط صورة", systemImage: "camera") }.accessibilityIdentifier("diary-editor-camera")
                    }
                    Button { focused = false; choosingFile = true } label: { Label("أرفق ملفًا", systemImage: "doc") }.accessibilityIdentifier("diary-editor-file")
                    Picker(selection: Binding(get: { voice.language }, set: { voice.language = $0 })) {
                        Text("العربية").tag("ar-SA"); Text("الإنجليزية").tag("en-US")
                    } label: { Label("لغة التسجيل", systemImage: "globe") }.pickerStyle(.menu).disabled(voice.recording || voice.converting)
                    if voice.canDownload, voice.downloadProgress == nil { Button { voice.downloadLanguage() } label: { Label("حمّل لغة الإملاء", systemImage: "arrow.down.circle") } }
                    if voice.downloadProgress != nil { Button { voice.cancelDownload() } label: { Label("ألغِ التحميل", systemImage: "xmark.circle") } }
                }
            }
        } label: {
            Text("المزيد").font(DiaryType.label).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("diary-editor-more")
    }

    @ViewBuilder private func editorRecord(primary: Bool) -> some View {
        if edit == nil {
            Button { Task { await startRecording() } } label: {
                Image(systemName: "mic").frame(width: 44, height: 44).contentShape(Rectangle())
                    .foregroundStyle(primary ? theme.onAccent : theme.color("ink3Text"))
                    .background(primary ? theme.accentFill : .clear, in: .circle)
            }.buttonStyle(.madarPlain).accessibilityLabel("سجّل صوتًا").accessibilityIdentifier("diary-editor-record")
        }
    }

    // MARK: Formatting (on the formatted text; the Markdown follows through `onChange(of: rich)`)

    private var currentStyle: DiaryRichText.Style {
        let typing = richSelection.typingAttributes(in: rich)
        return DiaryRichText.style(of: typing.inlinePresentationIntent, font: typing.font)
    }
    private func toggleEmphasis(bold: Bool) {
        var style = currentStyle
        style.heading = false
        if bold { style.bold.toggle() } else { style.italic.toggle() }
        rich.transformAttributes(in: &richSelection) { container in DiaryRichText.apply(style, to: &container) }
        focusRich()
    }
    /// The cursor's line becomes a heading, or stops being one.
    private func toggleHeading() {
        let point: AttributedString.Index
        switch richSelection.indices(in: rich) {
        case .insertionPoint(let index): point = index
        case .ranges(let ranges): point = ranges.ranges.first?.lowerBound ?? rich.startIndex
        }
        let chars = rich.characters
        var start = point
        while start > chars.startIndex, chars[chars.index(before: start)] != "\n" { start = chars.index(before: start) }
        var end = point
        while end < chars.endIndex, chars[end] != "\n" { end = chars.index(after: end) }
        let isHeading = start < end ? DiaryRichText.style(of: rich[start..<end].runs.first?.inlinePresentationIntent, font: rich[start..<end].runs.first?.font).heading : currentStyle.heading
        var next = DiaryRichText.Style(); next.heading = !isHeading
        var container = AttributeContainer(); DiaryRichText.apply(next, to: &container)
        if start < end { rich[start..<end].mergeAttributes(container) }
        rich.transformAttributes(in: &richSelection) { c in DiaryRichText.apply(next, to: &c) }
        focusRich()
    }
    /// Text goes where the cursor is; a list line starts on its own line.
    private func insertAtCursor(_ piece: String, ownLine: Bool = false) {
        var lead = ""
        if ownLine, case .insertionPoint(let index) = richSelection.indices(in: rich) {
            let chars = rich.characters
            if index > chars.startIndex, chars[chars.index(before: index)] != "\n" { lead = "\n" }
        } else if ownLine, !rich.characters.isEmpty { lead = "\n" }
        rich.replaceSelection(&richSelection, withCharacters: lead + piece)
        focusRich()
    }

    private func wordCount(_ n: Int) -> String {
        let digits = service.digits
        if n == 0 { return "" }; if n == 1 { return "كلمة واحدة" }; if n == 2 { return "كلمتان" }
        switch n % 100 { case 3...10: return digits.string(n) + " كلمات"; case 11...99: return digits.string(n) + " كلمةً"; default: return digits.string(n) + " كلمة" }
    }

    private func startRecording() async {
        await keepDraft()
        focused = false
        guard let writingDay = try? mediaDay() else { return }
        insertAt = nil; anchor = nil
        await voice.start(writingDay: writingDay)
    }

    /// «إلغاء» or the chip's ✕: a typed change asks before it is thrown away (as the edit sheet does); nothing typed ends at once.
    private func requestCancel(fold: Bool) {
        if let edit, editText != edit.text, !editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            discardFolds = fold; confirmDiscard = true; return
        }
        discardEdit(fold: fold)
    }
    private func discardEdit(fold: Bool) {
        // The words go back to the line's own, so the edit boundary has nothing to save.
        if let edit { editText = edit.text; self.edit = nil }
        insertAt = nil; anchor = nil; failure = nil
        if fold { toggle(false) }
    }
    /// Saves a change that was left; a failure puts the change back with its words (while this field is still on screen).
    private func keepEdit(_ old: DiaryLineEdit, words: String) {
        guard words != old.text, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let service = service
        DiaryDraftFlush.run {
            do { try await service.edit(old.id, text: words); saved() }
            catch {
                failure = madarUserMessage(error)
                if visible, edit == nil { restoreEditText = words; edit = old }
            }
        }
    }

    private var chip: some View {
        HStack(spacing: 8) {
            Text(edit != nil ? "تعدّل هذا السطر" : "بعد: «" + (anchor ?? "") + "»")
                .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).lineLimit(1)
            Spacer(minLength: 4)
            Button { requestCancel(fold: false) } label: {
                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.madarPlain).foregroundStyle(theme.color("ink3Text"))
                .accessibilityLabel("ألغِ").accessibilityIdentifier("diary-inline-chip-clear")
        }.padding(.horizontal, 6)
    }

    /// Reads the shared draft into the field, but never over words the user typed after the field appeared (`typedSince` is what it held before).
    private func loadDraft(typedSince before: String) async {
        guard !Task.isCancelled else { return }
        let typed = text != before ? text : nil
        do {
            if let draft = try service.draft(margin: margin) {
                draftID = draft.id; hasDraftRecord = true; lastSaved = draft.text; draftDay = draft.day; draftWritingDay = draft.writingDay
                // A draft left more than a day behind moves to the page chosen now (it used to pull the writer back to an old day, 10 Nov).
                if let now = try? service.currentDay(), draft.writingDay < now.adding(days: -1) {
                    draftDay = "today"; draftWritingDay = nil; lastSaved = ""
                }
                text = Self.merged(stored: draft.text, typed: typed)
            } else {
                hasDraftRecord = false; lastSaved = ""; draftID = UUID(); draftDay = "today"; draftWritingDay = nil
                text = typed ?? ""
            }
        } catch { failure = madarUserMessage(error) }
        if expanded, edit == nil { loadRichField(from: text) }
        loadedText = text; touchedSinceLoad = typed != nil
        loaded = true
        // Typed words that arrived before the draft was read are written like any other edit.
        if typed != nil { scheduleDraft() }
    }
    /// The stored draft with the words typed meanwhile after it; with nothing typed, the stored draft as it is.
    static func merged(stored: String, typed: String?) -> String {
        guard let typed, !typed.isEmpty else { return stored }
        if stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || stored == typed { return typed }
        return stored + "\n" + typed
    }
    private func currentWritingDay() throws -> GregorianDay {
        if let draftWritingDay { return draftWritingDay }
        return try service.currentDay()
    }
    private func scheduleDraft() {
        guard loaded, !saving, text != lastSaved else { return }
#if DEBUG
        // Exercise clearing at a navigation boundary without relying on the timing of a tap.
        let environment = ProcessInfo.processInfo.environment
        if environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil {
            if trimmedText.isEmpty, environment["MADAR_UI_DIARY_BLANK_DRAFT_BOUNDARY"] == "1" { return }
            if environment["MADAR_UI_DIARY_DRAFT_BACKGROUND"] == "1" { return }
        }
#endif
        let previous = draftTask
        previous?.cancel()
        draftTask = Task {
            await previous?.value
            do { try await Task.sleep(for: .milliseconds(600)); try Task.checkCancellation(); try await persistDraft() }
            catch is CancellationError {} catch { failure = madarUserMessage(error) }
        }
    }
    private func persistDraft() async throws {
        guard hasDraftRecord || !trimmedText.isEmpty else { return }
        guard text != lastSaved || !hasDraftRecord else { return }
        let value = text
        let writing = try currentWritingDay()
        try await service.saveDraft(id: draftID, text: value, day: draftDay, margin: margin, writingDay: writing)
        // The page the words were begun on stays theirs, even when the day turns at Fajr while they are open.
        draftWritingDay = writing
        hasDraftRecord = true; lastSaved = value
        draftStatus = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "المسودة محفوظة"
    }
    /// Cancels the pending debounce and waits for a write already under way, so an old write can never land after the commit.
    private func settleDraftTask() async {
        let pending = draftTask
        pending?.cancel(); await pending?.value
        draftTask = nil
    }
    private func keepDraft() async {
        await settleDraftTask()
        do { try await persistDraft() } catch { failure = madarUserMessage(error) }
    }
    private func send(keepWriting: Bool = false) async {
        guard canSend else { return }
        saving = true; failure = nil
        defer { saving = false }
        let sent = text   // T02: only what was sent is cleared; words typed during the send stay.
        await settleDraftTask()
        do {
            if let edit {
                try await service.edit(edit.id, text: editText)
                self.edit = nil; editText = ""; focused = false
                if expanded { toggle(false) }
            } else {
                try await persistDraft()
                var payload: [String: MadarCore.JSONValue] = ["id": .string(draftID.uuidString)]
                if let insertAt, margin == nil, draftDay == "today", insertAt < app.prayerNow() { payload["at"] = .number(insertAt.timeIntervalSince1970) }
                try await app.executeDiaryCommand("diary.commitDraft", payload: payload, id: approvalID)
                let remainder = DiaryDraftRemainder.remaining(current: text, sent: sent)
                text = remainder; lastSaved = ""; hasDraftRecord = false; draftID = UUID(); approvalID = UUID(); draftDay = "today"; draftWritingDay = nil
                insertAt = nil; anchor = nil; draftStatus = ""
                let nextRich = remainder.isEmpty ? AttributedString() : DiaryRichText.attributed(fromMarkdown: remainder)
                richBaseline = remainder.isEmpty ? "" : DiaryRichText.markdown(from: nextRich)
                rich = nextRich
                if expanded, !keepWriting { toggle(false) }
                flights += 1
                if keepWriting {
                    richSelection = AttributedTextSelection(insertionPoint: rich.endIndex)
                    focused = true
                }
            }
            saved()
        } catch { failure = madarUserMessage(error) }
    }
    /// Owner, 30 Nov 2026: several photos chosen at once are added one after another, in the order they were picked.
    private func addPhotos(_ items: [PhotosPickerItem]) async {
        defer { photos = []; importingPhotos = false; holdCommit = false }
        do {
            let writingDay = try mediaDay()
            let insertion = margin == nil ? insertAt : nil
            var didSave = false
            var firstError: String?
            var failedIndices = IndexSet()
            for (index, item) in items.enumerated() {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let copy = await Task.detached(priority: .userInitiated, operation: { DiaryPhotoLibrary.smallCopy(of: data) }).value else {
                        firstError = firstError ?? "تعذّر فتح الصورة. اخترها مرة أخرى."
                        failedIndices.insert(index)
                        continue
                    }
                    // Only the first saved photo uses the position chosen through «اكتب بعده».
                    let at = didSave ? nil : insertion.flatMap { $0 < app.prayerNow() ? $0 : nil }
                    try await service.appendMedia(data: copy, kind: "photo", contentType: "image/jpeg", day: "today", writingDay: writingDay, at: at)
                    if !didSave, let insertion, insertAt == insertion { insertAt = nil; anchor = nil }
                    didSave = true
                } catch {
                    firstError = firstError ?? madarUserMessage(error)
                    failedIndices.insert(index)
                }
            }
            photoRetryItems = DiaryPhotoRetrySelection.failedItems(from: items, at: failedIndices)
            if didSave { saved() }
            failure = didSave && firstError != nil ? "حُفظت بعض الصور وتعذّر حفظ البقية." : firstError
        } catch { failure = madarUserMessage(error) }
    }
    private func retryFailedPhotos() {
        guard !photoRetryItems.isEmpty, !importingPhotos else { return }
        let failed = photoRetryItems
        photoRetryItems = []
        importingPhotos = true
        failure = nil
        Task { await addPhotos(failed) }
    }
    private func linkLibraryPhoto(_ asset: PHAsset) async -> Bool {
        guard let data = await DiaryPhotoLibrary.data(asset), let copy = await Task.detached(priority: .userInitiated, operation: { DiaryPhotoLibrary.smallCopy(of: data) }).value else { failure = "تعذّر فتح الصورة من تطبيق الصور."; return false }
        do {
            try await service.appendMedia(data: copy, kind: "photo", contentType: "image/jpeg", day: "today", writingDay: try mediaDay(), assetID: asset.localIdentifier)
            failure = nil; saved(); return true
        } catch { failure = madarUserMessage(error); return false }
    }
    private func addFile(_ result: Result<URL, Error>) async {
        defer { holdCommit = false }
        do {
            let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType ?? .data
            // The file is read off the main thread and refused above 50 MB before anything is loaded.
            let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard bytes <= 50_000_000 else { failure = "الملف أكبر من ٥٠ ميغابايت."; return }
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
            try await service.appendMedia(data: data, kind: type.conforms(to: .image) ? "photo" : type.conforms(to: .audio) ? "audio" : type.conforms(to: .movie) ? "video" : "document",
                contentType: type.preferredMIMEType ?? "application/octet-stream", caption: url.lastPathComponent, day: "today", writingDay: try mediaDay())
            failure = nil; saved()
        } catch { failure = madarUserMessage(error) }
    }
    private func cameraCaptured(_ image: UIImage) {
        cameraOpen = false; holdCommit = false
        guard let original = image.jpegData(compressionQuality: 0.82), let data = DiaryPhotoLibrary.cameraCopy(of: original) else {
            failure = "تعذّر تجهيز الصورة. التقطها مرة أخرى."; return
        }
        Task {
            do { try await service.appendMedia(data: data, kind: "photo", contentType: "image/jpeg", day: "today", writingDay: try mediaDay()); failure = nil; saved() }
            catch { failure = madarUserMessage(error) }
        }
    }
}

/// A paper plane that rises from the field to the page above and fades, once per saved line; nothing under Reduce Motion.
struct DiaryPaperPlane: View {
    let trigger: Int; let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct Flight { var x: CGFloat = 0; var y: CGFloat = 0; var angle: Double = 0; var scale: CGFloat = 0.6; var opacity: Double = 0 }
    var body: some View {
        if reduceMotion { EmptyView() } else {
            KeyframeAnimator(initialValue: Flight(), trigger: trigger) { f in
                Image(systemName: "paperplane.fill").font(.system(size: 20, weight: .medium)).foregroundStyle(tint)
                    .scaleEffect(f.scale).rotationEffect(.degrees(f.angle)).offset(x: f.x, y: f.y).opacity(f.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.12); LinearKeyframe(1, duration: 0.6); LinearKeyframe(0, duration: 0.3) }
                KeyframeTrack(\.scale) { SpringKeyframe(1, duration: 0.25); LinearKeyframe(0.7, duration: 0.77) }
                KeyframeTrack(\.x) { LinearKeyframe(0, duration: 0.15); CubicKeyframe(-60, duration: 0.45); CubicKeyframe(-130, duration: 0.42) }
                KeyframeTrack(\.y) { LinearKeyframe(-6, duration: 0.15); CubicKeyframe(-70, duration: 0.45); CubicKeyframe(-170, duration: 0.42) }
                KeyframeTrack(\.angle) { LinearKeyframe(-10, duration: 0.3); LinearKeyframe(-25, duration: 0.72) }
            }
            .padding(.bottom, 30)
        }
    }
}

struct DiarySimilarRoute: Identifiable, Hashable {
    let day: GregorianDay
    var id: String { day.description }
}
