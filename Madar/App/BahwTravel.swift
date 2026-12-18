import CoreLocation
import MapKit
#if canImport(UIKit)
import UIKit
#endif
import MadarCore
import MadarData
import MadarDesign
import MadarPrayer
import SwiftData
import SwiftUI

/// Travel lives in the lobby since the prayer room left (owner plan, 17 Nov 2026: «يبقى… الموقع والسفر»).
/// RP7: travel is detected, never assumed; the user is asked once. The device location is read only to
/// compare it with the home city; nothing about it is stored until the user starts a trip.
struct TravelFix: Equatable {
    let place: ActivePlace
    let city: String
    let country: String
}

typealias TravelLeg = (city: String, country: String, start: Date, end: Date?)

struct BahwTripMapStop: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    /// Map only city locations explicitly stored on live legs of this journey. It never infers a route between them.
    static func journeyStops(in trips: [Trip], containing tripID: UUID) -> [Self] {
        let live = trips.filter { $0.deletedAt == nil && $0.mergedInto == nil && !$0.dismissed && $0.start != nil }
        guard let selected = live.first(where: { $0.id == tripID }) else { return [] }
        let key = selected.journeyID ?? selected.id
        let legs = live.filter { ($0.journeyID ?? $0.id) == key }.sorted { $0.start! < $1.start! }
        let labels: [TravelLeg] = legs.compactMap { row in
            guard let start = row.start else { return nil }
            return (row.city, row.country, start, row.end)
        }
        return legs.compactMap { row in
            let city = row.city.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !city.isEmpty,
                  row.lat.isFinite, row.lon.isFinite,
                  !(row.lat == 0 && row.lon == 0),
                  let _ = try? ActivePlace(latitude: row.lat, longitude: row.lon, timeZoneID: row.tzID),
                  let center = CityCatalog.all.first(where: { $0.country == row.country && CityCatalog.fold($0.name) == CityCatalog.fold(city) }) else { return nil }
            return .init(id: row.id, name: TravelRule.locationLabel(city, country: row.country, among: labels), latitude: center.lat, longitude: center.lon)
        }
    }
}

/// Counts only. Diary text, reading content, and transaction amounts never leave SwiftData for this summary.
struct BahwTripActivitySummary: Equatable, Sendable {
    let diaryEntries: Int
    let readingSessions: Int
    let habitLogs: Int
    let moneyTransactions: Int?
    let explicitlyLinkedMoneyTransactions: Int?
}

struct BahwTripDetailsSnapshot: Sendable {
    let mapStops: [BahwTripMapStop]
    let activity: BahwTripActivitySummary
}

enum BahwTripActivityQuantity {
    static func label(_ count: Int, one: String, two: String, few: String, many: String) -> String {
        if count == 0 { return "لا شيء" }
        if count == 1 { return one }
        if count == 2 { return two }
        let number = MadarNumberFormatter().string(count)
        if (3...10).contains(count) { return "\(number) \(few)" }
        return "\(number) \(many)"
    }
}

enum BahwTripDetailsReader {
    /// Reads a journey window and its trusted city centers in one detached SwiftData context.
    /// Explicit money links are counted separately from transactions that merely occurred in the window.
    static func read(container: ModelContainer, selectedTripID: UUID, asOf: Date, includeMoney: Bool) throws -> BahwTripDetailsSnapshot {
        try Task.checkCancellation()
        let context = ModelContext(container)
        let selectedDescriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == selectedTripID })
        guard let selected = try context.fetch(selectedDescriptor).first,
              selected.deletedAt == nil, selected.mergedInto == nil, !selected.dismissed,
              selected.start != nil else { throw DataError.invalidValue("Trip details unavailable") }

        let journeyID = selected.journeyID ?? selected.id
        let journeyDescriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == journeyID || $0.journeyID == journeyID })
        let legs = try context.fetch(journeyDescriptor)
            .filter { $0.deletedAt == nil && $0.mergedInto == nil && !$0.dismissed && $0.start != nil }
            .sorted { $0.start! < $1.start! }
        try Task.checkCancellation()
        guard let first = legs.first, let last = legs.last,
              let start = first.start else { throw DataError.invalidValue("Trip details unavailable") }
        let end = max(start, last.end ?? asOf)

        let entryDescriptor = FetchDescriptor<Entry>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.eventAt >= start && $0.eventAt < end
        })
        let readingDescriptor = FetchDescriptor<ReadingSession>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.start >= start && $0.start < end
        })
        let habitDescriptor = FetchDescriptor<HabitLog>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.eventAt >= start && $0.eventAt < end
        })
        let diaryEntries = try context.fetchCount(entryDescriptor)
        try Task.checkCancellation()
        let readingSessions = try context.fetchCount(readingDescriptor)
        try Task.checkCancellation()
        let habitLogs = try context.fetchCount(habitDescriptor)

        let moneyTransactions: Int?
        let explicitlyLinkedMoneyTransactions: Int?
        if includeMoney {
            let moneyDescriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
                $0.deletedAt == nil && $0.mergedInto == nil && $0.reviewState == "ok" && $0.eventAt >= start && $0.eventAt < end
            })
            moneyTransactions = try context.fetchCount(moneyDescriptor)
            var linkedCount = 0
            for legID in Set(legs.map(\.id)) {
                try Task.checkCancellation()
                var linkedDescriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.tripID == legID })
                linkedDescriptor.propertiesToFetch = [\.deletedAt, \.mergedInto, \.reviewState]
                let linkedRows = try context.fetch(linkedDescriptor)
                linkedCount += linkedRows.filter {
                    $0.deletedAt == nil && $0.mergedInto == nil && $0.reviewState == "ok"
                }.count
            }
            explicitlyLinkedMoneyTransactions = linkedCount
        } else {
            moneyTransactions = nil
            explicitlyLinkedMoneyTransactions = nil
        }

        try Task.checkCancellation()
        let stops = BahwTripMapStop.journeyStops(in: legs, containing: selectedTripID)
        let activity = BahwTripActivitySummary(
            diaryEntries: diaryEntries,
            readingSessions: readingSessions,
            habitLogs: habitLogs,
            moneyTransactions: moneyTransactions,
            explicitlyLinkedMoneyTransactions: explicitlyLinkedMoneyTransactions
        )
        return BahwTripDetailsSnapshot(mapStops: stops, activity: activity)
    }
}

enum TravelRule {
    /// Owner decision, 13 Oct 2026: the distance is counted from the city's edge, approximated as this radius.
    static let homeRadiusKm = 25.0
    static func distanceKm(from a: ActivePlace, to b: ActivePlace) -> Double {
        let r = 6371.0, p1 = a.latitude * .pi / 180, p2 = b.latitude * .pi / 180
        let dp = p2 - p1, dl = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
    /// `thresholdKm` is `core.travelKm` (default 80), measured beyond the home city's edge.
    static func isAway(home: ActivePlace, current: ActivePlace, thresholdKm: Double) -> Bool {
        distanceKm(from: home, to: current) - homeRadiusKm > thresholdKm
    }
    static func nextStop(_ fix: TravelFix?, from trip: PrayerTrip, country: String, home: ActivePlace, thresholdKm: Double) -> TravelFix? {
        guard let fix, fix.city != trip.city || fix.country != country,
              distanceKm(from: trip.place, to: fix.place) > thresholdKm,
              isAway(home: home, current: fix.place, thresholdKm: thresholdKm) else { return nil }
        return fix
    }
    /// AU-89: only cities whose name is shared across countries need a country label.
    static func locationLabel(_ city: String, country: String, among legs: [TravelLeg]) -> String {
        guard !country.isEmpty, legs.contains(where: { $0.city == city && !$0.country.isEmpty && $0.country != country }) else { return city }
        let name = Locale(identifier: "ar").localizedString(forRegionCode: country) ?? country
        return "\(city)، \(name)"
    }
    static func itineraryLabel(_ legs: [TravelLeg]) -> String {
        legs.map { locationLabel($0.city, country: $0.country, among: legs) }.joined(separator: " ← ")
    }
    /// RP4: the local method suggested when the trip starts.
    static func suggestedMethod(country: String) -> PrayerCalculationMethod {
        switch country.uppercased() {
        case "SA": .ummAlQura
        case "TR": .turkey
        case "US", "CA": .isna
        case "AE": .dubai
        case "KW": .kuwait
        case "QA": .qatar
        case "EG": .egyptian
        default: .mwl
        }
    }
    static func methodName(_ method: PrayerCalculationMethod) -> String {
        switch method {
        case .ummAlQura: "أم القرى"
        case .mwl: "رابطة العالم الإسلامي"
        case .egyptian: "الهيئة المصرية"
        case .turkey: "تركيا (الديانت)"
        case .isna: "أمريكا الشمالية (ISNA)"
        case .dubai: "دبي"
        case .kuwait: "الكويت"
        case .qatar: "قطر"
        }
    }
    private static var declinedKey: String {
        #if DEBUG
        // Each isolated UI-test store keeps its own answer; the device-wide one would leak into the next test.
        if let store = ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] { return "prayer.travelDeclinedAt." + store }
        #endif
        return "prayer.travelDeclinedAt"
    }
    /// «لا، أنا مقيم هنا» is remembered on this device until the user is more than the threshold away from that place.
    static func declined(near place: ActivePlace, thresholdKm: Double) -> Bool {
        guard let raw = UserDefaults.standard.string(forKey: declinedKey) else { return false }
        let parts = raw.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, let other = try? ActivePlace(latitude: parts[0], longitude: parts[1], timeZoneID: place.timeZoneID) else { return false }
        return distanceKm(from: other, to: place) <= thresholdKm
    }
    private static var askedKey: String {
        #if DEBUG
        if let store = ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] { return "prayer.travelAskedAt." + store }
        #endif
        return "prayer.travelAskedAt"
    }
    /// The trip question was already raised on its own near this place (it is asked once per place, then waits in the pill).
    static func asked(near place: ActivePlace, thresholdKm: Double) -> Bool {
        guard let raw = UserDefaults.standard.string(forKey: askedKey) else { return false }
        let parts = raw.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, let other = try? ActivePlace(latitude: parts[0], longitude: parts[1], timeZoneID: place.timeZoneID) else { return false }
        return distanceKm(from: other, to: place) <= thresholdKm
    }
    /// The phone's zone is another place's (`Asia/Qatar` while home is `Asia/Riyadh`), asked once per zone. GMT/UTC and the
    /// home zone never count.
    static func zoneSuggestsTravel(_ current: String, home: String) -> Bool {
        guard current != home, !current.isEmpty, !["GMT", "UTC"].contains(current) else { return false }
        let key = askedKey + ".zone"
        guard UserDefaults.standard.string(forKey: key) != current else { return false }
        UserDefaults.standard.set(current, forKey: key)
        return true
    }
    /// Home again (a reading inside the home city, the phone back in the home zone, or a trip ended): the next trip is asked about anew.
    static func clearAsked() {
        UserDefaults.standard.removeObject(forKey: askedKey)
        UserDefaults.standard.removeObject(forKey: askedKey + ".zone")
    }
    static func markAsked(_ place: ActivePlace) { UserDefaults.standard.set("\(place.latitude),\(place.longitude)", forKey: askedKey) }
    static func decline(_ place: ActivePlace) { UserDefaults.standard.set("\(place.latitude),\(place.longitude)", forKey: declinedKey) }
    static func clearDecline() { UserDefaults.standard.removeObject(forKey: declinedKey) }
}

/// Why the phone's place is or is not known right now. The lobby shows the reason and the action that fixes it.
enum TravelLocationState: Equatable {
    /// No reading yet: permission is not asked, or it is granted and the first check has not finished.
    case notAsked
    /// Location is off for Madar (denied or restricted): only Settings can change it.
    case denied
    case checking
    /// The last check resolved a city.
    case found
    /// A location was read, but the map service named no city for it.
    case noCity
    /// The check failed (no network, no fix, or a stale reading).
    case failed
}

/// Which reading may update the place. A late or stale result never overwrites a newer one.
enum TravelReadingPolicy {
    /// A reading older than this is not a current place.
    static let maxAge: TimeInterval = 300
    static func isFresh(readingAt: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(readingAt)
        return age <= maxAge && age > -60
    }
    /// Only the newest request may write the result; older responses are dropped.
    static func accepts(requestID: Int, latestRequestID: Int) -> Bool { requestID == latestRequestID }
}

@MainActor @Observable
final class TravelLocator: NSObject, CLLocationManagerDelegate {
    /// The last city a check confirmed; it is kept when a later check fails, and `state` says whether it is still current.
    private(set) var fix: TravelFix?
    private(set) var state: TravelLocationState = .notAsked
    /// When the last successful check finished.
    private(set) var checkedAt: Date?
    @ObservationIgnored private var requestID = 0
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        state = Self.state(for: manager.authorizationStatus)
    }

    /// The place used for travel questions: only while the last check is current.
    var currentFix: TravelFix? { state == .found || state == .checking ? fix : nil }
    /// The OS grants Madar location (when in use); the first check still decides whether a city is known.
    var permitted: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }

    private static func state(for status: CLAuthorizationStatus) -> TravelLocationState {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways: .notAsked
        case .notDetermined: .notAsked
        case .denied, .restricted: .denied
        @unknown default: .failed
        }
    }

    /// Reads the place once. Never raises the OS permission question; that comes only from «اسمح بقراءة موقعي».
    /// A check already running is kept unless `force` starts a newer one.
    func refresh(force: Bool = false) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] != nil {
            let raw = ProcessInfo.processInfo.environment["MADAR_UI_TRAVEL_FIX"] ?? "24.7136,46.6753,الرياض,SA,Asia/Riyadh"
            let parts = raw.split(separator: ",").map(String.init)
            if parts.count == 5, let lat = Double(parts[0]), let lon = Double(parts[1]), let place = try? ActivePlace(latitude: lat, longitude: lon, timeZoneID: parts[4]) {
                // Assign only on a real change: a screen that reads these and calls refresh() would otherwise re-render forever.
                let next = TravelFix(place: place, city: parts[2], country: parts[3])
                if fix != next { fix = next }
                if checkedAt == nil { checkedAt = Date() }
                if state != .found { state = .found }
            }
            return
        }
        #endif
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if state == .checking && !force { return }
            requestID &+= 1
            state = .checking
            manager.requestLocation()
        default:
            state = Self.state(for: manager.authorizationStatus)
        }
    }

    /// The one OS permission request, made only from a button the user taps.
    func requestPermission() {
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in refresh(force: true) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            state = denied ? .denied : .failed
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in await resolve(location) }
    }

    private func resolve(_ location: CLLocation) async {
        let id = requestID
        guard TravelReadingPolicy.isFresh(readingAt: location.timestamp, now: Date()) else {
            if TravelReadingPolicy.accepts(requestID: id, latestRequestID: requestID) { state = .failed }
            return
        }
        do {
            guard let request = MKReverseGeocodingRequest(location: location) else { state = .noCity; return }
            let items = try await request.mapItems
            guard TravelReadingPolicy.accepts(requestID: id, latestRequestID: requestID) else { return }
            guard let mark = items.first,
                  let city = mark.addressRepresentations?.cityName ?? mark.name, !city.isEmpty,
                  let zone = mark.timeZone?.identifier,
                  let country = mark.addressRepresentations?.region?.identifier,
                  let place = try? ActivePlace(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, timeZoneID: zone) else {
                state = .noCity
                return
            }
            fix = TravelFix(place: place, city: city, country: country)
            checkedAt = Date()
            state = .found
        } catch {
            guard TravelReadingPolicy.accepts(requestID: id, latestRequestID: requestID) else { return }
            state = .failed
        }
    }
}

/// What the lobby knows about travel: the open trip (read once per appearance, not every minute) and the phone's place.
@MainActor @Observable
final class BahwTravelModel {
    let locator = TravelLocator()
    private(set) var trip: PrayerTrip?
    private(set) var legs: [TravelLeg] = []
    /// The «مقيم هنا» answer lives in device defaults, which SwiftUI does not observe; each refresh re-reads it.
    private var answerVersion = 0

    func refresh(_ session: AppSession) {
        answerVersion &+= 1
        let repository = try? PrayerRepository(context: ModelContext(session.container))
        trip = repository?.activeTrip(at: session.prayerNow())
        legs = trip.flatMap { repository?.journeyLegs(of: $0.id) } ?? []
        if !isManual(session) { locator.refresh() }
    }
    func routeSheet(for tripID: UUID, in session: AppSession) throws -> BahwTripSheetRoute? {
        guard session.protectedDataAuthorized, !session.maintenanceInProgress, session.roomEnabled(.upcoming) else { return nil }
        let context = ModelContext(session.container)
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == tripID })
        guard let selected = try context.fetch(descriptor).first,
              selected.deletedAt == nil, selected.mergedInto == nil, !selected.dismissed,
              let start = selected.start,
              let place = try? ActivePlace(latitude: selected.lat, longitude: selected.lon, timeZoneID: selected.tzID) else { return nil }
        let journeyID = selected.journeyID ?? selected.id
        let journeyDescriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == journeyID || $0.journeyID == journeyID })
        let rows = try context.fetch(journeyDescriptor)
            .filter { $0.deletedAt == nil && $0.mergedInto == nil && !$0.dismissed && $0.start != nil }
            .sorted { $0.start! < $1.start! }
        let routeLegs: [TravelLeg] = rows.compactMap { row in
            guard let legStart = row.start else { return nil }
            return (row.city, row.country, legStart, row.end)
        }
        guard !routeLegs.isEmpty else { return nil }
        let routedTrip = PrayerTrip(id: selected.id, city: selected.city, place: place, start: start, end: selected.end)
        let now = session.prayerNow()
        let isActive = start <= now && (selected.end == nil || now < selected.end!)
        return BahwTripSheetRoute(trip: routedTrip, legs: routeLegs, isActive: isActive)
    }
    func isManual(_ session: AppSession) -> Bool { session.string("core.travelMode") == "manual" }
    /// «تحقق الآن»: a new reading always replaces a running one.
    func checkNow(_ session: AppSession) {
        guard !isManual(session) else { return }
        locator.refresh(force: true)
    }
    func detectedFix(_ session: AppSession) -> TravelFix? { isManual(session) ? nil : locator.currentFix }
    func thresholdKm(_ session: AppSession) -> Double {
        if case .number(let km) = session.values["core.travelKm"] { km } else { 80 }
    }
    /// The sentence under the travel entry: what the phone knows now, or why it does not know it.
    func statusReason(_ session: AppSession) -> String {
        switch locator.state {
        case .notAsked where locator.permitted: return "لم نقرأ موقعك بعد. اضغط «تحقق الآن»."
        case .notAsked: return "مدار تحتاج إذنًا لقراءة موقعك مرة عند الحاجة. لا نتتبعك في الخلفية."
        case .denied: return "الموقع مغلق عن مدار. فعّله من الإعدادات، أو اختر مدينتك بيدك."
        case .checking: return "نقرأ موقعك الآن…"
        case .noCity: return "قرأنا موقعك لكن الخرائط لم تعرف اسم مدينة له. اختر مدينتك بيدك."
        case .failed: return "تعذّر تحديد موقعك الآن، وقد يكون السبب الاتصال بالإنترنت. أعد التحقق أو اختر مدينة."
        case .found:
            guard let fix = locator.fix else { return "لم نقرأ موقعك بعد." }
            return "قرأنا موقعك: \(fix.city). " + (TravelRule.isAway(home: session.activePlace, current: fix.place, thresholdKm: thresholdKm(session)) ? "أنت خارج مدينتك." : "أنت في مدينتك.")
        }
    }
    /// Away from home, not on a trip and not already answered «لا، أنا مقيم هنا» for this place.
    func awayFix(_ session: AppSession) -> TravelFix? {
        _ = answerVersion
        guard trip == nil, let fix = detectedFix(session),
              TravelRule.isAway(home: session.activePlace, current: fix.place, thresholdKm: thresholdKm(session)),
              !TravelRule.declined(near: fix.place, thresholdKm: thresholdKm(session)) else { return nil }
        return fix
    }
    /// The lobby opens the detected question, the current trip, or manual city selection.
    func pillText(_ session: AppSession) -> String? {
        if let trip {
            let km = thresholdKm(session)
            let home = session.activePlace
            let fix = detectedFix(session)
            if let fix, !TravelRule.isAway(home: home, current: fix.place, thresholdKm: km) { return "عدتَ إلى مدينتك؟" }
            if let stop = TravelRule.nextStop(fix, from: trip, country: legs.last?.country ?? "", home: home, thresholdKm: km) {
                return "وصلت إلى " + TravelRule.locationLabel(stop.city, country: stop.country, among: legs) + "؟"
            }
            return "مسافر في " + (legs.count > 1 ? TravelRule.itineraryLabel(legs) : trip.city)
        }
        if isManual(session) { return "ابدأ رحلة" }
        if awayFix(session) != nil { return "خارج مدينتك؟" }
        // A missing or unusable reading must stay explainable, so «الموقع والسفر» stays whenever the phone is not plainly at home.
        // A fresh reading inside the home city has nothing to explain: the lobby stays clean (and the entry returns the moment it fails).
        if locator.state == .found, let fix = locator.fix,
           !TravelRule.isAway(home: session.activePlace, current: fix.place, thresholdKm: thresholdKm(session)) { return nil }
        return "الموقع والسفر"
    }
}

struct BahwTripSheetRoute {
    let trip: PrayerTrip
    let legs: [TravelLeg]
    let isActive: Bool
}

struct BahwTravelPill: View {
    let text: String
    let showsPlane: Bool
    let action: () -> Void
    @Environment(\.roomTheme) private var theme
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: showsPlane ? "airplane" : "location").font(.system(size: 13, weight: .semibold))
                Text(text).font(MadarTypography.caption().bold())
                Image(systemName: "chevron.backward").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.secondaryInk)
            }
            .padding(.horizontal, 18).frame(minHeight: 44)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(Capsule())
        }
        .buttonStyle(.madarPlain)
        .accessibilityIdentifier("bahw-travel-pill")
    }
}

private struct TravelButton: View {
    let title: String
    let id: String
    var primary = true
    var busy = false
    let action: () -> Void
    @Environment(\.roomTheme) private var theme
    var body: some View {
        Button(action: action) {
            Text(title).font(MadarTypography.section())
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(primary ? theme.onAccent : theme.ink)
                .background(primary ? theme.accentFill : .clear, in: .capsule)
                .glassEffect(primary ? .identity : .regular.interactive(), in: .capsule)
                .contentShape(Capsule())
        }
        .buttonStyle(.madarPlain).disabled(busy).accessibilityIdentifier(id)
    }
}

private struct TravelMethodPicker: View {
    let city: String
    @Binding var method: PrayerCalculationMethod
    @Environment(\.roomTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("طريقة حساب المواقيت في \(city)").font(MadarTypography.section())
            Text("اقترحنا طريقة البلد، وتعود مدينتك إلى طريقتها بعد الرحلة.")
                .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            Picker("الطريقة", selection: $method) {
                ForEach(PrayerCalculationMethod.allCases, id: \.self) { Text(TravelRule.methodName($0)).tag($0) }
            }
            .pickerStyle(.menu).accessibilityIdentifier("bahw-travel-method")
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: .rect(cornerRadius: 20))
    }
}

/// The one question at the start of a trip (RP7), with the local method suggested (RP4).
struct BahwTravelQuestionSheet: View {
    let session: AppSession
    let fix: TravelFix
    let homeKm: Double
    let finished: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var method: PrayerCalculationMethod
    @State private var starting = false

    init(session: AppSession, fix: TravelFix, homeKm: Double, finished: @escaping () -> Void) {
        self.session = session; self.fix = fix; self.homeKm = homeKm; self.finished = finished
        _method = State(initialValue: TravelRule.suggestedMethod(country: fix.country))
    }
    /// What a trip changes, in the user's terms; home-only habits are named only when that setting is on.
    private var effects: String {
        var parts = ["نحسب المواقيت هنا", "ونجمع مصروفك في ميزانية الرحلة"]
        if session.bool("bahw.travelFreezesHome") { parts.insert("وتتوقف عادات البيت حتى تعود", at: 1) }
        return "إن كنت مسافرًا " + parts.joined(separator: "، ") + "."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("هل أنت مسافر؟").font(MadarTypography.title()).accessibilityAddTraits(.isHeader)
                Text("أنت الآن في \(fix.city)، على بعد \(AppBahwService(session: session).digits.string(Int(homeKm.rounded()))) كم من مدينتك. " + effects)
                    .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                TravelMethodPicker(city: fix.city, method: $method).disabled(starting)
                TravelButton(title: "نعم، أنا مسافر", id: "bahw-travel-yes", busy: starting || session.tripWriteInProgress) {
                    guard !starting else { return }
                    starting = true
                    session.startTrip(city: fix.city, country: fix.country, place: fix.place, homeKm: homeKm, method: method) { succeeded in
                        starting = false
                        if succeeded { finished() }
                    }
                }
                TravelButton(title: "لا، أنا مقيم هنا", id: "bahw-travel-no", primary: false) {
                    TravelRule.decline(fix.place); finished()
                }.disabled(starting)
            }
            .padding(24)
        }
        .background(theme.background).foregroundStyle(theme.ink)
        .presentationDetents([.medium, .large])
        .madarSheetLock(saving: starting)
    }
}

/// Manual travel uses the offline city catalogue without changing the home city or asking for location.
struct BahwTravelCitySheet: View {
    let session: AppSession
    var trip: PrayerTrip? = nil
    var legs: [TravelLeg] = []
    let finished: () -> Void
    let cancel: () -> Void
    @Environment(\.roomTheme) private var theme
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var selection: CatalogCity?
    @State private var method: PrayerCalculationMethod = .ummAlQura
    @State private var saving = false

    private var savingTrip: Bool { saving || session.tripWriteInProgress }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(trip == nil ? "ابدأ رحلة" : "أضف محطة").font(MadarTypography.title()).accessibilityAddTraits(.isHeader)
                if let city = selection {
                    let name = TravelRule.locationLabel(city.name, country: city.country, among: legs)
                    Text(name).font(MadarTypography.section()).accessibilityIdentifier("bahw-travel-selected-city")
                    if trip == nil { TravelMethodPicker(city: city.name, method: $method).disabled(savingTrip) }
                    TravelButton(title: trip == nil ? "ابدأ الرحلة" : "أضف المحطة", id: "bahw-travel-city-confirm", busy: savingTrip) {
                        confirm(city)
                    }
                    TravelButton(title: "غيّر المدينة", id: "bahw-travel-city-change", primary: false, busy: savingTrip) { selection = nil }
                } else {
                    TextField("ابحث عن مدينة", text: $query).textFieldStyle(.roundedBorder)
                        .focused($searchFocused).accessibilityIdentifier("bahw-travel-city-search")
                    let results = CityCatalog.search(query).filter { city in
                        guard city.name != trip?.city || city.country != legs.last?.country else { return false }
                        // A trip never starts in the home city itself: it would pause daily money and say «مسافر» at home.
                        guard trip == nil, let place = try? ActivePlace(latitude: city.lat, longitude: city.lon, timeZoneID: city.tz) else { return true }
                        return TravelRule.isAway(home: session.activePlace, current: place, thresholdKm: 0)
                    }
                    ForEach(results) { city in
                        let name = TravelRule.locationLabel(city.name, country: city.country, among: legs)
                        Button {
                            searchFocused = false
                            method = TravelRule.suggestedMethod(country: city.country)
                            selection = city
                        } label: {
                            Text(name).font(MadarTypography.section()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.madarPlain).accessibilityIdentifier("bahw-travel-city-" + city.id)
                    }
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && results.isEmpty {
                        Text("لا توجد وجهة مطابقة في قائمة المدن.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    }
                }
                TravelButton(title: "إلغاء", id: "bahw-travel-city-cancel", primary: false, busy: savingTrip, action: cancel)
            }
            .padding(24)
        }
        .background(theme.background).foregroundStyle(theme.ink)
        .madarSheetLock(saving: savingTrip)
    }

    private func confirm(_ city: CatalogCity) {
        guard !savingTrip else { return }
        guard let place = try? ActivePlace(latitude: city.lat, longitude: city.lon, timeZoneID: city.tz) else {
            session.errorMessage = "تعذّر استخدام هذه المدينة."
            return
        }
        let km = max(0, TravelRule.distanceKm(from: session.activePlace, to: place) - TravelRule.homeRadiusKm)
        if trip != nil {
            session.continueTrip(city: city.name, country: city.country, place: place, homeKm: km) { if $0 { finished() } }
        } else {
            saving = true
            session.startTrip(city: city.name, country: city.country, place: place, homeKm: km, method: method) { succeeded in
                saving = false
                if succeeded { finished() }
            }
        }
    }
}

/// The open trip: where it goes, the next stop when the phone is elsewhere, and the way to end it.
struct BahwTripSheet: View {
    let session: AppSession
    let trip: PrayerTrip
    let legs: [TravelLeg]
    var fix: TravelFix?
    var thresholdKm: Double = 80
    let manual: Bool
    var isActive: Bool = true
    let finished: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var choosingStop = false
    @State private var detailsSnapshot: BahwTripDetailsSnapshot?
    @State private var detailsReadFailed = false
    @State private var detailsRetry = 0

    private var moneyHidden: Bool { session.bool("core.hideMoneyUntilTouch") }

    private var detailsReadKey: String {
        "\(trip.id.uuidString)-\(session.prayerRevision)-\(session.storeGeneration)-\(session.protectedDataAuthorized)-\(session.maintenanceInProgress)-\(moneyHidden)-\(detailsRetry)"
    }

    private var nextStop: TravelFix? {
        TravelRule.nextStop(fix, from: trip, country: legs.last?.country ?? "", home: session.activePlace, thresholdKm: thresholdKm)
    }
    private var backHome: Bool {
        guard let fix else { return false }
        return !TravelRule.isAway(home: session.activePlace, current: fix.place, thresholdKm: thresholdKm)
    }
    private var since: GregorianDay { GregorianDay.containing(legs.first?.start ?? trip.start, in: trip.place.timeZone) }

    var body: some View {
        Group {
            if choosingStop {
                BahwTravelCitySheet(session: session, trip: trip, legs: legs, finished: finished) { choosingStop = false }
            } else {
                tripContent
            }
        }
        .presentationDetents([.medium, .large])
        .madarSheetLock(saving: session.tripWriteInProgress)
    }

    private var tripContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(legs.count > 1 ? "رحلتك" : "رحلتك إلى \(trip.city)").font(MadarTypography.title()).accessibilityAddTraits(.isHeader)
                if !isActive {
                    Text("رحلة سابقة").font(MadarTypography.caption().bold()).foregroundStyle(theme.secondaryInk)
                        .accessibilityIdentifier("bahw-trip-history-label")
                }
                if legs.count > 1 {
                    Text(TravelRule.itineraryLabel(legs)).font(MadarTypography.section()).foregroundStyle(theme.accent)
                        .accessibilityIdentifier("bahw-trip-legs")
                }
                if session.protectedDataAuthorized, !session.maintenanceInProgress {
                    activitySection
                }
                if session.protectedDataAuthorized, !session.maintenanceInProgress,
                   let mapStops = detailsSnapshot?.mapStops, !mapStops.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("محطات مدن الرحلة المسجّلة")
                            .font(MadarTypography.section())
                            .accessibilityIdentifier("bahw-trip-map-title")
                        Map {
                            ForEach(mapStops) { stop in
                                Marker(stop.name, coordinate: stop.coordinate)
                            }
                        }
                        .frame(height: 190)
                        .clipShape(.rect(cornerRadius: 18))
                        .accessibilityIdentifier("bahw-trip-map")
                        .accessibilityLabel("محطات الرحلة: " + mapStops.map(\.name).joined(separator: "، "))
                        Text("تظهر مراكز المدن المعروفة فقط، بلا خط طريق مفترض.")
                            .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    }
                }
                HStack(spacing: 6) {
                    Text("منذ").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    MadarDateLabel(session.dateLabels(since)).foregroundStyle(theme.secondaryInk)
                }
                if !isActive, let end = trip.end {
                    HStack(spacing: 6) {
                        Text("انتهت").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                        MadarDateLabel(session.dateLabels(GregorianDay.containing(end, in: trip.place.timeZone))).foregroundStyle(theme.secondaryInk)
                    }
                }
                if isActive, let stop = nextStop {
                    let stopName = TravelRule.locationLabel(stop.city, country: stop.country, among: legs)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("أنت الآن في \(stopName)").font(MadarTypography.section())
                        Text("أضفها محطةً في رحلتك نفسها: تُحسب المواقيت هنا، وتجمع ميزانية الرحلة مصروف المدينتين.")
                            .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        TravelButton(title: "أضف \(stopName) إلى رحلتك", id: "bahw-trip-continue", busy: session.tripWriteInProgress) {
                            session.continueTrip(city: stop.city, country: stop.country, place: stop.place,
                                                 homeKm: max(0, TravelRule.distanceKm(from: session.activePlace, to: stop.place) - TravelRule.homeRadiusKm)) { if $0 { finished() } }
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.surface, in: .rect(cornerRadius: 20))
                }
                if isActive, manual {
                    TravelButton(title: "أضف محطة", id: "bahw-trip-add-city", primary: false, busy: session.tripWriteInProgress) {
                        choosingStop = true
                    }
                }
                if isActive {
                    Text("المواقيت محسوبة بطريقة \(TravelRule.methodName(PrayerCalculationMethod(rawValue: session.string("salah.tripMethod")) ?? .ummAlQura))، ويعود الحساب لمدينتك حين تنهي الرحلة.")
                        .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                TravelButton(title: backHome ? "عدتُ، أنهِ الرحلة" : "أنهِ الرحلة", id: "bahw-trip-end", busy: session.tripWriteInProgress) {
                    // Ending the trip while still far away means «I live here now»: the question does not come straight back.
                    session.endTrip(trip.id) { ended in
                        guard ended else { return }
                        if !manual {
                            if let fix, !backHome { TravelRule.decline(fix.place) } else { TravelRule.clearDecline() }
                        }
                        finished()
                    }
                }
                    TravelButton(title: "أبقِ الرحلة", id: "bahw-trip-keep", primary: false, action: finished)
                }
            }
            .padding(24)
        }
        .background(theme.background).foregroundStyle(theme.ink)
        .task(id: detailsReadKey) { await loadTripDetails() }
    }

    @ViewBuilder private var activitySection: some View {
        if let activity = detailsSnapshot?.activity {
            VStack(alignment: .leading, spacing: 8) {
                Text("نشاط الرحلة")
                    .font(MadarTypography.section())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("bahw-trip-activity")
                Text("ما سُجّل خلال مدة الرحلة")
                    .font(MadarTypography.caption())
                    .foregroundStyle(theme.secondaryInk)
                activityRow("المذكرات", count: activity.diaryEntries, one: "مدخل واحد", two: "مدخلان", few: "مداخل", many: "مدخلًا", id: "bahw-trip-activity-diary")
                activityRow("جلسات بدأت خلال المدة", count: activity.readingSessions, one: "جلسة واحدة", two: "جلستان", few: "جلسات", many: "جلسة", id: "bahw-trip-activity-reading")
                activityRow("العادات", count: activity.habitLogs, one: "تسجيل واحد", two: "تسجيلان", few: "تسجيلات", many: "تسجيلًا", id: "bahw-trip-activity-habits")
                if !moneyHidden,
                   let during = activity.moneyTransactions,
                   let linked = activity.explicitlyLinkedMoneyTransactions {
                    activityRow("المال خلال المدة", count: during, one: "حركة واحدة", two: "حركتان", few: "حركات", many: "حركة", id: "bahw-trip-activity-money-time")
                    activityRow("مرتبط صراحةً بالرحلة", count: linked, one: "حركة واحدة", two: "حركتان", few: "حركات", many: "حركة", id: "bahw-trip-activity-money-linked")
                    Text("العدّان مستقلان وقد يشملان الحركة نفسها؛ والربط الصريح يشمل ما وقع خارج المدة.")
                        .font(MadarTypography.caption())
                        .foregroundStyle(theme.secondaryInk)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 20))
        } else if detailsReadFailed {
            VStack(alignment: .leading, spacing: 8) {
                Text("تعذّر تحميل نشاط الرحلة.")
                    .font(MadarTypography.body())
                    .accessibilityIdentifier("bahw-trip-activity-error")
                Button("أعد المحاولة") { detailsRetry &+= 1 }
                    .accessibilityIdentifier("bahw-trip-activity-retry")
            }
        } else {
            ProgressView("يُقرأ نشاط الرحلة")
                .font(MadarTypography.caption())
                .accessibilityIdentifier("bahw-trip-activity-loading")
        }
    }

    private func activityRow(
        _ title: String,
        count: Int,
        one: String,
        two: String,
        few: String,
        many: String,
        id: String
    ) -> some View {
        let quantity = BahwTripActivityQuantity.label(count, one: one, two: two, few: few, many: many)
        return Text("\(title): \(quantity)")
            .font(MadarTypography.body())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    private func loadTripDetails() async {
        detailsSnapshot = nil
        detailsReadFailed = false
        guard session.protectedDataAuthorized, !session.maintenanceInProgress else { return }
        let container = session.container
        let generation = session.storeGeneration
        let revision = session.prayerRevision
        let authorized = session.protectedDataAuthorized
        let maintenance = session.maintenanceInProgress
        let includeMoney = !moneyHidden
        let selectedTripID = trip.id
        let asOf = session.prayerNow()
        let worker = Task.detached(priority: .utility) {
            try BahwTripDetailsReader.read(container: container, selectedTripID: selectedTripID, asOf: asOf, includeMoney: includeMoney)
        }
        do {
            let snapshot = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            guard session.container === container,
                  session.storeGeneration == generation,
                  session.prayerRevision == revision,
                  session.protectedDataAuthorized == authorized,
                  session.maintenanceInProgress == maintenance,
                  !session.maintenanceInProgress else { return }
            detailsSnapshot = snapshot
        } catch {
            guard !Task.isCancelled,
                  session.container === container,
                  session.storeGeneration == generation,
                  session.prayerRevision == revision,
                  session.protectedDataAuthorized,
                  !session.maintenanceInProgress else { return }
            detailsReadFailed = true
        }
    }
}

/// «الموقع والسفر» when no question is due: the city the phone last confirmed, when it last worked, why it stopped, and the action that fixes it.
struct BahwTravelStatusSheet: View {
    let session: AppSession
    let travel: BahwTravelModel
    let finished: () -> Void
    let chooseCity: () -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.openURL) private var openURL

    private var locator: TravelLocator { travel.locator }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("الموقع والسفر").font(MadarTypography.title()).accessibilityAddTraits(.isHeader)
                Text(travel.statusReason(session))
                    .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("bahw-travel-status-reason")
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("مدينتك").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                        Text(session.string("core.homeCity")).font(MadarTypography.section())
                    }
                    if let fix = locator.fix {
                        HStack(spacing: 6) {
                            Text("آخر مدينة قرأها الهاتف").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                            Text(fix.city).font(MadarTypography.section()).accessibilityIdentifier("bahw-travel-status-city")
                        }
                    }
                    if let checkedAt = locator.checkedAt {
                        HStack(spacing: 6) {
                            Text("آخر تحقق ناجح").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                            MadarDateLabel(session.dateLabels(GregorianDay.containing(checkedAt, in: session.activePlace.timeZone)))
                                .foregroundStyle(theme.secondaryInk)
                                .accessibilityIdentifier("bahw-travel-status-checked")
                        }
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface, in: .rect(cornerRadius: 20))
                if locator.state == .denied {
                    TravelButton(title: "افتح إعدادات الموقع", id: "bahw-travel-open-settings") {
                        #if canImport(UIKit)
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        #else
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") { openURL(url) }
                        #endif
                    }
                } else if locator.state == .notAsked && !locator.permitted {
                    TravelButton(title: "اسمح بقراءة موقعي", id: "bahw-travel-allow") { locator.requestPermission() }
                } else {
                    TravelButton(title: "تحقق الآن", id: "bahw-travel-check", busy: locator.state == .checking) { travel.checkNow(session) }
                }
                TravelButton(title: "اختر مدينة", id: "bahw-travel-choose", primary: false, action: chooseCity)
                TravelButton(title: "أغلق", id: "bahw-travel-status-close", primary: false, action: finished)
            }
            .padding(24)
        }
        .background(theme.background).foregroundStyle(theme.ink)
        .presentationDetents([.medium, .large])
    }
}
