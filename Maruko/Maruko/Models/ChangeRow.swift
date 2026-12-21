import Foundation

/// One line of the review outline. Everything Maruko will do to Chrome
/// appears as a row, so nothing is applied that the user could not see.
nonisolated struct ChangeRow: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Matching bookmarks. `children` holds the copies.
        case duplicates(key: String)
        case copy(key: String, nodeID: String)
        case addition(RequiredFolder, key: String)
        case eviction(RequiredFolder, nodeID: String, movesToOther: Bool)
        /// Already in a managed folder and staying there.
        case unchanged(RequiredFolder)
        case sortRecent
        case sortOther
    }

    let id: String
    let kind: Kind
    let title: String
    var url: String?
    var detail = ""
    var children: [ChangeRow] = []

    /// How many edits accepting this row makes.
    var changeCount: Int {
        switch kind {
        case .duplicates: children.count - 1
        case .copy, .unchanged: 0
        case .addition, .eviction, .sortRecent, .sortOther: 1
        }
    }

    var isChange: Bool { changeCount > 0 }

    func matches(_ query: String) -> Bool {
        title.localizedCaseInsensitiveContains(query) || url?.localizedCaseInsensitiveContains(query) == true
    }
}

/// A `FormatPlan` arranged for review.
nonisolated struct ChangeOutline: Equatable, Sendable {
    var duplicates: [ChangeRow] = []
    /// The final contents of the folder in order, then what leaves it.
    var recent: [ChangeRow] = []
    var routine: [ChangeRow] = []
    var other: [ChangeRow] = []

    var changes: [ChangeRow] { (duplicates + recent + routine + other).filter(\.isChange) }

    init() {}

    init(plan: FormatPlan) {
        duplicates = Self.duplicateRows(plan.duplicates)
        recent = Self.folderRows(.recent, items: plan.recentItems, additions: plan.recentAdditions, evictions: plan.recentEvictions)
        if plan.recentReordered {
            recent.append(ChangeRow(id: "sort-recent", kind: .sortRecent, title: "Sort Recent", detail: "Newest first"))
        }
        routine = Self.folderRows(.routine, items: plan.routineItems, additions: plan.routineAdditions, evictions: plan.routineEvictions)
        if plan.otherBookmarksReordered {
            other = [ChangeRow(id: "sort-other", kind: .sortOther, title: "Sort Other Bookmarks", detail: "Alphabetically, top level only")]
        }
    }

    static func key(_ url: String) -> String { URLNormalizer.normalize(url) ?? url }

    private static func name(_ title: String, _ url: String) -> String { title.isEmpty ? url : title }

    private static func duplicateRows(_ removals: [DuplicateRemoval]) -> [ChangeRow] {
        var order: [String] = []
        var groups: [String: [DuplicateRemoval]] = [:]
        for removal in removals {
            let key = key(removal.url)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(removal)
        }
        return order.compactMap { key in
            guard let group = groups[key], let first = group.first, let keptID = first.keptNodeID else { return nil }
            func copy(_ id: String, path: String) -> ChangeRow {
                ChangeRow(id: "copy-\(id)", kind: .copy(key: key, nodeID: id), title: path, url: first.url)
            }
            return ChangeRow(
                id: "duplicates-\(key)",
                kind: .duplicates(key: key),
                title: name(first.title, first.url),
                url: first.url,
                children: [copy(keptID, path: first.keptFolderPath)]
                    + group.compactMap { removal in removal.nodeID.map { copy($0, path: removal.folderPath) } }
            )
        }
    }

    private static func folderRows(
        _ folder: RequiredFolder,
        items: [CuratedFolderItem],
        additions: [FolderMove],
        evictions: [FolderMove]
    ) -> [ChangeRow] {
        let added = Dictionary(additions.map { (key($0.url), $0) }, uniquingKeysWith: { first, _ in first })
        // Reasons read "Action · Why". The outline shows the action itself.
        func why(_ reason: String) -> String { reason.components(separatedBy: " · ").last ?? reason }

        let staying = items.map { item in
            let key = key(item.url)
            return ChangeRow(
                id: "\(folder.rawValue)-\(key)",
                kind: added[key] == nil ? .unchanged(folder) : .addition(folder, key: key),
                title: name(item.title, item.url),
                url: item.url,
                detail: why(item.reason)
            )
        }
        let leaving = evictions.compactMap { move in
            move.nodeID.map { id in
                ChangeRow(
                    id: "\(folder.rawValue)-leaving-\(id)",
                    kind: .eviction(folder, nodeID: id, movesToOther: move.toFolderID != nil),
                    title: name(move.title, move.url),
                    url: move.url,
                    detail: why(move.reason)
                )
            }
        }
        return staying + leaving
    }
}

nonisolated extension PlanChoices {
    func includes(_ row: ChangeRow) -> Bool {
        switch row.kind {
        case .duplicates(let key), .copy(let key, _): !skippedDuplicates.contains(key)
        case .addition(let folder, let key): skippedAdditions[folder]?.contains(key) != true
        case .eviction(_, let nodeID, _): !skippedEvictions.contains(nodeID)
        case .unchanged: false
        case .sortRecent: sortsRecent
        case .sortOther: sortsOther
        }
    }

    mutating func set(_ row: ChangeRow, included: Bool) {
        func update(_ set: inout Set<String>, _ value: String) {
            if included { set.remove(value) } else { set.insert(value) }
        }
        switch row.kind {
        case .duplicates(let key), .copy(let key, _): update(&skippedDuplicates, key)
        case .addition(let folder, let key): update(&skippedAdditions[folder, default: []], key)
        case .eviction(_, let nodeID, _): update(&skippedEvictions, nodeID)
        case .unchanged: break
        case .sortRecent: sortsRecent = included
        case .sortOther: sortsOther = included
        }
    }

    /// The copy of a duplicate group that stays.
    func keeper(of group: ChangeRow) -> ChangeRow? {
        guard case .duplicates(let key) = group.kind else { return nil }
        let picked = group.children.first { $0.kind == .copy(key: key, nodeID: keepers[key] ?? "") }
        return picked ?? group.children.first
    }

    func count(in rows: [ChangeRow]) -> Int {
        rows.reduce(0) { $0 + (includes($1) ? $1.changeCount : 0) }
    }
}
