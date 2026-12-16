import SwiftUI
import MadarCore
import MadarDesign

/// The page behind a row of «أكثر من صرفت عندهم»: net spent, how many purchases, the average and the first and last purchase, with both
/// calendars. Amounts hide with the rest of the money screens. Nothing here changes any record.
struct MoneyMerchantView: View {
    @Bindable var app: AppSession
    let name: String
    let visible: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @State private var reading: MoneyMerchantReading?
    @State private var failed = false
    private var service: AppMoneyService { AppMoneyService(app: app) }
    private func amount(_ n: Int) -> String { visible ? service.amount(n) : "•••" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let r = reading {
                        if r.purchaseCount == 0 || r.netMinor <= 0 {
                            Text(r.purchaseCount == 0 ? "لا عمليات صرف محسوبة عند هذا التاجر." : "استُرد كل ما دفعته عند هذا التاجر.")
                                .font(MadarTypography.cardTitle()).accessibilityIdentifier("money-merchant-net")
                        } else {
                            Text(figure: "صافي ما صرفته عنده منذ أول عملية " + amount(r.netMinor)).font(MadarTypography.cardTitle()).accessibilityIdentifier("money-merchant-net")
                            Text(figure: visible ? (r.purchaseCount == 1 ? "عملية واحدة" : service.times(r.purchaseCount)) + (r.averageMinor.map { "، متوسط العملية " + amount($0) } ?? "") : "•••")
                                .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-merchant-count")
                        }
                        if let first = r.firstDay { dayRow("أول عملية", first).accessibilityIdentifier("money-merchant-first") }
                        if let last = r.lastDay, last != r.firstDay { dayRow("آخر عملية", last).accessibilityIdentifier("money-merchant-last") }
                        Text(r.pinnedCategoryName.map { "التصنيف: " + $0 + "، مثبّت لعملياتك اليدوية" } ?? "بلا تصنيف ثابت لهذا التاجر")
                            .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-merchant-category")
                        Text("لا تُحسب هنا عملية مستثناة من الميزانية أو نقد احتُسب عند سحبه أو عملة أخرى بلا مقابل بعد.")
                            .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    } else if failed {
                        Text("تعذّرت قراءة هذا التاجر.").font(MadarTypography.body())
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }.padding(20)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("كل عملياتك عند " + name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("تمّ") { dismiss() }.accessibilityIdentifier("money-merchant-close") } }
        }
        .task { reading = await service.loadMerchant(name: name); failed = reading == nil }
        .accessibilityIdentifier("money-merchant")
    }
    private func dayRow(_ title: String, _ day: GregorianDay) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(MadarTypography.body()); Spacer()
            MadarDateLabel(app.dateLabels(day))
        }
    }
}
