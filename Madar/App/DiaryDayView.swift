import SwiftUI
import MadarCore
import MadarDesign

struct DiaryDayView: View {
    @Bindable var app: AppSession
    let day: GregorianDay
    var initialEntryID: UUID? = nil
    var initialEntryRouteID: UUID? = nil
    /// An archive photo opens this exact image while the day page preserves its context underneath.
    var initialPhotoID: String? = nil
    var embeddedInNavigationStack = false
    /// The write buttons on the home open this page with the cursor in the composer.
    var focusComposerOnOpen = false
    /// A question chosen on the home: shown above the composer, never saved into the text.
    var prompt: String? = nil
    /// madar://notes/write opens today's page with the composer already grown.
    var expandComposerOnOpen = false
    /// Closes the archive and returns to the room's actual today page when this day is nested inside the archive.
    var onReturnToToday: (() -> Void)? = nil
    /// The root's memory preview follows the date header so the current page is identified first.
    var memoryRail: AnyView? = nil
    /// Today's root already has one clear «كل الذكريات» entry above the page; older day pages keep a single archive shortcut.
    var showsArchiveShortcuts = true
    /// A day opened from the archive, search or a week is already inside that screen: it does not offer the same screens again on top of themselves.
    var showsNavigationTools = true
    /// The room root offers its customize screen from the menu (the home that used to carry that button is gone).
    var onCustomize: (() -> Void)? = nil
    /// Kept for the callers' sake and ignored (owner, 5 Dec 2026): the page always writes to the day it shows, and the home opens yesterday's page itself.
    var writeDayPreset: String? = nil
    /// Updated only after a root request has waited for open diary drafts to settle.
    var rootReturnToTodayToken: UUID? = nil
    var showsQuestionsAction = true
    /// The day's back button names where it came from when it is not the diary (a day opened from the search results says «البحث»).
    var backTitle: String? = nil
    /// The dock's voice and photo glyphs: today's page opens and the composer starts recording, or opens the photo picker, without the keyboard.
    var launch: DiaryComposerLaunch.Kind? = nil
    @Environment(\.roomTheme) private var roomTheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: GregorianDay?
    @State private var page: DiaryDisplayDay?
    @State private var photoViewer: DiaryPhotoViewerStart?
    @State private var didOpenInitialPhoto = false
    @State private var photoStripToken = 0
    @State private var highlightedEntryID: UUID?
    @State private var highlightGeneration = 0
    @State private var failure: String?
    @State private var composerExpanded = false
    @State private var promptDismissed = false
    @State private var selectedPrompt: String?
    @State private var questionsOpen = false
    @State private var insertAt: Date?
    @State private var anchorLabel: String?
    @State private var inlineEdit: DiaryLineEdit?
    /// Review plan 02 §١–٢: a tap on your own line corrects it where it stands; it is saved when you leave it (another line, another day,
    /// the background, closing the page), and unsaved words stay on the page with a retry.
    @State private var corrections = DiaryCorrections()
    @FocusState private var correctionFocus: String?
    @State private var focusTick = 0
    @State private var composerLaunch: DiaryComposerLaunch?
    @State private var retry = 0
    @State private var todayBox = TodayBox()
    @State private var revealedEntryID: UUID?
    @State private var appearance: DiaryDayAppearance?
    /// The page opened on «today»; when the day boundary passes while it is open, it moves on to the new day instead of becoming an old page.
    @State private var followedToday: GregorianDay?
    /// The same page a year ago, shown quietly on an empty today page (only when something was written then).
    @State private var echo: DiaryDisplayDay?
    @State private var returnDay: GregorianDay?
    @State private var returnDismissed = false
    @State private var archiveOpen = false
    @State private var archiveInitialTab = "calendar"
    @State private var returnToTodayAfterArchiveDismiss = false
    @State private var weekOpen = false
    @State private var searchOpen = false
    @State private var displayNow = Date()
    @State private var travel: DiaryTravelPage?
    @State private var travelReturn: DiaryTravelReturn?
    @Environment(\.scenePhase) private var scenePhase
    @State private var aiComposerOpen = false
    @State private var aiAvailability: MadarAIAvailability = .checking
    @State private var stampsOpen = false
    @State private var editing: DiaryLineEdit?
    @State private var deleteConfirmation: UUID?
    @State private var original: DiaryLineEdit?
    @State private var waitingLetter: DiaryLetterCard?
    @State private var openingLetter: DiaryLetterCard?
    @State private var sealedHere = 0
    @State private var periodLabels: [String: DiaryPeriodLabel] = [:]
    @State private var expandedRuns: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var readingOpen = false
    /// The composer's cursor is in its field: everything that is not the date, the lines or the field steps aside.
    @State private var writingFocused = false
    @State private var reviewOpen = false
    @State private var afterIsha = false
#if DEBUG
    @State private var injectedReadFailures: Set<String> = []
#endif
    /// Travel days wear the air-mail paper everywhere on the page and in its sheets (§7.3).
    private var theme: RoomTheme { travel == nil ? roomTheme : RoomTheme(room: "notes.travel", dark: roomTheme.dark) }
    /// Writing happens in the one inline composer of the root page; a day opened in a sheet (search, hub, week, import) reads, and its pencil opens the full page.
    /// One blurred line for the sealed letters written on this day (a ForEach over the count did not refresh inside the lazy list); its words are never readable.
    @ViewBuilder private var sealedLetterRows: some View {
        if sealedHere > 0 {
            HStack(alignment: .center, spacing: 12) {
                DiaryEnvelope(sealed: true).frame(width: DiaryDayMetrics.timeColumn, height: 26)
                Text("رسالة مختومة تُفتح في وقتها، ولا تُقرأ قبله").font(DiaryType.writing)
                    .redacted(reason: .placeholder).blur(radius: 2.2).accessibilityHidden(true)
            }.padding(.leading, 6).padding(.trailing, 18).padding(.vertical, 10)
                .accessibilityElement(children: .ignore).accessibilityLabel(sealedHere > 1 ? "رسائل مختومة" : "رسالة مختومة")
                .accessibilityIdentifier("diary-sealed-letter-line")
        }
    }
    /// Ramadan's one quiet line under the date (the header draws it with the look chosen in the settings).
    private var ramadanLine: String? {
        guard let appearance, let day = appearance.ramadanDay else { return nil }
        let head = "اليوم " + service.digits.string(day) + " من رمضان"
        let tail = appearance.iftarAt.map { "الإفطار بعد " + countdown($0) } ?? (appearance.night ? "ليلة من رمضان" : nil)
        return tail.map { MadarInlineText.joined([head, $0]) } ?? head
    }
    private var inlineWriting: Bool { shownDay == today }
    private var visiblePrompt: String? { selectedPrompt ?? prompt }
    private var friday: Bool { appearance?.friday == true && travel == nil }
    private var shownDay: GregorianDay { selected ?? day }
    private var service: AppDiaryService { AppDiaryService(app: app) }
    private var canReadDiary: Bool { app.protectedDataAuthorized }
    private var pageReloadID: String {
        [shownDay.description, String(app.prayerRevision), String(retry), canReadDiary ? "open" : "closed"].joined(separator: ":")
    }
    private var aiAvailabilityID: String { [page?.id ?? "loading", String(retry), String(page?.lines.count ?? 0)].joined(separator: ":") }
    private var analysisText: String {
        guard let page else { return "" }
        return page.lines
            .filter { ["normal", "late", "ghad", "margin"].contains($0.kind) }
            .map { $0.markdown == true ? DayOneMarkdown.plain($0.text) : $0.text }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }
    /// «Today» is read from the store once and kept (every row asks for it on every redraw); the 30-second tick and the foreground refresh renew it.
    private var today: GregorianDay {
        if let cached = todayBox.value { return cached }
        let fresh = (try? service.currentDay()) ?? day
        todayBox.value = fresh
        return fresh
    }
    private var first: FirstCalendar { app.diaryFirstCalendar }
    private func openArchive(tab: String) {
        archiveInitialTab = tab
        archiveOpen = true
    }
    private var secondInk: Color {
        switch app.string("notes.secondInk") {
        case "green": theme.color("ghad");
        case "brown": theme.color("autoInkText");
        default: theme.color("pencil")
        }
    }
    var body: some View {
        Group {
            if embeddedInNavigationStack { dayContent }
            else {
                NavigationStack { dayContent }
                    .presentationSizing(.page)
            }
        }.toolbarVisibility(.visible, for: .navigationBar)
    }
    @ViewBuilder private var dayContent: some View {
            VStack(spacing: 0) {
                if let travel {
                    DiaryTravelHeader(
                        page: travel, subtitle: service.bothDates(shownDay, calendar: first),
                        distance: service.kilometres(travel.kilometres), digits: service.digits,
                        day: shownDay, today: today, selected: $selected, onReturnToToday: onReturnToToday)
                } else {
                    DiaryDayHeader(app: app, theme: theme, shownDay: shownDay, today: today, appearance: appearance, friday: friday, selected: $selected,
                                   onReturnToToday: onReturnToToday, ramadan: ramadanLine,
                                   weekAvailable: friday && appearance?.weekAvailable == true, onWeek: { weekOpen = true })
                }
                // The memory rail belongs to the home; a page being written on never carries it.
                if let memoryRail, !composerExpanded, !writingFocused { memoryRail }
                // A due letter is never hidden by the way today's page opens (the home dock opens it with the cursor in the field).
                if !composerExpanded {
                if shownDay == today, let waitingLetter {
                    DiaryLetterWaitingCard(
                        letter: waitingLetter, digitsTitle: service.diaryDates(waitingLetter.writtenDay)
                    ) { openingLetter = waitingLetter }.padding(.horizontal, 18).padding(.vertical, 6)
                }
                }
                // While the cursor is in the field the page keeps only its date, its lines and the field: the cards wait until it leaves.
                if !composerExpanded, !writingFocused {
                if let returnDay, !returnDismissed {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("آخر صفحة كتبتها: " + service.bothDates(returnDay, calendar: first)).font(DiaryType.label)
                        Text("لا تحتاج إلى تعويض شيء.").font(MadarTypography.body())
                        if shownDay != today && onReturnToToday == nil {
                            HStack(spacing: 8) {
                                Button {
                                    returnDismissed = true
                                    if let onReturnToToday { onReturnToToday() } else { selected = nil }
                                } label: {
                                    Text("ابدأ من اليوم").frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(
                                        theme.background
                                    ).background(theme.ink, in: .capsule)
                                }.accessibilityIdentifier("diary-return-write")
                            }.font(DiaryType.label).buttonStyle(.madarPlain)
                        }
                    }.padding(16).overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
                        .accessibilityElement(children: .contain).accessibilityIdentifier("diary-return")
                }
                if let travelReturn {
                    DiaryTravelReturnCard(
                        trip: travelReturn, days: dayCount(travelReturn.days),
                        distance: service.kilometres(travelReturn.kilometres)
                    ) { stampsOpen = true }.padding(.horizontal, 18).padding(.vertical, 6)
                }
                }
                GeometryReader { geometry in
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if let page, page.day == shownDay, canReadDiary {
                                    // 10 Nov owner design: the day is one flow — the day's library photos on top, then every line, recording and attachment in the order it happened.
                                    if travel == nil { dayPhotoStrip }
                                    let flow = page.lines
                                    let mediaByEntry = Dictionary(grouping: page.media, by: \.entryID)
                                    let runs = autoRuns(flow, mediaByEntry: mediaByEntry)
                                    // Owner, 30 Nov 2026: two or more photos on the day are one gallery, placed at the first line that carries a photo.
                                    // Each photo keeps its own entry's actions (the pager asks for them by media id), and an unreadable one stays a card.
                                    // Owner, 13 Dec 2026: a photo added later to a past day stays its own card so the «أُضيف في» line can sit under it.
                                    let lateMedia = Set(page.media.filter { page.added[$0.entryID] != nil }.map(\.id))
                                    let pagerPhotos = page.photos.filter { !lateMedia.contains($0.id) }
                                    let pagerLine = pagerPhotos.count >= 2 ? flow.first(where: { line in (mediaByEntry[line.id] ?? []).contains { media in media.kind == "photo" && !lateMedia.contains(media.id) } })?.id : nil
                                    let displayableTimeLineIDs = Set(flow.compactMap { line -> String? in
                                        if let run = runs[line.id], run.texts.count >= 2, !expandedRuns.contains(run.id) { return nil }
                                        let attached = mediaByEntry[line.id] ?? []
                                        let hasAudio = attached.contains { $0.kind == "audio" && $0.ownsLine }
                                        let silent = !attached.isEmpty && line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        guard hasAudio || silent else { return line.id }
                                        let cards = attached.filter { !(pagerLine != nil && $0.kind == "photo" && !lateMedia.contains($0.id)) }
                                        let timedCard = silent ? cards.first?.id : cards.first(where: { $0.kind == "audio" })?.id
                                        return timedCard == nil ? nil : line.id
                                    })
                                    let visibleTimeLabels = DiaryTimelineTimes.visibleLabelIDs(
                                        lines: flow, displayableLineIDs: displayableTimeLineIDs,
                                        periodLabelIDs: Set(periodLabels.keys), focusedLineID: corrections.active?.id
                                    )
                                    ForEach(flow, id: \.id) { line in
                                        let attached = mediaByEntry[line.id] ?? []
                                        // Only the entry's own recording is its transcript; an imported audio file beside the words keeps the words visible.
                                        let hasAudio = attached.contains { $0.kind == "audio" && $0.ownsLine }
                                        // Owner, 10 Dec 2026: an entry that is only a photo (Day One brings many) shows its time on the photo
                                        // itself, not as a time over an empty line.
                                        let silent = !attached.isEmpty && line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        // Owner, 13 Dec 2026: a missing attachment keeps its own slot in the entry's order (Day One's inline order), each with its reason.
                                        let cards = attached.filter { !(pagerLine != nil && $0.kind == "photo" && !lateMedia.contains($0.id)) }
                                        let timedCard = silent ? cards.first?.id : cards.first(where: { $0.kind == "audio" })?.id
                                        // A recording's text is its transcript: the card below shows it whole and editable, so the line itself is not repeated.
                                        if let label = periodLabels[line.id] { DiaryPeriodHeadingRow(label: label) }
                                        if let run = runs[line.id], run.texts.count >= 2, !expandedRuns.contains(run.id) {
                                            // 14 Nov owner (T10): what Madar wrote for a chapter is one faint line; a tap opens it.
                                            if run.first { autoRunSummary(run).id("diary-entry-" + line.id) }
                                        } else if !hasAudio && !silent {
                                            lineRow(line, page: page, showsTime: visibleTimeLabels.contains(line.id)).id("diary-entry-" + line.id)
                                            if let run = runs[line.id], run.texts.count >= 2, run.last == line.id { collapseRunButton(run) }
                                        }
                                        if line.id == pagerLine {
                                            DiaryPhotoPager(photos: pagerPhotos, open: { photoViewer = .init(id: $0.uuidString) }) { id in
                                                if let entry = page.media.first(where: { $0.id == id })?.entryID,
                                                   let photoLine = flow.first(where: { $0.id == entry }) {
                                                    lineActions(photoLine, page: page)
                                                }
                                            }
                                                .padding(.vertical, 10).padding(.leading, DiaryDayMetrics.contentLeading).padding(.trailing, 18)
                                                .id("diary-photos-" + line.id)
                                        }
                                        ForEach(cards) { media in
                                            DiaryMediaCard(app: app, media: media, transcript: media.ownsLine ? line.text : "", onFilled: { Task { await refreshLines() } },
                                                           openPhoto: { photoViewer = .init(id: $0.id.uuidString) }, onRetry: { retry += 1 })
                                                .overlay(alignment: .topLeading) {
                                                    if media.id == timedCard, visibleTimeLabels.contains(line.id) {
                                                        Text(service.time(line.at, zone: line.tzID)).font(DiaryType.label).lineLimit(1).minimumScaleFactor(0.92)
                                                            .foregroundStyle(theme.color("ink3Text")).frame(width: DiaryDayMetrics.timeColumn).padding(.leading, 6).padding(.top, 20)
                                                    }
                                                }
                                                .id(hasAudio ? "diary-entry-" + line.id : media.id.uuidString)
                                                // 10 Nov owner: a photo or recording is as free as a line — hold it to delete, copy or write after it.
                                                .contextMenu { lineActions(line, page: page) }
                                        }
                                        // A line with words shows «أُضيف في» inside its own row; a recording or a photo-only entry shows it under its card.
                                        if page.added[line.id] != nil, silent || hasAudio { addedLine(line, page: page).padding(.leading, DiaryDayMetrics.contentLeading).padding(.trailing, 18).padding(.bottom, 6) }
                                    }
                                    sealedLetterRows
                                    if pagerLine == nil, !page.media.contains(where: { $0.id == page.photoID }), let data = page.photo {
                                        DiaryDataThumbnail(data: data, maxPixel: 900) { image in image.resizable().scaledToFill() }
                                            .frame(maxWidth: .infinity).aspectRatio(4 / 3, contentMode: .fit)
                                            .clipShape(.rect(cornerRadius: 16)).padding(.vertical, 12)
                                            .accessibilityLabel("صورة من هذا اليوم")
                                    }
                                    if page.lines.isEmpty && page.photo == nil {
                                        Text(shownDay == today ? "صفحة تنتظر سطرك." : "لم تُكتب سطور في هذا اليوم.")
                                            .font(DiaryType.writing)
                                            .foregroundStyle(theme.color("ink3Text"))
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .padding(.leading, DiaryDayMetrics.contentLeading)
                                            .padding(.trailing, 18)
                                            .padding(.vertical, 40)
                                            .accessibilityIdentifier("diary-day-empty-invitation")
                                        if shownDay == today, let echo { echoBlock(echo) }
                                    }
                                } else if !canReadDiary {
                                    Text("تُتاح المذكرات عند فتح الجهاز.").font(DiaryType.writing).padding(30)
                                } else if failure == nil {
                                    ProgressView("تُفتح الصفحة…").padding(30)
                                }
                                if let failure {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text(failure).font(MadarTypography.body()).accessibilityIdentifier("diary-day-read-error")
                                        Button { retry += 1 } label: { Text("حاول مرة أخرى").frame(minHeight: 44).contentShape(Rectangle()) }
                                            .accessibilityIdentifier("diary-day-read-retry")
                                    }.padding(20)
                                }
                                Spacer(minLength: 70)
                            }.padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).frame(
                                minHeight: geometry.size.height, alignment: .topLeading
                            ).background {
                                Canvas { context, size in
                                    // Entries differ in height, so a fixed grid of rules cut through letters: each line row draws its own rule instead.
                                    if shownDay == today, travel == nil {
                                        // The flow's rail: one thin line beside the times, the way the day runs (RTL: the time column is on the right).
                                        var rail = Path(); rail.move(to: .init(x: size.width - DiaryDayMetrics.marginX, y: 8)); rail.addLine(to: .init(x: size.width - DiaryDayMetrics.marginX, y: size.height - 70))
                                        context.stroke(rail, with: .color(theme.accent.opacity(0.35)), lineWidth: 1)
                                    }
                                    var margin = Path(); margin.move(to: .init(x: size.width - DiaryDayMetrics.marginX, y: 0));
                                    margin.addLine(to: .init(x: size.width - DiaryDayMetrics.marginX, y: size.height))
                                    context.stroke(margin, with: .color(theme.color("margin")), lineWidth: 1)
                                }
                            }
                        }.overlay(alignment: .topTrailing) {
                            if let travel, !typeSize.isAccessibilitySize {
                                DiaryPassportStamp(city: travel.city, date: service.stampDate(travel.arrival)).padding(
                                    .top, 40
                                ).padding(.trailing, 4)
                            }
                        }
                        .onChange(of: page?.lines.map(\.id), initial: true) { old, new in
                            revealInitialEntry(using: proxy)
                            // A line just written is brought into view (the keyboard and the composer cover the foot of the page); a whole page loading is not.
                            if let old, let new, new.count > old.count, new.count - old.count <= 2 {
                                let previous = Set(old)
                                // Margin notes on a past page scroll too; a silent photo entry has no line row, its card carries the id.
                                if let added = page?.lines.first(where: {
                                    !previous.contains($0.id) && !Self.autoKinds.contains($0.kind)
                                }), inlineWriting || added.kind == "margin" || added.kind == "late" {
                                    let attached = page?.media.filter { $0.entryID == added.id } ?? []
                                    let silent = !attached.isEmpty && added.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    let target = silent && !attached.contains { $0.kind == "audio" }
                                        ? (attached.first(where: { $0.kind != "missing" })?.id.uuidString ?? "diary-entry-" + added.id)
                                        : "diary-entry-" + added.id
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                                        proxy.scrollTo(target, anchor: .center)
                                    }
                                }
                            }
                        }
                        .onChange(of: initialEntryID) { _, _ in revealedEntryID = nil; revealInitialEntry(using: proxy) }
                        .onChange(of: initialEntryRouteID) { _, requestID in
                            if requestID != nil { revealedEntryID = nil; revealInitialEntry(using: proxy) }
                        }
                    }
                }.frame(maxHeight: composerExpanded ? 0 : .infinity).clipped()
                writingArea
            }
            // iPad: the page is a column of paper in the middle, not lines stretched across the screen.
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
            .background(theme.background).foregroundStyle(theme.ink).environment(\.roomTheme, theme).scrollDismissesKeyboard(inlineWriting ? .never : .interactively)
            .toolbar {
                // One «⋯» holds every tool of the page (owner, 5 Dec 2026); nothing else sits in the bar.
                ToolbarItem(placement: .topBarTrailing) { moreMenu }
                if !embeddedInNavigationStack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Label(backTitle ?? (onReturnToToday == nil ? "المذكرات" : "الذكريات"), systemImage: "chevron.backward")
                        }.accessibilityIdentifier("diary-day-close")
                    }
                }
            }
            .toolbarBackground(theme.background, for: .navigationBar).tint(theme.accent)
            // Deleting a line needs no confirmation: the «تراجع» badge that follows is enough.
            .onChange(of: deleteConfirmation) { _, id in
                guard let id else { return }
                deleteConfirmation = nil
                Task {
                    do { try await app.executeDiaryCommand("diary.deleteEntry", payload: ["entryID": .string(id.uuidString)]) }
                    catch { failure = madarUserMessage(error) }
                }
            }
            .fullScreenCover(isPresented: $searchOpen) { DiarySearchView(app: app, onReturnToToday: { if let onReturnToToday { onReturnToToday() } else { selected = nil } }).environment(\.roomTheme, theme) }
            .fullScreenCover(item: $photoViewer, onDismiss: { photoStripToken += 1 }) { start in
                DiaryPhotoViewer(app: app, day: shownDay, load: { await refreshLines(); return viewerItems() }, selection: start.id).environment(\.roomTheme, theme)
            }
            .fullScreenCover(isPresented: $archiveOpen, onDismiss: {
                guard returnToTodayAfterArchiveDismiss else { return }
                returnToTodayAfterArchiveDismiss = false
                if let onReturnToToday { onReturnToToday() } else { selected = nil }
            }) {
                DiaryHubView(app: app, initialTab: archiveInitialTab, onReturnToToday: {
                    returnToTodayAfterArchiveDismiss = true
                })
                    .environment(\.roomTheme, theme).madarSheetErrorAlert(app)
            }
            .sheet(item: $openingLetter, onDismiss: { retry += 1 }) { letter in
                DiaryLetterMoment(app: app, letter: letter).environment(\.roomTheme, theme)
            }
            .sheet(isPresented: $aiComposerOpen) {
                MadarAIAnalysisSheet(app: app, kind: .diary, initialScope: .day, initialDay: shownDay)
                    .environment(\.roomTheme, theme)
            }
            .sheet(item: $editing) { edit in
                DiaryLineEditSheet(app: app, edit: edit) { }.environment(\.roomTheme, theme)
                    .diaryRootDraftBlocking(app)
            }
            .sheet(item: $original) { first in
                DiaryOriginalSheet(text: first.text).environment(\.roomTheme, theme).presentationDetents([
                    .medium, .large,
                ])
            }
            .fullScreenCover(isPresented: $readingOpen) { DiaryReadingView(app: app, start: shownDay).environment(\.roomTheme, theme) }
            .sheet(isPresented: $reviewOpen) {
                DiaryNightReviewView(app: app, day: shownDay, page: page) { Task { await refreshLines() } }
                    .environment(\.roomTheme, theme).madarSheetErrorAlert(app)
            }
            .sheet(isPresented: $stampsOpen) { DiaryStampsView(app: app).environment(\.roomTheme, theme) }
            .sheet(isPresented: $weekOpen) { DiaryWeekView(app: app, day: shownDay).environment(\.roomTheme, theme) }
            .sheet(isPresented: $questionsOpen) {
                NavigationStack {
                    ScrollView {
                        DiaryQuestionsCard(app: app) { question in
                            selectedPrompt = question
                            promptDismissed = false
                            questionsOpen = false
                            composerExpanded = true
                            focusTick += 1
                        }.padding(18)
                    }
                    .navigationTitle("أسئلة الكتابة")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("تمّ") { questionsOpen = false }
                        }
                    }
                }.presentationSizing(.page).environment(\.roomTheme, theme)
            }
            // N04: letters are checked when the diary is open and the app comes to the foreground.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { followToday(); aiAvailability = .checking; retry += 1 }
                else if phase == .background { aiComposerOpen = false; endCorrection() }
            }
            .onChange(of: correctionFocus) { old, new in
                // The field being corrected lost the cursor (a tap on the page, the composer, the keyboard put away): that is a boundary.
                guard let current = corrections.active, old == current.id, new != current.id else { return }
                endCorrection()
            }
            .onChange(of: inlineEdit) { _, value in if value != nil { endCorrection() } }
            .onDisappear { endCorrection() }
            .onChange(of: expandComposerOnOpen) { _, open in if open, inlineWriting { composerExpanded = true } }
            .onChange(of: shownDay) { _, _ in
                endCorrection()
                clearDayContent()
                inlineEdit = nil; insertAt = nil; anchorLabel = nil; composerExpanded = false; writingFocused = false
            }
            .onChange(of: rootReturnToTodayToken) { _, token in
                guard embeddedInNavigationStack, token != nil else { return }
                selected = nil
            }
            .onChange(of: canReadDiary) { _, canRead in
                if canRead {
                    aiAvailability = .checking
                    retry += 1
                } else {
                    aiComposerOpen = false
                    aiAvailability = .checking
                    clearDayContent()
                    photoViewer = nil; readingOpen = false; reviewOpen = false; original = nil; editing = nil
                    openingLetter = nil; questionsOpen = false
                    retry += 1
                }
            }
            .task {
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .seconds(30)); displayNow = service.clock(); followToday()
                        // One failed read must not end the loop: it is what moves an open page on at the day boundary.
                        if canReadDiary, let fresh = try? service.appearance(shownDay) { appearance = fresh }
                    } catch { break }
                }
            }
            .task(id: pageReloadID) { await loadDiaryPage() }
            .task {
                guard focusComposerOnOpen || expandComposerOnOpen || launch != nil else { return }
                // After the push settles; an earlier focus request is dropped before the field joins its window.
                try? await Task.sleep(for: .milliseconds(450))
                if inlineWriting, let launch { composerLaunch = DiaryComposerLaunch(kind: launch) }
                else if inlineWriting { if expandComposerOnOpen { composerExpanded = true } else { focusTick += 1 } }
            }
            .task(id: aiAvailabilityID) {
                guard page != nil, !analysisText.isEmpty else { aiAvailability = .checking; return }
                // No reset to «checking» here: the button stays put while a new line is saved, instead of blinking away and back.
                aiAvailability = await MadarAIAvailabilityChecker.check()
            }
    }

    private var canAskAI: Bool {
        canReadDiary && !analysisText.isEmpty && (aiAvailability == .ready || aiAvailability == .needsDownload)
    }
    /// Every tool of the page in one menu, in the order a writer reaches for them: read, find, then the page's own helpers.
    private var moreMenu: some View {
        Menu {
            Section {
                Button { readingOpen = true } label: { Label("اقرأ", systemImage: "book") }.accessibilityIdentifier("diary-day-read")
                if showsNavigationTools {
                    Button { searchOpen = true } label: { Label("ابحث في مذكراتك", systemImage: "magnifyingglass") }.accessibilityIdentifier("diary-day-search")
                    if showsArchiveShortcuts {
                        Button { openArchive(tab: "timeline") } label: { Label("كل الذكريات", systemImage: "clock.arrow.circlepath") }.accessibilityIdentifier("diary-day-archive")
                    }
                }
            }
            Section {
                if shownDay == today, travel == nil {
                    Button { reviewOpen = true } label: { Label("محاسبة اليوم", systemImage: "moon.stars") }.accessibilityIdentifier("diary-day-review")
                }
                if inlineWriting, showsQuestionsAction {
                    Button { questionsOpen = true } label: { Label("أسئلة الكتابة", systemImage: "questionmark.bubble") }
                        .accessibilityIdentifier("diary-day-questions")
                }
                if canAskAI {
                    Button { aiComposerOpen = true } label: {
                        Label(aiAvailability == .ready ? "اسأل عن هذا اليوم" : "جهّز المساعد على جهازك", systemImage: "sparkles")
                    }.accessibilityIdentifier("diary-ai-analysis")
                }
                if let onCustomize { Button { onCustomize() } label: { Label("خصّص المذكرات", systemImage: "slider.horizontal.3") }.accessibilityIdentifier("diary-customize") }
            }
        } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("المزيد").accessibilityIdentifier("diary-day-more").madarTourAnchor(.diaryBrowse)
    }

    private func clearDayContent() {
        page = nil
        periodLabels = [:]
        expandedRuns = []
        highlightedEntryID = nil
        revealedEntryID = nil
        appearance = nil
        travel = nil
        travelReturn = nil
        echo = nil
        returnDay = nil
        waitingLetter = nil
        sealedHere = 0
        afterIsha = false
        failure = nil
    }

    /// The foot of the page: the undo line, a chosen question and the writing area (the composer on today's root page).
    @ViewBuilder private var writingArea: some View {
                VStack(spacing: 8) {
                    if app.undoToastVisible {
                        app.undoToast().hostsUndo(app)
                            .accessibilityIdentifier("diary-day-undo")
                    }
                    if inlineWriting, let prompt = visiblePrompt, !promptDismissed {
                        HStack(alignment: .top, spacing: 8) {
                            Text(prompt).font(.custom("thmanyahseriftext-Regular", size: 17, relativeTo: .body)).foregroundStyle(theme.color("ink3Text"))
                                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("diary-day-prompt")
                            Button { promptDismissed = true } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle()) }
                                .buttonStyle(.madarPlain).foregroundStyle(theme.color("ink3Text")).accessibilityLabel("أخفِ السؤال")
                        }.padding(.horizontal, 22)
                    }
                    // 14 Nov (T10/T12): every page is written in the one composer; an older page takes a note in its margin (no second editor).
                    DiaryInlineComposer(app: app, insertAt: $insertAt, anchor: $anchorLabel, edit: $inlineEdit, focusTick: $focusTick,
                                        expanded: $composerExpanded, page: page, margin: shownDay == today ? nil : shownDay, launch: composerLaunch,
                                        onFocusChange: { writingFocused = $0 }, saved: { Task { await refreshLines() } })
                        .id(shownDay).madarTourAnchor(.diaryWrite)
                    if travel != nil {
                        Button { stampsOpen = true } label: {
                            Text("الأختام").font(DiaryType.label).foregroundStyle(theme.accent).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).padding(.horizontal, 18).accessibilityIdentifier("diary-stamps-open")
                    }
                }.background(theme.background)
    }
    /// After a line or photo is added only the page's lines are read again; closed-day preparation, letters and the AI check stay as they were.
    @MainActor private func refreshLines() async {
        guard canReadDiary else { return }
        let target = shownDay
        do {
            let fresh = try await service.dayOffMain(target)
            guard !Task.isCancelled, target == shownDay, canReadDiary else { return }
            for correction in app.failedDiaryCorrectionDrafts(for: fresh.lines.map(\.id)) { corrections.restorePending(correction) }
            page = fresh; periodLabels = service.periodLabels(for: fresh); echo = nil
            openInitialPhotoIfAvailable(in: fresh)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, target == shownDay, canReadDiary else { return }
            failure = madarUserMessage(error)
        }
    }
    @MainActor private func followToday() {
        todayBox.value = nil
        guard let followed = followedToday, let now = try? service.currentDay(), now != followed else { return }
        followedToday = now
        if selected == nil || selected == followed { selected = now }
    }
    @MainActor private func loadDiaryPage() async {
        let target = shownDay
        if followedToday == nil, selected == nil, day == today { followedToday = day }
        do {
            guard canReadDiary else { return }
            if page?.day != target { aiComposerOpen = false; aiAvailability = .checking }
            try await service.prepareClosedDay(target)
            guard !Task.isCancelled, canReadDiary, target == shownDay else { return }
            let displayPage = try await service.dayOffMain(target)
            try Task.checkCancellation()
            guard canReadDiary, target == shownDay else { return }
            for correction in app.failedDiaryCorrectionDrafts(for: displayPage.lines.map(\.id)) { corrections.restorePending(correction) }
            page = displayPage
            openInitialPhotoIfAvailable(in: displayPage)
            periodLabels = service.periodLabels(for: displayPage)
            afterIsha = target == today && service.ishaPassed(on: target)
            appearance = try service.appearance(target)
            travel = try service.travel(target)
            travelReturn = travel == nil ? try service.travelReturn(target) : nil
            displayNow = service.clock()
            let old = target == today && displayPage.lines.isEmpty && displayPage.photo == nil
                ? try? await service.dayOffMain(aYearAgo) : nil
            guard !Task.isCancelled, canReadDiary, target == shownDay else { return }
            echo = old.flatMap { $0.lines.isEmpty && $0.photo == nil ? nil : $0 }
            let latestWrittenDay = try await service.returnAfterAbsenceOffMain(target)
            guard !Task.isCancelled, canReadDiary, target == shownDay else { return }
            returnDay = latestWrittenDay
            if target == today { try? await service.refreshLetters() }
            guard !Task.isCancelled, canReadDiary, target == shownDay else { return }
            do {
#if DEBUG
                try injectReadFailureOnce("letters")
#endif
                let letters = try service.letters()
                waitingLetter = letters.first { $0.state == .eligible }
                sealedHere = letters.filter { $0.writtenDay == target && $0.state != .opened }.count
            } catch {
                waitingLetter = nil; sealedHere = 0
                failure = madarUserMessage(error)
                return
            }
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, canReadDiary, target == shownDay else { return }
            failure = madarUserMessage(error)
        }
    }
#if DEBUG
    private func injectReadFailureOnce(_ key: String) throws {
        let environment = ProcessInfo.processInfo.environment
        guard !injectedReadFailures.contains(key),
              environment["MADAR_UI_DIARY_DAY_READ_FAILURE_ONCE"] == key,
              environment["MADAR_UI_DIARY_FIXTURE"] == "letters",
              environment["MADAR_UI_STORE_ID"] != nil else { return }
        injectedReadFailures.insert(key)
        throw CocoaError(.fileReadUnknown)
    }
#endif
    /// «في مثل هذا اليوم»: one quiet line from the same day a year ago, on a page that has nothing yet. A tap opens that day.
    private func echoBlock(_ old: DiaryDisplayDay) -> some View {
        Button { selected = old.day } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("في مثل هذا اليوم قبل سنة").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                Text(old.excerpt).font(DiaryType.writing).italic().lineSpacing(8).lineLimit(3).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(service.bothDates(old.day, calendar: first)).font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
            }.padding(.top, 14).overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                .padding(.horizontal, 54).contentShape(Rectangle())
        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-day-echo")
    }
    private func countdown(_ date: Date) -> String {
        let formatter = DateComponentsFormatter(); formatter.unitsStyle = .full;
        formatter.allowedUnits = [.hour, .minute]; formatter.maximumUnitCount = 2
        var calendar = Calendar(identifier: .gregorian);
        calendar.locale = Locale(
            identifier: app.string("core.numerals") == "western" ? "ar_SA@numbers=latn" : "ar_SA@numbers=arab");
        formatter.calendar = calendar
        return formatter.string(from: max(0, date.timeIntervalSince(displayNow))) ?? "أقل من دقيقة"
    }

    private var aYearAgo: GregorianDay {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = app.activePlace.timeZone
        return calendar.date(byAdding: .year, value: -1, to: today.date(in: app.activePlace.timeZone)).map {
            GregorianDay.containing($0, in: app.activePlace.timeZone)
        } ?? today.adding(days: -365)
    }
    /// Arabic counted noun: يوم واحد، يومان، ٣–١٠ أيام، ١١–٩٩ يومًا، ١٠٠ يوم.
    private func dayCount(_ n: Int) -> String {
        if n == 1 { return "يوم واحد" }; if n == 2 { return "يومان" }
        let r = n % 100; return service.digits.string(n) + ((3...10).contains(r) ? " أيام" : r <= 2 ? " يوم" : " يومًا")
    }
    private static let rooms = [
        "salah": "الصلاة", "quran": "القرآن", "mal": "المال", "habits": "العادات", "mihbara": "المحبرة",
    ]
    /// RU1: the joiner picks «، » when the line ends in a digit.
    private func roomSuffix(_ line: DiaryDisplayLine) -> String {
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines),
            joined = MadarInlineText.joined([text, Self.rooms[line.kind] ?? ""])
        return String(joined.dropFirst(text.count))
    }
    private func styledLine(_ line: DiaryDisplayLine, auto: Bool) -> AttributedString {
        var content = line.markdown == true
            ? ((try? AttributedString(
                markdown: line.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(line.text))
            : AttributedString(line.text)
        // Thmanyah has no «٬» or «٫», so the fallback font draws them wide («١٤٠ , ٠٠»); use its own shapes, as displayFigure does.
        if thmanyahBundled {
            for (mark, shape, scale, raise) in [("٬", "،", 0.65, 0.23), ("٫", ",", 0.9, 0.0)] {
                while let range = content.range(of: mark) {
                    var glyph = AttributedString(shape)
                    glyph.font = .custom("thmanyahseriftext-Regular", size: (auto ? 17 : 19) * scale, relativeTo: .body)
                    if raise > 0 { glyph.baselineOffset = (auto ? 17 : 19) * raise }
                    content.replaceSubrange(range, with: glyph)
                }
            }
        }
        if auto {
            var suffix = AttributedString(roomSuffix(line))
            suffix.font = .custom("thmanyahsans-Regular", size: 11, relativeTo: .caption2)
            content.append(suffix)
        }
        return content
    }
    /// The day's photos from the library, on top of the flow: a tap adds one to the page, the rest stay a preview.
    @ViewBuilder private var dayPhotoStrip: some View {
        DiaryDayPhotos(app: app, day: shownDay) { asset in
            guard let data = await DiaryPhotoLibrary.data(asset), let copy = await Task.detached(priority: .userInitiated, operation: { DiaryPhotoLibrary.smallCopy(of: data) }).value else { return false }
            do { try await service.appendMedia(data: copy, kind: "photo", contentType: "image/jpeg", day: "today", writingDay: shownDay, assetID: asset.localIdentifier); await refreshLines(); return true }
            catch { failure = madarUserMessage(error); return false }
        } open: { asset in photoViewer = .init(id: "asset:" + asset.localIdentifier) }
            .id(photoStripToken).padding(.leading, DiaryDayMetrics.contentLeading).padding(.trailing, 18).padding(.bottom, 10).accessibilityIdentifier("diary-day-photo-strip")
    }
    /// The day's photos for the viewer: those on the page in the order they happened, then the day's library photos not on any page.
    private func viewerItems() -> [DiaryViewerItem] {
        var items: [DiaryViewerItem] = []
        if let page {
            let mediaByEntry = Dictionary(grouping: page.media, by: \.entryID)
            for line in page.lines {
                for media in mediaByEntry[line.id] ?? [] where media.kind == "photo" {
                    items.append(.init(id: media.id.uuidString, mediaID: media.id, assetID: media.assetID, lineID: line.id, comment: line.text, data: media.data))
                }
            }
            if let cover = page.photoID, let photo = page.photos.first(where: { $0.id == cover }),
               !items.contains(where: { $0.mediaID == cover }) {
                items.insert(.init(id: cover.uuidString, mediaID: cover, comment: "", data: photo.data), at: 0)
            }
        }
        guard travel == nil else { return items }
        let linked = DiaryPhotoLibrary.linkedIDs(app)
        for asset in DiaryPhotoLibrary.assets(on: shownDay, timeZone: app.activePlace.timeZone) where !linked.contains(asset.localIdentifier) {
            items.append(.init(id: "asset:" + asset.localIdentifier, assetID: asset.localIdentifier, comment: ""))
        }
        return items
    }
    @MainActor private func openInitialPhotoIfAvailable(in loadedPage: DiaryDisplayDay? = nil) {
        guard !didOpenInitialPhoto, let initialPhotoID, let loadedPage = loadedPage ?? page else { return }
        let exists = loadedPage.photoID?.uuidString == initialPhotoID
            || loadedPage.media.contains { $0.kind == "photo" && $0.id.uuidString == initialPhotoID }
        guard exists else { return }
        didOpenInitialPhoto = true
        photoViewer = .init(id: initialPhotoID)
    }
    /// 10 Nov owner: no permanent «اكتب هنا» between every item. Any line is the place to write: its menu (or a tap on a room's own line) writes right after it, in time.
    private func writeAfter(_ line: DiaryDisplayLine, page: DiaryDisplayDay) {
        guard inlineWriting else { return }
        let flow = page.lines
        if let index = flow.firstIndex(where: { $0.id == line.id }), index < flow.count - 1 {
            let gap = flow[index + 1].at.timeIntervalSince(line.at)
            insertAt = gap > 2 ? line.at.addingTimeInterval(gap / 2) : line.at.addingTimeInterval(1)
            anchorLabel = String(line.text.prefix(24))
        } else { insertAt = nil; anchorLabel = nil }
        inlineEdit = nil; focusTick += 1
    }
    /// A tap on a line you wrote changes it in the field at the foot of today's page; older days use the sheet (it explains the «عُدّل» mark).
    private func editLine(_ line: DiaryDisplayLine) {
        if inlineWriting { insertAt = nil; anchorLabel = nil; inlineEdit = .init(id: line.id, text: line.text) }
        else { editing = .init(id: line.id, text: line.text) }
    }
    /// Your own plain lines are corrected in place; a line with formatting keeps the formatted surface (its marks are never shown raw),
    /// and a room's line (or a tap on today's page elsewhere) writes after it as before.
    private func canCorrect(_ line: DiaryDisplayLine, page: DiaryDisplayDay) -> Bool {
        page.editable.contains(line.id) && !DiaryRichText.hasFormatting(line.text)
    }
    private func tapLine(_ line: DiaryDisplayLine, page: DiaryDisplayDay) {
        guard corrections.active?.id != line.id else { return }
        if canCorrect(line, page: page) { beginCorrection(line) } else { endCorrection(); writeAfter(line, page: page) }
    }
    private func beginCorrection(_ line: DiaryDisplayLine) {
        if inlineEdit != nil { inlineEdit = nil }
        if let failed = app.failedDiaryCorrectionDraft(for: line.id) { corrections.restorePending(failed) }
        else if let pending = app.diaryCorrectionDraft(for: line.id) { corrections.restoreSaving(pending) }
        if let leaving = corrections.begin(id: line.id, text: line.text) { saveCorrection(leaving) }
        correctionFocus = line.id
    }
    private func endCorrection() {
        if let leaving = corrections.end() { saveCorrection(leaving) }
    }
    private func retryCorrection(_ id: String) {
        if let failed = corrections.takeFailed(id) { saveCorrection(failed) }
    }
    /// Queued with the composer's draft writes, so the next page reads after it; a failure keeps the words under their line.
    private func saveCorrection(_ correction: DiaryLineCorrection) {
        corrections.started(correction)
        app.updateDiaryCorrectionDraft(correction)
        app.markDiaryCorrectionSaving(correction)
        let expectedContainer = app.container
        let service = service
        DiaryDraftFlush.run {
            guard let latest = app.queuedDiaryCorrectionSave(correction) else { return }
            app.markDiaryCorrectionSubmitted(latest)
            do {
                let revision = try await service.edit(latest.id, text: latest.text, expectedContainer: expectedContainer)
                guard app.container === expectedContainer else { return }
                let followUp = app.completeDiaryCorrection(latest, revisionID: revision)
                corrections.finished(latest, saved: true)
                await refreshLines()
                // After the freeze the corrected line is a new row: a field reopened on it meanwhile follows it (and keeps the cursor).
                if page?.lines.contains(where: { $0.id == revision }) == true {
                    let refocus = correctionFocus == latest.id
                    corrections.moved(from: latest.id, to: revision, after: latest)
                    if refocus { correctionFocus = revision }
                }
                if let followUp {
                    if corrections.active?.id == followUp.id { corrections.adoptNewer(followUp) }
                    else { saveCorrection(followUp) }
                }
            } catch {
                guard app.container === expectedContainer else { return }
                app.retainFailedDiaryCorrection(latest)
                corrections.finished(latest, saved: false)
                if let failed = app.failedDiaryCorrectionDraft(for: latest.id) { corrections.restorePending(failed) }
            }
        }
    }
    /// The open correction: the same type, size and place as the line, so nothing moves when it opens.
    private func correctionField(_ line: DiaryDisplayLine) -> some View {
        TextField("", text: Binding(get: { corrections.active?.id == line.id ? corrections.active?.text ?? "" : line.text }, set: { value in
            guard corrections.active?.text != value else { return }
            corrections.type(value, generation: app.nextDiaryCorrectionRevision())
            guard let active = corrections.active else { return }
            if active.hasWords { app.updateDiaryCorrectionDraft(active) }
            else {
                corrections.cancelPendingSave(active.id, throughGeneration: active.generation)
                app.discardDiaryCorrectionDraft(active)
            }
        }), axis: .vertical)
            .font(.custom("thmanyahseriftext-Regular", size: 19, relativeTo: .body)).lineSpacing(11)
            .focused($correctionFocus, equals: line.id).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("diary-line-correct")
            .onAppear { if corrections.active?.id == line.id { correctionFocus = line.id } }
    }
    /// Words whose save failed stay where they were typed, with one quiet retry.
    private func failedCorrection(_ failed: DiaryLineCorrection) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(failed.text).font(.custom("thmanyahseriftext-Regular", size: 19, relativeTo: .body)).lineSpacing(11)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("diary-line-unsaved")
            Button { retryCorrection(failed.id) } label: {
                Text("تعذّر الحفظ، حاول مجددًا").font(DiaryType.label).foregroundStyle(theme.color("late")).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-line-correct-retry")
        }
    }
    private struct AutoRun { let id: String; let first: Bool; let last: String; let texts: [String] }
    private static let autoKinds: Set<String> = ["salah", "quran", "mihbara", "mal", "habits"]
    /// Consecutive lines written by Madar inside one prayer chapter. A chapter heading or a line of yours ends the run.
    private func autoRuns(_ flow: [DiaryDisplayLine], mediaByEntry: [String: [DiaryDisplayMedia]]) -> [String: AutoRun] {
        var result: [String: AutoRun] = [:]
        var members: [DiaryDisplayLine] = []
        func close() {
            if let head = members.first {
                let texts = members.map(\.text).filter { !$0.isEmpty }
                for line in members { result[line.id] = AutoRun(id: head.id, first: line.id == head.id, last: members.last?.id ?? head.id, texts: texts) }
            }
            members = []
        }
        for line in flow {
            if Self.autoKinds.contains(line.kind), (mediaByEntry[line.id] ?? []).isEmpty {
                if periodLabels[line.id] != nil { close() }
                members.append(line)
            } else { close() }
        }
        close()
        return result
    }
    private func autoRunSummary(_ run: AutoRun) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { _ = expandedRuns.insert(run.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Color.clear.frame(width: DiaryDayMetrics.timeColumn, height: 1)
                Text(run.texts.joined(separator: "، ")).font(.custom("thmanyahseriftext-Regular", size: 17, relativeTo: .body)).italic()
                    .foregroundStyle(theme.color("autoInkText")).multilineTextAlignment(.leading).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.caption).foregroundStyle(theme.color("ink3Text"))
            }.padding(.leading, 6).padding(.trailing, 18).padding(.vertical, 10).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-auto-run")
    }
    private func collapseRunButton(_ run: AutoRun) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { _ = expandedRuns.remove(run.id) }
        } label: {
            Text("اطوِ").font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-auto-run-collapse")
    }
    private func lineRow(_ line: DiaryDisplayLine, page: DiaryDisplayDay, showsTime: Bool) -> some View {
        let auto = ["salah", "quran", "mihbara", "mal", "habits"].contains(line.kind)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(service.time(line.at, zone: line.tzID)).font(DiaryType.label).lineLimit(1).minimumScaleFactor(0.92)
                .foregroundStyle(theme.color("ink3Text")).opacity(showsTime ? 1 : 0)
                .frame(width: DiaryDayMetrics.timeColumn, alignment: .center)
                .accessibilityLabel(service.time(line.at, zone: line.tzID)).accessibilityIdentifier(
                "diary-day-line-time")
            VStack(alignment: .leading, spacing: 5) {
                if corrections.active?.id == line.id {
                    correctionField(line)
                } else if let failed = corrections.failed[line.id] {
                    failedCorrection(failed)
                } else {
                // OR-12: the room's name follows its line, small and in the same light ink («· الصلاة»), as the canonical.
                Text(styledLine(line, auto: auto))
                    .font(.custom("thmanyahseriftext-Regular", size: auto ? 17 : 19, relativeTo: .body)).lineSpacing(11)
                    .italic(auto || line.kind == "margin")
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier(
                        "diary-day-line")
                }
                if let first = page.originals[line.id] {
                    Button {
                        original = .init(id: line.id, text: first)
                    } label: {
                        Text("عُدّل، اعرض الأصل").font(DiaryType.label).frame(minHeight: 30)
                    }.buttonStyle(.madarPlain).foregroundStyle(theme.color("ink3Text")).accessibilityIdentifier(
                        "diary-line-edited")
                }
                if page.added[line.id] != nil { addedLine(line, page: page) }
                else if line.kind == "late" { Text("كُتبت لاحقًا").font(DiaryType.label) }
                if line.kind == "margin" {
                    Text(
                        MadarInlineText.joined([
                            "هامش", page.marginDays[line.id].map { "أُضيف في " + service.diaryDates($0) } ?? "تاريخ الكتابة غير متاح",
                        ])
                    ).font(DiaryType.label)
                }
            }.foregroundStyle(
                line.kind == "margin"
                    ? secondInk
                    : line.kind == "late" ? theme.color("late") : auto ? theme.color("autoInkText") : theme.ink)
        }.contentShape(Rectangle()).onTapGesture {
            // Review plan 02 §١: a tap on your own line puts the cursor in it right there; a room's line still writes after it.
            tapLine(line, page: page)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("diary-entry-" + line.id).overlay {
            if highlightedEntryID?.uuidString == line.id {
                RoundedRectangle(cornerRadius: 12).stroke(theme.accent, lineWidth: 2)
            }
        }.animation(.easeInOut(duration: 0.2), value: highlightedEntryID)
            .contextMenu { if corrections.active?.id != line.id { lineActions(line, page: page) } }.padding(.leading, 6).padding(.trailing, travel == nil || typeSize.isAccessibilitySize ? 18 : 92).padding(
                .vertical, 10
            ).frame(minHeight: 34).overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 0.7) }
    }
    /// Owner, 13 Dec 2026: what was added later to a day that had passed keeps the day it belongs to and says when it was really added (both calendars).
    @ViewBuilder private func addedLine(_ line: DiaryDisplayLine, page: DiaryDisplayDay) -> some View {
        if let at = page.added[line.id] {
            let zone = line.tzID.flatMap(TimeZone.init(identifier:)) ?? app.activePlace.timeZone
            Text(MadarInlineText.joined(["أُضيف في " + service.diaryDates(GregorianDay.containing(at, in: zone)), service.time(at, zone: line.tzID)]))
                .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("diary-line-added")
        }
    }
    @ViewBuilder private func lineActions(_ line: DiaryDisplayLine, page: DiaryDisplayDay) -> some View {
        if inlineWriting {
            Button("اكتب بعده", systemImage: "text.append") { writeAfter(line, page: page) }.accessibilityIdentifier("diary-line-write-after")
        }
        if !line.text.isEmpty { Button("انسخ", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text } }
        if page.editable.contains(line.id) {
            Button("عدّل السطر", systemImage: "pencil") { editLine(line) }
        }
        if page.deletable.contains(line.id), let id = UUID(uuidString: line.id) {
            Button(role: .destructive) {
                deleteConfirmation = id
            } label: {
                Label("احذف السطر", systemImage: "trash")
            }
            .accessibilityIdentifier("diary-line-delete")
        }
    }
    private func revealInitialEntry(using proxy: ScrollViewProxy) {
        guard let initialEntryID, revealedEntryID != initialEntryID,
            page?.lines.contains(where: { $0.id == initialEntryID.uuidString }) == true
        else { return }
        // Once per request: editing a line makes a new revision and used to throw the reader back to the opened entry.
        revealedEntryID = initialEntryID
        highlightGeneration += 1
        let generation = highlightGeneration
        highlightedEntryID = initialEntryID
        // A deep link may name a line inside a collapsed chapter run: open that run first so the scroll target exists.
        if let page, let run = autoRuns(page.lines, mediaByEntry: Dictionary(grouping: page.media, by: \.entryID))[initialEntryID.uuidString] {
            expandedRuns.insert(run.id)
        }
        let target = "diary-entry-" + initialEntryID.uuidString
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo(target, anchor: .center)
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if highlightGeneration == generation, highlightedEntryID == initialEntryID { highlightedEntryID = nil }
        }
    }
}


/// The day page's paper: one column for the time and the margin line right after it, the text after that.
enum DiaryDayMetrics {
    static let timeColumn: CGFloat = 46
    /// Distance of the red margin line from the leading (right, RTL) edge: after the 6 pt inset and the time column.
    static let marginX: CGFloat = 58
    /// Where free content (photo strip, buttons) starts so it never crosses the margin line.
    static let contentLeading: CGFloat = 70
}

/// A value kept across redraws that is not itself observed: the page renews it at known moments.
final class TodayBox { var value: GregorianDay? }
