import Foundation

/// What the user changed while reviewing a plan. The default value accepts
/// every proposed change.
nonisolated struct PlanChoices: Equatable, Sendable {
    /// Normalized URLs whose copies all stay.
    var skippedDuplicates: Set<String> = []
    /// Normalized URL to the node ID of the copy to keep.
    var keepers: [String: String] = [:]
    /// Normalized URLs not to copy into a managed folder.
    var skippedAdditions: [RequiredFolder: Set<String>] = [:]
    /// Node IDs that stay in their managed folder.
    var skippedEvictions: Set<String> = []
    var sortsRecent = true
    var sortsOther = true
}
