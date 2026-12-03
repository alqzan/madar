import Foundation
import SwiftData
import MadarCore
import MadarData

/// The executor that measures and shrinks one extracted file (P4, 3 Dec 2026). The app's ImageIO/AVFoundation executor implements it;
/// tests pass a fake. Both calls run off the main actor.
public protocol DayOneMediaTranscoder: Sendable {
    /// Facts measured from the file (pixel size, duration, codec, rate, HDR). `fallback` is what the export's JSON and central
    /// directory say; return it, or a copy with the measured fields filled, when the file cannot be read.
    func probe(_ file: URL, fallback: MediaItemFacts) async -> MediaItemFacts
    /// Writes the transcoded medium to `output` (a new path; the caller deletes it on failure). Throws on failure; when the task is
    /// cancelled (the import paused under a video) it throws `CancellationError`.
    func transcode(_ file: URL, facts: MediaItemFacts, decision: MediaDecision, to output: URL,
                   progress: @escaping @Sendable (Double) -> Void) async throws -> DayOneTranscodeOutput
}

public struct DayOneTranscodeOutput: Sendable, Equatable {
    /// The output's own type (image/jpeg, video/mp4 …): the row's contentType.
    public var contentType: String
    /// Whole seconds measured on the output asset, for video and audio.
    public var durationS: Int?
    public init(contentType: String, durationS: Int? = nil) { self.contentType = contentType; self.durationS = durationS }
}

/// Where imported files go, who shrinks them, and the approved targets.
public struct DayOneMediaPipeline: Sendable {
    public let store: MediaFileStore
    public let transcoder: any DayOneMediaTranscoder
    public let settings: MediaTranscodeSettings
    public init(store: MediaFileStore, transcoder: any DayOneMediaTranscoder, settings: MediaTranscodeSettings = .init()) {
        self.store = store; self.transcoder = transcoder; self.settings = settings
    }
}

/// What the import screen shows while it runs.
public struct DayOneImportProgress: Equatable, Sendable {
    public enum Step: String, Sendable { case preparing, photo, video, audio, document, missing, saving, finishing }
    /// Media items handled in this run, of those that needed work (already imported ones are not counted).
    public var done = 0, total = 0
    /// Bytes of originals handled so far, and what they became in the diary.
    public var bytesRead = 0, bytesStored = 0
    /// Bytes of all originals this run will handle.
    public var totalBytes = 0
    public var step: Step = .preparing
    /// Fraction of the current video's export, when the encoder reports it.
    public var stepFraction: Double? = nil
    /// The next item, for the disk check before it starts.
    public var nextBytes = 0, nextEstimatedBytes = 0, nextIsVideo = false
    /// Items that could neither be shrunk nor kept (above 1 GB after a failed transcode).
    public var leftInExport = 0
    /// The import batch this run writes to (set once it is opened), so a stopped run can be continued in the same batch.
    public var batchID: UUID? = nil
    public init() {}
}

public typealias DayOneLeaseBody = @MainActor (ModelContext, Date) async throws -> Void

/// How the import reaches the store and the screen. The app takes its write lease per batch inside `lease` (a fresh context each
/// time, so a restore between batches cannot leave the import writing to a closed store), pauses inside `checkpoint`, and cancels a
/// running video export through `setInterrupt` when the app leaves the foreground.
@MainActor public struct DayOneImportControl {
    public var lease: @MainActor (DayOneLeaseBody) async throws -> Void
    /// Called before every media item, outside any lease. May suspend (paused), or throw `CancellationError` to stop.
    public var checkpoint: @MainActor (DayOneImportProgress) async throws -> Void
    /// Registers the cancel action of the running video export (nil when none runs).
    public var setInterrupt: @MainActor ((@Sendable () -> Void)?) -> Void
    public var progress: @MainActor @Sendable (DayOneImportProgress) -> Void
    /// True when the next checkpoint will pause or stop: the finished items are saved before it, not left in memory.
    public var pausePending: @MainActor (DayOneImportProgress) -> Bool
    public init(lease: @escaping @MainActor (DayOneLeaseBody) async throws -> Void,
                checkpoint: @escaping @MainActor (DayOneImportProgress) async throws -> Void = { _ in },
                setInterrupt: @escaping @MainActor ((@Sendable () -> Void)?) -> Void = { _ in },
                progress: @escaping @MainActor @Sendable (DayOneImportProgress) -> Void = { _ in },
                pausePending: @escaping @MainActor (DayOneImportProgress) -> Bool = { _ in false }) {
        self.lease = lease; self.checkpoint = checkpoint; self.setInterrupt = setInterrupt; self.progress = progress; self.pausePending = pausePending
    }
    /// One context for every batch (tests, and callers that already hold the store).
    public static func single(_ context: ModelContext, now: Date, progress: @escaping @MainActor @Sendable (DayOneImportProgress) -> Void = { _ in }) -> DayOneImportControl {
        .init(lease: { body in try await body(context, now) }, progress: progress)
    }
}
