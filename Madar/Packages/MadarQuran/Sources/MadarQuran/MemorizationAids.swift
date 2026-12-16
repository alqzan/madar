import Foundation

/// Owner, 17 Dec 2026: the repeat counter with a lock. A passage is recited looking at the page («نظرًا») until the user moves to
/// «غيبًا»; three recitations by heart in a row without a mistake unlock it. The user can always unlock by hand.
/// Pure value type: the app keeps one per passage on the device.
public struct RepeatLockState: Codable, Equatable, Sendable {
    public enum Stage: String, Codable, Sendable { case sight, heart }
    public static let cleanRecitationsToUnlock = 3
    public private(set) var stage: Stage
    public private(set) var sightCount: Int
    public private(set) var cleanHeartStreak: Int
    public private(set) var unlocked: Bool
    public private(set) var unlockedByHand: Bool
    public init() { stage = .sight; sightCount = 0; cleanHeartStreak = 0; unlocked = false; unlockedByHand = false }

    public var remainingToUnlock: Int { unlocked ? 0 : max(0, Self.cleanRecitationsToUnlock - cleanHeartStreak) }

    /// One recitation. While looking, only the counter moves; by heart, a mistake zeroes the streak.
    public mutating func recite(mistake: Bool = false) {
        guard !unlocked else { return }
        switch stage {
        case .sight: sightCount += 1
        case .heart:
            if mistake { cleanHeartStreak = 0 }
            else { cleanHeartStreak += 1; if cleanHeartStreak >= Self.cleanRecitationsToUnlock { unlocked = true } }
        }
    }
    public mutating func startHeart() { if !unlocked { stage = .heart; cleanHeartStreak = 0 } }
    public mutating func backToSight() { if !unlocked { stage = .sight; cleanHeartStreak = 0 } }
    public mutating func unlockByHand() { unlocked = true; unlockedByHand = true }
    public mutating func reset() { self = Self() }
}

/// Similar verses («المتشابهات»). The data is a swappable JSON file (`mutashabihat.json`), because the licence of the QUL data set is
/// not settled: replacing the file needs no code change. The bundled file is a small seed.
public struct MutashabihatGroup: Codable, Equatable, Sendable, Identifiable {
    public struct Ref: Codable, Equatable, Hashable, Sendable { public var surah: Int; public var ayah: Int
        public init(surah: Int, ayah: Int) { self.surah = surah; self.ayah = ayah } }
    public var id: String
    public var refs: [Ref]
    public init(id: String, refs: [Ref]) { self.id = id; self.refs = refs }
}

public struct MutashabihatCatalog: Equatable, Sendable {
    public let groups: [MutashabihatGroup]
    public init(groups: [MutashabihatGroup]) { self.groups = groups.filter { $0.refs.count >= 2 } }
    public static func decode(_ data: Data) throws -> MutashabihatCatalog {
        struct File: Codable { var groups: [MutashabihatGroup] }
        return .init(groups: try JSONDecoder().decode(File.self, from: data).groups)
    }
    public static func bundled() -> MutashabihatCatalog {
        guard let url = Bundle.module.url(forResource: "mutashabihat", withExtension: "json"), let data = try? Data(contentsOf: url),
              let catalog = try? decode(data) else { return .init(groups: []) }
        return catalog
    }
    /// «أكمل الآية»: show the verse that opens one member of a group; the answer is the member's continuation. A deterministic
    /// pick from `seed` keeps tests exact. Returns the group, the asked reference and the other members the user must tell apart.
    public func question(seed: Int) -> (group: MutashabihatGroup, asked: MutashabihatGroup.Ref, others: [MutashabihatGroup.Ref])? {
        guard !groups.isEmpty else { return nil }
        let group = groups[abs(seed) % groups.count]
        let asked = group.refs[(abs(seed) / groups.count) % group.refs.count]
        return (group, asked, group.refs.filter { $0 != asked })
    }
}

/// The minor review: the most recent `limit` pages the user finished memorizing, newest first, from page → completion day.
public enum MinorReview {
    public static let pageLimit = 20
    public static func pages(completedOn: [Int: Date], limit: Int = pageLimit) -> [Int] {
        completedOn.sorted { $0.value == $1.value ? $0.key > $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
    }
}
