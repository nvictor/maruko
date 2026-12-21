import Foundation
import Testing
@testable import Maruko

struct ChromeOpListBuilderTests {
    private func adapted() throws -> (
        trees: [ChromeBookmarkTreeAdapter.RootedTree],
        orders: [String: [String]]
    ) {
        let tree = try JSONDecoder().decode(
            [ChromeBookmarkNode].self,
            from: Fixture.data("chrome-get-tree")
        )
        return (
            try ChromeBookmarkTreeAdapter.adapt(tree: tree),
            ChromeBookmarkTreeAdapter.childOrders(tree: tree)
        )
    }

    private let emptyPlan = FormatPlan(
        duplicates: [],
        recentAdditions: [], recentEvictions: [], recentItems: [], recentReordered: false,
        otherBookmarksReordered: false,
        totalBookmarks: 0, totalFolders: 0
    )

    /// A recent-visit map from `url: date` pairs, all sharing one visit count.
    private func visitMap(_ entries: [String: Date], eachVisited count: Int = 1) -> [String: RecentVisit] {
        entries.mapValues { RecentVisit(lastVisitedAt: $0, visitCount: count) }
    }

    // MARK: - Deletes (dedup only, via the chrome-get-tree fixture)

    @Test func deletesCarryChromeIdsAndDeleteOnlyFoldersEmitNoReorder() throws {
        let (trees, orders) = try adapted()
        let duplicates = BookmarkTreeFormatter.removeDuplicates(in: trees.map(\.node))
        let plan = FormatPlan(
            duplicates: duplicates,
            recentAdditions: [], recentEvictions: [], recentItems: [], recentReordered: false,
            otherBookmarksReordered: false,
            totalBookmarks: 0, totalFolders: 0
        )

        let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: trees, plan: plan)

        // DFS keeps the bar's copies; "13" (github dupe) and "21" (swift
        // docs dupe) go.
        #expect(ops.deletes == ["13", "21"])
        #expect(ops.retitles.isEmpty)
        #expect(ops.reorders.isEmpty)
    }

    @Test func retitlesAreAlwaysEmpty() throws {
        let (trees, orders) = try adapted()
        let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: trees, plan: emptyPlan)
        #expect(ops.retitles.isEmpty)
    }

    @Test func unchangedFoldersEmitNothing() throws {
        let (trees, orders) = try adapted()
        let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: trees, plan: emptyPlan)
        #expect(ops.isEmpty)
    }

    // MARK: - Recent moves and reorder economy (built inline, with "Recent"
    // present, so `curateTree` can run end to end)

    private func chromeNode(
        _ id: String,
        _ title: String,
        url: String? = nil,
        folderType: String? = nil,
        children: [ChromeBookmarkNode]? = nil
    ) -> ChromeBookmarkNode {
        ChromeBookmarkNode(id: id, title: title, url: url, unmodifiable: nil, folderType: folderType, children: children)
    }

    @Test func overflowingRecentEmitsMovesAndReordersForRecentButNotOther() throws {
        let now = Date()
        var recentChildren: [ChromeBookmarkNode] = []
        var visits: [String: RecentVisit] = [:]
        for i in 1...22 {
            let url = "https://item\(i).example.com/"
            recentChildren.append(chromeNode("r\(i)", "Item \(i)", url: url))
            visits[url] = RecentVisit(lastVisitedAt: now.addingTimeInterval(Double(i)), visitCount: i)
        }
        let recent = chromeNode("10", "Recent", folderType: nil, children: recentChildren)
        let bar = chromeNode("1", "Bookmarks Bar", folderType: "bookmarks-bar", children: [recent, chromeNode("11", "Routine", children: [])])
        let other = chromeNode("2", "Other Bookmarks", folderType: "other", children: [])
        let syntheticRoot = chromeNode("0", "", children: [bar, other])

        let trees = try ChromeBookmarkTreeAdapter.adapt(tree: [syntheticRoot])
        let orders = ChromeBookmarkTreeAdapter.childOrders(tree: [syntheticRoot])
        let plan = BookmarkTreeFormatter.curateTree(
            trees: trees.map { (rootKey: $0.rootKey, node: $0.node) },
            recentVisits: visits
        )
        let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: trees, plan: plan)

        #expect(ops.moves.sorted { $0.id < $1.id } == [
            BookmarkOps.Move(id: "r1", toFolderId: "2"),
            BookmarkOps.Move(id: "r2", toFolderId: "2"),
        ])

        let recentReorder = try #require(ops.reorders.first { $0.folderId == "10" })
        #expect(recentReorder.orderedChildIds.count == 20)
        #expect(recentReorder.orderedChildIds.first == "r22")
        #expect(!recentReorder.orderedChildIds.contains("r1"))
        #expect(!recentReorder.orderedChildIds.contains("r2"))

        // "Other Bookmarks" started empty and only gained two appended
        // items; nothing among its (empty) pre-existing children moved, so
        // it gets no reorder op at all.
        #expect(!ops.reorders.contains { $0.folderId == "2" })
    }

    @Test func appendOnlyChangeToALargeOtherBookmarksFolderEmitsNoReorderForIt() throws {
        // Regression test: a folder with thousands of pre-existing children
        // that only gains an appended eviction must not get a reorder op.
        // Emitting one for a huge folder when nothing among its existing
        // children moved is enormously expensive for the extension to apply
        // for no actual benefit. Names are chosen to already sort in their
        // original relative order so the alphabetical Other Bookmarks pass
        // doesn't introduce a reorder of its own.
        let existingCount = 5000
        let otherChildren: [ChromeBookmarkNode] = (1...existingCount).map {
            let padded = String(format: "%05d", $0)
            return chromeNode("o\($0)", "Item \(padded)", url: "https://o\($0).example.com/")
        }
        let recentChildren = (1...21).map {
            chromeNode("r\($0)", "Item \($0)", url: "https://r\($0).example.com/")
        }
        let now = Date()
        var visits: [String: RecentVisit] = [:]
        for i in 1...21 {
            visits["https://r\(i).example.com/"] = RecentVisit(lastVisitedAt: now.addingTimeInterval(Double(i)), visitCount: i)
        }

        let recent = chromeNode("10", "Recent", children: recentChildren)
        let bar = chromeNode("1", "Bookmarks Bar", folderType: "bookmarks-bar", children: [recent, chromeNode("11", "Routine", children: [])])
        let other = chromeNode("2", "Other Bookmarks", folderType: "other", children: otherChildren)
        let syntheticRoot = chromeNode("0", "", children: [bar, other])

        let trees = try ChromeBookmarkTreeAdapter.adapt(tree: [syntheticRoot])
        let orders = ChromeBookmarkTreeAdapter.childOrders(tree: [syntheticRoot])
        let plan = BookmarkTreeFormatter.curateTree(
            trees: trees.map { (rootKey: $0.rootKey, node: $0.node) },
            recentVisits: visits
        )
        let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: trees, plan: plan)

        // One item evicted from Recent (over the 20 cap) into Other Bookmarks.
        #expect(ops.moves.count == 1)
        #expect(ops.moves.first?.toFolderId == "2")

        // Other Bookmarks' 5000 pre-existing children kept their exact
        // relative order (already alphabetical); gaining one appended child
        // at the tail doesn't reposition any of them.
        #expect(!ops.reorders.contains { $0.folderId == "2" })
    }

    @Test func managedCopiesAndLegacyRescue() throws {
        let url = "https://example.org/"
        let old = "https://old.test/"
        let recent = chromeNode("10", "Recent", children: [
            chromeNode("11", "Legacy", url: old),
            chromeNode("12", "A", url: url),
            chromeNode("13", "A copy", url: url + "#copy"),
        ])
        let routine = chromeNode("20", "Routine", children: [chromeNode("21", "Legacy", url: old)])
        let nested = chromeNode("29", "Work", children: [chromeNode("30", "Original", url: url)])
        let bar = chromeNode("1", "Bar", children: [recent, routine, nested])
        let other = chromeNode("2", "Other", children: [chromeNode("31", "Duplicate", url: url)])
        let tree = [chromeNode("0", "", children: [bar, other])]
        let roots = try ChromeBookmarkTreeAdapter.adapt(tree: tree)
        let trees = roots.map { (rootKey: $0.rootKey, node: $0.node) }
        let orders = ChromeBookmarkTreeAdapter.childOrders(tree: tree)
        let skipped = BookmarkTreeFormatter.curateTree(trees: trees, options: .init(removeDuplicates: false), historyComplete: false)
        #expect(skipped.warning != nil)
        #expect(ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: roots, plan: skipped).isEmpty)

        let now = Date()
        let days = Set((0...10).map { Calendar.current.date(byAdding: .day, value: -$0, to: now)! })
        let visits = [url: RecentVisit(lastVisitedAt: now, visitCount: 11, activeDays: days)]
        let plan = BookmarkTreeFormatter.curateTree(trees: trees, recentVisits: visits)
        let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: roots, plan: plan)
        #expect(ops.moves == [.init(id: "11", toFolderId: "2")])
        #expect(ops.deletes == ["31", "13", "21"])
        #expect(ops.creates == [.init(parentId: "20", index: 0, title: "Original", url: url)])
        #expect(ops.reorders.isEmpty)
        #expect(plan.recentItems.first?.nodeID == "12")
        #expect(plan.routineItems.first?.reason.contains("11 days") == true)
        #expect(BookmarkTreeFormatter.curateTree(trees: trees, recentVisits: visits).isEmpty)
    }

    @Test func directBarURLsLeaveBothCollectionsBeforeRanking() throws {
        let url = "https://example.org/work"
        let direct = chromeNode("3", "Work", url: "https://EXAMPLE.org/work/#main")
        let recent = chromeNode("4", "Recent", children: [chromeNode("5", "Copy", url: url)])
        let routine = chromeNode("6", "Routine", children: [chromeNode("7", "Copy", url: url)])
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12))!
        let days = Set((0...10).map { Calendar.current.date(byAdding: .day, value: -$0, to: now)! })
        var visits = [url: RecentVisit(lastVisitedAt: now, visitCount: 11, activeDays: days)]
        let links = (1...20).map { index in
            let key = "https://item\(index).test/"
            visits[key] = RecentVisit(lastVisitedAt: now.addingTimeInterval(-60), visitCount: 10,
                                      activeDays: days.subtracting([now]))
            return chromeNode("link\(index)", "Link \(index)", url: key)
        }
        let folder = chromeNode("8", "Projects", children: links)
        let bar = chromeNode("1", "Bar", children: [direct, recent, routine, folder])
        let other = chromeNode("2", "Other", children: [chromeNode("9", "Duplicate", url: url)])
        let tree = [chromeNode("0", "", children: [other, bar])]
        let orders = ChromeBookmarkTreeAdapter.childOrders(tree: tree)
        for dedupe in [false, true] {
            let roots = try ChromeBookmarkTreeAdapter.adapt(tree: tree)
            let trees = roots.map { (rootKey: $0.rootKey, node: $0.node) }
            let options = FormatOptions(removeDuplicates: dedupe)
            let plan = BookmarkTreeFormatter.curateTree(trees: trees, recentVisits: visits, options: options, now: now)
            let ops = ChromeOpListBuilder.makeOps(originalChildOrders: orders, formattedTrees: roots, plan: plan)
            #expect(ops.deletes == (dedupe ? ["9", "5", "7"] : ["5", "7"]))
            #expect(ops.moves.isEmpty)
            #expect(ops.creates.count == 40)
            for items in [plan.recentItems, plan.routineItems] {
                #expect(Set(items.map(\.url)) == Set(links.compactMap(\.url)))
            }
            for removal in plan.recentEvictions + plan.routineEvictions {
                #expect(removal.reason.contains("Already on the bookmarks bar"))
            }
            let repeatPlan = BookmarkTreeFormatter.curateTree(trees: trees, recentVisits: visits, options: options, now: now)
            #expect(repeatPlan.isEmpty)

            // Move the shortcut into Projects. Both lists can admit it again.
            let barNode = try #require(roots.first { $0.rootKey == "bookmark_bar" }?.node)
            let projects = try #require(barNode.children.last)
            projects.children.append(barNode.children.removeFirst())
            let returned = BookmarkTreeFormatter.curateTree(trees: trees, recentVisits: [url: visits[url]!], options: options, now: now)
            #expect(returned.recentAdditions.count == 1)
            #expect(returned.routineAdditions.count == 1)
        }
    }
}
