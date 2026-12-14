import SwiftUI
import MadarCore
import MadarDesign

/// RD1 · editing a written line. Before the freeze it is corrected in place; after it the original stays and the
/// page marks the line «عُدّل». Both are undoable.
struct DiaryLineEdit: Identifiable, Equatable { let id: String; let text: String }

/// Review plan 02 §١: one line corrected where it stands on the page.
struct DiaryLineCorrection: Equatable {
    let id: String
    /// The words the line held when it was opened.
    let original: String
    var text: String
    /// Words worth saving: changed and not cleared (clearing a line never deletes it or its attachments).
    var hasWords: Bool { text != original && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Session-only recovery for a correction whose save failed after its page closed. Nothing is written to persistent storage.
struct DiaryCorrectionDraftCache: Equatable {
    private var drafts: [String: DiaryLineCorrection] = [:]

    func draft(for id: String) -> DiaryLineCorrection? { drafts[id] }
    func drafts(for ids: Set<String>) -> [DiaryLineCorrection] { ids.compactMap { drafts[$0] } }

    mutating func update(_ correction: DiaryLineCorrection) { drafts[correction.id] = correction }
    /// A delayed failure may finish after the user has typed a newer correction. Keep that newer text.
    mutating func retainFailure(_ correction: DiaryLineCorrection) {
        if drafts[correction.id] == nil { drafts[correction.id] = correction }
    }
    mutating func clear(_ id: String, matching correction: DiaryLineCorrection? = nil) {
        guard correction == nil || drafts[id] == correction else { return }
        drafts[id] = nil
    }
}

/// Review plan 02 §٢: the page's corrections. The one being typed is saved at every boundary (another line, another day, the
/// background, leaving the page); a save under way or a failed one keeps its words, so no typed word is lost to a stray touch.
/// Nothing is stored beyond the page: the words reach the line itself through the existing edit command.
struct DiaryCorrections: Equatable {
    private(set) var active: DiaryLineCorrection?
    private(set) var failed: [String: DiaryLineCorrection] = [:]
    private var saving: [String: DiaryLineCorrection] = [:]

    /// Opens `id` (showing `text`); returns the correction being left when it has words to save.
    mutating func begin(id: String, text: String) -> DiaryLineCorrection? {
        guard active?.id != id else { return nil }
        let leaving = end()
        // Unsaved or still-saving words come back, never the older stored ones the page may still show.
        let pending = failed.removeValue(forKey: id) ?? saving[id]
        active = DiaryLineCorrection(id: id, original: pending?.original ?? text, text: pending?.text ?? text)
        if let pending, saving[id] != nil { active = DiaryLineCorrection(id: id, original: pending.text, text: pending.text) }
        return leaving
    }
    mutating func type(_ text: String) { active?.text = text }
    mutating func restorePending(_ correction: DiaryLineCorrection) {
        if failed[correction.id] == nil { failed[correction.id] = correction }
    }
    /// Closes the open line; returns it when it has words to save.
    mutating func end() -> DiaryLineCorrection? {
        guard let current = active else { return nil }
        active = nil
        return current.hasWords ? current : nil
    }
    /// The unsaved words of `id`, taken out to be saved again.
    mutating func takeFailed(_ id: String) -> DiaryLineCorrection? { failed.removeValue(forKey: id) }
    mutating func started(_ correction: DiaryLineCorrection) { saving[correction.id] = correction }
    /// A line corrected after its day closed is a new row (its revision): whatever is open, saving or unsaved under the old id follows it.
    mutating func moved(from old: String, to new: String) {
        if let open = active, open.id == old { active = DiaryLineCorrection(id: new, original: open.original, text: open.text) }
        if let unsaved = failed.removeValue(forKey: old) { failed[new] = DiaryLineCorrection(id: new, original: unsaved.original, text: unsaved.text) }
        if let pending = saving.removeValue(forKey: old) { saving[new] = DiaryLineCorrection(id: new, original: pending.original, text: pending.text) }
    }
    mutating func finished(_ correction: DiaryLineCorrection, saved: Bool) {
        if saving[correction.id] == correction { saving[correction.id] = nil }
        guard !saved else { return }
        if let active, active.id == correction.id {
            // The field is open on that line and began from these words: what it saves next carries them, measured from the stored text.
            self.active = DiaryLineCorrection(id: active.id, original: correction.original, text: active.text)
        } else {
            failed[correction.id] = correction
        }
    }
}

struct DiaryLineEditSheet: View {
    @Bindable var app: AppSession
    let edit: DiaryLineEdit
    let saved: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var failure: String?
    @State private var saving = false
    @State private var confirmDiscard = false
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("يبقى نصّك الأول محفوظًا، ويظهر السطر بعلامة «عُدّل».").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                TextEditor(text: $text).font(DiaryType.writing).scrollContentBackground(.hidden).focused($focused)
                    .padding(12).background(theme.surface, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).stroke(theme.line) }
                    .accessibilityIdentifier("diary-line-edit-text")
                if let failure { Text(failure).font(MadarTypography.body()).foregroundStyle(theme.color("late")) }
            }.padding(18).background(theme.background).foregroundStyle(theme.ink)
                .navigationTitle("عدّل السطر").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { if text == edit.text { dismiss() } else { confirmDiscard = true } }.madarWaitsForSave().accessibilityIdentifier("diary-line-edit-cancel") }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("احفظ") { guard !saving else { return }; saving = true; Task { defer { saving = false }
                            do { try await AppDiaryService(app: app).edit(edit.id, text: text); saved(); dismiss() } catch { failure = madarUserMessage(error) } } }
                            .disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text == edit.text).accessibilityIdentifier("diary-line-edit-save")
                    }
                }.toolbarBackground(theme.background, for: .navigationBar).tint(theme.accent)
                .onAppear { text = edit.text; focused = true }
                // A typed change is not lost to a stray swipe or cancel.
                .madarSheetLock(saving: saving, draft: text != edit.text)
                .alert("تتجاهل تعديلك؟", isPresented: $confirmDiscard) {
                    Button("تجاهل التعديل", role: .destructive) { dismiss() }
                    Button("أكمل التعديل", role: .cancel) {}
                }
        }.diaryRootDraftBlocking(app)
    }
}

struct DiaryOriginalSheet: View {
    let text: String
    @Environment(\.roomTheme) private var theme
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("النص كما كُتب أول مرة").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                Text(text).font(DiaryType.writing).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("diary-line-original")
            }.padding(22)
        }.background(theme.background).foregroundStyle(theme.ink)
    }
}
