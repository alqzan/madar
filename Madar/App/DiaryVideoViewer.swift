import SwiftUI
import AVFoundation
import AVKit
import MadarCore
import MadarDesign

/// A video's still frame, read from its file once and kept for the session. The frame follows the track's own rotation
/// (`appliesPreferredTrackTransform`), so a portrait clip stays upright. Nil when the frame cannot be read: the caller keeps its play button.
enum DiaryVideoPosterStore {
    nonisolated(unsafe) private static let cache = NSCache<NSUUID, UIImage>()

    static func poster(id: UUID, url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: id as NSUUID) { return cached }
        let image: UIImage? = await Task.detached(priority: .utility) { () -> UIImage? in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 900, height: 900)
            // A frame a little in, so a black first frame does not become the poster.
            let seconds = (try? await asset.load(.duration).seconds) ?? 0
            let at = seconds.isFinite && seconds > 2 ? 1.0 : 0
            guard let result = try? await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)) else { return nil }
            return UIImage(cgImage: result.image)
        }.value
        if let image { cache.setObject(image, forKey: id as NSUUID) }
        return image
    }
}

/// The video on a day's page: its poster frame (or a quiet placeholder when the frame cannot be read), the duration and a play badge.
/// A tap opens the in-app viewer. Nothing plays on the page itself.
struct DiaryVideoTile: View {
    let media: DiaryDisplayMedia
    let open: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var poster: UIImage?
    @State private var loaded = false
    private let digits = MadarNumberFormatter()

    var body: some View {
        ZStack {
                Rectangle().fill(theme.surface)
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                }
                Image(systemName: "play.circle.fill").font(.system(size: 46)).foregroundStyle(.white, .black.opacity(0.35))
                    .shadow(radius: 4)
            }
            .aspectRatio(poster.map { $0.size.width / max($0.size.height, 1) } ?? 16 / 10, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: 16))
            .overlay(alignment: .bottomTrailing) {
                if let duration = media.duration {
                    Text(clock(duration)).font(DiaryType.label).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.45), in: .capsule).padding(10)
                }
            }
            .contentShape(.rect)
            .onTapGesture(perform: open)
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("افتح المقطع" + (media.duration.map { "، " + clock($0) } ?? ""))
            .accessibilityIdentifier("diary-media-" + media.id.uuidString)
        .task(id: media.id) {
            guard !loaded, let url = media.fileURL else { return }
            poster = await DiaryVideoPosterStore.poster(id: media.id, url: url)
            loaded = true
        }
    }

    private func clock(_ seconds: Int) -> String {
        let minutes = seconds / 60, rest = seconds % 60
        return digits.string(minutes) + ":" + (rest < 10 ? digits.string(0) : "") + digits.string(rest)
    }
}

/// Plays one stored video in the app, full screen. Opened by a tap only (no autoplay); the sound stops when it closes or the app leaves.
/// One video opened from a card: the id keeps a re-tap from reusing a closed viewer.
struct DiaryVideoOpen: Identifiable { let id = UUID(); let url: URL }

struct DiaryVideoViewer: View {
    @Bindable var app: AppSession
    let url: URL
    let title: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.madarPlain).accessibilityLabel("إغلاق").accessibilityIdentifier("diary-video-close")
                Spacer()
                if let title, !title.isEmpty { Text(title).font(DiaryType.label).lineLimit(1) }
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 8).foregroundStyle(.white)
            if let player {
                VideoPlayer(player: player).accessibilityIdentifier("diary-video-player")
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.black).ignoresSafeArea()
        .onAppear {
            app.diaryPlayback.stop()
            if player == nil { player = AVPlayer(url: url) }
        }
        .onDisappear { player?.pause(); player = nil }
        .onChange(of: scenePhase) { _, phase in if phase != .active { player?.pause() } }
    }
}
