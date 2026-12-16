import SwiftUI
import Photos
import ImageIO
import MadarCore
import MadarDesign

/// One photo in the day's viewer: a photo already on the page (it has a line, so it takes a comment), or a photo from the
/// day's library that is not on the page yet (viewable; pinning or commenting adds it).
struct DiaryViewerItem: Identifiable, Equatable {
    let id: String
    var mediaID: UUID?
    var assetID: String?
    var lineID: String?
    var comment: String
    var data: Data?
    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.lineID == b.lineID && a.comment == b.comment }
}
struct DiaryPhotoViewerStart: Identifiable { let id: String }

/// Owner 12 Nov: «ابغى استعرض الصور مستعرضة، أسحب منها واحد، وأعلّق عليه، والباقي يكون موجود للاستعراض».
/// The day's photos full size on the diary's paper, swiped through like an album; under each, its comment. A comment on a page
/// photo is that photo's own line (`diary.editEntry`, which keeps the photo attached); a library photo is pinned with its comment.
struct DiaryPhotoViewer: View {
    @Bindable var app: AppSession
    let day: GregorianDay
    let load: () async -> [DiaryViewerItem]
    /// Set by the photo wall: «افتح يومها» closes the viewer and opens the photo's day page.
    var openDay: (() -> Void)? = nil
    @State var selection: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @State private var items: [DiaryViewerItem] = []
    @State private var loaded = false
    @State private var editing = false
    @State private var draft = ""
    @State private var commentDrafts: [String: String] = [:]
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDiscard = false
    @State private var rootBlockerID = UUID()
    @FocusState private var focused: Bool
    private var service: AppDiaryService { AppDiaryService(app: app, clock: { app.prayerNow() }) }
    private var current: DiaryViewerItem? { items.first { $0.id == selection } }
    private var hasUnsavedComment: Bool {
        func differs(_ a: String, _ b: String) -> Bool { a.trimmingCharacters(in: .whitespacesAndNewlines) != b.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let item = current, editing, differs(draft, item.comment) { return true }
        return commentDrafts.contains { pair in differs(items.first { $0.id == pair.key }?.comment ?? "", pair.value) }
    }
    private var commentBinding: Binding<String> {
        Binding(get: { draft }, set: { value in
            draft = value
            if let item = current { rememberDraft(value, for: item) }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if items.isEmpty {
                Group {
                    if loaded {
                        Text("لا توجد صور متاحة لهذا اليوم.").font(DiaryType.writing).foregroundStyle(theme.secondaryInk)
                    } else {
                        ProgressView()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TabView(selection: $selection) {
                    ForEach(items) { item in
                        DiaryZoomablePhoto(item: item).tag(item.id)
                            .accessibilityIdentifier("diary-photo-viewer-item-" + item.id)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never)).disabled(saving)
            }
            commentPanel
        }
        .background(theme.background.ignoresSafeArea())
        .task {
            let fresh = await load()
            guard !Task.isCancelled else { return }
            items = fresh
            if !fresh.contains(where: { $0.id == selection }), let first = fresh.first { selection = first.id }
            loaded = true
        }
        .onChange(of: selection) { old, new in
            if editing, let previous = items.first(where: { $0.id == old }) { rememberDraft(draft, for: previous) }
            error = nil; focused = false
            if let next = items.first(where: { $0.id == new }) {
                draft = commentDrafts[next.id] ?? next.comment
                editing = commentDrafts[next.id] != nil
            } else { draft = ""; editing = false }
        }
        .onChange(of: hasUnsavedComment, initial: true) { _, blocked in
            app.setDiaryRootDraftBlocker(rootBlockerID, active: blocked)
        }
        .onDisappear { app.setDiaryRootDraftBlocker(rootBlockerID, active: false) }
        .interactiveDismissDisabled(hasUnsavedComment || saving)
        .confirmationDialog("تعليقك لم يُحفظ", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("أغلق دون حفظ", role: .destructive) {
                commentDrafts.removeAll(); editing = false; dismiss()
            }.accessibilityIdentifier("diary-photo-comment-discard-close")
            Button("أكمل التحرير", role: .cancel) { }
        } message: { Text("تعليقك على الصورة سيبقى هنا حتى تحفظه.") }
        .accessibilityElement(children: .contain).accessibilityIdentifier("diary-photo-viewer")
    }

    private var topBar: some View {
        HStack {
            Button { requestClose() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.madarPlain).disabled(saving).foregroundStyle(theme.ink).accessibilityLabel("أغلق الصور").accessibilityIdentifier("diary-photo-viewer-close")
            Spacer()
            if let openDay {
                Button { openDay() } label: { Text("افتح يومها").font(DiaryType.label).padding(.horizontal, 14).frame(minHeight: 44) }
                    .buttonStyle(.madarPlain).disabled(saving).foregroundStyle(theme.ink).accessibilityIdentifier("diary-photo-viewer-open-day")
            }
            if let index = items.firstIndex(where: { $0.id == selection }), items.count > 1 {
                Text(service.digits.string(index + 1) + " من " + service.digits.string(items.count))
                    .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).accessibilityIdentifier("diary-photo-viewer-count")
            }
        }.padding(.horizontal, 12)
    }

    @ViewBuilder private var commentPanel: some View {
        if let item = current, item.lineID != nil || item.assetID != nil {
            VStack(alignment: .leading, spacing: 10) {
                if editing {
                    TextField(item.lineID == nil ? "اكتب تعليقًا؛ تُثبَّت الصورة في الصفحة معه" : "تعليقك على هذه الصورة", text: commentBinding, axis: .vertical)
                        .font(DiaryType.writing).lineLimit(1...6).focused($focused).padding(10)
                        .background(theme.surface, in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.line) }
                        .disabled(saving)
                        .accessibilityIdentifier("diary-photo-comment-field")
                    HStack(spacing: 12) {
                        Button("إلغاء") { cancelEditing(item) }.font(DiaryType.label).frame(minHeight: 44).disabled(saving)
                            .accessibilityIdentifier("diary-photo-comment-cancel")
                        Spacer()
                        Button { Task { await save(item) } } label: {
                            HStack(spacing: 6) { if saving { ProgressView() }; Text("احفظ التعليق") }
                                .font(DiaryType.label).padding(.horizontal, 18).frame(minHeight: 44)
                                .foregroundStyle(theme.onAccent).background(theme.accent, in: .capsule)
                        }.buttonStyle(.madarPlain).disabled(saving || (item.lineID == nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                            .accessibilityIdentifier("diary-photo-comment-save")
                    }
                } else {
                    if !item.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(item.comment).font(DiaryType.writing).lineSpacing(6).foregroundStyle(theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("diary-photo-comment-text")
                    }
                    HStack(spacing: 10) {
                        Button { draft = item.comment; editing = true; focused = true } label: {
                            Label(item.comment.isEmpty ? "علّق على هذه الصورة" : "عدّل التعليق", systemImage: "text.bubble")
                                .font(DiaryType.label).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).foregroundStyle(theme.ink).accessibilityIdentifier("diary-photo-comment-open")
                        Spacer()
                        if item.lineID == nil {
                            Button { Task { await pin(item, comment: "") } } label: {
                                HStack(spacing: 6) { if saving { ProgressView() }; Label("ثبّتها في الصفحة", systemImage: "pin") }
                                    .font(DiaryType.label).padding(.horizontal, 14).frame(minHeight: 44)
                                    .foregroundStyle(theme.onAccent).background(theme.accent, in: .capsule)
                            }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("diary-photo-pin")
                        } else {
                            Label("في الصفحة", systemImage: "checkmark").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                        }
                    }
                }
                if let error { Text(error).font(MadarTypography.caption()).foregroundStyle(theme.ink) }
            }.padding(.horizontal, 18).padding(.vertical, 12)
                .background(theme.background).overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 0.7) }
        }
    }

    private func rememberDraft(_ value: String, for item: DiaryViewerItem) {
        if value == item.comment { commentDrafts.removeValue(forKey: item.id) }
        else { commentDrafts[item.id] = value }
    }
    private func cancelEditing(_ item: DiaryViewerItem) {
        commentDrafts.removeValue(forKey: item.id)
        draft = item.comment; editing = false; focused = false
    }
    private func requestClose() {
        guard !saving else { return }
        focused = false
        if hasUnsavedComment { confirmDiscard = true } else { dismiss() }
    }

    private func save(_ item: DiaryViewerItem) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !saving else { return }
        if item.lineID == nil {
            guard !text.isEmpty else { return }
            focused = false
            await pin(item, comment: text); return
        }
        guard let line = item.lineID else { return }
        focused = false
        saving = true; defer { saving = false }
        do {
            try await service.edit(line, text: text)
            commentDrafts.removeValue(forKey: item.id)
            editing = false; focused = false
            await reload(keeping: item)
        } catch { self.error = madarUserMessage(error) }
    }
    private func pin(_ item: DiaryViewerItem, comment: String) async {
        guard !saving, let id = item.assetID else { return }
        guard let asset = DiaryPhotoLibrary.asset(id) else { error = "تعذّر قراءة الصورة من تطبيق الصور."; return }
        saving = true; defer { saving = false }
        guard let data = await DiaryPhotoLibrary.data(asset), let copy = DiaryPhotoLibrary.smallCopy(of: data) else { error = "تعذّر قراءة الصورة من تطبيق الصور."; return }
        do {
            try await service.appendMedia(data: copy, kind: "photo", contentType: "image/jpeg", caption: comment, day: "today", writingDay: day, assetID: id)
            app.diaryPhotoEpoch += 1
            commentDrafts.removeValue(forKey: item.id)
            editing = false; focused = false
            await reload(keeping: item)
        } catch { self.error = madarUserMessage(error) }
    }
    /// A comment saves a new revision of the line and a pin turns a library photo into a page photo, so ids change; stay on the same picture.
    private func reload(keeping item: DiaryViewerItem) async {
        let fresh = await load()
        items = fresh
        if let same = fresh.first(where: { ($0.mediaID != nil && $0.mediaID == item.mediaID) || ($0.assetID != nil && $0.assetID == item.assetID && $0.lineID != nil) }) ?? fresh.first(where: { $0.id == item.id }) {
            selection = same.id
        } else if let first = fresh.first {
            selection = first.id
        }
    }
}

/// A full photo that pinches and double-taps to zoom. Full size comes from the Photos library when the photo is there,
/// otherwise from the diary's own copy; it is decoded off the main thread and only for pages the user reaches.
private struct DiaryZoomablePhoto: View {
    let item: DiaryViewerItem
    @Environment(\.roomTheme) private var theme
    @State private var image: UIImage?
    @State private var loaded = false
    @State private var scale: CGFloat = 1
    @State private var settled: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragged: CGSize = .zero
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .scaleEffect(scale).offset(offset)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .gesture(MagnifyGesture().onChanged { value in scale = min(4, max(1, settled * value.magnification)) }
                            .onEnded { _ in settled = scale; if scale == 1 { offset = .zero; dragged = .zero } })
                        .simultaneousGesture(DragGesture().onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(width: dragged.width + value.translation.width, height: dragged.height + value.translation.height)
                        }.onEnded { _ in dragged = offset }, including: scale > 1 ? .all : .subviews)
                        .onTapGesture(count: 2) {
                            withAnimation(.snappy) { if scale > 1 { scale = 1; offset = .zero; dragged = .zero } else { scale = 2.5 }; settled = scale }
                        }
                        .accessibilityLabel(item.comment.isEmpty ? "صورة من هذا اليوم" : item.comment)
                } else if loaded {
                    Text("تعذّر عرض الصورة.").font(DiaryType.writing).foregroundStyle(theme.secondaryInk)
                        .accessibilityIdentifier("diary-photo-unavailable")
                } else {
                    ProgressView()
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
        .task(id: item.id) {
            var decoded: UIImage?
            if let id = item.assetID, let asset = DiaryPhotoLibrary.asset(id), let data = await DiaryPhotoLibrary.data(asset) {
                decoded = await Self.decode(data)
            }
            if decoded == nil, let data = item.data { decoded = await Self.decode(data) }
            guard !Task.isCancelled else { return }
            image = decoded
            loaded = true
        }
        .onDisappear { scale = 1; settled = 1; offset = .zero; dragged = .zero }
    }
    @concurrent static func decode(_ data: Data) async -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2_400]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

extension DiaryViewerItem {
    /// The photos of a loaded day page, in line order with the cover first when it is not already a line's photo.
    static func items(from page: DiaryDisplayDay) -> [DiaryViewerItem] {
        var items: [DiaryViewerItem] = []
        let mediaByEntry = Dictionary(grouping: page.media, by: \.entryID)
        for line in page.lines {
            for media in mediaByEntry[line.id] ?? [] where media.kind == "photo" {
                items.append(.init(id: media.id.uuidString, mediaID: media.id, assetID: media.assetID, lineID: line.id, comment: line.text, data: media.data))
            }
        }
        if let cover = page.photoID, let photo = page.photos.first(where: { $0.id == cover }), !items.contains(where: { $0.mediaID == cover }) {
            items.insert(.init(id: cover.uuidString, mediaID: cover, comment: "", data: photo.data), at: 0)
        }
        return items
    }
}
