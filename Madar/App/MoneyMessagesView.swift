import SwiftUI
import MadarCore
import MadarData
import MadarDesign
import MadarMoney
import MadarCommands

/// «رسائل البنك» (`mal/07-Z-R18-msg-1`): three arches, the statement waiting for its card, the drafts with ✓/✕,
/// «تحتاج نظرة», one «اعتمد الواضح», and «الصق رسائل» as the fallback channel (§7.5 F09).
struct MoneyMessagesView: View {
    let app: AppSession
    @Binding var revealed: Bool
    private let hostsUndoLocally: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var reading: MoneyMessagesReading?
    @State private var tailQuestions: [MoneyTailQuestion] = []
    @State private var failure: String?
    @State private var note: String?
    @State private var deleteFailureID: UUID?
    @State private var injectedDeleteFailure = false
    /// Commands in flight, keyed by name and row, so a second tap on the same button is ignored instead of
    /// reaching the handler as a duplicate and showing a false «لم يُحفظ».
    @State private var inFlight: Set<String> = []
    @State private var categorizing: MoneyMessageDraft?
    /// The purchase chosen by hand for a refund draft; it travels with the confirmation.
    @State private var refundChoice: [UUID: UUID] = [:]
    @State private var guideOpen = false
    @State private var budgetOpen = false
    @State private var salary: SalaryRoute?
    private struct SalaryRoute: Identifiable, Hashable { var id: UUID }
    @State private var bigExpense: MoneyBigExpenseRoute?
    /// Ready rows picked for one batch approval («اعتمد المحدد») or every ready row («اعتمد الواضح»). A picked set that empties
    /// because its rows left the list stays «المحدد»; only the owner's own untick returns to «الكل» (review 02 ٧).
    @State private var batch: BatchApproval.Mode = .all
    @State private var saving = false
    /// Unreadable messages stay hidden until the user asks for one (never in an accessibility label while hidden).
    @State private var looksRevealed = false
    @State private var detailsOpen = false
    @State private var rateDraft: MoneyMessageDraft?
    @State private var pickingInstalment: MoneyMessageDraft?
    @Environment(\.scenePhase) private var scenePhase
    private var theme: RoomTheme { .init(room: "mal", dark: colorScheme == .dark) }
    private var service: AppMoneyService { .init(app: app) }
    private var visible: Bool { revealed || !app.bool("core.hideMoneyUntilTouch") }
    init(app: AppSession, revealed: Binding<Bool>, hostsUndoLocally: Bool = false) {
        self.app = app; self._revealed = revealed; self.hostsUndoLocally = hostsUndoLocally
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                if let reading {
                    inboxSummary(reading)
                    clearButton(reading)
                    ForEach(tailQuestions) { question in
                        MoneyTailQuestionCard(question: question, digits: service.digits, answer: { candidate, kind in
                            run("money.attachTail", MoneyBankInsightsCopy.attachPayload(question, candidate: candidate, kind: kind))
                        }, skip: { MoneyTailSkips.skip(question.id); tailQuestions.removeAll { $0.id == question.id } })
                    }
                    ForEach(reading.statements) { statementCard($0) }
                    ForEach(reading.drafts) { draftRow($0) }
                    if !reading.looks.isEmpty { looks(reading.looks) }
                    if reading.drafts.isEmpty && reading.statements.isEmpty && reading.looks.isEmpty && tailQuestions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("لا شيء ينتظر").font(MadarTypography.cardTitle())
                            Text("كل رسالة وصلت حُسمت. ما يصل عبر الاختصار يظهر هنا للمراجعة.").font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                        }.padding(.vertical, 24).accessibilityIdentifier("money-messages-empty")
                    }
                    details(reading)
                } else if let failure {
                    Text(failure).font(MadarTypography.body()); Button("أعِد المحاولة", action: load).frame(minHeight: 44)
                } else { ProgressView().frame(maxWidth: .infinity, minHeight: 240) }
            }.padding(.horizontal, 16).padding(.bottom, 30).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.clipped().background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink)
            .safeAreaInset(edge: .bottom) {
                if hostsUndoLocally && app.undoToastVisible {
                    app.undoToast().hostsUndo(app).accessibilityIdentifier("money-messages-undo")
                }
            }
            .environment(\.roomTheme, theme).toolbarVisibility(.hidden, for: .navigationBar)
            .task { load() }.onChange(of: app.moneyRevision) { load() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { looksRevealed = false } }
            .onDisappear { looksRevealed = false }
            .sheet(item: $rateDraft) { draft in MoneyRateSheet(app: app, draft: draft, done: { rateDraft = nil; load() }).environment(\.roomTheme, theme) }
            .sheet(item: $pickingInstalment) { draft in MoneyInstalmentPickerSheet(app: app, draft: draft, done: { pickingInstalment = nil; note = nil; load() }).environment(\.roomTheme, theme) }
            .sheet(item: $categorizing) { draft in
                // Owner, 10 Dec 2026 («ضغطة زر»): one tap on a category also approves a plain draft; salaries, big expenses,
                // incoming, refunds and possible duplicates keep their own step.
                // Review 02 ٦: choosing a category is never agreeing to a disputed or unchecked figure.
                let plain = !draft.isSalary && !draft.isBigExpense && !draft.isIncomingBankDraft && draft.refund == nil && !draft.possibleDuplicate && !draft.needsRate
                    && !draft.manualPurchaseWasSeparated
                    && draft.disagreement == nil && !draft.amountUnchecked
                MoneyCategorizeSheet(app: app, draft: draft, confirmPayload: plain ? MoneyPhase3Reader.confirmPayload(draft, choice: nil) : nil).environment(\.roomTheme, theme)
            }
            .fullScreenCover(item: $bigExpense) { route in MoneyBigExpenseView(app: app, route: route, revealed: $revealed) { bigExpense = nil; load() } }
            .navigationDestination(isPresented: $guideOpen) { MoneyShortcutGuideView(app: app) }
        .navigationDestination(isPresented: $budgetOpen) { MoneyBudgetView(app: app, revealed: $revealed) }
            .navigationDestination(item: $salary) { MoneySalaryView(app: app, salaryID: $0.id) }
            .accessibilityIdentifier("money-messages")
    }
    private var header: some View {
        HStack(spacing: 12) {
            Text("رسائل البنك").font(MadarTypography.title()).accessibilityIdentifier("money-messages-title")
                #if DEBUG
                .accessibilityValue(ProcessInfo.processInfo.environment["MADAR_UI_MONEY_FIXTURE"] == "bankCorpus" ? String(app.bankCorpusImportedInputCount) : "")
                #endif
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.title3).frame(width: 52, height: 52)
                    .glassEffect(.regular.interactive(), in: .circle)
            }.buttonStyle(.madarPlain).accessibilityLabel("إغلاق").accessibilityIdentifier("money-messages-close")
            Spacer()
        }.padding(.top, 8)
    }
    private func amount(_ minor: Int, currency: String? = nil) -> String { visible ? service.amount(minor, currency: currency) : "•••" }
    private func arches(_ reading: MoneyMessagesReading) -> some View {
        let items: [(String, String, Int, String, Color, Bool)] = [
            ("review", "للمراجعة", reading.pending, "ينتظر قرارك", theme.color("reserveText"), true),
            ("spent", "مصروف", reading.spentCount, reading.spentCount == 0 ? "لم يُعتمد شيء بعد" : amount(reading.spentMinor) + " اعتُمد اليوم", theme.color("dueText"), false),
            ("incoming", "وارد", reading.incomingCount, reading.incomingCount == 0 ? "لم يُعتمد شيء بعد" : amount(reading.incomingMinor) + " اعتُمد اليوم", theme.color("surplusText"), false)]
        return Group {
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items.filter { $0.0 != "review" }, id: \.0) { item in
                        HStack { Text(item.1).foregroundStyle(item.4); Spacer(); Text(service.digits.string(item.2)) }.font(MadarTypography.cardTitle())
                            .accessibilityIdentifier("money-messages-" + item.0)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    ForEach(items.filter { $0.0 != "review" }, id: \.0) { item in
                        VStack(spacing: 2) {
                            Text(item.1).font(.custom("thmanyahsans-Bold", size: 13, relativeTo: .subheadline)).foregroundStyle(item.4)
                            Text(service.digits.string(item.2)).font(.custom("thmanyahserifdisplay-Black", size: 26, relativeTo: .title))
                            Text(item.3).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        }.padding(.top, 16).padding(.bottom, 8).padding(.horizontal, 6).frame(maxWidth: .infinity)
                            .background { MessageArch().fill(item.5 ? theme.surface : .clear) }
                            .overlay { MessageArch().stroke(item.4.opacity(item.5 ? 1 : 0.7), lineWidth: item.5 ? 1.6 : 1) }
                            .overlay { MessageArch().inset(by: 6).stroke(item.4.opacity(0.45), style: .init(lineWidth: 0.8, dash: [1.5, 3])) }
                            .accessibilityElement(children: .combine).accessibilityIdentifier("money-messages-" + item.0)
                    }
                }
            }
        }
    }
    private func avatar(_ sender: String) -> some View {
        let letter = sender.trimmingCharacters(in: .whitespaces).first.map(String.init) ?? "؟"
        let palette = ["reserveText", "bills", "surplusText", "accent"]
        let tint = theme.color(palette[abs(sender.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % palette.count])
        return Text(letter).font(.custom("thmanyahserifdisplay-Bold", size: 20, relativeTo: .headline)).foregroundStyle(tint)
            .frame(width: 40, height: 40).background(tint.opacity(0.1), in: .circle).glassEffect(.regular.interactive(), in: .circle)
            .accessibilityHidden(true)
    }
    /// RU1: «·» never touches a digit.
    private func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.reduce("") { result, next in
            guard !result.isEmpty else { return next }
            let digit: (Character?) -> Bool = { $0.map { $0.isNumber } ?? false }
            return result + (digit(result.last) || digit(next.first) ? "، " : " · ") + next
        }
    }
    private func statementCard(_ s: MoneyMessageStatement) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                avatar(s.sender)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("كشف " + (s.cardName ?? "بطاقة")).font(MadarTypography.cardTitle())
                        Text("كشف بطاقة").font(MadarTypography.fine()).foregroundStyle(theme.color("accent")).padding(.horizontal, 6).padding(.vertical, 2)
                            .overlay { Rectangle().stroke(theme.color("accent"), lineWidth: 1) }
                    }
                    Text(joined([service.time(s.at), s.cardName ?? "", "تنتهي بـ" + service.digits.localized(s.last4)]))
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
            }
            if dynamicType.isAccessibilitySize {
                statementFigures(s)
                statementMiniature(s)
            } else {
                HStack(alignment: .center, spacing: 8) {
                    statementFigures(s)
                    Image(systemName: "arrow.left").font(.system(size: 12)).foregroundStyle(theme.color("reserveText")).accessibilityHidden(true)
                    statementMiniature(s)
                }
            }
            if s.currencyMismatch {
                Text("العملة تختلف عن عملة بطاقتك؛ لن يُطبَّق هذا الكشف على البطاقة.").font(MadarTypography.caption()).foregroundStyle(theme.color("dueText"))
                    .accessibilityIdentifier("money-statement-currency")
            }
            if let difference = s.differenceMinor, s.cardName != nil, !s.currencyMismatch {
                Text(figure: (difference > 0 ? "يزيد " : "ينقص ") + amount(abs(difference)) + " عن المسجّل على البطاقة منذ الكشف السابق")
                    .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-statement-difference")
            }
            if s.cardName == nil {
                Text("لا بطاقة معروفة تنتهي بهذه الأرقام؛ لن تُنشأ بطاقة دون علمك.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
            }
            HStack(spacing: 12) {
                if s.cardName != nil, !s.currencyMismatch {
                    Button { run("money.applyStatement", ["id": .string(s.id.uuidString)]) } label: {
                        Text("حدّث البطاقة بالأرقام").font(.custom("thmanyahsans-Bold", size: 17, relativeTo: .headline)).foregroundStyle(theme.background)
                            .frame(maxWidth: .infinity, minHeight: 56).background(theme.ink)
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("money-statement-apply")
                }
                Button { run("money.ignoreMessage", ["id": .string(s.id.uuidString)]) } label: {
                    Text("تجاهل").font(MadarTypography.body()).frame(maxWidth: s.cardName == nil ? .infinity : 150, minHeight: 56)
                        .overlay { Rectangle().stroke(theme.line, lineWidth: 1.2) }
                }.buttonStyle(.madarPlain).accessibilityIdentifier("money-statement-ignore")
            }
        }.padding(16).background(theme.surface).overlay { TicketEdge().stroke(theme.color("reserveText"), lineWidth: 1) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("money-statement")
    }
    private func statementFigures(_ s: MoneyMessageStatement) -> some View {
        HStack(alignment: .top, spacing: 10) {
                figure("المستحق", amount(s.statementMinor, currency: s.currency), tint: theme.ink)
                figure("الحد الأدنى", s.minimumMinor.map { amount($0, currency: s.currency) } ?? "—", tint: theme.ink)
                VStack(alignment: .leading, spacing: 4) {
                    Rectangle().fill(theme.color("accent")).frame(height: 2)
                    Text("الاستحقاق").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    if let due = s.due { MadarDateLabel(app.dateLabels(due, compact: true), primaryFont: .custom("thmanyahserifdisplay-Bold", size: 17, relativeTo: .headline), secondaryFont: MadarTypography.fine()).foregroundStyle(theme.color("accent")) }
                    else { Text("—").font(MadarTypography.cardTitle()) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
    }
    private func statementMiniature(_ s: MoneyMessageStatement) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(s.cardName ?? "بطاقة غير معروفة")
                .font(.custom("thmanyahserifdisplay-Bold", size: 11, relativeTo: .caption2)).lineLimit(2)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(service.digits.localized(s.last4)).font(.system(size: 11, weight: .medium, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 2).stroke(theme.background.opacity(0.7), lineWidth: 0.8).frame(width: 12, height: 9)
                    .accessibilityHidden(true)
            }
        }
        .padding(7).frame(width: 82, height: 60)
        .foregroundStyle(theme.background).background(theme.ink, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(theme.color("reserve"), lineWidth: 1).padding(3) }
        .rotationEffect(.degrees(-3))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("بطاقة الكشف: " + (s.cardName ?? "غير معروفة") + "، تنتهي بـ" + service.digits.localized(s.last4))
        .accessibilityIdentifier("money-statement-card-preview")
    }
    private func figure(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(theme.ink).frame(height: 2)
            Text(title).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            Text(figure: value).font(.custom("thmanyahserifdisplay-Bold", size: 22, relativeTo: .title3)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func draftRow(_ d: MoneyMessageDraft) -> some View {
        let sign = d.direction == .out ? "−" : d.direction == .incoming ? "+" : "⇄"
        let tint = d.direction == .neutral ? theme.color("accent") : d.direction == .incoming ? theme.color("surplusText") : theme.ink
        let picked: Bool = if case .picked(let ticked) = batch { ticked.contains(d.id) } else { false }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                if d.clear { selectMark(d, picked: picked) }
                avatar(d.sender)
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.title).font(MadarTypography.cardTitle()).lineLimit(1)
                    Text(joined([d.kindLabel, d.payment ?? "", service.time(d.at)])).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).lineLimit(1)
                    if d.possibleDuplicate {
                        Text("قد يكون مكرّرًا").font(MadarTypography.fine()).foregroundStyle(theme.color("dueText")).padding(.horizontal, 6).padding(.vertical, 2)
                            .overlay { Rectangle().stroke(theme.color("dueText"), style: .init(lineWidth: 1, dash: [3, 2])) }.accessibilityIdentifier("money-draft-duplicate")
                    }
                    if d.needsRate { needsRateLine(d) }
                    if let total = d.printedFinalHomeTotalMinor {
                        Text(figure: "الإجمالي النهائي المطبوع من البنك: " + (visible ? amount(total, currency: d.homeCurrency) : "•••"))
                            .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                            .accessibilityIdentifier("money-draft-final-home-total")
                    }
                    if let equivalent = d.printedHomeEquivalentMinor {
                        Text(figure: "المقابل المحلي المطبوع: " + (visible ? amount(equivalent, currency: d.homeCurrency) : "•••")
                            + " — تقدير، لا يدخل في المصروف المؤكد؛ قد تُضاف الرسوم")
                            .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                            .accessibilityIdentifier("money-draft-home-equivalent-estimate")
                    }
                    if let disagreement = d.disagreement {
                        // Nothing is rewritten automatically: the stored figure and the fresh reading are both shown (only while the
                        // numbers are revealed), and the draft waits for «راجع المبلغ».
                        Text(disagreementText(disagreement))
                            .font(MadarTypography.fine()).foregroundStyle(theme.color("dueText")).accessibilityIdentifier("money-draft-disagreement")
                    } else if d.amountUnchecked {
                        Text("تعذّر فحص المبلغ من نص الرسالة؛ لا يُعتمد قبل الفحص.")
                            .font(MadarTypography.fine()).foregroundStyle(theme.color("dueText")).accessibilityIdentifier("money-draft-unchecked")
                    }
                    if let note = d.note {
                        Text(note).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    }
                    if d.manualPurchaseWasSeparated {
                        Text("اخترت إبقاء الحركتين منفصلتين. اعتمد رسالة البنك إذا كانت حركة إضافية فعلًا.")
                            .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                            .accessibilityIdentifier("money-draft-manual-match-separated")
                    }
                    if let refund = d.refund { refundOrigin(d, refund) }
                }
                Spacer(minLength: 6)
                Text(figure: visible ? sign + amount(d.amountMinor, currency: d.currency) : "•••").font(.custom("thmanyahserifdisplay-Bold", size: 20, relativeTo: .title3))
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
            }
            HStack(spacing: 8) {
                primaryAction(d)
                if d.canCategorize, d.categoryName != nil, !d.isSalary, !d.isBigExpense, !d.isIncomingBankDraft,
                   d.manualPurchaseMatches.isEmpty, d.disagreement == nil, !d.amountUnchecked {
                    Button { categorizing = d } label: {
                        Text("غيّر").font(MadarTypography.caption()).foregroundStyle(theme.color("reserveText"))
                            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-category")
                }
                if d.needsInstalmentLink {
                    Button { pickingInstalment = d } label: {
                        Text("اختر القسط").font(MadarTypography.caption()).foregroundStyle(theme.color("reserveText"))
                            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-instalment")
                }
                Spacer(minLength: 0)
                Menu {
                    Button("احذف الحركة", role: .destructive) { run("money.deleteTransaction", ["id": .string(d.id.uuidString)]) }
                        .accessibilityIdentifier("money-draft-delete")
                } label: {
                    Image(systemName: "ellipsis").font(.body).foregroundStyle(theme.secondaryInk).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("خيارات أخرى لـ" + d.title).accessibilityIdentifier("money-draft-more")
            }.environment(\.layoutDirection, .leftToRight)
            manualPurchaseDecision(d)
            if deleteFailureID == d.id {
                Text("تعذّر حذف الحركة.").font(MadarTypography.fine()).foregroundStyle(theme.color("dueText"))
                    .accessibilityIdentifier("money-draft-delete-error")
            }
        }.padding(12).background(theme.surface).overlay { TicketEdge().stroke(theme.line, lineWidth: 1) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("money-draft-" + d.title)
    }
    @ViewBuilder private func manualPurchaseDecision(_ d: MoneyMessageDraft) -> some View {
        if !d.manualPurchaseMatches.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(d.manualPurchaseMatches.count == 1
                    ? "هل هذي نفس العملية؟ وجدنا حركة يدوية قريبة بالقيمة والوقت؛ اربطها إن كانت رسالة البنك عنها، أو أبقِهما منفصلتين."
                    : "هل هذي نفس العملية؟ وجدنا أكثر من حركة يدوية بالقيمة والوقت؛ اختر التي تخصها، أو أبقِها منفصلة.")
                    .font(MadarTypography.fine()).foregroundStyle(theme.color("dueText"))
                    .accessibilityIdentifier("money-draft-manual-match-prompt")
                if d.manualPurchaseArrivalUnknown {
                    Text("وقت وصول الرسالة غير معروف؛ راجع تفاصيل الحركتين قبل الربط.")
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        .accessibilityIdentifier("money-draft-manual-match-arrival-unknown")
                }
                ForEach(d.manualPurchaseMatches, id: \.id) { match in
                    let finalTotalConflict = d.printedFinalHomeTotalMinor.map { total in
                        !FX.sameCurrency(match.homeCurrency, d.homeCurrency) || match.homeAmountMinor != total
                    } ?? false
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(match.merchant).font(MadarTypography.caption())
                            Text(([match.payment, amount(match.amountMinor, currency: match.currency), service.time(match.at)]
                                .compactMap { $0 }).joined(separator: "، "))
                                .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                                .accessibilityIdentifier("money-draft-manual-match-detail")
                            if finalTotalConflict, let total = d.printedFinalHomeTotalMinor {
                                let bankFinal = visible ? amount(total, currency: d.homeCurrency) : "•••"
                                let manualFinal = visible
                                    ? (match.homeAmountMinor > 0 ? amount(match.homeAmountMinor, currency: match.homeCurrency) : "غير معروف")
                                    : "•••"
                                Text("الإجمالي النهائي من البنك \(bankFinal) لا يطابق المقابل المحفوظ \(manualFinal). صحّح الحركة اليدوية أو اختر عملية منفصلة.")
                                    .font(MadarTypography.fine()).foregroundStyle(theme.color("dueText"))
                                    .accessibilityIdentifier("money-draft-manual-match-final-conflict")
                            }
                        }
                        Spacer(minLength: 4)
                        Button { resolveManualPurchase(d, choice: "link", manualID: match.id) } label: {
                            actionLabel("اربطها", filled: true)
                        }.buttonStyle(.madarPlain).disabled(finalTotalConflict)
                            .accessibilityIdentifier("money-draft-link-manual-" + match.id.uuidString)
                    }
                    .padding(8).overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 1) }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("money-draft-manual-match-" + match.id.uuidString)
                }
                Button { resolveManualPurchase(d, choice: "separate") } label: {
                    actionLabel("عملية منفصلة", filled: false).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-keep-both")
            }.frame(maxWidth: .infinity)
        }
    }
    /// One primary action per row: approve (with the category already chosen), pick a category, or open the special flow.
    @ViewBuilder private func primaryAction(_ d: MoneyMessageDraft) -> some View {
        if !d.manualPurchaseMatches.isEmpty {
            EmptyView()
        } else if d.disagreement != nil || d.amountUnchecked {
            // Review 02 ٦: checked before every special flow (income, salary, big expense): a disputed figure opens no cycle and no split.
            reviewAmount(d)
        } else if d.isIncomingBankDraft {
            Menu {
                Button("اعتمده كدخل") { run("money.confirmTransaction", ["id": .string(d.id.uuidString)]) }
                Button(d.isSalarySuggestion ? "راجع الراتب المقترح" : "اعتبره راتبًا") { salary = .init(id: d.id) }
            } label: { actionLabel("اعتمده كدخل", filled: true) }
                .accessibilityLabel("خيارات اعتماد " + d.title).accessibilityIdentifier("money-draft-confirm")
        } else if d.isSalary || d.isBigExpense {
            Button { if d.isSalary { salary = .init(id: d.id) } else { bigExpense = .init(transactionID: d.id) } } label: {
                actionLabel(d.isSalary ? "نزّل الراتب" : "راجِعه", filled: true)
            }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-confirm")
        } else if d.needsRate {
            // Waits for its one reason: the rate (its own line carries the action).
            EmptyView()
        } else if d.manualPurchaseWasSeparated, d.canCategorize, d.categoryName == nil, let usual = d.suggestedCategoryName {
            Button { approveWithUsual(d) } label: { actionLabel("اعتمد الإضافية كـ" + usual, filled: true) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-confirm")
        } else if d.manualPurchaseWasSeparated, d.canCategorize, d.categoryName == nil {
            Button { categorizing = d } label: { actionLabel("اختر فئة للحركة الإضافية", filled: true) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-category")
        } else if d.manualPurchaseWasSeparated {
            Button { run("money.confirmTransaction", MoneyPhase3Reader.confirmPayload(d, choice: refundChoice[d.id])) } label: {
                actionLabel("اعتمد كعملية إضافية", filled: true)
            }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-confirm")
        } else if d.canCategorize && d.categoryName == nil, let usual = d.suggestedCategoryName {
            Button { approveWithUsual(d) } label: { actionLabel("اعتمد كـ" + usual, filled: true) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-confirm")
        } else if d.canCategorize && d.categoryName == nil {
            Button { categorizing = d } label: { actionLabel("اختر فئة", filled: true) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-category")
        } else {
            Button { run("money.confirmTransaction", MoneyPhase3Reader.confirmPayload(d, choice: refundChoice[d.id])) } label: {
                actionLabel(d.categoryName.map { "اعتمد كـ" + $0 } ?? "اعتمد", filled: true)
            }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-confirm")
        }
    }
    /// «راجع المبلغ»: the owner's explicit choice. The message's own reading replaces the stored figure (undoable, still unconfirmed),
    /// or the draft is deleted. A reading in the other direction or without an amount cannot replace it. An unchecked draft is checked again.
    @ViewBuilder private func reviewAmount(_ d: MoneyMessageDraft) -> some View {
        if let disagreement = d.disagreement {
            Menu {
                if disagreement.adoptable, let read = disagreement.readMinor {
                    Button("استخدم المقروء: " + amount(read, currency: disagreement.readCurrency)) { run("money.adoptReading", ["id": .string(d.id.uuidString)]) }
                        .accessibilityIdentifier("money-draft-adopt-reading")
                }
                Button("احذف الحركة", role: .destructive) { run("money.deleteTransaction", ["id": .string(d.id.uuidString)]) }
            } label: { actionLabel("راجع المبلغ", filled: true) }
                .accessibilityIdentifier("money-draft-review-amount")
        } else {
            Button { load() } label: { actionLabel("أعد الفحص", filled: false) }
                .buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-recheck")
        }
    }
    private func disagreementText(_ d: MoneyDraftRecheck.Disagreement) -> String {
        if d.directionChanged { return "الرسالة تقرأ الحركة في الاتجاه المعاكس للمحفوظ؛ لا تُعتمد كما هي." }
        if d.finalHomeTotalConflict {
            guard visible else { return "الرسالة تطبع أكثر من إجمالي نهائي مختلف؛ لا يمكن اعتمادها قبل مراجعة الأرقام." }
            let totals = d.conflictingFinalHomeTotals.map { amount($0, currency: d.homeCurrency) }
            return "الرسالة تطبع إجماليين نهائيين مختلفين" + (totals.isEmpty ? "." : ": " + totals.joined(separator: "، ") + ".") + " لا يختار مدار بينهما تلقائيًا."
        }
        if d.homeAmountNeedsReview {
            return d.printedHomeIsOnlyEquivalent
                ? "المقابل المحلي المطبوع معادل تقديري، ولا يثبت إجمالي الخصم. اعتمد سعرًا موثوقًا أو أدخل السعر قبل تسجيل المصروف."
                : "إجمالي الخصم المحلي الذي طبعته الرسالة تغيّر عن المحفوظ؛ راجع القراءة قبل الاعتماد."
        }
        guard visible else { return "المبلغ المحفوظ يختلف عن نص الرسالة؛ أظهر الأرقام لترى الفرق." }
        return "المبلغ المحفوظ يختلف عن نص الرسالة: المحفوظ " + amount(d.storedMinor, currency: d.storedCurrency)
            + "، والمقروء " + (d.readMinor.map { amount($0, currency: d.readCurrency) } ?? "غير واضح")
    }
    /// The merchant's usual category, then the approval. A failed approval keeps the category: the row then offers only «اعتمد كـ…».
    private func approveWithUsual(_ d: MoneyMessageDraft) {
        guard let categoryID = d.suggestedCategoryID, !saving else { return }
        saving = true
        Task { @MainActor in
            do {
                try await app.executeMoneyCommand("money.categorize", payload: ["id": .string(d.id.uuidString), "categoryID": .string(categoryID.uuidString)])
                do { try await app.executeMoneyCommand("money.confirmTransaction", payload: MoneyPhase3Reader.confirmPayload(d, choice: refundChoice[d.id])); note = nil }
                catch { note = "صُنّفت الحركة لكن لم تُعتمد: " + madarUserMessage(error) }
            } catch {
                note = "لم يُحفظ التصنيف: " + madarUserMessage(error)
            }
            saving = false
            load()
        }
    }
    private func resolveManualPurchase(_ draft: MoneyMessageDraft, choice: String, manualID: UUID? = nil) {
        var payload: [String: MadarCore.JSONValue] = ["id": .string(draft.id.uuidString), "choice": .string(choice)]
        if let manualID { payload["manualID"] = .string(manualID.uuidString) }
        payload["candidateIDs"] = .array(draft.manualPurchaseMatches.map { .string($0.id.uuidString) })
        run("money.resolveManualDuplicate", payload)
    }
    private func actionLabel(_ title: String, filled: Bool) -> some View {
        Text(title).font(.custom("thmanyahsans-Bold", size: 16, relativeTo: .subheadline))
            .foregroundStyle(filled ? theme.background : theme.ink)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(filled ? theme.ink : .clear, in: .capsule)
            .overlay { Capsule().stroke(theme.line, lineWidth: filled ? 0 : 1) }
    }
    private func selectMark(_ d: MoneyMessageDraft, picked: Bool) -> some View {
        Button {
            batch = BatchApproval.toggled(batch, d.id)
        } label: {
            Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title3)
                .foregroundStyle(picked ? theme.color("surplusText") : theme.secondaryInk)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.madarPlain).accessibilityLabel("حدّد " + d.title).accessibilityValue(picked ? "محدّدة" : "")
        .accessibilityIdentifier("money-draft-select")
    }
    /// The one reason a movement waits, with its one action: the rate for a foreign amount (the engine's own FX gap).
    private func needsRateLine(_ d: MoneyMessageDraft) -> some View {
        HStack(spacing: 8) {
            Text("يحتاج سعر الصرف").font(MadarTypography.fine()).foregroundStyle(theme.color("dueText"))
            Button { rateDraft = d } label: {
                Text("أكمل سعر الصرف").font(MadarTypography.fine()).foregroundStyle(theme.color("accent"))
                    .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("money-draft-rate")
        }
    }
    /// «مرتجع من: متجر، ٢٣٠ ر.س، التاريخ بالتقويمين»; several candidates offer a small chooser.
    private func originalText(_ o: MoneyRefundOriginal) -> String { o.name + "، " + amount(o.amountMinor, currency: o.currency) }
    @ViewBuilder private func refundOrigin(_ d: MoneyMessageDraft, _ link: MoneyRefundLink) -> some View {
        let chosenID = refundChoice[d.id] ?? link.linked
        let chosen = link.originals.first { $0.id == chosenID }
        VStack(alignment: .leading, spacing: 3) {
            if let chosen {
                Text(figure: "مرتجع من: " + originalText(chosen)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-refund-origin")
                MadarDateLabel(app.dateLabels(chosen.day, compact: true), primaryFont: MadarTypography.fine(), secondaryFont: MadarTypography.fine())
            }
            if link.originals.count > 1 {
                Menu {
                    ForEach(link.originals) { original in
                        Button { refundChoice[d.id] = original.id; run("money.linkRefund", ["id": .string(d.id.uuidString), "relatedTransactionID": .string(original.id.uuidString)]) } label: {
                            Text(figure: originalText(original) + "، " + app.dateLabels(original.day, compact: true).combined)
                        }.accessibilityIdentifier("money-refund-choice-" + original.id.uuidString)
                    }
                } label: {
                    Text(chosen == nil ? "اختر المشتريات الأصلية" : "غيّر المشتريات الأصلية").font(MadarTypography.fine()).foregroundStyle(theme.color("reserveText"))
                        .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: 32)
                        .overlay { Rectangle().stroke(theme.color("reserveText"), style: .init(lineWidth: 1, dash: [3, 2])) }
                }.accessibilityIdentifier("money-refund-chooser")
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("money-refund-" + d.title)
    }
    private var draftConfirmGlyph: some View {
        Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(theme.background).frame(width: 44, height: 44).background(theme.ink, in: .circle)
    }
    private func looks(_ items: [MoneyMessageLook]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack { Text("تحتاج نظرة").font(MadarTypography.cardTitle()).foregroundStyle(theme.color("reserveText")); DoubleRule().stroke(theme.color("reserveText"), lineWidth: 0.7).frame(height: 3) }
            Text("رسائل لم يفهمها مدار؛ لا تُحسب حتى تحسمها.").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 12) {
                        avatar(item.sender)
                        VStack(alignment: .leading, spacing: 3) {
                            // Hidden until the user reveals it: the text is not in the accessibility tree while hidden either.
                            Text(looksRevealed ? item.excerpt : "رسالة مخفية").font(MadarTypography.body()).lineLimit(3)
                                .accessibilityLabel(looksRevealed ? item.excerpt : "رسالة مخفية")
                            Text(service.time(item.at)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        }
                    }
                    HStack(spacing: 10) {
                        Button { looksRevealed.toggle() } label: {
                            Text(looksRevealed ? "أخفِها" : "أظهرها").font(MadarTypography.caption()).foregroundStyle(theme.color("reserveText"))
                                .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("money-look-reveal")
                        Spacer(minLength: 0)
                        Button { run("money.ignoreMessage", ["id": .string(item.id.uuidString)]) } label: {
                            Text("تجاهل").font(MadarTypography.caption()).padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("money-look-ignore")
                    }
                }.padding(12).background(theme.surface.opacity(0.6))
            }
        }.padding(.top, 6).accessibilityElement(children: .contain).accessibilityIdentifier("money-looks")
    }
    /// OR-23 (owner: lighter, smoother): one batch approval under the summary. Ticked ready rows go together; without a
    /// tick it approves every ready row («اعتمد الواضح»). Exceptions are never in the batch.
    @ViewBuilder private func clearButton(_ reading: MoneyMessagesReading) -> some View {
        // Review 02 ٧: the ticks meet every ready row, then the command's limit applies, and what stays out is said before the press.
        let plan = BatchApproval.plan(ready: reading.readyIDs, mode: batch, limit: MoneyCommandPayload.maxConfirmClear)
        let picking: Bool = if case .picked = batch { true } else { false }
        let left = reading.drafts.count - reading.readyIDs.count
        if !reading.readyIDs.isEmpty || picking {
            VStack(spacing: 4) {
                Button { run("money.confirmClear", ["ids": .array(plan.send.map { .string($0.uuidString) })]) } label: {
                    VStack(spacing: 2) {
                        Text((picking ? "اعتمد المحدد (" : "اعتمد الواضح (") + service.digits.string(plan.send.count) + ")")
                            .font(.custom("thmanyahsans-Bold", size: 17, relativeTo: .headline))
                        if plan.leftOver > 0 {
                            Text(service.digits.string(plan.send.count) + " من " + service.digits.string(plan.covered) + "، تبقى "
                                 + service.counted(plan.leftOver, ("حركة", "حركتان", "حركات", "حركة")) + " للضغطة التالية")
                                .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-confirm-clear-limit")
                        } else if picking, plan.send.isEmpty {
                            Text("لم تعد الحركات المحددة جاهزة").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        } else if !picking, left > 0 {
                            Text("ويبقى " + service.counted(left, ("قرار واحد", "قراران", "قرارات", "قرارًا")) + " لقرارك").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        }
                    }.frame(maxWidth: .infinity, minHeight: 60).overlay { Rectangle().stroke(theme.color("reserveText"), lineWidth: 1.2) }
                }.buttonStyle(.madarPlain).disabled(plan.send.isEmpty).accessibilityIdentifier("money-confirm-clear")
                if picking {
                    Button { batch = .all } label: {
                        Text("ألغِ التحديد").font(MadarTypography.caption()).foregroundStyle(theme.color("reserveText")).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("money-confirm-clear-unpick")
                }
            }
        }
    }
    /// The summary under the header: what waits, and the note of the last action (kept out of the collapsed area).
    private func inboxSummary(_ reading: MoneyMessagesReading) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(service.digits.string(reading.pending)).font(.custom("thmanyahserifdisplay-Black", size: 34, relativeTo: .title))
                Text(reading.pending == 0 ? "لا شيء ينتظر" : "ينتظر قرارك").font(MadarTypography.cardTitle()).foregroundStyle(theme.secondaryInk)
                Spacer(minLength: 8)
                if !visible { Button { revealed = true } label: { Text("أظهر الأرقام").font(MadarTypography.caption()).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.madarPlain).accessibilityIdentifier("money-messages-reveal") }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("للمراجعة، " + service.digits.string(reading.pending) + "، ينتظر قرارك")
            .accessibilityIdentifier("money-messages-review")
            if let note { Text(note).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-messages-note") }
        }
    }
    /// The statistics, the shortcut check, the guide and the fallback paste sit in a collapsed area under the list.
    private func details(_ reading: MoneyMessagesReading) -> some View {
        DisclosureGroup(isExpanded: $detailsOpen) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Label(service.counted(reading.shortcutToday, ("رسالة واحدة", "رسالتان", "رسائل", "رسالةً")) + " وصلت اليوم عبر الاختصار", systemImage: "checkmark.square")
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-messages-shortcut")
                    Spacer(minLength: 8)
                    MadarDateLabel(app.dateLabels(reading.today, compact: true, weekday: true), primaryFont: MadarTypography.fine(), secondaryFont: MadarTypography.fine())
                        .foregroundStyle(theme.color("reserveText"))
                }
                arches(reading)
                Button { guideOpen = true } label: { Text("دليل إعداد الاختصار وفحص الوصول").font(MadarTypography.caption()).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.madarPlain).accessibilityIdentifier("money-guide-open")
                footer(reading)
            }.padding(.top, 8)
        } label: {
            Text("التفاصيل").font(MadarTypography.cardTitle()).frame(minHeight: 44).accessibilityIdentifier("money-messages-details")
        }
        // The identifier sits on the label: on the group it would replace every child's own identifier.
        .tint(theme.color("reserveText"))
    }
    private func footer(_ reading: MoneyMessagesReading) -> some View {
        VStack(spacing: 10) {
            PasteButton(payloadType: String.self) { strings in
                let parsed = strings.map(AppMoneyService.pastedMessages)
                let messages = parsed.flatMap(\.messages), oversizedCount = parsed.reduce(0) { $0 + $1.oversizedCount }
                if messages.count > 500 {
                    var limitNote = "لصقك يحتوي " + service.digits.string(messages.count) + " رسالة مقبولة. الحد ٥٠٠ في الدفعة؛ لم تُستورد أي رسالة. قسّم النص وأعد لصق كل دفعة."
                    if oversizedCount > 0 {
                        limitNote += " وتُركت " + service.counted(oversizedCount, ("رسالة طويلة واحدة", "رسالتان طويلتان", "رسائل طويلة", "رسالة طويلة")) + " لتجاوزها ٢٠٠٠ حرف."
                    }
                    note = limitNote
                } else if messages.isEmpty {
                    if oversizedCount > 0 {
                        note = "لم تُلصق رسائل؛ " + service.counted(oversizedCount, ("رسالة طويلة واحدة", "رسالتان طويلتان", "رسائل طويلة", "رسالة طويلة")) + " تتجاوز حد ٢٠٠٠ حرف."
                    }
                } else {
                    let successNote = oversizedCount == 0 ? nil : "تُركت " + service.counted(oversizedCount, ("رسالة طويلة واحدة", "رسالتان طويلتان", "رسائل طويلة", "رسالة طويلة")) + " لتجاوزها ٢٠٠٠ حرف."
                    run("money.pasteBankMessages", ["messages": .array(messages.map { .object(["text": .string($0), "sender": .string("")]) })], successNote: successNote)
                }
            }.labelStyle(.titleAndIcon).tint(theme.color("reserveText")).frame(minHeight: 44).accessibilityIdentifier("money-messages-paste")
            Button { budgetOpen = true } label: { Label("تجاهله من الميزانيات", systemImage: "seal").font(MadarTypography.caption()).frame(minHeight: 44) }
                .buttonStyle(.madarPlain).foregroundStyle(theme.color("reserveText")).accessibilityIdentifier("money-budget-open")
            Text("يتعلّم مدار من اختياراتك ويقترح الفئة، وتغيّرها متى شئت.")
                .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.center)
            Text("الصق رسائل البنك إن لم تصل عبر الاختصار؛ تُفصل الرسائل بسطر فارغ.").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.center)
        }.padding(.top, 8)
    }
    private func run(_ name: String, _ payload: [String: MadarCore.JSONValue], successNote: String? = nil) {
        let key = name + "|" + (payload["id"].map { "\($0)" } ?? "")
        guard inFlight.insert(key).inserted else { return }
        Task {
            do {
                #if DEBUG
                let environment = ProcessInfo.processInfo.environment
                if name == "money.deleteTransaction", !injectedDeleteFailure,
                   environment["MADAR_UI_MONEY_DELETE_FAILURE_ONCE"] == "1",
                   environment["MADAR_UI_MONEY_FIXTURE"] == "messages",
                   environment["MADAR_UI_STORE_ID"] != nil {
                    injectedDeleteFailure = true
                    throw CocoaError(.fileReadUnknown)
                }
                #endif
                try await app.executeMoneyCommand(name, payload: payload)
                if name == "money.deleteTransaction" { deleteFailureID = nil }
                if name == "money.confirmClear" { batch = .all }
                note = successNote
            } catch {
                if name == "money.deleteTransaction" {
                    if case .string(let rawID)? = payload["id"] { deleteFailureID = UUID(uuidString: rawID) }
                    note = nil
                }
                else if name == "money.applyStatement" { note = "المبلغ يختلف عن كشف قريب لهذه البطاقة؛ راجع البطاقة أو تجاهل الرسالة" }
                else if case MoneyCommandError.invalidReference = error {
                    // A Tamara/Tabby instalment links only to its one obligation and a fitting item; otherwise the user chooses.
                    if name == "money.confirmTransaction", case .string(let raw)? = payload["id"], let id = UUID(uuidString: raw),
                       let draft = reading?.drafts.first(where: { $0.id == id && $0.needsInstalmentLink }) {
                        pickingInstalment = draft; note = nil
                    } else { note = "اربط القسط بالتزامه قبل الاعتماد؛ لم يُعتمد شيء." }
                }
                else { note = "لم يُحفظ: " + madarUserMessage(error) }
            }
            inFlight.remove(key)
            load()
        }
    }
    private func load() {
        Task { if let found = try? await service.loadTailQuestionsOffMain() { tailQuestions = found } }
        do {
            let found = try service.loadMessages(); reading = found; failure = nil
            // A ticked row that is no longer ready (or gone) leaves the batch; the batch never widens to every row on its own.
            batch = BatchApproval.refreshed(batch, ready: found.readyIDs)
        }
        catch { reading = nil; failure = "تعذّرت قراءة الرسائل. يمكنك إعادة المحاولة." }
    }
}

/// «اختر القسط»: the owner's unpaid instalments that can take this payment, the message's provider first. One tap links the
/// payment to that item and approves it (`obligationID` + `installmentID` in `money.confirmTransaction`); nothing is guessed.
private struct MoneyInstalmentPickerSheet: View {
    let app: AppSession
    let draft: MoneyMessageDraft
    var done: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var options: [MoneyInstalmentOption]?
    @State private var failure: String?
    @State private var saving = false
    private var service: AppMoneyService { .init(app: app) }
    private var obligations: [(id: UUID, name: String, match: Bool, items: [MoneyInstalmentOption])] {
        var order: [UUID] = []
        for option in options ?? [] where !order.contains(option.obligationID) { order.append(option.obligationID) }
        return order.map { id in
            let items = (options ?? []).filter { $0.obligationID == id }
            return (id, items[0].obligationName, items[0].providerMatch, items)
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button { dismiss() } label: { Label("إلغاء", systemImage: "xmark").font(MadarTypography.caption()).frame(minHeight: 44) }.disabled(saving)
                        .accessibilityIdentifier("money-instalment-cancel")
                    Spacer()
                    Text("اربط القسط").font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
                }
                Text(figure: "دفعة " + draft.title + " بـ" + service.amount(draft.amountMinor, currency: draft.currency) + ". اختر القسط الذي تسدّده؛ يُعتمد فور اللمس.")
                    .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                if let failure { Text(failure).font(MadarTypography.caption()).foregroundStyle(theme.color("dueText")).accessibilityIdentifier("money-instalment-failure") }
                if let options {
                    if options.isEmpty {
                        Text("لا قسط غير مدفوع يتّسع لهذا المبلغ. أضف الالتزام من «الالتزامات»، أو احذف الحركة إن لم تكن قسطًا.")
                            .font(MadarTypography.body()).accessibilityIdentifier("money-instalment-empty")
                    }
                    ForEach(obligations, id: \.id) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(group.name).font(MadarTypography.cardTitle())
                                if group.match { Text("نفس المزوّد").font(MadarTypography.fine()).foregroundStyle(theme.color("surplusText")) }
                            }
                            ForEach(group.items) { option in row(option) }
                        }
                    }
                } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
            }.padding(20)
        }
        .foregroundStyle(theme.ink).background(theme.background.ignoresSafeArea())
        .environment(\.layoutDirection, .rightToLeft).presentationDetents([.medium, .large])
        .task {
            do { options = try service.loadInstalmentOptions(draftID: draft.id) }
            catch { options = []; failure = "تعذّرت قراءة الأقساط." }
        }
        .accessibilityIdentifier("money-instalment-sheet")
    }
    private func row(_ option: MoneyInstalmentOption) -> some View {
        let day = GregorianDay.containing(option.due, in: app.activePlace.timeZone)
        return Button { link(option) } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("القسط " + service.digits.string(option.seq)).font(MadarTypography.body().weight(.semibold))
                    MadarDateLabel(app.dateLabels(day, compact: true), primaryFont: MadarTypography.fine(), secondaryFont: MadarTypography.fine())
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(figure: service.amount(option.remainingMinor, currency: option.currency)).font(MadarTypography.body().weight(.semibold))
                    Text("المتبقي").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
            }.padding(12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).background(theme.surface).contentShape(Rectangle())
        }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("money-instalment-option-" + option.itemID.uuidString)
    }
    private func link(_ option: MoneyInstalmentOption) {
        guard !saving else { return }
        saving = true; failure = nil
        var payload = MoneyPhase3Reader.confirmPayload(draft, choice: nil)
        payload["obligationID"] = .string(option.obligationID.uuidString)
        payload["installmentID"] = .string(option.itemID.uuidString)
        Task { @MainActor in
            do { try await app.executeMoneyCommand("money.confirmTransaction", payload: payload); done() }
            catch { failure = "لم يُعتمد: " + madarUserMessage(error) }
            saving = false
        }
    }
}

/// «أكمل سعر الصرف»: one rate for the currency, saved as history; the movement becomes ready on the next read.
private struct MoneyRateSheet: View {
    let app: AppSession
    let draft: MoneyMessageDraft
    var done: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var rate = ""
    @State private var failure: String?
    @State private var saving = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { dismiss() } label: { Label("إلغاء", systemImage: "xmark").font(MadarTypography.caption()).frame(minHeight: 44) }.disabled(saving)
                Spacer()
                Text("سعر الصرف").font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
            }
            Text("كم يساوي ١ " + draft.currency + " بالعملة الأساسية؟").font(MadarTypography.body())
            TextField("السعر", text: $rate)
                .keyboardType(.decimalPad).multilineTextAlignment(.leading).font(.custom("thmanyahserifdisplay-Bold", size: 24, relativeTo: .title2))
                .padding(14).background(theme.surface, in: .rect(cornerRadius: 14)).accessibilityIdentifier("money-rate-field")
            if let failure { Text(failure).font(MadarTypography.caption()).foregroundStyle(theme.color("dueText")) }
            Button { save() } label: {
                Text("احفظ السعر").font(.custom("thmanyahsans-Bold", size: 17, relativeTo: .headline)).foregroundStyle(theme.background)
                    .frame(maxWidth: .infinity, minHeight: 56).background(theme.ink)
            }.buttonStyle(.madarPlain).disabled(saving || rate.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("money-rate-save")
        }
        .padding(20).foregroundStyle(theme.ink).background(theme.background.ignoresSafeArea())
        .environment(\.layoutDirection, .rightToLeft).presentationDetents([.medium])
    }
    private func save() {
        saving = true; failure = nil
        Task { @MainActor in
            do {
                try await app.executeMoneyCommand("money.setCurrencyRate", payload: ["currency": .string(draft.currency), "rate": .string(rate.trimmingCharacters(in: .whitespaces))])
                done()
            } catch {
                failure = "لم يُحفظ السعر: " + madarUserMessage(error)
            }
            saving = false
        }
    }
}

/// A pointed arch with a straight body: the room's arch language for the three counters.
struct MessageArch: InsettableShape {
    var insetAmount: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount), shoulder = r.minY + min(r.height * 0.32, 34)
        var p = Path()
        p.move(to: .init(x: r.minX, y: r.maxY)); p.addLine(to: .init(x: r.minX, y: shoulder))
        p.addQuadCurve(to: .init(x: r.midX, y: r.minY), control: .init(x: r.minX + r.width * 0.06, y: r.minY + 2))
        p.addQuadCurve(to: .init(x: r.maxX, y: shoulder), control: .init(x: r.maxX - r.width * 0.06, y: r.minY + 2))
        p.addLine(to: .init(x: r.maxX, y: r.maxY)); p.closeSubpath()
        return p
    }
    func inset(by amount: CGFloat) -> MessageArch { var copy = self; copy.insetAmount += amount; return copy }
}

/// A slip with a shallow notch along its top edge, as the canonical message cards.
struct TicketEdge: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: rect.minX, y: rect.minY)); p.addLine(to: .init(x: rect.midX, y: rect.minY + 10)); p.addLine(to: .init(x: rect.maxX, y: rect.minY))
        p.addLine(to: .init(x: rect.maxX, y: rect.maxY)); p.addLine(to: .init(x: rect.minX, y: rect.maxY)); p.closeSubpath()
        return p
    }
}
