import Foundation
#if os(iOS)
import ActivityKit
#endif

/// Starts and ends the user's own Quran-session Live Activity. Failure to start (Live Activities off, too many) is not an error for the session.
#if os(iOS)
@MainActor enum QuranSessionActivity {
    static func begin(title: String, numerals: String?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, Activity<QuranSessionActivityAttributes>.activities.isEmpty else { return }
        let attributes = QuranSessionActivityAttributes(startedAt: .now, numerals: numerals)
        let content = ActivityContent(state: QuranSessionActivityAttributes.ContentState(stepTitle: title), staleDate: Date().addingTimeInterval(3 * 3600))
        _ = try? Activity.request(attributes: attributes, content: content, pushType: nil, style: .standard)
    }
    static func end() { Task { await endAll() } }
    nonisolated private static func endAll() async {
        for activity in Activity<QuranSessionActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
#else
@MainActor enum QuranSessionActivity {
    static func begin(title: String, numerals: String?) {}
    static func end() {}
}
#endif
