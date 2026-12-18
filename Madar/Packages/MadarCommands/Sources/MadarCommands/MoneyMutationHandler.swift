import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarMoney
import MadarPrayer

public enum MoneyCommandError: String, Error, Sendable {
    case missingRow, invalidAmount, invalidCurrency, missingRate, ambiguousAccount, cardKindRequired
    case invalidSplit, invalidReference, alreadyConfirmed, salaryNeedsCycleConfirmation, undoSuperseded
    /// Review 02 ٦: the stored figures disagree with what the bank message reads now; «راجع المبلغ» first.
    case amountDisputed
    /// Review 02 ٦: the draft's own bank message could not be read back, so nothing confirms it as read.
    case amountUnchecked
}

public struct MoneyParsedFields: Codable, Sendable, Equatable {
    public var v = 1
    public var kind: String
    public var amountMinor: Int?
    public var currency: String?
    public var last4: String?
    public var cardKind: String?
    public var merchant: String?
    public var biller: String?
    public var provider: String?
    public var eventAt: Date?
    public var statementDueMinor: Int?
    public var minimumDueMinor: Int?
    public var dueDate: Date?
    public var balanceMinor: Int?
    public var balanceCurrency: String?
    public var statedHomeMinor: Int?
    public var statedHomeIsFinal: Bool? = nil
    public var statedHomeTotalConflict: Bool? = nil
    public var conflictingStatedHomeTotals: [Int]? = nil
    // Owner, 11 Nov 2026: what the bank also printed. All optional, so rows stored before still decode.
    public var accountLast4: String?
    public var counterparty: String?
    public var counterpartyAccountLast4: String?
    public var declineReason: String?
    public var feeMinor: Int?
    public var vatMinor: Int?
    public var foreignFeeMinor: Int?
    public var exchangeRate: String?
    public var remainingLimitMinor: Int?
    public var availableLimitMinor: Int?
    public var eventDateOnly: Date?
    // Phase 3: instalment numbering and the balance owed, only as a Tamara/Tabby message printed them.
    public var instalmentNumber: Int?
    public var instalmentCount: Int?
    public var remainingMinor: Int?
    init(_ p: ParsedBankMessage) {
        kind = p.kind.rawValue; amountMinor = p.amountMinor; currency = p.currency; last4 = p.last4
        cardKind = p.cardKind?.rawValue; merchant = p.merchant; biller = p.biller; provider = p.provider
        eventAt = p.eventAt; statedHomeMinor = p.statedHomeMinor; statedHomeIsFinal = p.statedHomeIsFinal
        statedHomeTotalConflict = p.statedHomeTotalConflict; conflictingStatedHomeTotals = p.conflictingStatedHomeTotals
        statementDueMinor = p.statementDueMinor; minimumDueMinor = p.minimumDueMinor
        dueDate = p.dueDate; balanceMinor = p.balanceMinor; balanceCurrency = p.balanceCurrency
        accountLast4 = p.accountLast4; counterparty = p.counterparty; counterpartyAccountLast4 = p.counterpartyAccountLast4
        declineReason = p.declineReason?.rawValue; feeMinor = p.feeMinor; vatMinor = p.vatMinor; foreignFeeMinor = p.foreignFeeMinor
        exchangeRate = p.exchangeRate; remainingLimitMinor = p.remainingLimitMinor; availableLimitMinor = p.availableLimitMinor
        eventDateOnly = p.eventDateOnly
        instalmentNumber = p.instalmentNumber; instalmentCount = p.instalmentCount; remainingMinor = p.remainingMinor
    }
    var messageKind: BankMessageKind { BankMessageKind(rawValue: kind) ?? .unknown }
    /// D8 re-read: fills only printed extras when the kind, amount and currency agree. A settled home total replaces
    /// an older equivalent as one value+flag pair; contradictory settled totals clear the value and remain a review state.
    /// Transaction fields (kind, amount, currency, card, merchant, dates and statement amounts) stay untouched.
    func fillingPrintedExtras(from fresh: MoneyParsedFields) -> MoneyParsedFields {
        guard fresh.kind == kind, fresh.amountMinor == amountMinor, fresh.currency == currency else { return self }
        var out = self
        func fill<T>(_ key: WritableKeyPath<MoneyParsedFields, T?>) { if out[keyPath: key] == nil { out[keyPath: key] = fresh[keyPath: key] } }
        fill(\.balanceMinor)
        if out.balanceMinor == fresh.balanceMinor { fill(\.balanceCurrency) }
        out.statedHomeTotalConflict = fresh.statedHomeTotalConflict
        out.conflictingStatedHomeTotals = fresh.conflictingStatedHomeTotals
        if fresh.statedHomeTotalConflict == true {
            out.statedHomeMinor = nil; out.statedHomeIsFinal = false
        } else if fresh.statedHomeIsFinal == true, let finalMinor = fresh.statedHomeMinor {
            out.statedHomeMinor = finalMinor; out.statedHomeIsFinal = true
        } else if out.statedHomeMinor == nil {
            out.statedHomeMinor = fresh.statedHomeMinor; out.statedHomeIsFinal = fresh.statedHomeIsFinal
        } else if out.statedHomeMinor == fresh.statedHomeMinor, out.statedHomeIsFinal == nil {
            out.statedHomeIsFinal = fresh.statedHomeIsFinal
        }
        fill(\.accountLast4); fill(\.counterparty); fill(\.counterpartyAccountLast4); fill(\.declineReason)
        fill(\.feeMinor); fill(\.vatMinor); fill(\.foreignFeeMinor); fill(\.exchangeRate)
        fill(\.remainingLimitMinor); fill(\.availableLimitMinor)
        fill(\.instalmentNumber); fill(\.instalmentCount); fill(\.remainingMinor)
        return out
    }
}

/// The six categories of the approved design (`mal/12-Z-R18-cat-1`), seeded once into an empty store.
public enum MoneyDefaultCategories {
    public static let all: [(slug: String, name: String)] = [("dining", "مطاعم وقهوة"), ("grocery", "بقالة"), ("fuel", "بنزين"),
                                                              ("shopping", "تسوق"), ("subscriptions", "اشتراكات"), ("other", "أخرى")]
    public static func id(_ slug: String) -> UUID { StableIdentity.uuid(for: "Category:" + slug) }
    /// Older than any real write, so a seed never beats an edit or a deletion in last-writer-wins.
    public static let seedStamp = Date(timeIntervalSince1970: 0)
}

/// Rows the per-message bank steps (identify, readings, dues) read, fetched once per command. Rows the command inserts are registered so
/// later messages of the same command see them.
@MainActor final class BankLookups {
    var accounts: [Account], cards: [Card], extra: [AccountTail], readings: [UUID: BankReading], dueIDs: Set<UUID>
    func balanceAccount(_ fields: MoneyParsedFields, sender: String) -> Account? {
        let subject = MoneyMutationHandler.resolve(parsed: fields, sender: sender, accounts: accounts, cards: cards, extra: extra)
        if let card = subject.card, card.kind != "credit" { return accounts.first { $0.id == card.accountID } }
        return subject.account
    }

    init(_ context: ModelContext) throws {
        accounts = try context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
        cards = try context.fetch(FetchDescriptor<Card>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
        extra = try MoneyAccountRules.liveTails(in: context)
        readings = Dictionary(try context.fetch(FetchDescriptor<BankReading>()).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        dueIDs = Set(try context.fetch(FetchDescriptor<UpcomingDue>()).map(\.id))
    }
}

struct MoneyStagedResult { var inverse: Data?; var duplicate: Bool }
enum MoneyWriteCheckpoint: Equatable {
    case expenseInserted
    case transferInserted
    case allocationInserted(Int)
}
private struct MoneyInverse: Codable { var v = 1; var before: [DataRecord]; var after: [DataRecord]; var reserveGoalID: UUID? = nil }

/// Stages only, under DurableCommandAdapter's lease. The receipt, movement, allocations and
/// source messages are saved together. No producer/extension opens SwiftData.
@MainActor public enum MoneyMutationHandler {
    static func discards(name: String, payload: [String: MadarCore.JSONValue]) -> Bool {
        if name == MoneyCommandPayload.intakeName {
            return BankIntake.shouldDiscard(text(payload, "text"))
        }
        if name == "money.pasteBankMessages", case .array(let values) = payload["messages"] {
            return values.allSatisfy { if case .object(let p) = $0 { BankIntake.shouldDiscard(text(p, "text")) } else { false } }
        }
        return false
    }
    static func stage(name: String, payload p: [String: MadarCore.JSONValue], id: UUID, issuedAt: Date,
                      source: CommandSource, context: ModelContext, now: Date, writer: String,
                      checkpoint: (@MainActor (MoneyWriteCheckpoint) throws -> Void)? = nil) throws -> MoneyStagedResult {
        if name == "money.markVisit" {
            // «منذ آخر زيارة»: a per-device marker, never synced and never undone.
            let key = "sys.moneyLastVisit", value = Data(("\"" + ISO8601DateFormatter().string(from: now) + "\"").utf8)
            let row = try context.fetch(FetchDescriptor<DeviceSetting>()).first { $0.key == key && $0.deletedAt == nil } ?? { let r = DeviceSetting(); r.key = key; r.createdAt = now; context.insert(r); return r }()
            row.valueJSON = value; try touch(row, now, writer)
            return .init(inverse: nil, duplicate: false)
        }
        if name == "money.rereadStoredMessages" {
            // D8 (owner, 11 Nov 2026): one re-read of messages stored by an older reader. Only what the bank also printed and the
            // old reader did not keep is added; the amount, kind, dates, merchant, transactions and dues already made stay as they are.
            let current = BankMessageParser.version
            // Owner, 18 Dec 2026 (Money hung on open): one batch per command, each committed with its version, so the main
            // thread is free between batches and a killed app resumes where it stopped instead of starting the whole re-read again.
            var staleDescriptor = FetchDescriptor<BankMessage>(predicate: #Predicate { $0.parseVersion < current && $0.mergedInto == nil && $0.deletedAt == nil })
            staleDescriptor.fetchLimit = MoneyCommandPayload.rereadBatchSize
            let stale = try context.fetch(staleDescriptor)
            guard !stale.isEmpty else { return .init(inverse: nil, duplicate: true) }
            let prayer = try PrayerRepository(context: context)
            let homeCurrency = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
            let lookups = try BankLookups(context)
            for message in stale {
                if let bytes = message.parsedJSON, let stored = try? JSONDecoder().decode(MoneyParsedFields.self, from: bytes) {
                    let fresh = MoneyParsedFields(BankMessageParser.parse(message.text, timeZone: TimeZone(identifier: "Asia/Riyadh") ?? prayer.place(at: message.receivedAt).timeZone,
                        homeCurrency: homeCurrency, receivedAt: message.receivedAt, sender: message.sender, arrivalKnown: false,
                        accountCurrency: { lookups.balanceAccount(MoneyParsedFields($0), sender: message.sender)?.currency }))
                    let merged = stored.fillingPrintedExtras(from: fresh)
                    if merged != stored { message.parsedJSON = try JSONEncoder().encode(merged) }
                }
                // An unreadable stored reading is left as it is; only its version moves, so it is not read again on every open.
                message.parseVersion = current; try touch(message, now, writer)
            }
            return .init(inverse: nil, duplicate: false)
        }
        if name == "money.seedCategories" {
            // §11 seeded rows: the default categories carry UUIDv5(seedNS, "Category:<slug>"), so two devices that seed
            // offline make the same rows. Only a store with no category at all (live or deleted) is seeded: a restore,
            // an import or the user's own deletions are never overridden. Never undone, like any seed. A seeded row is
            // stamped at the epoch, so any real edit or tombstone of the same id — from any device — wins the merge.
            guard try context.fetch(FetchDescriptor<MadarData.Category>()).isEmpty else { return .init(inverse: nil, duplicate: false) }
            for (order, item) in MoneyDefaultCategories.all.enumerated() {
                let row = MadarData.Category(); row.id = MoneyDefaultCategories.id(item.slug); row.name = item.name; row.order = order
                row.createdAt = MoneyDefaultCategories.seedStamp; row.updatedAt = MoneyDefaultCategories.seedStamp; row.writerID = writer
                context.insert(row)
            }
            return .init(inverse: nil, duplicate: false)
        }
        // Only the rows this command touches are read before and after (a legacy move runs thousands of commands).
        switch name {
        case "money.prepareGoal":
            let reading = try MoneyRepository(context: context).goalPreparation(at: now)
            guard reading.signature == text(p, "signature"), let total = MoneyCommandPayload.integer(p["totalMinor"]),
                  let upfront = MoneyCommandPayload.integer(p["upfrontMinor"]), let daily = MoneyCommandPayload.integer(p["dailyMinor"]),
                  let due = MoneyCommandPayload.date(p["due"]), due >= now, case .array(let rawIDs) = p["paidIDs"] else { throw MoneyCommandError.invalidReference }
            let ids = Set(rawIDs.compactMap { value -> UUID? in if case .string(let raw) = value { UUID(uuidString: raw) } else { nil } })
            let paid = reading.paid.filter { ids.contains($0.id) }
            guard paid.count == ids.count else { throw MoneyCommandError.invalidReference }
            let already = try sum(paid.map(\.amountMinor))
            guard total > already else { throw MoneyCommandError.invalidAmount }
            let target = total - already, source = text(p, "source")
            guard upfront <= target, upfront <= max(0, source == "surplus" ? reading.surplusMinor : reading.reserveMinor),
                  daily <= reading.dailyMinor, upfront == target || daily > 0, reading.cycleID != nil || upfront == target else { throw MoneyCommandError.invalidAmount }
            let envelope = Envelope(); envelope.id = id; envelope.name = text(p, "name"); envelope.role = "goal"; envelope.targetMinor = target; envelope.due = due; envelope.createdAt = now; envelope.updatedAt = now; envelope.writerID = writer; context.insert(envelope)
            if daily > 0 && upfront < target {
                let plan = EnvelopePlan(); plan.id = id; plan.envelopeID = id; plan.source = "daily"; plan.period = "perDay"; plan.perPaycheckMinor = daily; plan.startDayKey = reading.today.adding(days: 1).description; plan.createdAt = now; plan.updatedAt = now; plan.writerID = writer; context.insert(plan)
            }
            if upfront > 0 {
                let key = "goal-fund:" + id.uuidString
                try writeAllocations([
                    .init(groupID: key, target: source == "reserve" ? .reserve : .surplus, amountMinor: -upfront, kind: .fund, idempotencyKey: key + ":from"),
                    .init(groupID: key, target: .envelope(id.uuidString), amountMinor: upfront, kind: .fund, idempotencyKey: key + ":to")
                ], context: context, now: now, writer: writer)
            }
        case "money.saveZakat":
            let profiles = try context.fetch(FetchDescriptor<ZakatProfile>()).filter { live($0) }
            guard profiles.count <= 1, try MoneyRepository.zakatSignature(profiles.first) == text(p, "signature") else { throw MoneyCommandError.invalidReference }
            let hawl = text(p, "hawl")
            if !hawl.isEmpty {
                let parts = hawl.hasPrefix("h:") ? String(hawl.dropFirst(2)).split(separator: "-").compactMap { Int($0) } : []
                guard parts.count == 3, (1...9999).contains(parts[0]), (1...12).contains(parts[1]), (1...30).contains(parts[2]) else { throw MoneyCommandError.invalidReference }
                var calendar = Calendar(identifier: .islamicUmmAlQura); calendar.timeZone = .gmt
                guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])), calendar.component(.day, from: date) == parts[2] else { throw MoneyCommandError.invalidReference }
            }
            let row: ZakatProfile
            if let old = profiles.first { row = old }
            else {
                let all = try context.fetch(FetchDescriptor<ZakatProfile>())
                guard all.count <= 1, all.first?.mergedInto == nil else { throw MoneyCommandError.invalidReference }
                if let old = all.first {
                    row = old; var record = try old.record()
                    let stamp = StableIdentity.monotonic(now: now, previous: record.date("updatedAt") ?? now)
                    try record.set(Optional<Date>.none, for: "deletedAt"); try record.set(stamp, for: "restoredAt"); try record.set(stamp, for: "updatedAt"); try record.set(writer, for: "writerID"); try old.apply(record)
                } else { row = ZakatProfile(); row.id = StableIdentity.uuid(for: "ZakatProfile:singleton"); row.createdAt = now; context.insert(row) }
            }
            let gold = MoneyCommandPayload.integer(p["goldPriceMinor"]), silver = MoneyCommandPayload.integer(p["silverPriceMinor"])
            if gold != row.goldPricePerGramMinor || profiles.isEmpty { row.goldPricePerGramMinor = gold; row.goldPriceSetAt = gold == nil ? nil : now }
            if silver != row.silverPricePerGramMinor || profiles.isEmpty { row.silverPricePerGramMinor = silver; row.silverPriceSetAt = silver == nil ? nil : now }
            row.nisabBasis = text(p, "basis"); row.debtsPolicy = text(p, "debts"); row.nisabMg = MoneyCommandPayload.integer(p["goldMg"]) ?? 85000; row.nisabSilverMg = MoneyCommandPayload.integer(p["silverMg"]) ?? 595000
            row.otherAssetsMinor = MoneyCommandPayload.integer(p["otherMinor"]) ?? 0; row.hawlStartHijri = hawl
            try touch(row, now, writer)
        case "money.repriceTrip":
            guard let tripID = uuid(p, "id"), let trip = try context.fetch(FetchDescriptor<Trip>()).first(where: { $0.id == tripID && live($0) }), trip.fxRateToHome == text(p, "rate") else { throw MoneyCommandError.invalidReference }
            let preview = try MoneyRepository(context: context).previewTripReprice(id: tripID, rate: text(p, "rate"), at: now)
            guard preview.signature == text(p, "signature"), !preview.lines.isEmpty else { throw MoneyCommandError.invalidReference }
            for line in preview.lines {
                let row = try transaction(line.id, context); row.homeAmountMinor = line.afterMinor; row.rateAtTime = text(p, "rate"); row.rateSource = "trip"; try touch(row, now, writer)
            }
            for row in try context.fetch(FetchDescriptor<Allocation>()) {
                if let value = preview.allocations[row.id] { row.amountMinor = value; try touch(row, now, writer) }
            }
        case "money.configureTrip":
            try configureTrip(p, context: context, now: now, writer: writer)
        case "money.fundTrip":
            try fundTrip(p, commandID: id, context: context, now: now, writer: writer)
        case "money.distributeBigExpense":
            try distributeBigExpense(p, id: id, issuedAt: issuedAt, context: context, now: now, writer: writer)
        case "money.accruePlans":
            if let cycle = try MoneyRepository(context: context).cycle(at: now) {
                try accrueDailyPlans(cycle, through: cycle.elapsedDays, context: context, now: now, writer: writer)
            }
        case "money.setEnvelopeSaving":
            guard let planID = uuid(p, "id"), let amount = MoneyCommandPayload.integer(p["amountMinor"]), amount >= 0,
                  let plan = try context.fetch(FetchDescriptor<EnvelopePlan>()).first(where: { $0.id == planID && live($0) }),
                  plan.kind == "fund", plan.source == "salary", plan.period == "perCycle", plan.perPaycheckMinor == MoneyCommandPayload.integer(p["expectedMinor"]),
                  let envelopeID = plan.envelopeID,
                  try context.fetch(FetchDescriptor<Envelope>()).contains(where: { $0.id == envelopeID && live($0) && !["reserve", "surplus"].contains($0.role) }) else { throw MoneyCommandError.invalidReference }
            if plan.perPaycheckMinor != amount { plan.perPaycheckMinor = amount; try touch(plan, now, writer) }
        case "money.repayEnvelopeNow":
            guard let envelopeID = uuid(p, "id"),
                  let envelope = try context.fetch(FetchDescriptor<Envelope>()).first(where: { $0.id == envelopeID && live($0) }),
                  !["reserve", "surplus"].contains(envelope.role), let debt = MoneyCommandPayload.integer(p["debtMinor"]) else { throw MoneyCommandError.invalidReference }
            let allocations = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) }
            let balance = try sum(allocations.filter { $0.targetID == envelopeID }.map(\.amountMinor))
            guard balance < 0, -balance == debt else { throw MoneyCommandError.invalidAmount }
            let role = text(p, "source"), roleIDs = Set(try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) && $0.role == role }.map(\.id))
            let available = try sum(allocations.filter { ($0.target == role && $0.targetID == nil) || $0.targetID.map(roleIDs.contains) == true }.map(\.amountMinor))
            guard available >= debt else { throw MoneyCommandError.invalidAmount }
            let key = "repay-now:" + id.uuidString, from: AllocationTarget = role == "reserve" ? .reserve : .surplus
            try writeAllocations([
                .init(groupID: key, target: from, amountMinor: -debt, kind: .repay, idempotencyKey: key + ":from"),
                .init(groupID: key, target: .envelope(envelopeID.uuidString), amountMinor: debt, kind: .repay, idempotencyKey: key + ":to")
            ], context: context, now: now, writer: writer)
        case "money.adoptRepayment":
            // M5-V04 / L03: a salary repayment separate from the saving plan. It replaces an earlier repayment of the
            // same envelope (whose payments are already in the balance), never a fund plan; undo restores it.
            guard let envelopeID = uuid(p, "id"),
                  try context.fetch(FetchDescriptor<Envelope>()).contains(where: { $0.id == envelopeID && live($0) && !["reserve", "surplus"].contains($0.role) }),
                  let debt = MoneyCommandPayload.integer(p["debtMinor"]), let salaries = MoneyCommandPayload.integer(p["salaries"]) else { throw MoneyCommandError.invalidReference }
            let balance = try sum(context.fetch(FetchDescriptor<Allocation>()).filter { live($0) && $0.targetID == envelopeID }.map(\.amountMinor))
            guard balance < 0, -balance == debt, (1...MoneyCommandPayload.maxRepaySalaries).contains(salaries),
                  let first = RepaymentEngine.nextPayment(.init(totalMinor: debt, paychecks: salaries)) else { throw MoneyCommandError.invalidAmount }
            for old in try context.fetch(FetchDescriptor<EnvelopePlan>()) where old.envelopeID == envelopeID && old.kind == "repay" && live(old) {
                try touch(old, now, writer, deleting: true)
            }
            let plan = EnvelopePlan(); plan.id = id; plan.envelopeID = envelopeID; plan.kind = "repay"; plan.source = "salary"
            plan.perPaycheckMinor = first; plan.repaymentTotalMinor = debt; plan.repaymentPaychecks = salaries
            plan.createdAt = now; plan.updatedAt = now; plan.writerID = writer
            context.insert(plan)
        case "money.setReserveGoal":
            let reserves = try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) && $0.role == "reserve" }
            guard reserves.count <= 1 else { throw MoneyCommandError.invalidReference }
            let amount = MoneyCommandPayload.integer(p["targetMinor"])
            if let row = reserves.first {
                if row.targetMinor != amount { row.targetMinor = amount; try touch(row, now, writer) }
            } else if let amount {
                let row = Envelope(); row.name = "الاحتياطي"; row.role = "reserve"; row.targetMinor = amount; row.createdAt = now; context.insert(row); try touch(row, now, writer)
            }
        case "money.saveAccount": try saveAccount(p, context, now, writer)
        case "money.removeAccount":
            // Item 34 / M5-V19: only an account nothing ever referred to; a tombstone the app's undo restores.
            guard let accountID = uuid(p, "id"), let row = try context.fetch(FetchDescriptor<Account>()).first(where: { $0.id == accountID && live($0) }) else { throw MoneyCommandError.missingRow }
            guard try MoneyAccountRules.removable(accountID, in: context) else { throw MoneyCommandError.invalidReference }
            try touch(row, now, writer, deleting: true)
        case "money.attachTail": try attachTail(p, context, now, writer)
        case "money.linkRefund": try saveRefundLink(p, context, now, writer)
        case "money.dismissDue":
            guard let dueID = uuid(p, "id"), let row = try context.fetch(FetchDescriptor<UpcomingDue>()).first(where: { $0.id == dueID && live($0) }) else { throw MoneyCommandError.missingRow }
            try touch(row, now, writer, deleting: true)
        case "money.saveCard": try saveCard(p, context, now, writer)
        case "money.setCardCashback":
            // M5-V16: the cashback rate entered by hand; its source becomes «entered» (Card.fieldSourcesJSON).
            guard let cardID = uuid(p, "id"), let card = try context.fetch(FetchDescriptor<Card>()).first(where: { $0.id == cardID && live($0) }) else { throw MoneyCommandError.invalidReference }
            let rate = MoneyCommandPayload.integer(p["cashbackBp"])
            var sources = (try? JSONSerialization.jsonObject(with: card.fieldSourcesJSON)) as? [String: Any] ?? [:]
            if rate != nil { sources["cashbackBp"] = "entered" } else { sources.removeValue(forKey: "cashbackBp") }
            card.cashbackBp = rate; card.fieldSourcesJSON = try JSONSerialization.data(withJSONObject: sources, options: [.sortedKeys])
            try touch(card, now, writer)
        case "money.setCategoryPreferredCard":
            guard let categoryID = uuid(p, "categoryID"),
                  let category = try context.fetch(FetchDescriptor<MadarData.Category>()).first(where: { $0.id == categoryID && live($0) }) else {
                throw MoneyCommandError.invalidReference
            }
            let cardID = uuid(p, "cardID")
            if let cardID {
                guard try context.fetch(FetchDescriptor<Card>()).contains(where: { $0.id == cardID && live($0) && $0.kind == "credit" }) else {
                    throw MoneyCommandError.invalidReference
                }
            }
            if category.preferredCardID != cardID {
                category.preferredCardID = cardID
                try touch(category, now, writer)
            }
        case MoneyCommandPayload.intakeName:
            try ingest([p], batch: nil, command: id, issuedAt: issuedAt, context: context, now: now, writer: writer)
        case "money.pasteBankMessages":
            guard case .array(let items) = p["messages"] else { throw MoneyCommandError.invalidReference }
            let inputs = items.compactMap { if case .object(let item) = $0, !BankIntake.shouldDiscard(text(item, "text")) { item } else { nil } }
            // Hash only messages retained by policy. Never persist an OTP, its hash or a batch containing it.
            let hash = try MadarCore.JSONValue.array(inputs.map(MadarCore.JSONValue.object)).sha256()
            if try context.fetch(FetchDescriptor<ImportBatch>()).contains(where: { $0.kind == "bankBulk" && $0.fileHash == hash }) {
                return .init(inverse: nil, duplicate: true)
            }
            let batch = ImportBatch(); batch.id = uuid(p, "batchID") ?? id; batch.kind = "bankBulk"; batch.fileName = "رسائل ملصقة"
            guard !(try context.fetch(FetchDescriptor<ImportBatch>())).contains(where: { $0.id == batch.id }) else { throw MoneyCommandError.invalidReference }
            batch.fileHash = hash; batch.startedAt = now; batch.finishedAt = now; batch.status = "done"; context.insert(batch); try touch(batch, now, writer)
            try ingest(inputs, batch: batch.id, command: id, issuedAt: issuedAt, context: context, now: now, writer: writer)
        case "money.logExpense":
            let row = MoneyTransaction(); row.id = id; row.kind = "expense"; row.source = "manual"
            row.amountMinor = MoneyCommandPayload.integer(p["amountMinor"]) ?? 0; row.currency = FX.normalizedCode(text(p, "currency"))
            row.homeCurrency = FX.normalizedCode(try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR")
            row.merchant = optionalText(p, "merchant"); row.method = optionalText(p, "method") ?? "cash"
            row.fromAccountID = uuid(p, "fromAccountID"); row.cardID = uuid(p, "cardID"); row.categoryID = uuid(p, "categoryID")
            let categorySource = optionalText(p, "categorySource")
            guard categorySource == nil || ["manual", "learned"].contains(categorySource!) else { throw MoneyCommandError.invalidReference }
            row.categorySource = row.categoryID == nil ? nil : categorySource
            row.rateAtTime = optionalText(p, "rateAtTime"); row.rateSource = row.rateAtTime == nil ? nil : "manual"
            row.showInDiary = p["showInDiary"] != .bool(false)
            try stampDay(row, at: MoneyCommandPayload.date(p["eventAt"]) ?? issuedAt, context: context, now: now)
            row.reviewState = "needsLook"; row.createdAt = now; context.insert(row)
            try checkpoint?(.expenseInserted)
            if source == .app {
                try resolvePayment(row, context: context)
                // M5-V17: the sheet's split (envelope first, «يومك» last) must add up to the charge, as in a confirmation.
                try confirm(row, payload: p["allocations"].map { ["allocations": $0] } ?? [:], commandID: id, context: context, now: now, writer: writer,
                            checkpoint: checkpoint)
            } else {
                // A draft from outside the app waits for review; a split is only decided in the app.
                guard p["allocations"] == nil else { throw MoneyCommandError.invalidSplit }
                try touch(row, now, writer)
            }
        case "money.logTransfer":
            // FB-39 (owner, 6 Nov): both sides are the user's own tracked accounts in one currency. A transfer moves money
            // between them and touches no budget; money from a bank account into the cash wallet is always a withdrawal,
            // so `mal.cashWithdrawalAsSpend` decides its charge in one place (F01/RM5).
            let kind = text(p, "kind")
            let accounts = try context.fetch(FetchDescriptor<Account>()).filter { live($0) }
            guard let fromID = uuid(p, "fromAccountID"), let toID = uuid(p, "toAccountID"), fromID != toID,
                  let from = accounts.first(where: { $0.id == fromID }), let to = accounts.first(where: { $0.id == toID }),
                  [from, to].allSatisfy({ $0.ownership == "mine" && $0.tracked }) else { throw MoneyCommandError.invalidReference }
            guard FX.sameCurrency(from.currency, to.currency) else { throw MoneyCommandError.invalidCurrency }
            let intoWallet = to.kind == "cash" && from.kind != "cash"
            guard kind == (intoWallet ? "withdrawal" : "transfer") else { throw MoneyCommandError.invalidReference }
            let row = MoneyTransaction(); row.id = id; row.kind = kind; row.source = "manual"; row.method = "transfer"
            row.amountMinor = MoneyCommandPayload.integer(p["amountMinor"]) ?? 0; row.currency = FX.normalizedCode(from.currency)
            row.homeCurrency = FX.normalizedCode(try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR")
            row.fromAccountID = fromID; row.toAccountID = toID; row.merchant = optionalText(p, "note").flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            row.rateAtTime = optionalText(p, "rateAtTime"); row.rateSource = row.rateAtTime == nil ? nil : "manual"
            row.showInDiary = false
            try stampDay(row, at: MoneyCommandPayload.date(p["eventAt"]) ?? issuedAt, context: context, now: now)
            row.reviewState = "needsLook"; row.createdAt = now; context.insert(row)
            try checkpoint?(.transferInserted)
            try confirm(row, payload: p["allocations"].map { ["allocations": $0] } ?? [:], commandID: id, context: context, now: now, writer: writer,
                        checkpoint: checkpoint)
        case "money.moveEnvelope":
            // FB-39 (owner, 6 Nov): one pair of allocations, out of one balance and into the other; the total never changes.
            // The reserve and the surplus are read as repayEnvelopeNow reads them. Only money that is there can move.
            guard let amount = MoneyCommandPayload.integer(p["amountMinor"]), amount > 0 else { throw MoneyCommandError.invalidAmount }
            let envelopes = try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) }
            let allocations = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) }
            func side(_ key: String) throws -> (target: AllocationTarget, balance: Int) {
                let raw = text(p, key)
                if raw == "reserve" || raw == "surplus" {
                    let roleIDs = Set(envelopes.filter { $0.role == raw }.map(\.id))
                    let balance = try sum(allocations.filter { ($0.target == raw && $0.targetID == nil) || $0.targetID.map(roleIDs.contains) == true }.map(\.amountMinor))
                    return (raw == "reserve" ? .reserve : .surplus, balance)
                }
                guard let envelopeID = UUID(uuidString: raw), let envelope = envelopes.first(where: { $0.id == envelopeID }),
                      !["reserve", "surplus"].contains(envelope.role) else { throw MoneyCommandError.invalidReference }
                return (.envelope(envelopeID.uuidString), try sum(allocations.filter { $0.targetID == envelopeID }.map(\.amountMinor)))
            }
            let from = try side("from"), to = try side("to")
            guard from.target != to.target else { throw MoneyCommandError.invalidReference }
            guard from.balance >= amount else { throw MoneyCommandError.invalidAmount }
            let key = "move:" + id.uuidString
            try writeAllocations([
                .init(groupID: key, target: from.target, amountMinor: -amount, kind: .adjust, idempotencyKey: key + ":from"),
                .init(groupID: key, target: to.target, amountMinor: amount, kind: .adjust, idempotencyKey: key + ":to")
            ], context: context, now: now, writer: writer)
        case "money.confirmTransaction":
            let row = try transaction(uuid(p, "id"), context)
            guard row.reviewState != "ok" else { throw MoneyCommandError.alreadyConfirmed }
            try confirm(row, payload: p, commandID: id, context: context, now: now, writer: writer)
        case "money.setCategoryLimit":
            guard let categoryID = uuid(p, "categoryID"), try context.fetch(FetchDescriptor<MadarData.Category>()).contains(where: { $0.id == categoryID && live($0) }) else { throw MoneyCommandError.invalidReference }
            // One live limit per category (natural key); extra rows from a merge are tombstoned here.
            let rows = try context.fetch(FetchDescriptor<CategoryLimit>()).filter { $0.categoryID == categoryID && live($0) }.sorted { $0.updatedAt > $1.updatedAt }
            for extra in rows.dropFirst() { try touch(extra, now, writer, deleting: true) }
            let limit = rows.first ?? { let row = CategoryLimit(); row.id = id; row.categoryID = categoryID; row.createdAt = now; context.insert(row); return row }()
            limit.mode = text(p, "mode")
            limit.limitMinor = limit.mode == "fixed" ? MoneyCommandPayload.integer(p["limitMinor"]) ?? 0 : 0
            limit.percentBp = limit.mode == "percent" ? MoneyCommandPayload.integer(p["percentBp"]) : nil
            limit.base = limit.mode == "percent" ? text(p, "base") : "income"
            try touch(limit, now, writer)
        case "money.saveObligation":
            let obligation = Obligation(); obligation.id = id; obligation.kind = text(p, "kind"); obligation.name = text(p, "name").trimmingCharacters(in: .whitespacesAndNewlines)
            obligation.amountMinor = MoneyCommandPayload.integer(p["amountMinor"]) ?? 0
            obligation.currency = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
            guard obligation.amountMinor > 0, !obligation.name.isEmpty else { throw MoneyCommandError.invalidAmount }
            // M5-X00: a free interval and first due day; without one, a loan/instalment plan is monthly from its first day.
            let interval = p["repeatUnit"] == nil ? nil : Recurrence(every: MoneyCommandPayload.integer(p["repeatEvery"]), unit: optionalText(p, "repeatUnit"), firstDayKey: optionalText(p, "firstDue"))
            if p["repeatUnit"] != nil && interval == nil { throw MoneyCommandError.invalidReference }
            if let interval {
                obligation.repeatEvery = interval.every; obligation.repeatUnit = interval.unit.rawValue; obligation.firstDueDayKey = interval.first.description
            }
            if obligation.isRecurring {
                obligation.totalMinor = obligation.amountMinor
                if interval == nil {
                    guard obligation.kind == "bill" else { throw MoneyCommandError.invalidReference }
                    obligation.dueDay = MoneyCommandPayload.integer(p["dueDay"])
                }
            } else {
                guard let count = MoneyCommandPayload.integer(p["count"]), (1...120).contains(count), let first = optionalText(p, "firstDue").flatMap({ try? GregorianDay($0) }),
                      let schedule = interval ?? Recurrence(every: 1, unit: .month, first: first) else { throw MoneyCommandError.invalidReference }
                let zone = try PrayerRepository(context: context).place(at: now).timeZone
                obligation.totalMinor = obligation.amountMinor * count; obligation.remainingCount = count
                // The ladder and «يوم N من كل شهر» read dueDay only for a monthly plan.
                obligation.dueDay = schedule.unit == .month && schedule.every == 1 ? first.day : nil
                for n in 1...count {
                    guard let due = schedule.occurrence(n - 1)?.date(in: zone) else { throw MoneyCommandError.invalidReference }
                    let item = InstallmentItem(); item.id = StableIdentity.uuid(for: "InstallmentItem:\(id):\(n)"); item.obligationID = id; item.seq = n
                    item.dueDate = due; item.amountMinor = obligation.amountMinor; item.createdAt = now
                    context.insert(item); try touch(item, now, writer)
                }
            }
            obligation.createdAt = now; context.insert(obligation); try touch(obligation, now, writer)
        case "money.editObligation":
            // FB-45: the name always; the amount only for a bill or subscription (future reservations follow it; paid
            // movements keep their own amounts). An instalment plan's ladder is already written, so its amount is fixed.
            guard let obligationID = uuid(p, "id"), let row = try context.fetch(FetchDescriptor<Obligation>()).first(where: { $0.id == obligationID && live($0) }) else { throw MoneyCommandError.missingRow }
            let name = text(p, "name").trimmingCharacters(in: .whitespacesAndNewlines), amount = MoneyCommandPayload.integer(p["amountMinor"]) ?? 0
            guard !name.isEmpty, amount > 0, row.isRecurring || amount == row.amountMinor else { throw MoneyCommandError.invalidAmount }
            if row.name != name || row.amountMinor != amount {
                row.name = name
                if row.isRecurring { row.amountMinor = amount; row.totalMinor = amount }
                try touch(row, now, writer)
            }
        case "money.renameEnvelope":
            guard let envelopeID = uuid(p, "id"), let row = try context.fetch(FetchDescriptor<Envelope>()).first(where: { $0.id == envelopeID && live($0) }),
                  !["reserve", "surplus"].contains(row.role) else { throw MoneyCommandError.missingRow }
            let name = text(p, "name").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw MoneyCommandError.invalidReference }
            if row.name != name { row.name = name; try touch(row, now, writer) }
        case "money.confirmSalary":
            try confirmSalary(p, command: id, context: context, now: now, writer: writer)
        case "money.adoptReading":
            try adoptReading(p, context: context, now: now, writer: writer)
        case "money.confirmClear":
            // «اعتمد الواضح»: one receipt and one undo for every listed draft; any refusal rejects all (rollback).
            guard case .array(let values) = p["ids"] else { throw MoneyCommandError.invalidReference }
            for value in values {
                guard case .string(let raw) = value else { throw MoneyCommandError.invalidReference }
                let row = try transaction(UUID(uuidString: raw), context)
                guard row.reviewState == "needsLook" else { throw MoneyCommandError.alreadyConfirmed }
                if row.source == "bank", let messageID = row.messageID,
                   try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.id == messageID })).first(where: { live($0) })?.status == "separate" {
                    throw MoneyCommandError.invalidReference
                }
                try confirm(row, payload: [:], commandID: id, context: context, now: now, writer: writer)
            }
        case "money.setBudgetExclusion":
            try setBudgetExclusion(p, context: context, now: now, writer: writer)
        case "money.categorize":
            let row = try transaction(uuid(p, "id"), context), category = uuid(p, "categoryID")
            try rejectUnresolvedManualPurchaseMatch(row, context: context)
            if let category, !(try context.fetch(FetchDescriptor<MadarData.Category>())).contains(where: { $0.id == category && live($0) }) { throw MoneyCommandError.invalidReference }
            let categorySource = optionalText(p, "categorySource") ?? "manual"
            guard ["manual", "rule"].contains(categorySource) else { throw MoneyCommandError.invalidReference }
            row.categoryID = category; row.categorySource = category == nil ? nil : categorySource; try touch(row, now, writer)
            if p["pinForMerchant"] == .bool(true) {
                guard let merchant = (row.merchant ?? row.counterparty)?.trimmingCharacters(in: .whitespacesAndNewlines), !merchant.isEmpty,
                      let category else { throw MoneyCommandError.invalidReference }
                let ignore = try rule(for: merchant, in: context)?.ignore ?? false
                try saveRule(merchant: merchant, category: category, ignore: ignore, context: context, now: now, writer: writer)
            }
        case "money.saveMerchantRule":
            let category = uuid(p, "categoryID")
            if let category, !(try context.fetch(FetchDescriptor<MadarData.Category>())).contains(where: { $0.id == category && live($0) }) { throw MoneyCommandError.invalidReference }
            let ignore = p["ignore"] == .bool(true)
            try saveRule(merchant: text(p, "merchant"), category: ignore ? nil : category, ignore: ignore, context: context, now: now, writer: writer)
        case "money.forgetMerchantRule":
            guard let id = uuid(p, "id"), let rule = try context.fetch(FetchDescriptor<MerchantRule>()).first(where: { $0.id == id && live($0) }) else { throw MoneyCommandError.missingRow }
            try touch(rule, now, writer, deleting: true)
        case "money.applyStatement":
            try applyStatement(uuid(p, "id"), context: context, now: now, writer: writer)
        case "money.resolveManualDuplicate":
            try resolveManualDuplicate(p, context: context, now: now, writer: writer)
        case "money.reconcile":
            try reconcile(p, command: id, context: context, now: now, writer: writer)
        case "money.ignoreMessage":
            guard let id = uuid(p, "id"), let message = try context.fetch(FetchDescriptor<BankMessage>()).first(where: { $0.id == id && live($0) }),
                  ["needsLook", "possibleDuplicate", "separate"].contains(message.status) else { throw MoneyCommandError.missingRow }
            // A message with a live draft is dismissed by deleting the draft, which also ignores the message.
            guard !(try transactions(context)).contains(where: { $0.messageID == id }) else { throw MoneyCommandError.invalidReference }
            message.status = "ignored"; try touch(message, now, writer)
        case "money.deleteTransaction":
            let row = try transaction(uuid(p, "id"), context)
            let movements = try transactions(context)
            if row.reviewState == "ok" {
                let checks = try MoneyRepository(context: context).deletionChecks(transactions: movements,
                    cycles: context.fetch(FetchDescriptor<Cycle>()), plans: context.fetch(FetchDescriptor<EnvelopePlan>()),
                    reconciliations: context.fetch(FetchDescriptor<Reconciliation>()))
                guard checks.reason(for: row) == nil else { throw MoneyCommandError.invalidReference }
            } else {
                guard !movements.contains(where: { $0.relatedTransactionID == row.id }) else { throw MoneyCommandError.invalidReference }
            }
            if row.kind == "repayment", row.reviewState == "ok", let itemID = row.installmentID,
               let item = try context.fetch(FetchDescriptor<InstallmentItem>()).first(where: { $0.id == itemID && live($0) }) {
                let paid = try installmentAmount(row, item: item, context: context)
                guard item.paidMinor >= paid else { throw MoneyCommandError.invalidAmount }
                item.paidMinor -= paid
                let prior = movements.filter { $0.id != row.id && $0.installmentID == itemID && $0.reviewState == "ok" }.max { $0.eventAt < $1.eventAt }
                item.paidTransactionID = prior?.id; item.paidAt = prior?.eventAt; try touch(item, now, writer)
            }
            try touch(row, now, writer, deleting: true)
            for allocation in try context.fetch(FetchDescriptor<Allocation>()) where allocation.transactionID == row.id && live(allocation) {
                try touch(allocation, now, writer, deleting: true)
            }
            for message in try messages(for: row, context) { message.status = "ignored"; try touch(message, now, writer) }
        case "money.setCurrencyRate":
            // Owner, 22 Nov 2026: one manual rate per currency outside travel, kept as history with its date. Movements already
            // recorded keep their own frozen rate; only readings at or after this instant use it.
            let code = text(p, "currency").uppercased(), raw = text(p, "rate").trimmingCharacters(in: .whitespaces)
            try currency(code)
            let home = FX.normalizedCode(try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR")
            guard code != home else { throw MoneyCommandError.invalidCurrency }
            guard (try? FX.parseRate(raw)) != nil, (try? FX.homeAmount(amountMinor: 100_000_000_000, currency: code, rate: raw, home: home)) != nil else { throw MoneyCommandError.invalidAmount }
            let row = CurrencyRate(); row.id = id; row.currency = code; row.rateToHome = raw; row.homeCurrency = home; row.setAt = now; row.createdAt = now
            context.insert(row); try touch(row, now, writer)
        case "money.logIncome":
            // Owner, 22 Nov 2026: income without a salary message. It lands in one tracked account of the user's own and is
            // neutral for the daily budget, like a confirmed bank deposit.
            guard let toID = uuid(p, "toAccountID"), let account = try context.fetch(FetchDescriptor<Account>()).first(where: { $0.id == toID && live($0) }),
                  account.ownership == "mine", account.tracked else { throw MoneyCommandError.invalidReference }
            let row = MoneyTransaction(); row.id = id; row.kind = "income"; row.source = "manual"; row.method = account.kind == "cash" ? "cash" : "transfer"
            row.amountMinor = MoneyCommandPayload.integer(p["amountMinor"]) ?? 0; row.currency = FX.normalizedCode(account.currency); row.toAccountID = toID
            row.homeCurrency = FX.normalizedCode(try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR")
            row.merchant = optionalText(p, "merchant").flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            row.rateAtTime = optionalText(p, "rateAtTime"); row.rateSource = row.rateAtTime == nil ? nil : "manual"
            row.showInDiary = false
            try stampDay(row, at: MoneyCommandPayload.date(p["eventAt"]) ?? issuedAt, context: context, now: now)
            row.reviewState = "needsLook"; row.createdAt = now; context.insert(row)
            try confirm(row, payload: [:], commandID: id, context: context, now: now, writer: writer)
        case "money.editTransaction":
            try editTransaction(p, context: context, now: now, writer: writer)
        case "money.saveCategory":
            let name = text(p, "name").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 30 else { throw MoneyCommandError.invalidReference }
            let categories = try context.fetch(FetchDescriptor<MadarData.Category>()).filter { live($0) }
            func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == .orderedSame }
            if let editID = uuid(p, "id") {
                guard let row = categories.first(where: { $0.id == editID }) else { throw MoneyCommandError.missingRow }
                guard !categories.contains(where: { $0.id != editID && same($0.name.trimmingCharacters(in: .whitespacesAndNewlines), name) }) else { throw MoneyCommandError.invalidReference }
                if row.name != name { row.name = name; try touch(row, now, writer) }
            } else {
                guard !categories.contains(where: { same($0.name.trimmingCharacters(in: .whitespacesAndNewlines), name) }) else { throw MoneyCommandError.invalidReference }
                let row = MadarData.Category(); row.id = id; row.name = name; row.order = (categories.map(\.order).max() ?? -1) + 1; row.createdAt = now
                context.insert(row); try touch(row, now, writer)
            }
        case "money.removeCategory":
            // softRestrict: a category a recorded movement carries stays (it can be renamed); drafts only lose the suggestion.
            // Its limit and merchant rules go with it, in the same undo.
            guard let categoryID = uuid(p, "id"),
                  let row = try context.fetch(FetchDescriptor<MadarData.Category>()).first(where: { $0.id == categoryID && live($0) }) else { throw MoneyCommandError.missingRow }
            let carrying = try transactions(context).filter { $0.categoryID == categoryID }
            guard !carrying.contains(where: { $0.reviewState == "ok" }) else { throw MoneyCommandError.invalidReference }
            for draft in carrying { draft.categoryID = nil; draft.categorySource = nil; try touch(draft, now, writer) }
            for limit in try context.fetch(FetchDescriptor<CategoryLimit>()) where limit.categoryID == categoryID && live(limit) { try touch(limit, now, writer, deleting: true) }
            for rule in try context.fetch(FetchDescriptor<MerchantRule>()) where rule.categoryID == categoryID && live(rule) { try touch(rule, now, writer, deleting: true) }
            try touch(row, now, writer, deleting: true)
        default: throw MoneyCommandError.invalidReference
        }
        try rebuildEnvelopes(context, now, writer)
        let touched = try touchedRecords(context), old = touched.before
        let changed = touched.after.filter { old[recordKey($0)] != $0 }
        let before = changed.compactMap { old[recordKey($0)] }
        guard !changed.isEmpty else { return .init(inverse: nil, duplicate: true) }
        try RecordValidator.validate(changed)
        return .init(inverse: name == "money.accruePlans" ? nil : try JSONEncoder().encode(MoneyInverse(before: before, after: changed, reserveGoalID: name == "money.setReserveGoal" ? changed.first(where: { $0.model == "Envelope" && $0.fields["role"]?.string == "reserve" })?.id : nil)), duplicate: false)
    }

    private static func saveAccount(_ p: [String: MadarCore.JSONValue], _ context: ModelContext, _ now: Date, _ writer: String) throws {
        guard let id = uuid(p, "id"), let amount = MoneyCommandPayload.integer(p["balanceMinor"]),
              var at = MoneyCommandPayload.date(p["balanceAt"]), at <= now else { throw MoneyCommandError.invalidAmount }
        try currency(text(p, "currency"))
        let existing = try context.fetch(FetchDescriptor<Account>()).first { $0.id == id }
        guard existing == nil || live(existing!) else { throw MoneyCommandError.invalidReference }
        let row = existing ?? Account()
        if let last4 = optionalText(p, "last4"), !last4.isEmpty, !fourDigits(last4) { throw MoneyCommandError.invalidReference }
        // M5-V19: one bank cannot hold two live accounts with the same last 4 (intake needs exactly one match).
        if try MoneyAccountRules.duplicateLast4(optionalText(p, "last4"), bank: text(p, "bank"), excluding: id, in: context) { throw MoneyCommandError.invalidReference }
        // The initial checkpoint is immutable once movements refer to it; reconciliation owns later corrections.
        // M5-V19: the kind too (a cash wallet's purchases are read differently). The stored instant is kept: an ISO
        // string cannot carry its sub-second part back.
        let fixedCheckpoint = try existing != nil && MoneyAccountRules.hasMovements(id, in: context)
        let originalAt = row.balanceAt
        let establishing = originalAt == nil && p["establishBalance"] == .bool(true)
        if fixedCheckpoint {
            guard FX.sameCurrency(row.currency, text(p, "currency")), (establishing || row.balanceMinor == amount),
                  row.kind == text(p, "kind"), row.ownership == text(p, "ownership"), row.tracked == (p["tracked"] != .bool(false)) else { throw MoneyCommandError.invalidReference }
            if let stored = row.balanceAt {
                guard abs(stored.timeIntervalSince(at)) < 1 else { throw MoneyCommandError.invalidReference }
                at = stored
            }
        }
        row.id = id; row.name = text(p, "name"); row.bank = text(p, "bank"); row.kind = text(p, "kind"); row.ownership = text(p, "ownership")
        row.currency = FX.normalizedCode(text(p, "currency")); row.balanceMinor = amount; row.balanceAt = fixedCheckpoint && !establishing ? originalAt : at; row.last4 = optionalText(p, "last4")
        row.senderIDs = strings(p["senderIDs"]); row.tracked = p["tracked"] != .bool(false); row.zakatInclude = p["zakatInclude"] != .bool(false)
        if existing == nil { row.createdAt = now; context.insert(row) }; try touch(row, now, writer)
    }
    private static func saveCard(_ p: [String: MadarCore.JSONValue], _ context: ModelContext, _ now: Date, _ writer: String) throws {
        guard let id = uuid(p, "id"), fourDigits(text(p, "last4")) else { throw MoneyCommandError.invalidReference }
        let kind = text(p, "kind"), accountID = uuid(p, "accountID")
        if kind != "credit" && accountID == nil { throw MoneyCommandError.ambiguousAccount }
        if let accountID { _ = try account(accountID, context) }
        let cards = try context.fetch(FetchDescriptor<Card>())
        guard !cards.contains(where: { $0.id != id && live($0) && $0.last4 == text(p, "last4") && BankDedupe.normalize($0.bank) == BankDedupe.normalize(text(p, "bank")) }) else { throw MoneyCommandError.invalidReference }
        let existing = cards.first { $0.id == id }; guard existing == nil || live(existing!) else { throw MoneyCommandError.invalidReference }
        let row = existing ?? Card()
        if existing != nil, try transactions(context).contains(where: { $0.cardID == id && $0.reviewState == "ok" }) {
            guard row.kind == kind && row.accountID == accountID else { throw MoneyCommandError.invalidReference }
        }
        row.id = id; row.name = text(p, "name"); row.bank = text(p, "bank"); row.last4 = text(p, "last4"); row.kind = kind
        row.accountID = accountID; row.aliases = strings(p["aliases"])
        if existing == nil { row.createdAt = now; context.insert(row) }; try touch(row, now, writer)
    }

    /// M5-V15 / F03 «المحضر»: one Reconciliation per line. expected is the book at the line's time (the same
    /// `accountBalance` / `cardDebts` the basis reads), re-checked against what the screen showed; a stale line rejects
    /// the whole command. A named difference writes one adjustment movement — budget-neutral, or «مصروف لم يُسجَّل»
    /// charged to today's «يومك» — and no name leaves it open. Undo tombstones the movement and the record together.
    private static func reconcile(_ p: [String: MadarCore.JSONValue], command: UUID, context: ModelContext, now: Date, writer: String) throws {
        guard case .array(let rows) = p["rows"] else { throw MoneyCommandError.invalidReference }
        let repo = MoneyRepository(context: context)
        let home = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
        let basis = try repo.basis(at: now), available = try repo.cycle(at: now)?.headline.availableNowMinor
        let other = try context.fetch(FetchDescriptor<MadarData.Category>()).first { live($0) && $0.name == "أخرى" }
        for (index, value) in rows.enumerated() {
            guard case .object(let r) = value, let observed = MoneyCommandPayload.integer(r["observedMinor"]), observed >= 0,
                  let shown = MoneyCommandPayload.integer(r["expectedMinor"]) else { throw MoneyCommandError.invalidAmount }
            let at = MoneyCommandPayload.date(r["at"]) ?? now
            guard at <= now else { throw MoneyCommandError.invalidReference }
            let name: ReconcileName?
            if let raw = optionalText(r, "name") { guard let parsed = ReconcileName(rawValue: raw) else { throw MoneyCommandError.invalidReference }; name = parsed } else { name = nil }
            let line: ReconcileLine, accountID = uuid(r, "accountID"), cardID = uuid(r, "cardID"), obligationID = uuid(r, "obligationID")
            if let accountID {
                let owned = try account(accountID, context)
                guard owned.ownership == "mine", owned.tracked, FX.sameCurrency(owned.currency, home) else { throw MoneyCommandError.invalidReference }
                line = .init(side: .account, expectedMinor: try repo.accountBalance(owned, at: at), observedMinor: observed)
            } else if let cardID, let debt = try repo.cardDebts(at: at).first(where: { $0.cardID == cardID }) {
                line = .init(side: .creditCard, expectedMinor: debt.totalMinor, observedMinor: observed)
            } else if let obligationID {
                let obligations = try context.fetch(FetchDescriptor<Obligation>())
                let prayer = try PrayerRepository(context: context)
                let timeZone = prayer.place(at: now).timeZone
                guard let obligation = obligations.first(where: { live($0) && $0.id == obligationID && $0.kind == "installment" && FX.sameCurrency($0.currency, home) }),
                      GregorianDay.containing(at, in: timeZone) == GregorianDay.containing(now, in: timeZone) else {
                    throw MoneyCommandError.invalidReference
                }
                let items = try context.fetch(FetchDescriptor<InstallmentItem>()).filter { live($0) && $0.obligationID == obligation.id }
                let paid = items.reduce(0) { $0 + max(0, min($1.amountMinor, $1.paidMinor)) }
                line = .init(side: .installment, expectedMinor: max(0, obligation.totalMinor - paid), observedMinor: observed)
            } else { throw MoneyCommandError.invalidReference }
            // The screen showed another book (a movement arrived meanwhile): nothing is written.
            guard line.expectedMinor == shown else { throw MoneyCommandError.invalidAmount }
            guard let resolution = ReconcileEngine.resolution(name, for: line) else { throw MoneyCommandError.invalidReference }
            let record = Reconciliation(); record.id = StableIdentity.uuid(for: "Reconciliation:\(command):\(index)")
            record.accountID = accountID; record.cardID = cardID; record.obligationID = obligationID; record.at = at
            record.expectedMinor = line.expectedMinor; record.observedMinor = observed; record.deltaMinor = line.deltaMinor
            record.resolution = resolution; record.note = name == .bankFee ? "رسوم بنكية" : nil
            var snapshot: [String: Any] = ["v": 1, "balanceMinor": line.expectedMinor, "inAccountMinor": basis.inAccountMinor, "netMinor": basis.netMinor]
            if let available { snapshot["availableNowMinor"] = available }
            record.beforeJSON = try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
            record.createdAt = now; context.insert(record)
            if let effect = ReconcileEngine.effect(line, resolution: resolution) {
                let row = MoneyTransaction(); row.id = StableIdentity.uuid(for: "MoneyTransaction:reconcile:\(record.id)")
                row.kind = "adjustment"; row.source = "manual"; row.method = cardID == nil ? "transfer" : "card"
                row.amountMinor = abs(line.deltaMinor); row.homeAmountMinor = row.amountMinor; row.currency = home; row.homeCurrency = home
                if let accountID { if line.deltaMinor < 0 { row.fromAccountID = accountID } else { row.toAccountID = accountID } }
                row.cardID = cardID
                row.merchant = name == .missedSpend ? "مصاريف فاتتني" : name == .bankFee ? "رسوم بنكية" : "تسوية مطابقة"
                row.categoryID = resolution == "unrecordedSpend" ? other?.id : nil
                try stampDay(row, at: now, context: context, now: now)
                let cycleID = try MoneyCycleMembership(context: context).cycleID(for: row.dayKey)
                row.cycleID = cycleID; row.reviewState = "ok"; row.showInDiary = false; row.createdAt = now
                context.insert(row); try touch(row, now, writer)
                record.adjustmentTransactionID = row.id
                if effect.budgetChargeMinor > 0 {
                    try writeAllocations(try AllocationEngine.spend(transactionID: row.id.uuidString, homeAmountMinor: effect.budgetChargeMinor, cycleID: cycleID?.uuidString),
                                         context: context, now: now, writer: writer)
                }
            }
            try touch(record, now, writer)
        }
    }

    private static func ingest(_ raw: [[String: MadarCore.JSONValue]], batch: UUID?, command: UUID, issuedAt: Date,
                               context: ModelContext, now: Date, writer: String) throws {
        let all = try context.fetch(FetchDescriptor<BankMessage>()).filter { $0.mergedInto == nil }
        let prayer = try PrayerRepository(context: context)
        let homeCurrency = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
        let trackedWallets = try context.fetch(FetchDescriptor<Account>()).filter {
            live($0) && $0.ownership == "mine" && $0.tracked && ["wallet", "savings"].contains($0.kind)
        }.flatMap { [$0.name, $0.bank] }
        let lookups = try BankLookups(context)
        let items = raw.filter { !BankIntake.shouldDiscard(text($0, "text")) }.map { p in
            let stated = MoneyCommandPayload.date(p["receivedAt"]), at = stated ?? issuedAt
            // D5: the arrival time is known when the producer stated it, or for a single live intake (the shortcut runs on arrival).
            // A pasted batch without a stated time knows only when it was pasted.
            // Hidden problem 2: the bank prints its own clock (Riyadh), never the traveller's city clock; reading it in a western
            // trip city put the time hours into the future and `stampDay` refused the message. A time that still lands after the
            // arrival is the arrival time instead of a rejection.
            var parsed = BankMessageParser.parse(text(p, "text"), timeZone: TimeZone(identifier: "Asia/Riyadh") ?? prayer.place(at: at).timeZone, homeCurrency: homeCurrency,
                receivedAt: at, sender: text(p, "sender"), trackedWallets: trackedWallets, arrivalKnown: stated != nil || batch == nil,
                accountCurrency: { lookups.balanceAccount(MoneyParsedFields($0), sender: text(p, "sender"))?.currency })
            if let printed = parsed.eventAt, printed > max(at, now).addingTimeInterval(300) { parsed.eventAt = at }
            return (p, at, parsed, BankDedupe.fingerprint(sender: text(p, "sender"), text: text(p, "text")))
        }
        let existing = all.map { message -> BankDedupe.Stored in
            let parsedAt = message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0).eventAt }
            return .init(key: .init(fingerprint: message.fingerprint, occurrence: message.occurrence), at: parsedAt ?? message.receivedAt)
        }
        let placements = batch == nil ? items.map { BankDedupe.live($0.3, at: $0.2.eventAt ?? $0.1, existing: existing) }
            : BankDedupe.bulk(items.map { .init(fingerprint: $0.3, hasOwnTime: $0.2.eventAt != nil, at: $0.2.eventAt ?? $0.1) }, existing: existing)
        let learningThreshold = Int(try SettingsStore(context: context).value(for: "mal.merchantLearnAfter").number ?? 3)
        let learningSamples = try transactions(context).map { row in
            MerchantCategoryLearning.Sample(transactionID: row.id, merchant: row.merchant ?? row.counterparty,
                categoryID: row.categoryID, categorySource: row.categorySource, kind: row.kind,
                reviewState: row.reviewState, isDeleted: row.deletedAt != nil, isMerged: row.mergedInto != nil, eventAt: row.eventAt)
        }
        let liveCategoryIDs = Set(try context.fetch(FetchDescriptor<MadarData.Category>()).filter { live($0) }.map(\.id))
        let learningIndex = MerchantCategoryLearning.makeIndex(samples: learningSamples, liveCategoryIDs: liveCategoryIDs)
        // Review 02 ٨: automatic recording is its own consent (default on), never inferred from the suggestion setting; a stored 0
        // (suggestions off) is an earlier opt-out and keeps it off too. Only a live message is recorded; a pasted batch stays for review.
        let autoRecordSetting = try SettingsStore(context: context).value(for: "mal.merchantAutoRecord")
        let autoRecord = batch == nil && learningThreshold > 0 && autoRecordSetting != .bool(false)
        let streaks = autoRecord ? MerchantCategoryLearning.makeStreakIndex(samples: learningSamples, liveCategoryIDs: liveCategoryIDs) : .empty
        let ruleIndex = MerchantRuleIndex(rules: try context.fetch(FetchDescriptor<MerchantRule>()).filter { live($0) })
        for (index, pair) in zip(items, placements).enumerated() {
            let (input, placement) = pair, (p, received, parsed, fingerprint) = input
            let occurrence: Int, possibleDuplicate: Bool
            switch placement {
            case .alreadyThere: continue
            case .insert(let n, let possible): occurrence = n; possibleDuplicate = possible
            case .mayExist(let n): occurrence = n; possibleDuplicate = true
            }
            let message = BankMessage(); message.id = StableIdentity.uuid(for: "BankMessage:\(command):\(index)")
            message.sender = text(p, "sender"); message.text = text(p, "text"); message.normalizedText = BankDedupe.normalize(message.text)
            message.receivedAt = received; message.receivedAtSource = parsed.eventAt != nil ? "parsedFromText" : batch != nil ? "batch" : "device"
            message.channel = batch == nil ? "shortcut" : "bulk"; message.importBatchID = batch; message.kind = parsed.kind.rawValue
            message.fingerprint = fingerprint; message.occurrence = occurrence; message.parseVersion = BankMessageParser.version
            message.parsedJSON = try JSONEncoder().encode(MoneyParsedFields(parsed)); message.createdAt = now
            message.status = parsed.kind == .declined ? "ignored" : possibleDuplicate ? "possibleDuplicate" : "needsLook"
            context.insert(message); try touch(message, now, writer)
            let fields = MoneyParsedFields(parsed), printedAt = parsed.eventAt ?? received
            if parsed.kind != .marketing { try recordReadings(fields, sender: message.sender, messageID: message.id, at: printedAt, lookups: lookups, context: context, now: now, writer: writer) }
            if parsed.kind == .marketing, try recordDue(fields, sender: message.sender, messageID: message.id, normalizedText: message.normalizedText, at: printedAt, lookups: lookups, context: context, now: now, writer: writer) {
                message.status = "ok"; try touch(message, now, writer); continue
            }
            // A card statement is also an upcoming due (statement amount, due date); the message itself stays in review for `money.applyStatement`.
            if parsed.kind == .statement { _ = try recordDue(fields, sender: message.sender, messageID: message.id, normalizedText: message.normalizedText, at: printedAt, lookups: lookups, context: context, now: now, writer: writer) }
            guard parsed.kind != .declined && parsed.kind != .unknown && parsed.kind != .statement,
                  let amount = parsed.amountMinor, amount > 0, amount <= 9_007_199_254_740_991, let code = parsed.currency else { continue }
            let row = MoneyTransaction(); row.id = StableIdentity.uuid(for: "BankMovement:\(message.id)")
            row.messageID = message.id; row.amountMinor = amount; row.currency = FX.normalizedCode(code); row.source = "bank"
            row.homeCurrency = FX.normalizedCode(try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR")
            row.homeAmountMinor = FX.sameCurrency(code, row.homeCurrency) ? amount : 0
            row.kind = transactionKind(parsed.kind); row.merchant = parsed.merchant; row.counterparty = parsed.counterparty
            row.reviewState = possibleDuplicate ? "possibleDuplicate" : "needsLook"; row.createdAt = now
            try stampDay(row, at: parsed.eventAt ?? received, context: context, now: now)
            try identify(row, parsed: MoneyParsedFields(parsed), sender: message.sender, context: context, lookups: lookups)
            if parsed.statedHomeIsFinal, let stated = parsed.statedHomeMinor, stated > 0 {
                row.homeAmountMinor = stated; row.rateSource = "message"
                // Hidden problem 8: in the home currency the printed total (price plus fee) is what the bank took, so the account
                // deducts the same total the budget charges; the fee itself stays readable from the message.
                if FX.sameCurrency(row.currency, row.homeCurrency) { row.amountMinor = stated }
                if !FX.sameCurrency(row.currency, row.homeCurrency) {
                    row.rateAtTime = try FX.impliedRate(amountMinor: row.amountMinor, currency: row.currency, homeMinor: stated, home: row.homeCurrency)
                }
            } else if !FX.sameCurrency(row.currency, row.homeCurrency), let trip = try MoneyRepository(context: context).trip(at: row.eventAt), trip.currency.map({ FX.sameCurrency($0, row.currency) }) == true, let rate = trip.fxRateToHome {
                row.rateAtTime = rate; row.rateSource = "trip"
                row.homeAmountMinor = try FX.homeAmount(amountMinor: row.amountMinor, currency: row.currency, rate: rate, home: row.homeCurrency)
            } else if !FX.sameCurrency(row.currency, row.homeCurrency), let rate = try MoneyRepository(context: context).enteredRate(for: row.currency, at: row.eventAt, home: row.homeCurrency)
                        ?? MoneyRepository(context: context).enteredRate(for: row.currency, at: now, home: row.homeCurrency) {
                row.rateAtTime = rate; row.rateSource = "manual"
                row.homeAmountMinor = try FX.homeAmount(amountMinor: row.amountMinor, currency: row.currency, rate: rate, home: row.homeCurrency)
            }
            // Historical category rules stay stored but never force the next purchase into that category.
            // Budget exclusion remains independent; a unique learned category is only a changeable draft suggestion.
            if let rule = ruleIndex.rule(for: row.merchant ?? row.counterparty) {
                if rule.ignore { row.ignoredFromBudget = true }
            }
            if row.kind == "refund" { try linkRefund(row, context: context) }
            if row.kind == "expense", !row.ignoredFromBudget,
               let merchant = row.merchant ?? row.counterparty,
               let suggestion = learningIndex.result(for: merchant, threshold: learningThreshold).suggestedCategoryID {
                row.categoryID = suggestion
                row.categorySource = "learned"
            }
            let accounts = try context.fetch(FetchDescriptor<Account>())
            let referenced = row.fromAccountID ?? row.toAccountID
            if let owner = accounts.first(where: { $0.id == referenced }), owner.ownership == "notMine" {
                message.status = "ignored"; try touch(message, now, writer); continue
            }
            context.insert(row); try touch(row, now, writer)
            try flagNearDuplicate(row, message: message, context: context, now: now, writer: writer)
            if autoRecord { try recordAutomatically(row, message: message, streaks: streaks, command: command, context: context, now: now, writer: writer) }
        }
        try pairTransfers(context: context, now: now, writer: writer)
        try closeDues(context: context, now: now, writer: writer)
    }

    /// Review 02 ٨: after three consecutive identical manual choices for the merchant, a clear purchase message is recorded with that
    /// category and `categorySource = "auto"` («تلقائي» in the log), with no question or notification. Clear means what the inbox's
    /// «اعتمد الواضح» means: an expense in the home currency, not a possible duplicate, its figures matching the message, outside a trip
    /// and the budget exclusion, and below the big-expense threshold (no known threshold, no automatic record). Anything the confirmation
    /// refuses leaves the draft exactly as the intake made it; the intake itself never fails because of this step. Past rows are untouched.
    private static func recordAutomatically(_ row: MoneyTransaction, message: BankMessage, streaks: MerchantCategoryLearning.StreakIndex,
                                            command: UUID, context: ModelContext, now: Date, writer: String) throws {
        guard row.kind == "expense", row.source == "bank", row.reviewState == "needsLook", message.status == "needsLook",
              FX.sameCurrency(row.currency, row.homeCurrency), row.tripID == nil, !row.ignoredFromBudget, row.relatedTransactionID == nil,
              row.amountMinor > 0, row.homeAmountMinor == row.amountMinor,
              let merchant = row.merchant ?? row.counterparty,
              let category = streaks.autoCategory(for: merchant, before: row.eventAt) else { return }
        // A hand-logged purchase of the same amount near the same time (any payment) may be this one: it waits for the owner.
        let amount = row.amountMinor, lower = row.eventAt.addingTimeInterval(-BankDedupe.nearDuplicateWindow)
        let upper = row.eventAt.addingTimeInterval(BankDedupe.nearDuplicateWindow)
        if try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.amountMinor == amount && $0.eventAt >= lower && $0.eventAt <= upper }))
            .contains(where: { $0.id != row.id && live($0) && $0.messageID == nil && $0.source == "manual" && FX.sameCurrency($0.currency, row.currency) }) { return }
        let settings = try SettingsStore(context: context)
        let rule: ExpenseThreshold.Rule
        switch try settings.value(for: "mal.bigExpenseRule").string {
        case "salaryPercent": rule = .salaryPercent(basisPoints: Int(try settings.value(for: "mal.bigExpenseSalaryBp").number ?? 0))
        case "amount": rule = .amount(Int(try settings.value(for: "mal.bigExpenseMinor").number ?? 0))
        default: rule = .dailies(Int(try settings.value(for: "mal.bigExpenseDays").number ?? 0))
        }
        let cycle = try MoneyRepository(context: context).cycle(at: now)
        guard let big = ExpenseThreshold.amount(rule, dailyMinor: cycle?.headline.todayAllowanceMinor, salaryMinor: cycle?.incomeMinor),
              big > 0, row.homeAmountMinor < big else { return }
        let kept = (row.categoryID, row.categorySource, row.fromAccountID, row.toAccountID, row.method, row.homeAmountMinor,
                    row.rateAtTime, row.rateSource, row.cycleID, row.reviewState, message.status)
        row.categoryID = category; row.categorySource = "auto"
        do { try confirm(row, payload: [:], commandID: command, context: context, now: now, writer: writer) }
        catch {
            (row.categoryID, row.categorySource, row.fromAccountID, row.toAccountID, row.method, row.homeAmountMinor,
             row.rateAtTime, row.rateSource, row.cycleID, row.reviewState, message.status) = kept
            // The movement is new in this command, so any allocation for it was written by the refused confirmation.
            let rowID: UUID? = row.id
            for allocation in try context.fetch(FetchDescriptor<Allocation>(predicate: #Predicate { $0.transactionID == rowID })) { context.delete(allocation) }
        }
    }

    // MARK: Bank readings, upcoming dues (owner, 11 Nov 2026)

    /// The last printed balance of a tracked account and the last available limit of a card, each only replaced by a later message.
    private static func recordReadings(_ fields: MoneyParsedFields, sender: String, messageID: UUID, at: Date, lookups: BankLookups, context: ModelContext, now: Date, writer: String) throws {
        guard fields.balanceMinor != nil || fields.availableLimitMinor != nil else { return }
        let subject = resolve(parsed: fields, sender: sender, accounts: lookups.accounts, cards: lookups.cards, extra: lookups.extra)
        func row(account: UUID?, card: UUID?) -> BankReading {
            let id = StableIdentity.uuid(for: "BankReading:" + (card.map { "card:" + $0.uuidString } ?? "account:" + (account?.uuidString ?? "")))
            if let old = lookups.readings[id] { return old }
            let new = BankReading(); new.id = id; new.accountID = account; new.cardID = card; new.createdAt = now; context.insert(new)
            lookups.readings[id] = new; return new
        }
        if let balance = fields.balanceMinor {
            if let account = lookups.balanceAccount(fields, sender: sender), account.ownership == "mine", account.tracked,
               fields.balanceCurrency == nil || fields.balanceCurrency == account.currency {
                let reading = row(account: account.id, card: nil)
                if BalanceMatching.replaces(storedAt: reading.balanceAt, with: at) {
                    reading.balanceMinor = balance; reading.balanceAt = at; reading.balanceMessageID = messageID; try touch(reading, now, writer)
                }
            }
        }
        if let limit = fields.availableLimitMinor, let card = subject.card {
            let reading = row(account: nil, card: card.id)
            if BalanceMatching.replaces(storedAt: reading.availableLimitAt, with: at) {
                reading.availableLimitMinor = limit; reading.availableLimitAt = at; try touch(reading, now, writer)
            }
        }
    }

    /// A bill-issued notice or a Tamara/Tabby reminder is an upcoming due, never a draft expense. One row per (payee, amount, due day):
    /// a repeated reminder changes nothing; a due the owner dismissed stays dismissed. Returns whether the message was such a notice.
    private static func recordDue(_ fields: MoneyParsedFields, sender: String, messageID: UUID, normalizedText: String, at: Date, lookups: BankLookups, context: ModelContext, now: Date, writer: String) throws -> Bool {
        guard let amount = fields.statementDueMinor, amount > 0, amount <= 9_007_199_254_740_991, let currency = fields.currency else { return false }
        var payee = [fields.provider, fields.biller, sender].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        // Two cards of one bank with the same figures stay two dues: the statement's payee carries the card tail.
        if fields.messageKind == .statement, let tail = fields.last4, !payee.isEmpty { payee += " " + tail }
        guard !payee.isEmpty else { return false }
        let zone = try PrayerRepository(context: context).place(at: at).timeZone
        let dayKey = fields.dueDate.map { GregorianDay.containing($0, in: zone).description }
        let id = StableIdentity.uuid(for: UpcomingDues.naturalKey(payee: payee, amountMinor: amount, currency: currency, dueDayKey: dayKey,
                                                                    instalmentNumber: fields.instalmentNumber))
        if lookups.dueIDs.contains(id) { return true }
        // An undated due (D5) whose announcing text is already stored under another key (dated before D5, from another sender, or
        // without the instalment number) is the same due, live or dismissed: never a second row.
        if dayKey == nil, !normalizedText.isEmpty {
            let normalizedPayee = BankDedupe.normalize(payee)
            let same = try context.fetch(FetchDescriptor<UpcomingDue>(predicate: #Predicate { $0.amountMinor == amount && $0.currency == currency && $0.mergedInto == nil }))
                .filter { BankDedupe.normalize($0.payee) == normalizedPayee }
            let sources = same.compactMap(\.sourceMessageID)
            if !sources.isEmpty, try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { sources.contains($0.id) && $0.normalizedText == normalizedText })).isEmpty == false {
                return true
            }
        }
        let due = UpcomingDue(); due.id = id; due.payee = payee; due.kind = fields.provider != nil ? "bnpl" : "bill"
        due.amountMinor = amount; due.currency = currency; due.dueAt = fields.dueDate; due.sourceMessageID = messageID; due.createdAt = now
        context.insert(due); lookups.dueIDs.insert(id); try touch(due, now, writer)
        // The announcement may arrive after the payment (a bulk paste): the closing pass runs after every row of the command exists.
        return true
    }

    /// Closes an open due when a later payment to the same payee for the same amount exists. A closed due whose payment is no longer live
    /// is open again (read side), so it can be closed by the next matching payment.
    private static func closeDues(context: ModelContext, now: Date, writer: String) throws {
        let dues = try context.fetch(FetchDescriptor<UpcomingDue>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
        guard !dues.isEmpty else { return }
        let payments = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && ($0.kind == "billPayment" || $0.kind == "repayment" || $0.kind == "cardPayment") }))
        let liveIDs = Set(payments.map(\.id))
        // A closing link to a payment of another kind (it was deleted or changed) no longer counts.
        let linked = Set(dues.compactMap(\.closedByTransactionID)).subtracting(liveIDs)
        let stillLive = linked.isEmpty ? [] : Set(try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil })).map(\.id).filter(linked.contains))
        let open = dues.filter { $0.closedByTransactionID.map { !liveIDs.contains($0) && !stillLive.contains($0) } ?? true }
        // Dec 2026: a payment that already closes a due is spent. Without this, running the pass again let the same payment
        // close a second identical due (same payee, amount and currency, another date).
        // A due the owner dismissed after it was closed still holds its payment: only a payment no due uses is free to close another.
        let dismissed = try context.fetch(FetchDescriptor<UpcomingDue>(predicate: #Predicate { $0.deletedAt != nil && $0.mergedInto == nil && $0.closedByTransactionID != nil }))
        let spent = Set(dues.filter { due in !open.contains { $0.id == due.id } }.compactMap(\.closedByTransactionID) + dismissed.compactMap(\.closedByTransactionID))
        let unspent = payments.filter { !spent.contains($0.id) }
        guard !open.isEmpty, !unspent.isEmpty else { return }
        let messageIDs = Array(Set(unspent.compactMap(\.messageID) + open.compactMap(\.sourceMessageID)))
        let messages = Dictionary(try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && messageIDs.contains($0.id) })).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var states: [UpcomingDues.Payment] = []
        for row in unspent {
            guard let message = row.messageID.flatMap({ messages[$0] }) else { continue }
            let parsed = message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) }
            let names = [parsed?.biller, parsed?.provider, row.merchant, row.counterparty, message.sender].compactMap { $0 }
            states.append(.init(id: row.id.uuidString, payees: names, amountMinor: row.amountMinor, currency: row.currency, at: row.eventAt,
                                isCardPayment: row.kind == "cardPayment", tail: parsed?.last4))
        }
        let dueStates = open.map { due in
            let source = due.sourceMessageID.flatMap { messages[$0] }
            let sourceFields = source?.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) }
            return UpcomingDues.Due(id: due.id.uuidString, payee: due.payee, amountMinor: due.amountMinor, currency: due.currency, dueAt: due.dueAt,
                             announcedAt: sourceFields?.eventAt ?? source?.receivedAt ?? due.createdAt,
                             isStatement: source?.kind == BankMessageKind.statement.rawValue, tail: sourceFields?.last4)
        }
        for closure in UpcomingDues.closures(open: dueStates, payments: states) {
            guard let due = open.first(where: { $0.id.uuidString == closure.due }), let payment = UUID(uuidString: closure.payment) else { continue }
            due.closedByTransactionID = payment; due.closedAt = now; try touch(due, now, writer)
        }
    }

    /// Phase 3: a refund or reversal draft is linked to the one purchase it undoes (same merchant key and card, amount within what is left,
    /// inside the window). Ambiguous or unmatched refunds stay unlinked for the owner to choose; confirm re-validates the link.
    private static func linkRefund(_ row: MoneyTransaction, context: ModelContext) throws {
        guard row.relatedTransactionID == nil, (row.merchant ?? row.counterparty) != nil else { return }
        row.relatedTransactionID = try MoneyRepository(context: context).matchedOriginal(forRefund: row)
    }

    /// One rule per merchant: the pattern is the normalized merchant name (DECISIONS, M5-V07).
    private static func saveRule(merchant: String, category: UUID?, ignore: Bool, context: ModelContext, now: Date, writer: String) throws {
        let pattern = BankDedupe.normalize(merchant), key = MerchantKey.key(merchant)
        guard !pattern.isEmpty, !key.isEmpty, category != nil || ignore else { throw MoneyCommandError.invalidReference }
        // One rule per merchant key: «Starbucks» and «ستاربكس 12» are the same merchant; older rules written with the plain pattern still match.
        let rules = try context.fetch(FetchDescriptor<MerchantRule>()).filter { live($0) && ($0.pattern == pattern || MerchantKey.key($0.pattern) == key) }
        let rule = rules.first ?? { let r = MerchantRule(); r.pattern = pattern; r.createdAt = now; context.insert(r); return r }()
        rule.categoryID = category; rule.ignore = ignore; try touch(rule, now, writer)
        for extra in rules.dropFirst() { try touch(extra, now, writer, deleting: true) }
    }
    static func rule(for merchant: String?, in context: ModelContext) throws -> MerchantRule? {
        guard let merchant, !merchant.isEmpty else { return nil }
        return MerchantRuleIndex(rules: try context.fetch(FetchDescriptor<MerchantRule>()).filter { live($0) }).rule(for: merchant)
    }

    /// F07: a statement message updates its card once. Natural key (card, close day); the close day is
    /// estimated from the message's day. A second message within 5 days with the same amount updates the
    /// same row; a different amount stays in review. An unknown card is never created here.
    private static func applyStatement(_ id: UUID?, context: ModelContext, now: Date, writer: String) throws {
        guard let id, let message = try context.fetch(FetchDescriptor<BankMessage>()).first(where: { $0.id == id && live($0) }),
              message.kind == BankMessageKind.statement.rawValue, ["needsLook", "possibleDuplicate"].contains(message.status),
              let bytes = message.parsedJSON, let parsed = try? JSONDecoder().decode(MoneyParsedFields.self, from: bytes),
              let amount = parsed.statementDueMinor, amount >= 0, let last4 = parsed.last4 else { throw MoneyCommandError.missingRow }
        let cards = try context.fetch(FetchDescriptor<Card>()).filter { live($0) && $0.kind == "credit" }
        guard case .known(let raw) = CardStatements.identify(sender: message.sender, last4: last4, cards: cards.map { .init(id: $0.id.uuidString, bank: $0.bank, last4: $0.last4, aliases: $0.aliases) }),
              let cardID = UUID(uuidString: raw) else { throw MoneyCommandError.invalidReference }
        // Dec 2026: a statement printed in another currency than the card's account is never written as that account's debt.
        // «100 USD» on a SAR card would otherwise become 100.00 SAR owed. It stays in review until the currency matches.
        let card = cards.first { $0.id == cardID }
        let accountCurrency = try card?.accountID.flatMap { accountID in try context.fetch(FetchDescriptor<Account>()).first { $0.id == accountID && live($0) }?.currency }
        let cardCurrency = try accountCurrency ?? SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
        guard let statementCurrency = parsed.currency, statementCurrency == cardCurrency else { throw MoneyCommandError.invalidCurrency }
        let zone = try PrayerRepository(context: context).place(at: message.receivedAt).timeZone
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let close = calendar.startOfDay(for: message.receivedAt)
        let stored = try context.fetch(FetchDescriptor<Statement>()).filter { live($0) && $0.cardID == cardID }.sorted { $0.closeDate < $1.closeDate }
        let row: Statement
        switch CardStatements.place(closeDate: close, statementMinor: amount, existing: stored.map { .init(closeDate: $0.closeDate, statementMinor: $0.statementMinor, estimated: $0.closeDateSource == "estimated") }) {
        case .needsLook: throw MoneyCommandError.invalidAmount
        case .sameStatement(let index): row = stored[index]
        case .new:
            if let same = stored.first(where: { $0.closeDate == close }) { row = same } else {
                row = Statement(); row.id = StableIdentity.uuid(for: "Statement:\(cardID):\(Int(close.timeIntervalSince1970))")
                row.cardID = cardID; row.closeDate = close; row.closeDateSource = "estimated"; row.createdAt = now; context.insert(row)
            }
        }
        row.statementMinor = amount; row.minimumDueMinor = parsed.minimumDueMinor ?? row.minimumDueMinor; row.dueDate = parsed.dueDate ?? row.dueDate
        row.periodStart = stored.last(where: { $0.closeDate < close && $0.id != row.id })?.closeDate ?? row.periodStart
        row.messageID = message.id; try touch(row, now, writer)
        message.status = "ok"; try touch(message, now, writer)
    }

    /// «بطاقة جديدة — لأي حساب تتبع؟»: stores the tail on the chosen account or card, then re-reads the unreviewed drafts that carry it, in the same
    /// command so one undo reverts both. A tail already used by another tracked subject of the same bank is refused (it would stop matching).
    private static func attachTail(_ p: [String: MadarCore.JSONValue], _ context: ModelContext, _ now: Date, _ writer: String) throws {
        let tail = text(p, "tail"), accountID = uuid(p, "accountID"), cardID = uuid(p, "cardID")
        guard fourDigits(tail), (accountID == nil) != (cardID == nil) else { throw MoneyCommandError.invalidReference }
        let lookups = try BankLookups(context)
        let accounts = lookups.accounts, cards = lookups.cards, extra = lookups.extra
        let bank: String, ownLast4: String?, subjectKey: String
        if let accountID {
            guard let account = accounts.first(where: { $0.id == accountID }), account.ownership == "mine" else { throw MoneyCommandError.invalidReference }
            bank = account.bank; ownLast4 = account.last4; subjectKey = "account:" + accountID.uuidString
        } else if let cardID {
            guard let card = cards.first(where: { $0.id == cardID }) else { throw MoneyCommandError.invalidReference }
            bank = card.bank; ownLast4 = card.last4; subjectKey = "card:" + cardID.uuidString
        } else { throw MoneyCommandError.invalidReference }
        guard ownLast4 != tail else { throw MoneyCommandError.invalidReference }
        let clash = accounts.contains { $0.id != accountID && BankMessageIdentity.matches($0.bank, bank) && ($0.last4 == tail || MoneyAccountRules.tails(ofAccount: $0.id, among: extra).contains(tail)) }
            || cards.contains { $0.id != cardID && BankMessageIdentity.matches($0.bank, bank) && ($0.last4 == tail || MoneyAccountRules.tails(ofCard: $0.id, among: extra).contains(tail)) }
        guard !clash else { throw MoneyCommandError.invalidReference }
        let id = StableIdentity.uuid(for: "AccountTail:" + subjectKey + ":" + tail)
        let kind = text(p, "kind")
        if let old = try context.fetch(FetchDescriptor<AccountTail>()).first(where: { $0.id == id }) {
            if live(old) { return }
            var record = try old.record()
            let stamp = StableIdentity.monotonic(now: now, previous: record.date("updatedAt") ?? now)
            try record.set(Optional<Date>.none, for: "deletedAt"); try record.set(stamp, for: "restoredAt"); try record.set(stamp, for: "updatedAt"); try record.set(writer, for: "writerID")
            try old.apply(record); old.kind = kind; old.label = optionalText(p, "label")
            lookups.extra.append(old)
        } else {
            let row = AccountTail(); row.id = id; row.accountID = accountID; row.cardID = cardID; row.tail = tail; row.kind = kind
            row.label = optionalText(p, "label"); row.createdAt = now; context.insert(row); try touch(row, now, writer)
            lookups.extra.append(row)
        }
        let notOK = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.deletedAt == nil && $0.reviewState != "ok" }))
        let pendingRows = notOK.filter { $0.mergedInto == nil && $0.cardID == nil }
        let pendingMessageIDs: [UUID] = pendingRows.compactMap(\.messageID)
        var messages: [UUID: BankMessage] = [:]
        let byID = FetchDescriptor<BankMessage>(predicate: #Predicate { pendingMessageIDs.contains($0.id) })
        for message in try context.fetch(byID) where live(message) { messages[message.id] = message }
        let inQueue = FetchDescriptor<BankMessage>(predicate: #Predicate { $0.status == "needsLook" || $0.status == "possibleDuplicate" || $0.status == "separate" })
        for message in try context.fetch(inQueue) where live(message) { messages[message.id] = message }
        for row in pendingRows where row.reviewState != "ok" && (row.fromAccountID == nil || row.toAccountID == nil) {
            guard let message = row.messageID.flatMap({ messages[$0] }), let bytes = message.parsedJSON,
                  let fields = try? JSONDecoder().decode(MoneyParsedFields.self, from: bytes),
                  [fields.last4, fields.accountLast4, fields.counterpartyAccountLast4].contains(tail) else { continue }
            try identify(row, parsed: fields, sender: message.sender, context: context, lookups: lookups); try touch(row, now, writer)
        }
        for message in messages.values where ["needsLook", "possibleDuplicate", "separate"].contains(message.status) {
            guard let bytes = message.parsedJSON, let fields = try? JSONDecoder().decode(MoneyParsedFields.self, from: bytes),
                  [fields.last4, fields.accountLast4].contains(tail), fields.messageKind != .marketing else { continue }
            try recordReadings(fields, sender: message.sender, messageID: message.id, at: fields.eventAt ?? message.receivedAt, lookups: lookups, context: context, now: now, writer: writer)
        }
        try pairTransfers(context: context, now: now, writer: writer)
    }

    /// The one tracked card, else the one tracked account, a message's tails name. The single definition intake, balance
    /// readings and the unknown-tail question share.
    nonisolated static func resolve(parsed: MoneyParsedFields, sender: String, accounts: [Account], cards: [Card], extra: [AccountTail]) -> (card: Card?, account: Account?) {
        let known = cards.filter { card in
            guard let last4 = parsed.last4, card.last4 == last4 || MoneyAccountRules.tails(ofCard: card.id, among: extra).contains(last4) else { return false }
            return BankMessageIdentity.matches(card.bank, sender) || card.aliases.contains { BankMessageIdentity.matches($0, sender) }
        }
        if known.count == 1, let card = known.first { return (card, nil) }
        func accountMatches(_ tail: String?) -> [Account] {
            accounts.filter { MoneyAccountRules.matches($0, sender: sender, last4: tail, extraTails: MoneyAccountRules.tails(ofAccount: $0.id, among: extra)) }
        }
        let matching = [parsed.accountLast4, parsed.last4].lazy.map(accountMatches).first { $0.count == 1 } ?? []
        return (nil, matching.count == 1 ? matching.first : nil)
    }

    /// Ties a draft to the tracked card/account the message names. Tails are looked up on `last4` and `accountLast4` (the debited or
    /// credited account printed apart from the card), on each account's and card's additional tails, and the other side on
    /// `counterpartyAccountLast4`. A tail that matches more than one tracked subject links nothing. The other side is linked only when
    /// the tail is safe: a printed bank or name that does not match the account never links (a stranger's tail may equal ours), and a
    /// tail with no printed name links only if one owned account has it, and then leaves the draft under review.
    static func identify(_ row: MoneyTransaction, parsed: MoneyParsedFields, sender: String, context: ModelContext, lookups: BankLookups? = nil) throws {
        let kind = parsed.messageKind
        let found = try lookups ?? BankLookups(context)
        let accounts = found.accounts, cards = found.cards, extra = found.extra
        let subject = resolve(parsed: parsed, sender: sender, accounts: accounts, cards: cards, extra: extra)
        if let card = subject.card {
            row.cardID = card.id; row.method = "card"
            if card.kind != "credit" {
                if kind == .refund || kind == .reversal { row.toAccountID = card.accountID }
                else { row.fromAccountID = card.accountID }
            }
        } else if let account = subject.account {
            if [.salary, .income, .transferIn, .refund, .reversal].contains(kind) { row.toAccountID = account.id }
            else { row.fromAccountID = account.id }
            row.method = "transfer"
            if account.ownership == "notMine" { row.reviewState = "needsLook" }
        }
        if kind == .transferOut || kind == .transferIn { row.method = "transfer" }
        if kind == .transferOut || kind == .transferIn {
            func owned(_ account: Account) -> Bool { account.ownership == "mine" && account.tracked }
            let endpoint = parsed.counterparty
            func namedEndpoint(_ account: Account) -> Bool {
                guard let endpoint else { return false }
                return BankMessageIdentity.matches(account.bank, endpoint) || BankMessageIdentity.matches(account.name, endpoint)
            }
            var other: Account?
            if let tail = parsed.counterpartyAccountLast4 {
                let byTail = accounts.filter { owned($0) && $0.id != (row.fromAccountID ?? row.toAccountID)
                    && ($0.last4 == tail || MoneyAccountRules.tails(ofAccount: $0.id, among: extra).contains(tail)) }
                // A stranger's account may print a tail equal to one of ours. With a printed bank or name the candidate must match it (several
                // candidates: the name picks one); with no printed name a single owned account is linked but the draft stays under review.
                if byTail.count > 1 { let named = byTail.filter(namedEndpoint); if named.count == 1 { other = named.first } }
                else if let only = byTail.first {
                    if endpoint == nil { other = only; if row.reviewState == "ok" { row.reviewState = "needsLook" } }
                    else if namedEndpoint(only) { other = only }
                }
            }
            if other == nil, let endpoint {
                let wallets = accounts.filter { owned($0) && ["wallet", "savings"].contains($0.kind)
                    && (BankMessageIdentity.matches($0.bank, endpoint) || BankMessageIdentity.matches($0.name, endpoint)) }
                if wallets.count == 1 { other = wallets.first }
            }
            if let other {
                if kind == .transferOut, other.id != row.fromAccountID { row.toAccountID = other.id }
                if kind == .transferIn, other.id != row.toAccountID { row.fromAccountID = other.id }
            }
        }
        if kind == .billPayment, let biller = parsed.biller {
            let matches = try context.fetch(FetchDescriptor<Obligation>()).filter { live($0) && $0.kind == "bill" && $0.provider == biller }
            if matches.count == 1 { row.obligationID = matches.first?.id }
        }
        if kind == .bnplInstalment, let provider = parsed.provider {
            let matches = try context.fetch(FetchDescriptor<Obligation>()).filter { live($0) && $0.kind == "installment" && $0.provider == provider }
            if matches.count == 1 { row.obligationID = matches.first?.id }
        }
    }
    private static func flagNearDuplicate(_ row: MoneyTransaction, message: BankMessage, context: ModelContext, now: Date, writer: String) throws {
        guard let key = row.cardID ?? row.fromAccountID ?? row.toAccountID else { return }
        let amount = row.amountMinor
        let lower = row.eventAt.addingTimeInterval(-BankDedupe.nearDuplicateWindow)
        let upper = row.eventAt.addingTimeInterval(BankDedupe.nearDuplicateWindow)
        let matches = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.amountMinor == amount && $0.eventAt >= lower && $0.eventAt <= upper
        }))
        let rows = matches.filter { $0.id != row.id && ($0.cardID ?? $0.fromAccountID ?? $0.toAccountID) == key && live($0) }
        guard !rows.isEmpty else { return }
        let messages = try context.fetch(FetchDescriptor<BankMessage>())
        let existing = rows.compactMap { old -> BankDedupe.Movement? in
            // M5-V17: an expense recorded by hand has no message; it still counts, so its bank message waits for a decision.
            let fingerprint = messages.first(where: { $0.id == old.messageID })?.fingerprint ?? (old.messageID == nil && old.source == "manual" && ["expense", "transfer", "withdrawal", "income"].contains(old.kind) ? "manual:" + old.id.uuidString : nil)
            guard let fingerprint else { return nil }
            return .init(accountKey: key.uuidString, amountMinor: old.amountMinor, merchant: old.merchant, at: old.eventAt, fingerprint: fingerprint)
        }
        if BankDedupe.nearDuplicate(.init(accountKey: key.uuidString, amountMinor: row.amountMinor, merchant: row.merchant, at: row.eventAt, fingerprint: message.fingerprint), among: existing) {
            row.reviewState = "possibleDuplicate"; message.status = "possibleDuplicate"; try touch(row, now, writer); try touch(message, now, writer)
        }
    }
    /// An outgoing transfer/top-up of one tracked account and the deposit message of another are one own-accounts transfer: the deposit
    /// row is folded into the outgoing one (`OwnTransferPairing` owns the rule). A confirmed outgoing row takes part only when the
    /// message already named the receiving account, so a confirmed row is never rewritten.
    private static func pairTransfers(context: ModelContext, now: Date, writer: String) throws {
        let all = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && ($0.kind == "transfer" || $0.kind == "income") }))
        guard all.contains(where: { $0.reviewState != "ok" }) else { return }
        let accounts = try context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
        let messageIDs = all.compactMap(\.messageID)
        let messages = Dictionary(try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && messageIDs.contains($0.id) })).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func owned(_ id: UUID?) -> Bool { id == nil || accounts.contains { $0.id == id && $0.ownership == "mine" && $0.tracked } }
        func direction(_ row: MoneyTransaction) -> OwnTransferLeg.Direction? {
            switch row.messageID.flatMap({ messages[$0] }).flatMap({ BankMessageKind(rawValue: $0.kind) }) {
            case .transferOut?: return .out
            case .transferIn?, .income?: return .in
            case .some: return nil
            case nil: return row.fromAccountID != nil && row.toAccountID == nil ? .out : row.toAccountID != nil && row.fromAccountID == nil ? .in : nil
            }
        }
        var legs: [OwnTransferLeg] = []
        for row in all where owned(row.fromAccountID) && owned(row.toAccountID) {
            guard let side = direction(row) else { continue }
            if row.reviewState == "ok" && !(side == .out && row.toAccountID != nil) { continue }
            if side == .out && row.fromAccountID == nil || side == .in && row.toAccountID == nil { continue }
            if side == .in && row.kind == "income" && row.fromAccountID != nil { continue }
            legs.append(.init(id: row.id.uuidString, direction: side, amountMinor: row.amountMinor, currency: row.currency, at: row.eventAt,
                              fromAccountID: row.fromAccountID?.uuidString, toAccountID: row.toAccountID?.uuidString))
        }
        for pair in OwnTransferPairing.pairs(legs) {
            guard let outgoing = all.first(where: { $0.id.uuidString == pair.out }), let incoming = all.first(where: { $0.id.uuidString == pair.in }) else { continue }
            outgoing.kind = "transfer"; outgoing.method = "transfer"
            outgoing.toAccountID = incoming.toAccountID; incoming.mergedInto = outgoing.id
            try touch(outgoing, now, writer); try touch(incoming, now, writer)
        }
    }

    /// «الواضح»: the drafts the real confirmation accepts as read. Each runs in its own unsaved
    /// context that is rolled back, so the UI flag and money.confirmClear share one definition.
    /// M5-V08 «نزل الراتب»: one write closes the open cycle (report once, offset or leftover rows), opens the new cycle
    /// with its frozen policy, moves the salary day's movements into it, funds the plans and confirms the salary.
    private static func confirmSalary(_ p: [String: MadarCore.JSONValue], command: UUID, context: ModelContext, now: Date, writer: String) throws {
        guard let salaryID = uuid(p, "id") else { throw MoneyCommandError.missingRow }
        // Review 02 ٦: no cycle opens on a disputed salary figure.
        try requireAgreement(try transaction(salaryID, context), context: context)
        let override: SalaryRemainder? = switch optionalText(p, "remainderTo") { case "surplus": .surplusThenReserve; case "reserve": .reserve; default: nil }
        var reading = try MoneyRepository(context: context).salaryOpening(salaryID: salaryID, newCycleID: command, remainderOverride: override)
        if let oldID = reading.closingCycleID, let old = try MoneyRepository(context: context).cycle(at: reading.salaryAt.addingTimeInterval(-0.001)), old.id == oldID {
            try accrueDailyPlans(old, through: max(0, MadarCalendarDays.distance(from: old.startDay, to: reading.startDay)), context: context, now: now, writer: writer)
            reading = try MoneyRepository(context: context).salaryOpening(salaryID: salaryID, newCycleID: command, remainderOverride: override)
        }
        let plan = reading.plan
        // With «اسألني», the report asks first; the command never leaves money waiting without a home.
        guard plan.awaitingChoiceMinor == 0, plan.close?.awaitingChoiceMinor ?? 0 == 0 else { throw MoneyCommandError.invalidReference }
        let salary = try transaction(salaryID, context)
        if let oldID = reading.closingCycleID, let old = try context.fetch(FetchDescriptor<Cycle>()).first(where: { $0.id == oldID && live($0) }), let close = plan.close {
            guard old.closedAt == nil, old.closedReportJSON == nil else { throw MoneyCommandError.alreadyConfirmed }
            old.end = salary.eventAt; old.closedAt = now; old.reportVersion = 1
            old.closedReportJSON = try JSONEncoder().encode(SalaryCloseReport(start: old.start, end: salary.eventAt, carriedMinor: reading.input.closing?.availableNowMinor ?? 0,
                offsetMinor: close.offsetMinor, carryMinor: close.carryMinor, toSurplusMinor: close.toSurplusMinor, toReserveMinor: close.toReserveMinor, nextIncomeMinor: reading.salaryMinor))
            try touch(old, now, writer)
        }
        let zone = try PrayerRepository(context: context).place(at: salary.eventAt).timeZone
        let cycle = Cycle(); cycle.id = command; cycle.start = salary.eventAt; cycle.expectedEnd = reading.endDay.date(in: zone)
        cycle.salaryTransactionID = salaryID; cycle.incomeMinor = reading.salaryMinor; cycle.carryAdjustMinor = plan.carryMinor
        let policy = CyclePolicy(); policy.id = StableIdentity.uuid(for: "CyclePolicy:\(command):\(reading.startDay)")
        policy.cycleID = command; policy.effectiveFromDayKey = reading.startDay.description
        policy.dailyRateMinor = plan.rate.dailyRateMinor; policy.lastDayRemainderMinor = plan.rate.lastDayRemainderMinor
        switch reading.input.allowance {
        case .fixed(let amount): cycle.mode = "fixed"; cycle.dailyAllowanceMinor = amount; policy.mode = "fixed"; policy.allowanceMinor = amount
        case .percent(let bp, _): cycle.mode = "percent"; cycle.percentBp = bp; policy.mode = "percent"; policy.percentBp = bp
        }
        cycle.createdAt = now; policy.createdAt = now
        context.insert(cycle); context.insert(policy); try touch(cycle, now, writer); try touch(policy, now, writer)
        let membership = try MoneyCycleMembership(context: context)
        let movements = try transactions(context).filter { $0.reviewState == "ok" }
        let movedIDs = Set(movements.filter { $0.kind != "refund" && $0.cycleID != command && $0.dayKey >= policy.effectiveFromDayKey
            && membership.cycleID(for: $0.dayKey) == command }.map(\.id))
        let moved = movements.filter { movedIDs.contains($0.id) || ($0.kind == "refund" && $0.relatedTransactionID.map(movedIDs.contains) == true) }
        if !moved.isEmpty {
            let allocations = try context.fetch(FetchDescriptor<Allocation>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
            let byMovement = Dictionary(grouping: allocations, by: \.transactionID)
            for row in moved {
                row.cycleID = command; try touch(row, now, writer)
                for allocation in byMovement[row.id] ?? [] {
                    allocation.cycleID = command; try touch(allocation, now, writer)
                }
            }
        }
        try writeAllocations(plan.rows, context: context, now: now, writer: writer)
        salary.kind = "salary"; salary.homeAmountMinor = reading.salaryMinor; salary.cycleID = command; salary.reviewState = "ok"; try touch(salary, now, writer)
        for message in try messages(for: salary, context) { message.status = "ok"; try touch(message, now, writer) }
    }
    public static func confirmableAsRead(_ ids: [UUID], container: ModelContainer, now: Date) -> Set<UUID> {
        Set(ids.filter { id in
            let context = ModelContext(container); context.autosaveEnabled = false
            defer { context.rollback() }
            guard let row = try? transaction(id, context), row.reviewState == "needsLook" else { return false }
            return (try? confirm(row, payload: [:], commandID: UUID(), context: context, now: now, writer: "dryRun")) != nil
        })
    }
    /// Review 02 ٦: every confirming path (one row, «اعتمد الواضح», a big expense, a salary, the dry run behind «الواضح») refuses a bank
    /// draft whose stored figures differ from its message, or whose message cannot be read back. A manual movement has no second source.
    static func requireAgreement(_ row: MoneyTransaction, context: ModelContext) throws {
        guard row.source == "bank", row.messageID != nil else { return }
        let home = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
        switch MoneyDraftRecheck.check(row, context: context, home: home, lookups: try BankLookups(context)) {
        case .matched: return
        case .differs: throw MoneyCommandError.amountDisputed
        case .unchecked: throw MoneyCommandError.amountUnchecked
        }
    }
    /// «راجع المبلغ» → «اعتمد المقروء»: the owner's explicit choice of the amount and currency the message reads now. The draft stays
    /// unconfirmed (its own flow follows: salary, big expense, category…); nothing is rewritten without this command, and it is undoable.
    private static func adoptReading(_ p: [String: MadarCore.JSONValue], context: ModelContext, now: Date, writer: String) throws {
        let row = try transaction(uuid(p, "id"), context)
        guard row.reviewState != "ok", row.source == "bank", let messageID = row.messageID,
              let message = try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.id == messageID })).first(where: { live($0) }) else { throw MoneyCommandError.invalidReference }
        let home = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR", lookups = try BankLookups(context)
        guard case .differs(let found) = MoneyDraftRecheck.check(row, context: context, home: home, lookups: lookups), found.adoptable,
              let amount = found.readMinor, amount > 0, amount <= 9_007_199_254_740_991, let code = found.readCurrency else { throw MoneyCommandError.invalidReference }
        try currency(code)
        let fresh = try MoneyDraftRecheck.freshReading(of: message, context: context, home: home, lookups: lookups)
        row.amountMinor = amount; row.currency = FX.normalizedCode(code); row.rateAtTime = nil; row.rateSource = nil
        // The home amount as the intake derives it: the bank's own riyal figure, the trip's rate, an entered rate; else unknown (0 is never shown).
        row.homeAmountMinor = FX.sameCurrency(code, row.homeCurrency) ? amount : 0
        if fresh.statedHomeIsFinal, let stated = fresh.statedHomeMinor, stated > 0 {
            row.homeAmountMinor = stated; row.rateSource = "message"
            if !FX.sameCurrency(code, row.homeCurrency) {
                row.rateAtTime = try FX.impliedRate(amountMinor: amount, currency: code, homeMinor: stated, home: row.homeCurrency)
            }
        } else if !FX.sameCurrency(code, row.homeCurrency), let trip = try MoneyRepository(context: context).trip(at: row.eventAt), trip.currency.map({ FX.sameCurrency($0, code) }) == true, let rate = trip.fxRateToHome {
            row.rateAtTime = rate; row.rateSource = "trip"; row.homeAmountMinor = try FX.homeAmount(amountMinor: amount, currency: code, rate: rate, home: row.homeCurrency)
        } else if !FX.sameCurrency(code, row.homeCurrency), let rate = try MoneyRepository(context: context).enteredRate(for: code, at: row.eventAt, home: row.homeCurrency)
                    ?? MoneyRepository(context: context).enteredRate(for: code, at: now, home: row.homeCurrency) {
            row.rateAtTime = rate; row.rateSource = "manual"; row.homeAmountMinor = try FX.homeAmount(amountMinor: amount, currency: code, rate: rate, home: row.homeCurrency)
        }
        try touch(row, now, writer)
        message.parsedJSON = try JSONEncoder().encode(MoneyParsedFields(fresh)); message.parseVersion = BankMessageParser.version; try touch(message, now, writer)
    }
    private static func confirm(_ row: MoneyTransaction, payload p: [String: MadarCore.JSONValue], commandID: UUID, context: ModelContext, now: Date, writer: String,
                                checkpoint: (@MainActor (MoneyWriteCheckpoint) throws -> Void)? = nil) throws {
        guard row.kind != "salary" else { throw MoneyCommandError.salaryNeedsCycleConfirmation }
        // Check the stored draft before applying caller-supplied corrections, then check again below after resolving
        // payment identity. Otherwise an amount/rate/card edit in the same command could erase the evidence to review.
        try requireAgreement(row, context: context)
        try rejectUnresolvedManualPurchaseMatch(row, context: context)
        for (key, setter) in [
            ("fromAccountID", { row.fromAccountID = $0 }), ("toAccountID", { row.toAccountID = $0 }),
            ("cardID", { row.cardID = $0 }), ("relatedTransactionID", { row.relatedTransactionID = $0 }),
            ("obligationID", { row.obligationID = $0 }), ("installmentID", { row.installmentID = $0 })
        ] as [(String, (UUID?) -> Void)] where p[key] != nil { setter(uuid(p, key)) }
        if let rate = optionalText(p, "rateAtTime") { row.rateAtTime = rate; row.rateSource = "manual" }
        if p["ignoredFromBudget"] != nil { row.ignoredFromBudget = p["ignoredFromBudget"] == .bool(true) }
        try currency(row.currency); try currency(row.homeCurrency)
        guard row.amountMinor > 0 else { throw MoneyCommandError.invalidAmount }
        try resolvePayment(row, context: context)
        // Apply requested payment identity before checking manual duplicates. Otherwise a supplied card/account could
        // bypass the match that blocks one-tap confirmation. Agreement is also checked after a supplied rate so a bank's
        // explicit settled home total cannot be replaced by an estimate in the confirmation payload.
        try requireAgreement(row, context: context)
        try rejectUnresolvedManualPurchaseMatch(row, context: context)
        if let category = row.categoryID, !(try context.fetch(FetchDescriptor<MadarData.Category>())).contains(where: { $0.id == category && live($0) }) { throw MoneyCommandError.invalidReference }
        if let obligation = row.obligationID, !(try context.fetch(FetchDescriptor<Obligation>())).contains(where: { $0.id == obligation && live($0) }) { throw MoneyCommandError.invalidReference }
        let original: MoneyTransaction?
        if row.kind == "refund" {
            let checked = try refundTarget(row.relatedTransactionID, for: row, context)
            let source = checked.original; original = source
            let used = checked.used, usedHome = checked.usedHome
            let statedHome = row.rateSource == "message" ? row.homeAmountMinor : nil
            row.homeAmountMinor = try FX.refundHomeAmount(refundMinor: row.amountMinor,
                original: (source.amountMinor, source.homeAmountMinor, source.currency, source.rateAtTime),
                priorRefundsMinor: used, priorRefundsHomeMinor: usedHome, statedHomeMinor: statedHome, home: row.homeCurrency)
            if statedHome == nil { row.rateAtTime = source.rateAtTime; row.rateSource = source.rateSource }; row.tripID = source.tripID
            row.cycleID = try openCycleID(source.cycleID, context, now) // F06: a refund belongs to the original budget day; hidden problem 3: a closed cycle is never reopened.
            row.ignoredFromBudget = source.ignoredFromBudget
            row.categoryID = source.categoryID
        } else {
            original = nil
            if !FX.sameCurrency(row.currency, row.homeCurrency) && row.rateAtTime == nil {
                if let trip = try MoneyRepository(context: context).trip(at: row.eventAt), trip.currency.map({ FX.sameCurrency($0, row.currency) }) == true, let rate = trip.fxRateToHome {
                    row.rateAtTime = rate; row.rateSource = "trip"
                } else if let rate = try MoneyRepository(context: context).enteredRate(for: row.currency, at: row.eventAt, home: row.homeCurrency)
                            ?? MoneyRepository(context: context).enteredRate(for: row.currency, at: now, home: row.homeCurrency) {
                    // Owner 22 Nov 2026: the rate the user entered, frozen into this movement; one dated before the first rate takes the latest known now.
                    row.rateAtTime = rate; row.rateSource = "manual"
                } else { throw MoneyCommandError.missingRate }
            }
            if row.rateSource != "message" { row.homeAmountMinor = try FX.homeAmount(amountMinor: row.amountMinor, currency: row.currency, rate: row.rateAtTime ?? "1", home: row.homeCurrency) }
            // Hidden problem 3: a draft dated before the salary belongs to a cycle already closed. The movement keeps its true day, but
            // its budget charge is an adjustment line on the current open cycle (the edit path refuses a closed cycle the same way).
            row.cycleID = try openCycleID(MoneyCycleMembership(context: context).cycleID(for: row.dayKey), context, now)
        }
        guard row.homeAmountMinor > 0 && row.homeAmountMinor <= 9_007_199_254_740_991 else { throw MoneyCommandError.invalidAmount }
        let effect = try MoneyRepository(context: context).effect(of: row)
        var allocations: [AllocationRow] = []
        if effect.budgetChargeMinor > 0 {
            var sources = try splitSources(p["allocations"], context)
            // Review 02 ٩: a purchase timed inside a live trip is the trip envelope's, as the sheet showed; a split chosen for a
            // purchase outside the trip (an older preview) is refused rather than stored against another envelope. A trip with no currency
            // is not offered as an envelope by the sheet (it sends a big expense to its own flow), so its splits stay allowed.
            if !sources.isEmpty, let tripID = row.tripID, try context.fetch(FetchDescriptor<Trip>()).contains(where: { $0.id == tripID && live($0) && !$0.dismissed && $0.currency != nil }) {
                throw MoneyCommandError.invalidSplit
            }
            if sources.isEmpty, let tripID = row.tripID,
               let trip = try context.fetch(FetchDescriptor<Trip>()).first(where: { $0.id == tripID && live($0) && !$0.dismissed }) {
                let envelope: Envelope
                if let old = try MoneyRepository(context: context).tripEnvelope(trip) { envelope = old }
                else { envelope = try restoreTripEnvelope(trip, context, now, writer) }
                sources = [(.envelope(envelope.id.uuidString), effect.budgetChargeMinor)]
            }
            if try !sources.isEmpty && sum(sources.map(\.1)) != effect.budgetChargeMinor { throw MoneyCommandError.invalidSplit }
            do { allocations = try AllocationEngine.spend(transactionID: row.id.uuidString, homeAmountMinor: effect.budgetChargeMinor, over: sources, cycleID: row.cycleID?.uuidString) }
            catch { throw MoneyCommandError.invalidSplit }
        } else if effect.budgetChargeMinor < 0, let original {
            let repo = MoneyRepository(context: context)
            let originalRows = try repo.allocationRows(transactionID: original.id).sorted { $0.idempotencyKey < $1.idempotencyKey }
            let originalID = original.id
            let priorIDs = Set(try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.relatedTransactionID == originalID && $0.deletedAt == nil && $0.mergedInto == nil })).filter { $0.kind == "refund" && $0.reviewState == "ok" }.map(\.id))
            let priorRows = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) && $0.transactionID.map(priorIDs.contains) == true }
            let priorHome = try sum(priorRows.map(\.amountMinor))
            let cumulative = AllocationEngine.refund(refundTransactionID: row.id.uuidString, homeAmountMinor: priorHome + row.homeAmountMinor, original: originalRows)
            allocations = try cumulative.enumerated().map { index, value in
                var result = value
                let paid = try sum(priorRows.filter { $0.idempotencyKey.hasSuffix(":\(index)") }.map(\.amountMinor))
                result.amountMinor -= paid; return result
            }
        } else if p["allocations"] != nil { throw MoneyCommandError.invalidSplit }
        if row.kind == "cashback" {
            let redeemed = CashbackEntry(); redeemed.id = StableIdentity.uuid(for: "CashbackEntry:redeemed:\(row.id):\(commandID)")
            redeemed.cardID = row.cardID; redeemed.kind = "redeemed"; redeemed.amountMinor = row.homeAmountMinor
            redeemed.eventAt = row.eventAt; redeemed.transactionID = row.id; redeemed.createdAt = now
            context.insert(redeemed); try touch(redeemed, now, writer)

            // A cashback deposit assigns its new cash directly to the chosen envelope.
            // A credit-card statement credit reduces the debt; it never creates envelope cash.
            let cards = try context.fetch(FetchDescriptor<Card>())
            let isCreditCardCredit = row.cardID.flatMap { cardID in cards.first { live($0) && $0.id == cardID }?.kind == "credit" } ?? false
            let selectedDestination = try SettingsStore(context: context).value(for: "mal.cashbackDestination").string.flatMap(UUID.init(uuidString:))
            if !isCreditCardCredit {
                let destination = try context.fetch(FetchDescriptor<Envelope>()).first { live($0) && $0.id == selectedDestination && $0.role != "surplus" }
                let key = "cashback:\(row.id):\(commandID)"
                let target: AllocationTarget = destination.map { $0.role == "reserve" ? .reserve : .envelope($0.id.uuidString) } ?? .surplus
                allocations = [.init(transactionID: row.id.uuidString, target: target, amountMinor: row.homeAmountMinor,
                    kind: .fund, idempotencyKey: key)]
            }
        }
        try writeAllocations(allocations, context: context, now: now, writer: writer, checkpoint: checkpoint)
        if row.kind == "repayment" { try linkInstalment(row, context: context) }
        if row.kind == "repayment" {
            guard let itemID = row.installmentID, let item = try context.fetch(FetchDescriptor<InstallmentItem>()).first(where: { $0.id == itemID && live($0) }),
                  item.obligationID == row.obligationID else { throw MoneyCommandError.invalidReference }
            let paid = try installmentAmount(row, item: item, context: context)
            guard paid <= item.amountMinor - item.paidMinor else { throw MoneyCommandError.invalidAmount }
            item.paidMinor += paid; item.paidTransactionID = row.id; item.paidAt = row.eventAt; try touch(item, now, writer)
        }
        row.reviewState = "ok"; try touch(row, now, writer)
        for message in try messages(for: row, context) { message.status = "ok"; try touch(message, now, writer) }
    }

    /// Owner, 22 Nov 2026: correct a confirmed movement. The label and category may change on any movement. The amount and
    /// time change only on a plain purchase, fee, withdrawal, transfer or income that no refund, instalment or obligation leans
    /// on, filed in a cycle that is still open, and the new time must stay in that cycle and trip. The budget charge is spread
    /// again over the same targets in the same proportions (same idempotency keys), and a foreign amount keeps its frozen rate.
    private static func editTransaction(_ p: [String: MadarCore.JSONValue], context: ModelContext, now: Date, writer: String) throws {
        let row = try transaction(uuid(p, "id"), context)
        guard row.reviewState == "ok" else { throw MoneyCommandError.invalidReference }
        var changed = false
        if p["merchant"] != nil {
            let label = optionalText(p, "merchant")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = label?.isEmpty == false ? label : nil
            if row.merchant != value { row.merchant = value; changed = true }
        }
        if p["categoryID"] != nil {
            let category = uuid(p, "categoryID")
            if let category, !(try context.fetch(FetchDescriptor<MadarData.Category>())).contains(where: { $0.id == category && live($0) }) { throw MoneyCommandError.invalidReference }
            if row.categoryID != category {
                // A refund follows its purchase's category; the purchase's refunds move with it.
                guard !(row.kind == "refund" && row.relatedTransactionID != nil) else { throw MoneyCommandError.invalidReference }
                row.categoryID = category; row.categorySource = category == nil ? nil : "manual"; changed = true
                for refund in try transactions(context) where refund.kind == "refund" && refund.relatedTransactionID == row.id && refund.categoryID != category {
                    refund.categoryID = category; refund.categorySource = row.categorySource; try touch(refund, now, writer)
                }
            }
        }
        let newAmount = MoneyCommandPayload.integer(p["amountMinor"]), newTime = MoneyCommandPayload.date(p["eventAt"])
        let amountChanges = newAmount.map { $0 != row.amountMinor } ?? false
        let timeChanges = newTime.map { abs($0.timeIntervalSince(row.eventAt)) >= 1 } ?? false
        if amountChanges || timeChanges {
            guard ["expense", "fee", "withdrawal", "transfer", "income"].contains(row.kind), row.obligationID == nil, row.installmentID == nil,
                  row.relatedTransactionID == nil, !(try transactions(context)).contains(where: { $0.relatedTransactionID == row.id }) else { throw MoneyCommandError.invalidReference }
            // A movement left out of the budget, or spread by a big-expense plan, keeps its amount and time: lifting the stamp
            // and the plan's repayment total both lean on the recorded figure.
            guard !row.ignoredFromBudget, try !context.fetch(FetchDescriptor<EnvelopePlan>()).contains(where: { $0.id == row.id && live($0) }) else { throw MoneyCommandError.invalidReference }
            // A balance already squared against the bank stays squared: nothing on or before an account's latest reconciliation moves.
            let sides = Set([row.fromAccountID, row.toAccountID, row.cardID].compactMap { $0 })
            let squared = try context.fetch(FetchDescriptor<Reconciliation>()).filter { live($0) && ([$0.accountID, $0.cardID].compactMap { $0 }).contains(where: sides.contains) }.map(\.at).max()
            if let squared { guard row.eventAt > squared, (newTime ?? row.eventAt) > squared else { throw MoneyCommandError.invalidReference } }
            // Moving a movement across an account's opening balance date would silently add it to, or drop it from, that balance.
            if let newTime, timeChanges {
                for account in try context.fetch(FetchDescriptor<Account>()) where sides.contains(account.id) && live(account) {
                    if let opening = account.balanceAt { guard (row.eventAt > opening) == (newTime > opening) else { throw MoneyCommandError.invalidReference } }
                }
            }
            let cycles = try context.fetch(FetchDescriptor<Cycle>()).filter { live($0) }
            if let cycleID = row.cycleID { guard let cycle = cycles.first(where: { $0.id == cycleID }), cycle.closedAt == nil else { throw MoneyCommandError.invalidReference } }
            if let newTime, timeChanges {
                guard newTime <= now, try MoneyRepository(context: context).trip(at: newTime)?.id == row.tripID else {
                    throw MoneyCommandError.invalidReference
                }
                // The stored day is validated below. A refund's cycle follows its original purchase.
                if row.kind != "refund", let assigned = row.cycleID {
                    guard try MoneyCycleMembership(context: context).cycleID(for: row.dayKey) == assigned else { throw MoneyCommandError.invalidReference }
                }
                // A clock correction uses the movement's stored day policy and never rewrites its key or provenance.
                let prayer = try PrayerRepository(context: context), place = prayer.place(at: row.eventAt)
                let boundary = DayBoundary(rawValue: row.dayPolicy.components(separatedBy: "@").first ?? "") ?? .midnight
                let civil = GregorianDay.containing(newTime, in: place.timeZone)
                let prayers = PrayerTimesEngine.calculate(day: civil, place: place, options: prayer.calculationOptions(at: row.eventAt))
                guard row.tzID.isEmpty || row.tzID == place.timeZoneID,
                      try MadarDay.resolve(instant: newTime, place: place, boundary: boundary, prayerDays: prayers.map { [$0] } ?? []).dayKey == row.dayKey else {
                    throw MoneyCommandError.invalidReference
                }
                row.eventAt = newTime
            }
            if let newAmount, amountChanges {
                row.amountMinor = newAmount
                if FX.sameCurrency(row.currency, row.homeCurrency) { row.homeAmountMinor = newAmount }
                else {
                    guard let rate = row.rateAtTime else { throw MoneyCommandError.missingRate }
                    row.homeAmountMinor = try FX.homeAmount(amountMinor: newAmount, currency: row.currency, rate: rate, home: row.homeCurrency)
                }
                guard row.homeAmountMinor > 0 && row.homeAmountMinor <= 9_007_199_254_740_991 else { throw MoneyCommandError.invalidAmount }
                let rowID: UUID? = row.id
                let spends = try context.fetch(FetchDescriptor<Allocation>(predicate: #Predicate { $0.transactionID == rowID }))
                    .filter { live($0) && $0.kind == "spend" }.sorted { $0.idempotencyKey < $1.idempotencyKey }
                if !spends.isEmpty {
                    let charge = try MoneyRepository(context: context).effect(of: row).budgetChargeMinor
                    guard charge > 0, spends.contains(where: { $0.amountMinor < 0 }) else { throw MoneyCommandError.invalidSplit }
                    let parts = AllocationEngine.distribute(charge, weights: spends.map { max(0, -$0.amountMinor) })
                    for (allocation, part) in zip(spends, parts) where allocation.amountMinor != -part { allocation.amountMinor = -part; try touch(allocation, now, writer) }
                }
            }
            changed = true
        }
        if changed { try touch(row, now, writer) }
    }

    /// F06: remove only budget allocations; keep the movement and its cash/debt effect.
    /// Tombstones retain the original split so lifting the stamp restores every minor unit.
    private static func setBudgetExclusion(_ p: [String: MadarCore.JSONValue], context: ModelContext, now: Date, writer: String) throws {
        let row = try transaction(uuid(p, "id"), context)
        guard row.reviewState == "ok", row.obligationID == nil,
              row.eventAt <= now,
              ["expense", "fee", "withdrawal", "transfer"].contains(row.kind),
              p["expectedExcluded"] == .bool(row.ignoredFromBudget) else { throw MoneyCommandError.invalidReference }
        let excluded = p["excluded"] == .bool(true)
        if let cycleID = row.cycleID {
            guard try context.fetch(FetchDescriptor<Cycle>()).contains(where: { $0.id == cycleID && live($0) && $0.closedAt == nil && $0.start <= now && ($0.end == nil || now < $0.end!) }) else { throw MoneyCommandError.invalidReference }
        }
        if excluded == row.ignoredFromBudget { return }
        let charge = try MoneyRepository(context: context).effect(of: row, includingExcluded: true).budgetChargeMinor
        guard charge > 0 else { throw MoneyCommandError.invalidReference }
        let refunds = try transactions(context).filter { $0.kind == "refund" && $0.relatedTransactionID == row.id && $0.reviewState == "ok" }
            .sorted { $0.eventAt == $1.eventAt ? $0.id.uuidString < $1.id.uuidString : $0.eventAt < $1.eventAt }
        let ids = Set(([row] + refunds).map(\.id))
        let stored = try context.fetch(FetchDescriptor<Allocation>()).filter { $0.transactionID.map(ids.contains) == true && $0.mergedInto == nil }
        guard stored.allSatisfy({ ["spend", "refund"].contains($0.kind) }) else { throw MoneyCommandError.invalidReference }
        // M5-X00: the stamp's optional reason lives on the movement only, and leaves with the stamp.
        let reason = optionalText(p, "reason")?.trimmingCharacters(in: .whitespacesAndNewlines)
        row.ignoredFromBudget = excluded; row.budgetIgnoreReason = excluded && reason?.isEmpty == false ? reason.map { String($0.prefix(MoneyCommandPayload.maxReasonLength)) } : nil
        try touch(row, now, writer)
        for refund in refunds { refund.ignoredFromBudget = excluded; try touch(refund, now, writer) }
        if excluded {
            for allocation in stored where live(allocation) { try touch(allocation, now, writer, deleting: true) }
            return
        }
        // A purchase excluded at intake has no prior split: F02's default is the daily budget.
        let originals = stored.filter { $0.transactionID == row.id && $0.kind == "spend" }
        if originals.isEmpty {
            try writeAllocations(AllocationEngine.spend(transactionID: row.id.uuidString, homeAmountMinor: charge, over: [], cycleID: row.cycleID?.uuidString), context: context, now: now, writer: writer)
        } else {
            guard try sum(originals.map(\.amountMinor)) == -charge else { throw MoneyCommandError.invalidSplit }
            let envelopes = try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) }
            for allocation in originals {
                if let target = allocation.targetID, !envelopes.contains(where: { $0.id == target }) { throw MoneyCommandError.invalidReference }
                try restoreBudgetAllocation(allocation, now: now, writer: writer)
            }
        }
        let source = try MoneyRepository(context: context).allocationRows(transactionID: row.id).sorted { $0.idempotencyKey < $1.idempotencyKey }
        var cumulativeHome = 0
        var paid: [Int: Int] = [:]
        for refund in refunds {
            cumulativeHome = try sum([cumulativeHome, refund.homeAmountMinor])
            guard cumulativeHome <= charge else { throw MoneyCommandError.invalidAmount }
            let values = AllocationEngine.refund(refundTransactionID: refund.id.uuidString, homeAmountMinor: cumulativeHome, original: source)
            for (index, value) in values.enumerated() {
                let amount = value.amountMinor - (paid[index] ?? 0)
                paid[index] = value.amountMinor
                if let old = stored.first(where: { $0.idempotencyKey == value.idempotencyKey }) {
                    old.amountMinor = amount; try restoreBudgetAllocation(old, now: now, writer: writer)
                } else {
                    var next = value; next.amountMinor = amount
                    try writeAllocations([next], context: context, now: now, writer: writer)
                }
            }
        }
    }
    private static func restoreBudgetAllocation(_ row: Allocation, now: Date, writer: String) throws {
        var record = try row.record()
        let stamp = StableIdentity.monotonic(now: now, previous: record.date("updatedAt") ?? now)
        try record.set(Optional<Date>.none, for: "deletedAt")
        try record.set(stamp, for: "restoredAt"); try record.set(stamp, for: "updatedAt"); try record.set(writer, for: "writerID")
        try row.apply(record)
    }
    private static func resolvePayment(_ row: MoneyTransaction, context: ModelContext) throws {
        let accounts = try context.fetch(FetchDescriptor<Account>()).filter { live($0) }
        let parsed: MoneyParsedFields?
        if let messageID = row.messageID {
            let message = try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.id == messageID })).first
            parsed = message?.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) }
        } else { parsed = nil }
        if parsed?.cardKind != nil && row.cardID == nil { throw MoneyCommandError.cardKindRequired }
        if let id = row.cardID {
            guard let card = try context.fetch(FetchDescriptor<Card>()).first(where: { $0.id == id && live($0) }) else { throw MoneyCommandError.invalidReference }
            if let kind = parsed?.cardKind, kind != card.kind { throw MoneyCommandError.cardKindRequired }
            if ["expense", "fee"].contains(row.kind) && card.kind != "credit" { row.fromAccountID = card.accountID }
            if ["refund", "cashback"].contains(row.kind) && card.kind != "credit" { row.toAccountID = card.accountID }
            if row.kind == "cardPayment", card.kind != "credit" { throw MoneyCommandError.invalidReference }
            if let accountID = card.accountID {
                let owner = try account(accountID, context)
                guard owner.ownership == "mine" && owner.tracked else { throw MoneyCommandError.invalidReference }
            }
            if card.kind != "credit" && card.accountID == nil { throw MoneyCommandError.ambiguousAccount }
            row.method = "card"
        } else if row.method == "card" { throw MoneyCommandError.cardKindRequired }
        let isIncoming = ["income", "salary", "refund", "cashback"].contains(row.kind)
        if row.cardID == nil && row.fromAccountID == nil && row.toAccountID == nil {
            guard row.source != "bank" else { throw MoneyCommandError.ambiguousAccount }
            let candidates = accounts.filter { $0.ownership == "mine" && $0.tracked && FX.sameCurrency($0.currency, row.currency)
                && (row.method == "cash" ? $0.kind == "cash" : ["current", "savings", "wallet"].contains($0.kind)) }
            guard candidates.count == 1, let candidate = candidates.first else { throw MoneyCommandError.ambiguousAccount }
            if isIncoming { row.toAccountID = candidate.id } else { row.fromAccountID = candidate.id }
        }
        for id in [row.fromAccountID, row.toAccountID].compactMap({ $0 }) {
            let owner = try account(id, context)
            guard FX.sameCurrency(owner.currency, row.currency) || FX.sameCurrency(owner.currency, row.homeCurrency) else { throw MoneyCommandError.invalidCurrency }
        }
        if ["expense", "fee", "withdrawal", "cardPayment", "billPayment", "repayment"].contains(row.kind), row.fromAccountID == nil && row.cardID == nil { throw MoneyCommandError.ambiguousAccount }
        if let id = isIncoming ? row.toAccountID : row.fromAccountID {
            let owner = try account(id, context)
            guard owner.ownership == "mine", owner.tracked else { throw MoneyCommandError.invalidReference }
        }
        if row.kind == "withdrawal", row.toAccountID == nil {
            let cash = accounts.filter { $0.kind == "cash" && $0.ownership == "mine" && $0.tracked && FX.sameCurrency($0.currency, row.currency) }
            guard cash.count == 1 else { throw MoneyCommandError.ambiguousAccount }; row.toAccountID = cash.first?.id
        }
        if row.fromAccountID != nil && row.fromAccountID == row.toAccountID { throw MoneyCommandError.invalidReference }
    }

    /// Dec 2026: the inbox's one-tap confirm sends no `installmentID`. Only an unambiguous match is linked for the owner: the message's own
    /// provider (positive evidence in the parser: Tamara/Tabby brand, sender or layout) names exactly one instalment obligation, and exactly
    /// one unpaid item there has precisely the payment's amount left (or the one the message numbers: «القسط ٢ من ٤»). A partial payment,
    /// two providers' obligations, two equal items without a number or a missing provider leave the draft unlinked (the guard below refuses
    /// it) so the owner picks the instalment explicitly, never a guess.
    private static func linkInstalment(_ row: MoneyTransaction, context: ModelContext) throws {
        guard row.installmentID == nil else { return }
        let parsed = try row.messageID.flatMap { id in
            try context.fetch(FetchDescriptor<BankMessage>()).first { $0.id == id }
        }.flatMap { message in message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) } }
        guard let name = parsed?.provider?.lowercased(), !name.isEmpty else { return }
        var obligations = try context.fetch(FetchDescriptor<Obligation>()).filter { live($0) && $0.kind == "installment" && ($0.provider ?? "").lowercased() == name }
        if let chosen = row.obligationID { obligations = obligations.filter { $0.id == chosen } }
        guard obligations.count == 1, let obligation = obligations.first else { return }
        let amount = FX.sameCurrency(obligation.currency, row.currency) ? row.amountMinor : FX.sameCurrency(obligation.currency, row.homeCurrency) ? row.homeAmountMinor : 0
        guard amount > 0 else { return }
        var exact = try context.fetch(FetchDescriptor<InstallmentItem>()).filter { live($0) && $0.obligationID == obligation.id && $0.amountMinor - $0.paidMinor == amount }
        if exact.count > 1, let number = parsed?.instalmentNumber { exact = exact.filter { $0.seq == number } }
        guard exact.count == 1, let item = exact.first else { return }
        row.obligationID = obligation.id; row.installmentID = item.id
    }

    private static func installmentAmount(_ row: MoneyTransaction, item: InstallmentItem, context: ModelContext) throws -> Int {
        guard let obligation = try context.fetch(FetchDescriptor<Obligation>()).first(where: { $0.id == item.obligationID && live($0) }) else { throw MoneyCommandError.invalidReference }
        if FX.sameCurrency(obligation.currency, row.currency) { return row.amountMinor }
        if FX.sameCurrency(obligation.currency, row.homeCurrency) { return row.homeAmountMinor }
        throw MoneyCommandError.missingRate
    }
    private static func splitSources(_ value: MadarCore.JSONValue?, _ context: ModelContext) throws -> [(AllocationTarget, Int)] {
        guard let value else { return [] }
        guard case .array(let parts) = value else { throw MoneyCommandError.invalidSplit }
        let envelopes = try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) }
        return try parts.map { part in
            guard case .object(let p) = part, let amount = MoneyCommandPayload.integer(p["amountMinor"]) else { throw MoneyCommandError.invalidSplit }
            let target: AllocationTarget
            switch text(p, "target") {
            case "daily": target = .daily
            case "reserve": target = .reserve
            case "surplus": target = .surplus
            case "envelope", "goal":
                guard let id = uuid(p, "targetID"), envelopes.contains(where: { $0.id == id }) else { throw MoneyCommandError.invalidReference }
                target = text(p, "target") == "goal" ? .goal(id.uuidString) : .envelope(id.uuidString)
            default: throw MoneyCommandError.invalidSplit
            }
            return (target, amount)
        }
    }
    static func writeAllocations(_ rows: [AllocationRow], context: ModelContext, now: Date, writer: String,
                                 checkpoint: (@MainActor (MoneyWriteCheckpoint) throws -> Void)? = nil) throws {
        guard !rows.isEmpty else { return }
        // B1-7: only the rows that could collide are read (a store keeps one allocation per expense, so the whole table grows without limit).
        // The lookup runs once before the loop, as the full read did: a key repeated inside this batch is still not a collision.
        let keys = rows.map(\.idempotencyKey)
        let stored = Set(try context.fetch(FetchDescriptor<Allocation>(predicate: #Predicate { keys.contains($0.idempotencyKey) })).map(\.idempotencyKey))
        for (index, value) in rows.enumerated() {
            guard !stored.contains(value.idempotencyKey) else { throw MoneyCommandError.invalidReference }
            let row = Allocation(); row.id = StableIdentity.uuid(for: "Allocation:\(value.idempotencyKey)")
            row.transactionID = value.transactionID.flatMap(UUID.init(uuidString:)); row.groupID = value.groupID.map { StableIdentity.uuid(for: $0) }
            row.cycleID = value.cycleID.flatMap(UUID.init(uuidString:)); row.amountMinor = value.amountMinor
            row.kind = value.kind.rawValue; row.idempotencyKey = value.idempotencyKey
            switch value.target {
            case .daily: row.target = "daily"
            case .reserve: row.target = "reserve"
            case .surplus: row.target = "surplus"
            case .envelope(let id): row.target = "envelope"; row.targetID = UUID(uuidString: id)
            case .goal(let id): row.target = "goal"; row.targetID = UUID(uuidString: id)
            }
            row.createdAt = now; context.insert(row); try touch(row, now, writer)
            try checkpoint?(.allocationInserted(index))
        }
    }

    static func undo(_ data: Data, context: ModelContext, now: Date, writer: String) throws {
        let inverse = try JSONDecoder().decode(MoneyInverse.self, from: data)
        guard inverse.v == 1 else { throw MoneyCommandError.undoSuperseded }
        if let id = inverse.reserveGoalID {
            guard let after = inverse.after.first(where: { $0.model == "Envelope" && $0.id == id }),
                  let row = try context.fetch(FetchDescriptor<Envelope>()).first(where: { $0.id == id && live($0) }),
                  try row.record().fields["targetMinor"] == after.fields["targetMinor"] else { throw MoneyCommandError.undoSuperseded }
            let before = inverse.before.first { $0.model == "Envelope" && $0.id == id }
            row.targetMinor = try before?.fields["targetMinor"].flatMap { $0 == .null ? nil : try $0.decode(Int.self) }
            try touch(row, now, writer)
            return // Only the target changes; later allocations and their rebuilt balance stay intact.
        }
        let current = try records(context), changedIDs = Set(inverse.after.map(\.id))
        // An adopted repayment that a salary already paid into stays: undoing it would orphan those payments.
        for plan in inverse.after where plan.model == "EnvelopePlan" && plan.fields["kind"]?.string == "repay" && !inverse.before.contains(where: { recordKey($0) == recordKey(plan) }) {
            let suffix = ":" + plan.id.uuidString
            guard !current.contains(where: { $0.model == "Allocation" && $0.isLive && ($0.fields["idempotencyKey"]?.string).map { $0.hasPrefix("fund:") && $0.hasSuffix(suffix) } == true }) else { throw MoneyCommandError.undoSuperseded }
        }
        for after in inverse.after {
            guard current.first(where: { recordKey($0) == recordKey(after) }) == after else { throw MoneyCommandError.undoSuperseded }
            // A later refund must not be left excluded while this undo restores its purchase.
            if after.model == "MoneyTransaction", let before = inverse.before.first(where: { recordKey($0) == recordKey(after) }),
               before.fields["ignoredFromBudget"] != after.fields["ignoredFromBudget"],
               current.contains(where: { $0.model == "MoneyTransaction" && $0.isLive && !changedIDs.contains($0.id) && $0.fields["relatedTransactionID"]?.string == after.id.uuidString }) {
                throw MoneyCommandError.undoSuperseded
            }
            if after.model == "MoneyTransaction", let before = inverse.before.first(where: { recordKey($0) == recordKey(after) }), before.isLive {
                let amountOrTimeChanged = ["amountMinor", "homeAmountMinor", "eventAt"].contains { before.fields[$0] != after.fields[$0] }
                let categoryChanged = before.fields["categoryID"] != after.fields["categoryID"]
                if after.isLive && (amountOrTimeChanged || categoryChanged),
                   current.contains(where: { $0.model == "MoneyTransaction" && $0.isLive && !changedIDs.contains($0.id) && $0.fields["relatedTransactionID"]?.string.flatMap(UUID.init(uuidString:)) == after.id }) {
                    throw MoneyCommandError.undoSuperseded
                }
                if amountOrTimeChanged || (!after.isLive && before.fields["reviewState"]?.string == "ok") {
                    if let cycle = after.fields["cycleID"]?.string.flatMap(UUID.init(uuidString:)),
                       current.contains(where: { $0.model == "Cycle" && $0.id == cycle && $0.isLive && $0.date("closedAt") != nil }) { throw MoneyCommandError.undoSuperseded }
                    let sides = Set(["fromAccountID", "toAccountID", "cardID", "obligationID"].compactMap { after.fields[$0]?.string.flatMap(UUID.init(uuidString:)) })
                    let eventAt = min(before.date("eventAt") ?? .distantFuture, after.date("eventAt") ?? .distantFuture)
                    if current.contains(where: { record in
                        record.model == "Reconciliation" && record.isLive && !changedIDs.contains(record.id)
                            && (record.date("at") ?? .distantPast) >= eventAt
                            && ["accountID", "cardID", "obligationID"].compactMap { record.fields[$0]?.string.flatMap(UUID.init(uuidString:)) }.contains(where: sides.contains)
                    }) { throw MoneyCommandError.undoSuperseded }
                }
                // A movement brought back never points at a category removed since.
                if let category = before.fields["categoryID"]?.string.flatMap(UUID.init(uuidString:)),
                   !current.contains(where: { $0.model == "Category" && $0.id == category && $0.isLive }),
                   !inverse.before.contains(where: { $0.model == "Category" && $0.id == category && $0.isLive }) { throw MoneyCommandError.undoSuperseded }
            }
            // Never undo creation while a later live row depends on the created record.
            if !inverse.before.contains(where: { recordKey($0) == recordKey(after) }), ["Account", "Card", "MoneyTransaction", "Cycle", "Obligation", "Category"].contains(after.model) {
                let dependencies = current.filter { $0.isLive && !changedIDs.contains($0.id) }
                // A cycle opened by a salary stays once later movements or allocations were filed into it.
                let referenceKeys = ["accountID", "fromAccountID", "toAccountID", "cardID", "relatedTransactionID", "cycleID", "obligationID", "categoryID"]
                guard !dependencies.contains(where: { record in referenceKeys.contains { record.fields[$0]?.string.flatMap(UUID.init(uuidString:)) == after.id } }) else { throw MoneyCommandError.undoSuperseded }
            }
            // Bringing a removed account back must not leave two live accounts of one bank with the same last 4 (RM5).
            if after.model == "Account", after.deletedAt != nil, let before = inverse.before.first(where: { recordKey($0) == recordKey(after) }), before.isLive,
               try MoneyAccountRules.duplicateLast4(before.fields["last4"]?.string, bank: before.fields["bank"]?.string ?? "", excluding: before.id, in: context) {
                throw MoneyCommandError.undoSuperseded
            }
        }
        // FB-39 review: undoing a move takes the money back out of where it went; never below what is there now.
        let liveAllocations = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) }
        for row in liveAllocations where changedIDs.contains(row.id) && row.idempotencyKey.hasPrefix("move:") && row.amountMinor > 0 {
            let held = try sum(liveAllocations.filter { row.targetID == nil ? ($0.target == row.target && $0.targetID == nil) : $0.targetID == row.targetID }.map(\.amountMinor))
            guard held >= row.amountMinor else { throw MoneyCommandError.undoSuperseded }
        }
        for after in inverse.after {
            var restored = inverse.before.first { recordKey($0) == recordKey(after) } ?? after
            let stamp = StableIdentity.monotonic(now: now, previous: after.date("updatedAt") ?? now)
            try restored.set(stamp, for: "updatedAt"); try restored.set(writer, for: "writerID")
            if !inverse.before.contains(where: { recordKey($0) == recordKey(after) }) {
                try restored.set(stamp, for: "deletedAt"); try restored.set(stamp, for: "deletionBarrierAt")
            } else if restored.isLive && after.deletedAt != nil {
                try restored.set(after.date("deletionBarrierAt"), for: "deletionBarrierAt"); try restored.set(stamp, for: "restoredAt")
            }
            try RecordBridge.upsert(restored, in: context)
        }
        try rebuildEnvelopes(context, now, writer)
    }

    /// Settings and their next-day policy share one receipt and one undo; the current policy, carry and plans stay.
    static func stageDailyAllowanceChange(_ value: MadarData.JSONValue, context: ModelContext, now: Date, writer: String) throws -> Data? {
        let schema = try SettingsSchema.bundled()
        if value != (try schema.definition(for: "mal.dailyAllowance").defaultValue) { try schema.validate(value, for: "mal.dailyAllowance") }
        guard let object = value.object, let cycle = try MoneyRepository(context: context).cycle(at: now),
              let storedCycle = try context.fetch(FetchDescriptor<Cycle>()).first(where: { $0.id == cycle.id }) else { return nil }
        let amount = object["amountMinor"]?.number.map(Int.init), bp = object["percentBp"]?.number.map(Int.init)
        let percent = object["mode"]?.string == "percent"
        let day = cycle.today.adding(days: 1).description
        let existing = try context.fetch(FetchDescriptor<CyclePolicy>()).first { $0.cycleID == cycle.id && $0.effectiveFromDayKey == day }
        let before = try existing.map { try $0.record() }
        if percent ? bp == nil : amount == nil {
            guard let existing, existing.deletedAt == nil else { return nil }
            try touch(existing, now, writer, deleting: true) // reset cancels tomorrow's draft policy, never an elapsed day.
            return try JSONEncoder().encode(MoneyInverse(before: before.map { [$0] } ?? [], after: [try existing.record()]))
        }

        let policy = existing ?? CyclePolicy(); policy.id = existing?.id ?? StableIdentity.uuid(for: "CyclePolicy:\(cycle.id):\(day)")
        policy.cycleID = cycle.id; policy.effectiveFromDayKey = day; policy.mode = percent ? "percent" : "fixed"; policy.allowanceMinor = amount ?? 0; policy.percentBp = percent ? bp : nil
        let mode: AllowanceMode = percent ? .percent(basisPoints: bp ?? 0, incomeMinor: storedCycle.incomeMinor) : .fixed(allowanceMinor: amount ?? 0)
        let rate = CycleEngine.freeze(mode, expectedLengthDays: cycle.input.expectedLengthDays)
        policy.dailyRateMinor = rate.dailyRateMinor; policy.lastDayRemainderMinor = rate.lastDayRemainderMinor
        if policy.deletedAt != nil { policy.restoredAt = StableIdentity.monotonic(now: now, previous: policy.deletionBarrierAt ?? now); policy.deletedAt = nil }
        if existing == nil { policy.createdAt = now; context.insert(policy) }
        try touch(policy, now, writer)
        return try JSONEncoder().encode(MoneyInverse(before: before.map { [$0] } ?? [], after: [try policy.record()]))
    }

    private static func restoreTripEnvelope(_ trip: Trip, _ context: ModelContext, _ now: Date, _ writer: String) throws -> Envelope {
        let existing = try context.fetch(FetchDescriptor<Envelope>()).filter { $0.id == trip.journeyKey }
        guard existing.count <= 1 else { throw MoneyCommandError.invalidReference }
        if let old = existing.first {
            guard old.role == "trip", old.mergedInto == nil else { throw MoneyCommandError.invalidReference }
            var record = try old.record()
            let stamp = StableIdentity.monotonic(now: now, previous: record.date("updatedAt") ?? now)
            try record.set(Optional<Date>.none, for: "deletedAt"); try record.set(stamp, for: "restoredAt"); try record.set(stamp, for: "updatedAt"); try record.set(writer, for: "writerID")
            try old.apply(record); return old
        }
        let row = Envelope(); row.id = trip.journeyKey; row.role = "trip"; row.name = "رحلة " + trip.city; row.createdAt = now; context.insert(row); try touch(row, now, writer); return row
    }
    private static func configureTrip(_ p: [String: MadarCore.JSONValue], context: ModelContext, now: Date, writer: String) throws {
        guard let id = uuid(p, "id"), let trip = try context.fetch(FetchDescriptor<Trip>()).first(where: { $0.id == id && live($0) && !$0.dismissed }),
              trip.currency == optionalText(p, "expectedCurrency"), trip.fxRateToHome == optionalText(p, "expectedRate") else { throw MoneyCommandError.invalidReference }
        let code = text(p, "currency"), home = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
        try currency(code)
        let rate = code == home ? nil : optionalText(p, "rate")
        if code != home { guard let rate else { throw MoneyCommandError.missingRate }; _ = try FX.parseRate(rate) }
        trip.currency = code; trip.fxRateToHome = rate; trip.fxSetAt = now; try touch(trip, now, writer)
        // Hidden problem 17-28: a draft still in review that took this trip's price follows the new price (a confirmed movement keeps its
        // frozen rate; repricing those is the explicit preview flow).
        if let rate {
            let tripID: UUID? = trip.id
            for draft in try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.tripID == tripID && $0.reviewState != "ok" })) where
                live(draft) && draft.rateSource == "trip" && FX.sameCurrency(draft.currency, code) {
                draft.rateAtTime = rate
                draft.homeAmountMinor = try FX.homeAmount(amountMinor: draft.amountMinor, currency: draft.currency, rate: rate, home: home)
                try touch(draft, now, writer)
            }
        }
    }
    private static func fundTrip(_ p: [String: MadarCore.JSONValue], commandID: UUID, context: ModelContext, now: Date, writer: String) throws {
        let repo = MoneyRepository(context: context)
        guard let trip = try repo.trip(at: now), trip.id == uuid(p, "id"), let amount = MoneyCommandPayload.integer(p["amountMinor"]), amount > 0,
              let due = MoneyCommandPayload.date(p["due"]), trip.start != nil, due >= now else { throw MoneyCommandError.invalidReference }
        let all = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) }, role = text(p, "source")
        let envelopes = try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) }
        let balance = try sum(all.filter { $0.targetID == trip.journeyKey }.map(\.amountMinor))
        guard balance == MoneyCommandPayload.integer(p["expectedBalanceMinor"]) else { throw MoneyCommandError.invalidReference }
        let sourceIDs = Set(envelopes.filter { $0.role == role }.map(\.id))
        let available = try sum(all.filter { ($0.target == role && $0.targetID == nil) || $0.targetID.map(sourceIDs.contains) == true }.map(\.amountMinor))
        guard available >= amount else { throw MoneyCommandError.invalidAmount }
        let envelope: Envelope
        if let old = try repo.tripEnvelope(trip) { envelope = old }
        else { envelope = try restoreTripEnvelope(trip, context, now, writer) }
        envelope.targetMinor = try sum([envelope.targetMinor ?? 0, amount]); envelope.due = due; try touch(envelope, now, writer)
        let key = "trip-fund:" + commandID.uuidString
        try writeAllocations([
            .init(groupID: key, target: role == "reserve" ? .reserve : .surplus, amountMinor: -amount, kind: .fund, idempotencyKey: key + ":from"),
            .init(groupID: key, target: .envelope(envelope.id.uuidString), amountMinor: amount, kind: .fund, idempotencyKey: key + ":to")
        ], context: context, now: now, writer: writer)
    }
    /// The money rows this command inserted or changed, in the same model order `records` uses, with the committed
    /// version of each changed row. Every mutation goes through a model property, so an untouched row cannot differ.
    private static func touchedRecords(_ context: ModelContext) throws -> (after: [DataRecord], before: [String: DataRecord]) {
        func rank(_ model: any PersistentModel) -> Int? {
            switch model {
            case is Account: 0
            case is Trip: 1
            case is ZakatProfile: 2
            case is Card: 3
            case is CashbackEntry: 4
            case is MoneyTransaction: 5
            case is Allocation: 6
            case is BankMessage: 7
            case let batch as ImportBatch: batch.kind == "bankBulk" ? 8 : nil
            case is Envelope: 9
            case is EnvelopePlan: 10
            case is InstallmentItem: 11
            case is Statement: 12
            case is MerchantRule: 13
            case is Obligation: 14
            case is MadarData.Category: 15
            case is CategoryLimit: 16
            case is Cycle: 17
            case is CyclePolicy: 18
            case is Reconciliation: 19
            case is AccountTail: 20
            case is BankReading: 21
            case is UpcomingDue: 22
            case is CurrencyRate: 23
            default: nil
            }
        }
        let inserted = Set(context.insertedModelsArray.map(\.persistentModelID))
        var seen = Set<PersistentIdentifier>(), rows: [(rank: Int, record: DataRecord)] = [], before: [String: DataRecord] = [:]
        let committed = ModelContext(context.container); committed.autosaveEnabled = false
        for model in context.insertedModelsArray + context.changedModelsArray {
            guard seen.insert(model.persistentModelID).inserted, let rank = rank(model), let row = model as? any MadarRecordModel else { continue }
            let record = try row.record()
            rows.append((rank, record))
            if !inserted.contains(model.persistentModelID), let old = committed.model(for: model.persistentModelID) as? any MadarRecordModel {
                before[recordKey(record)] = try old.record()
            }
        }
        let ordered = rows.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            let l = $0.record.date("createdAt") ?? .distantPast, r = $1.record.date("createdAt") ?? .distantPast
            return l == r ? $0.record.id.uuidString < $1.record.id.uuidString : l < r
        }
        return (ordered.map(\.record), before)
    }
    private static func records(_ context: ModelContext) throws -> [DataRecord] {
        var rows = try context.fetch(FetchDescriptor<Account>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Trip>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<ZakatProfile>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Card>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<CashbackEntry>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<MoneyTransaction>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Allocation>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<BankMessage>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<ImportBatch>()).filter { $0.kind == "bankBulk" }.map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Envelope>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<EnvelopePlan>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<InstallmentItem>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Statement>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<MerchantRule>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Obligation>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<MadarData.Category>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<CategoryLimit>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Cycle>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<CyclePolicy>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<Reconciliation>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<AccountTail>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<BankReading>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<UpcomingDue>()).map { try $0.record() }
        rows += try context.fetch(FetchDescriptor<CurrencyRate>()).map { try $0.record() }
        return rows
    }
    private static func rebuildEnvelopes(_ context: ModelContext, _ now: Date, _ writer: String) throws {
        let allocations = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) }
        for row in try context.fetch(FetchDescriptor<Envelope>()) where live(row) {
            let total = try sum(allocations.filter { $0.targetID == row.id || ($0.targetID == nil && $0.target == row.role && ["reserve", "surplus"].contains(row.role)) }.map(\.amountMinor))
            if row.balanceMinor != total { row.balanceMinor = total; try touch(row, now, writer) }
        }
    }
    /// The cycle a charge may land on: the given one while it is open, otherwise the newest open cycle that has started.
    private static func openCycleID(_ id: UUID?, _ context: ModelContext, _ now: Date) throws -> UUID? {
        guard let id else { return nil }
        let cycles = try context.fetch(FetchDescriptor<Cycle>()).filter { live($0) }
        guard let cycle = cycles.first(where: { $0.id == id }), cycle.closedAt != nil else { return id }
        return cycles.filter { $0.closedAt == nil && $0.start <= now }.max { $0.start < $1.start }?.id
    }
    private static func stampDay(_ row: MoneyTransaction, at: Date, context: ModelContext, now: Date) throws {
        guard at <= now.addingTimeInterval(300) else { throw MoneyCommandError.invalidReference }
        let prayer = try PrayerRepository(context: context), place = prayer.place(at: at), options = prayer.calculationOptions(at: at)
        let civil = GregorianDay.containing(at, in: place.timeZone)
        let boundary = DayBoundary(rawValue: try SettingsStore(context: context).value(for: "core.dayStart").string ?? "fajr") ?? .fajr
        let days = [civil.adding(days: -1), civil].compactMap { PrayerTimesEngine.calculate(day: $0, place: place, options: options) }
        let stored = try MadarDay.resolve(instant: at, place: place, boundary: boundary, prayerDays: days)
        row.tripID = try MoneyRepository(context: context).trip(at: at)?.id
        row.eventAt = at; row.dayKey = stored.dayKey; row.tzID = place.timeZoneID; row.dayPolicy = boundary.rawValue + "@1"
    }
    private static func messages(for row: MoneyTransaction, _ context: ModelContext) throws -> [BankMessage] {
        let rowID: UUID? = row.id
        let ids = Set(([row] + (try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.mergedInto == rowID })))).compactMap(\.messageID))
        let wanted = Array(ids)
        return try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { wanted.contains($0.id) })).filter { live($0) }
    }
    /// The one rule for a refund's purchase, shared by `money.linkRefund` and confirm: a confirmed expense, fee or transfer,
    /// same currency, same card, live and unmerged, and the refund fits what earlier refunds left of it.
    private static func refundTarget(_ id: UUID?, for row: MoneyTransaction, _ context: ModelContext) throws -> (original: MoneyTransaction, used: Int, usedHome: Int) {
        let original = try transaction(id, context)
        guard original.id != row.id, original.mergedInto == nil, original.reviewState == "ok", ["expense", "fee", "transfer"].contains(original.kind),
              FX.sameCurrency(original.currency, row.currency), original.cardID == row.cardID else { throw MoneyCommandError.invalidReference }
        let originalID = original.id
        let previous = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.relatedTransactionID == originalID && $0.deletedAt == nil && $0.mergedInto == nil })).filter { MoneyRepository.countsAsRefunded($0, excluding: row.id) }
        let used = try sum(previous.map(\.amountMinor)), usedHome = try sum(previous.map(\.homeAmountMinor))
        guard row.amountMinor <= original.amountMinor - used else { throw MoneyCommandError.invalidAmount }
        return (original, used, usedHome)
    }
    /// `money.linkRefund {id, relatedTransactionID?}`: remember the owner's choice on a refund still in review; null clears it.
    private static func saveRefundLink(_ p: [String: MadarCore.JSONValue], _ context: ModelContext, _ now: Date, _ writer: String) throws {
        let row = try transaction(uuid(p, "id"), context)
        guard row.kind == "refund", row.reviewState != "ok" else { throw MoneyCommandError.invalidReference }
        let target = uuid(p, "relatedTransactionID")
        if target != nil { _ = try refundTarget(target, for: row, context) }
        guard row.relatedTransactionID != target else { return }
        row.relatedTransactionID = target; try touch(row, now, writer)
    }
    /// Resolve one bank purchase that exactly matches a confirmed manual purchase. A link keeps the manual fact and
    /// tombstones the imported copy; choosing separate leaves the bank draft open for its own confirmation.
    private static func resolveManualDuplicate(_ p: [String: MadarCore.JSONValue], context: ModelContext, now: Date, writer: String) throws {
        let bankRow = try transaction(uuid(p, "id"), context)
        guard bankRow.source == "bank", bankRow.kind == "expense", ["needsLook", "possibleDuplicate"].contains(bankRow.reviewState),
              let messageID = bankRow.messageID,
              let message = try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.id == messageID })).first(where: { live($0) }),
              ["needsLook", "possibleDuplicate"].contains(message.status) else { throw MoneyCommandError.invalidReference }
        let merchant = bankRow.merchant ?? bankRow.counterparty ?? ""
        let home = try SettingsStore(context: context).value(for: "core.currency").string ?? "SAR"
        try requireAgreement(bankRow, context: context)

        let bankPurchase = BankDedupe.ManualPurchase(id: bankRow.id.uuidString, amountMinor: bankRow.amountMinor,
            currency: bankRow.currency, merchant: merchant, at: bankRow.eventAt, recordedAt: message.createdAt,
            paymentIdentity: bankRow.cardID?.uuidString ?? bankRow.fromAccountID?.uuidString ?? bankRow.toAccountID?.uuidString)
        let candidateRows = try manualDuplicateCandidates(for: bankRow, message: message, merchant: merchant, context: context)
        let manualPurchases = candidateRows.map { row in
            BankDedupe.ManualPurchase(id: row.id.uuidString, amountMinor: row.amountMinor, currency: row.currency,
                merchant: row.merchant ?? row.counterparty ?? "", at: row.eventAt, recordedAt: row.createdAt,
                paymentIdentity: row.cardID?.uuidString ?? row.fromAccountID?.uuidString ?? row.toAccountID?.uuidString)
        }
        let arrivalKnown = message.channel == "shortcut" && message.importBatchID == nil
        let matches = BankDedupe.manualPurchaseMatches(for: bankPurchase, receivedAt: message.receivedAt,
            observedAt: message.createdAt, arrivalKnown: arrivalKnown, among: manualPurchases)
        guard case .array(let candidateValues)? = p["candidateIDs"] else { throw MoneyCommandError.invalidReference }
        let presentedIDs = candidateValues.compactMap { if case .string(let raw) = $0 { UUID(uuidString: raw)?.uuidString } else { nil } }
        guard !matches.isEmpty, presentedIDs.count == candidateValues.count, Set(presentedIDs) == Set(matches) else {
            throw MoneyCommandError.invalidReference
        }

        switch text(p, "choice") {
        case "link":
            guard let manualID = uuid(p, "manualID"), matches.contains(manualID.uuidString),
                  let manual = candidateRows.first(where: { $0.id == manualID }) else {
                throw MoneyCommandError.invalidReference
            }
            let fresh = try MoneyDraftRecheck.freshReading(of: message, context: context, home: home, lookups: try BankLookups(context))
            if fresh.statedHomeIsFinal {
                guard let finalHomeMinor = fresh.statedHomeMinor,
                      FX.sameCurrency(bankRow.homeCurrency, home), FX.sameCurrency(manual.homeCurrency, home),
                      bankRow.rateSource == "message", bankRow.homeAmountMinor == finalHomeMinor else { throw MoneyCommandError.amountDisputed }
                if manual.homeAmountMinor != finalHomeMinor {
                    // Owner, 15 Dec 2026 (بند ١٠): a foreign purchase whose home figure is only an estimate (a trip or entered rate) is
                    // settled by the bank's final deduction on the SAME movement: no second movement, no double count, undoable.
                    guard !FX.sameCurrency(manual.currency, home), FX.sameCurrency(manual.currency, bankRow.currency),
                          manual.amountMinor == bankRow.amountMinor, manual.rateSource == "trip" || manual.rateSource == "manual"
                    else { throw MoneyCommandError.amountDisputed }
                    try settleEstimate(manual, finalHome: finalHomeMinor, rateAtTime: bankRow.rateAtTime, context: context, now: now, writer: writer)
                }
            }
            manual.messageID = message.id
            try touch(manual, now, writer)
            message.status = "ignored"
            try touch(message, now, writer)
            try touch(bankRow, now, writer, deleting: true)
        case "separate":
            bankRow.reviewState = "needsLook"
            message.status = "separate"
            try touch(bankRow, now, writer)
            try touch(message, now, writer)
        default:
            throw MoneyCommandError.invalidReference
        }
    }
    /// Settles an estimated foreign movement with the bank's final home figure. The budget split follows the new figure exactly like an
    /// amount edit does, and the same exclusions as a trip reprice keep it away from anything already closed, planned or refunded.
    private static func settleEstimate(_ manual: MoneyTransaction, finalHome: Int, rateAtTime: String?, context: ModelContext, now: Date, writer: String) throws {
        let cycles = try context.fetch(FetchDescriptor<Cycle>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let plans = try context.fetch(FetchDescriptor<EnvelopePlan>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let statements = try context.fetch(FetchDescriptor<Statement>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let manualID: UUID? = manual.id
        let refunds = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.relatedTransactionID == manualID }))
            .filter { $0.deletedAt == nil && $0.mergedInto == nil }
        guard manual.obligationID == nil, ["expense", "fee"].contains(manual.kind), refunds.isEmpty,
              !plans.contains(where: { $0.id == manual.id }),
              !cycles.contains(where: { $0.id == manual.cycleID && $0.closedAt != nil }),
              !statements.contains(where: { $0.cardID != nil && $0.cardID == manual.cardID && $0.closeDate >= manual.eventAt }),
              finalHome > 0, finalHome <= 9_007_199_254_740_991 else { throw MoneyCommandError.amountDisputed }
        let spends = try context.fetch(FetchDescriptor<Allocation>(predicate: #Predicate { $0.transactionID == manualID }))
            .filter { live($0) && $0.kind == "spend" }.sorted { $0.idempotencyKey < $1.idempotencyKey }
        guard spends.allSatisfy({ $0.amountMinor <= 0 }), spends.isEmpty || spends.reduce(0, { $0 - $1.amountMinor }) == manual.homeAmountMinor
        else { throw MoneyCommandError.invalidSplit }
        manual.homeAmountMinor = finalHome; manual.rateSource = "message"; manual.rateAtTime = rateAtTime
        if !spends.isEmpty {
            let charge = try MoneyRepository(context: context).effect(of: manual).budgetChargeMinor
            guard charge > 0 else { throw MoneyCommandError.invalidSplit }
            let parts = AllocationEngine.distribute(charge, weights: spends.map { max(0, -$0.amountMinor) })
            for (allocation, part) in zip(spends, parts) where allocation.amountMinor != -part { allocation.amountMinor = -part; try touch(allocation, now, writer) }
        }
    }
    private static func manualDuplicateCandidates(for bankRow: MoneyTransaction, message: BankMessage, merchant: String,
                                                   context: ModelContext) throws -> [MoneyTransaction] {
        let amount = bankRow.amountMinor, currency = bankRow.currency.uppercased()
        let earliest = bankRow.eventAt.addingTimeInterval(-BankDedupe.nearDuplicateWindow)
        let latest = bankRow.eventAt.addingTimeInterval(BankDedupe.nearDuplicateWindow)
        let arrivalKnown = message.channel == "shortcut" && message.importBatchID == nil
        let recordedBefore = arrivalKnown ? message.receivedAt : message.createdAt
        let descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.source == "manual" && $0.kind == "expense" && $0.amountMinor == amount
                && $0.eventAt >= earliest && $0.eventAt <= latest
        })
        let bankPurchase = BankDedupe.ManualPurchase(id: bankRow.id.uuidString, amountMinor: bankRow.amountMinor,
            currency: bankRow.currency, merchant: merchant, at: bankRow.eventAt, recordedAt: message.createdAt,
            paymentIdentity: bankRow.cardID?.uuidString ?? bankRow.fromAccountID?.uuidString ?? bankRow.toAccountID?.uuidString)
        let candidates = try context.fetch(descriptor).filter {
            live($0) && $0.reviewState == "ok" && $0.messageID == nil && $0.createdAt <= recordedBefore
                && $0.currency.uppercased() == currency
        }
        let manualPurchases = candidates.map { row in
            BankDedupe.ManualPurchase(id: row.id.uuidString, amountMinor: row.amountMinor, currency: row.currency,
                merchant: row.merchant ?? row.counterparty ?? "", at: row.eventAt, recordedAt: row.createdAt,
                paymentIdentity: row.cardID?.uuidString ?? row.fromAccountID?.uuidString ?? row.toAccountID?.uuidString)
        }
        let matchedIDs = Set(BankDedupe.manualPurchaseMatches(for: bankPurchase, receivedAt: message.receivedAt,
            observedAt: message.createdAt, arrivalKnown: arrivalKnown, among: manualPurchases))
        return candidates.filter { matchedIDs.contains($0.id.uuidString) }
    }
    private static func rejectUnresolvedManualPurchaseMatch(_ bankRow: MoneyTransaction, context: ModelContext) throws {
        guard bankRow.source == "bank", bankRow.kind == "expense", bankRow.reviewState != "ok", let messageID = bankRow.messageID,
              let message = try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.id == messageID })).first(where: { live($0) }),
              message.status != "separate" else { return }
        let merchant = bankRow.merchant ?? bankRow.counterparty ?? ""
        let bank = BankDedupe.ManualPurchase(id: bankRow.id.uuidString, amountMinor: bankRow.amountMinor,
            currency: bankRow.currency, merchant: merchant, at: bankRow.eventAt, recordedAt: message.createdAt,
            paymentIdentity: bankRow.cardID?.uuidString ?? bankRow.fromAccountID?.uuidString ?? bankRow.toAccountID?.uuidString)
        let candidates = try manualDuplicateCandidates(for: bankRow, message: message, merchant: merchant, context: context)
        let manual = candidates.map { row in BankDedupe.ManualPurchase(id: row.id.uuidString, amountMinor: row.amountMinor,
            currency: row.currency, merchant: row.merchant ?? row.counterparty ?? "", at: row.eventAt, recordedAt: row.createdAt,
            paymentIdentity: row.cardID?.uuidString ?? row.fromAccountID?.uuidString ?? row.toAccountID?.uuidString) }
        let arrivalKnown = message.channel == "shortcut" && message.importBatchID == nil
        guard BankDedupe.manualPurchaseMatches(for: bank, receivedAt: message.receivedAt,
            observedAt: message.createdAt, arrivalKnown: arrivalKnown, among: manual).isEmpty else {
            throw MoneyCommandError.invalidReference
        }
    }
    private static func transaction(_ id: UUID?, _ context: ModelContext) throws -> MoneyTransaction {
        guard let id else { throw MoneyCommandError.missingRow }
        // A review preflight asks for one movement at a time. Fetching and decoding every
        // record here made opening a large bank inbox quadratic in its transaction count.
        let matches = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id }))
        guard let row = matches.first(where: { live($0) }) else { throw MoneyCommandError.missingRow }
        return row
    }
    private static func account(_ id: UUID, _ context: ModelContext) throws -> Account {
        guard let row = try context.fetch(FetchDescriptor<Account>(predicate: #Predicate { $0.id == id })).first(where: { live($0) }) else { throw MoneyCommandError.invalidReference }; return row
    }
    private static func transactions(_ context: ModelContext) throws -> [MoneyTransaction] {
        try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
    }
    private static func currency(_ raw: String) throws { guard CurrencyExponents.specified.exponent(raw) != nil else { throw MoneyCommandError.invalidCurrency } }
    private static func fourDigits(_ raw: String) -> Bool { raw.count == 4 && raw.allSatisfy { ("0"..."9").contains($0) } }
    private static func live<T: MadarRecordModel>(_ row: T) -> Bool { row.isLiveRow }
    private static func text(_ p: [String: MadarCore.JSONValue], _ key: String) -> String { optionalText(p, key) ?? "" }
    private static func accrueDailyPlans(_ cycle: MoneyCycleReading, through: Int, context: ModelContext, now: Date, writer: String) throws {
        let existing = Set(try context.fetch(FetchDescriptor<Allocation>()).map(\.idempotencyKey))
        var rows: [AllocationRow] = []
        for day in CycleEngine.days(through: through, cycle.input) {
            for (plan, amount) in day.dripsMinor where amount > 0 {
                guard let envelope = cycle.planEnvelopes[plan] else { throw MoneyCommandError.invalidReference }
                let key = "daily:\(cycle.id):\(plan):\(cycle.startDay.adding(days: day.day - 1))"
                let hasTo = existing.contains(key + ":to"), hasFrom = existing.contains(key + ":from")
                guard hasTo == hasFrom else { throw MoneyCommandError.invalidReference }
                if hasTo { continue }
                rows.append(.init(groupID: key, target: .daily, amountMinor: -amount, kind: try dailyPlanKind(plan, context), cycleID: cycle.id.uuidString, idempotencyKey: key + ":from"))
                rows.append(.init(groupID: key, target: .envelope(envelope.uuidString), amountMinor: amount, kind: try dailyPlanKind(plan, context), cycleID: cycle.id.uuidString, idempotencyKey: key + ":to"))
            }
        }
        try writeAllocations(rows, context: context, now: now, writer: writer)
    }

    private static func dailyPlanKind(_ id: String, _ context: ModelContext) throws -> AllocationRow.Kind {
        try context.fetch(FetchDescriptor<EnvelopePlan>()).contains { $0.id.uuidString == id && $0.kind == "repay" } ? .repay : .fund
    }

    private static func distributeBigExpense(_ p: [String: MadarCore.JSONValue], id: UUID, issuedAt: Date,
                                             context: ModelContext, now: Date, writer: String) throws {
        let repo = MoneyRepository(context: context)
        guard let cycle = try repo.cycle(at: now), let mode = BigExpense.Mode(rawValue: text(p, "mode")) else { throw MoneyCommandError.invalidReference }
        let allocations = try context.fetch(FetchDescriptor<Allocation>()).filter { live($0) }
        let envelopes = try context.fetch(FetchDescriptor<Envelope>()).filter { live($0) }
        func balance(_ role: String) -> Int {
            let ids = Set(envelopes.filter { $0.role == role }.map(\.id))
            return allocations.filter { ($0.target == role && $0.targetID == nil) || $0.targetID.map(ids.contains) == true }.reduce(0) { $0 + $1.amountMinor }
        }
        let surplus = balance("surplus"), reserve = balance("reserve")
        guard cycle.headline.availableNowMinor == MoneyCommandPayload.integer(p["availableMinor"]),
              surplus == MoneyCommandPayload.integer(p["surplusMinor"]), reserve == MoneyCommandPayload.integer(p["reserveMinor"]) else { throw MoneyCommandError.invalidAmount }
        let row: MoneyTransaction
        if let transactionID = uuid(p, "transactionID") { row = try transaction(transactionID, context) }
        else {
            guard case .object(let expense) = p["expense"] else { throw MoneyCommandError.invalidReference }
            _ = try stage(name: "money.logExpense", payload: expense, id: id, issuedAt: issuedAt, source: .shortcut, context: context, now: now, writer: writer)
            row = try transaction(id, context)
        }
        guard row.kind == "expense", row.reviewState != "ok", !row.ignoredFromBudget, row.obligationID == nil,
              row.eventAt >= (try context.fetch(FetchDescriptor<Cycle>()).first { $0.id == cycle.id }?.start ?? .distantFuture) else { throw MoneyCommandError.invalidReference }
        try resolvePayment(row, context: context)
        try requireAgreement(row, context: context)
        if row.rateSource != "message" {
            row.homeAmountMinor = try FX.homeAmount(amountMinor: row.amountMinor, currency: row.currency,
                rate: row.rateAtTime ?? (FX.sameCurrency(row.currency, row.homeCurrency) ? "1" : ""), home: row.homeCurrency)
        }
        guard try repo.effect(of: row).budgetChargeMinor == row.homeAmountMinor,
              let plan = BigExpense.plan(amountMinor: row.homeAmountMinor, mode: mode, availableMinor: cycle.headline.availableNowMinor,
                  surplusMinor: surplus, reserveMinor: reserve, dailyMinor: cycle.headline.todayAllowanceMinor,
                  cycleDays: cycle.input.expectedLengthDays, cycles: MoneyCommandPayload.integer(p["cycles"]),
                  envelopeBalanceMinor: allocations.filter { $0.targetID == uuid(p, "envelopeID") && $0.targetID != nil }.reduce(0) { $0 + $1.amountMinor }) else { throw MoneyCommandError.invalidAmount }
        var splits: [MadarCore.JSONValue] = []
        func part(_ target: String, _ amount: Int, targetID: UUID? = nil) {
            guard amount > 0 else { return }
            var item: [String: MadarCore.JSONValue] = ["target": .string(target), "amountMinor": .string(String(amount))]
            if let targetID { item["targetID"] = .string(targetID.uuidString) }
            splits.append(.object(item))
        }
        part("daily", plan.dailyMinor); part("surplus", plan.surplusMinor); part("reserve", plan.reserveMinor)
        if plan.futureMinor > 0 {
            guard let envelopeID = uuid(p, "envelopeID") else { throw MoneyCommandError.invalidReference }
            if let existing = envelopes.first(where: { $0.id == envelopeID }) {
                guard !["reserve", "surplus"].contains(existing.role) else { throw MoneyCommandError.invalidReference }
            } else {
                guard let name = optionalText(p, "envelopeName"), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MoneyCommandError.invalidReference }
                let e = Envelope(); e.id = envelopeID; e.name = name; e.createdAt = now; context.insert(e); try touch(e, now, writer)
            }
            part("envelope", plan.futureMinor, targetID: envelopeID)
            // Its id names the original purchase. The next actual cycle starts its daily repayment, not a predicted date.
            if plan.repaymentMinor > 0 {
            let repayment = EnvelopePlan(); repayment.id = row.id; repayment.envelopeID = envelopeID; repayment.kind = "repay"; repayment.source = "daily"; repayment.period = "perCycle"
            repayment.perPaycheckMinor = plan.paymentsMinor.first ?? 0; repayment.repaymentTotalMinor = plan.repaymentMinor; repayment.repaymentPaychecks = plan.cycles
            repayment.createdAt = now; context.insert(repayment); try touch(repayment, now, writer)
            }
        }
        try confirm(row, payload: ["allocations": .array(splits)], commandID: id, context: context, now: now, writer: writer)
    }

    private static func optionalText(_ p: [String: MadarCore.JSONValue], _ key: String) -> String? { if case .string(let s) = p[key] { s } else { nil } }
    private static func uuid(_ p: [String: MadarCore.JSONValue], _ key: String) -> UUID? { optionalText(p, key).flatMap(UUID.init(uuidString:)) }
    private static func strings(_ value: MadarCore.JSONValue?) -> [String] { if case .array(let list) = value { list.compactMap { if case .string(let s) = $0 { s } else { nil } } } else { [] } }
    private static func transactionKind(_ kind: BankMessageKind) -> String {
        switch kind {
        case .purchase: "expense"
        case .transferOut, .transferIn: "transfer"
        case .reversal, .refund: "refund"
        case .cashback: "cashback"
        case .bnplInstalment: "repayment"
        default: kind.rawValue
        }
    }
    private static func recordKey(_ row: DataRecord) -> String { row.model + ":" + row.id.uuidString }
    nonisolated static func sum(_ values: [Int]) throws -> Int {
        try values.reduce(0) { total, next in
            let result = total.addingReportingOverflow(next); guard !result.overflow else { throw MoneyCommandError.invalidAmount }; return result.partialValue
        }
    }
    private static func touch<T: MadarRecordModel>(_ row: T, _ now: Date, _ writer: String, deleting: Bool = false) throws {
        var record = try row.record(), stamp = now
        if let previous = record.date("updatedAt") { stamp = StableIdentity.monotonic(now: now, previous: previous) }
        try record.set(stamp, for: "updatedAt"); try record.set(writer, for: "writerID")
        if deleting { try record.set(stamp, for: "deletedAt"); try record.set(stamp, for: "deletionBarrierAt") }
        try row.apply(record)
    }
}
