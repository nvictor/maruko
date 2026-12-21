import Foundation

/// One finished cleanup, shown under Activity.
nonisolated struct ActivityEntry: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let date: Date
    let removed: Int
    let created: Int
    let moved: Int
    let failures: Int
    /// The tree as it was before the cleanup. Old snapshots get pruned.
    let snapshot: URL?

    var hasSnapshot: Bool {
        snapshot.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }
}
