import Foundation
import CryptoKit
import Darwin

/// One file in a Day One export, as the central directory describes it. Nothing here holds member bytes.
public struct DayOneArchiveMember: Equatable, Sendable {
    public let path: String
    /// Uncompressed size from the central directory.
    public let size: Int
    public let isDirectory: Bool
    public let isSymbolicLink: Bool
    public init(path: String, size: Int, isDirectory: Bool, isSymbolicLink: Bool) {
        self.path = path; self.size = size; self.isDirectory = isDirectory; self.isSymbolicLink = isSymbolicLink
    }
}

/// What the Day One importer needs from an archive (P4, 3 Dec 2026): the member list, a whole read for a journal JSON only, and a
/// streamed copy of one member into a file. `StreamingZIPArchive` reads a 90 GB export in place; `ZIPReader` keeps small in-memory
/// archives (the old app's converted diary, tests) working.
public protocol DayOneArchive: Sendable {
    var dayOneMembers: [DayOneArchiveMember] { get }
    /// Reads one member whole. Refuses a member larger than `maxBytes` before reading any of it.
    func readMember(_ path: String, maxBytes: Int) throws -> Data
    /// Streams one member into a new file (never overwrites) and returns its size and SHA-256. Removes the partial file on failure.
    func extractMember(_ path: String, to url: URL) throws -> (bytes: Int, sha256: String)
}

extension StreamingZIPArchive: DayOneArchive {
    public var dayOneMembers: [DayOneArchiveMember] {
        members.map { .init(path: $0.path, size: $0.size, isDirectory: $0.isDirectory, isSymbolicLink: $0.isSymbolicLink) }
    }
    public func readMember(_ path: String, maxBytes: Int) throws -> Data {
        guard let member = member(named: path) else { throw ZIPReaderError.corrupt }
        return try read(member, maxBytes: maxBytes)
    }
    public func extractMember(_ path: String, to url: URL) throws -> (bytes: Int, sha256: String) {
        guard let member = member(named: path) else { throw ZIPReaderError.corrupt }
        return try extract(member, to: url)
    }
}

extension ZIPReader: DayOneArchive {
    public var dayOneMembers: [DayOneArchiveMember] {
        members.map { .init(path: $0.path, size: $0.size, isDirectory: $0.isDirectory, isSymbolicLink: $0.isSymbolicLink) }
    }
    public func readMember(_ path: String, maxBytes: Int) throws -> Data {
        guard let member = member(path) else { throw ZIPReaderError.corrupt }
        guard member.size <= maxBytes else { throw ZIPReaderError.tooLarge }
        return try read(member)
    }
    public func extractMember(_ path: String, to url: URL) throws -> (bytes: Int, sha256: String) {
        guard let member = member(path) else { throw ZIPReaderError.corrupt }
        let bytes = try read(member)
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw ZIPIOError(code: errno) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do { try handle.write(contentsOf: bytes); try handle.close() } catch { try? handle.close(); try? FileManager.default.removeItem(at: url); throw error }
        return (bytes.count, SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
}

// MARK: - Estimate inputs and Arabic amounts

extension DayOneMediaRef {
    /// What the export itself says about this file, before it is opened: the central directory's size, the JSON's type, pixel size
    /// and duration. The executor replaces these with measured facts at import time.
    public var transcodeFacts: MediaItemFacts {
        let guess: MediaKindGuess
        switch kind {
        case "photo": guess = .photo
        case "video": guess = .video
        case "audio": guess = .audio
        case "doc": guess = .document
        default: guess = MediaTranscodePolicy.classify(contentType: contentType, fileExtension: fileExtension)
        }
        let ext = fileExtension.isEmpty ? (path.map { ($0 as NSString).pathExtension.lowercased() } ?? "") : fileExtension
        return MediaItemFacts(kind: guess, contentType: contentType, fileExtension: ext, bytes: size,
                              pixelWidth: pixelWidth, pixelHeight: pixelHeight, durationSeconds: durationS.map(Double.init))
    }
}

extension ImportPreflight {
    /// The reserve kept free while an import runs: 2 GiB, the same floor `requiredFreeBytes` uses.
    public static let runningReserveBytes = 2 * 1_073_741_824
    /// Mid-import check, before each item: pause when the next item (its original while it is being read, then its output) would
    /// eat into the reserve. Unknown free space never pauses.
    public static func shouldPause(availableBytes: Int?, nextItemBytes: Int, nextItemEstimatedOutputBytes: Int) -> Bool {
        guard let availableBytes else { return false }
        return availableBytes < runningReserveBytes + nextItemBytes + nextItemEstimatedOutputBytes
    }
}

/// Amounts the import screens show, in the owner's numerals: «٩٤ غ.ب»، «٤٥٠ م.ب»، «قرابة ٢–٣ ساعات». Decimal units (1 GB = 10⁹ bytes), as
/// the Files app and the iPhone storage screen count them, so the numbers match what the owner sees there.
public enum DayOneImportText {
    public static func bytes(_ value: Int, digits: MadarNumberFormatter) -> String {
        let gb = Double(value) / 1_000_000_000, mb = Double(value) / 1_000_000
        if gb >= 10 { return digits.string(Int(gb.rounded())) + " غ.ب" }
        if gb >= 1 {
            let tenths = Int((gb * 10).rounded())
            return (tenths % 10 == 0 ? digits.string(tenths / 10) : digits.string(tenths / 10) + "٫" + digits.string(tenths % 10)) + " غ.ب"
        }
        if mb >= 1 { return digits.string(Int(mb.rounded())) + " م.ب" }
        return "أقل من " + digits.string(1) + " م.ب"
    }

    /// A duration as a plain range a person can plan around: under an hour in minutes (rounded up to five), else whole hours with a
    /// quarter's margin on top, because the estimate is rough and heat slows the phone.
    public static func duration(_ seconds: Double, digits: MadarNumberFormatter) -> String {
        if seconds < 60 { return "أقل من دقيقة" }
        if seconds < 3_600 {
            let minutes = max(5, Int((seconds / 60 / 5).rounded(.up)) * 5)
            return minutes >= 60 ? "قرابة ساعة" : "قرابة " + digits.string(minutes) + (minutes <= 10 ? " دقائق" : " دقيقة")
        }
        let hours = seconds / 3_600
        let low = max(1, Int(hours.rounded(.down)))
        let high = max(low + 1, Int((hours * 1.25).rounded(.up)))
        if low == 1 && high == 2 { return "قرابة ساعة إلى ساعتين" }
        let noun = (3...10).contains(high) ? "ساعات" : "ساعة"
        return "قرابة " + digits.string(low) + "–" + digits.string(high) + " " + noun
    }
}
