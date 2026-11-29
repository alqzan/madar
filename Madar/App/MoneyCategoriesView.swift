import SwiftUI
import MadarCore
import MadarData
import MadarDesign
import MadarMoney
import MadarCommands

/// «التصنيفات والحدود» (`mal/12-Z-R18-cat-1`): each category a bookshelf, its merchants the books, the shelf its limit,
/// and a dashed line where spending should be by today. The limit of the selected shelf is edited below.
struct MoneyCategoriesView: View {
    let app: AppSession
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @FocusState private var amountLimitFocused: Bool
    @State private var reading: MoneyCategoriesReading?
    @State private var failure: String?
    @State private var selected: UUID?
    @State private var percentMode = false
    @State private var draftMinor = 0
    @State private var typedLimit = ""
    @State private var typedLimitIsValid = true
    @State private var typedLimitError: String?
    @State private var draftBp = 0
    @State private var draftBase = "income"
    @State private var saving = false
    @State private var saveFailure: String?
    @State private var revealed = false
    @State private var nameTarget: MoneyEditNameSheet.Target?
    @State private var removing: MoneyCategoryShelf?
    @State private var removeFailure: String?
    @State private var stepTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var theme: RoomTheme { .init(room: "mal", dark: colorScheme == .dark) }
    private var service: AppMoneyService { .init(app: app) }
    private var homeCurrencyName: String { app.string("core.currency") == "SAR" ? "ريال" : service.currencyName(app.string("core.currency")) }
    private var visible: Bool { revealed || !app.bool("core.hideMoneyUntilTouch") }
    private func amount(_ minor: Int) -> String { visible ? service.amount(minor) : "•••" }
    private var currencyExponent: Int { CurrencyExponents.specified.exponent(app.string("core.currency")) ?? 2 }
    private func editableAmount(_ minor: Int) -> String {
        service.digits.amount(minorUnits: Int64(minor), fractionDigits: currencyExponent, signed: false)
            .replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
    }
    private func setDraftMinor(_ value: Int) {
        draftMinor = value
        typedLimit = editableAmount(value)
        typedLimitIsValid = MoneyCommandPayload.integer(.string(String(value))) != nil
        typedLimitError = typedLimitIsValid ? nil : "هذا المبلغ أكبر من الحد الذي يمكن حفظه بدقة."
    }
    private func updateTypedLimit(_ raw: String) {
        guard let minor = MoneyAmountInput.minor(raw, exponent: currencyExponent) else {
            typedLimitIsValid = false
            typedLimitError = "اكتب مبلغًا صحيحًا قبل الحفظ."
            return
        }
        draftMinor = minor
        typedLimitIsValid = MoneyCommandPayload.integer(.string(String(minor))) != nil
        typedLimitError = typedLimitIsValid ? nil : "هذا المبلغ أكبر من الحد الذي يمكن حفظه بدقة."
    }
    private var limitValue: Text {
        guard typedLimitIsValid || percentMode else { return Text("—") }
        return Text(figure: percentMode ? percentLabel(draftBp) : amount(draftMinor))
    }
    /// Split the multiplication around 10,000 so even Int.max-sized source values stay exact and cannot overflow.
    private func amountForBasisPoints(base: Int, basisPoints: Int) -> Int {
        let base = max(0, base), points = min(10_000, max(0, basisPoints))
        return (base / 10_000) * points + (base % 10_000) * points / 10_000
    }
    private func basisPoints(amount: Int, of base: Int) -> Int {
        guard amount > 0, base > 0 else { return 0 }
        guard amount < base else { return 10_000 }
        return MoneySafeArithmetic.ratio(amount, multiplier: 10_000, over: base)
    }
    private func isAtLeastEightyPercent(spent: Int, limit: Int) -> Bool {
        guard limit > 0 else { return false }
        let threshold = (limit / 5) * 4 + ((limit % 5) * 4 + 4) / 5
        return max(0, spent) >= threshold
    }
    /// The shelf plank: dark wood under every category.
    private var wood: Color { theme.color("reserveText").mix(with: theme.ink, by: 0.45) }
    /// Each shelf's books take their own binding colour, in category order (the canonical's brown, green, blue, purple, grey).
    private func binding(_ index: Int) -> Color { [theme.color("reserveText"), theme.color("surplus"), theme.color("accent"), theme.color("bills"), theme.secondaryInk][index % 5] }

    var body: some View { screen.hidesMoneyInBackground($revealed) }
    @ViewBuilder private var screen: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.title3).frame(width: 52, height: 52).glassEffect(.regular.interactive(), in: .circle)
                    }.buttonStyle(.madarPlain).disabled(saving).accessibilityLabel("إغلاق").accessibilityIdentifier("money-categories-close")
                    Text("التصنيفات والحدود").font(.custom("thmanyahserifdisplay-Bold", size: 26, relativeTo: .title)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if reading != nil {
                        Button { nameTarget = .category(nil) } label: {
                            Image(systemName: "plus").font(.title3).frame(width: 52, height: 52).glassEffect(.regular.interactive(), in: .circle)
                        }.buttonStyle(.madarPlain).disabled(saving).accessibilityLabel("أضف تصنيفًا").accessibilityIdentifier("money-category-add")
                    }
                }.padding(.top, 8)
                if let reading {
                    if !amountLimitFocused {
                        header(reading)
                        if !visible { Button { revealed = true } label: { Text("أظهر الأرقام").font(MadarTypography.caption()).frame(minHeight: 44).contentShape(Rectangle()) } }
                        if reading.shelves.isEmpty {
                            Text("لا تصنيفات بعد. أضف أولها بزر +، أو تُنشأ حين تصنّف أول حركة في رسائل البنك.").font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                        }
                        ForEach(Array(reading.shelves.enumerated()), id: \.element.id) { shelf($0.element, tint: binding($0.offset)) }
                        if !reading.shelves.isEmpty {
                            HStack(spacing: 14) {
                                HStack(spacing: 4) { Rectangle().fill(wood).frame(width: 18, height: 4); Text("الرف حدّك") }
                                HStack(spacing: 4) { DashLine().stroke(theme.color("accent"), style: .init(lineWidth: 2, dash: [3, 2])).frame(width: 2, height: 14); Text("المفروض حتى اليوم") }
                            }.font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity)
                        }
                    }
                    if let shelf = reading.shelves.first(where: { $0.id == selected }) ?? reading.shelves.first {
                        editor(shelf, reading).id("money-limit-editor")
                    }
                } else if let failure { Text(failure).font(MadarTypography.body()); Button("أعِد المحاولة", action: load).frame(minHeight: 44) }
                else { ProgressView().frame(maxWidth: .infinity, minHeight: 240) }
            }.padding(.horizontal, 16).padding(.bottom, 72).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.clipped().background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink)
            .environment(\.roomTheme, theme).toolbarVisibility(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("تمّ") { amountLimitFocused = false }.accessibilityIdentifier("money-limit-keyboard-done")
                }
            }
            .task { load() }.onChange(of: app.moneyRevision) { load() }
            .sheet(item: $nameTarget, onDismiss: load) { MoneyEditNameSheet(app: app, target: $0, visible: visible).environment(\.roomTheme, theme) }
            .confirmationDialog(removing.map { "تحذف تصنيف «" + $0.name + "»؟ يذهب حدّه وقواعد تاجره معه." } ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                if let shelf = removing { Button("احذف التصنيف", role: .destructive) { remove(shelf) } }
                Button("ليس الآن", role: .cancel) { removing = nil }
            }
            .onChange(of: amountLimitFocused) { _, focused in
                guard focused else { return }
                withAnimation(MadarMotion.quick.animation) { proxy.scrollTo("money-limit-editor", anchor: .bottom) }
            }
            .sensoryFeedback(.selection, trigger: selected) { old, new in old != nil && new != nil }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: stepTick)
            .accessibilityIdentifier("money-categories")
            .interactiveDismissDisabled(saving)
        }
    }

    private func header(_ r: MoneyCategoriesReading) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(figure: amount(r.totalLimitsMinor)).font(.custom("thmanyahserifdisplay-Black", size: 30, relativeTo: .title)).lineLimit(1).minimumScaleFactor(0.6)
            Text("حدودك" + (r.incomeMinor > 0 && visible ? "، " + service.percent(r.totalLimitsMinor, of: r.incomeMinor) + " من الراتب" : "")).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
            Spacer(minLength: 6)
            if r.autoCategorized > 0 {
                Label(arabicCount(r.autoCategorized, ["حركة تصنّفت وحدها", "حركتان تصنّفتا وحدهما", "حركات تصنّفت وحدها", "حركة تصنّفت وحدها"], service.digits), systemImage: "checkmark").font(MadarTypography.fine()).foregroundStyle(theme.color("surplusText"))
                    .padding(.horizontal, 10).padding(.vertical, 6).glassEffect(.regular.interactive(), in: .capsule).accessibilityIdentifier("money-categories-auto")
            }
        }
    }

    private func shelf(_ s: MoneyCategoryShelf, tint: Color) -> some View {
        let active = (selected ?? reading?.shelves.first?.id) == s.id
        let scale = max(1, s.limitMinor ?? max(s.spentMinor, 1))
        let used = s.percentUsed
        return Button { pick(s) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.name).font(.custom("thmanyahserifdisplay-Bold", size: 20, relativeTo: .headline))
                    Spacer(minLength: 6)
                    Text(figure: reading?.cycleID == nil ? "تُحسب مع أول دورة" : s.limitMinor.map { amount(s.spentMinor) + " من " + amount($0) } ?? amount(s.spentMinor) + " صُرفت، بلا حد").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    Text(visible ? used.map { service.digits.string($0) + "٪" } ?? "" : "•••").font(.custom("thmanyahsans-Bold", size: 15, relativeTo: .callout))
                        .foregroundStyle((used ?? 0) >= 80 ? theme.color("dueText") : theme.color("reserveText")).frame(minWidth: 40, alignment: .trailing)
                }
                GeometryReader { proxy in
                    let w = proxy.size.width
                    ZStack(alignment: .bottomTrailing) {
                        HStack(alignment: .bottom, spacing: 2) {
                            ForEach(Array(s.books.enumerated()), id: \.element.id) { index, book in
                                let width = visible ? max(14, min(w, w * CGFloat(book.amountMinor) / CGFloat(scale)) - 2) : 14
                                bookView(book, width: width, height: [32, 27, 22][index % 3], index: index, showName: index == 0, tint: tint)
                            }
                        }.frame(width: w, alignment: .trailing).padding(.bottom, 5)
                        if s.limitMinor != nil {
                            Rectangle().fill(wood).frame(width: w, height: 5)
                        } else {
                            DashLine().stroke(wood.opacity(0.6), style: .init(lineWidth: 1, dash: [4, 3])).frame(width: w, height: 1)
                        }
                        if let expected = s.expectedTodayMinor, let limit = s.limitMinor, limit > 0, visible {
                            DashLine().stroke(theme.color("accent"), style: .init(lineWidth: 2, dash: [3, 2])).frame(width: 2, height: 40)
                                .offset(x: -w * CGFloat(min(expected, limit)) / CGFloat(limit))
                        }
                    }.environment(\.layoutDirection, .leftToRight)
                }.frame(height: 40)
            }.padding(.horizontal, 10).padding(.vertical, 8).background(active ? theme.surface : Color.clear)
                .overlay { if active { RoundedRectangle(cornerRadius: 8).stroke(theme.color("reserve"), lineWidth: 1.2) } }
                .contentShape(Rectangle())
        }.buttonStyle(.madarPlain).accessibilityIdentifier("money-shelf-" + s.name)
    }
    private func bookView(_ book: MoneyShelfBook, width: CGFloat, height: CGFloat, index: Int, showName: Bool, tint: Color) -> some View {
        let tints = [tint, tint.opacity(0.78), tint.opacity(0.58)]
        return ZStack {
            Rectangle().fill(tints[index % 3])
            Rectangle().fill(theme.background.opacity(0.25)).frame(height: 2).frame(maxHeight: .infinity, alignment: .top)
            HStack(spacing: 4) {
                if showName && width > 110 { Text(book.name).font(.custom("thmanyahsans-Regular", size: 11, relativeTo: .caption2)).lineLimit(1) }
                if width > 40 { Text(figure: amount(book.amountMinor)).font(.custom("thmanyahsans-Bold", size: 12, relativeTo: .caption)).lineLimit(1).minimumScaleFactor(0.92) }
            }.foregroundStyle(theme.background).padding(.horizontal, 4).environment(\.layoutDirection, .rightToLeft)
        }.frame(width: width, height: height).accessibilityLabel(book.name)
    }

    // MARK: The limit editor

    private func editor(_ s: MoneyCategoryShelf, _ r: MoneyCategoriesReading) -> some View {
        let limit = percentMode
            ? amountForBasisPoints(base: draftBase == "allowance" ? r.allowanceMinor : r.incomeMinor, basisPoints: draftBp)
            : draftMinor
        let left = limit - max(0, s.spentMinor)
        return VStack(spacing: 12) {
            HStack(spacing: 6) {
                Rectangle().fill(theme.color("reserve")).frame(height: 1); Image(systemName: "sparkle").foregroundStyle(theme.color("reserve")); Rectangle().fill(theme.color("reserve")).frame(height: 1)
            }
            HStack {
                Text("حدّ " + s.name).font(.custom("thmanyahserifdisplay-Bold", size: 22, relativeTo: .title3))
                Spacer()
                HStack(spacing: 0) {
                    modeButton(homeCurrencyName, !percentMode, id: "amount") { percentMode = false; setDraftMinor(limit) }
                    if r.incomeMinor > 0 {
                        modeButton("٪ راتب", percentMode, id: "percent") {
                            percentMode = true; draftBase = "income"
                            draftBp = max(1, basisPoints(amount: draftMinor, of: r.incomeMinor))
                        }.disabled(!typedLimitIsValid)
                    }
                }.glassEffect(.regular.interactive(), in: .capsule).clipShape(Capsule())
            }
            HStack {
                step("minus") {
                    if percentMode { draftBp = max(100, draftBp - 100) }
                    else { setDraftMinor(max(0, draftMinor - 10_000)) }
                }
                Spacer()
                limitValue.font(.custom("thmanyahserifdisplay-Black", size: 52, relativeTo: .largeTitle))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText(value: Double(percentMode ? draftBp : draftMinor)))
                    .animation(reduceMotion ? nil : .snappy, value: draftMinor)
                    .animation(reduceMotion ? nil : .snappy, value: draftBp)
                    .accessibilityIdentifier("money-limit-value")
                Spacer()
                step("plus") {
                    if percentMode { draftBp = min(10_000, draftBp + 100) }
                    else {
                        let (next, overflow) = draftMinor.addingReportingOverflow(10_000)
                        setDraftMinor(overflow ? Int.max : next)
                    }
                }
            }.environment(\.layoutDirection, .leftToRight)
            if !percentMode && visible {
                // Quick win 25: type the limit instead of tapping the step many times.
                TextField("اكتب المبلغ", text: $typedLimit)
                    .keyboardType(.decimalPad).multilineTextAlignment(.center).frame(minHeight: 44).focused($amountLimitFocused)
                    .onChange(of: typedLimit) { _, raw in updateTypedLimit(raw) }
                    .accessibilityIdentifier("money-limit-field")
                if !typedLimitIsValid {
                    Text(typedLimitError ?? "اكتب مبلغًا صحيحًا قبل الحفظ.").font(MadarTypography.caption()).foregroundStyle(theme.color("dueText"))
                        .accessibilityIdentifier("money-limit-invalid-input")
                }
            }
            if typedLimitIsValid {
                Text(figure: percentMode ? "= " + amount(limit) + " هذه الدورة" : r.incomeMinor > 0 && visible ? "= " + service.percent(draftMinor, of: r.incomeMinor) + " من راتبك" : "")
                    .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-limit-percent-summary")
                Text(figure: left >= 0 ? "باقي " + amount(left) + "، يكفيك " + amount(left / max(1, r.daysLeft)) + " في اليوم" : "تجاوزت الحد بـ" + amount(-left))
                    .font(MadarTypography.caption()).foregroundStyle(left >= 0 && !isAtLeastEightyPercent(spent: s.spentMinor, limit: limit) ? theme.color("surplusText") : theme.color("dueText"))
                    .accessibilityIdentifier("money-limit-left")
            }
            HStack(spacing: 10) {
                if s.limitMinor != nil {
                    Button { save(s, none: true) } label: {
                        Text("بلا حد").font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 54).glassEffect(.regular.interactive(), in: .capsule)
                }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("money-limit-none")
                }
                Button { save(s, none: false) } label: {
                    Text("احفظ الحد").font(.custom("thmanyahsans-Bold", size: 18, relativeTo: .headline)).foregroundStyle(theme.background)
                        .frame(maxWidth: .infinity, minHeight: 54).background(theme.ink, in: Capsule())
                }.buttonStyle(.madarPlain).disabled(saving || !typedLimitIsValid || (!percentMode && draftMinor <= 0))
                    .accessibilityIdentifier("money-limit-save").layoutPriority(1)
            }
            if let saveFailure { Text(saveFailure).font(MadarTypography.caption()).foregroundStyle(theme.color("dueText")).accessibilityIdentifier("money-limit-failure") }
            HStack(spacing: 10) {
                Button { nameTarget = .category(s.id) } label: {
                    Text("غيّر الاسم").font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 48).glassEffect(.regular.interactive(), in: .capsule)
                }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("money-category-rename-" + s.id.uuidString)
                Button { removeFailure = nil; removing = s } label: {
                    Text("احذف التصنيف").font(MadarTypography.caption()).foregroundStyle(theme.color("dueText")).frame(maxWidth: .infinity, minHeight: 48).glassEffect(.regular.interactive(), in: .capsule)
                }.buttonStyle(.madarPlain).disabled(saving).accessibilityIdentifier("money-category-remove-" + s.id.uuidString)
            }
            if let removeFailure { Text(removeFailure).font(MadarTypography.caption()).foregroundStyle(theme.color("dueText")).accessibilityIdentifier("money-category-remove-failure") }
        }.padding(.top, 6)
    }
    private func modeButton(_ title: String, _ on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(MadarTypography.caption()).foregroundStyle(on ? theme.background : theme.ink).padding(.horizontal, 16).frame(minHeight: 44).background(on ? theme.ink : Color.clear)
        }.buttonStyle(.madarPlain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("money-limit-mode-" + id)
    }
    private func percentLabel(_ basisPoints: Int) -> String {
        if basisPoints % 100 == 0 { return service.digits.percent(basisPoints / 100) }
        if basisPoints % 10 == 0 { return service.digits.amount(minorUnits: Int64(basisPoints / 10), fractionDigits: 1, signed: false) + "٪" }
        return service.digits.amount(minorUnits: Int64(basisPoints), fractionDigits: 2, signed: false) + "٪"
    }
    private func step(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            stepTick += 1
        } label: {
            Image(systemName: symbol).font(.title3).frame(width: 64, height: 64).background(theme.surface, in: Circle()).glassEffect(.regular.interactive(), in: .circle)
        }.buttonStyle(.madarPlain).disabled(!typedLimitIsValid)
            .accessibilityLabel(symbol == "plus" ? "زد الحد" : "أنقص الحد").accessibilityIdentifier("money-limit-" + symbol)
    }

    // MARK: Actions

    private func pick(_ s: MoneyCategoryShelf) {
        withAnimation(MadarMotion.quick.animation) { selected = s.id }
        percentMode = s.mode == "percent" && (reading?.incomeMinor ?? 0) > 0
        draftBp = s.percentBp ?? 0
        draftBase = s.mode == "percent" ? s.base : "income"
        setDraftMinor(s.limitMinor ?? 0)
    }
    private func load() {
        do {
            let first = reading == nil
            reading = try service.loadCategories(); failure = nil
            if first || !(reading?.shelves.contains { $0.id == selected } ?? false), let shelf = reading?.shelves.first { pick(shelf) }
        } catch { reading = nil; failure = "تعذّرت قراءة التصنيفات الآن." }  // AU-95: never stale limits with a hidden reason
    }
    /// The engine keeps a category a recorded movement carries; then the way forward is the new name.
    private func remove(_ s: MoneyCategoryShelf) {
        guard !saving else { return }
        removing = nil; saving = true; removeFailure = nil
        Task {
            do { try await app.executeMoneyCommand("money.removeCategory", payload: ["id": .string(s.id.uuidString)]) }
            catch { removeFailure = "عليها حركات مسجّلة؛ يمكنك تغيير اسمها." }
            saving = false; load()
        }
    }
    private func save(_ s: MoneyCategoryShelf, none: Bool) {
        guard !saving else { return }
        var payload: [String: MadarCore.JSONValue] = ["categoryID": .string(s.id.uuidString)]
        if none { payload["mode"] = .string("none") }
        else if percentMode { payload["mode"] = .string("percent"); payload["percentBp"] = .number(Double(max(1, draftBp))); payload["base"] = .string(draftBase) }
        else { payload["mode"] = .string("fixed"); payload["limitMinor"] = .string(String(draftMinor)) }
        saving = true; saveFailure = nil
        // AU-37: a failed limit says so instead of quietly showing the old one again.
        Task {
            do { try await app.executeMoneyCommand("money.setCategoryLimit", payload: payload) } catch { saveFailure = "لم يُحفظ الحد. حاول مرة أخرى." }
            saving = false; load()
        }
    }
}

/// A straight line along the longer side of its frame, for dashed shelves and the «today» marker.
struct DashLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if rect.width >= rect.height { p.move(to: CGPoint(x: rect.minX, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        else { p.move(to: CGPoint(x: rect.midX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) }
        return p
    }
}
