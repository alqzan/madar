import Foundation
import CryptoKit

// N01 (§7.3) as amended by RD8: Day One «JSON export» ZIP → a value-type plan. No store access here.
// Field names follow Day One's JSON export: one `<Journal>.json` per journal with `entries`, media files named by
// their md5 in photos/ audios/ videos/ pdfs/, and inline references `dayone-moment://<identifier>` (photos) or
// `dayone-moment:/<kind>/<identifier>` (audio, video, PDF) inside the Markdown text.

public enum DayOneImportError: Error, Equatable, Sendable {
    case noJournal
    case archive(ZIPReaderError)
    /// The import stopped after part of it was saved (a media batch). The batch record holds what was written, so it can be undone.
    case partial(batch: UUID)
    /// A journal JSON above `DayOneParser.journalByteLimit` (P4): parsing it would hold hundreds of MB in memory. Nothing was read.
    case journalTooLarge(name: String, bytes: Int)
    /// The import's own batch record disappeared between two saves (a restore replaced the store). What was saved stays.
    case batchLost
}

public struct DayOneMediaRef: Codable, Equatable, Hashable, Sendable {
    /// Media.kind: photo | audio | video | doc
    public let kind: String
    public let identifier: String?
    public let md5: String?
    public let fileExtension: String
    public let durationS: Int?
    /// Archive member path when the file exists in the ZIP; nil = missing (recorded, never invented).
    public let path: String?
    public let size: Int
    /// More than one different archive member matched this reference. Keep the gap unresolved instead of choosing by ZIP order.
    public var pathAmbiguous: Bool? = nil
    /// True when the Markdown text references it in place.
    public let inline: Bool
    /// Pixel size from the export's JSON (`width`/`height`), when Day One wrote it. Used only for the preview's estimate.
    public var pixelWidth: Int? = nil
    public var pixelHeight: Int? = nil
    /// Media.sourceID: the md5 Day One names the file by, else the identifier.
    public var key: String { md5.flatMap { $0.isEmpty ? nil : $0 } ?? identifier ?? "" }
    public var found: Bool { path != nil }
    public var contentType: String { DayOneParser.mime(fileExtension, kind: kind) }
}

public struct DayOneEntryPlan: Codable, Equatable, Sendable {
    public let sourceID: String
    public let journal: String
    /// Day One creationDate (the event time). Stored as Entry.eventAt.
    public let createdAt: Date
    public let modifiedAt: Date?
    /// The entry's own zone from the export; nil when absent or not a valid identifier.
    public let timeZoneID: String?
    /// Day One all-day entries, or a local 00:00:00 creation time, carry a date without a time.
    public let dateOnly: Bool
    /// Markdown exactly as exported (Entry.textFormat = markdown).
    public let text: String
    public let tags: [String]
    public let starred: Bool
    public let place: String?
    public let latitude: Double?
    public let longitude: Double?
    /// Inline references first in reading order, then the rest in export order.
    public let media: [DayOneMediaRef]
    /// SHA-256 of the entry object re-serialised with sorted keys (key order and whitespace do not matter).
    public let hash: String
    /// The old Madar app's stored day («madarLegacyDay», yyyy-MM-dd), set only by the legacy conversion. MIGRATION.md:
    /// the old date is never recomputed, so it wins over the day boundary. Day One's own exports never carry it.
    public var legacyDay: String? = nil
}

public struct DayOneSkip: Codable, Equatable, Sendable, Error {
    public enum Reason: String, Codable, Sendable { case noIdentity, noDate, empty, duplicateInFile, madarExport }
    public let journal: String
    public let sourceID: String?
    public let reason: Reason
}

public struct DayOneJournalFile: Codable, Equatable, Sendable {
    public let name: String
    public let path: String
    public let size: Int
    /// SHA-256 of the JSON bytes read at plan time, so commit can tell an already archived journal without reading it again.
    public var sha256: String? = nil
}

public struct DayOnePlan: Sendable {
    public let entries: [DayOneEntryPlan]
    public let skipped: [DayOneSkip]
    public let journals: [DayOneJournalFile]
    /// Distinct media across entries (one file can serve several entries), keyed by Media.sourceID.
    public var media: [DayOneMediaRef] {
        var seen = Set<String>(); var result: [DayOneMediaRef] = []
        for item in entries.flatMap(\.media) where seen.insert(item.kind + ":" + item.key).inserted { result.append(item) }
        return result
    }
}

public enum DayOneParser {
    /// A journal JSON above this is refused before it is read (P4): JSONSerialization holds the whole tree, several times the file.
    public static let journalByteLimit = 150 * 1024 * 1024

    /// Builds the plan from the central directory and the journal JSON members only. Media members are never read here: their
    /// sizes come from the directory, so a 90 GB export plans in the time it takes to parse its JSON.
    public static func plan(_ archive: some DayOneArchive, journalByteLimit: Int = DayOneParser.journalByteLimit) throws -> DayOnePlan {
        let files = archive.dayOneMembers.filter { !$0.isDirectory && !$0.isSymbolicLink && !$0.path.hasPrefix("__MACOSX/") && !($0.path.split(separator: "/").last ?? "").hasPrefix("._") }
        // Lookup by file stem, lower-cased: Day One names media files by md5.
        var byStem: [String: [DayOneArchiveMember]] = [:]
        for file in files {
            let name = String(file.path.split(separator: "/").last ?? "")
            let stem = name.contains(".") ? String(name[..<name.lastIndex(of: ".")!]) : name
            byStem[stem.lowercased(), default: []].append(file)
        }
        var entries: [DayOneEntryPlan] = [], skipped: [DayOneSkip] = [], journals: [DayOneJournalFile] = []
        var seen = Set<String>()
        let jsonFiles = files.filter({ $0.path.lowercased().hasSuffix(".json") }).sorted(by: { $0.path < $1.path })
        // Every size is known before anything is read: refuse the whole file at once rather than after the first journals parsed.
        if let big = jsonFiles.first(where: { $0.size > journalByteLimit }) {
            throw DayOneImportError.journalTooLarge(name: String((big.path.split(separator: "/").last ?? "").dropLast(5)), bytes: big.size)
        }
        for file in jsonFiles {
            let bytes: Data
            do { bytes = try archive.readMember(file.path, maxBytes: journalByteLimit) } catch let error as ZIPReaderError { throw DayOneImportError.archive(error) }
            guard let root = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any], let list = root["entries"] as? [Any] else { continue }
            let journalName = String((file.path.split(separator: "/").last ?? "").dropLast(5))
            journals.append(.init(name: journalName, path: file.path, size: file.size, sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()))
            for case let object as [String: Any] in list {
                let parsed = entry(object, journal: journalName, byStem: byStem)
                switch parsed {
                case .failure(let skip): skipped.append(skip)
                case .success(let plan):
                    if !seen.insert(plan.sourceID).inserted { skipped.append(.init(journal: journalName, sourceID: plan.sourceID, reason: .duplicateInFile)); continue }
                    entries.append(plan)
                }
            }
        }
        guard !journals.isEmpty else { throw DayOneImportError.noJournal }
        return .init(entries: entries, skipped: skipped, journals: journals)
    }

    static func entry(_ object: [String: Any], journal: String, byStem: [String: [DayOneArchiveMember]]) -> Result<DayOneEntryPlan, DayOneSkip> {
        guard let uuid = (object["uuid"] as? String)?.trimmingCharacters(in: .whitespaces), !uuid.isEmpty else {
            return .failure(.init(journal: journal, sourceID: nil, reason: .noIdentity))
        }
        guard let created = date(object["creationDate"]) else { return .failure(.init(journal: journal, sourceID: uuid, reason: .noDate)) }
        let zoneID = (object["timeZone"] as? String).flatMap { TimeZone(identifier: $0) != nil ? $0 : nil }
        // Madar's own V10 JSON export uses a deterministic id per day; importing it back would duplicate the diary.
        if let zoneID, let zone = TimeZone(identifier: zoneID) {
            let day = GregorianDay.containing(created, in: zone).description
            let own = SHA256.hash(data: Data(("madar.diary.day." + day).utf8)).prefix(16).map { String(format: "%02X", $0) }.joined()
            if uuid == own { return .failure(.init(journal: journal, sourceID: uuid, reason: .madarExport)) }
        }
        var text = object["text"] as? String ?? ""
        if text.isEmpty, let rich = object["richText"] as? String, let data = rich.data(using: .utf8),
           let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let contents = value["contents"] as? [[String: Any]] {
            text = contents.compactMap { $0["text"] as? String }.joined()
        }
        let inline = DayOneMarkdown.inlineIdentifiers(text)
        var refs: [DayOneMediaRef] = []
        for (field, kind, folder) in [("photos", "photo", "photos"), ("audios", "audio", "audios"), ("videos", "video", "videos"), ("pdfAttachments", "doc", "pdfs")] {
            let items = (object[field] as? [[String: Any]] ?? []).enumerated().sorted { ($0.element["orderInEntry"] as? Int ?? $0.offset) < ($1.element["orderInEntry"] as? Int ?? $1.offset) }.map(\.element)
            for item in items {
                let identifier = item["identifier"] as? String, md5 = item["md5"] as? String
                func candidates(for key: String?) -> [DayOneArchiveMember] {
                    guard let key = key?.lowercased(), !key.isEmpty else { return [] }
                    return byStem[key] ?? []
                }
                func inExpectedFolder(_ members: [DayOneArchiveMember]) -> [DayOneArchiveMember] {
                    members.filter { $0.path.lowercased().hasPrefix(folder + "/") || $0.path.lowercased().contains("/" + folder + "/") }
                }
                let md5Members = candidates(for: md5), identifierMembers = candidates(for: identifier)
                // Day One names files by content hash. Use a same-folder hash first; an identifier path is a
                // fallback only when that export omits the hash-named member. The bytes are still verified later.
                let expectedHashMembers = inExpectedFolder(md5Members)
                let identifierFolderMembers = inExpectedFolder(identifierMembers)
                let possible = !expectedHashMembers.isEmpty ? expectedHashMembers
                    : !identifierFolderMembers.isEmpty ? identifierFolderMembers
                    : !md5Members.isEmpty ? md5Members : identifierMembers
                let distinctPaths = Dictionary(grouping: possible, by: \.path).values.compactMap(\.first).sorted { $0.path < $1.path }
                let file = distinctPaths.count == 1 ? distinctPaths.first : nil
                let fileExtension = ((item["type"] as? String) ?? (item["format"] as? String) ?? file.map { String($0.path.split(separator: ".").last ?? "") } ?? "").lowercased()
                let duration = (item["duration"] as? Double).map { Int($0.rounded()) } ?? item["duration"] as? Int
                refs.append(.init(kind: kind, identifier: identifier, md5: md5, fileExtension: fileExtension, durationS: duration, path: file?.path, size: file?.size ?? 0,
                                  pathAmbiguous: distinctPaths.count > 1,
                                  inline: identifier.map(inline.contains) ?? false,
                                  pixelWidth: positive(item["width"]), pixelHeight: positive(item["height"])))
            }
        }
        // Reading order: inline references in the order the text names them, then the rest as exported.
        let ordered = inline.compactMap { id in refs.first { $0.identifier == id } } + refs.filter { ref in !inline.contains(ref.identifier ?? "\u{0}") }
        var unique: [DayOneMediaRef] = []
        for ref in ordered where !unique.contains(ref) { unique.append(ref) }
        let readable = DayOneMarkdown.readable(text)
        guard !readable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !unique.isEmpty else {
            return .failure(.init(journal: journal, sourceID: uuid, reason: .empty))
        }
        var tags: [String] = []
        for tag in object["tags"] as? [String] ?? [] { let t = tag.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty && !tags.contains(t) { tags.append(t) } }
        let location = object["location"] as? [String: Any]
        let center = (location?["region"] as? [String: Any])?["center"] as? [String: Any]
        let place = placeName([location?["placeName"], location?["localityName"], location?["administrativeArea"]].map { $0 as? String })
        var dateOnly = object["isAllDay"] as? Bool ?? false
        if !dateOnly, let zoneID, let zone = TimeZone(identifier: zoneID) {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
            let parts = calendar.dateComponents([.hour, .minute, .second], from: created)
            dateOnly = parts.hour == 0 && parts.minute == 0 && parts.second == 0
        }
        return .success(.init(sourceID: uuid, journal: journal, createdAt: created, modifiedAt: date(object["modifiedDate"]), timeZoneID: zoneID, dateOnly: dateOnly,
                              text: text, tags: tags, starred: object["starred"] as? Bool ?? false, place: place,
                              latitude: number(location?["latitude"]) ?? number(center?["latitude"]), longitude: number(location?["longitude"]) ?? number(center?["longitude"]),
                              media: unique, hash: hash(object), legacyDay: object["madarLegacyDay"] as? String))
    }

    /// Owner data trial, 24 Oct 2026: Day One's placeName is often a national address («6339 الرين، 19433 - 4090»).
    /// A name with digits is an address, so the locality or region reads better. With only an address, its words are kept
    /// («الرين») and its building and postal numbers dropped; an address of numbers alone gives no place.
    static func placeName(_ candidates: [String?]) -> String? {
        let names = candidates.compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let name = names.first(where: { !$0.contains { $0.isNumber } }) { return name }
        guard let address = names.first else { return nil }
        let parts = address.split(whereSeparator: { $0 == "،" || $0 == "," }).map { part in
            part.split(separator: " ").filter { word in !word.allSatisfy { $0.isNumber || $0 == "-" || $0 == "–" } }.joined(separator: " ")
        }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "، ")
    }
    public static func hash(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let plain = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fractional.date(from: text)
    }
    static func number(_ value: Any?) -> Double? { (value as? Double) ?? (value as? Int).map(Double.init) ?? (value as? NSNumber)?.doubleValue }
    static func positive(_ value: Any?) -> Int? { number(value).flatMap { $0 >= 1 && $0 < 1_000_000 ? Int($0) : nil } }
    public static func mime(_ ext: String, kind: String) -> String {
        switch ext {
        case "jpeg", "jpg": "image/jpeg"; case "png": "image/png"; case "heic": "image/heic"; case "heif": "image/heif"; case "gif": "image/gif"; case "webp": "image/webp"
        case "m4a": "audio/mp4"; case "aac": "audio/aac"; case "mp3": "audio/mpeg"; case "wav": "audio/wav"; case "caf": "audio/x-caf"
        case "mov": "video/quicktime"; case "mp4": "video/mp4"; case "m4v": "video/x-m4v"
        case "pdf": "application/pdf"
        default: kind == "doc" ? "application/pdf" : "application/octet-stream"
        }
    }
}

/// Day key for an imported entry: its creation time in its *original* zone with the current `core.dayStart`
/// (N01, RD8). Without coordinates for a zone other than home, prayer times there are unknown, so the civil
/// date in that zone is used and `dayPolicy` says so. A date-only entry keeps its own date.
public enum DayOneDayKey {
    public struct Resolved: Equatable, Sendable {
        public let day: GregorianDay
        public let timeZoneID: String
        public let policy: String
    }
    public static func resolve(_ entry: DayOneEntryPlan, boundary: DayBoundary, home: ActivePlace, prayerDay: (ActivePlace, GregorianDay) -> PrayerDay?) -> Resolved {
        let zoneID = entry.timeZoneID ?? home.timeZoneID, zone = TimeZone(identifier: zoneID) ?? home.timeZone
        let civil = GregorianDay.containing(entry.createdAt, in: zone)
        if let legacy = entry.legacyDay, let day = try? GregorianDay(legacy) { return .init(day: day, timeZoneID: zoneID, policy: "legacy@0") }
        if entry.dateOnly || boundary == .midnight { return .init(day: civil, timeZoneID: zoneID, policy: "midnight@1") }
        let place: ActivePlace?
        if let lat = entry.latitude, let lon = entry.longitude { place = try? ActivePlace(latitude: lat, longitude: lon, timeZoneID: zoneID) }
        else if zoneID == home.timeZoneID { place = home } else { place = nil }
        guard let place, let today = prayerDay(place, civil),
              let stored = try? MadarDay.resolve(instant: entry.createdAt, place: place, boundary: boundary, prayerDays: [today]) else {
            return .init(day: civil, timeZoneID: zoneID, policy: "midnight@1")
        }
        return .init(day: stored.date, timeZoneID: zoneID, policy: boundary.rawValue + "@1")
    }
}

/// Re-import rule (N01): matched by (source, sourceID). Same hash → skipped. Different hash → «عُدّلت في داي ون»:
/// update by default unless the entry was changed in Madar since import, then keep both.
public enum DayOneMerge {
    public enum Choice: String, Codable, CaseIterable, Sendable { case automatic, update, keepMine, keepBoth }
    public enum Action: String, Codable, Sendable { case add, same, update, keepMine, keepBoth, backfillTags }
    public struct Existing: Equatable, Sendable {
        public let hash: String?
        public let editedInMadar: Bool
        public let tags: [String]?
        public init(hash: String?, editedInMadar: Bool, tags: [String]? = nil) { self.hash = hash; self.editedInMadar = editedInMadar; self.tags = tags }
    }
    public static func action(hash: String, existing: Existing?, choice: Choice = .automatic, incomingTags: [String] = []) -> Action {
        guard let existing else { return .add }
        if existing.hash == hash {
            // V7 Entry rows archived the complete Day One JSON but had no dedicated tag field.
            // Let a user re-import the same export to restore tags without replacing local text edits.
            return existing.tags == nil && !incomingTags.isEmpty ? .backfillTags : .same
        }
        switch choice {
        case .automatic: return existing.editedInMadar ? .keepBoth : .update
        case .update: return .update
        case .keepMine: return .keepMine
        case .keepBoth: return .keepBoth
        }
    }
}

public enum DayOneMarkdown {
    private static let mediaToken = try! NSRegularExpression(pattern: #"!\[[^\]]*\]\(dayone-moment:[^)\s]*\)"#)
    private static let reference = try! NSRegularExpression(pattern: #"dayone-moment:(?://|/[A-Za-z]+/)([A-Za-z0-9-]+)"#)
    private static let heading = try! NSRegularExpression(pattern: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+"#)
    /// Identifiers referenced inline, in reading order, without repeats.
    public static func inlineIdentifiers(_ text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        var result: [String] = []
        for match in reference.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text), !result.contains(String(text[r])) { result.append(String(text[r])) }
        }
        return result
    }
    /// The Markdown with media references and heading markers removed; inline emphasis and escapes stay for the renderer.
    public static func readable(_ markdown: String) -> String {
        var text = mediaToken.stringByReplacingMatches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown), withTemplate: "")
        text = heading.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static let headingLine = try! NSRegularExpression(pattern: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+(.+?)[ \t]*$"#)
    private static let editorMarks = try! NSRegularExpression(pattern: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+\S|\*\*[^*\n]+\*\*|(?<![*\w])\*[^*\s][^*\n]*\*(?![*\w])"#)
    /// OR-13: text written with the editor's heading or emphasis tools is stored as Markdown; anything else stays plain.
    public static func hasEditorMarks(_ text: String) -> Bool {
        editorMarks.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
    /// What the page shows: `readable`, with each heading kept as a bold line instead of dropping its emphasis.
    public static func displayed(_ markdown: String) -> String {
        readable(headingLine.stringByReplacingMatches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown), withTemplate: "**$1**"))
    }
    private static let link = try! NSRegularExpression(pattern: #"(?<!!)\[([^\]\n]+)\]\([^)\s]+\)"#)
    private static let doubledHeading = try! NSRegularExpression(pattern: #"(?m)^([ \t]{0,3}#{1,6}[ \t]+)(?:#{1,6}[ \t]+)+"#)
    private static let emptyHeading = try! NSRegularExpression(pattern: #"(?m)^[ \t]{0,3}#{1,6}[ \t]*$\n?"#)

    /// Review plan 02 §٣: the page and the editors show `displayed(source)`; a correction made there is applied to the
    /// stored Markdown, so the media references (`dayone-moment:`), headings and their order stay where they were.
    /// What cannot be shown (a media reference, a heading marker, a link the rich field drops) is kept, never lost silently.
    public static func applyingDisplayedEdit(_ edited: String, to source: String) -> String {
        let baseline = displayed(source)
        guard edited != baseline else { return source }
        let s = Array(source), d = Array(baseline), e = Array(edited)
        // Which source character each shown character is (nil: the bold marks drawn around a heading).
        var origin = [Int?](repeating: nil, count: d.count)
        let shownFromSource = d.difference(from: s)
        var hidden = Set<Int>(), synthetic = Set<Int>()
        for change in shownFromSource {
            switch change {
            case .remove(let offset, _, _): hidden.insert(offset)
            case .insert(let offset, _, _): synthetic.insert(offset)
            }
        }
        var si = 0
        for k in d.indices where !synthetic.contains(k) {
            while hidden.contains(si) { si += 1 }
            origin[k] = si; si += 1
        }
        // The user's change against what was shown.
        let change = e.difference(from: d)
        var removed = Set<Int>(), inserted = Set<Int>()
        for item in change {
            switch item {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        func position(beforeShown k: Int) -> Int {
            if k > 0, let previous = origin[k - 1] { return previous + 1 }
            if k < d.count, let next = origin[k] { return next }
            var m = k - 1
            while m >= 0 { if let at = origin[m] { return at + 1 }; m -= 1 }
            return 0
        }
        var drop = Set<Int>(), additions: [Int: String] = [:]
        var i = 0, j = 0
        while i < d.count || j < e.count {
            if j < e.count, inserted.contains(j) {
                additions[position(beforeShown: i), default: ""].append(e[j]); j += 1
            } else if i < d.count, removed.contains(i) {
                if let at = origin[i] { drop.insert(at) }
                i += 1
            } else { i += 1; j += 1 }
        }
        // A link whose words survive but whose syntax vanished came back from the rich field, which cannot show links: keep it.
        let ns = NSRange(source.startIndex..., in: source)
        for match in link.matches(in: source, range: ns) {
            guard let whole = Range(match.range, in: source), let label = Range(match.range(at: 1), in: source) else { continue }
            let start = source.distance(from: source.startIndex, to: whole.lowerBound), end = source.distance(from: source.startIndex, to: whole.upperBound)
            let labelStart = source.distance(from: source.startIndex, to: label.lowerBound), labelEnd = source.distance(from: source.startIndex, to: label.upperBound)
            let syntax = Array(start..<labelStart) + Array(labelEnd..<end)
            if syntax.allSatisfy(drop.contains), (labelStart..<labelEnd).contains(where: { !drop.contains($0) }) { drop.subtract(syntax) }
        }
        var output = ""
        for p in 0...s.count {
            if let text = additions[p] { output += text }
            if p < s.count, !drop.contains(p) { output.append(s[p]) }
        }
        // A media reference that stood on its own line stays on its own line.
        for match in mediaToken.matches(in: source, range: ns) {
            guard let r = Range(match.range, in: source) else { continue }
            let token = String(source[r])
            let ownLine = (r.lowerBound == source.startIndex || source[source.index(before: r.lowerBound)] == "\n")
                && (r.upperBound == source.endIndex || source[r.upperBound] == "\n")
            guard ownLine, let at = output.range(of: token) else { continue }
            let after = at.upperBound != output.endIndex && output[at.upperBound] != "\n"
            let before = at.lowerBound != output.startIndex && output[output.index(before: at.lowerBound)] != "\n"
            output = String(output[..<at.lowerBound]) + (before ? "\n" : "") + token + (after ? "\n" : "") + String(output[at.upperBound...])
        }
        // Clean-ups only for marks this edit produced: a heading applied twice, or a heading whose words were all deleted.
        func count(_ regex: NSRegularExpression, _ text: String) -> Int { regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) }
        if count(doubledHeading, source) == 0 {
            output = doubledHeading.stringByReplacingMatches(in: output, range: NSRange(output.startIndex..., in: output), withTemplate: "$1")
        }
        if count(emptyHeading, source) == 0 {
            output = emptyHeading.stringByReplacingMatches(in: output, range: NSRange(output.startIndex..., in: output), withTemplate: "")
        }
        return output
    }

    /// Plain characters (no Markdown syntax) for search and exports.
    public static func plain(_ markdown: String) -> String {
        let readable = readable(markdown)
        guard let attributed = try? AttributedString(markdown: readable, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return readable }
        return String(attributed.characters)
    }
}
