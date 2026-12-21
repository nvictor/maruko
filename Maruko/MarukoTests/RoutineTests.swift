import Foundation
import Testing
@testable import Maruko

struct RoutineTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/New_York")!
        return value
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
    }

    private func visit(_ offsets: [Int]) -> RecentVisit {
        let dates = Set(offsets.map { calendar.date(byAdding: .day, value: -$0, to: now)! })
        return RecentVisit(lastVisitedAt: dates.max()!, visitCount: offsets.count, activeDays: dates)
    }

    private func habit(_ days: [Int], existing: Bool = false, key: String = "a") -> Routine {
        Routine(key: key, visit: visit(days), existing: existing, now: now, calendar: calendar)
    }

    @Test func admissionAndRetention() {
        #expect(habit(Array(repeating: 0, count: 100)).exclusion != nil)
        #expect(habit(Array(0..<24)).exclusion == nil)
        #expect(habit([1, 2]).exclusion != nil)
        #expect(habit([0, 1, 2, 6]).exclusion != nil)
        #expect(habit([3, 10, 17, 24]).exclusion == nil)
        #expect(habit([14, 15, 16, 21]).exclusion == nil)
        #expect(habit([15, 16, 17, 21]).exclusion != nil)
        #expect(habit([16, 17, 22], existing: true).exclusion == nil)
        #expect(habit([16, 17, 22]).exclusion != nil)
        #expect(habit([21, 22], existing: true).exclusion == nil)
        #expect(habit([22, 23], existing: true).exclusion != nil)
        #expect(habit([1], existing: true).exclusion != nil)
    }

    @Test func localWeeksAcrossSpringForward() {
        let item = habit([0, 6, 7, 13, 14, 20, 21, 27, 28])
        #expect(item.days == 8)
        #expect(item.weeks == 4)
        #expect(habit([7]).age == 7)
        #expect(habit([7]).last.distance(to: now) == 167 * 3600)
    }

    @Test func weightsAndDecay() {
        let days = [0, 1, 2, 7]
        let base = habit(days).score
        #expect(abs(habit(days, existing: true).score - base - 0.1) < 0.000001)
        #expect(abs(base - habit([7, 8, 9, 14]).score - 0.1) < 0.000001)
        #expect(abs(habit(Array(0..<28), existing: true).score - 1) < 0.000001)
    }

    @Test func topTwentyAndManualOrder() {
        let candidates = (1...25).map { habit([0, 1, 2, 7], key: "item\($0)") }
        #expect(Routine.select(candidates.reversed(), previous: []) == Array(candidates.map(\.key).sorted().prefix(20)))
        let a = habit([0, 1], existing: true)
        let b = habit(Array(0..<15), existing: true, key: "b")
        let c = habit(Array(0..<24), key: "c")
        #expect(Routine.select([b, a, c], previous: ["a", "b"]) == ["a", "b", "c"])
    }

    @Test func wireVariantsAndMissingHistory() throws {
        let time = now.timeIntervalSince1970 * 1000
        let day = calendar.startOfDay(for: now).timeIntervalSince1970 * 1000
        let json = """
        {"tree":[],"historyComplete":true,"collectedAt":\(time),"history":[
          {"url":"https://a.test/p/","lastVisitTime":\(time),"activeDays":[\(day)]},
          {"url":"https://a.test/p#test","lastVisitTime":\(time),"activeDays":[\(day)]}
        ]}
        """
        let payload = try JSONDecoder().decode(ExtensionSessionPayload.self, from: Data(json.utf8))
        let visits = ExtensionHistoryMapper.recentVisits(history: payload.history ?? [], cutoff: .distantPast)
        #expect(visits.count == 1)
        #expect(visits.values.first?.activeDays.count == 1)
        let missing = try JSONDecoder().decode(ExtensionSessionPayload.self, from: Data(#"{"tree":[]}"#.utf8))
        #expect(!missing.hasCompleteHistory)
    }
}
