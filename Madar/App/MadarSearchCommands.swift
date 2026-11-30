import Foundation
import MadarCore
import MadarMoney

/// Owner, 30 Nov 2026 («البحث يصير أوامر», from a post on command menus): «ابحث في مدار» also does things. What is typed is
/// read as a command when it plainly is one — an amount, «سطر …», «ورد» — and offered above the search results, so a tap
/// does it without first finding the room. Nothing runs while typing: each command waits for its own tap, the expense
/// opens its sheet prefilled for review, and a hidden room offers no command.
struct MadarSearchCommand: Identifiable, Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case open(URL)
        case diaryLine(String)
    }
    let id: String
    let room: MadarSearchHit.Room
    let icon: String
    let title: String
    let detail: String
    let action: Action
}

enum MadarSearchCommands {
    /// Examples shown before anything is typed; a tap writes the example into the field.
    static func examples(rooms: Set<MadarSearchHit.Room>) -> [(room: MadarSearchHit.Room, text: String)] {
        [(MadarSearchHit.Room.mal, "مصروف قهوة ١٥"), (.notes, "سطر: يوم هادئ"), (.quran, "ورد")].filter { rooms.contains($0.room) }
    }

    static func commands(for raw: String, rooms: Set<MadarSearchHit.Room>, currencyExponent: Int?) -> [MadarSearchCommand] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return [] }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let first = CaptureRouter.fold(words.first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ":،"))
        var result: [MadarSearchCommand] = []

        if rooms.contains(.mal), let expense = expense(text), let exponent = currencyExponent,
           let minor = MoneyAmountInput.minor(expense.amount, exponent: exponent), minor > 0 {
            var parts = URLComponents(string: "madar://mal/add")!
            parts.queryItems = [URLQueryItem(name: "amount", value: String(minor))] + (expense.merchant.isEmpty ? [] : [URLQueryItem(name: "merchant", value: expense.merchant)])
            if let url = parts.url {
                result.append(.init(id: "expense", room: .mal, icon: "MadarMoney", title: "سجّل مصروف " + expense.amount + (expense.merchant.isEmpty ? "" : " — " + expense.merchant),
                                    detail: "تفتح ورقة المصروف لتراجعه قبل الحفظ", action: .open(url)))
            }
        }
        if rooms.contains(.notes), ["سطر", "اكتب"].contains(first) {
            let line = String(text.dropFirst(words[0].count)).trimmingCharacters(in: CharacterSet(charactersIn: " :،").union(.whitespacesAndNewlines))
            if line.isEmpty {
                result.append(.init(id: "diary-write", room: .notes, icon: "square.and.pencil", title: "اكتب في صفحة اليوم",
                                    detail: "تفتح المذكرات على اليوم", action: .open(URL(string: "madar://notes/write?day=today")!)))
            } else {
                result.append(.init(id: "diary-line", room: .notes, icon: "text.append", title: "أضف إلى صفحة اليوم: «" + line + "»",
                                    detail: "سطر في مذكرات اليوم", action: .diaryLine(line)))
            }
        }
        if rooms.contains(.quran), ["ورد", "وردي", "راجع", "مراجعه", "تسميع"].contains(first) {
            result.append(.init(id: "quran-wird", room: .quran, icon: "MadarQuran", title: "ابدأ ورد اليوم",
                                detail: "تفتح جلسة الورد في القرآن", action: .open(URL(string: "madar://quran/session/wird")!)))
        }
        return result
    }

    /// «مصروف قهوة ١٥» and «قهوة ١٥» as the capture understands them, and also an amount first: «١٥ قهوة» or «١٥».
    static func expense(_ text: String) -> (amount: String, merchant: String)? {
        if case .moneyExpense(let amount, let merchant) = CaptureRouter.route(text) { return (amount, merchant) }
        guard let regex = try? NSRegularExpression(pattern: #"^(?:مصروف[:\s]+)?([0-9٠-٩۰-۹]+(?:[٫.][0-9٠-٩۰-۹]+)?)(?:\s+(.{1,80}))?$"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let amount = Range(match.range(at: 1), in: text) else { return nil }
        let merchant = Range(match.range(at: 2), in: text).map { String(text[$0]).trimmingCharacters(in: .whitespaces) } ?? ""
        return (String(text[amount]), merchant)
    }
}
