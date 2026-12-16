import SwiftUI
import Photos
import MadarCore
import MadarDesign

/// «استكشف أيامًا من صورك» (Request B item 19). Opened only by a tap in the archive menu, even with an earlier photo permission: it
/// reads the dates of the photos in the library (never the photos) and lists the past days that have photos but nothing saved yet.
/// Choosing a day opens it like any other; nothing is attached or written by looking.
struct DiaryPhotoDaysSheet: View {
    @Bindable var app: AppSession
    let written: Set<GregorianDay>
    let today: GregorianDay
    let open: (GregorianDay) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var suggestions: [DiaryPhotoDays.Suggestion] = []
    @State private var loaded = false
    private var service: AppDiaryService { AppDiaryService(app: app, clock: { app.prayerNow() }) }
    private var digits: MadarNumberFormatter { service.digits }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("أيام لك فيها صور ولم تكتب عنها بعد. لمسة على يوم تفتحه، ولا يُضاف شيء من الصور تلقائيًا.")
                        .font(DiaryType.label).foregroundStyle(theme.secondaryInk)
                    content
                }.padding(20)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("أيام من صورك").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("تمّ") { dismiss() }.accessibilityIdentifier("diary-photo-days-close") } }
        }
        .task { if DiaryPhotoLibrary.canRead { await load() } }
    }

    @ViewBuilder private var content: some View {
        if status == .notDetermined {
            Button { Task { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite); if DiaryPhotoLibrary.canRead { await load() } } } label: {
                Label("اسمح بقراءة تواريخ الصور", systemImage: "photo.on.rectangle.angled").font(DiaryType.label).frame(minHeight: 44)
            }.buttonStyle(.madarPlain).foregroundStyle(theme.accent).accessibilityIdentifier("diary-photo-days-allow")
        } else if status == .denied || status == .restricted {
            Text("مدار لا يقرأ تطبيق الصور. افتح الإعدادات ← مدار ← الصور لتسمح بذلك.").font(DiaryType.writing).foregroundStyle(theme.secondaryInk)
                .accessibilityIdentifier("diary-photo-days-denied")
        } else if !loaded {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if suggestions.isEmpty {
            Text("كل الأيام التي فيها صور لها كتابة محفوظة.").font(DiaryType.writing).foregroundStyle(theme.secondaryInk)
                .accessibilityIdentifier("diary-photo-days-empty")
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(suggestions, id: \.day) { item in
                    Button { dismiss(); open(item.day) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(service.bothDates(item.day)).font(DiaryType.writing).multilineTextAlignment(.leading)
                                Text(item.photos == 1 ? "صورة واحدة" : digits.string(item.photos) + " صور").font(DiaryType.label).foregroundStyle(theme.secondaryInk)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(theme.secondaryInk)
                        }.frame(minHeight: 52).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-photo-day-" + item.day.description)
                    Divider().overlay(theme.line)
                }
            }
        }
    }

    /// Only the creation dates are read, off the main thread, from the newest photos of the last five years.
    private func load() async {
        let zone = app.activePlace.timeZone, written = written, today = today
        let found = await Task.detached(priority: .userInitiated) { () -> [DiaryPhotoDays.Suggestion] in
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@", PHAssetMediaType.image.rawValue,
                                            Date().addingTimeInterval(-5 * 366 * 86_400) as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 6_000
            let result = PHAsset.fetchAssets(with: options)
            var dates: [Date] = []; dates.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in if let d = asset.creationDate { dates.append(d) } }
            return DiaryPhotoDays.unwritten(photoDates: dates, zone: zone, written: written, today: today)
        }.value
        suggestions = found; loaded = true
    }
}
