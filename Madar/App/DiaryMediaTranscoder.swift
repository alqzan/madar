import Foundation
import ImageIO
import AVFoundation
import CoreMedia
import UniformTypeIdentifiers
import MadarCore
import MadarCommands

/// P4 executors for the Day One import: measure one extracted file, then carry out the policy's decision (MediaTranscodePolicy).
/// - Photos go through ImageIO's thumbnail path (orientation baked in, never decoded at full size) and are written straight to a
///   file, as `DiaryPhotoLibrary.scaledCopy` does for camera photos (B1-13).
/// - Videos go through AVAssetExportSession, one at a time (the importer calls this serially), the target preset (540p H.264 by default since 10 Dec 2026), and for the old HEVC 1080p target H.264 1080p if
///   that preset fails. A cancelled task cancels the export, so a pause can restart the clip later.
struct DiaryMediaTranscoder: DayOneMediaTranscoder {
    struct Failure: Error {}

    // MARK: Probe

    func probe(_ file: URL, fallback: MediaItemFacts) async -> MediaItemFacts {
        switch fallback.kind {
        case .photo: return Self.photoFacts(file, fallback)
        case .video: return await Self.videoFacts(file, fallback)
        case .audio:
            var facts = fallback
            if let seconds = try? await AVURLAsset(url: file).load(.duration).seconds, seconds.isFinite, seconds > 0 { facts.durationSeconds = seconds }
            return facts
        case .document, .other: return fallback
        }
    }

    static func photoFacts(_ file: URL, _ fallback: MediaItemFacts) -> MediaItemFacts {
        autoreleasepool {
            var facts = fallback
            guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
                  let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0 else { return facts }
            facts.pixelWidth = width; facts.pixelHeight = height
            if let type = CGImageSourceGetType(source) as String?, let mime = UTType(type)?.preferredMIMEType { facts.contentType = mime }
            return facts
        }
    }

    static func videoFacts(_ file: URL, _ fallback: MediaItemFacts) async -> MediaItemFacts {
        var facts = fallback
        let asset = AVURLAsset(url: file)
        if let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 { facts.durationSeconds = seconds }
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform, frameRate, dataRate, formats, characteristics) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate,
                                                                                                           .estimatedDataRate, .formatDescriptions, .mediaCharacteristics) else { return facts }
        // The policy compares long and short sides, so the rotation only matters for which side is which.
        let shown = size.applying(transform)
        facts.pixelWidth = Int(abs(shown.width).rounded()); facts.pixelHeight = Int(abs(shown.height).rounded())
        if frameRate > 0 { facts.frameRate = Double(frameRate) }
        if dataRate > 0 { facts.estimatedDataRateBitsPerSecond = Double(dataRate) }
        if let format = formats.first {
            switch CMFormatDescriptionGetMediaSubType(format) {
            case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha: facts.videoCodec = .hevc
            case kCMVideoCodecType_H264: facts.videoCodec = .h264
            default: facts.videoCodec = .other
            }
        }
        facts.isHDR = characteristics.contains(.containsHDRVideo)
        return facts
    }

    // MARK: Transcode

    func transcode(_ file: URL, facts: MediaItemFacts, decision: MediaDecision, to output: URL,
                   progress: @escaping @Sendable (Double) -> Void) async throws -> DayOneTranscodeOutput {
        switch decision {
        case let .transcodePhoto(maxLongSide, format, quality):
            try autoreleasepool { try Self.writePhoto(file, maxLongSide: maxLongSide, format: format, quality: quality, to: output) }
            return .init(contentType: format == .jpeg ? "image/jpeg" : "image/heic")
        case let .transcodeVideo(target):
            do { try await Self.export(file, preset: target.exportPresetName, as: .mp4, to: output, progress: progress) }
            catch {
                if Task.isCancelled { throw CancellationError() }
                guard target == .hevc1080 else { throw error }
                // HEVC refused (an unusual source, or no encoder): once more with the H.264 1080p preset.
                try? FileManager.default.removeItem(at: output)
                try await Self.export(file, preset: VideoTarget.h264_1080.exportPresetName, as: .mp4, to: output, progress: progress)
            }
            return .init(contentType: "video/mp4", durationS: await Self.seconds(output))
        case .transcodeAudioAAC:
            try await Self.export(file, preset: AVAssetExportPresetAppleM4A, as: .m4a, to: output, progress: progress)
            return .init(contentType: "audio/mp4", durationS: await Self.seconds(output))
        case .keepOriginal, .skipMissing:
            throw Failure()
        }
    }

    static func writePhoto(_ file: URL, maxLongSide: Int, format: PhotoFormat, quality: Double, to output: URL) throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw Failure() }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxLongSide, kCGImageSourceShouldCacheImmediately: false]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Failure() }
        let type = format == .jpeg ? UTType.jpeg : UTType.heic
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else { throw Failure() }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure() }
    }

    static func export(_ file: URL, preset: String, as type: AVFileType, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: preset) else { throw Failure() }
        session.shouldOptimizeForNetworkUse = true
        // The monitor only reads the session's progress stream; the export itself is awaited below on this task.
        let states = session.states(updateInterval: 0.5)
        let monitor = Task {
            for await state in states {
                if case .exporting(let value) = state { progress(value.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        do { try await session.export(to: output, as: type) }
        catch { if Task.isCancelled { throw CancellationError() }; throw error }
    }

    static func seconds(_ url: URL) async -> Int? {
        guard let value = try? await AVURLAsset(url: url).load(.duration).seconds, value.isFinite, value > 0 else { return nil }
        return max(1, Int(value.rounded()))
    }
}
