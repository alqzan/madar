import SwiftData
import SwiftUI
import MadarCore
import MadarData
import MadarDesign

/// Owner, 30 Oct 2026: a note written on a passage («دُوّنت الملاحظة في دفتر الكتاب») had no place to be read again or
/// edited. The book card now lists the book's margin notes, and each opens in a full page with the passage above it,
/// so a long note keeps room to breathe while the keyboard is up. Edits reuse `notebook.savePage` with the same id.
struct MihbaraMarginNote: Identifiable, Equatable {
    let id: UUID; let bookID: UUID; var text: String; let locator: String; let page: Int?; let updatedAt: Date
    /// The passage the note was written on, from the saved locator («text.highlight»), when it carries one.
    var passage: String? {
        guard let data = locator.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["text"] as? [String: Any] else { return nil }
        let value = ((text["highlight"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// A note on the book as a whole, not on a passage: the reader's locator shape with the book itself as its place.
    static let bookLocator = #"{"href":"book","type":"text/plain"}"#

    @MainActor static func load(_ app: AppSession, bookID: UUID) throws -> [MihbaraMarginNote] {
        let target: UUID? = bookID
        let onBook = #Predicate<NotebookNote> { note in note.targetID == target && note.link == "page" }
        return try ModelContext(app.container).fetch(FetchDescriptor<NotebookNote>(predicate: onBook))
            .filter { !$0.isPrivate && $0.deletedAt == nil && $0.mergedInto == nil }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .compactMap { row in
                guard let data = row.locatorJSON, let locator = String(data: data, encoding: .utf8) else { return nil }
                return .init(id: row.id, bookID: bookID, text: row.text, locator: locator, page: row.page, updatedAt: row.updatedAt)
            }
            .sorted { ($0.page ?? .max, $1.updatedAt) < ($1.page ?? .max, $0.updatedAt) }
    }
}

struct MihbaraMarginNotesSection: View {
    let app: AppSession
    let bookID: UUID
    /// FB-34 (owner, 5 Nov: «ابي اكتب بحاشيه كل كتاب»): a new margin note sits at the page you stand on.
    var page: Int? = nil
    @Environment(\.roomTheme) private var theme
    @State private var notes: [MihbaraMarginNote] = []
    private var digits: MadarNumberFormatter { .init(style: app.string("core.numerals") == "western" ? .western : .hindi) }

    var body: some View {
        // A container that always exists, so `.task` runs even before there is anything to list.
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(notes.isEmpty ? "حاشية الكتاب" : "حواشيك على الكتاب").font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
                Spacer()
                NavigationLink {
                    MihbaraMarginNoteEditor(app: app, note: .init(id: UUID(), bookID: bookID, text: "", locator: MihbaraMarginNote.bookLocator, page: page, updatedAt: .now)) { load() }
                        .environment(\.roomTheme, theme)
                } label: { Label("اكتب في الحاشية", systemImage: "square.and.pencil").font(MadarTypography.caption()).frame(minHeight: 44) }
                .accessibilityIdentifier("mihbara-margin-new")
            }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes) { note in
                        NavigationLink {
                            MihbaraMarginNoteEditor(app: app, note: note) { load() }.environment(\.roomTheme, theme)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                if let passage = note.passage {
                                    Text("«" + passage + "»").font(.custom("Amiri-Regular", size: 15, relativeTo: .callout))
                                        .foregroundStyle(theme.secondaryInk).lineLimit(1)
                                }
                                Text(note.text).font(MadarTypography.body()).lineLimit(3).multilineTextAlignment(.leading)
                                if let page = note.page { Text("صفحة " + digits.string(page)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            .background(theme.surface, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(.madarPlain).accessibilityIdentifier("mihbara-margin-note-" + note.id.uuidString)
                    }
                }
            }
        }
        .task { load() }
    }
    private func load() { notes = (try? MihbaraMarginNote.load(app, bookID: bookID)) ?? [] }
}

/// A full page: the passage stays in view above the note, and the editor takes the rest of the screen.
struct MihbaraMarginNoteEditor: View {
    let app: AppSession
    let note: MihbaraMarginNote
    let onSaved: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false
    @State private var rootBlockerID = UUID()
    @State private var alert: String?
    @State private var confirmDiscard = false
    @FocusState private var focused: Bool
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasDraft: Bool { trimmed != note.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !saving && hasDraft && !trimmed.isEmpty && trimmed.count <= 2000 }

    init(app: AppSession, note: MihbaraMarginNote, onSaved: @escaping () -> Void) {
        self.app = app
        self.note = note
        self.onSaved = onSaved
        _text = State(initialValue: note.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
#if DEBUG
            if ProcessInfo.processInfo.environment["MADAR_UI_MIHBARA_ROOT_ROUTE_HARNESS"] == "1" {
                Button("اختبر رابط الجذر") { app.open(URL(string: "madar://mihbara")!) }
                    .accessibilityIdentifier("mihbara-margin-root-route")
            }
#endif
            if let passage = note.passage {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(theme.accentFill).frame(width: 3)
                    Text(passage).font(.custom("Amiri-Regular", size: 17, relativeTo: .body)).lineSpacing(4).lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("mihbara-margin-passage")
            }
            TextEditor(text: $text).font(MadarTypography.body()).scrollContentBackground(.hidden).focused($focused)
                .padding(10).background(theme.surface, in: .rect(cornerRadius: 16))
                .disabled(saving)
                .accessibilityLabel("نص الملاحظة").accessibilityIdentifier("mihbara-margin-text")
            Text(trimmed.count > 2000 ? "اختصر الملاحظة إلى ألفي حرف حتى تُحفظ." :  (note.passage == nil ? "تبقى في حاشية الكتاب، وتظهر لك على الرف حين تقترب منها." : "تبقى مربوطة بهذه الفقرة في حاشية الكتاب."))
                .font(MadarTypography.fine()).foregroundStyle(trimmed.count > 2000 ? theme.ink : theme.secondaryInk)
        }
        .padding(20)
        .background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink).tint(theme.accent)
        .navigationTitle(note.page.map { "هامش صفحة " + MadarNumberFormatter(style: app.string("core.numerals") == "western" ? .western : .hindi).string($0) } ?? "هامش")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if hasDraft { confirmDiscard = true } else { dismiss() }
                } label: {
                    Label("رجوع", systemImage: "chevron.backward")
                }
                .madarWaitsForSave()
                .accessibilityIdentifier("mihbara-margin-back")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("احفظ") { save() }
                    .disabled(!canSave)
                    .accessibilityIdentifier("mihbara-margin-save")
            }
        }
        .onAppear { focused = true }
        .alert("تترك تعديلات الحاشية؟", isPresented: $confirmDiscard) {
            if canSave { Button("احفظ واخرج") { save() } }
            Button("اترك التعديلات", role: .destructive) { dismiss() }
                .accessibilityIdentifier("mihbara-margin-discard")
            Button("أكمل الكتابة", role: .cancel) {}
                .accessibilityIdentifier("mihbara-margin-keep-editing")
        }
        // The book card is a sheet that covers the app's own alert, so a failed save says so here.
        .alert("الهامش", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("أكمل الكتابة", role: .cancel) { alert = nil }
        } message: { Text(alert ?? "") }
        .madarSheetLock(saving: saving, draft: hasDraft)
        .onChange(of: saving || hasDraft, initial: true) { _, blocked in
            app.setMihbaraRootDraftBlocker(rootBlockerID, active: blocked)
        }
        .onDisappear { app.setMihbaraRootDraftBlocker(rootBlockerID, active: false) }
    }

    private func save() {
        guard canSave else { return }
        saving = true
        var payload: [String: MadarCore.JSONValue] = ["id": .string(note.id.uuidString), "bookID": .string(note.bookID.uuidString), "text": .string(trimmed), "locator": .string(note.locator)]
        if let page = note.page { payload["page"] = .number(Double(page)) }
        Task {
            defer { saving = false }
            do { try await app.executeBookCommand("notebook.savePage", payload: payload, undoMessage: "عُدّلت الملاحظة"); onSaved(); dismiss() }
            catch { alert = madarUserMessage(error) }
        }
    }
}
