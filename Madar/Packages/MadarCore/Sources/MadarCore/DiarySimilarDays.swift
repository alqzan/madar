import Foundation

/// «يومٌ يشبه هذا اليوم» (owner, 29 Nov 2026): while a day is being written, the past day whose words are closest to it.
/// On-device and plain: Arabic words are normalised (DiarySearchParser.normalize), the article and joined particles are
/// stripped, common words are dropped, and days are compared by TF-IDF cosine. A match needs at least two shared words,
/// so one common word never makes two days "similar". People and places weigh double (owner, 29 Nov 2026: «الكلمات والموضوع
/// والأشخاص والأماكن»): a word after «مع»، «عند»، «بيت»، «أبو»، «أم»… is a person, and a day's saved place (and any draft word that
/// names one) is a place. One shared person or place counts as two shared words.
public enum DiarySimilarDays {
    public struct Match: Equatable, Sendable {
        public let day: GregorianDay
        public let score: Double
        /// The shared words, most telling first (as they appear after normalisation).
        public let shared: [String]
    }

    /// Fewer meaningful words than this in the draft: too early to compare.
    public static let minimumDraftWords = 3
    public static let minimumSharedWords = 2
    public static let threshold = 0.12

    private static let stopwords: Set<String> = Set([
        "في", "من", "على", "الى", "إلى", "عن", "مع", "هذا", "هذه", "ذلك", "تلك", "هذي", "الذي", "التي", "الذين", "اللي", "ما", "ماذا",
        "لا", "لم", "لن", "قد", "كان", "كانت", "كنت", "يكون", "ان", "أن", "إن", "انا", "أنا", "نحن", "هو", "هي", "هم", "انت", "أنت",
        "كل", "بعد", "قبل", "ثم", "او", "أو", "يا", "اليوم", "يوم", "شي", "شيء", "جدا", "جداً", "كثير", "كثيرا", "بس", "عند", "حتى",
        "لكن", "كيف", "متى", "وين", "هنا", "هناك", "الحين", "ايش", "وش", "مره", "مرة", "بين", "فيه", "فيها", "منه", "منها", "عليه",
        "عليها", "له", "لها", "لي", "لنا", "لهم", "به", "بها", "اني", "إني", "انه", "أنه", "انها", "أنها", "غير", "ايضا", "أيضا",
        "لان", "لأن", "عشان", "حيث", "اذا", "إذا", "لو", "الا", "إلا", "وقت", "صار", "صارت", "يعني", "طيب", "كذا", "مثل", "نفس",
    ].map(DiarySearchParser.normalize).map(strip))

    /// Words that introduce a person or a place: «طلعنا مع خالد»، «عشاء عند أبو سعد»، «رحنا بيت جدتي».
    private static let markers: Set<String> = Set(["مع", "عند", "بيت", "ابو", "أبو", "ام", "أم", "عمي", "خالي", "عمتي", "خالتي", "اخوي", "أخوي", "اختي", "أختي", "صديقي", "صاحبي", "مدينة", "مدينه", "حي", "مطعم", "مقهى", "كافيه"].map(DiarySearchParser.normalize))
    static let entityWeight = 2.0

    /// The people and places a text names: the word after a marker («مع سارة» → «سار»), as `words` would spell it.
    public static func entities(_ text: String) -> Set<String> {
        let pieces = DiarySearchParser.normalize(text).split { !$0.isLetter }.map(String.init)
        var found: Set<String> = []
        for (i, piece) in pieces.enumerated().dropFirst() where markers.contains(pieces[i - 1]) || markers.contains(strip(pieces[i - 1])) {
            let word = strip(piece)
            if word.count >= 3, !stopwords.contains(word), !stopwords.contains(piece), !markers.contains(piece) { found.insert(word) }
        }
        return found
    }

    /// The meaningful words of a text, in order, normalised and stripped of the article and joined particles.
    public static func words(_ text: String) -> [String] {
        let normalized = DiarySearchParser.normalize(text)
        let pieces = normalized.split { !$0.isLetter }
        return pieces.compactMap { piece in
            let word = strip(String(piece))
            guard word.count >= 3, !stopwords.contains(word), !stopwords.contains(String(piece)) else { return nil }
            return word
        }
    }

    /// «والبحر» → «بحر», «بالسيارة» → «سياره», «للمدرسة» → «مدرسه», «سيارات» → «سيار»: the same word whatever joins it.
    static func strip(_ word: String) -> String {
        var w = word
        for prefix in ["وبال", "وال", "فال", "بال", "كال", "لل", "ال"] where w.hasPrefix(prefix) && w.count - prefix.count >= 3 {
            w.removeFirst(prefix.count); break
        }
        if w.count >= 5, let first = w.first, first == "و" || first == "ف" { w.removeFirst() }
        for suffix in ["ات", "ون", "ين", "ها", "هم", "نا"] where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            w.removeLast(suffix.count); break
        }
        if w.hasSuffix("ه"), w.count >= 4 { w.removeLast() }
        // The accusative ending («تقريرًا» → «تقريرا») is the same word as «تقرير».
        else if w.hasSuffix("ا"), w.count >= 4 { w.removeLast() }
        return w
    }

    /// The closest past day to `draft`, or nil when none shares enough. `days` maps each day to all of its written text.
    /// `places` holds each day's saved place names (from its entries), which count as places of that day.
    public static func best(for draft: String, among days: [GregorianDay: String], places: [GregorianDay: [String]] = [:], excluding: Set<GregorianDay> = []) -> Match? {
        let draftWords = words(draft)
        guard Set(draftWords).count >= minimumDraftWords else { return nil }
        let placeWords: [GregorianDay: Set<String>] = places.mapValues { Set($0.flatMap(words)) }
        let knownPlaces = placeWords.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let documents: [(GregorianDay, [String: Int], Set<String>)] = days.compactMap { day, text in
            guard !excluding.contains(day) else { return nil }
            let dayPlaces = placeWords[day] ?? []
            let counts = Dictionary((words(text) + dayPlaces).map { ($0, 1) }, uniquingKeysWith: +)
            return counts.isEmpty ? nil : (day, counts, entities(text).union(dayPlaces))
        }
        let draftEntities = entities(draft).union(draftWords.filter(knownPlaces.contains))
        guard !documents.isEmpty else { return nil }
        var frequency: [String: Int] = [:]
        for (_, counts, _) in documents { for word in counts.keys { frequency[word, default: 0] += 1 } }
        let total = Double(documents.count + 1)
        func idf(_ word: String) -> Double { log(total / Double((frequency[word] ?? 0) + 1)) + 1 }
        func vector(_ counts: [String: Int], _ names: Set<String>) -> [String: Double] {
            counts.reduce(into: [:]) { $0[$1.key] = (1 + log(Double($1.value))) * idf($1.key) * (names.contains($1.key) ? entityWeight : 1) }
        }
        func norm(_ v: [String: Double]) -> Double { sqrt(v.values.reduce(0) { $0 + $1 * $1 }) }
        let query = vector(Dictionary(draftWords.map { ($0, 1) }, uniquingKeysWith: +), draftEntities)
        let queryNorm = norm(query)
        var best: Match?
        for (day, counts, names) in documents {
            let v = vector(counts, names)
            let shared = query.keys.filter { v[$0] != nil }
            let sharedNames = shared.filter { draftEntities.contains($0) || names.contains($0) }.count
            guard shared.count + sharedNames >= minimumSharedWords else { continue }
            let dot = shared.reduce(0.0) { $0 + query[$1]! * v[$1]! }
            let score = dot / (queryNorm * norm(v))
            guard score >= threshold else { continue }
            // Ties go to the more recent day, so the answer is stable.
            if best == nil || score > best!.score || (score == best!.score && day > best!.day) {
                best = Match(day: day, score: score, shared: shared.sorted { idf($0) > idf($1) || (idf($0) == idf($1) && $0 < $1) })
            }
        }
        return best
    }
}
