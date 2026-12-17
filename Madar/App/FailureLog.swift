import Foundation
import os

/// Hidden problem 22: a step that must not stop the app (publishing a widget file, saving the backup folder, a book's cover) no longer
/// fails silently: the failure is written to the system log under the category it belongs to, so a support session can find it.
enum FailureLog {
    private static let logger = Logger(subsystem: "app.madar", category: "failure")
    static func note(_ what: String, _ error: Error) { logger.error("\(what, privacy: .public): \(String(describing: error), privacy: .public)") }
    @discardableResult static func attempt<T>(_ what: String, _ body: () throws -> T) -> T? {
        do { return try body() } catch { note(what, error); return nil }
    }
    @discardableResult static func attempt<T>(_ what: String, _ body: () async throws -> T) async -> T? {
        do { return try await body() } catch { note(what, error); return nil }
    }
}
