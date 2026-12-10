import Foundation

/// Import-time transcoding policy for media in a Day One export.
///
/// This file only decides and estimates. The ImageIO and AVFoundation executors live elsewhere and
/// report a failed transcode back through `MediaTranscodePolicy.decideOnFailure`.
///
/// HDR: `MediaItemFacts.isHDR` does not change any decision. An HDR HEVC export follows the same
/// rule as an SDR one; whether the 1080p preset keeps HDR metadata must be checked on a device
/// before HDR gets its own branch.

public enum PhotoFormat: String, Codable, Sendable, Equatable, CaseIterable {
    case jpeg, heic
}

public enum VideoTarget: String, Codable, Sendable, Equatable, CaseIterable {
    /// Owner-approved default: HEVC at 1080p, mp4 container.
    case hevc1080
    /// Fallback for devices or exports where HEVC is not available.
    case h264_1080
    /// Owner 7 Dec 2026: saving space matters more than sharpness, so videos are shrunk to 720p (H.264 mp4: the system has no HEVC 720p preset).
    case h264_720
    /// Owner 10 Dec 2026: «ابي ضغط عالي» for the videos too, so 540p (H.264 mp4, the system's 960×540 preset).
    case h264_540

    /// AVAssetExportSession preset name for this target.
    public var exportPresetName: String {
        switch self {
        case .hevc1080: "AVAssetExportPresetHEVC1920x1080"
        case .h264_1080: "AVAssetExportPreset1920x1080"
        case .h264_720: "AVAssetExportPreset1280x720"
        case .h264_540: "AVAssetExportPreset960x540"
        }
    }
}

/// Owner-approved defaults. Every value is a user-visible rule, so changing one is a rule change
/// and needs a `docs/DECISIONS.md` row.
public struct MediaTranscodeSettings: Codable, Sendable, Equatable {
    /// Longest side of a transcoded photo: 1280 px (owner 10 Dec 2026: a modest quality is fine, space matters most; was 2048, precedent B1-13).
    public var photoMaxLongSide: Int
    /// Output format of a transcoded photo. JPEG by default.
    public var photoFormat: PhotoFormat
    /// JPEG quality 0.60 (owner 10 Dec 2026; was 0.85).
    public var photoJPEGQuality: Double
    /// HEIC quality 0.70, the owner-approved HEIC setting at the same size.
    public var photoHEICQuality: Double
    /// A photo whose longest side is at most this (and whose bytes are within `keepPhotoMaxBytes`) is kept as is.
    public var keepPhotoMaxLongSide: Int
    /// 600 kB: a photo this small at 2048 px is not worth re-encoding.
    public var keepPhotoMaxBytes: Int
    /// 1 MB: a PNG this small is kept; a larger PNG is converted like a photo.
    public var pngKeepMaxBytes: Int
    /// A transcode must save at least 20% of the input, or the original is kept.
    public var minimumSavingFraction: Double
    public var videoTarget: VideoTarget
    /// Target video rate at the 30 fps reference: 3 Mbit/s (720p), about 22 MB per minute.
    public var videoTargetBitsPerSecond: Double
    /// Frame rate above this does not raise the target rate further (2x at 60 fps).
    public var videoFrameRateCap: Double
    /// Already-HEVC videos up to 1920 on the long side and 1080 on the short side may be kept.
    public var keepVideoMaxLongSide: Int
    public var keepVideoMaxShortSide: Int
    /// An HEVC source may be kept only when its rate is at most 1.2 times the target rate.
    public var keepVideoMaxRateRatio: Double
    /// Audio above 50 MB may be re-encoded to AAC; smaller audio is kept.
    public var audioAACThresholdBytes: Int
    /// After a failed transcode, the original is kept up to 1 GB; larger files are recorded as missing.
    public var failureKeepMaxBytes: Int

    public init(
        photoMaxLongSide: Int = 1280,
        photoFormat: PhotoFormat = .jpeg,
        photoJPEGQuality: Double = 0.60,
        photoHEICQuality: Double = 0.70,
        keepPhotoMaxLongSide: Int = 1280,
        keepPhotoMaxBytes: Int = 200_000,
        pngKeepMaxBytes: Int = 1_000_000,
        minimumSavingFraction: Double = 0.20,
        videoTarget: VideoTarget = .h264_540,
        videoTargetBitsPerSecond: Double = 1_500_000,
        videoFrameRateCap: Double = 60,
        keepVideoMaxLongSide: Int = 960,
        keepVideoMaxShortSide: Int = 540,
        keepVideoMaxRateRatio: Double = 1.2,
        audioAACThresholdBytes: Int = 50_000_000,
        failureKeepMaxBytes: Int = 1_000_000_000
    ) {
        self.photoMaxLongSide = photoMaxLongSide
        self.photoFormat = photoFormat
        self.photoJPEGQuality = photoJPEGQuality
        self.photoHEICQuality = photoHEICQuality
        self.keepPhotoMaxLongSide = keepPhotoMaxLongSide
        self.keepPhotoMaxBytes = keepPhotoMaxBytes
        self.pngKeepMaxBytes = pngKeepMaxBytes
        self.minimumSavingFraction = minimumSavingFraction
        self.videoTarget = videoTarget
        self.videoTargetBitsPerSecond = videoTargetBitsPerSecond
        self.videoFrameRateCap = videoFrameRateCap
        self.keepVideoMaxLongSide = keepVideoMaxLongSide
        self.keepVideoMaxShortSide = keepVideoMaxShortSide
        self.keepVideoMaxRateRatio = keepVideoMaxRateRatio
        self.audioAACThresholdBytes = audioAACThresholdBytes
        self.failureKeepMaxBytes = failureKeepMaxBytes
    }
}

public enum MediaKindGuess: String, Codable, Sendable, Equatable, CaseIterable {
    case photo, video, audio, document, other
}

public enum VideoCodec: String, Codable, Sendable, Equatable, CaseIterable {
    case hevc, h264, other, unknown
}

/// Facts about one exported item. Sizes are bytes; rates are bits per second.
public struct MediaItemFacts: Sendable, Equatable {
    public var kind: MediaKindGuess
    public var contentType: String?
    public var fileExtension: String
    public var bytes: Int
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var durationSeconds: Double?
    public var videoCodec: VideoCodec?
    public var estimatedDataRateBitsPerSecond: Double?
    public var frameRate: Double?
    public var isHDR: Bool?

    public init(
        kind: MediaKindGuess,
        contentType: String? = nil,
        fileExtension: String,
        bytes: Int,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        durationSeconds: Double? = nil,
        videoCodec: VideoCodec? = nil,
        estimatedDataRateBitsPerSecond: Double? = nil,
        frameRate: Double? = nil,
        isHDR: Bool? = nil
    ) {
        self.kind = kind
        self.contentType = contentType
        self.fileExtension = fileExtension
        self.bytes = bytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.durationSeconds = durationSeconds
        self.videoCodec = videoCodec
        self.estimatedDataRateBitsPerSecond = estimatedDataRateBitsPerSecond
        self.frameRate = frameRate
        self.isHDR = isHDR
    }
}

public enum KeepReason: String, Codable, Sendable, Equatable, CaseIterable {
    /// A photo or PNG is already small enough.
    case smallEnough
    /// GIF animation would be lost by a still-image transcode.
    case animation
    /// The video is already HEVC within the target size and rate.
    case alreadyEfficient
    /// The estimated output does not save the minimum fraction.
    case wouldNotSave
    /// A photo without pixel dimensions cannot be estimated.
    case unknownDimensions
    /// Audio at or under the AAC threshold, and documents, are kept as they are.
    case keptAsIs
    /// The type is not one the importer knows; kept.
    case unknownType
    /// The transcode failed and the file is small enough to keep.
    case transcodeFailed
}

public enum MediaDecision: Sendable, Equatable {
    case keepOriginal(reason: KeepReason)
    case transcodePhoto(maxLongSide: Int, format: PhotoFormat, quality: Double)
    case transcodeVideo(target: VideoTarget)
    case transcodeAudioAAC
    /// The transcode failed and the file is too large to keep; the import summary lists it as «بقي في تصدير Day One».
    case skipMissing
}

/// Content type and extension of a transcoded output.
public struct OutputFileFacts: Sendable, Equatable {
    public let contentType: String
    public let fileExtension: String
}

public enum MediaTranscodePolicy {
    // Estimator constants. They are rough on purpose: they drive the import preview and the
    // keep-or-transcode choice only. The executor measures the real output.

    /// JPEG at quality 0.85 lands near 0.4 to 0.6 bytes per output pixel for camera photos; 0.5 is the midpoint.
    static let jpegBytesPerPixel = 0.5
    /// JPEG at quality 0.65 to 0.8 lands near 0.3 bytes per output pixel.
    static let jpegSavingBytesPerPixel = 0.3
    /// JPEG below 0.65 (the space-saving default, 0.60) lands near 0.2 bytes per output pixel.
    static let jpegTightBytesPerPixel = 0.2
    /// HEIC at quality 0.70 is assumed to take about 60% of the JPEG bytes (0.3 per pixel).
    static let heicBytesPerPixel = 0.3
    /// AAC export rate for the audio estimate: 128 kbit/s, the usual default for speech and music.
    static let aacBitsPerSecond = 128_000.0
    /// Used when an audio duration is unknown: assume AAC keeps a quarter of the bytes.
    static let unknownAudioOutputFraction = 0.25
    /// Used when a video's source rate is unknown: assume the 1080p export halves the bytes.
    static let unknownVideoOutputFraction = 0.5
    /// The reference frame rate for the target video rate.
    static let referenceFrameRate = 30.0

    // Preview timing. Photos and documents are cheap; video transcodes at 6x realtime (spec);
    // with no duration, input is assumed to move at 10 MB/s.
    static let secondsPerPhoto = 0.1
    static let secondsPerAudioOrDocument = 0.01
    static let videoRealtimeSpeed = 6.0
    static let fallbackBytesPerSecond = 10_000_000.0

    // MARK: Decisions

    public static func decide(_ facts: MediaItemFacts, settings: MediaTranscodeSettings) -> MediaDecision {
        switch facts.kind {
        case .photo:
            return decidePhoto(facts, settings: settings)
        case .video:
            return decideVideo(facts, settings: settings)
        case .audio:
            return facts.bytes > settings.audioAACThresholdBytes ? .transcodeAudioAAC : .keepOriginal(reason: .keptAsIs)
        case .document:
            return .keepOriginal(reason: .keptAsIs)
        case .other:
            return .keepOriginal(reason: .unknownType)
        }
    }

    /// A failed transcode keeps the original when it is small enough, and otherwise records it as missing.
    public static func decideOnFailure(_ facts: MediaItemFacts, settings: MediaTranscodeSettings) -> MediaDecision {
        facts.bytes <= settings.failureKeepMaxBytes ? .keepOriginal(reason: .transcodeFailed) : .skipMissing
    }

    private static func decidePhoto(_ facts: MediaItemFacts, settings: MediaTranscodeSettings) -> MediaDecision {
        // GIF is kept because re-encoding to a still image loses the animation.
        if isFormat(facts, ext: "gif", mime: "image/gif") {
            return .keepOriginal(reason: .animation)
        }
        // PNG keeps its own, larger budget: a small PNG is kept whatever its size in pixels.
        if isFormat(facts, ext: "png", mime: "image/png"), facts.bytes <= settings.pngKeepMaxBytes {
            return .keepOriginal(reason: .smallEnough)
        }
        guard let width = facts.pixelWidth, let height = facts.pixelHeight, width > 0, height > 0 else {
            return .keepOriginal(reason: .unknownDimensions)
        }
        if max(width, height) <= settings.keepPhotoMaxLongSide, facts.bytes <= settings.keepPhotoMaxBytes {
            return .keepOriginal(reason: .smallEnough)
        }
        let transcode = MediaDecision.transcodePhoto(
            maxLongSide: settings.photoMaxLongSide,
            format: settings.photoFormat,
            quality: settings.photoFormat == .jpeg ? settings.photoJPEGQuality : settings.photoHEICQuality
        )
        let estimate = estimatedOutputBytes(facts, decision: transcode, settings: settings)
        if !saves(estimate, of: facts.bytes, settings: settings) {
            return .keepOriginal(reason: .wouldNotSave)
        }
        return transcode
    }

    private static func decideVideo(_ facts: MediaItemFacts, settings: MediaTranscodeSettings) -> MediaDecision {
        // isHDR is deliberately ignored here; see the file header.
        if facts.videoCodec == .hevc,
           let width = facts.pixelWidth, let height = facts.pixelHeight,
           max(width, height) <= settings.keepVideoMaxLongSide,
           min(width, height) <= settings.keepVideoMaxShortSide,
           let rate = sourceRate(facts),
           rate <= settings.keepVideoMaxRateRatio * videoTargetRate(facts, settings: settings) {
            return .keepOriginal(reason: .alreadyEfficient)
        }
        let transcode = MediaDecision.transcodeVideo(target: settings.videoTarget)
        let estimate = estimatedOutputBytes(facts, decision: transcode, settings: settings)
        if !saves(estimate, of: facts.bytes, settings: settings) {
            return .keepOriginal(reason: .wouldNotSave)
        }
        return transcode
    }

    /// True when the estimate is at least `minimumSavingFraction` smaller than the input.
    private static func saves(_ estimate: Int, of bytes: Int, settings: MediaTranscodeSettings) -> Bool {
        Double(estimate) <= Double(bytes) * (1 - settings.minimumSavingFraction)
    }

    // MARK: Estimates

    /// The estimated output size for a decision. A kept original is its own size; a missing file is 0.
    public static func estimatedOutputBytes(_ facts: MediaItemFacts, decision: MediaDecision, settings: MediaTranscodeSettings) -> Int {
        switch decision {
        case .keepOriginal:
            return facts.bytes
        case .skipMissing:
            return 0
        case let .transcodePhoto(maxLongSide, format, quality):
            return estimatedPhotoBytes(facts, maxLongSide: maxLongSide, format: format, quality: quality)
        case .transcodeVideo:
            return estimatedVideoBytes(facts, settings: settings)
        case .transcodeAudioAAC:
            return estimatedAudioBytes(facts)
        }
    }

    private static func estimatedPhotoBytes(_ facts: MediaItemFacts, maxLongSide: Int, format: PhotoFormat, quality: Double) -> Int {
        let bytesPerPixel = format == .heic ? heicBytesPerPixel : (quality >= 0.8 ? jpegBytesPerPixel : quality >= 0.65 ? jpegSavingBytesPerPixel : jpegTightBytesPerPixel)
        guard let width = facts.pixelWidth, let height = facts.pixelHeight, width > 0, height > 0 else {
            // No dimensions: fall back to the JPEG-per-byte guess. Photos without dimensions are kept by `decide`.
            return Int(Double(facts.bytes) * jpegBytesPerPixel)
        }
        let scale = min(1.0, Double(maxLongSide) / Double(max(width, height)))
        let outWidth = (Double(width) * scale).rounded()
        let outHeight = (Double(height) * scale).rounded()
        return Int(outWidth * outHeight * bytesPerPixel)
    }

    /// Target rate at this frame rate: 8 Mbit/s at 30 fps, scaled linearly up to the frame-rate cap.
    static func videoTargetRate(_ facts: MediaItemFacts, settings: MediaTranscodeSettings) -> Double {
        let frameRate = facts.frameRate.flatMap { $0 > 0 ? $0 : nil } ?? referenceFrameRate
        return settings.videoTargetBitsPerSecond * min(frameRate, settings.videoFrameRateCap) / referenceFrameRate
    }

    /// The source rate: the stated rate, or bytes over duration when only the duration is known.
    static func sourceRate(_ facts: MediaItemFacts) -> Double? {
        if let rate = facts.estimatedDataRateBitsPerSecond, rate > 0 { return rate }
        if let duration = facts.durationSeconds, duration > 0, facts.bytes > 0 { return Double(facts.bytes) * 8 / duration }
        return nil
    }

    /// The output rate is the lower of the source rate and the target, so bytes scale by that ratio.
    private static func estimatedVideoBytes(_ facts: MediaItemFacts, settings: MediaTranscodeSettings) -> Int {
        guard facts.bytes > 0, let rate = sourceRate(facts), rate > 0 else {
            return Int(Double(facts.bytes) * unknownVideoOutputFraction)
        }
        let outputRate = min(rate, videoTargetRate(facts, settings: settings))
        return Int(Double(facts.bytes) * outputRate / rate)
    }

    private static func estimatedAudioBytes(_ facts: MediaItemFacts) -> Int {
        guard let duration = facts.durationSeconds, duration > 0 else {
            return Int(Double(facts.bytes) * unknownAudioOutputFraction)
        }
        return min(facts.bytes, Int(duration * aacBitsPerSecond / 8))
    }

    // MARK: Output and classification

    /// The content type and extension a transcode produces. Nil for kept or missing files.
    public static func outputFormat(for decision: MediaDecision) -> OutputFileFacts? {
        switch decision {
        case let .transcodePhoto(_, format, _):
            format == .jpeg
                ? OutputFileFacts(contentType: "image/jpeg", fileExtension: "jpg")
                : OutputFileFacts(contentType: "image/heic", fileExtension: "heic")
        case .transcodeVideo:
            OutputFileFacts(contentType: "video/mp4", fileExtension: "mp4")
        case .transcodeAudioAAC:
            OutputFileFacts(contentType: "audio/mp4", fileExtension: "m4a")
        case .keepOriginal, .skipMissing:
            nil
        }
    }

    /// The kind of an item. The extension wins; the MIME type is used only when the extension is unknown.
    public static func classify(contentType: String?, fileExtension: String) -> MediaKindGuess {
        if let kind = kindByExtension[normalizedExtension(fileExtension)] {
            return kind
        }
        if let mime = contentType?.lowercased().components(separatedBy: ";").first?.trimmingCharacters(in: .whitespaces),
           let kind = kindByMIME[mime] {
            return kind
        }
        return .other
    }

    private static let kindByExtension: [String: MediaKindGuess] = {
        var table: [String: MediaKindGuess] = [:]
        for ext in ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tiff", "tif", "dng", "bmp"] { table[ext] = .photo }
        for ext in ["mov", "mp4", "m4v", "3gp", "avi", "mkv", "mpg", "mpeg"] { table[ext] = .video }
        for ext in ["m4a", "mp3", "wav", "aac", "caf", "aiff", "amr"] { table[ext] = .audio }
        for ext in ["pdf", "json", "txt"] { table[ext] = .document }
        return table
    }()

    private static let kindByMIME: [String: MediaKindGuess] = {
        var table: [String: MediaKindGuess] = [:]
        for mime in ["image/jpeg", "image/png", "image/gif", "image/heic", "image/heif", "image/webp", "image/tiff",
                     "image/x-adobe-dng", "image/dng", "image/bmp", "image/x-ms-bmp"] { table[mime] = .photo }
        for mime in ["video/quicktime", "video/mp4", "video/x-m4v", "video/3gpp", "video/x-msvideo",
                     "video/x-matroska", "video/mpeg"] { table[mime] = .video }
        for mime in ["audio/mp4", "audio/x-m4a", "audio/mpeg", "audio/mp3", "audio/wav", "audio/x-wav", "audio/aac",
                     "audio/x-caf", "audio/x-aiff", "audio/aiff", "audio/amr"] { table[mime] = .audio }
        for mime in ["application/pdf", "application/json", "text/plain"] { table[mime] = .document }
        return table
    }()

    private static func normalizedExtension(_ ext: String) -> String {
        var value = ext.lowercased()
        if value.hasPrefix(".") { value.removeFirst() }
        return value
    }

    private static func isFormat(_ facts: MediaItemFacts, ext: String, mime: String) -> Bool {
        normalizedExtension(facts.fileExtension) == ext || facts.contentType?.lowercased() == mime
    }
}

/// Import preflight: how much free space the import needs before it starts.
public enum ImportPreflight {
    /// Required free bytes = output + optional backup copy + largest original member + largest output member + reserve.
    /// The reserve is the larger of 2 GiB and 5% of the output, so a small import still keeps a margin.
    public static func requiredFreeBytes(
        estimatedOutputBytes: Int,
        largestOriginalMemberBytes: Int,
        largestEstimatedOutputBytes: Int,
        backupCopyBytes: Int?
    ) -> Int {
        let twoGiB = 2 * 1_073_741_824
        let reserve = max(twoGiB, estimatedOutputBytes / 20)
        return estimatedOutputBytes + (backupCopyBytes ?? 0) + largestOriginalMemberBytes + largestEstimatedOutputBytes + reserve
    }

    public static func canProceed(availableBytes: Int, required: Int) -> Bool {
        availableBytes >= required
    }

    public static func estimate(_ items: [MediaItemFacts], settings: MediaTranscodeSettings) -> ImportEstimate {
        var sourceBytes = 0
        var outputBytes = 0
        var photoCount = 0, videoCount = 0, audioCount = 0, documentCount = 0, keptCount = 0
        var seconds = 0.0
        var largestOriginal = 0
        var largestOutput = 0

        for item in items {
            let decision = MediaTranscodePolicy.decide(item, settings: settings)
            let itemOutput = MediaTranscodePolicy.estimatedOutputBytes(item, decision: decision, settings: settings)
            sourceBytes += item.bytes
            outputBytes += itemOutput
            largestOriginal = max(largestOriginal, item.bytes)
            largestOutput = max(largestOutput, itemOutput)
            if case .keepOriginal = decision { keptCount += 1 }

            switch item.kind {
            case .photo:
                photoCount += 1
                seconds += MediaTranscodePolicy.secondsPerPhoto
            case .video:
                videoCount += 1
                seconds += videoSeconds(item)
            case .audio:
                audioCount += 1
                seconds += MediaTranscodePolicy.secondsPerAudioOrDocument
            case .document, .other:
                // Documents and unrecognised files are both kept as they are, so they share a count.
                documentCount += 1
                seconds += MediaTranscodePolicy.secondsPerAudioOrDocument
            }
        }

        return ImportEstimate(
            sourceBytes: sourceBytes,
            estimatedOutputBytes: outputBytes,
            photoCount: photoCount,
            videoCount: videoCount,
            audioCount: audioCount,
            documentCount: documentCount,
            keptOriginalCount: keptCount,
            estimatedSeconds: seconds,
            requiredFreeBytes: requiredFreeBytes(
                estimatedOutputBytes: outputBytes,
                largestOriginalMemberBytes: largestOriginal,
                largestEstimatedOutputBytes: largestOutput,
                backupCopyBytes: nil
            )
        )
    }

    /// Video time at 6x realtime; with no duration, the bytes at 10 MB/s.
    private static func videoSeconds(_ item: MediaItemFacts) -> Double {
        if let duration = item.durationSeconds, duration > 0 {
            return duration / MediaTranscodePolicy.videoRealtimeSpeed
        }
        return Double(item.bytes) / MediaTranscodePolicy.fallbackBytesPerSecond
    }
}

public struct ImportEstimate: Sendable, Equatable {
    public var sourceBytes: Int
    public var estimatedOutputBytes: Int
    public var photoCount: Int
    public var videoCount: Int
    public var audioCount: Int
    /// Documents and unrecognised files together.
    public var documentCount: Int
    public var keptOriginalCount: Int
    public var estimatedSeconds: Double
    public var requiredFreeBytes: Int
}
