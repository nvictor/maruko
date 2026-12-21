import Foundation

struct DuplicateRemoval: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let url: String
    let folderPath: String
    let keptFolderPath: String
    /// The node's own id (`raw["id"]`). String in both the Bookmarks file
    /// and the chrome.bookmarks API, so the extension can target the node.
    var nodeID: String?
    /// The copy that stays, so the review can offer to keep another one.
    var keptNodeID: String?
}

struct FolderMove: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let url: String
    let reason: String
    /// See `DuplicateRemoval.nodeID`.
    var nodeID: String?
    /// The destination folder's own id.
    var toFolderID: String?
}

/// A bookmark's final position in a managed folder, in the order it will be applied.
struct CuratedFolderItem: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let url: String
    let reason: String
    var nodeID: String?
}

/// A bookmark's recent-history footprint: when it was last opened and how
/// many times Chrome has recorded it being visited. Keyed by normalized URL
/// in the `[String: RecentVisit]` maps `BookmarkTreeFormatter` consumes.
nonisolated struct RecentVisit: Sendable, Equatable {
    let lastVisitedAt: Date
    let visitCount: Int
    var activeDays: Set<Date> = []
}

struct FormatPlan: Sendable {
    let duplicates: [DuplicateRemoval]

    let recentAdditions: [FolderMove]
    let recentEvictions: [FolderMove]
    /// Final URL contents of "Recent", in the order that will be applied.
    let recentItems: [CuratedFolderItem]
    let recentReordered: Bool

    /// "Other Bookmarks"' own direct children were sorted alphabetically.
    let otherBookmarksReordered: Bool

    let totalBookmarks: Int
    let totalFolders: Int

    var routineAdditions: [FolderMove] = []
    var routineEvictions: [FolderMove] = []
    var routineItems: [CuratedFolderItem] = []
    var warning: String?

    var isEmpty: Bool {
        routineAdditions.isEmpty && routineEvictions.isEmpty &&
            duplicates.isEmpty
            && recentAdditions.isEmpty && recentEvictions.isEmpty && !recentReordered
            && !otherBookmarksReordered
    }
}

/// Folders Maruko manages. Must already exist somewhere in the user's
/// Chrome bookmarks, found by exact (case-insensitive) title. Maruko never
/// creates them.
nonisolated enum RequiredFolder: String, CaseIterable, Sendable {
    case recent = "Recent"
    case routine = "Routine"
}

nonisolated enum BookmarkTreeFormatter {
    /// The first folder matching `name` exactly (trimmed, case-insensitive),
    /// found via depth-first search across the given roots in a fixed order
    /// (bookmark bar, other, synced, then any remaining roots as
    /// encountered). If more than one match exists anywhere in the tree,
    /// only the first is used.
    static func findNamedFolder(_ name: String, in trees: [(rootKey: String, node: BookmarkNode)]) -> BookmarkNode? {
        let priority = ["bookmark_bar", "other", "synced"]
        let ordered = priority.compactMap { key in trees.first { $0.rootKey == key } }
            + trees.filter { tree in !priority.contains(tree.rootKey) }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        func isMatch(_ node: BookmarkNode) -> Bool {
            node.kind == .folder
                && node.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmedName) == .orderedSame
        }
        func dfs(_ node: BookmarkNode) -> BookmarkNode? {
            if isMatch(node) { return node }
            for child in node.children where child.kind == .folder {
                if let found = dfs(child) { return found }
            }
            return nil
        }
        for tree in ordered {
            if let found = dfs(tree.node) { return found }
        }
        return nil
    }

    /// Required folders not found anywhere in the tree. Callers must check
    /// this is empty before calling `curateTree`.
    static func missingRequiredFolders(in trees: [(rootKey: String, node: BookmarkNode)]) -> Set<RequiredFolder> {
        var missing: Set<RequiredFolder> = []
        for folder in RequiredFolder.allCases where findNamedFolder(folder.rawValue, in: trees) == nil {
            missing.insert(folder)
        }
        return missing
    }

    /// Removes URL nodes that share a normalized URL, keeping one copy: the
    /// one picked in `choices`, else the first in a depth-first walk of the
    /// roots (bookmark bar first). Folders are never removed, even when
    /// emptied.
    static func removeDuplicates(
        in roots: [BookmarkNode],
        excluding managed: [BookmarkNode] = [],
        choices: PlanChoices = PlanChoices()
    ) -> [DuplicateRemoval] {
        func key(_ node: BookmarkNode) -> String? {
            guard node.kind == .url else { return nil }
            let key = node.normalizedURL ?? node.url ?? ""
            return key.isEmpty || choices.skippedDuplicates.contains(key) ? nil : key
        }
        func walk(_ folder: BookmarkNode, path: String, visit: (BookmarkNode, String) -> Void) {
            if !managed.contains(where: { $0 === folder }) { visit(folder, path) }
            for child in folder.children where child.kind == .folder {
                walk(child, path: "\(path) / \(child.title)", visit: visit)
            }
        }

        // A stale pick matches nothing, so the first copy stays.
        var kept: [String: (node: BookmarkNode, path: String)] = [:]
        for root in roots {
            walk(root, path: root.title) { folder, path in
                for child in folder.children {
                    guard let key = key(child) else { continue }
                    let isPick = choices.keepers[key].map { $0 == child.raw["id"] as? String } ?? false
                    if kept[key] == nil || isPick { kept[key] = (child, path) }
                }
            }
        }

        var removals: [DuplicateRemoval] = []
        for root in roots {
            walk(root, path: root.title) { folder, path in
                folder.children.removeAll { child in
                    guard let key = key(child), let keeper = kept[key], keeper.node !== child else { return false }
                    removals.append(
                        DuplicateRemoval(
                            title: child.title,
                            url: child.url ?? "",
                            folderPath: path,
                            keptFolderPath: keeper.path,
                            nodeID: child.raw["id"] as? String,
                            keptNodeID: keeper.node.raw["id"] as? String
                        )
                    )
                    return true
                }
            }
        }
        return removals
    }

    static func curateTree(
        trees: [(rootKey: String, node: BookmarkNode)],
        recentVisits: [String: RecentVisit] = [:],
        options: FormatOptions = .default,
        now: Date = Date(),
        calendar: Calendar = .current,
        historyComplete: Bool = true,
        choices: PlanChoices = PlanChoices()
    ) -> FormatPlan {
        // Give direct bar bookmarks priority even if Chrome sends Other first.
        let bars = trees.filter { $0.rootKey == "bookmark_bar" }.map(\.node)
        let roots = bars + trees.filter { $0.rootKey != "bookmark_bar" }.map(\.node)
        let onBar = Set(bars.flatMap { $0.children.compactMap(\.normalizedURL) })
        let recent = findNamedFolder("Recent", in: trees)
        let routine = findNamedFolder("Routine", in: trees)
        let managed = [recent, routine].compactMap { $0 }
        let duplicates = options.removeDuplicates ? removeDuplicates(in: roots, excluding: managed, choices: choices) : []
        let other = trees.first { $0.rootKey == "other" }?.node
        var originals: [String: BookmarkNode] = [:]
        var sources: [String: BookmarkNode] = [:]
        var bookmarks = 0
        var folders = -roots.count
        func collect(_ folder: BookmarkNode) {
            folders += 1
            for child in folder.children {
                if child.kind == .folder { collect(child); continue }
                bookmarks += 1
                guard let key = child.normalizedURL else { continue }
                if folder !== recent && folder !== routine {
                    originals[key] = originals[key] ?? child
                }
                sources[key] = sources[key] ?? child
            }
        }
        roots.forEach(collect)
        sources.merge(originals) { _, original in original }
        var plan = FormatPlan(duplicates: duplicates, recentAdditions: [], recentEvictions: [],
                              recentItems: [], recentReordered: false, otherBookmarksReordered: false,
                              totalBookmarks: bookmarks, totalFolders: folders)
        guard let recent, let routine else { return plan }
        guard historyComplete, let other, other !== recent, other !== routine else {
            plan.warning = historyComplete
                ? "Other Bookmarks is unavailable. Recent and Routine were left unchanged."
                : "History is incomplete. Recent and Routine were left unchanged. Reload Maruko Companion in Chrome and resend."
            return plan
        }

        let cutoff = now.addingTimeInterval(-Double(FormatOptions.recencyWindowDays) * 86400)
        let visits = recentVisits.filter { key, visit in
            !onBar.contains(key) && sources[key] != nil && visit.lastVisitedAt >= cutoff
        }
        let latest = visits.sorted {
            if $0.value.lastVisitedAt != $1.value.lastVisitedAt { return $0.value.lastVisitedAt > $1.value.lastVisitedAt }
            return $0.key < $1.key
        }.prefix(FormatOptions.maxRecentItems).map(\.key)
        let previous = routine.children.compactMap(\.normalizedURL)
        let members = Set(previous)
        let habits = visits.map { key, visit in
            Routine(key: key, visit: visit, existing: members.contains(key), now: now, calendar: calendar)
        }
        let selected = Routine.select(habits, previous: previous)
        let metrics = Dictionary(uniqueKeysWithValues: habits.map { ($0.key, $0) })

        // Both passes share the unmanaged inventory. When two legacy copies
        // leave together, the first becomes the original before the second goes.
        func apply(_ target: BookmarkNode, keys: [String]) -> FolderChanges {
            var changes = FolderChanges()
            let wanted = Set(keys)
            var retained: [String: BookmarkNode] = [:]
            var remaining: [BookmarkNode] = []
            for node in target.children {
                guard let key = node.normalizedURL else { remaining.append(node); continue }
                if let id = node.raw["id"] as? String, choices.skippedEvictions.contains(id) {
                    remaining.append(node)
                    continue
                }
                if wanted.contains(key), retained[key] == nil {
                    retained[key] = node
                    remaining.append(node)
                    continue
                }
                let reason: String
                if wanted.contains(key) {
                    reason = "Duplicate in \(target.title)"
                } else if onBar.contains(key) {
                    reason = "Already on the bookmarks bar"
                } else if visits[key] == nil {
                    reason = "No visits in the last \(FormatOptions.recencyWindowDays) days"
                } else {
                    reason = (target === routine ? metrics[key]?.exclusion : nil) ?? "Ranked outside the top 20"
                }
                let rescue = originals[key] == nil && retained[key] == nil
                if rescue {
                    other.children.append(node)
                    originals[key] = node
                } else {
                    bookmarks -= 1
                }
                let action = rescue ? "Move from \(target.title) to Other Bookmarks" : "Remove copy from \(target.title)"
                changes.evictions.append(FolderMove(title: node.title, url: node.url!, reason: "\(action) · \(reason)",
                    nodeID: node.raw["id"] as? String, toFolderID: rescue ? other.raw["id"] as? String : nil))
            }
            var ordered: [BookmarkNode] = []
            let skipped = choices.skippedAdditions[target === recent ? .recent : .routine] ?? []
            for key in keys where retained[key] != nil || !skipped.contains(key) {
                let source = sources[key]!
                let reason = target === routine ? metrics[key]!.reason
                    : "Last opened \(visits[key]!.lastVisitedAt.formatted(date: .abbreviated, time: .shortened))"
                let node: BookmarkNode
                if let existing = retained[key] {
                    node = existing
                } else {
                    // Chrome assigns the new ID at creation time.
                    node = BookmarkNode(raw: ["type": "url", "name": source.title, "url": source.url!])!
                    bookmarks += 1
                    changes.additions.append(FolderMove(title: node.title, url: node.url!, reason: reason,
                                                       toFolderID: target.raw["id"] as? String))
                    remaining.append(node)
                }
                ordered.append(node)
                let action = retained[key] == nil ? "Add copy to" : "Keep in"
                changes.items.append(CuratedFolderItem(title: node.title, url: node.url!,
                    reason: "\(action) \(target.title) · \(reason)", nodeID: node.raw["id"] as? String))
            }
            if target === recent, choices.sortsRecent {
                let placed = Set(ordered.map(ObjectIdentifier.init))
                let final = ordered + remaining.filter { !placed.contains(ObjectIdentifier($0)) }
                changes.reordered = final.map(ObjectIdentifier.init) != remaining.map(ObjectIdentifier.init)
                target.children = final
            } else {
                target.children = remaining
            }
            return changes
        }

        let fresh = apply(recent, keys: latest)
        let familiar = apply(routine, keys: selected)
        let before = other.children.map(\.title)
        if choices.sortsOther { other.children.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        return FormatPlan(duplicates: duplicates, recentAdditions: fresh.additions, recentEvictions: fresh.evictions,
            recentItems: fresh.items, recentReordered: fresh.reordered,
            otherBookmarksReordered: before != other.children.map(\.title), totalBookmarks: bookmarks,
            totalFolders: folders, routineAdditions: familiar.additions, routineEvictions: familiar.evictions,
            routineItems: familiar.items)
    }

    private struct FolderChanges {
        var additions: [FolderMove] = []
        var evictions: [FolderMove] = []
        var items: [CuratedFolderItem] = []
        var reordered = false
    }
}
