import SwiftUI
import SwiftData
import MadarCore
import MadarData
import MadarDesign
import MadarMoney
import MadarCommands

/// Category picker for one movement; the optional pin saves the same choice as this merchant's future manual suggestion.
struct MoneyCategorizeSheet: View {
    let app: AppSession
    let draft: MoneyMessageDraft
    /// When set, picking a category also confirms the draft right after (the ✓ button's own command and payload).
    var confirmPayload: [String: MadarCore.JSONValue]? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @State private var loading = true
    @State private var categories: [MoneyRuleCategory] = []
    @State private var loadFailure: String?
    @State private var failure: String?
    @State private var rootBlockerID = UUID()
    @State private var saving = false
    @State private var pendingCategoryID: UUID?
    @State private var commandID = UUID()
    @State private var injectedFailure = false
    /// The category this merchant has been given before, offered first so a repeat purchase takes one tap.
    @State private var suggestedID: UUID?
    /// The category is saved but the approval failed: only «أعد الاعتماد» is offered, the choice is kept.
    @State private var categorySaved = false
    @State private var pinForMerchant = false
    private var service: AppMoneyService { .init(app: app) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button { dismiss() } label: { Label("إلغاء", systemImage: "xmark").font(MadarTypography.caption()).frame(minHeight: 44) }.madarWaitsForSave()
                        .disabled(saving).accessibilityIdentifier("money-categorize-close")
                    Spacer()
                    Text("صنّف الحركة").font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
                }
                Text(draft.title).font(MadarTypography.cardTitle()).foregroundStyle(theme.secondaryInk)
                VStack(alignment: .leading, spacing: 6) {
                    Text("اختر فئة لهذه الحركة. ويتعلّم مدار من اختياراتك ليقترحها لاحقًا.")
                        .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).background(theme.surface, in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).stroke(theme.line.opacity(0.7), lineWidth: 1) }
                if let merchant = MoneyMerchantRuleName.resolved(draft.merchantName) {
                    Toggle(isOn: $pinForMerchant) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("ثبّت الفئة لهذا التاجر").font(MadarTypography.caption())
                            Text("ستُقترح في عملياتك اليدوية القادمة مع «\(merchant)».")
                                .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        }
                    }
                    .tint(theme.color("accent")).disabled(saving || categorySaved)
                    .accessibilityIdentifier("money-categorize-pin-merchant")
                }
                if let failure {
                    Text(failure).font(MadarTypography.caption()).foregroundStyle(theme.color("dueText"))
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surface, in: .rect(cornerRadius: 14)).accessibilityIdentifier("money-categorize-error")
                }
                if loading {
                    ProgressView("يقرأ التصنيفات…").frame(maxWidth: .infinity, minHeight: 120)
                } else if let loadFailure {
                    Text(loadFailure).font(MadarTypography.body()).foregroundStyle(theme.color("dueText"))
                    Button { loadCategories() } label: { Text("أعِد المحاولة").frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("money-categorize-load-retry")
                } else if categories.isEmpty {
                    Text("لا توجد تصنيفات متاحة لهذه الحركة.").font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                } else {
                    if let suggested = categories.first(where: { $0.id == suggestedID }), suggested.id != draft.categoryID {
                        Button { save(suggested) } label: {
                            Label("اخترتَ «" + suggested.name + "» لهذا التاجر", systemImage: "sparkles")
                                .font(MadarTypography.body().bold()).foregroundStyle(theme.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 54).background(theme.color("accent"), in: .rect(cornerRadius: 16))
                        }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("money-categorize-suggested")
                    }
                    if categorySaved, confirmPayload != nil {
                        Button { approveAgain() } label: {
                            Text("أعد الاعتماد").font(MadarTypography.body().bold()).foregroundStyle(theme.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 54).background(theme.color("accent"), in: .rect(cornerRadius: 16))
                        }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("money-categorize-reapprove")
                    }
                    if confirmPayload != nil, draft.needsRate {
                        Text("لن تُعتمد الحركة قبل إكمال سعر الصرف.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                            Button { save(category) } label: {
                                HStack(spacing: 12) {
                                    if saving && pendingCategoryID == category.id { ProgressView().tint(theme.color("reserveText")) }
                                    else { Image(systemName: draft.categoryID == category.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(draft.categoryID == category.id ? theme.color("surplusText") : theme.secondaryInk) }
                                    Label(category.name, systemImage: MoneyCategoryIcon.symbol(category.icon, name: category.name))
                                        .font(MadarTypography.cardTitle())
                                    Spacer()
                                    if failure != nil && pendingCategoryID == category.id {
                                        Label("حاول مرة أخرى", systemImage: "arrow.clockwise")
                                            .font(MadarTypography.fine()).foregroundStyle(theme.color("dueText"))
                                    } else if draft.categoryID == category.id {
                                        Text("الحالي").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.madarPlain).disabled(saving || categorySaved).accessibilityIdentifier("money-categorize-" + category.name)
                            if index < categories.count - 1 { Rectangle().fill(theme.line.opacity(0.55)).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 14).background(theme.surface, in: .rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).stroke(theme.line.opacity(0.7), lineWidth: 1) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .foregroundStyle(theme.ink).background(theme.background.ignoresSafeArea())
        .environment(\.layoutDirection, .rightToLeft).toolbarVisibility(.hidden, for: .navigationBar)
        .task { loadCategories(); loadSuggestion() }.madarSheetLock(saving: saving)
        .onChange(of: pinForMerchant) { _, _ in
            if !saving && !categorySaved { pendingCategoryID = nil; commandID = UUID() }
        }
        .onChange(of: saving, initial: true) { _, blocked in app.setMoneyRootDraftBlocker(rootBlockerID, active: blocked) }
        .onDisappear { app.setMoneyRootDraftBlocker(rootBlockerID, active: false) }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("money-categorize-sheet")
    }

    private func loadCategories() {
        loading = true; loadFailure = nil
        do { categories = try service.categories() }
        catch { loadFailure = "تعذّرت قراءة التصنيفات. أعد المحاولة." }
        loading = false
    }

    /// The merchant-learning lookup the expense sheet uses, asked once for this draft's merchant.
    private func loadSuggestion() {
        guard let name = MoneyMerchantRuleName.resolved(draft.merchantName) else { return }
        let container = app.container
        // Every confirmed movement is read to learn the merchant: off the main thread, so the sheet opens at once.
        Task {
            let id = await Task.detached(priority: .userInitiated) { try? Self.learnedCategory(container: container, merchant: name) }.value
            if let id { suggestedID = id }
        }
    }
    nonisolated private static func learnedCategory(container: ModelContainer, merchant: String) throws -> UUID? {
        let context = ModelContext(container)
        let confirmed = try MoneyRepository(context: context).confirmedTransactions()
        let threshold = Int(try SettingsStore(context: context).value(for: "mal.merchantLearnAfter").number ?? 3)
        let live = Set(try context.fetch(FetchDescriptor<MadarData.Category>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }.map(\.id))
        let key = MerchantKey.key(merchant)
        let pinned = try context.fetch(FetchDescriptor<MerchantRule>())
            .filter { $0.deletedAt == nil && $0.mergedInto == nil && MerchantKey.key($0.pattern) == key }
            .sorted { $0.updatedAt > $1.updatedAt }
            .first?.categoryID
        if let pinned, live.contains(pinned) { return pinned }
        let samples = confirmed.map { row in
            MerchantCategoryLearning.Sample(transactionID: row.id, merchant: row.merchant ?? row.counterparty,
                categoryID: row.categoryID, categorySource: row.categorySource, kind: row.kind,
                reviewState: row.reviewState, isDeleted: row.deletedAt != nil, isMerged: row.mergedInto != nil)
        }
        return MerchantCategoryLearning.makeIndex(samples: samples, liveCategoryIDs: live).result(for: merchant, threshold: threshold).suggestedCategoryID
    }

    /// The approval alone after a saved category (never a second categorize).
    private func approveAgain() {
        guard !saving, let confirmPayload else { return }
        saving = true; failure = nil
        Task { @MainActor in
            do {
                try await app.executeMoneyCommand("money.confirmTransaction", payload: confirmPayload)
                categorySaved = false
                dismiss()
            } catch {
                self.failure = "صُنّفت الحركة لكن لم تُعتمد: " + madarUserMessage(error)
            }
            saving = false
        }
    }

    private func save(_ category: MoneyRuleCategory) {
        guard !saving, !categorySaved else { return }
        if pendingCategoryID != category.id {
            pendingCategoryID = category.id; commandID = UUID()
        }
        let commandID = commandID
        saving = true; failure = nil
        Task { @MainActor in
            do {
                #if DEBUG
                let environment = ProcessInfo.processInfo.environment
                if !injectedFailure, UUID(uuidString: environment["MADAR_UI_STORE_ID"] ?? "") != nil,
                   environment["MADAR_UI_MONEY_CATEGORIZE_FAILURE_ONCE"] == "1" {
                    injectedFailure = true
                    throw DataError.authenticationFailed
                }
                #endif
                var payload: [String: MadarCore.JSONValue] = [
                    "id": .string(draft.id.uuidString), "categoryID": .string(category.id.uuidString)
                ]
                if pinForMerchant { payload["pinForMerchant"] = .bool(true) }
                try await app.executeMoneyCommand("money.categorize", payload: payload, id: commandID)
                if let confirmPayload {
                    do { try await app.executeMoneyCommand("money.confirmTransaction", payload: confirmPayload) }
                    catch {
                        // The category is saved; only the approval failed, so say so and leave the draft in the list.
                        self.failure = (pinForMerchant ? "صُنّفت الحركة وثُبّتت الفئة للتاجر، لكن لم تُعتمد: " : "صُنّفت الحركة لكن لم تُعتمد: ") + madarUserMessage(error)
                        categorySaved = true
                        saving = false
                        return
                    }
                }
                dismiss()
            } catch {
                self.failure = "تعذّر حفظ التصنيف. بقي اختيارك هنا؛ حاول مرة أخرى."
            }
            saving = false
        }
    }
}

/// A category's own symbol, else one read from its name, else a tag.
enum MoneyCategoryIcon {
    static func symbol(_ icon: String, name: String = "") -> String {
        if !icon.isEmpty, UIImage(systemName: icon) != nil { return icon }
        let guesses: [(String, String)] = [("مطعم", "fork.knife"), ("مطاعم", "fork.knife"), ("قهوة", "cup.and.saucer"), ("بقالة", "cart"), ("بنزين", "fuelpump"), ("وقود", "fuelpump"),
                                           ("صحة", "cross.case"), ("سفر", "airplane"), ("ملابس", "tshirt"), ("فواتير", "doc.text"), ("هدايا", "gift"), ("أخرى", "shippingbox")]
        return guesses.first { name.contains($0.0) }?.1 ?? "tag"
    }
}
