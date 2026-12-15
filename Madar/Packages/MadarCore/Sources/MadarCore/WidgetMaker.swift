import Foundation

/// X3's stored style uses the existing WidgetConfig.styleJSON. WidgetKit still chooses the actual family.
public struct WidgetMakerStyle: Codable, Equatable, Hashable, Sendable {
    public var family = "manuscript"
    public var font = "naskh"
    public var numerals = "hindi"
    public var density = "regular"
    public var color = "gold"
    public var showArt = true
    public var smartBundle = true
    public var hideWhenEmpty = false
    public var hideMoney = true
    public var iftarCountdown = true
    public var interactive = true
    /// Preview surface and placement in the lobby; this never installs or resizes a system widget.
    public var surface = "home"
    public init() {}
    public var isValid: Bool {
        ["manuscript", "glass", "ink"].contains(family) && ["naskh", "modern"].contains(font)
        && ["hindi", "western"].contains(numerals) && ["compact", "regular", "airy"].contains(density)
        && ["gold", "green", "blue", "clay", "plum", "sepia", "ink"].contains(color)
        && ["home", "lock", "lobby", "standby"].contains(surface)
    }
    public static func capacity(for family: String) -> Int {
        switch family { case "small": 2; case "medium": 3; case "large": 5; case "extraLargePortrait": 7; case "accessoryRectangular": 2; default: 1 }
    }
    public static let familyIDs = ["small", "medium", "large", "extraLargePortrait", "accessoryCircular", "accessoryRectangular", "accessoryInline"]
    public static let itemIDs = ["prayerNext", "habitsToday", "moneyNow", "ramadan", "year", "upcoming", "quranCoverage", "quranReview", "book", "hadith", "diaryLine", "hijriClock"]
    public static let familyScopeMarker = "*"

    public static func familyScopedItem(_ familyID: String, _ item: String) -> String {
        "family:\(familyID):\(item)"
    }

    public static func familyScope(_ value: String) -> (familyID: String, item: String)? {
        let parts = value.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "family" else { return nil }
        return (String(parts[1]), String(parts[2]))
    }

    public static func habitItem(id: UUID, step: Int? = nil) -> String {
        step.map { "habit:\(id.uuidString):\($0)" } ?? "habit:\(id.uuidString)"
    }

    public static func habitSelection(_ value: String) -> (id: UUID, step: Int?)? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, parts[0] == "habit",
              let id = UUID(uuidString: String(parts[1])) else { return nil }
        guard parts.count == 3 else { return (id, nil) }
        guard let step = Int(parts[2]), (1...100_000).contains(step) else { return nil }
        return (id, step)
    }

    /// Legacy item IDs are shared by every system family. A scope marker, including an empty scope,
    /// lets the app override that shared list for one family without changing the persisted model.
    public static func validItems(_ values: [String]) -> Bool {
        let maximum = 20 * (familyIDs.count + 1) + familyIDs.count
        guard !values.isEmpty, values.count <= maximum, Set(values).count == values.count else { return false }
        var unscoped: [String] = []
        var scoped: [String: [String]] = [:]
        var markers = Set<String>()
        for value in values {
            guard let scope = familyScope(value) else {
                guard validBaseItem(value) else { return false }
                unscoped.append(value)
                continue
            }
            guard familyIDs.contains(scope.familyID) else { return false }
            if scope.item == familyScopeMarker {
                guard markers.insert(scope.familyID).inserted else { return false }
            } else {
                guard validBaseItem(scope.item) else { return false }
                scoped[scope.familyID, default: []].append(scope.item)
            }
        }
        guard unscoped.count <= 20, Set(unscoped.map(itemIdentity)).count == unscoped.count,
              !unscoped.isEmpty || scoped.values.contains(where: { !$0.isEmpty }) else { return false }
        for familyID in Set(scoped.keys).union(markers) {
            let items = scoped[familyID, default: []]
            guard markers.contains(familyID), items.count <= 20, Set(items.map(itemIdentity)).count == items.count else { return false }
        }
        return true
    }

    public static func validItem(_ value: String) -> Bool {
        if let scope = familyScope(value) {
            return familyIDs.contains(scope.familyID)
                && (scope.item == familyScopeMarker || validBaseItem(scope.item))
        }
        return validBaseItem(value)
    }

    private static func validBaseItem(_ value: String) -> Bool {
        if itemIDs.contains(value) { return true }
        if value.hasPrefix("memory:") {
            return (try? GregorianDay(String(value.dropFirst("memory:".count)))) != nil
        }
        if habitSelection(value) != nil { return true }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 2 && ["habit", "day"].contains(String(parts[0])) && UUID(uuidString: String(parts[1])) != nil
    }

    private static func itemIdentity(_ value: String) -> String {
        habitSelection(value).map { "habit:" + $0.id.uuidString } ?? value
    }
}
