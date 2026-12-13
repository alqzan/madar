import AppIntents
import Foundation
import MadarCore
import MadarInbox
import MadarMoney

/// F09: a Shortcuts message automation supplies its content explicitly; Madar never reads SMS.
/// The producer cannot open the store. Its generic dialog never speaks an amount or message text.
struct IngestBankMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "سجّل رسالة بنك في مدار"
    static let description = IntentDescription("يحفظ رسالة البنك للمراجعة في مدار، من أتمتة تختارها في الاختصارات.")
    static let openAppWhenRun = false
    /// Owner, 28 Nov 2026: a bank message that arrives while the phone is locked is still kept. The intent only appends to the
    /// review inbox (protection: until first unlock) and its dialog never speaks the text, so nothing private is shown or read.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    // F09 guide exposes bank intake once the money room is built.
    static let isDiscoverable = true
    @Parameter(title: "نص الرسالة", inputOptions: .init(multiline: true)) var text: String
    @Parameter(title: "المرسل") var sender: String?
    @Parameter(title: "وقت الورود") var receivedAt: Date?
    init() {}
    init(text: String, sender: String? = nil, receivedAt: Date? = nil) { self.text = text; self.sender = sender; self.receivedAt = receivedAt }
    static var parameterSummary: some ParameterSummary { Summary("سجّل رسالة البنك \(\.$text)") }
    /// Dec 2026 (owner stopped the automation because every run spoke): success is silent (a message that is not a movement, such as a
    /// code or an offer, is also dropped without a word). Only a failure speaks, through `MoneyIntentError`'s own text. What the system
    /// itself shows around an automation is not Madar's to control and was not tested here.
    func perform() async throws -> some IntentResult {
        do {
            guard try MoneyInboxCommandWriter.ingest(inbox: Self.inbox(), text: text, sender: sender, receivedAt: receivedAt) != nil else { return .result() }
        } catch MoneyInboxError.invalidPayload { throw MoneyIntentError.invalidMessage }
        await MainActor.run { NotificationCenter.default.post(name: .madarInboxChanged, object: nil) }
        return .result()
    }
    static func inbox() throws -> PendingInbox {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.alqzan.madar2") else { throw MoneyIntentError.openMadar }
        return PendingInbox(directory: group.appending(path: "PendingInbox", directoryHint: .isDirectory))
    }
}

enum MoneyExpenseMethod: String, AppEnum {
    case cash, card, transfer
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "طريقة الدفع")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.cash: "نقدًا", .card: "بطاقة", .transfer: "تحويل"]
}
struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "سجّل مصروفًا في مدار"
    static let description = IntentDescription("يحفظ مصروفًا للمراجعة، وتختار حسابه وتوزيعه داخل مدار.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let isDiscoverable = true
    @Parameter(title: "المبلغ") var amount: String
    @Parameter(title: "العملة (افتراضيًا عملة مدار)") var currency: String?
    @Parameter(title: "التاجر") var merchant: String?
    @Parameter(title: "طريقة الدفع") var method: MoneyExpenseMethod?
    init() {}
    init(amount: String, currency: String? = nil, merchant: String? = nil, method: MoneyExpenseMethod? = nil) {
        self.amount = amount; self.currency = currency; self.merchant = merchant; self.method = method
    }
    static var parameterSummary: some ParameterSummary { Summary("سجّل مصروف \(\.$amount) \(\.$currency)") }
    func perform() async throws -> some IntentResult {
        try enqueue(in: IngestBankMessageIntent.inbox(), defaultCurrency: Self.homeCurrency())
        await MainActor.run { NotificationCenter.default.post(name: .madarInboxChanged, object: nil) }
        return .result()
    }

    func enqueue(in inbox: PendingInbox, defaultCurrency: String) throws {
        let code = currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let currencyCode = code.flatMap { $0.isEmpty ? nil : $0 } ?? defaultCurrency
        guard let exponent = CurrencyExponents.specified.exponent(currencyCode),
              let minor = MoneyAmountInput.minor(BankMessageParser.clean(amount), exponent: exponent), minor > 0 else {
            throw MoneyIntentError.invalidAmount
        }
        try MoneyInboxCommandWriter.logExpense(inbox: inbox, amountMinor: minor, currency: currencyCode, merchant: merchant, method: method?.rawValue)
    }
}
extension LogExpenseIntent {
    /// B2-13: the shortcut defaults to the currency chosen in Madar (`core.currency`), read from the shared defaults, not a hard-coded SAR.
    static func homeCurrency() -> String {
        UserDefaults(suiteName: "group.com.alqzan.madar2")?.string(forKey: "core.currency") ?? "SAR"
    }
}
private enum MoneyIntentError: LocalizedError {
    case invalidMessage, invalidAmount, openMadar
    var errorDescription: String? {
        switch self {
        case .invalidMessage: "مرّر رسالة من حرف إلى ٢٠٠٠ حرف."
        case .invalidAmount: "أدخل مبلغًا موجبًا بعملة مدعومة."
        case .openMadar: "افتح مدار أولًا ثم أعد المحاولة."
        }
    }
}
