import Foundation

nonisolated struct Routine {
    static let window = 28
    static let week = 7
    static let limit = 20
    static let admission = (days: 4, weeks: 2, age: 14)
    static let retention = (days: 2, weeks: 1, age: 21)
    static let weights = (days: 0.40, weeks: 0.30, recency: 0.20, membership: 0.10)
    static let frequencyCap = 14.0
    static let halfLife = 7.0

    let key: String
    let existing: Bool
    let days: Int
    let weeks: Int
    let last: Date
    let age: Int

    init(key: String, visit: RecentVisit, existing: Bool, now: Date, calendar: Calendar) {
        self.key = key
        self.existing = existing
        last = visit.lastVisitedAt
        let today = calendar.startOfDay(for: now)
        func offset(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day!
        }
        age = offset(visit.lastVisitedAt)
        let offsets = Set(visit.activeDays.map(offset).filter { (0..<Self.window).contains($0) })
        days = offsets.count
        weeks = Set(offsets.map { $0 / Self.week }).count
    }

    var exclusion: String? {
        let minimum = existing ? Self.retention : Self.admission
        if age > minimum.age { return "Last visited \(age) days ago" }
        if days < minimum.days { return "Visited on only \(days) \(days == 1 ? "day" : "days")" }
        if weeks < minimum.weeks { return "Visited in only one week" }
        return nil
    }

    var reason: String {
        "Visited on \(days) days across \(weeks) \(weeks == 1 ? "week" : "weeks")"
    }

    var score: Double {
        let w = Self.weights
        return w.days * min(Double(days) / Self.frequencyCap, 1)
            + w.weeks * Double(weeks) / Double(Self.window / Self.week)
            + w.recency * pow(0.5, Double(age) / Self.halfLife)
            + (existing ? w.membership : 0)
    }

    static func precedes(_ a: Self, _ b: Self) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.existing != b.existing { return a.existing }
        if a.weeks != b.weeks { return a.weeks > b.weeks }
        if a.days != b.days { return a.days > b.days }
        if a.last != b.last { return a.last > b.last }
        return a.key < b.key
    }

    static func select(_ candidates: [Self], previous: [String]) -> [String] {
        let ranked = candidates.filter { $0.exclusion == nil }.sorted(by: precedes).prefix(limit)
        var selected = Set(ranked.map(\.key))
        let retained = previous.filter { selected.remove($0) != nil }
        return retained + ranked.map(\.key).filter { selected.contains($0) }
    }
}
