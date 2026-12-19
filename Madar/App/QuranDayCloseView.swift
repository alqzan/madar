import SwiftUI
import MadarDesign

/// M2-V05 · R18-Khitam. A live, read-only summary of committed facts.
struct QuranDayCloseView: View {
    let service: AppQuranService
    let close: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var summary: QuranUIDayClose?
    @State private var error: String?
    @State private var explainStrength = false
    /// The day's gold seal is stamped in, its tick jumps, and a light passes over the gold once (owner, 23 Nov: crafted motion).
    @State private var sealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    Button(action: close) {
                        Image(systemName: "chevron.backward").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                    }.buttonStyle(.madarPlain).accessibilityLabel("رجوع إلى الرئيسية").accessibilityIdentifier("quran-day-close-back")
                    Text("ختام اليوم").font(quranSerif(28)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 4).padding(.bottom, 8)
                if let summary {
                    content(summary)
                    Button("عودة إلى الرئيسية", action: close)
                        .font(font(16, bold: true)).frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(theme.onAccent).background(theme.color("accent"), in: Capsule())
                        .accessibilityIdentifier("quran-day-close-home")
                } else if let error {
                    Text(error).font(font(15))
                    Button("حاول مرة أخرى", action: load).frame(minHeight: 44)
                } else { ProgressView().padding(60) }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
        }
        .background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink)
        .accessibilityIdentifier("quran-day-close")
        .task { load() }
        .sheet(isPresented: $explainStrength) {
            VStack(alignment: .leading, spacing: 16) {
                Text("المتانة قبل وبعد").font(quranSerif(23))
                if let summary {
                    Text("المتانة العامة: " + percent(summary.strengthBefore) + " ← " + percent(summary.strengthAfter))
                        .font(font(14, bold: true)).accessibilityIdentifier("quran-day-close-strength")
                }
                Text("تقدير من تقييمك ومواعيد مراجعتك: «قبل» بدون جلسات اليوم، و«بعد» معها. الوجه غير المكتمل لا يدخل فيه.").font(font(15))
                Button { explainStrength = false } label: { Text("تمّ").font(font(15, bold: true)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
            }.padding(24).foregroundStyle(theme.ink).background(theme.surface)
                .presentationDetents([.height(300)]).presentationDragIndicator(.visible)
                .environment(\.layoutDirection, .rightToLeft)
        }
    }
    private func content(_ value: QuranUIDayClose) -> some View {
        VStack(spacing: 10) {
            ZStack {
                QuranCompletionSeal().fill(theme.color("gold"))
                    .overlay {
                        LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 30).rotationEffect(.degrees(20)).offset(x: sealed ? 60 : -60)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).delay(0.45), value: sealed)
                            .mask(QuranCompletionSeal())
                            .opacity(reduceMotion ? 0 : 1)
                    }
                Image(systemName: value.title == "أتممت يومك" ? "checkmark" : "leaf")
                    .font(.system(size: 30, weight: .bold)).foregroundStyle(theme.color("onGold"))
                    .symbolEffect(.bounce, value: sealed).symbolEffectsRemoved(reduceMotion)
            }.frame(width: 66, height: 66)
            .scaleEffect(sealed || reduceMotion ? 1 : 0.45).rotationEffect(.degrees(sealed || reduceMotion ? 0 : -35)).opacity(sealed || reduceMotion ? 1 : 0)
            .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.4), value: sealed)
            .onAppear { sealed = true }
            .padding(.top, 4).padding(.bottom, 8).accessibilityHidden(true)
            Text(value.title).font(quranSerif(30)).accessibilityIdentifier("quran-day-close-title")
            // Both calendars: the primary date as the main line, the other smaller beneath it;
            // the streak stands apart in the same mark as the Quran home instead of trailing the date.
            VStack(spacing: 3) {
                Text(value.date.primary).font(font(13)).foregroundStyle(theme.ink)
                Text(value.date.secondary).font(font(11)).foregroundStyle(theme.secondaryInk)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine).accessibilityIdentifier("quran-day-close-date")
            if !value.streak.isEmpty {
                HStack(spacing: 6) { Circle().fill(theme.color("hifz")).frame(width: 7, height: 7).accessibilityHidden(true); Text(value.streak) }
                    .font(font(12, bold: true)).foregroundStyle(theme.ink)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(theme.color("hifzTint"), in: .capsule)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("quran-day-close-streak")
            }
            Color.clear.frame(height: 4)
            coverage(value)
            review(value)
            if !value.slips.isEmpty { slips(value) }
            VStack(alignment: .leading, spacing: 8) {
                Text("غدًا").font(font(14, bold: true))
                Text(value.tomorrow).font(font(13)).foregroundStyle(theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("quran-day-close-tomorrow")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .overlay { RoundedRectangle(cornerRadius: 17).stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
        }.padding(18).frame(maxWidth: .infinity)
            .background(theme.surface, in: .rect(cornerRadius: 26))
            .shadow(color: theme.ink.opacity(0.05), radius: 16, y: 8)
    }
    private func coverage(_ value: QuranUIDayClose) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("في صدرك").font(font(14, bold: true)); Spacer(minLength: 8)
                Text(value.addedFaces > 0 ? "+ " + faces(value.addedFaces) : value.addedAyahs > 0 ? "+ " + QuranDayCloseCopy.ayahs(value.addedAyahs, digits: service.numerals) : "لا زيادة اليوم")
                    .font(font(12, bold: true)).foregroundStyle(theme.color("hifzText"))
            }
            Text(service.numerals.string(value.beforeFaces) + " ← " + faces(value.afterFaces))
                .font(quranSerif(24)).accessibilityLabel(faces(value.beforeFaces) + " ← " + faces(value.afterFaces))
                .accessibilityIdentifier("quran-day-close-coverage")
            if value.addedAyahs > 0 && value.addedFaces == 0 {
                Text("والوجه لم يكتمل بعد")
                    .font(font(12)).foregroundStyle(theme.secondaryInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(theme.color("gold").opacity(0.16), in: .rect(cornerRadius: 17))
    }
    private func review(_ value: QuranUIDayClose) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(value.reviewedFaces == 0 ? "المراجعة" : "راجعت " + service.faceCount(value.reviewedFaces, accusative: true)).font(font(14, bold: true))
                    .accessibilityIdentifier("quran-day-close-reviewed")
                Spacer(minLength: 4)
                Button { explainStrength = true } label: { Text("قبل ← بعد").font(font(11)).foregroundStyle(theme.secondaryInk).frame(minHeight: 44).contentShape(Rectangle()) }
                    .accessibilityLabel("المتانة قبل وبعد، على أي أساس")
            }
            if value.strengths.isEmpty {
                Text("لم تُسجّل مراجعة اليوم").font(font(13)).foregroundStyle(theme.secondaryInk)
            } else {
                ForEach(value.strengths) { row in
                    strengthRow(row)
                }
            }
        }.padding(.horizontal, 14).padding(.bottom, 16).padding(.top, 4)
            .background(theme.color("reviewTint"), in: .rect(cornerRadius: 17))
    }
    /// Owner 19 Dec 2026: the day's mistakes by place, so tomorrow's drill is no surprise.
    private func slips(_ value: QuranUIDayClose) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("أخطاء اليوم").font(font(14, bold: true)); Spacer(minLength: 8)
                Text(service.numerals.string(value.slipCount)).font(font(12, bold: true)).foregroundStyle(theme.secondaryInk)
            }
            ForEach(value.slips, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(theme.color("review")).frame(width: 5, height: 5).accessibilityHidden(true)
                    Text(line).font(font(13)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("تعود إليك في تدريب «مواضع الخطأ» حتى تثبت.").font(font(11)).foregroundStyle(theme.secondaryInk)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .overlay { RoundedRectangle(cornerRadius: 17).stroke(theme.line, lineWidth: 1) }
            .accessibilityElement(children: .combine).accessibilityIdentifier("quran-day-close-slips")
    }
    private func strengthRow(_ row: QuranUIDayCloseStrength) -> some View {
        HStack(spacing: 12) {
            Text(row.title).font(.custom("Amiri-Regular", size: 19, relativeTo: .body)).frame(width: dynamicType.isAccessibilitySize ? nil : 62, alignment: .leading)
            if !dynamicType.isAccessibilitySize {
                GeometryReader { proxy in
                    Capsule().fill(theme.color("track"))
                        .overlay(alignment: .leading) { Capsule().fill(theme.color("review")).frame(width: proxy.size.width * Double(row.after ?? 0) / 100) }
                }.frame(height: 6).accessibilityHidden(true)
            }
            HStack(spacing: 3) {
                Text(percent(row.before))
                Image(systemName: "arrow.left").font(.system(size: 10))
                Text(percent(row.after))
            }.font(font(12, bold: true)).fixedSize().environment(\.layoutDirection, .rightToLeft)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(row.title + "، قبل " + percent(row.before) + "، بعد " + percent(row.after))
    }
    private func percent(_ value: Int?) -> String { value.map { "\u{2066}" + service.numerals.percent($0) + "\u{2069}" } ?? "—" }
    private func faces(_ value: Int) -> String { QuranDayCloseCopy.faces(value, digits: service.numerals) }
    private func font(_ size: CGFloat, bold: Bool = false) -> Font { .custom(bold ? "thmanyahsans-Bold" : "thmanyahsans-Regular", size: size, relativeTo: .body) }
    private func load() { do { summary = try service.dayClose(); error = nil } catch { self.error = quranUserMessage(error) } }
}

struct QuranCompletionSeal: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            let center = CGPoint(x: rect.midX, y: rect.midY), radius = min(rect.width, rect.height) / 2
            for index in 0..<16 {
                let angle = Double(index) * .pi / 8 - .pi / 2
                let length = radius * (index.isMultiple(of: 2) ? 1 : 0.66)
                let point = CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}
