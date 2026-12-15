import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarMoney
import MadarCommands

private struct MoneyManualPurchaseKey: Hashable {
    var amountMinor: Int
    var currency: String
    init(amountMinor: Int, currency: String) {
        self.amountMinor = amountMinor; self.currency = currency.uppercased()
    }
}

enum MoneyMerchantRuleName {
    static func resolved(_ value: String?) -> String? {
        guard let name = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !MerchantKey.key(name).isEmpty else { return nil }
        return name
    }
}

/// One draft movement read from a bank message, waiting for ✓ or ✕.
struct MoneyMessageDraft: Identifiable, Equatable {
    enum Direction { case out, incoming, neutral }
    var id: UUID
    var sender: String
    var title: String
    var merchantName: String? = nil
    var kindLabel: String
    var payment: String?
    var amountMinor: Int
    var currency: String
    var homeCurrency: String
    var direction: Direction
    var possibleDuplicate: Bool
    /// A fact the data already holds (linked obligation, paired own accounts, card payment), never invented.
    var note: String?
    /// «الواضح»: confirmable as read, with no choice left to the user (§7.5; DECISIONS 16 Oct).
    var clear: Bool
    var at: Date
    var categoryID: UUID? = nil
    var categoryName: String? = nil
    var canCategorize = false
    /// A salary opens «نزل الراتب» instead of confirming in place (a salary closes and opens a cycle).
    var isSalary = false
    /// Incoming bank messages can be confirmed as income or opened as a salary; neither choice is automatic.
    var isIncomingBankDraft = false
    /// Exact match against a counterparty learned from a previously confirmed salary.
    var isSalarySuggestion = false
    var isBigExpense = false
    /// The engine's own FX gap: a foreign amount with no rate on the movement, the trip, or the entered rates (MoneyMutationHandler confirm).
    var needsRate = false
    /// A home-currency equivalent printed by the bank, shown for context only until the final charge is known.
    var printedHomeEquivalentMinor: Int? = nil
    /// An explicit settled home-currency total from the bank's message, distinct from an estimated equivalent.
    var printedFinalHomeTotalMinor: Int? = nil
    /// The merchant's usual category, offered only while the movement has none (a chosen one is never overridden).
    var suggestedCategoryID: UUID? = nil
    var suggestedCategoryName: String? = nil
    /// The stored figures disagree with a fresh read of the message (an old draft that read a card tail): never one-tap approvable.
    var disagreement: MoneyDraftRecheck.Disagreement? = nil
    /// Review 02 ٦: the message behind the draft could not be read back, so «متطابق» is not known either; it waits like a disagreement.
    var amountUnchecked = false
    /// A refund names the purchase it undoes (Phase 3): the linked one and the others it could be.
    var refund: MoneyRefundLink? = nil
    /// A Tamara/Tabby instalment payment not yet tied to one of the owner's instalments: the engine links it alone only on an exact match.
    var needsInstalmentLink = false
    /// Every exact manual purchase match; ambiguous logs remain available for an explicit per-row choice.
    var manualPurchaseMatches: [MoneyManualPurchaseMatch] = []
    /// Imported messages do not carry a trustworthy original arrival time; the prompt says so before a choice.
    var manualPurchaseArrivalUnknown = false
    /// The owner already chose «عملية منفصلة»; the bank draft still needs its own explicit approval.
    var manualPurchaseWasSeparated = false
}

struct MoneyManualPurchaseMatch: Equatable {
    var id: UUID
    var merchant: String
    var amountMinor: Int
    var currency: String
    var homeAmountMinor: Int
    var homeCurrency: String
    var at: Date
    var payment: String?
}

struct MoneyMessageStatement: Identifiable, Equatable {
    var id: UUID
    var sender: String
    var cardName: String?
    var last4: String
    var statementMinor: Int
    var minimumMinor: Int?
    var due: GregorianDay?
    var at: Date
    /// Statement minus the card's recorded purchases since the previous close; nil without a previous close.
    var differenceMinor: Int?
    /// The printed currency; a statement in another currency than the card's account is never applied.
    var currency: String? = nil
    var currencyMismatch = false
}

struct MoneyMessageLook: Identifiable, Equatable {
    var id: UUID
    var sender: String
    var excerpt: String
    var at: Date
}

struct MoneyMessagesReading: Equatable {
    var today: GregorianDay
    var shortcutToday: Int
    var pending: Int
    var spentCount: Int, spentMinor: Int
    var incomingCount: Int, incomingMinor: Int
    var statements: [MoneyMessageStatement]
    var drafts: [MoneyMessageDraft]
    var looks: [MoneyMessageLook]
    /// Every row ready for a one-tap approval, in list order and never shortened: the ticks are matched against all of them, and
    /// `BatchApproval.plan` applies money.confirmClear's limit afterwards (review 02 ٧).
    var readyIDs: [UUID] { drafts.filter(\.clear).map(\.id) }
}

extension AppMoneyService {
    static let kindLabels = ["expense": "شراء", "fee": "رسوم", "withdrawal": "سحب نقدي", "transfer": "تحويل", "income": "إيداع", "salary": "راتب",
                             "refund": "استرداد", "cardPayment": "سداد بطاقة", "repayment": "قسط", "billPayment": "فاتورة", "cashback": "استرداد نقدي"]

    func loadMessages(at instant: Date? = nil) throws -> MoneyMessagesReading {
        guard !app.maintenanceInProgress else { throw BackupOperationError.busy }
        guard app.protectedDataAuthorized else { throw DataError.authenticationFailed }
        _ = app.moneyRevision
        let context = ModelContext(app.container), repo = MoneyRepository(context: context), now = instant ?? app.prayerNow()
        let zone = app.activePlace.timeZone, today = try DiaryLineRenderer.today(context: context, now: now)
        // Liveness is exactly the generated tombstone/merge check. Encoding every row back into
        // a full DataRecord just to inspect those two fields made large inbox reads needlessly costly.
        func live<T: MadarRecordModel>(_ row: T) -> Bool { row.isLiveRow }
        let messages = try context.fetch(FetchDescriptor<BankMessage>()).filter(live)
        let rows = try context.fetch(FetchDescriptor<MoneyTransaction>()).filter(live)
        let rowsByID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let cards = try context.fetch(FetchDescriptor<Card>()).filter(live)
        let accounts = try context.fetch(FetchDescriptor<Account>()).filter(live)
        let obligations = try context.fetch(FetchDescriptor<Obligation>()).filter(live)
        let statements = try context.fetch(FetchDescriptor<Statement>()).filter(live)
        let categories = try context.fetch(FetchDescriptor<MadarData.Category>()).filter(live)
        let home = app.string("core.currency")
        let open = ["needsLook", "possibleDuplicate", "separate"]
        let byMessage = Dictionary(rows.compactMap { row in row.messageID.map { ($0, row) } }, uniquingKeysWith: { first, _ in first })
        // Today follows core.dayStart: a movement by its stored dayKey, a message without one by its civil day.
        let shortcut = messages.filter { message in
            guard message.channel == "shortcut" else { return false }
            if let row = byMessage[message.id], !row.dayKey.isEmpty { return row.dayKey == today.description }
            return GregorianDay.containing(message.receivedAt, in: zone) == today
        }.count
        let messagesByID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func direction(_ row: MoneyTransaction, message: BankMessage? = nil) -> MoneyMessageDraft.Direction {
            switch row.kind {
            case "income", "salary", "refund", "cashback": return .incoming
            case "transfer":
                if row.fromAccountID != nil && row.toAccountID != nil { return .neutral }
                if message?.kind == BankMessageKind.transferIn.rawValue { return .incoming }
                return row.toAccountID != nil ? .incoming : .out
            case "cardPayment": return .neutral
            default: return .out
            }
        }
        let learnedSalarySources = Set(rows.filter { $0.kind == "salary" && $0.reviewState == "ok" && $0.source == "bank" }
            .compactMap { SalarySourceMatcher.key($0.counterparty) })
        // «مصروف» and «وارد» count what the user confirmed today from bank messages (nothing is added without them).
        let confirmedToday = rows.filter { $0.reviewState == "ok" && $0.source == "bank" && $0.dayKey == today.description && !$0.ignoredFromBudget }
        let spent = confirmedToday.filter { direction($0, message: $0.messageID.flatMap { messagesByID[$0] }) == .out }
        let incoming = confirmedToday.filter { direction($0, message: $0.messageID.flatMap { messagesByID[$0] }) == .incoming }
        // A big expense waits for its own flow (mal.bigExpenseDays × today's allowance), so it is never «واضح».
        let bigFrom = bigExpenseThreshold(cycle: try repo.cycle(at: now))
        func cardName(_ id: UUID?) -> String? { cards.first { $0.id == id }?.name }
        func accountName(_ id: UUID?) -> String? { accounts.first { $0.id == id }?.name }
        func manualPayment(_ row: MoneyTransaction) -> String? {
            if let card = cards.first(where: { $0.id == row.cardID }) {
                return card.name + (card.last4.isEmpty ? "" : "، آخرها " + card.last4)
            }
            if let account = accountName(row.fromAccountID ?? row.toAccountID) { return account }
            switch row.method { case "cash": return "نقد"; case "card": return "بطاقة"; case "transfer": return "تحويل"; default: return nil }
        }
        let confirmable = MoneyMutationHandler.confirmableAsRead(rows.filter { $0.reviewState == "needsLook" }.map(\.id), container: app.container, now: now)
        var drafts: [MoneyMessageDraft] = []
        // Review 02 ٦: «متطابق», «مختلف» and «تعذّر الفحص» stay three answers; a failed check never reads as «no disagreement».
        let checks: [UUID: MoneyDraftRecheck.Outcome], checkFailed: Bool
        do { checks = try MoneyDraftRecheck.review(in: context, home: home); checkFailed = false } catch { checks = [:]; checkFailed = true }
        // The merchant learning index is built once per read, not once per row.
        let learnAfter = Int((try? SettingsStore(context: context).value(for: "mal.merchantLearnAfter").number) ?? 3)
        let learning = MerchantCategoryLearning.makeIndex(samples: try repo.confirmedTransactions().map { row in
            MerchantCategoryLearning.Sample(transactionID: row.id, merchant: row.merchant ?? row.counterparty,
                categoryID: row.categoryID, categorySource: row.categorySource, kind: row.kind,
                reviewState: row.reviewState, isDeleted: row.deletedAt != nil, isMerged: row.mergedInto != nil)
        }, liveCategoryIDs: Set(categories.filter { $0.deletedAt == nil && $0.mergedInto == nil }.map(\.id)))
        var manualPurchaseIndex: [MoneyManualPurchaseKey: [BankDedupe.ManualPurchase]] = [:]
        for row in rows {
            guard row.source == "manual", row.kind == "expense", row.reviewState == "ok", row.messageID == nil else { continue }
            let purchase = BankDedupe.ManualPurchase(id: row.id.uuidString, amountMinor: row.amountMinor, currency: row.currency,
                merchant: row.merchant ?? row.counterparty ?? "", at: row.eventAt, recordedAt: row.createdAt,
                paymentIdentity: row.cardID?.uuidString ?? row.fromAccountID?.uuidString ?? row.toAccountID?.uuidString)
            manualPurchaseIndex[.init(amountMinor: row.amountMinor, currency: row.currency), default: []].append(purchase)
        }
        // Every open movement is listed, with or without a bank message (a manual draft too): the counter reads the same set.
        for row in rows where open.contains(row.reviewState) {
            let message = row.messageID.flatMap { messagesByID[$0] }
            let dir = direction(row, message: message)
            let manualPurchaseWasSeparated = message?.status == "separate"
            var manualPurchaseMatches: [MoneyManualPurchaseMatch] = []
            var manualPurchaseArrivalUnknown = false
            if row.source == "bank", row.kind == "expense", !manualPurchaseWasSeparated,
               checks[row.id] == nil && !(checkFailed && row.messageID != nil),
               let message {
                let bankPurchase = BankDedupe.ManualPurchase(id: row.id.uuidString, amountMinor: row.amountMinor,
                     currency: row.currency, merchant: row.merchant ?? row.counterparty ?? "", at: row.eventAt, recordedAt: message.createdAt,
                     paymentIdentity: row.cardID?.uuidString ?? row.fromAccountID?.uuidString ?? row.toAccountID?.uuidString)
                 let arrivalKnown = message.channel == "shortcut" && message.importBatchID == nil
                let key = MoneyManualPurchaseKey(amountMinor: row.amountMinor, currency: row.currency)
                 let matches = BankDedupe.manualPurchaseMatches(for: bankPurchase, receivedAt: message.receivedAt,
                     observedAt: message.createdAt, arrivalKnown: arrivalKnown, among: manualPurchaseIndex[key] ?? [])
                 manualPurchaseArrivalUnknown = !matches.isEmpty && !arrivalKnown
                 manualPurchaseMatches = matches.compactMap { rawID -> MoneyManualPurchaseMatch? in
                     guard let id = UUID(uuidString: rawID), let source = rowsByID[id] else { return nil }
                     return .init(id: source.id, merchant: source.merchant ?? source.counterparty ?? "مشتريات يدوية",
                         amountMinor: source.amountMinor, currency: source.currency,
                         homeAmountMinor: source.homeAmountMinor, homeCurrency: source.homeCurrency, at: source.eventAt,
                         payment: manualPayment(source))
                 }.sorted { $0.at == $1.at ? $0.id.uuidString < $1.id.uuidString : $0.at > $1.at }
            }
            var note: String?
            if let obligation = obligations.first(where: { $0.id == row.obligationID }) { note = "مرتبطة بـ" + obligation.name }
            else if row.kind == "transfer" && dir == .neutral { note = "تحويل بين حساباتك، لا مصروف" }
            else if row.kind == "cardPayment" { note = "سداد بطاقة، لا مصروف" }
            if row.tripID != nil { note = (note.map { $0 + "، " } ?? "") + "من مظروف الرحلة" }
            let resolvable = ["expense", "fee", "withdrawal", "income", "transfer", "cardPayment"].contains(row.kind) && confirmable.contains(row.id)
            // Review 02 ١٠: an unknown home figure (a foreign draft without a rate) is never read as zero; it is simply not judged big.
            let knownHome = HomeAmount.known(amountMinor: row.amountMinor, currency: row.currency, homeCurrency: row.homeCurrency, homeAmountMinor: row.homeAmountMinor, rate: row.rateAtTime)
            let big = row.tripID == nil && dir == .out && bigFrom.map { threshold in threshold > 0 && knownHome.map { $0 >= threshold } == true } == true
            let incomingBankDraft = row.source == "bank" && row.reviewState == "needsLook" && dir == .incoming
                && (message?.kind == BankMessageKind.transferIn.rawValue || message?.kind == BankMessageKind.income.rawValue)
            let refundLink = MoneyPhase3Reader.refundLink(for: row, repo: repo, zone: zone)
            // Same order as the engine's confirm: the movement's own rate, then the trip's, then an entered rate.
            var needsRate = false
            if row.currency != row.homeCurrency && row.rateAtTime == nil {
                let tripRate = (try? repo.trip(at: row.eventAt)).flatMap { $0.currency == row.currency ? $0.fxRateToHome : nil }
                let entered = (try? repo.enteredRate(for: row.currency, at: row.eventAt, home: row.homeCurrency)) ?? (try? repo.enteredRate(for: row.currency, at: now, home: row.homeCurrency))
                needsRate = tripRate == nil && entered == nil
            }
            let disagreement = checks[row.id]?.disagreement
            let unchecked = checks[row.id] == .unchecked || (checkFailed && row.source == "bank" && row.messageID != nil)
            let parsed = message?.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) }
            let printedHomeEquivalentMinor = row.currency == home || parsed?.statedHomeIsFinal == true ? nil : parsed?.statedHomeMinor
            let printedFinalHomeTotalMinor = parsed?.currency == row.currency && parsed?.statedHomeIsFinal == true
                ? parsed?.statedHomeMinor : nil
            let clear = row.reviewState == "needsLook" && resolvable && !incomingBankDraft && !big && !needsRate && disagreement == nil && !unchecked
                && manualPurchaseMatches.isEmpty && !manualPurchaseWasSeparated
                && (row.kind != "expense" || bigFrom != nil) && row.currency == home
            let usual = row.categoryID == nil ? learning.result(for: row.merchant ?? row.counterparty ?? "", threshold: learnAfter).suggestedCategoryID : nil
            let salarySuggestion = incomingBankDraft && SalarySourceMatcher.matches(row.counterparty, learnedKeys: learnedSalarySources)
            let titleText: String = row.merchant ?? row.counterparty ?? Self.kindLabels[row.kind] ?? "حركة"
            let kindText: String = salarySuggestion ? "راتب مقترح" : (Self.kindLabels[row.kind] ?? "حركة")
            let usualName: String? = usual.flatMap { id in categories.first { $0.id == id }?.name }
            drafts.append(.init(id: row.id, sender: message?.sender ?? "", title: titleText,
                merchantName: row.merchant ?? row.counterparty,
                kindLabel: kindText, payment: cardName(row.cardID) ?? accountName(row.fromAccountID ?? row.toAccountID),
                amountMinor: row.amountMinor, currency: row.currency, homeCurrency: row.homeCurrency, direction: dir,
                possibleDuplicate: row.reviewState == "possibleDuplicate" || !manualPurchaseMatches.isEmpty,
                note: note, clear: clear, at: row.eventAt, categoryID: row.categoryID, categoryName: categories.first { $0.id == row.categoryID }?.name,
                canCategorize: ["expense", "fee", "withdrawal"].contains(row.kind) && !categories.isEmpty, isSalary: row.kind == "salary",
                isIncomingBankDraft: incomingBankDraft, isSalarySuggestion: salarySuggestion,
                isBigExpense: big && row.kind == "expense" && !row.ignoredFromBudget && row.obligationID == nil, needsRate: needsRate,
                printedHomeEquivalentMinor: printedHomeEquivalentMinor, printedFinalHomeTotalMinor: printedFinalHomeTotalMinor,
                suggestedCategoryID: usual, suggestedCategoryName: usualName, disagreement: disagreement, amountUnchecked: unchecked, refund: refundLink,
                needsInstalmentLink: row.kind == "repayment" && row.installmentID == nil,
                manualPurchaseMatches: manualPurchaseMatches, manualPurchaseArrivalUnknown: manualPurchaseArrivalUnknown,
                manualPurchaseWasSeparated: manualPurchaseWasSeparated))
        }
        drafts.sort { $0.clear == $1.clear ? $0.at > $1.at : !$0.clear }
        var statementCards: [MoneyMessageStatement] = []
        var looks: [MoneyMessageLook] = []
        // The counter counts every open bank message; one whose movement is already settled still needs a decision here.
        for message in messages where open.contains(message.status) && byMessage[message.id].map({ !open.contains($0.reviewState) }) ?? true {
            let parsed = message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) }
            if message.kind == BankMessageKind.statement.rawValue, let parsed, let amount = parsed.statementDueMinor, let last4 = parsed.last4 {
                let identity = CardStatements.identify(sender: message.sender, last4: last4, cards: cards.filter { $0.kind == "credit" }.map { .init(id: $0.id.uuidString, bank: $0.bank, last4: $0.last4, aliases: $0.aliases) })
                var card: Card?
                if case .known(let raw) = identity { card = cards.first { $0.id.uuidString == raw } }
                let cardCurrency = card.flatMap { c in accounts.first { $0.id == c.accountID }?.currency }
                let mismatch = parsed.currency != nil && cardCurrency != nil && parsed.currency != cardCurrency
                var difference: Int?
                if let card, let previous = statements.filter({ $0.cardID == card.id && $0.closeDate < message.receivedAt }).max(by: { $0.closeDate < $1.closeDate }) {
                    let recorded = rows.filter { $0.cardID == card.id && $0.reviewState == "ok" && $0.eventAt >= previous.closeDate && $0.eventAt < message.receivedAt }
                        .reduce(0) { total, row in ["expense", "fee"].contains(row.kind) ? total + row.homeAmountMinor : row.kind == "refund" ? total - row.homeAmountMinor : total }
                    if recorded != amount { difference = amount - recorded }
                }
                statementCards.append(.init(id: message.id, sender: message.sender, cardName: card?.name, last4: last4, statementMinor: amount,
                    minimumMinor: parsed.minimumDueMinor, due: parsed.dueDate.map { .containing($0, in: zone) }, at: message.receivedAt, differenceMinor: difference,
                    currency: parsed.currency, currencyMismatch: mismatch))
            } else {
                let first = message.text.split(whereSeparator: \.isNewline).prefix(3).joined(separator: " ")
                looks.append(.init(id: message.id, sender: message.sender, excerpt: String(first.prefix(140)), at: message.receivedAt))
            }
        }
        return .init(today: today, shortcutToday: shortcut, pending: try repo.pendingDecisionCount(),
            spentCount: spent.count, spentMinor: spent.reduce(0) { $0 + $1.homeAmountMinor },
            incomingCount: incoming.count, incomingMinor: incoming.reduce(0) { $0 + $1.homeAmountMinor },
            statements: statementCards.sorted { $0.at > $1.at }, drafts: drafts, looks: looks.sorted { $0.at > $1.at })
    }

    /// The instalments a draft payment could be linked to, provider match first (read-only; the link is made by the confirm command).
    func loadInstalmentOptions(draftID: UUID) throws -> [MoneyInstalmentOption] {
        try MoneyInstalmentChoices.options(forTransaction: draftID, in: ModelContext(app.container))
    }

    struct PastedBankMessages: Equatable {
        let messages: [String]
        let oversizedCount: Int
    }

    /// Splits the fallback paste format (§7.5 F09). Preserve every valid block; the command boundary batches at 500.
    static func pastedMessages(_ text: String) -> PastedBankMessages {
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return .init(messages: blocks.filter { $0.count <= 2000 }, oversizedCount: blocks.filter { $0.count > 2000 }.count)
    }
}
