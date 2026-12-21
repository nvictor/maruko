import Foundation

/// The edit list the extension applies via chrome.bookmarks, in order:
/// deletes, retitles, moves, reorders, then indexed creates. `orderedChildIds` is
/// the complete desired child order of a folder *after* deletes and moves.
nonisolated struct BookmarkOps: Codable, Equatable, Sendable {
    struct Create: Codable, Equatable, Sendable {
        let parentId: String
        let index: Int
        let title: String
        let url: String
    }

    var creates: [Create] = []

    struct Retitle: Codable, Equatable, Sendable {
        let id: String
        let title: String
    }

    struct Move: Codable, Equatable, Sendable {
        let id: String
        let toFolderId: String
    }

    struct Reorder: Codable, Equatable, Sendable {
        let folderId: String
        let orderedChildIds: [String]
    }

    var deletes: [String] = []
    var retitles: [Retitle] = []
    var moves: [Move] = []
    var reorders: [Reorder] = []

    var isEmpty: Bool {
        creates.isEmpty && deletes.isEmpty && retitles.isEmpty && moves.isEmpty && reorders.isEmpty
    }
}

extension BookmarkOps {
    func excludingRetitles(withNodeIDs excludedNodeIDs: Set<String>) -> BookmarkOps {
        guard !excludedNodeIDs.isEmpty else { return self }
        var copy = self
        copy.retitles.removeAll { excludedNodeIDs.contains($0.id) }
        return copy
    }
}

nonisolated enum ChromeOpListBuilder {
    static func makeOps(
        originalChildOrders: [String: [String]],
        formattedTrees: [ChromeBookmarkTreeAdapter.RootedTree],
        plan: FormatPlan
    ) -> BookmarkOps {
        var ops = BookmarkOps()
        ops.deletes = plan.duplicates.compactMap(\.nodeID)
        let evictions = plan.recentEvictions + plan.routineEvictions
        ops.deletes += evictions.filter { $0.toFolderID == nil }.compactMap(\.nodeID)
        ops.moves = evictions.compactMap { move in
            guard let id = move.nodeID, let toFolderId = move.toFolderID else { return nil }
            return BookmarkOps.Move(id: id, toFolderId: toFolderId)
        }

        let destinations = Set((plan.recentAdditions + plan.routineAdditions).compactMap(\.toFolderID))
        let removed = Set(ops.deletes + ops.moves.map(\.id))
        let appended = Dictionary(grouping: ops.moves, by: \.toFolderId)

        func walk(_ node: BookmarkNode) {
            guard node.kind == .folder, let folderId = node.raw["id"] as? String else { return }
            let finalOrder = node.children.compactMap { $0.raw["id"] as? String }
            // Compare with Chrome after moves and deletes. New copies have
            // no IDs yet and are inserted at their final indices last.
            let expected = (originalChildOrders[folderId] ?? []).filter { !removed.contains($0) }
                + (appended[folderId] ?? []).map(\.id)
            if finalOrder != expected {
                ops.reorders.append(.init(folderId: folderId, orderedChildIds: finalOrder))
            }
            for (index, child) in node.children.enumerated() where destinations.contains(folderId) && child.raw["id"] == nil {
                if let url = child.url {
                    ops.creates.append(.init(parentId: folderId, index: index, title: child.title, url: url))
                }
            }
            for child in node.children {
                walk(child)
            }
        }

        for tree in formattedTrees {
            walk(tree.node)
        }
        return ops
    }
}
