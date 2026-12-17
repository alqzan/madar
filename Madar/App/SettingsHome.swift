import SwiftUI
import MadarData
import MadarCore
import MadarDesign

/// Owner, 3 Nov 2026: «خصّص مدار» was one long pile (open the inkwell, open money, tafsir, widgets, twelve sections).
/// It is now three groups: the rooms, each room's own settings, and the general settings of the app.
struct SettingsHome: View {
    @Bindable var session: AppSession
    let openTafsir: () -> Void
    let openMoney: () -> Void
    let openMaker: () -> Void
    let openGallery: () -> Void
    let resetAll: () -> Void
    let changes: String
    @Environment(\.roomTheme) private var theme

    /// iPad, wide: the rooms on the right, the general settings beside them.
    var twoColumns = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            legacyMoveCard
            if twoColumns {
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 24) { roomGroups }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 24) { generalGroup }.frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 24) { roomGroups; generalGroup }
            }
        }
    }

    /// Owner, 29 Nov 2026: moving the old app's export «ما أدري وين أرفعها». The move is a clear card at the top of «خصّص», not a row folded under «متقدم».
    private var legacyMoveCard: some View {
        NavigationLink { LegacyMoveView(app: session) } label: {
            HStack(spacing: 14) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22)).foregroundStyle(theme.onAccent)
                    .frame(width: 48, height: 48).background(theme.accentFill, in: .rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text("انقل بياناتك من ماي دريم").font(MadarTypography.section())
                    Text("اختر ملف التصدير: المذكرات والعادات والمال وغيرها. ترى ما فيه قبل أن يُكتب شيء، ولا يتكرر ما عندك.")
                        .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.left").font(.footnote.bold()).foregroundStyle(theme.secondaryInk)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).stroke(theme.accent.opacity(0.35), lineWidth: 1) }
            .contentShape(.rect(cornerRadius: 22))
        }.buttonStyle(.madarPlain).accessibilityIdentifier("legacy-move-link")
    }

    @ViewBuilder private var roomGroups: some View {
            group("الأقسام") {
                door("جولة مدار", "تعرّف على الأزرار داخل الأقسام", "sparkle.magnifyingglass", id: "settings-tour-start") {
                    session.startMadarTour()
                }
                link("أقسامك والبهو", "أظهر الودجات أو أخفِها ورتّبها", "square.grid.2x2") {
                    SettingsPage(title: "أقسامك والبهو") {
                        BahwBlocksSection(session: session)
                        if MadarPlatform.hasHomeScreenWidgets {
                            action("ودجات الشاشة الرئيسية", "square.grid.2x2", openGallery)
                            action("اصنع ودجة", "square.stack.3d.up", openMaker)
                        }
                    }
                }.madarTourAnchor(.settingsWidgets)
            }
            group("إعدادات كل قسم") {
                // Owner 17 Nov 2026: the prayer room is gone; its times stay because reminders and the wird hang on them.
                link("المواقيت", "طريقة الحساب والمذهب، وتستعملها التذكيرات", "clock") { sectionsPage("المواقيت", ["المواقيت"]) }
                if session.roomEnabled(.habits) { link("العادات", "التذكير والسلسلة وما تعرضه الودجة", "MadarHabits") { sectionsPage("العادات", ["العادات", "الذكاء"]) } }
                if session.roomEnabled(.year) { link("السنة", "الهجرية أو الميلادية أو الاثنتان", "MadarYear") { sectionsPage("السنة", ["السنة"]) } }
                if session.roomEnabled(.upcoming) { link("الأيام القادمة", "عدد الأيام المعروضة", "MadarUpcoming") { sectionsPage("الأيام القادمة", ["الأيام القادمة"]) } }
                if session.roomEnabled(.quran) { door("القرآن", "مكتبة التفاسير", "MadarQuran", openTafsir) }
                if session.roomEnabled(.notes) { link("المذكرات", "الصفحة والتقويم والهامش والنقل", "MadarDiary") { DiaryCustomizeView(app: session) } }
                if session.roomEnabled(.mal) { door("المال", "اليوم والحدود والتذكيرات والسفر", "MadarMoney", openMoney) }
                if session.roomEnabled(.mihbara) { door("المحبرة", "إعدادات المحبرة داخل القسم", "MadarMihbara") { session.selectedTab = "mihbara" } }
                if !hasRoomSettings { Text("أضف قسمًا من «أقسامك والبهو» لتظهر إعداداته هنا.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk) }
            }
    }

    private var generalGroup: some View {
            group("عام") {
                link("اليوم والتقويم", "بداية اليوم والتقويم الأول", "moon") { sectionsPage("اليوم والتقويم", ["اليوم والتقويم", "مدينتك"]) }
                link("المظهر", "الوضع والألوان والأرقام", "paintpalette") { sectionsPage("المظهر", ["المظهر"]) }
                if MadarPlatform.hasNotifications {
                    link("الإشعارات", "تذكيرات الغرف وأوقات الصمت", "bell.badge") { sectionsPage("الإشعارات", ["الإشعارات"]) }
                }
                link("صحة مدار", "حالة النسخ والطلبات الواردة وحجم بياناتك", "heart.text.square") { MadarHealthView(session: session) }
                // Owner order, 17 Dec: a note button. The system share sheet picks the destination; no address is built into the app.
                ShareLink(item: "ملاحظة على مدار (الإصدار " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") + "، البناء " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + "):\n") {
                    Label("أرسل ملاحظة", systemImage: "square.and.pencil").frame(minHeight: 44)
                }.accessibilityIdentifier("settings-send-note")
                link("الخصوصية والبحث", "ظهور عناوين الكتب في بحث الجهاز", "lock") { privacyPage }
                if let backup = session.backupService {
                    link("النسخ والاستعادة", "احفظ بياناتك أو استعدها", "externaldrive") {
                        BackupSettingsView(service: backup, numerals: session.string("core.numerals") == "western" ? .western : .hindi,
                                           dates: { session.dateLabels(GregorianDay.containing($0, in: session.activePlace.timeZone)) },
                                           time: { session.backupTime($0) }, hidesAdvanced: session.bool("core.essentials"))
                    }.madarTourAnchor(.settingsBackup)
                }
                RejectedActionsRow(session: session)
                if !session.bool("core.essentials") { DisclosureGroup {
                    link("ضبط التقويم والمواقيت", "حساب الهجري وإزاحات المواقيت", "calendar.badge.clock") {
                        sectionsPage("ضبط التقويم والمواقيت", ["متقدم"], excluding: ["core.spotlightIndex"])
                    }
                } label: { Text("متقدم").font(MadarTypography.body().bold()).frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("settings-advanced") }
                    .padding(.horizontal, 16) }
                door("أعِد الإعدادات المتفق عليها", changes, "arrow.counterclockwise", resetAll)
            }
    }

    private var hasRoomSettings: Bool { [BahwBlock.habits, .year, .upcoming, .quran, .notes, .mal, .mihbara].contains { session.roomEnabled($0) } }

    private var privacyPage: some View {
        SettingsPage(title: "الخصوصية والبحث") {
            link("اسم الترحيب", "غيّر الاسم الذي يناديك به مدار أو احذفه", "person.crop.circle") {
                MadarWelcomeNameView(tour: session.madarTour)
            }
            if let definition = try? session.schema.definition(for: "core.spotlightIndex") {
                SettingsSection(title: "بحث الجهاز", symbol: "magnifyingglass", definitions: [definition],
                                session: session, searching: true, highlightedSettingKey: nil)
                SettingsPageReset(session: session, keys: [definition.key])
            }
        }
    }

    private func sectionsPage(_ title: String, _ sections: [String], excluding: Set<String> = []) -> some View {
        SettingsPage(title: title) {
            if sections.contains("الإشعارات") { NotificationPermissionCard(session: session) }
            ForEach(sections, id: \.self) { section in
                let definitions = session.schema.settings.filter { definition in
                    guard !excluding.contains(definition.key), AppSession.supportedKeys.contains(definition.key), sectionFor(definition.key) == section else { return false }
                    if definition.key == "core.hijriOffset" && session.string("core.hijriSource") != "sighting" { return false }
                    if ["notif.quietFrom", "notif.quietUntil"].contains(definition.key) && !session.bool("notif.quietAfterIsha") { return false }
                    return true
                }
                if !definitions.isEmpty {
                    // A page of one section already wears its name as the page title; the card says what it holds instead of «المظهر» under «المظهر».
                    SettingsSection(title: sections.count == 1 && section == title ? "اختياراتك" : section, symbol: "slider.horizontal.3", definitions: definitions, session: session, searching: true, highlightedSettingKey: nil)
                }
            }
            SettingsPageReset(session: session, keys: AppSession.supportedKeys.filter { !excluding.contains($0) && sections.contains(sectionFor($0)) })
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .background(theme.surface, in: .rect(cornerRadius: 20))
        }
    }

    private func rowLabel(_ title: String, _ subtitle: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            MadarGlyph(symbol, size: 20).frame(width: 28).foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(MadarTypography.body().bold())
                Text(subtitle).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.left").font(.footnote).foregroundStyle(theme.secondaryInk)
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
    }

    private func link<Destination: View>(_ title: String, _ subtitle: String, _ symbol: String, @ViewBuilder _ destination: @escaping () -> Destination) -> some View {
        NavigationLink { destination() } label: { rowLabel(title, subtitle, symbol) }
            .buttonStyle(.madarPlain).accessibilityIdentifier("settings-link-" + title)
    }

    private func door(_ title: String, _ subtitle: String, _ symbol: String, id: String? = nil, _ open: @escaping () -> Void) -> some View {
        Button(action: open) { rowLabel(title, subtitle, symbol) }.buttonStyle(.madarPlain).accessibilityIdentifier(id ?? ("settings-door-" + title))
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack { Label(title, systemImage: symbol).font(MadarTypography.section()); Spacer(); Image(systemName: "chevron.left").font(.footnote) }
                .padding(16).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).background(theme.surface, in: .rect(cornerRadius: 20)).contentShape(Rectangle())
        }.buttonStyle(.madarPlain)
    }
}

/// A settings page in the room look, pushed from the settings home.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.roomTheme) private var theme
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(MadarTypography.title()).accessibilityAddTraits(.isHeader)
                content()
            }.padding(.horizontal, 16).padding(.vertical, 16).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink).font(MadarTypography.body())
    }
}
