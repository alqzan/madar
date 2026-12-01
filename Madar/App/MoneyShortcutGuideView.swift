import SwiftUI
import SwiftData
import MadarData
import MadarCore
import MadarDesign

/// F09: instructions and observed intake, never a claim about an automation's enabled state.
struct MoneyShortcutGuideView: View {
    let app: AppSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scene
    @State private var probe: MoneyShortcutReachability?
    @State private var arrived: Date?
    @State private var checked = false
    @State private var checking = false
    @State private var failure: String?
    private var theme: RoomTheme { .init(room: "mal", dark: colorScheme == .dark) }
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            HStack { Text("رسائل البنك إلى مدار").font(MadarTypography.title()); Spacer(); Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle) }.accessibilityIdentifier("money-guide-close") }
            Text("تُعدّها مرة لكل بنك").font(MadarTypography.cardTitle()).foregroundStyle(theme.color("reserveText"))
            Text("مدار لا يقرأ صندوق رسائلك. أنت تختار الرسائل التي تمرّرها من تطبيق الاختصارات.").font(MadarTypography.body())
            step(1, "افتح أتمتة الرسائل", icon: "bolt.badge.clock", chips: ["الاختصارات", "أتمتة", "الرسالة"], detail: "اضغط زر الإضافة في «أتمتة»، واختر «الرسالة».")
            step(2, "حدّد مرسل البنك", icon: "line.3.horizontal.decrease", chips: ["المرسل", "تشغيل فورًا"], detail: "اختر مرسل البنك واترك «الرسالة تحتوي على» فارغًا لتشمل كل أنواع عملياته. إن تعذّر اختيار المرسل، استخدم عبارة خاصة بالبنك. اختر «تشغيل فورًا»، ثم «التالي» وأتمتة فارغة.")
            step(3, "اربط حقول الرسالة", icon: "arrow.down.doc", chips: ["سجّل رسالة بنك في مدار", "مدخل الاختصار"], detail: "أضف إجراء مدار. اضغط «نص الرسالة» واختر متغيّر مدخل الاختصار، ثم خاصية محتوى الرسالة إن ظهرت. افتح الحقول الإضافية لاختيار المرسل من المدخل نفسه، أو اكتب اسم المرسل إذا خصّصت الأتمتة لبنك واحد. اربط تاريخ الرسالة في «وقت الورود» إن ظهر؛ الحقل الفارغ يستخدم وقت التشغيل.")
            step(4, "احفظ وجرّب رسالة واحدة", icon: "play.circle", chips: ["تم", "ابدأ فحص الوصول"], detail: "احفظ الأتمتة، وأوقف إشعار التشغيل إن ظهر. ابدأ باختبار مرسل واحد. الرسالة تُحفظ للمراجعة حتى والجوال مقفل، بعد أول فتح له منذ التشغيل.")
            VStack(alignment: .leading, spacing: 12) {
                Text("اختبر الوصول").font(MadarTypography.cardTitle())
                Text("ابدأ الفحص، ثم جرّب وصول رسالة شراء أو كشف من المرسل الذي اخترته. افتح مدار بعدها وتحقق من النتيجة. رسائل التحقق والتسويق لا تُحفظ، فلا تصلح للاختبار.").font(MadarTypography.caption())
                Button { start() } label: { Text(probe == nil ? "ابدأ فحص الوصول" : "ابدأ فحصًا جديدًا").frame(minHeight: 44).contentShape(Rectangle()) }
                    .disabled(checking).accessibilityIdentifier("money-guide-start")
                if probe != nil {
                    Button { check() } label: { Text("تحقق من الوصول").frame(minHeight: 44).contentShape(Rectangle()) }
                        .disabled(checking).accessibilityIdentifier("money-guide-check")
                    if app.protectedDataAuthorized && !checking {
                        Text(arrived != nil ? "وصلت رسالة عبر الاختصار ✓" : checked ? "لم تصل رسالة جديدة عبر الاختصار بعد" : "بانتظار رسالة جديدة عبر الاختصار").font(MadarTypography.body()).foregroundStyle(arrived != nil ? theme.color("surplusText") : theme.secondaryInk).accessibilityIdentifier("money-guide-status")
                        if let arrived { MadarDateLabel(app.dateLabels(.containing(arrived, in: app.activePlace.timeZone)), primaryFont: MadarTypography.caption(), secondaryFont: MadarTypography.fine()); Text(AppMoneyService(app: app).time(arrived)).font(MadarTypography.fine()) }
                        if checked && arrived == nil && failure == nil { Text("راجع المرسل والعبارة، وأن محتوى الرسالة متصل بإجراء مدار، وأن الأتمتة ما زالت مفعّلة. افتح مدار مرة بعد إعادة تشغيل الهاتف، ثم جرّب مجددًا.").font(MadarTypography.caption()) }
                    }
                }
                if checking { ProgressView("جارٍ التحقق من الوصول…").font(MadarTypography.caption()) }
                if let failure { Text(failure).font(MadarTypography.caption()) }
            }.padding(18).background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
            Text("وصول رسالة يثبت تلك الرسالة فقط؛ لا يستطيع مدار معرفة أن أتمتتك ستبقى مفعّلة. الراتب والمصروف الكبير والمطابقة تنتظر قرارك داخل التطبيق. إذا تعطل الاختصار، استخدم «الصق رسائل» في رسائل البنك أو سجّل مصروفًا يدويًا.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
            Link("دليل Apple لإنشاء التحكم التلقائي", destination: URL(string: "https://support.apple.com/ar-sa/guide/shortcuts/apdfbdbd7123/ios")!).font(MadarTypography.caption()).frame(minHeight: 44)
        }.padding(20).frame(maxWidth: 620).frame(maxWidth: .infinity) }.background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink).buttonStyle(.madarPlain).toolbarVisibility(.hidden, for: .navigationBar)
            .onChange(of: app.moneyRevision) { refreshArrival() }
            .onChange(of: scene) { if scene == .active { refreshArrival() } }
            .onChange(of: ObjectIdentifier(app.container)) {
                guard probe != nil else { return }
                probe = nil
                arrived = nil
                checked = false
                failure = "تغيّرت بيانات مدار. ابدأ فحصًا جديدًا."
            }
    }
    private func step(_ n: Int, _ title: String, icon: String, chips: [String], detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(app.digits(n)).font(MadarTypography.cardTitle()).frame(width: 38, height: 38).glassEffect(.regular.interactive(), in: .circle); Text(title).font(MadarTypography.section()); Spacer(); Image(systemName: icon).font(.title2).foregroundStyle(theme.color("reserveText")) }
            ForEach(chips, id: \.self) { text in HStack { Image(systemName: "chevron.down").font(.caption); Text(text).font(MadarTypography.body()); Spacer() }.padding(10).background(theme.background, in: RoundedRectangle(cornerRadius: 8)) }
            Text(detail).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
        }.padding(16).background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
    }
    private func start() {
        performCheck {
            guard let probe = try await MoneyShortcutReachability.start(in: app) else { return false }
            self.probe = probe
            arrived = nil
            checked = false
            return true
        }
    }
    private func check() {
        guard let probe else { return }
        performCheck {
            guard case .checked(let arrival) = try await probe.check(in: app) else { return false }
            arrived = arrival ?? arrived
            checked = true
            return true
        }
    }
    private func refreshArrival() {
        guard !checking, let probe, let latest = try? probe.arrival(in: app) else { return }
        arrived = latest
        checked = true
        failure = nil
    }
    private func performCheck(_ operation: @escaping @MainActor () async throws -> Bool) {
        guard !checking else { return }
        checking = true
        checked = false
        failure = nil
        Task {
            defer { checking = false }
            do {
                let finished = try await operation()
                if !finished { failure = "تجري معالجة الرسائل. تحقّق بعد لحظات." }
            } catch {
                failure = "تعذّر التحقق الآن. حاول بعد فتح مدار مجددًا."
            }
        }
    }
}

@MainActor struct MoneyShortcutReachability {
    enum Result: Equatable { case busy, checked(Date?) }

    private let store: ObjectIdentifier
    private let messageIDs: Set<UUID>

    static func start(in app: AppSession) async throws -> Self? {
        let store = ObjectIdentifier(app.container)
        guard try await drain(in: app) else { return nil }
        return Self(store: store, messageIDs: Set(try receipts(in: app, store: store).map(\.id)))
    }

    func check(in app: AppSession) async throws -> Result {
        guard store == ObjectIdentifier(app.container) else { throw DataError.authenticationFailed }
        guard try await Self.drain(in: app) else { return .busy }
        return .checked(try arrival(in: app))
    }

    func arrival(in app: AppSession) throws -> Date? {
        try Self.receipts(in: app, store: store).filter { !messageIDs.contains($0.id) }.map(\.receivedAt).max()
    }

    private static func drain(in app: AppSession) async throws -> Bool {
        guard app.protectedDataAuthorized else { throw DataError.authenticationFailed }
        return try await app.drainInbox()
    }

    private static func receipts(in app: AppSession, store: ObjectIdentifier) throws -> [(id: UUID, receivedAt: Date)] {
        guard app.protectedDataAuthorized, store == ObjectIdentifier(app.container) else { throw DataError.authenticationFailed }
        guard !app.maintenanceInProgress else { throw BackupOperationError.busy }
        var request = FetchDescriptor<BankMessage>(predicate: #Predicate { $0.channel == "shortcut" })
        request.propertiesToFetch = [\.id, \.receivedAt]
        return try ModelContext(app.container).fetch(request).map { ($0.id, $0.receivedAt) }
    }
}
