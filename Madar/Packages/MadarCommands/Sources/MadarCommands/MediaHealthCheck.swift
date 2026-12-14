import Foundation
import SwiftData
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
import MadarCore
import MadarData

/// Whether a stored medium opens: a photo decodes, a video has a picture track and a length, a recording has sound and a length, a PDF
/// has pages. Runs off the main actor. The app and tests use `SystemMediaOpenVerifier`; a test may pass a fake with fixed answers.
public protocol MediaOpenVerifier: Sendable {
    func opens(_ file: URL, kind: String, contentType: String) async -> Bool
}

/// ImageIO and AVFoundation. Store files carry no extension, so each check reads the file through a hard link that names its type.
public struct SystemMediaOpenVerifier: MediaOpenVerifier {
    public init() {}
    public func opens(_ file: URL, kind: String, contentType: String) async -> Bool {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 else { return false }
        let ext = UTType(mimeType: contentType)?.preferredFilenameExtension
            ?? ["photo": "jpg", "video": "mov", "audio": "m4a", "doc": "pdf"][kind] ?? "bin"
        let folder = FileManager.default.temporaryDirectory.appending(path: "MadarOpenCheck-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let named = folder.appending(path: "medium").appendingPathExtension(ext)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? FileManager.default.linkItem(at: file, to: named)) == nil { try FileManager.default.copyItem(at: file, to: named) }
        } catch { return false }
        switch kind {
        case "photo": return Self.imageOpens(named)
        case "video", "audio": return await Self.timedOpens(named, video: kind == "video")
        case "doc":
            if contentType == "application/pdf" { return (CGPDFDocument(named as CFURL)?.numberOfPages ?? 0) > 0 }
            return true
        default: return true
        }
    }
    /// The whole image must be there: a truncated JPEG still decodes partly, so an incomplete source counts as not opening.
    static func imageOpens(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return false }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }
    static func timedOpens(_ url: URL, video: Bool) async -> Bool {
        do { return try await timedOpensThrowing(url, video: video) } catch { return false }
    }
    static func timedOpensThrowing(_ url: URL, video: Bool) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        guard let (readable, duration) = try? await asset.load(.isReadable, .duration), readable, duration.seconds.isFinite, duration.seconds > 0 else { return false }
        guard let tracks = try? await asset.loadTracks(withMediaType: video ? .video : .audio), !tracks.isEmpty else { return false }
        // A file cut short keeps its header (and so its length) but not its last samples: read the final second, packets only (no decoding).
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        let tail = CMTime(seconds: min(1, duration.seconds), preferredTimescale: 600)
        reader.timeRange = CMTimeRange(start: CMTimeSubtract(duration, tail), duration: tail)
        guard reader.startReading() else { return false }
        var read = 0
        while let buffer = output.copyNextSampleBuffer() { read += CMSampleBufferGetNumSamples(buffer) }
        return reader.status == .completed && read > 0
    }
}

/// The open check: right after an import for what it brought in, and over the whole archive on request, in small batches off the main
/// actor, from a stored cursor so it can stop at any point and continue after a relaunch. A file that is not on this device is not
/// checked (and never downloaded for it): its gap reason already says where it is.
@MainActor public enum MediaHealthCheck {
    public struct Item: Sendable {
        public let id: UUID
        let kind: String, contentType: String, sha256: String, size: Int
        let file: URL?, inline: Data?
    }
    /// Kinds a diary page shows. Journal JSON copies (doc rows keyed `dayOne.journal:`) are archive records, not attachments.
    static func checkable(_ row: Media) -> Bool {
        row.state == "ok" && ["photo", "video", "audio", "doc"].contains(row.kind) && !(row.sourceID ?? "").hasPrefix("dayOne.journal:")
    }
    static func items(_ rows: [Media], store: MediaFileStore?) -> [Item] {
        rows.compactMap { row in
            guard checkable(row) else { return nil }
            if row.isFileBacked {
                guard let store, store.exists(sha256: row.sha256, size: row.sizeBytes) else { return nil }
                return Item(id: row.id, kind: row.kind, contentType: row.contentType, sha256: row.sha256, size: row.sizeBytes, file: store.url(sha256: row.sha256), inline: nil)
            }
            guard let data = row.data, !data.isEmpty else { return nil }
            return Item(id: row.id, kind: row.kind, contentType: row.contentType, sha256: row.sha256, size: row.sizeBytes, file: nil, inline: data)
        }
    }
    /// Opens each item off the main actor; returns its check.
    nonisolated public static func verify(_ items: [Item], verifier: any MediaOpenVerifier) async -> [UUID: MediaHealthLedger.Check] {
        var result: [UUID: MediaHealthLedger.Check] = [:]
        for item in items {
            if Task.isCancelled { break }
            var url = item.file, temporary: URL?
            if url == nil, let data = item.inline {
                let path = FileManager.default.temporaryDirectory.appending(path: "MadarOpenCheck-\(UUID().uuidString)")
                if (try? data.write(to: path)) != nil { url = path; temporary = path }
            }
            let opens: Bool
            if let url { opens = await verifier.opens(url, kind: item.kind, contentType: item.contentType) } else { opens = false }
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
            result[item.id] = .init(sha256: item.sha256, size: item.size, opens: opens)
        }
        return result
    }

    public struct Tally: Equatable, Sendable {
        public var opened = 0, failed = 0, notHere = 0
        public init(opened: Int = 0, failed: Int = 0, notHere: Int = 0) { self.opened = opened; self.failed = failed; self.notHere = notHere }
    }

    /// Checks the given media rows now and records the results. Used after an import (its batch's rows) and after a restore.
    @discardableResult
    public static func check(ids: [UUID], context: ModelContext, store: MediaFileStore?, verifier: any MediaOpenVerifier,
                             ledger: inout MediaHealthLedger, batchSize: Int = 20) async throws -> Tally {
        var tally = Tally()
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            try Task.checkCancellation()
            let slice = Array(ids[start..<min(start + batchSize, ids.count)])
            let rows = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { slice.contains($0.id) && $0.deletedAt == nil && $0.mergedInto == nil }))
            let items = items(rows, store: store)
            tally.notHere += rows.filter(checkable).count - items.count
            let results = await Task.detached(priority: .utility) { await verify(items, verifier: verifier) }.value
            for (id, check) in results { ledger.checks[id] = check; if check.opens { tally.opened += 1 } else { tally.failed += 1 } }
            if let store { ledger = try MediaHealthLedger.update(store) { $0.checks.merge(results) { _, new in new } } }
        }
        return tally
    }
    /// The rows of one Day One import batch that hold a file now (what that import brought in).
    public static func importedIDs(batch: UUID, context: ModelContext) throws -> [UUID] {
        let id: UUID? = batch
        var descriptor = FetchDescriptor<Media>(predicate: #Predicate<Media> { $0.importBatchID == id })
        descriptor.propertiesToFetch = [\Media.id, \Media.kind, \Media.sourceID, \Media.state, \Media.deletedAt, \Media.mergedInto]
        let rows = try context.fetch(descriptor).filter { $0.deletedAt == nil && $0.mergedInto == nil && $0.state == "ok" && !($0.sourceID ?? "").hasPrefix("dayOne.journal:") }
        return rows.map(\.id).sorted { $0.uuidString < $1.uuidString }
    }

    private static var scanList: (started: Date?, store: URL?, ids: [UUID])?
    public struct ScanProgress: Equatable, Sendable { public var done: Int; public var total: Int; public var finished: Bool }

    /// Every checkable live row, in id order.
    static func scanIDs(_ context: ModelContext) throws -> [UUID] {
        var descriptor = FetchDescriptor<Media>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && $0.state == "ok" })
        descriptor.propertiesToFetch = [\.id, \.kind, \.sourceID, \.state]
        return try context.fetch(descriptor).filter { ["photo", "video", "audio", "doc"].contains($0.kind) && !($0.sourceID ?? "").hasPrefix("dayOne.journal:") }
            .map(\.id).sorted { $0.uuidString < $1.uuidString }
    }
    /// Starts the full check (or keeps the one under way).
    public static func startScan(_ ledger: inout MediaHealthLedger, now: Date) {
        if ledger.scanCursor == nil { ledger.scanCursor = ""; ledger.scanStartedAt = now; ledger.scanFinishedAt = nil }
    }
    /// One step of the full check: the next `batchSize` rows after the cursor. Saves the ledger with the new cursor, so stopping between
    /// steps (or the app ending) loses nothing; the next step continues after the last row recorded.
    public static func scanStep(context: ModelContext, store: MediaFileStore?, verifier: any MediaOpenVerifier, ledger: inout MediaHealthLedger,
                                now: Date, batchSize: Int = 20) async throws -> ScanProgress {
        // The list of rows is read once per run of the check (keyed by its start), not again for every step.
        let all: [UUID]
        if let cached = scanList, cached.started == ledger.scanStartedAt, cached.store == store?.root { all = cached.ids }
        else { all = try scanIDs(context); scanList = (ledger.scanStartedAt, store?.root, all) }
        guard let cursor = ledger.scanCursor else { return .init(done: all.count, total: all.count, finished: true) }
        let remaining = all.filter { $0.uuidString > cursor }
        let slice = Array(remaining.prefix(batchSize))
        if !slice.isEmpty {
            let rows = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { slice.contains($0.id) }))
            let items = items(rows, store: store)
            let results = await Task.detached(priority: .utility) { await verify(items, verifier: verifier) }.value
            try Task.checkCancellation()   // a stop during the batch keeps the cursor before it: those rows are checked again
            for (id, check) in results { ledger.checks[id] = check }
            ledger.scanCursor = slice.last!.uuidString
        }
        let finished = remaining.count <= slice.count
        if finished { ledger.scanCursor = nil; ledger.scanFinishedAt = now; scanList = nil }
        if let store {
            let (checks, cursor, started, finishedAt) = (ledger.checks, ledger.scanCursor, ledger.scanStartedAt, ledger.scanFinishedAt)
            ledger = try MediaHealthLedger.update(store) { fresh in
                fresh.checks.merge(checks) { _, new in new }; fresh.scanCursor = cursor; fresh.scanStartedAt = started; fresh.scanFinishedAt = finishedAt
            }
        }
        return .init(done: all.count - (remaining.count - slice.count), total: all.count, finished: finished)
    }
}
