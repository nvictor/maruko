import Combine
import Foundation

enum SidebarItem: Hashable, CaseIterable {
    case all, duplicates, recent, routine
    case activity, chrome

    var title: String {
        switch self {
        case .all: "All Changes"
        case .duplicates: "Duplicates"
        case .recent: "Recent"
        case .routine: "Routine"
        case .activity: "Activity"
        case .chrome: "Google Chrome"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "tray.full"
        case .duplicates: "square.on.square"
        case .recent: "clock"
        case .routine: "repeat"
        case .activity: "clock.arrow.circlepath"
        case .chrome: "puzzlepiece.extension"
        }
    }

    var isReview: Bool {
        switch self {
        case .all, .duplicates, .recent, .routine: true
        case .activity, .chrome: false
        }
    }

    func rows(in outline: ChangeOutline) -> [ChangeRow] {
        switch self {
        case .all: outline.changes
        case .duplicates: outline.duplicates
        case .recent: outline.recent
        case .routine: outline.routine
        case .activity, .chrome: []
        }
    }
}

/// Window state shared by the views and the menu bar commands.
@MainActor
final class ReviewModel: ObservableObject {
    @Published var section: SidebarItem? = .all {
        didSet { if section != oldValue { selection = [] } }
    }
    @Published var selection: Set<ChangeRow.ID> = []
    @Published var query = ""
    @Published var isSearching = false
    @Published var showsInspector = true
    @Published var confirmsApply = false

    /// Rows of the current section that match the search.
    func rows(in outline: ChangeOutline) -> [ChangeRow] {
        let rows = (section ?? .all).rows(in: outline)
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? rows : rows.filter { $0.matches(query) }
    }

    func selectedRows(in outline: ChangeOutline) -> [ChangeRow] {
        rows(in: outline).flatMap { [$0] + $0.children }.filter { selection.contains($0.id) }
    }
}
