import Foundation
import Testing
@testable import Maruko

struct PlanChoicesTests {
    private let now = Date(timeIntervalSince1970: 1_750_000_000)

    private func url(_ id: String, _ name: String) -> String {
        #"{"id":"\#(id)","title":"\#(id)","url":"https://\#(name).test/"}"#
    }

    /// "a" is in two folders, "old" has a managed copy and "only" has no original.
    private func tree() throws -> [ChromeBookmarkNode] {
        let json = """
        [{"id":"0","title":"","children":[
          {"id":"1","title":"Bar","folderType":"bookmarks-bar","children":[
            {"id":"recent","title":"Recent","children":[\(url("old1", "old")),\(url("only1", "only"))]},
            {"id":"routine","title":"Routine","children":[]},
            {"id":"dev","title":"Dev","children":[\(url("a1", "a"))]}]},
          {"id":"2","title":"Other","folderType":"other","children":[
            \(url("old2", "old")),\(url("a2", "a")),\(url("b1", "b"))]}]}]
        """
        return try JSONDecoder().decode([ChromeBookmarkNode].self, from: Data(json.utf8))
    }

    private func run(_ choices: PlanChoices = PlanChoices()) throws -> (outline: ChangeOutline, ops: BookmarkOps, plan: FormatPlan) {
        let tree = try tree()
        let rooted = try ChromeBookmarkTreeAdapter.adapt(tree: tree)
        let plan = BookmarkTreeFormatter.curateTree(
            trees: rooted.map { (rootKey: $0.rootKey, node: $0.node) },
            recentVisits: ["https://a.test/": RecentVisit(lastVisitedAt: now, visitCount: 1),
                           "https://b.test/": RecentVisit(lastVisitedAt: now.addingTimeInterval(-60), visitCount: 1)],
            now: now, choices: choices
        )
        let ops = ChromeOpListBuilder.makeOps(
            originalChildOrders: ChromeBookmarkTreeAdapter.childOrders(tree: tree), formattedTrees: rooted, plan: plan)
        return (ChangeOutline(plan: plan), ops, plan)
    }

    @Test func outlineListsEveryChange() throws {
        let (outline, ops, _) = try run()
        #expect(outline.duplicates.map(\.id) == ["duplicates-https://a.test/"])
        #expect(outline.duplicates[0].children.map(\.title) == ["Bar / Dev", "Other"])
        #expect(outline.recent.filter(\.isChange).map(\.id) == [
            "Recent-https://a.test/", "Recent-https://b.test/", "Recent-leaving-old1", "Recent-leaving-only1",
        ])
        #expect(ops.deletes == ["a2", "old1"])
        #expect(ops.moves == [.init(id: "only1", toFolderId: "2")])
        #expect(ops.creates.count == 2)
    }

    @Test func keepingAnotherCopyRemovesTheFirst() throws {
        var choices = PlanChoices()
        choices.keepers["https://a.test/"] = "a2"
        let (outline, ops, plan) = try run(choices)
        #expect(ops.deletes == ["a1", "old1"])
        #expect(plan.duplicates[0].keptFolderPath == "Other")
        #expect(outline.duplicates[0].children.map(\.title) == ["Other", "Bar / Dev"])
    }

    @Test func unknownKeeperStillLeavesOneCopy() throws {
        var choices = PlanChoices()
        choices.keepers["https://a.test/"] = "gone"
        #expect(try run(choices).ops.deletes == ["a2", "old1"])
    }

    @Test func excludingARowDropsOnlyThatChange() throws {
        let (outline, _, _) = try run()
        let all = outline.changes
        let baseline = PlanChoices().count(in: all)

        for row in all {
            var choices = PlanChoices()
            choices.set(row, included: false)
            #expect(choices.count(in: all) == baseline - row.changeCount)
            let after = try run(choices).outline.changes
            #expect(!after.contains { $0.id == row.id })
            #expect(after.filter { !$0.id.hasPrefix("sort") }.map(\.id)
                == all.filter { $0.id != row.id && !$0.id.hasPrefix("sort") }.map(\.id))

            choices.set(row, included: true)
            #expect(choices.count(in: all) == baseline)
        }
    }

    @Test func excludingEverythingEmitsNoOps() throws {
        var choices = PlanChoices()
        for row in try run().outline.changes { choices.set(row, included: false) }
        choices.sortsOther = false
        choices.sortsRecent = false
        #expect(try run(choices).ops.isEmpty)
    }

    @Test func keeperFallsBackToTheFirstCopy() throws {
        let group = try run().outline.duplicates[0]
        var choices = PlanChoices()
        #expect(choices.keeper(of: group)?.id == "copy-a1")
        choices.keepers["https://a.test/"] = "a2"
        #expect(choices.keeper(of: group)?.id == "copy-a2")
    }

    @Test func rowsMatchTitleAndURL() {
        let row = ChangeRow(id: "1", kind: .sortOther, title: "GitHub", url: "https://github.com/maruko")
        #expect(row.matches("GITHUB"))
        #expect(row.matches("maruko"))
        #expect(!row.matches("zzz"))
    }
}
