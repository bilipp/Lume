import Foundation
import Synchronization

/// The id of the currently active profile, persisted in `UserDefaults`.
///
/// A small scalar flag (not structured data), so `UserDefaults` is appropriate —
/// and it must be reachable from the sync engine's background actor *without* a
/// SwiftData fetch, which is why it lives here rather than on a model. Written by
/// `ProfileManager`, read by `CloudSyncEngine` to scope content reconciliation.
nonisolated enum ActiveProfileStore {
    static let key = "profiles.activeProfileID.v1"

    /// A private active profile for the task tree that binds it, read and
    /// written in place of `UserDefaults`.
    ///
    /// Only tests bind one: Swift Testing runs suites in parallel, and a suite
    /// that switches the global profile otherwise moves it under every other
    /// suite whose reconcile or ranking reads it. Never bound in the app.
    final class Scope: Sendable {
        fileprivate let value: Mutex<UUID?>

        init(_ initial: UUID? = nil) {
            value = Mutex(initial)
        }
    }

    @TaskLocal static var scope: Scope?

    static var current: UUID? {
        get {
            if let scope {
                return scope.value.withLock { $0 }
            }
            guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
            return UUID(uuidString: raw)
        }
        set {
            if let scope {
                scope.value.withLock { $0 = newValue }
            } else if let newValue {
                UserDefaults.standard.set(newValue.uuidString, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
