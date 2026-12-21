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

    /// Duplicates whose title or URL contains `query` (case-insensitive).
    /// An empty or whitespace-only query matches everything.
    func duplicates(matching query: String) -> [DuplicateRemoval] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return duplicates }
        return duplicates.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.url.localizedCaseInsensitiveContains(query)
        }
    }

    func recentAdditions(matching query: String) -> [FolderMove] { Self.filter(recentAdditions, matching: query) }
    func recentEvictions(matching query: String) -> [FolderMove] { Self.filter(recentEvictions, matching: query) }
    func recentItems(matching query: String) -> [CuratedFolderItem] { Self.filter(recentItems, matching: query) }

    func routineItems(matching query: String) -> [CuratedFolderItem] { Self.filter(routineItems, matching: query) }
    func routineEvictions(matching query: String) -> [FolderMove] { Self.filter(routineEvictions, matching: query) }

    private static func filter(_ moves: [FolderMove], matching query: String) -> [FolderMove] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return moves }
        return moves.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query)
        }
    }

    private static func filter(_ items: [CuratedFolderItem], matching query: String) -> [CuratedFolderItem] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query)
        }
    }

    /// Human-readable description of what applying this plan will do, for
    /// the apply confirmation dialog. Omits clauses that made no change.
    var confirmationSummary: String {
        var clauses: [String] = []
        if !duplicates.isEmpty { clauses.append("removes \(duplicates.count) duplicates") }
        if !recentAdditions.isEmpty || !recentEvictions.isEmpty {
            clauses.append("updates Recent (\(recentAdditions.count) added, \(recentEvictions.count) moved out)")
        } else if recentReordered {
            clauses.append("sorts Recent")
        }
        if !routineAdditions.isEmpty || !routineEvictions.isEmpty {
            clauses.append("updates Routine (\(routineAdditions.count) added, \(routineEvictions.count) moved out)")
        }
        if otherBookmarksReordered { clauses.append("sorts Other Bookmarks alphabetically") }
        let joined = clauses.isEmpty ? "makes no changes" : clauses.joined(separator: ", ")
        let sentence = joined.prefix(1).uppercased() + joined.dropFirst() + "."
        return "\(sentence) The extension applies the changes while Chrome runs, so sync picks them up like ordinary edits. A snapshot of the current tree is saved first. Undo is not available for extension formatting yet."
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

    /// Removes URL nodes whose normalized URL already appeared earlier in a
    /// depth-first walk of the roots (bookmark bar first). Folders are never
    /// removed, even when emptied.
    static func removeDuplicates(in roots: [BookmarkNode], excluding managed: [BookmarkNode] = []) -> [DuplicateRemoval] {
        var keptPathsByURL: [String: String] = [:]
        var removals: [DuplicateRemoval] = []

        func walk(_ folder: BookmarkNode, path: String) {
            let protected = managed.contains { $0 === folder }
            folder.children.removeAll { child in
                guard !protected, child.kind == .url else { return false }
                let key = child.normalizedURL ?? child.url ?? ""
                guard !key.isEmpty else { return false }

                if let keptPath = keptPathsByURL[key] {
                    removals.append(
                        DuplicateRemoval(
                            title: child.title,
                            url: child.url ?? "",
                            folderPath: path,
                            keptFolderPath: keptPath,
                            nodeID: child.raw["id"] as? String
                        )
                    )
                    return true
                }
                keptPathsByURL[key] = path
                return false
            }

            for child in folder.children where child.kind == .folder {
                walk(child, path: "\(path) / \(child.title)")
            }
        }

        for root in roots {
            walk(root, path: root.title)
        }
        return removals
    }

    static func curateTree(
        trees: [(rootKey: String, node: BookmarkNode)],
        recentVisits: [String: RecentVisit] = [:],
        options: FormatOptions = .default,
        now: Date = Date(),
        calendar: Calendar = .current,
        historyComplete: Bool = true
    ) -> FormatPlan {
        // Give direct bar bookmarks priority even if Chrome sends Other first.
        let bars = trees.filter { $0.rootKey == "bookmark_bar" }.map(\.node)
        let roots = bars + trees.filter { $0.rootKey != "bookmark_bar" }.map(\.node)
        let onBar = Set(bars.flatMap { $0.children.compactMap(\.normalizedURL) })
        let recent = findNamedFolder("Recent", in: trees)
        let routine = findNamedFolder("Routine", in: trees)
        let managed = [recent, routine].compactMap { $0 }
        let duplicates = options.removeDuplicates ? removeDuplicates(in: roots, excluding: managed) : []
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
            for key in keys {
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
            if target === recent {
                let final = ordered + remaining.filter { $0.normalizedURL == nil }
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
        other.children.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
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
