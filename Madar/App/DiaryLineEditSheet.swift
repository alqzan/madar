import SwiftUI
import MadarCore
import MadarDesign

/// RD1 · editing a written line. Before the freeze it is corrected in place; after it the original stays and the
/// page marks the line «عُدّل». Both are undoable.
struct DiaryLineEdit: Identifiable, Equatable { let id: String; let text: String }

/// Review plan 02 §١: one line corrected where it stands on the page.
struct DiaryLineCorrection: Equatable {
    var id: String
    /// The words the line held when it was opened.
    var original: String
    var text: String
    /// Increases with every typed revision so a late save result cannot replace newer words.
    var generation: Int = 0
    /// Words worth saving: changed and not cleared (clearing a line never deletes it or its attachments).
    var hasWords: Bool { text != original && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Session-only recovery for a correction whose save failed after its page closed. Nothing is written to persistent storage.
struct DiaryCorrectionDraftCache: Equatable {
    enum Phase: Equatable { case editing, saving, failed }
    private struct Record: Equatable {
        var correction: DiaryLineCorrection
        var phase: Phase
    }
    private var drafts: [String: Record] = [:]
    /// Frozen edits create a new row. Queued saves follow that revision without ever targeting the replaced row again.
    private var redirects: [String: String] = [:]
    private var completedGeneration: [String: Int] = [:]
    private var cancelledThroughGeneration: [String: Int] = [:]
    /// Only a command that has actually been handed to the store can require a compensating reversion.
    private var submittedGeneration: [String: Int] = [:]

    private func resolvedID(_ id: String) -> String {
        var current = id, visited = Set<String>()
        while let next = redirects[current], visited.insert(current).inserted { current = next }
        return current
    }
    func draft(for id: String) -> DiaryLineCorrection? { drafts[resolvedID(id)]?.correction }
    func failedDraft(for id: String) -> DiaryLineCorrection? {
        let record = drafts[resolvedID(id)]
        return record?.phase == .failed ? record?.correction : nil
    }
    /// Only real failures are rendered with a retry action; in-flight and currently typed drafts are not stale errors.
    func failedDrafts(for ids: Set<String>) -> [DiaryLineCorrection] {
        ids.compactMap { id in
            guard let record = drafts[resolvedID(id)], record.phase == .failed else { return nil }
            return record.correction
        }
    }
    mutating func queuedSave(_ correction: DiaryLineCorrection) -> DiaryLineCorrection? {
        let id = resolvedID(correction.id)
        let current = drafts[id]?.correction
        let result = current ?? correction
        guard result.generation > (completedGeneration[id] ?? -1), result.generation > (cancelledThroughGeneration[id] ?? -1) else { return nil }
        guard result.hasWords else {
            // A revert typed before the older save was submitted means there is nothing to write.
            if submittedGeneration[id].map({ $0 < result.generation }) != true {
                cancelledThroughGeneration[id] = max(cancelledThroughGeneration[id] ?? -1, result.generation)
                if (drafts[id]?.correction.generation ?? -1) <= result.generation { drafts[id] = nil }
            }
            return nil
        }
        var resultWithResolvedID = result; resultWithResolvedID.id = id
        return resultWithResolvedID
    }

    mutating func update(_ correction: DiaryLineCorrection) {
        let id = resolvedID(correction.id)
        var value = correction; value.id = id
        if let existing = drafts[id] {
            guard value.generation >= existing.correction.generation else { return }
            value.original = existing.correction.original
        }
        drafts[id] = Record(correction: value, phase: .editing)
    }
    mutating func markSaving(_ correction: DiaryLineCorrection) {
        let id = resolvedID(correction.id)
        guard var record = drafts[id], record.correction.generation == correction.generation else { return }
        record.phase = .saving; drafts[id] = record
    }
    mutating func markSubmitted(_ correction: DiaryLineCorrection) {
        let id = resolvedID(correction.id)
        submittedGeneration[id] = max(submittedGeneration[id] ?? -1, correction.generation)
    }
    /// A delayed failure changes only the exact version it tried to save; it cannot label a newer edit as failed.
    mutating func retainFailure(_ correction: DiaryLineCorrection) {
        let id = resolvedID(correction.id)
        if submittedGeneration[id] == correction.generation { submittedGeneration[id] = nil }
        if var record = drafts[id] {
            if record.correction.generation > correction.generation {
                // The user reverted to the original while this older save was running. Since it failed,
                // the stored text is already the requested result and no retry is needed.
                if record.correction.text == correction.original {
                    cancelledThroughGeneration[id] = max(cancelledThroughGeneration[id] ?? -1, record.correction.generation)
                    drafts[id] = nil
                    return
                }
                // This failed attempt belongs to older words. Leave the newer draft in its current phase;
                // only its own failed write may show a retry state.
                return
            }
            guard record.correction.generation == correction.generation else { return }
            record.phase = .failed; drafts[id] = record
        } else {
            guard correction.generation > (cancelledThroughGeneration[id] ?? -1) else { return }
            var value = correction; value.id = id
            drafts[id] = Record(correction: value, phase: .failed)
        }
    }
    /// A successful older write rebases any newer queued text onto the revision row it just created.
    @discardableResult mutating func complete(_ saved: DiaryLineCorrection, revisionID: String) -> DiaryLineCorrection? {
        let sourceID = resolvedID(saved.id), destinationID = resolvedID(revisionID)
        completedGeneration[destinationID] = max(completedGeneration[destinationID] ?? -1, saved.generation)
        if submittedGeneration[sourceID] == saved.generation { submittedGeneration[sourceID] = nil }
        guard sourceID != destinationID || drafts[sourceID] != nil else { return nil }
        if sourceID != destinationID {
            for key in Array(redirects.keys) where resolvedID(key) == sourceID { redirects[key] = destinationID }
            redirects[sourceID] = destinationID
            if let submitted = submittedGeneration.removeValue(forKey: sourceID) {
                submittedGeneration[destinationID] = max(submittedGeneration[destinationID] ?? -1, submitted)
            }
            if let cancelled = cancelledThroughGeneration.removeValue(forKey: sourceID) {
                cancelledThroughGeneration[destinationID] = max(cancelledThroughGeneration[destinationID] ?? -1, cancelled)
            }
        }
        guard let record = drafts.removeValue(forKey: sourceID), record.correction.generation > saved.generation else { return nil }
        var rebased = record.correction
        rebased.id = destinationID
        rebased.original = saved.text
        guard rebased.hasWords else {
            completedGeneration[destinationID] = max(completedGeneration[destinationID] ?? -1, rebased.generation)
            return nil
        }
        if let existing = drafts[destinationID], existing.correction.generation > rebased.generation { return nil }
        let phase = record.phase
        drafts[destinationID] = Record(correction: rebased, phase: phase)
        guard phase != .failed, submittedGeneration[destinationID].map({ $0 > saved.generation }) != true else { return nil }
        return rebased
    }
    mutating func discard(_ correction: DiaryLineCorrection) {
        let key = resolvedID(correction.id)
        guard (drafts[key]?.correction.generation ?? -1) <= correction.generation else { return }
        if correction.text == correction.original, submittedGeneration[key].map({ $0 < correction.generation }) == true {
            var revert = correction; revert.id = key
            drafts[key] = Record(correction: revert, phase: .editing)
            return
        }
        cancelledThroughGeneration[key] = max(cancelledThroughGeneration[key] ?? -1, correction.generation)
        drafts[key] = nil
    }
    mutating func clearAll() {
        drafts.removeAll(); redirects.removeAll(); completedGeneration.removeAll(); cancelledThroughGeneration.removeAll(); submittedGeneration.removeAll()
    }
}

/// Review plan 02 §٢: the page's corrections. The one being typed is saved at every boundary (another line, another day, the
/// background, leaving the page); a save under way or a failed one keeps its words, so no typed word is lost to a stray touch.
/// Nothing is stored beyond the page: the words reach the line itself through the existing edit command.
struct DiaryCorrections: Equatable {
    private(set) var active: DiaryLineCorrection?
    private(set) var failed: [String: DiaryLineCorrection] = [:]
    private var saving: [String: DiaryLineCorrection] = [:]
    private var nextGeneration = 0
    private var cancelledThroughGeneration: [String: Int] = [:]

    /// Opens `id` (showing `text`); returns the correction being left when it has words to save.
    mutating func begin(id: String, text: String) -> DiaryLineCorrection? {
        guard active?.id != id else { return nil }
        let leaving = end()
        // Unsaved or still-saving words come back, never the older stored ones the page may still show.
        let pending = [failed[id], saving[id]].compactMap { $0 }.max { $0.generation < $1.generation }
        active = DiaryLineCorrection(id: id, original: pending?.original ?? text, text: pending?.text ?? text, generation: pending?.generation ?? 0)
        return leaving
    }
    mutating func type(_ text: String, generation: Int? = nil) {
        guard var current = active, current.text != text else { return }
        nextGeneration = max(max(nextGeneration + 1, generation ?? 0), current.generation + 1)
        current.text = text; current.generation = nextGeneration
        active = current
        if let failed = failed[current.id], failed.generation < current.generation { self.failed[current.id] = nil }
    }
    mutating func restorePending(_ correction: DiaryLineCorrection) {
        guard failed[correction.id].map({ $0.generation >= correction.generation }) != true else { return }
        failed[correction.id] = correction
    }
    mutating func restoreSaving(_ correction: DiaryLineCorrection) {
        guard saving[correction.id].map({ $0.generation >= correction.generation }) != true else { return }
        saving[correction.id] = correction
    }
    /// Closes the open line; returns it when it has words to save.
    mutating func end() -> DiaryLineCorrection? {
        guard let current = active else { return nil }
        active = nil
        return current.hasWords ? current : nil
    }
    /// The unsaved words of `id`, taken out to be saved again.
    mutating func takeFailed(_ id: String) -> DiaryLineCorrection? { failed.removeValue(forKey: id) }
    mutating func started(_ correction: DiaryLineCorrection) {
        if saving[correction.id].map({ $0.generation > correction.generation }) == true { return }
        saving[correction.id] = correction
        if failed[correction.id].map({ $0.generation <= correction.generation }) == true { failed[correction.id] = nil }
    }
    /// A line corrected after its day closed is a new row (its revision): whatever is open, saving or unsaved under the old id follows it.
    mutating func moved(from old: String, to new: String, after saved: DiaryLineCorrection) {
        func rebased(_ correction: DiaryLineCorrection) -> DiaryLineCorrection {
            .init(id: new, original: saved.text, text: correction.text, generation: correction.generation)
        }
        if let open = active, open.id == old { active = rebased(open) }
        if let unsaved = failed.removeValue(forKey: old), unsaved.generation > saved.generation { failed[new] = rebased(unsaved) }
        if let pending = saving.removeValue(forKey: old), pending.generation > saved.generation { saving[new] = rebased(pending) }
        if let cancelled = cancelledThroughGeneration.removeValue(forKey: old) { cancelledThroughGeneration[new] = max(cancelledThroughGeneration[new] ?? -1, cancelled) }
    }
    mutating func cancelPendingSave(_ id: String, throughGeneration generation: Int) {
        cancelledThroughGeneration[id] = max(cancelledThroughGeneration[id] ?? -1, generation)
        if failed[id]?.generation ?? -1 <= generation { failed[id] = nil }
    }
    mutating func adoptNewer(_ correction: DiaryLineCorrection) {
        guard let current = active, current.id == correction.id, current.generation < correction.generation else { return }
        active = correction
    }
    mutating func finished(_ correction: DiaryLineCorrection, saved: Bool) {
        if saving[correction.id] == correction { saving[correction.id] = nil }
        if saved {
            if failed[correction.id].map({ $0.generation <= correction.generation }) == true { failed[correction.id] = nil }
            if let open = active, open.id == correction.id, open.generation >= correction.generation {
                active = .init(id: open.id, original: correction.text, text: open.text, generation: open.generation)
            }
            return
        }
        guard correction.generation > (cancelledThroughGeneration[correction.id] ?? -1) else { return }
        if let active, active.id == correction.id {
            guard active.generation >= correction.generation else { return }
            self.active = .init(id: active.id, original: correction.original, text: active.text, generation: active.generation)
        } else {
            if saving[correction.id].map({ $0.generation > correction.generation }) == true { return }
            if failed[correction.id].map({ $0.generation > correction.generation }) == true { return }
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
