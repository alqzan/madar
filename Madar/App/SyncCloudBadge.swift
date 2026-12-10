import CloudKit
import CoreData
import MadarDesign
import Observation
import SwiftUI

/// What the cloud picture at the top of the app shows (owner, 10 Dec 2026: «ابي بالتطبيق يصير فوق صورة سحابة توضح حالة المزامنة»).
/// Hidden while iCloud sync is off or the build has no iCloud, so a local-only user never sees an unused icon.
@MainActor @Observable final class SyncCloudModel {
    enum State: Equatable { case hidden, synced, syncing, problem(String) }
    private(set) var state: State = .hidden
    private(set) var lastSyncedAt: Date?
    private var running: Set<UUID> = []
    private var failure: String?
    private var accountProblem: String?
    private var enabled = false
    #if DEBUG
    /// `MADAR_SYNC_BADGE_PREVIEW=synced|syncing|problem` shows the picture in a local build for screenshots and UI checks.
    init() {
        switch ProcessInfo.processInfo.environment["MADAR_SYNC_BADGE_PREVIEW"] {
        case "synced": enabled = true; lastSyncedAt = Date().addingTimeInterval(-180); state = .synced
        case "syncing": enabled = true; running = [UUID()]; state = .syncing
        case "problem": enabled = true; failure = "مساحة iCloud ممتلئة، بياناتك محفوظة على هذا الجهاز"; state = .problem(failure!)
        default: break
        }
    }
    #endif

    /// Feeds one CloudKit mirroring event (start or end) into the picture.
    func record(id: UUID, finished: Bool, succeeded: Bool, date: Date?, errorDomain: String, errorCode: Int) {
        if !finished { running.insert(id) } else {
            running.remove(id)
            if succeeded { failure = nil; lastSyncedAt = date ?? Date() }
            else if errorDomain == CKErrorDomain, errorCode == CKError.Code.quotaExceeded.rawValue { failure = "مساحة iCloud ممتلئة، بياناتك محفوظة على هذا الجهاز" }
            else if errorDomain == CKErrorDomain, errorCode == CKError.Code.notAuthenticated.rawValue { failure = "سجّل الدخول إلى iCloud لتكتمل المزامنة" }
            else if errorDomain == CKErrorDomain, [CKError.Code.networkUnavailable, .networkFailure].map(\.rawValue).contains(errorCode) { failure = "لا يوجد اتصال، ستكتمل المزامنة عند عودته" }
            else { failure = "لم تكتمل المزامنة، سنحاول مرة أخرى" }
        }
        recompute()
    }
    func update(enabled: Bool, availability: SyncUIAvailability?, lastSyncedAt saved: Date?) {
        self.enabled = enabled
        if let saved, lastSyncedAt == nil || saved > lastSyncedAt! { lastSyncedAt = saved }
        switch availability {
        case .noAccount?: accountProblem = "سجّل الدخول إلى iCloud لتعمل المزامنة"
        case .restricted?: accountProblem = "iCloud مقيّد على هذا الجهاز"
        case .quotaFull?: accountProblem = "مساحة iCloud ممتلئة، بياناتك محفوظة على هذا الجهاز"
        default: accountProblem = nil
        }
        recompute()
    }
    private func recompute() {
        guard enabled else { state = .hidden; return }
        if let accountProblem { state = .problem(accountProblem) }
        else if !running.isEmpty { state = .syncing }
        else if let failure { state = .problem(failure) }
        else { state = .synced }
    }
}

/// The small cloud on top of every screen: synced, syncing (turning arrows) or a problem; a tap says it in words.
struct SyncCloudBadge: View {
    let model: SyncCloudModel
    var glass = false
    @Environment(\.roomTheme) private var theme
    @State private var open = false
    var body: some View {
        if model.state != .hidden {
            Button { open = true } label: {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.rotate, isActive: model.state == .syncing)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .modifier(CloudGlass(on: glass))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sync-cloud-badge")
            .popover(isPresented: $open) {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(title).font(MadarTypography.section())
                    if let detail { Text(detail).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk) }
                }
                .multilineTextAlignment(.trailing).padding(16).frame(minWidth: 220, alignment: .trailing)
                .presentationCompactAdaptation(.popover)
            }
            .transition(.opacity)
        }
    }
    private var symbol: String {
        switch model.state {
        case .hidden, .synced: "checkmark.icloud"
        case .syncing: "arrow.triangle.2.circlepath.icloud"
        case .problem: "exclamationmark.icloud"
        }
    }
    private var tint: Color {
        switch model.state {
        case .problem: theme.color("late")
        case .syncing: theme.accent
        default: theme.secondaryInk
        }
    }
    private var title: String {
        switch model.state {
        case .hidden: ""
        case .synced: "كل شيء متزامن مع iCloud"
        case .syncing: "تتم المزامنة الآن"
        case .problem(let message): message
        }
    }
    private var detail: String? {
        guard let at = model.lastSyncedAt else { return model.state == .synced ? "في انتظار أول تغيير" : nil }
        let text = at.formatted(.relative(presentation: .named, unitsStyle: .wide).locale(Locale(identifier: "ar")))
        return "آخر مزامنة \(text)"
    }
}

private struct CloudGlass: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.glassEffect(.regular.interactive(), in: .circle) } else { content } }
}
