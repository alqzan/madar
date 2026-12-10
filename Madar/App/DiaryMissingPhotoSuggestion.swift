import SwiftUI
import Photos
import SwiftData
import MadarCore
import MadarData
import MadarDesign

// Owner, 10 Dec 2026: a Day One photo the export did not carry is looked for in the Photos library, by the time of its entry.
// Nothing is added without a tap; the filled photo takes the missing row's place (same row, same Day One key), so a later
// import of a fresh export never adds it a second time.

extension AppDiaryService {
    /// The moment of the entry that holds this attachment, in the entry's own time zone.
    func missingMediaMoment(entryID: String) -> (at: Date, zone: TimeZone)? {
        guard let id = UUID(uuidString: entryID) else { return nil }
        let row = try? ModelContext(app.container).fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.id == id })).first
        guard let row else { return nil }
        return (row.eventAt, TimeZone(identifier: row.tzID) ?? app.activePlace.timeZone)
    }

    /// Fills a missing photo with a copy of the chosen library photo, the size an imported photo is kept at.
    func fillMissingPhoto(mediaID: UUID, asset: PHAsset) async throws {
        try authorizeRead()
        guard let original = await DiaryPhotoLibrary.data(asset),
              let copy = DiaryPhotoLibrary.scaledCopy(of: original, maxPixels: DiaryMissingPhotos.copyPixels, quality: DiaryMissingPhotos.copyQuality)
        else { throw DataError.invalidValue("تعذّر قراءة الصورة من تطبيق الصور") }
        let root = app.diaryStagingDirectory, fileID = UUID()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let file = root.appending(path: fileID.uuidString + ".blob")
        try copy.write(to: file, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: file) }
        try await app.executeDiaryCommand("diary.fillMissingMedia", payload: [
            "mediaID": .string(mediaID.uuidString), "fileID": .string(fileID.uuidString), "contentType": .string("image/jpeg"),
        ])
    }
}

enum DiaryMissingPhotos {
    /// The size Day One photos are imported at (build 97): 1280 px on the long edge, JPEG 0.60.
    static let copyPixels = 1280
    static let copyQuality = 0.60
    /// Photos within this distance of the entry's moment are offered, nearest first.
    static let window: TimeInterval = 12 * 3600

    /// Library photos near the moment, nearest first, without photos the diary already links.
    static func candidates(around moment: Date, excluding linked: Set<String>, limit: Int = 30) -> [PHAsset] {
        guard DiaryPhotoLibrary.canRead else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@", PHAssetMediaType.image.rawValue,
                                        moment.addingTimeInterval(-window) as NSDate, moment.addingTimeInterval(window) as NSDate)
        let result = PHAsset.fetchAssets(with: options)
        let all = (0..<result.count).map { result.object(at: $0) }.filter { !linked.contains($0.localIdentifier) }
        return Array(all.sorted { abs(($0.creationDate ?? .distantPast).timeIntervalSince(moment)) < abs(($1.creationDate ?? .distantPast).timeIntervalSince(moment)) }.prefix(limit))
    }
}

/// The sheet: the entry's time, the nearest library photos, a tap to choose and one button to put it in place.
struct DiaryMissingPhotoSheet: View {
    @Bindable var app: AppSession
    let media: DiaryDisplayMedia
    let filled: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var moment: (at: Date, zone: TimeZone)?
    @State private var assets: [PHAsset] = []
    @State private var chosen: PHAsset?
    @State private var saving = false
    @State private var error: String?
    @State private var loaded = false
    private var service: AppDiaryService { .init(app: app) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("صورة هذا السطر لم تصل من داي ون. هذه صور من تطبيق الصور التُقطت قريبًا من وقته؛ اختر الصورة الصحيحة لتأخذ مكانها.")
                        .font(DiaryType.label).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    if let moment {
                        Label(timeLabel(moment.at, zone: moment.zone), systemImage: "clock").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                    }
                    content
                    if let error { Text(error).font(DiaryType.label).foregroundStyle(theme.accent) }
                }.padding(18)
            }
            .background(theme.background)
            .navigationTitle("ابحث عن الصورة").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: { if saving { ProgressView() } else { Text("ضعها هنا") } }
                        .disabled(chosen == nil || saving).accessibilityIdentifier("diary-missing-fill")
                }
            }
        }
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if status == .notDetermined {
            Button { Task { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite); await load() } } label: {
                Label("اسمح بقراءة تطبيق الصور", systemImage: "photo.on.rectangle.angled").font(DiaryType.label).frame(minHeight: 44)
            }.buttonStyle(.madarPlain).foregroundStyle(theme.accent)
        } else if status == .denied || status == .restricted {
            Text("مدار لا يقرأ تطبيق الصور. افتح الإعدادات ← مدار ← الصور لتسمح بذلك.").font(DiaryType.writing).foregroundStyle(theme.secondaryInk)
        } else if !loaded {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if assets.isEmpty {
            Text("لا صور في تطبيق الصور قريبة من هذا الوقت. إن كانت في داي ون، صدّر مذكراتك منه من جديد واستوردها؛ يكمل مدار الناقص فقط بلا تكرار.")
                .font(DiaryType.writing).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("diary-missing-none")
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    DiaryMissingCandidate(asset: asset, selected: chosen?.localIdentifier == asset.localIdentifier,
                                          caption: asset.creationDate.map { timeLabel($0, zone: moment?.zone ?? app.activePlace.timeZone, short: true) } ?? "") {
                        chosen = asset
                    }
                }
            }.accessibilityIdentifier("diary-missing-candidates")
        }
    }

    private func load() async {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        moment = service.missingMediaMoment(entryID: media.entryID)
        guard DiaryPhotoLibrary.canRead, let moment else { loaded = true; return }
        let linked = DiaryPhotoLibrary.linkedIDs(app)
        assets = DiaryMissingPhotos.candidates(around: moment.at, excluding: linked)
        loaded = true
    }

    private func save() {
        guard let chosen, !saving else { return }
        saving = true; error = nil
        Task {
            do {
                try await service.fillMissingPhoto(mediaID: media.id, asset: chosen)
                app.diaryPhotoEpoch += 1
                filled(); dismiss()
            } catch { self.error = madarUserMessage(error) }
            saving = false
        }
    }

    private func timeLabel(_ date: Date, zone: TimeZone, short: Bool = false) -> String {
        let time = service.time(date, zone: zone.identifier)
        guard !short else { return time }
        let day = GregorianDay.containing(date, in: zone)
        return service.weekday(day) + "، " + service.bothDates(day, calendar: service.diaryCalendar.first) + "، " + time
    }

}

private struct DiaryMissingCandidate: View {
    let asset: PHAsset
    let selected: Bool
    let caption: String
    let choose: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var image: UIImage?
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                    if let image { Image(uiImage: image).resizable().scaledToFill() } else { theme.surface }
                }.clipShape(.rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(selected ? theme.accent : theme.line, lineWidth: selected ? 3 : 1) }
                    .overlay(alignment: .topTrailing) {
                        if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.accent).padding(5) }
                    }
                Text(caption).font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).lineLimit(1)
            }
        }.buttonStyle(.madarPlain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel("صورة " + caption).accessibilityIdentifier("diary-missing-candidate")
            .task { image = await DiaryPhotoLibrary.image(asset, side: 240) }
    }
}
