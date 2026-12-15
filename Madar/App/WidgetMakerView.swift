import SwiftUI
import SwiftData
import WidgetKit
import MadarCore
import MadarData
import MadarDesign
import MadarCommands
import MadarSnapshots

struct WidgetMakerView: View {
    @Bindable var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var nameFocused: Bool
    @State private var draft = WidgetMakerDraft()
    @State private var baseline: WidgetMakerDraft?
    @State private var saved: [WidgetMakerDraft] = []
    @State private var rows: [WidgetCatalogSnapshot.Row] = []
    @State private var habits: [HabitReading] = []
    @State private var days: [BahwUpcomingItem] = []
    @State private var memories: [WidgetMakerMemoryOption] = []
    @State private var busy = false
    @State private var status = ""
    @State private var deleting: WidgetMakerDraft?
    @State private var discard = false
    @State private var pendingSelection: WidgetMakerDraft?
    @State private var pendingTemplateRoom: String?
    @State private var selectionRevision = 0
    @State private var makerDataReady = false
    @State private var editingHabitID: UUID?
    @State private var habitStepText = ""
    @State private var beforeReset: (WidgetMakerStyle, String)?
    /// A route creates an unsaved template draft, while `baseline` normally describes a saved preset.
    @State private var baselineIsPersisted = false
    private var theme: RoomTheme { .init(room: "bahw", dark: colorScheme == .dark) }
    private var dirty: Bool { baseline.map { draft != $0 } ?? (!draft.name.isEmpty || !draft.items.isEmpty || draft.style != WidgetMakerStyle()) }
    private var selectedItems: [String] { draft.selectedItems() }
    private var family: WidgetFamily {
        if draft.familyID == "extraLargePortrait" {
            return .systemExtraLargePortrait
        }
        return switch draft.familyID { case "small": .systemSmall; case "large": .systemLarge; case "accessoryCircular": .accessoryCircular; case "accessoryRectangular": .accessoryRectangular; case "accessoryInline": .accessoryInline; default: .systemMedium }
    }
    // Keep only the compact maker header pinned. A pinned widget preview covers the habit and
    // diary pickers when those controls scroll beneath it, so the preview stays in the form.
    private var pinsPreview: Bool { false }
    private var config: WidgetCatalogSnapshot.Config { .init(id: draft.id, name: draft.name.isEmpty ? "مدار" : draft.name, familyID: draft.familyID, styleJSON: (try? JSONEncoder().encode(draft.style)) ?? Data(), rows: rows) }
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]) {
                Section {
                Color.clear.frame(height: 0).id("widget-maker-controls")
                if !pinsPreview { preview }

                if draft.style.surface == "lock" {
                    choices("معاينة الحجم", selection: $draft.familyID, options: [("accessoryCircular", "دائرية"), ("accessoryRectangular", "مستطيلة"), ("accessoryInline", "سطر")])
                } else {
                    choices("معاينة الحجم", selection: $draft.familyID, options: previewFamilies)
                }
                Text("تضيف ودجة النظام من معرض iOS، وتختار حجمها هناك. ثم اختر اسمها من «القالب».").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                Text("اختيارات المحتوى تخص هذا الحجم؛ غيّره لتحديد محتوى حجم آخر.").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                contentChoices
                if !selectedItems.isEmpty { selectedOrder }
                choices("العائلة", selection: $draft.style.family, options: [("manuscript", "مخطوط"), ("glass", "زجاج"), ("ink", "حبر")])
                if draft.style.family == "glass", ["home", "standby"].contains(draft.style.surface) {
                    Text("مظهر الزجاج على شاشة iPhone يتبع مظهر الشاشة الرئيسية.")
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
                choices("الخط", selection: $draft.style.font, options: [("naskh", "نسخ"), ("modern", "حديث")])
                choices("الأرقام", selection: $draft.style.numerals, options: [("hindi", "١٢٣"), ("western", "123")])
                choices("الكثافة", selection: $draft.style.density, options: [("compact", "مضغوطة"), ("regular", "مريحة"), ("airy", "رحبة")])
                Toggle("بالرسم", isOn: $draft.style.showArt).font(MadarTypography.body()).frame(minHeight: 44).accessibilityIdentifier("widget-maker-art")
                colors
                MadarCard {
                    VStack(spacing: 12) {
                        behavior("تتبدّل وحدها بالوقت", detail: "يتقدّم العدّ الأقرب، وتبقى أولويتك لبقية العناصر", value: $draft.style.smartBundle, id: "smart")
                        Divider()
                        behavior("تختفي إذا لا شيء يهمّ", detail: "تختفي من البهو، وتقل أولويتها في الرزمة الذكية", value: $draft.style.hideWhenEmpty, id: "empty")
                        Divider()
                        behavior("أخفِ المال على شاشة القفل", detail: "إخفاء المال خارج التطبيق يبقى هو الحاكم", value: $draft.style.hideMoney, id: "money")
                        Divider()
                        behavior("في رمضان تصير عدّ الإفطار", detail: "بتوقيت مدينتك أو وجهة سفرك", value: $draft.style.iftarCountdown, id: "iftar")
                        Divider()
                        behavior("أزرار تُتمّ من الودجة", detail: "خطوة من عادة مخصصة؛ العادة المربوطة تُفتح دون تسجيل", value: $draft.style.interactive, id: "interactive")
                    }
                }
                Button { beforeReset = (draft.style, draft.familyID); draft.style = .init(); draft.familyID = "medium" } label: { Text("أعِد المظهر الافتراضي").frame(minHeight: 44).contentShape(Rectangle()) }
                if let previous = beforeReset { Button { draft.style = previous.0; draft.familyID = previous.1; beforeReset = nil } label: { Text("تراجع عن إعادة المظهر").frame(minHeight: 44).contentShape(Rectangle()) } }
                if !saved.isEmpty { savedWidgets }
                if session.undoToken != nil {
                    Button { session.undo() } label: { Text("تراجع عن آخر حفظ أو حذف").frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("widget-maker-undo")
                }
                } header: {
                    VStack(spacing: 10) {
                        makerHeader
                        if pinsPreview { preview }
                        choices("المكان", selection: Binding(get: { draft.style.surface }, set: { surface in
                            draft.style.surface = surface; draft.familyID = surface == "lock" ? "accessoryRectangular" : "medium"
                        }), options: [("home", "الرئيسية"), ("lock", "القفل"), ("lobby", "البهو"), ("standby", "الاستعداد")])
                    }.padding(.bottom, 10).background(theme.background)
                }
            }.padding(16)
        }
        .onChange(of: selectionRevision) {
            let target = selectedItems.first.map { "widget-item-" + $0 } ?? "widget-maker-controls"
            proxy.scrollTo(target, anchor: .center)
        }
        }
        .background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink).tint(theme.accentFill)
        .disabled(busy)
        .environment(\.roomTheme, theme).toolbarVisibility(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { saveBar }
        .interactiveDismissDisabled(dirty)
        .alert("تجاهل تعديل الودجة؟", isPresented: $discard) {
            Button("تجاهله", role: .destructive) {
                if let pendingSelection { applySelection(pendingSelection); self.pendingSelection = nil } else { dismiss() }
            }
            Button("أكمل التعديل", role: .cancel) { pendingSelection = nil }
        } message: { Text("التعديل الذي لم تحفظه لن يبقى.") }
        .confirmationDialog("احذف الودجة المحفوظة؟", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let deleting { Button("احذفها", role: .destructive) { remove(deleting) } }
            Button("إلغاء", role: .cancel) { deleting = nil }
        } message: { Text(deleting?.id == draft.id && dirty ? "يبقى محتوى غرفك كما هو، ويتاح التراجع. تعديلك الذي لم تحفظه على هذه الودجة لن يبقى. يظل موضع ودجة النظام تحت تحكم iOS." : "يبقى محتوى غرفك كما هو، ويتاح التراجع. يظل موضع ودجة النظام تحت تحكم iOS.") }
        .alert("مقدار تسجيل العادة", isPresented: Binding(get: { editingHabitID != nil }, set: { if !$0 { editingHabitID = nil } })) {
            TextField("الكمية", text: $habitStepText).keyboardType(.numberPad).accessibilityIdentifier("widget-habit-step-value")
            Button("احفظ المقدار") { saveHabitStep() }.disabled(parsedHabitStep == nil)
            Button("إلغاء", role: .cancel) { editingHabitID = nil }
        } message: {
            Text("هذا المقدار يخص هذه الودجة فقط. لا يتغير هدف العادة ولا تسجيلاتها.")
        }
        // AU-28: «حُفظت …» stops claiming the widget is saved once it is edited again.
        .onChange(of: draft) { if dirty, !status.isEmpty { status = "" } }
        .task {
            reload()
            habits = (try? HabitRepository(context: ModelContext(session.container)).readings(at: session.prayerNow())) ?? []
            days = AppBahwService(session: session).upcoming(limit: Int.max).filter { UUID(uuidString: $0.id) != nil }
            memories = session.widgetMakerMemoryOptions()
            makerDataReady = true
            applyInitialRoom(session.widgetMakerRoute?.parameters["template"])
        }
        .onChange(of: session.widgetMakerRouteID) { _, requestID in
            guard makerDataReady, requestID != nil else { return }
            guard let room = session.widgetMakerRoute?.parameters["template"] else { pendingTemplateRoom = nil; return }
            if busy { pendingTemplateRoom = room; return }
            applyInitialRoom(room)
        }
        .task(id: draft.items.joined(separator: "|") + "-\(draft.familyID)-\(draft.style.iftarCountdown)-\(draft.style.surface)-\(session.prayerRevision)") {
            try? await Task.sleep(for: .milliseconds(150)); guard !Task.isCancelled else { return }
            rows = session.widgetMakerRows(draft, at: session.prayerNow(), outside: draft.style.surface != "lobby")
        }
        .onChange(of: session.prayerRevision) { reload() }
    }
    private var makerHeader: some View {
        HStack {
            Button { if dirty { pendingSelection = nil; discard = true } else { dismiss() } } label: {
                Label("رجوع", systemImage: "chevron.right").frame(width: 84, height: 44).glassEffect(.regular.interactive(), in: .capsule)
            }.accessibilityIdentifier("widget-maker-close")
            VStack(spacing: 2) {
                Text("صانع الودجة").font(.custom("thmanyahserifdisplay-Bold", size: 24, relativeTo: .title2))
                    .accessibilityIdentifier("widget-maker-title")
                Text("اصنعها مرة، واخترها حيث تحب").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            }.frame(maxWidth: .infinity)
            Color.clear.frame(width: 72, height: 44)
        }
    }
    private var preview: some View {
        VStack(spacing: 12) {
            WidgetMakerContent(config: config, family: family, date: session.prayerNow(), timeZoneID: AppBahwService(session: session).prayerLocation().place.timeZoneID, emptyPrompt: selectedItems.isEmpty ? "اختر المحتوى الذي تحب أن تراه" : nil)
                .padding(14)
                .frame(width: family == .systemSmall ? 170 : family == .accessoryCircular ? 100 : nil, height: draft.familyID == "extraLargePortrait" ? 500 : family == .systemLarge ? 340 : draft.style.surface == "lock" ? 100 : 170)
                .modifier(WidgetMakerAppSurface(style: draft.style, dark: colorScheme == .dark, cornerRadius: 24))
                .allowsHitTesting(false).accessibilityElement(children: .contain).accessibilityIdentifier("widget-maker-preview")
            MadarDateLabel(session.dateLabels(AppBahwService(session: session).today), primaryFont: MadarTypography.fine(), secondaryFont: MadarTypography.fine())
                .foregroundStyle(theme.secondaryInk)
        }.padding(14).frame(maxWidth: .infinity).background(LinearGradient(colors: [theme.color("lapis").opacity(0.3), theme.color("amber").opacity(0.3)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 28))
    }
    private var previewFamilies: [(String, String)] {
        [("small", "صغيرة"), ("medium", "متوسطة"), ("large", "كبيرة"), ("extraLargePortrait", "ضخمة")]
    }
    private var contentChoices: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("ماذا تعرض؟").font(MadarTypography.section()); Spacer(); if !selectedItems.isEmpty { Button { draft.setSelectedItems([]) } label: { Text("امسح").font(MadarTypography.caption()).frame(minHeight: 44).contentShape(Rectangle()) } } }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 2 : 3), spacing: 8) {
                // FB-34: the Forty Nawawi left the Mihbara, so «حديث اليوم» is no longer offered (saved widgets keep working).
                ForEach(WidgetMakerStyle.itemIDs.filter { $0 != "hadith" }, id: \.self) { id in
                    Button { toggle(id) } label: {
                        HStack { Text(title(id)).font(MadarTypography.caption()); Spacer(minLength: 3); if let n = selectedItems.firstIndex(of: id) { Text(session.digits(n + 1)).font(MadarTypography.fine()).padding(5).background(theme.accentFill, in: .circle).foregroundStyle(theme.onAccent) } }
                            .padding(10).frame(maxWidth: .infinity, minHeight: 48).background(theme.surface, in: .rect(cornerRadius: 16))
                            .overlay { RoundedRectangle(cornerRadius: 16).stroke(selectedItems.contains(id) ? theme.accentFill : theme.line) }
                    }.buttonStyle(.madarPlain).accessibilityAddTraits(selectedItems.contains(id) ? .isSelected : []).accessibilityIdentifier("widget-item-" + id).id("widget-item-" + id)
                }
            }
            if !habits.isEmpty { Menu("عادة بعينها") { ForEach(habits) { habit in Button(habit.name) { toggle("habit:" + habit.id.uuidString) }.accessibilityIdentifier("widget-habit-" + habit.id.uuidString) } }.frame(minHeight: 44).accessibilityIdentifier("widget-pick-habit") }
            if !days.isEmpty { Menu("يوم تختاره") { ForEach(days) { day in Button(day.title) { toggle("day:" + day.id) } } }.frame(minHeight: 44) }
            if session.bool("notes.widgetContent") {
                if !memories.isEmpty {
                    Menu {
                        ForEach(memories) { memory in
                            Button { toggle(memory.itemID) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(memory.excerpt).lineLimit(2)
                                    Text(memory.primaryDate + "، " + memory.secondaryDate).font(MadarTypography.fine())
                                }
                            }
                            .accessibilityLabel(memory.excerpt + "، " + memory.primaryDate + "، " + memory.secondaryDate)
                            .accessibilityIdentifier("widget-memory-" + memory.id)
                        }
                    } label: { Label("اختر ذكرى", systemImage: "bookmark") }
                    .frame(minHeight: 44).accessibilityIdentifier("widget-pick-memory")
                }
            } else {
                Text("فعّل «محتوى المذكرات في الودجات» لتختار يومًا بعينه.").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            }
        }
    }
    private var selectedOrder: some View {
        MadarCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("بالترتيب الذي تختاره").font(MadarTypography.section())
                ForEach(selectedItems, id: \.self) { id in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(id)).font(MadarTypography.caption())
                            if let amount = habitStepLabel(id) {
                                Button("المقدار: " + amount) { beginHabitStepEdit(id) }
                                    .font(MadarTypography.fine()).accessibilityIdentifier("widget-habit-step-" + (WidgetMakerStyle.habitSelection(id)?.id.uuidString ?? "unknown"))
                            }
                        }
                        Spacer(minLength: 0)
                        Button { move(id, -1) } label: { Image(systemName: "chevron.up").frame(width: 44, height: 44) }.disabled(selectedItems.first == id)
                        Button { move(id, 1) } label: { Image(systemName: "chevron.down").frame(width: 44, height: 44) }.disabled(selectedItems.last == id)
                    }
                }
            }
        }
    }
    private var colors: some View {
        HStack {
            ForEach(["gold", "green", "blue", "clay", "plum", "sepia", "ink"], id: \.self) { color in
                Button { draft.style.color = color } label: {
                    var style = draft.style
                    let _ = style.color = color
                    Circle().fill(WidgetMakerContent.accent(style, dark: colorScheme == .dark)).frame(width: 30, height: 30)
                        .padding(5).overlay { Circle().stroke(draft.style.color == color ? theme.accent : .clear, lineWidth: 2) }.frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.madarPlain).accessibilityLabel(["gold": "ذهبي", "green": "أخضر", "blue": "أزرق", "clay": "طيني", "plum": "برقوقي", "sepia": "بني", "ink": "حبر"][color] ?? color).accessibilityAddTraits(draft.style.color == color ? .isSelected : []).accessibilityIdentifier("widget-color-" + color)
            }
        }
    }
    private var savedWidgets: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("ودجاتي").font(MadarTypography.section()); Spacer(); Button { select(.init()) } label: { Text("جديدة").frame(minHeight: 44).contentShape(Rectangle()) } }
            ScrollView(.horizontal) {
                WidgetMakerGlassGroup {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(saved) { item in
                        savedCard(item)
                    }
                }.padding(.vertical, 2)
                }
            }.scrollIndicators(.hidden)
        }
    }
    private func savedCard(_ item: WidgetMakerDraft) -> some View {
        let cardTheme = WidgetMakerContent.theme(item.style, dark: colorScheme == .dark)
        let savedItems = item.selectedItems(for: item.familyID).map { id in
            title(id) + (habitStepLabel(id).map { " — " + $0 } ?? "")
        }.joined(separator: "، ")
        return VStack(spacing: 0) {
            Button { select(item) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(surfaceTitle(item.style.surface) + "، " + familyTitle(item.familyID))
                        .font(MadarTypography.fine()).foregroundStyle(cardTheme.secondaryInk)
                        .lineLimit(2).padding(.trailing, item.id == baseline?.id ? 22 : 0)
                    Spacer(minLength: 0)
                    Text(item.name).font(MadarTypography.section()).lineLimit(2)
                    Text(savedItems.isEmpty ? "لا عناصر في هذا الحجم" : savedItems)
                        .font(MadarTypography.fine()).foregroundStyle(cardTheme.secondaryInk).lineLimit(2)
                }
                .padding(14).frame(width: 164, height: 142, alignment: .leading)
                .foregroundStyle(cardTheme.ink)
                .clipShape(.rect(cornerRadius: 22))
                .modifier(WidgetMakerAppSurface(style: item.style, dark: colorScheme == .dark, interactive: true))
                .overlay(alignment: .topTrailing) {
                    if item.id == baseline?.id {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(WidgetMakerContent.accent(item.style, dark: colorScheme == .dark))
                            .padding(8).accessibilityHidden(true)
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: 22).stroke(item.id == baseline?.id ? theme.accentFill : theme.line, lineWidth: 1) }
            }.buttonStyle(.madarPlain).accessibilityIdentifier("widget-saved-" + item.id.uuidString)
            Button { deleting = item } label: { Label("احذف", systemImage: "trash").font(MadarTypography.fine()).frame(minHeight: 44) }
                .accessibilityLabel("احذف " + item.name).accessibilityIdentifier("widget-delete-" + item.id.uuidString)
        }
    }
    private func surfaceTitle(_ surface: String) -> String {
        ["home": "الرئيسية", "lock": "القفل", "lobby": "البهو", "standby": "الاستعداد"][surface] ?? "الرئيسية"
    }
    private func familyTitle(_ family: String) -> String {
        ["small": "صغيرة", "medium": "متوسطة", "large": "كبيرة", "extraLargePortrait": "ضخمة", "accessoryCircular": "دائرية", "accessoryRectangular": "مستطيلة", "accessoryInline": "سطر"][family] ?? "متوسطة"
    }
    private var saveBar: some View {
        VStack(spacing: 6) {
#if DEBUG
            if ProcessInfo.processInfo.environment["MADAR_UI_WIDGET_MAKER_ROUTE_HARNESS"] == "1" {
                Button("اختبر رابط قالب المال") { session.open(URL(string: "madar://bahw/widget-maker?template=mal")!) }
                    .accessibilityIdentifier("ui-test-widget-maker-template-money")
            }
#endif
            if !status.isEmpty { Text(status).font(MadarTypography.fine()).accessibilityIdentifier("widget-maker-status") }
            HStack(spacing: 8) {
                TextField("سَمِّ ودجتك…", text: $draft.name).focused($nameFocused).submitLabel(.done).onSubmit { nameFocused = false }.font(MadarTypography.body()).padding(12).background(theme.surface, in: .capsule).disabled(busy).accessibilityIdentifier("widget-maker-name")
                Button { save() } label: { if busy { ProgressView() } else { Text("احفظها").font(MadarTypography.section()) } }
                    .frame(minWidth: 88, minHeight: 48).background(theme.accentFill, in: .capsule).foregroundStyle(theme.onAccent)
                    .disabled(busy || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.name.count > 80 || !WidgetMakerStyle.validItems(draft.items)).accessibilityIdentifier("widget-maker-save")
            }
        }.padding(12).background(theme.background)
    }
    private func choices(_ title: String, selection: Binding<String>, options: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk); Picker(title, selection: selection) { ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) } }.pickerStyle(.segmented) }
    }
    private func behavior(_ title: String, detail: String, value: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: value) { VStack(alignment: .leading, spacing: 4) { Text(title).font(MadarTypography.body()); Text(detail).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk) } }.frame(minHeight: 52).accessibilityIdentifier("widget-behavior-" + id)
    }
    private func toggle(_ id: String) {
        var items = selectedItems
        if items.contains(where: { sameItem($0, id) }) { items.removeAll { sameItem($0, id) } }
        else if items.count < 20 { items.append(id) }
        draft.setSelectedItems(items)
    }
    private func sameItem(_ lhs: String, _ rhs: String) -> Bool {
        if let left = WidgetMakerStyle.habitSelection(lhs), let right = WidgetMakerStyle.habitSelection(rhs) { return left.id == right.id }
        return lhs == rhs
    }
    private func move(_ id: String, _ delta: Int) {
        var items = selectedItems
        if let index = items.firstIndex(of: id), items.indices.contains(index + delta) {
            items.swapAt(index, index + delta)
            draft.setSelectedItems(items)
        }
    }
    private func title(_ id: String) -> String {
        if let selection = WidgetMakerStyle.habitSelection(id), let habit = habits.first(where: { $0.id == selection.id }) { return habit.name }
        if id.hasPrefix("day:"), let day = days.first(where: { "day:" + $0.id == id }) { return day.title }
        if id.hasPrefix("memory:") {
            let memory = memories.first(where: { $0.itemID == id })
            let day = memory?.day ?? (try? GregorianDay(String(id.dropFirst("memory:".count))))
            if let day {
                let labels = session.dateLabels(day, first: session.diaryFirstCalendar)
                return "ذكرى " + labels.primary + "، " + labels.secondary
            }
        }
        return ["prayerNext": "الصلاة القادمة", "habitsToday": "عادات اليوم", "moneyNow": "لك الآن", "ramadan": "رمضان", "year": "نسبة السنة", "upcoming": "أقرب يوم", "quranCoverage": "في صدرك", "quranReview": "من القرآن اليوم", "book": "الكتاب", "hadith": "حديث اليوم", "diaryLine": "سطر اليوم", "hijriClock": "الساعة والتاريخان"][id] ?? "عنصر غير متاح"
    }
    private func habitStepLabel(_ item: String) -> String? {
        guard let selection = WidgetMakerStyle.habitSelection(item),
              let reading = habits.first(where: { $0.id == selection.id }),
              let period = reading.summary.current,
              period.rule.measure == .count || period.rule.measure == .duration else { return nil }
        let amount = selection.step ?? (period.rule.measure == .duration ? 15 : 1)
        let unit = period.rule.measure == .duration ? "minutes" : period.rule.unit
        return habitUnitCount(amount, unit, AppBahwService(session: session).digits)
    }
    private var parsedHabitStep: Int? {
        let text = habitStepText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var digits = ""
        for character in text {
            guard let digit = character.wholeNumberValue, (0...9).contains(digit) else { return nil }
            digits.append(String(digit))
        }
        guard let value = Int(digits), (1...100_000).contains(value) else { return nil }
        return value
    }
    private func beginHabitStepEdit(_ item: String) {
        guard let selection = WidgetMakerStyle.habitSelection(item), habitStepLabel(item) != nil,
              let reading = habits.first(where: { $0.id == selection.id }), let period = reading.summary.current else { return }
        let current = selection.step ?? (period.rule.measure == .duration ? 15 : 1)
        habitStepText = String(current)
        editingHabitID = selection.id
    }
    private func saveHabitStep() {
        guard let id = editingHabitID, let amount = parsedHabitStep else { return }
        var items = selectedItems
        guard let index = items.firstIndex(where: { WidgetMakerStyle.habitSelection($0)?.id == id }) else { return }
        items[index] = WidgetMakerStyle.habitItem(id: id, step: amount)
        draft.setSelectedItems(items)
        editingHabitID = nil
    }
    private func applySelection(_ item: WidgetMakerDraft) {
        draft = item
        beforeReset = nil
        baselineIsPersisted = saved.contains { $0.id == item.id }
        baseline = baselineIsPersisted ? item : nil
        status = ""
        selectionRevision += 1
    }
    private func select(_ item: WidgetMakerDraft) {
        if dirty { pendingSelection = item; discard = true } else { applySelection(item) }
    }
    private func reload() {
        do {
            saved = try session.widgetMakerDrafts()
            if baselineIsPersisted, baseline != nil, !dirty {
                if let current = saved.first(where: { $0.id == draft.id }) { draft = current; baseline = current }
                else { draft = .init(); baseline = nil; baselineIsPersisted = false; status = "" }
            }
        } catch { session.errorMessage = madarUserMessage(error) }
    }
    private func applyInitialRoom(_ room: String?) {
        guard let room else { return }
        let item: String? = switch room {
        case "salah": "prayerNext"
        case "habits": "habitsToday"
        case "quran": "quranCoverage"
        case "notes": "diaryLine"
        case "mal": "moneyNow"
        case "mihbara": "book"
        case "year": "year"
        case "bahw": "upcoming"
        default: nil
        }
        guard let item, WidgetMakerStyle.itemIDs.contains(item) else { return }
        // A saved widget is never overwritten by a template link: the routed widget starts as a new one.
        var routed = saved.contains { $0.id == draft.id } ? WidgetMakerDraft() : draft
        routed.items = [item]
        if dirty { select(routed) }
        else { draft = routed; baseline = routed; baselineIsPersisted = false; beforeReset = nil; status = ""; selectionRevision += 1 }
    }
    private func save() {
        guard !busy else { return }
        busy = true; let value = draft
        Task {
            defer { busy = false; applyPendingTemplateIfNeeded() }
            do {
                try await session.saveWidget(value)
                baseline = value; baselineIsPersisted = true; status = "حُفظت «" + value.name + "»"; reload()
            } catch { session.errorMessage = madarUserMessage(error) }
        }
    }
    private func remove(_ item: WidgetMakerDraft) {
        guard !busy else { return }
        deleting = nil
        busy = true
        Task {
            defer { busy = false; applyPendingTemplateIfNeeded() }
            do {
                try await session.executeDiaryCommand("widget.delete", payload: ["id": .string(item.id.uuidString)])
                if draft.id == item.id { draft = .init(); baseline = nil; baselineIsPersisted = false }
                reload()
            } catch { session.errorMessage = madarUserMessage(error) }
        }
    }
    private func applyPendingTemplateIfNeeded() {
        guard let room = pendingTemplateRoom else { return }
        pendingTemplateRoom = nil
        applyInitialRoom(room)
    }
}
