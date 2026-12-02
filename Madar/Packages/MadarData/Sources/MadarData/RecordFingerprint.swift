import Foundation
import CryptoKit

enum RecordFingerprint {
    static func key(_ record: DataRecord) -> String { "\(record.model):\(record.id.uuidString):\(record.fields["mergedInto"]?.string ?? "")" }
    static func hash(_ records: [DataRecord]) throws -> String {
        let values = try records.map { record in try JSONValue.object(["model":.string(record.model),"fields":.object(record.fields)]).canonicalData() }
        let sorted = values.sorted { $0.lexicographicallyPrecedes($1) }
        var digest = SHA256()
        let newline = Data([0x0a])
        for value in sorted {
            digest.update(data: value)
            digest.update(data: newline)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
    /// Match each unchanged row once, including duplicates in older stores.
    static func changeCount(from existing: [DataRecord], to planned: [DataRecord]) -> Int {
        var previous = Dictionary(grouping: existing, by: key)
        return planned.count { record in
            let identity = key(record)
            guard let index = previous[identity]?.firstIndex(of: record) else { return true }
            previous[identity]?.remove(at: index)
            return false
        }
    }
}
