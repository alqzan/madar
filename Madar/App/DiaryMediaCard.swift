import SwiftUI
import ImageIO
import AVFoundation
import Observation
import QuickLook
import UniformTypeIdentifiers
import MadarCore
import MadarDesign

private struct DiaryPreview: Identifiable { let id: UUID; let url: URL }
struct DiaryMediaCard: View {
    @Bindable var app: AppSession
    let media: DiaryDisplayMedia
    let transcript: String
    var missingCount = 1
    /// A missing photo was put back from the Photos library: the page reads its day again.
    var onFilled: (() -> Void)? = nil
    @State private var findingPhoto = false
    /// The day page opens its photo viewer (swipe through the day, comment); elsewhere a photo opens on its own.
    var openPhoto: ((DiaryDisplayMedia) -> Void)? = nil
    /// Re-reads the day's attachments (the page reloads; a file that arrived from iCloud or became readable shows up).
    var onRetry: (() -> Void)? = nil
    @Environment(\.roomTheme) private var theme
    @State private var preview: DiaryPreview?
    /// The stored video open in the in-app viewer (a video opened from this card).
    @State private var videoOpen: DiaryVideoOpen?
    @State private var error: String?
    private var playback: DiaryPlayback { app.diaryPlayback }
    private var playing: Bool { playback.activeID == media.id && playback.playing }
    @State private var voice: DiaryVoiceController?
    @State private var editingTranscript = false
    @State private var transcriptDraft = ""
    @State private var savingTranscript = false
    @State private var editingTitle = false
    @State private var titleDraft = ""
    @State private var savingTitle = false
    @State private var savedTitle: String?
    private var visibleTranscript: String {
        voice.flatMap { $0.transcriptText.isEmpty ? nil : $0.transcriptText } ?? transcript
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if media.kind == "photo" {
                // Shrunk off the main thread once, instead of decoding a camera photo again at every redraw of the day.
                Button { if let openPhoto { openPhoto(media) } else { open() } } label: {
                    // A fixed 4:3 window (a tall photo is cropped to it, never allowed to fill the screen); the viewer shows the whole picture.
                    Color.clear.aspectRatio(4 / 3, contentMode: .fit).frame(maxWidth: .infinity)
                        .overlay { DiaryDataThumbnail(data: media.data, maxPixel: 450) { image in image.resizable().scaledToFill() } }
                        .clipShape(.rect(cornerRadius: 16))
                }
                    .buttonStyle(.madarPlain).accessibilityLabel("افتح الصورة").accessibilityIdentifier("diary-media-" + media.id.uuidString)
            } else if media.kind == "audio" {
                if editingTitle {
                    HStack(spacing: 8) {
                        TextField("عنوان التسجيل", text: $titleDraft).font(DiaryType.heading).submitLabel(.done).onSubmit { saveTitle() }
                            .accessibilityIdentifier("diary-audio-title-edit")
                        Button("إلغاء") { editingTitle = false }.font(DiaryType.label).frame(minHeight: 44)
                        Button("احفظ") { saveTitle() }.disabled(savingTitle || titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("diary-audio-title-save")
                    }
                } else {
                    // Owner 12 Nov: the title always sits above its recording, and a tap edits it, even before it has one.
                    let title = (savedTitle ?? media.title).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                    Button { titleDraft = title ?? ""; editingTitle = true } label: {
                        HStack(spacing: 8) {
                            Text(title ?? "أضف عنوانًا للتسجيل").font(title == nil ? DiaryType.label : DiaryType.heading)
                                .foregroundStyle(title == nil ? theme.color("ink3Text") : theme.ink)
                                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "pencil").font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text"))
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityLabel(title.map { "عنوان التسجيل: " + $0 + "، عدّله" } ?? "أضف عنوانًا للتسجيل")
                        .accessibilityIdentifier("diary-audio-title-open")
                }
                HStack(spacing: 12) {
                    Button { togglePlayback() } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44).foregroundStyle(theme.onAccent).background(theme.accent, in: .circle) }
                        .buttonStyle(.madarPlain).accessibilityLabel(playing ? "أوقف الصوت مؤقتًا" : "شغّل التسجيل").accessibilityIdentifier("diary-play-" + media.id.uuidString)
                    ProgressView(value: playback.activeID == media.id ? playback.position : 0).tint(theme.accent)
                    Text(media.duration.map { "مدة التسجيل: " + seconds($0) } ?? "تسجيل صوتي")
                        .font(MadarTypography.fine()).accessibilityIdentifier("diary-audio-duration-label")
                    recordingMenu
                }.padding(10).background(theme.surface, in: .capsule)
                if !media.levelSamples.isEmpty {
                    DiaryAudioLevelChart(samples: media.levelSamples).accessibilityIdentifier("diary-audio-levels")
                }
                if !visibleTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        if editingTranscript {
                            // Grows with the text (owner 12 Nov: the whole recording's text, never a clipped box).
                            TextField("نص التسجيل", text: $transcriptDraft, axis: .vertical).font(DiaryType.writing).lineLimit(4...).lineSpacing(6).padding(8)
                                .background(theme.surface, in: .rect(cornerRadius: 12))
                                .accessibilityIdentifier("diary-audio-transcript-edit")
                            HStack {
                                Button("إلغاء") { editingTranscript = false }.font(DiaryType.label).frame(minHeight: 44)
                                    .accessibilityIdentifier("diary-audio-transcript-cancel")
                                Spacer()
                                Button {
                                    guard !savingTranscript, let voice else { return }
                                    voice.editTranscript(transcriptDraft); savingTranscript = true
                                    Task { @MainActor in
                                        defer { savingTranscript = false }
                                        await voice.saveTranscriptEdits()
                                        if !voice.transcriptIsDirty { editingTranscript = false }
                                    }
                                } label: {
                                    HStack {
                                        if savingTranscript { ProgressView() }
                                        Text("احفظ التفريغ")
                                    }.font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.madarPlain).disabled(savingTranscript)
                                    .accessibilityIdentifier("diary-audio-transcript-save-inline")
                            }
                        } else {
                            // Owner, 10 Nov: the whole transcript stays on the page, never behind an inner scroll. 5 Dec: it is the line itself, no box.
                            Text(visibleTranscript).font(DiaryType.writing).lineSpacing(8).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("diary-audio-transcript-text")
                            Button("عدّل النص") { transcriptDraft = visibleTranscript; editingTranscript = true }
                                .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).frame(minHeight: 44).accessibilityIdentifier("diary-audio-transcript-open")
                        }
                    }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("diary-audio-transcript")
                } else if let voice, voice.converting {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("يُفرّغ التسجيل ويحفظ النص هنا…").font(MadarTypography.fine())
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .accessibilityIdentifier("diary-audio-transcribing")
                } else if let voice {
                    Button { Task { await voice.transcribe(media) } } label: {
                        Label("حوّل التسجيل إلى نص هنا", systemImage: "text.quote")
                            .font(DiaryType.label).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-transcribe-" + media.id.uuidString)
                }
            } else if media.kind == "video", let url = media.fileURL {
                // The poster and the duration sit on the page; the tap opens the in-app viewer, not a one-off file preview.
                DiaryVideoTile(media: media) { videoOpen = .init(url: url) }
            } else if media.kind == "unavailable" {
                // The rest of the day stays usable; this card says why the file is not here and offers one retry.
                VStack(alignment: .leading, spacing: 6) {
                    Label(media.availability == "waitingCloud" ? "ينتظر تنزيله من iCloud" : "تعذّرت قراءة هذا المرفق على هذا الجهاز",
                          systemImage: media.availability == "waitingCloud" ? "icloud.and.arrow.down" : "exclamationmark.triangle")
                        .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    if let onRetry {
                        Button { onRetry() } label: {
                            Label("أعِد المحاولة", systemImage: "arrow.clockwise").font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-media-retry-" + media.id.uuidString)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                .accessibilityElement(children: .contain).accessibilityIdentifier("diary-media-unavailable")
            } else if media.kind == "missing" {
                // N01: the export referenced this file but the entry has no copy of it. Never invented; a photo can be looked for in
                // the Photos library by the entry's time (owner, 10 Dec 2026), and a fresh export fills it on its own.
                VStack(alignment: .leading, spacing: 6) {
                    Label(missingText, systemImage: "photo.badge.exclamationmark")
                        .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    if media.contentType == "photo" {
                        Button { findingPhoto = true } label: {
                            Label(missingCount > 1 ? "ابحث عن الأولى في صورك" : "ابحث عنها في صورك", systemImage: "magnifyingglass")
                                .font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 40).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-missing-find")
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                .accessibilityElement(children: .contain).accessibilityIdentifier("diary-media-missing")
                .sheet(isPresented: $findingPhoto) {
                    DiaryMissingPhotoSheet(app: app, media: media, filled: { onFilled?() }).environment(\.roomTheme, theme)
                }
            } else {
                Button { open() } label: { Label(media.kind == "video" ? "افتح المقطع" : "افتح المرفق", systemImage: media.kind == "video" ? "play.rectangle" : "doc").font(MadarTypography.caption()).padding(.horizontal, 14).frame(minHeight: 44).background(theme.surface, in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).stroke(theme.line) } }
                    .buttonStyle(.madarPlain).accessibilityIdentifier("diary-media-" + media.id.uuidString)
            }
            if let error { Text(error).font(MadarTypography.fine()) }
        }.padding(.vertical, 10).padding(.leading, DiaryDayMetrics.contentLeading).padding(.trailing, 18)
            .task(id: media.id) {
                // Only a recording needs the voice controller; photos and files no longer each build one.
                if voice == nil, media.kind == "audio" { voice = DiaryVoiceController(app: app) }
                voice?.loadExistingTranscript(media, text: transcript)
                if savedTitle == nil { savedTitle = media.title }
            }
            .onChange(of: transcript) { _, value in voice?.loadExistingTranscript(media, text: value) }
            .sheet(item: $preview) { item in DiaryQuickLook(url: item.url).onDisappear { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) } }
            .fullScreenCover(item: $videoOpen) { open in DiaryVideoViewer(app: app, url: open.url, title: media.title) }
            .onDisappear { if playback.activeID == media.id { playback.stop() } }
    }
    /// The recording's own options (language, a language download, converting again) behind one small «⋯» in the player.
    @ViewBuilder private var recordingMenu: some View {
        if let voice {
            Menu {
                if !voice.converting {
                    Button { Task { await voice.transcribe(media) } } label: { Label("أعِد تحويل التسجيل", systemImage: "text.quote") }
                        .accessibilityIdentifier("diary-transcribe-again-" + media.id.uuidString)
                }
                Picker(selection: Binding(get: { voice.language }, set: { voice.language = $0 })) {
                    Text("العربية").tag("ar-SA"); Text("الإنجليزية").tag("en-US")
                } label: { Label("لغة التسجيل", systemImage: "globe") }.pickerStyle(.menu).disabled(voice.recording || voice.converting)
                if voice.canDownload, voice.downloadProgress == nil { Button { voice.downloadLanguage() } label: { Label("حمّل لغة الإملاء", systemImage: "arrow.down.circle") } }
                if voice.downloadProgress != nil { Button { voice.cancelDownload() } label: { Label("ألغِ التحميل", systemImage: "xmark.circle") } }
            } label: {
                Image(systemName: "ellipsis").frame(width: 36, height: 44).contentShape(Rectangle())
            }.foregroundStyle(theme.color("ink3Text")).accessibilityLabel("خيارات التسجيل").accessibilityIdentifier("diary-audio-options")
        }
    }
    private func seconds(_ n: Int) -> String {
        DiaryDurationFormat.elapsed(n, digits: AppDiaryService(app: app).digits)
    }
    private var missingText: String {
        let digits = AppDiaryService(app: app).digits
        guard missingCount > 1 else { return media.contentType == "photo" ? "صورة لم تصل مع الاستيراد" : (["audio": "تسجيل صوتي", "video": "مقطع"][media.contentType] ?? "مرفق") + " لم يصل مع الاستيراد" }
        let noun = media.contentType == "photo" ? arabicCount(missingCount, ["صورة واحدة", "صورتان", "صور", "صورة"], digits)
            : arabicCount(missingCount, ["مرفق واحد", "مرفقان", "مرفقات", "مرفقًا"], digits)
        return noun + (missingCount == 2 ? (media.contentType == "photo" ? " لم تصلا" : " لم يصلا") : " لم تصل") + " مع الاستيراد"
    }
    private func togglePlayback() {
        do {
            try AppDiaryService(app: app).authorizeRead()
            // Playing would take the microphone away from a take in progress.
            guard !app.diaryVoice.recording, !app.diaryVoice.savingAudio else { self.error = "أوقف التسجيل أولًا ثم شغّل الصوت."; return }
            try playback.toggle(id: media.id, data: media.data)
        } catch { self.error = "تعذّر تشغيل الصوت. الملف محفوظ." }
    }
    private func saveTitle() {
        guard !savingTitle else { return }
        let title = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        savingTitle = true
        Task { @MainActor in
            defer { savingTitle = false }
            do {
                try await app.executeDiaryCommand("diary.setAudioInsights", payload: [
                    "mediaID": .string(media.id.uuidString), "title": .string(String(title.prefix(80))),
                    "audioLevels": .array(media.levelSamples.map(MadarCore.JSONValue.number))
                ])
                savedTitle = String(title.prefix(80)); editingTitle = false
            } catch { self.error = madarUserMessage(error) }
        }
    }
    private func open() {
        if media.kind == "video", let url = media.fileURL { videoOpen = .init(url: url); return }
        if let id = media.assetID, let asset = DiaryPhotoLibrary.asset(id) {
            Task {
                if let data = await DiaryPhotoLibrary.data(asset) { show(data) } else { show(media.data) }
            }
            return
        }
        show(media.data)
    }
    private func show(_ data: Data) {
        do {
            try AppDiaryService(app: app).authorizeRead()
            let ext = UTType(mimeType: media.contentType)?.preferredFilenameExtension ?? "data"
            let root = FileManager.default.temporaryDirectory.appending(path: "DiaryPreview-" + media.id.uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            let original = String((transcript as NSString).lastPathComponent.prefix(100))
            let name = media.kind == "document" && !original.isEmpty && original != "." && original != ".." ? original : "مرفق." + ext
            let url = root.appending(path: name)
            try data.write(to: url, options: [.atomic, .completeFileProtection]); preview = .init(id: media.id, url: url)
        } catch { self.error = "تعذّر فتح المرفق. يمكنك إعادة المحاولة." }
    }
}
#if os(iOS)
struct DiaryQuickLook: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(url: url, close: { dismiss() }) }
    func makeUIViewController(context: Context) -> UINavigationController {
        let viewer = QLPreviewController(); viewer.dataSource = context.coordinator; viewer.title = url.lastPathComponent
        let coordinator = context.coordinator
        viewer.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in coordinator.close() })
        return UINavigationController(rootViewController: viewer)
    }
    func updateUIViewController(_ view: UINavigationController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        let close: @MainActor () -> Void
        init(url: URL, close: @escaping @MainActor () -> Void) { self.url = url; self.close = close }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}
#endif
private struct DiaryTranscriptEditor: View {
    @Bindable var app: AppSession
    let media: DiaryDisplayMedia
    let original: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @State private var text = ""
    @State private var saving = false
    @State private var loaded = false
    @State private var confirmDiscard = false
    @State private var error: String?
    @FocusState private var editing: Bool
    private var hasUnsavedText: Bool { loaded && text != original }
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                Text("الصوت هو الأصل، ويبقى محفوظًا مع هذا النص.").font(MadarTypography.caption()).padding()
                TextEditor(text: $text).font(DiaryType.writing).scrollContentBackground(.hidden).padding().focused($editing).accessibilityIdentifier("diary-transcript-text")
                if let error { Text(error).font(MadarTypography.caption()).padding() }
            }.background(theme.background).foregroundStyle(theme.ink).navigationTitle("نص التسجيل").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("إلغاء") { if hasUnsavedText { editing = false; confirmDiscard = true } else { dismiss() } }.madarWaitsForSave().accessibilityIdentifier("diary-transcript-close") }
                    ToolbarItem(placement: .topBarTrailing) { Button("احفظ") { Task { saving = true; do { try await app.executeDiaryCommand("diary.setTranscript", payload: ["entryID": .string(media.entryID), "text": .string(text)]); dismiss() } catch { self.error = madarUserMessage(error); saving = false } } }.disabled(saving).accessibilityIdentifier("diary-transcript-save") }
                }
        }
        .confirmationDialog("تتجاهل تعديل النص؟", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("تجاهل التعديل", role: .destructive) { dismiss() }.accessibilityIdentifier("diary-transcript-discard")
            Button("أكمل التعديل") { }.accessibilityIdentifier("diary-transcript-continue")
        } message: { Text("التعديلات غير محفوظة.") }
        .task { text = original; loaded = true }
        .madarSheetLock(saving: saving, draft: hasUnsavedText)
        .diaryRootDraftBlocking(app)
    }
}

@Observable @MainActor final class DiaryPlayback {
    private(set) var activeID: UUID?
    private(set) var playing = false
    private(set) var position: Double = 0
    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?
    func toggle(id: UUID, data: Data) throws {
        if activeID != id { stop(); player = try AVAudioPlayer(data: data); activeID = id }
        if playing {
            player?.pause()
            endPlayback()
            return
        }
        #if os(iOS)
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        playing = player?.play() == true
        guard playing else { endPlayback(); return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { break }
                self.position = player.duration > 0 ? player.currentTime / player.duration : 0
                if !player.isPlaying { self.endPlayback(); break }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
            }
        }
    }
    func stop() {
        player?.stop()
        if playing { endPlayback() }
        player = nil
        activeID = nil
        position = 0
    }
    private func endPlayback() {
        ticker?.cancel()
        ticker = nil
        playing = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

/// A small picture of stored photo data: shrunk off the main thread when the row appears, so a list never decodes a full-size photo in `body`.
struct DiaryDataThumbnail<Content: View>: View {
    let data: Data
    var maxPixel: CGFloat = 400
    @ViewBuilder let content: (Image) -> Content
    @State private var thumbnail: (source: Data, image: UIImage)?
    var body: some View {
        Group {
            if let thumbnail, thumbnail.source == data {
                content(Image(uiImage: thumbnail.image))
            } else {
                Color.clear
            }
        }.task(id: data) {
            let source = data, side = maxPixel
            let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
                guard let imageSource = CGImageSourceCreateWithData(source as CFData, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else { return UIImage(data: source) }
                return UIImage(cgImage: cg)
            }.value
            guard !Task.isCancelled else { return }
            thumbnail = decoded.map { (source, $0) }
        }
    }
}
