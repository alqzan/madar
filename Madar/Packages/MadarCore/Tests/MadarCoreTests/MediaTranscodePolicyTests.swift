import Testing
@testable import MadarCore

/// Expected values are computed by hand from the approved targets (2048 px, JPEG 0.85, 20% saving,
/// HEVC 1080p at 8 Mbit/s for 30 fps with the 2x cap at 60 fps, 1.2x keep ratio, 50 MB audio threshold,
/// 1 GB failure keep). Nothing here calls the code under test to produce an expectation.
@Suite struct MediaTranscodePolicyTests {
    /// The first approved video rule (HEVC 1080p, 8 Mbit/s): the hand-computed cases below were written for it, so it is built here explicitly.
    private let settings = MediaTranscodeSettings(videoTarget: .hevc1080, videoTargetBitsPerSecond: 8_000_000, keepVideoMaxLongSide: 1920, keepVideoMaxShortSide: 1080)
    /// Owner 7 Dec 2026: videos shrink to 720p (H.264, 3 Mbit/s at 30 fps); everything else as before.
    private let saving = MediaTranscodeSettings()
    private let gib = 1_073_741_824

    private func photo(_ w: Int?, _ h: Int?, bytes: Int, ext: String = "jpg", mime: String? = "image/jpeg") -> MediaItemFacts {
        MediaItemFacts(kind: .photo, contentType: mime, fileExtension: ext, bytes: bytes, pixelWidth: w, pixelHeight: h)
    }

    private func video(
        _ w: Int, _ h: Int, bytes: Int, rate: Double?, duration: Double? = 60,
        codec: VideoCodec, fps: Double? = 30, hdr: Bool? = nil
    ) -> MediaItemFacts {
        MediaItemFacts(
            kind: .video, contentType: "video/quicktime", fileExtension: "mov", bytes: bytes,
            pixelWidth: w, pixelHeight: h, durationSeconds: duration, videoCodec: codec,
            estimatedDataRateBitsPerSecond: rate, frameRate: fps, isHDR: hdr
        )
    }

    @Test func missingVideoWithZeroBytesAndADurationEstimatesZeroWithoutCrashing() {
        let facts = video(1920, 1080, bytes: 0, rate: nil, duration: 30, codec: .h264)
        #expect(MediaTranscodePolicy.estimatedOutputBytes(facts, decision: .transcodeVideo(target: .hevc1080), settings: settings) == 0)
    }

    // MARK: Photos

    @Test func largePhotoIsTranscodedToJPEG2048() {
        // 4032x3024 -> 2048x1536 = 3,145,728 px x 0.5 B/px = 1,572,864 <= 0.8 x 3,200,000 = 2,560,000.
        let facts = photo(4032, 3024, bytes: 3_200_000)
        #expect(MediaTranscodePolicy.decide(facts, settings: settings) == .transcodePhoto(maxLongSide: 2048, format: .jpeg, quality: 0.85))
        #expect(MediaTranscodePolicy.estimatedOutputBytes(facts, decision: .transcodePhoto(maxLongSide: 2048, format: .jpeg, quality: 0.85), settings: settings) == 1_572_864)
    }

    @Test func smallPhotoIsKept() {
        // 1600 <= 2048 and 400,000 <= 600,000.
        #expect(MediaTranscodePolicy.decide(photo(1600, 1200, bytes: 400_000), settings: settings) == .keepOriginal(reason: .smallEnough))
    }

    @Test func photoWithinSizeButNotSavingIsKept() {
        // 2048x1536 is not resized; estimate 1,572,864 > 0.8 x 900,000 = 720,000, so the saving is too small.
        #expect(MediaTranscodePolicy.decide(photo(2048, 1536, bytes: 900_000), settings: settings) == .keepOriginal(reason: .wouldNotSave))
    }

    @Test func photoWithoutDimensionsIsKept() {
        #expect(MediaTranscodePolicy.decide(photo(nil, nil, bytes: 5_000_000), settings: settings) == .keepOriginal(reason: .unknownDimensions))
    }

    @Test func gifIsAlwaysKeptForAnimation() {
        let gif = MediaItemFacts(kind: .photo, contentType: "image/gif", fileExtension: "gif", bytes: 8_000_000, pixelWidth: 1000, pixelHeight: 1000)
        #expect(MediaTranscodePolicy.decide(gif, settings: settings) == .keepOriginal(reason: .animation))
    }

    @Test func pngUnderOneMegabyteIsKeptAndLargerPNGIsConverted() {
        let small = photo(3000, 2000, bytes: 600_000, ext: "png", mime: "image/png")
        #expect(MediaTranscodePolicy.decide(small, settings: settings) == .keepOriginal(reason: .smallEnough))
        // 3000x2000 -> 2048x1365 = 2,795,520 px x 0.5 = 1,397,760 <= 0.8 x 4,000,000.
        let large = photo(3000, 2000, bytes: 4_000_000, ext: "png", mime: "image/png")
        #expect(MediaTranscodePolicy.decide(large, settings: settings) == .transcodePhoto(maxLongSide: 2048, format: .jpeg, quality: 0.85))
    }

    @Test func heicPhotoIsConvertedLikeAnyPhoto() {
        let heic = photo(4032, 3024, bytes: 3_000_000, ext: "heic", mime: "image/heic")
        #expect(MediaTranscodePolicy.decide(heic, settings: settings) == .transcodePhoto(maxLongSide: 2048, format: .jpeg, quality: 0.85))
    }

    @Test func heicOutputSettingUsesQuality070AndHEICEstimate() {
        var heicSettings = settings
        heicSettings.photoFormat = .heic
        let facts = photo(4032, 3024, bytes: 3_200_000)
        let decision = MediaTranscodePolicy.decide(facts, settings: heicSettings)
        #expect(decision == .transcodePhoto(maxLongSide: 2048, format: .heic, quality: 0.70))
        // 2048 x 1536 = 3,145,728 px x 0.3 B/px = 943,718.4 -> 943,718.
        #expect(MediaTranscodePolicy.estimatedOutputBytes(facts, decision: decision, settings: heicSettings) == 943_718)
    }

    @Test func unknownImageTypeIsKept() {
        let svg = MediaItemFacts(kind: .other, contentType: "image/svg+xml", fileExtension: "svg", bytes: 50_000)
        #expect(MediaTranscodePolicy.decide(svg, settings: settings) == .keepOriginal(reason: .unknownType))
    }

    // MARK: Videos

    @Test func theDefaultVideoRuleIs720pAt3Mbps() {
        #expect(saving.videoTarget == .h264_720); #expect(saving.videoTarget.exportPresetName == "AVAssetExportPreset1280x720")
        #expect(saving.videoTargetBitsPerSecond == 3_000_000); #expect(saving.keepVideoMaxLongSide == 1280); #expect(saving.keepVideoMaxShortSide == 720)
    }

    @Test func aFullHDVideoIsShrunkTo720pAndTheEstimateFollowsTheNewRate() {
        // 1080p H.264 at 16 Mbit/s, 60 s = 120,000,000 bytes. Target 3 Mbit/s at 30 fps: 3/16 of the bytes = 22,500,000.
        let facts = video(1920, 1080, bytes: 120_000_000, rate: 16_000_000, codec: .h264, fps: 30)
        #expect(MediaTranscodePolicy.decide(facts, settings: saving) == .transcodeVideo(target: .h264_720))
        #expect(MediaTranscodePolicy.estimatedOutputBytes(facts, decision: .transcodeVideo(target: .h264_720), settings: saving) == 22_500_000)
    }

    @Test func aHEVC1080pVideoAt7MbpsIsNoLongerKeptButA720pHEVCAt2Mbps5IsKept() {
        let big = video(1920, 1080, bytes: 52_500_000, rate: 7_000_000, codec: .hevc, fps: 30)
        #expect(MediaTranscodePolicy.decide(big, settings: saving) == .transcodeVideo(target: .h264_720))
        let small = video(1280, 720, bytes: 18_750_000, rate: 2_500_000, codec: .hevc, fps: 30)
        #expect(MediaTranscodePolicy.decide(small, settings: saving) == .keepOriginal(reason: .alreadyEfficient))
    }

    @Test func fourKHEVC60fpsIsTranscodedToHEVC1080() {
        // Source 50 Mbit/s; target at 60 fps = 8 Mbit/s x 60/30 = 16 Mbit/s. Output 16/50 = 0.32 of 375,000,000 = 120,000,000.
        let facts = video(3840, 2160, bytes: 375_000_000, rate: 50_000_000, codec: .hevc, fps: 60)
        #expect(MediaTranscodePolicy.decide(facts, settings: settings) == .transcodeVideo(target: .hevc1080))
        #expect(MediaTranscodePolicy.estimatedOutputBytes(facts, decision: .transcodeVideo(target: .hevc1080), settings: settings) == 120_000_000)
    }

    @Test func hdrFlagDoesNotChangeTheDecision() {
        let sdr = video(3840, 2160, bytes: 375_000_000, rate: 50_000_000, codec: .hevc, fps: 60, hdr: false)
        let hdr = video(3840, 2160, bytes: 375_000_000, rate: 50_000_000, codec: .hevc, fps: 60, hdr: true)
        #expect(MediaTranscodePolicy.decide(sdr, settings: settings) == MediaTranscodePolicy.decide(hdr, settings: settings))
    }

    @Test func hevc1080At7MbpsIsAlreadyEfficient() {
        // 7,000,000 <= 1.2 x 8,000,000 = 9,600,000.
        let facts = video(1920, 1080, bytes: 52_500_000, rate: 7_000_000, codec: .hevc, fps: 30)
        #expect(MediaTranscodePolicy.decide(facts, settings: settings) == .keepOriginal(reason: .alreadyEfficient))
    }

    @Test func frameRateRaisesTheTargetSoTheSameHEVCRateIsKeptAt60fps() {
        // 14 Mbit/s at 30 fps: 14,000,000 > 9,600,000, so it is transcoded.
        // 60 fps: target 16,000,000 x 1.2 = 19,200,000 >= 14,000,000, so it is kept.
        let at30 = video(1920, 1080, bytes: 105_000_000, rate: 14_000_000, codec: .hevc, fps: 30)
        let at60 = video(1920, 1080, bytes: 105_000_000, rate: 14_000_000, codec: .hevc, fps: 60)
        #expect(MediaTranscodePolicy.decide(at30, settings: settings) == .transcodeVideo(target: .hevc1080))
        #expect(MediaTranscodePolicy.decide(at60, settings: settings) == .keepOriginal(reason: .alreadyEfficient))
    }

    @Test func h264At16MbpsIsTranscoded() {
        // Output 8,000,000 / 16,000,000 = 0.5 of 120,000,000 = 60,000,000 <= 96,000,000.
        let facts = video(1920, 1080, bytes: 120_000_000, rate: 16_000_000, codec: .h264, fps: 30)
        #expect(MediaTranscodePolicy.decide(facts, settings: settings) == .transcodeVideo(target: .hevc1080))
    }

    @Test func h264At720pAt3MbpsIsKeptBecauseOutputWouldNotSave() {
        // Output min(3, 8) = 3 Mbit/s, so the estimate equals the input: no 20% saving.
        let facts = video(1280, 720, bytes: 22_500_000, rate: 3_000_000, codec: .h264, fps: 30)
        #expect(MediaTranscodePolicy.decide(facts, settings: settings) == .keepOriginal(reason: .wouldNotSave))
    }

    @Test func videoRateFallsBackToBytesOverDuration() {
        // No stated rate: 22,500,000 bytes x 8 / 60 s = 3,000,000 bit/s, the same case as above.
        let facts = video(1280, 720, bytes: 22_500_000, rate: nil, codec: .h264, fps: 30)
        #expect(MediaTranscodePolicy.decide(facts, settings: settings) == .keepOriginal(reason: .wouldNotSave))
    }

    @Test func h264TargetSettingIsUsedForTheVideoTarget() {
        var fallback = settings
        fallback.videoTarget = .h264_1080
        let facts = video(1920, 1080, bytes: 120_000_000, rate: 16_000_000, codec: .h264, fps: 30)
        #expect(MediaTranscodePolicy.decide(facts, settings: fallback) == .transcodeVideo(target: .h264_1080))
        #expect(VideoTarget.hevc1080.exportPresetName == "AVAssetExportPresetHEVC1920x1080")
        #expect(VideoTarget.h264_1080.exportPresetName == "AVAssetExportPreset1920x1080")
    }

    @Test func videoTranscodeFailureKeepsSmallFilesAndSkipsLargeOnes() {
        let small = video(1920, 1080, bytes: 400_000_000, rate: 16_000_000, codec: .h264)
        let large = video(1920, 1080, bytes: 3_000_000_000, rate: 16_000_000, codec: .h264)
        #expect(MediaTranscodePolicy.decideOnFailure(small, settings: settings) == .keepOriginal(reason: .transcodeFailed))
        #expect(MediaTranscodePolicy.decideOnFailure(large, settings: settings) == .skipMissing)
    }

    // MARK: Audio and documents

    @Test func smallAudioIsKeptAndLargeAudioIsTranscodedToAAC() {
        let small = MediaItemFacts(kind: .audio, contentType: "audio/mp4", fileExtension: "m4a", bytes: 4_000_000, durationSeconds: 120)
        let large = MediaItemFacts(kind: .audio, contentType: "audio/mp4", fileExtension: "m4a", bytes: 80_000_000, durationSeconds: 3000)
        #expect(MediaTranscodePolicy.decide(small, settings: settings) == .keepOriginal(reason: .keptAsIs))
        #expect(MediaTranscodePolicy.decide(large, settings: settings) == .transcodeAudioAAC)
        // 3000 s x 128,000 bit/s / 8 = 48,000,000 bytes.
        #expect(MediaTranscodePolicy.estimatedOutputBytes(large, decision: .transcodeAudioAAC, settings: settings) == 48_000_000)
    }

    @Test func pdfIsKeptAsIs() {
        let pdf = MediaItemFacts(kind: .document, contentType: "application/pdf", fileExtension: "pdf", bytes: 100_000)
        #expect(MediaTranscodePolicy.decide(pdf, settings: settings) == .keepOriginal(reason: .keptAsIs))
    }

    @Test func outputFormatsMatchTheDecision() {
        #expect(MediaTranscodePolicy.outputFormat(for: .transcodePhoto(maxLongSide: 2048, format: .jpeg, quality: 0.85))
            == OutputFileFacts(contentType: "image/jpeg", fileExtension: "jpg"))
        #expect(MediaTranscodePolicy.outputFormat(for: .transcodePhoto(maxLongSide: 2048, format: .heic, quality: 0.70))
            == OutputFileFacts(contentType: "image/heic", fileExtension: "heic"))
        #expect(MediaTranscodePolicy.outputFormat(for: .transcodeVideo(target: .hevc1080))
            == OutputFileFacts(contentType: "video/mp4", fileExtension: "mp4"))
        #expect(MediaTranscodePolicy.outputFormat(for: .transcodeAudioAAC)
            == OutputFileFacts(contentType: "audio/mp4", fileExtension: "m4a"))
        #expect(MediaTranscodePolicy.outputFormat(for: .keepOriginal(reason: .smallEnough)) == nil)
        #expect(MediaTranscodePolicy.outputFormat(for: .skipMissing) == nil)
    }

    // MARK: Classification

    @Test func classifyUsesTheExtensionFirstThenTheMIMEType() {
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "JPG") == .photo)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: ".heif") == .photo)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "dng") == .photo)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "mov") == .video)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "3gp") == .video)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "caf") == .audio)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "amr") == .audio)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "json") == .document)
        #expect(MediaTranscodePolicy.classify(contentType: nil, fileExtension: "svg") == .other)
        #expect(MediaTranscodePolicy.classify(contentType: "image/jpeg; charset=binary", fileExtension: "") == .photo)
        #expect(MediaTranscodePolicy.classify(contentType: "video/quicktime", fileExtension: "bin") == .video)
        #expect(MediaTranscodePolicy.classify(contentType: "application/octet-stream", fileExtension: "xyz") == .other)
    }

    // MARK: Preflight

    @Test func requiredFreeBytesUsesTheTwoGiBReserveForSmallOutputs() {
        // 20 + 15 + 1 + 0.5 + reserve max(2, 5% of 20 = 1) = 2 GiB -> 38.5 GiB.
        let required = ImportPreflight.requiredFreeBytes(
            estimatedOutputBytes: 20 * gib,
            largestOriginalMemberBytes: gib,
            largestEstimatedOutputBytes: gib / 2,
            backupCopyBytes: 15 * gib
        )
        #expect(required == 77 * gib / 2)
    }

    @Test func requiredFreeBytesUsesFivePercentWhenItIsLarger() {
        // 5% of 100 GiB = 5 GiB > 2 GiB, so reserve = 5 GiB; no backup, no members -> 105 GiB.
        let required = ImportPreflight.requiredFreeBytes(
            estimatedOutputBytes: 100 * gib,
            largestOriginalMemberBytes: 0,
            largestEstimatedOutputBytes: 0,
            backupCopyBytes: nil
        )
        #expect(required == 105 * gib)
    }

    @Test func canProceedComparesAvailableAgainstRequired() {
        #expect(ImportPreflight.canProceed(availableBytes: 10, required: 10))
        #expect(!ImportPreflight.canProceed(availableBytes: 9, required: 10))
    }

    // MARK: Estimate

    @Test func estimateTotalsAHandComputedList() {
        // Photo 4032x3024 3,200,000 -> transcode, output 1,572,864, 0.1 s.
        // Photo 1600x1200 400,000 -> kept, output 400,000, 0.1 s.
        // Audio m4a 4,000,000 -> kept, 0.01 s.
        // Video 1920x1080 HEVC 7 Mbit/s 60 s, 52,500,000 bytes -> kept, output 52,500,000, 60/6 = 10 s.
        // PDF 100,000 -> kept, 0.01 s.
        let items = [
            photo(4032, 3024, bytes: 3_200_000),
            photo(1600, 1200, bytes: 400_000),
            MediaItemFacts(kind: .audio, contentType: "audio/mp4", fileExtension: "m4a", bytes: 4_000_000, durationSeconds: 120),
            video(1920, 1080, bytes: 52_500_000, rate: 7_000_000, codec: .hevc, fps: 30),
            MediaItemFacts(kind: .document, contentType: "application/pdf", fileExtension: "pdf", bytes: 100_000),
        ]
        let estimate = ImportPreflight.estimate(items, settings: settings)
        #expect(estimate.sourceBytes == 60_200_000)
        #expect(estimate.estimatedOutputBytes == 58_572_864)
        #expect(estimate.photoCount == 2)
        #expect(estimate.videoCount == 1)
        #expect(estimate.audioCount == 1)
        #expect(estimate.documentCount == 1)
        #expect(estimate.keptOriginalCount == 4)
        #expect(abs(estimate.estimatedSeconds - 10.22) < 1e-9)
        // Output 58,572,864 + largest original 52,500,000 + largest output 52,500,000 + reserve 2 GiB (5% is 2,928,643).
        #expect(estimate.requiredFreeBytes == 58_572_864 + 52_500_000 + 52_500_000 + 2 * gib)
    }

    @Test func estimateUsesBytesOverTenMegabytesWhenVideoDurationIsUnknown() {
        // No duration: 100,000,000 bytes / 10,000,000 bytes/s = 10 s (the timing rule the spec gives for unknown duration).
        let unknown = MediaItemFacts(kind: .video, contentType: "video/mp4", fileExtension: "mp4", bytes: 100_000_000, pixelWidth: 1280, pixelHeight: 720, videoCodec: .h264)
        let estimate = ImportPreflight.estimate([unknown], settings: settings)
        #expect(abs(estimate.estimatedSeconds - 10) < 1e-9)
    }
}
