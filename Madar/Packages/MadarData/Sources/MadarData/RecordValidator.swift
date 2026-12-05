import Foundation

public enum RecordValidator {
    private struct Dictionary: Decodable { let commonFields: [Field]; let models: [Model] }
    private struct Model: Decodable { let name: String; let fields: [Field] }
    private struct Field: Decodable { let name: String; let type: String; let optional: Bool; let range: [Double?]?; let values: [String]?
        enum CodingKeys: String,CodingKey { case name,type,optional,range,values = "enum" }
    }
    /// One rejected value. `detail` carries the offending value only for fields whose values are a fixed vocabulary or a number
    /// (an enum word, a range): never free text.
    public struct Problem: Equatable, Sendable {
        public let model: String, field: String, detail: String?
        public var description: String { detail.map { "\(model).\(field)=\($0)" } ?? "\(model).\(field)" }
    }
    public static func validate(_ records: [DataRecord]) throws {
        if let first = try problems(records, limit: 1).first { throw first.model.isEmpty ? DataError.unknownModel(first.field) : DataError.invalidValue(first.field) }
    }
    /// The schema migration reports every offending row at once (grouped, so a store with thousands of one kind says it once),
    /// so one failed launch names everything to fix instead of the first row only.
    public static func validateReportingAll(_ records: [DataRecord]) throws {
        let all = try problems(records, limit: Int.max)
        guard !all.isEmpty else { return }
        if let unknown = all.first(where: { $0.model.isEmpty }) { throw DataError.unknownModel(unknown.field) }
        var counts: [String: Int] = [:], order: [String] = []
        for problem in all { let key = problem.description; if counts[key] == nil { order.append(key) }; counts[key, default: 0] += 1 }
        let listed = order.prefix(12).map { "\($0) ×\(counts[$0] ?? 0)" }.joined(separator: "; ")
        throw DataError.invalidValue("\(all.count) rows: \(listed)" + (order.count > 12 ? "; +\(order.count - 12) more" : ""))
    }
    /// Problems in record order; for an unknown model `model` is empty and `field` is the model name.
    static func problems(_ records: [DataRecord], limit: Int) throws -> [Problem] {
        guard let url = Bundle.module.url(forResource:"data-dictionary",withExtension:"json") else { throw DataError.invalidBackup }
        let spec = try JSONDecoder().decode(Dictionary.self,from:Data(contentsOf:url))
        var found: [Problem] = []
        for record in records {
            guard let model = spec.models.first(where: { $0.name == record.model }) else { found.append(Problem(model:"",field:record.model,detail:nil)); if found.count >= limit { return found }; continue }
            let fields = spec.commonFields + model.fields
            func add(_ field: String, _ detail: String? = nil) { found.append(Problem(model:record.model,field:field,detail:detail)) }
            guard Set(record.fields.keys) == Set(fields.map(\.name)) else { add("\(record.model) fields"); if found.count >= limit { return found }; continue }
            let before = found.count
            for field in fields {
                guard let value = record.fields[field.name] else { add(field.name); continue }
                if value == .null { if !field.optional { add(field.name) }; continue }
                if let range = field.range, let number = value.number, (range[0].map { number < $0 } ?? false) || (range[1].map { number > $0 } ?? false) { add(field.name, "\(number)"); continue }
                if let values = field.values {
                    // An array field (weekdays) keeps its words in the elements: each one must be listed, an empty array is fine.
                    if let items = value.array {
                        if let bad = items.first(where: { !values.contains($0.string ?? "") }) { add(field.name, String((bad.string ?? "?").prefix(40))); continue }
                    } else if !values.contains(value.string ?? "") { add(field.name, String((value.string ?? "?").prefix(40))); continue }
                }
                if field.type == "String" || field.type == "String?" { if value.string == nil { add(field.name); continue } }
                if field.type == "[String]" || field.type == "[String]?" { if value.array?.allSatisfy({ $0.string != nil }) != true { add(field.name); continue } }
                if field.type == "Int" || field.type == "Int?" { if !(value.number.map { $0.isFinite && $0.rounded() == $0 && $0 >= Double(Int.min) && $0 < Double(Int.max) } ?? false) { add(field.name); continue } }
                if field.type == "UUID" || field.type == "UUID?" { if UUID(uuidString:value.string ?? "") == nil { add(field.name); continue } }
                if field.name == "dayKey", let text = value.string, !text.isEmpty, text.range(of:"^[0-9]{4}-[0-9]{2}-[0-9]{2}$",options:.regularExpression) == nil { add(field.name) }
            }
            if record.model == "HifzSession", (record.fields["fromAyah"]?.number ?? 0) > (record.fields["toAyah"]?.number ?? 0) { add("HifzSession range") }
            if found.count > before, found.count >= limit { return found }
        }
        return found
    }
}
