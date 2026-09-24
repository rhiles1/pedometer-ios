import Foundation

struct DayInterval: Hashable, Codable, Sendable {
    let timezone: String
    let label: String
    let start: Date
    let end: Date
}

struct DayBoundaryService: Sendable {
    let timezone: String
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezone)!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }
    init(timezone: String) {
        precondition(TimeZone(identifier: timezone) != nil)
        self.timezone = timezone
    }
    func day(containing date: Date) -> DayInterval {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        return DayInterval(timezone: timezone, label: String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!), start: start, end: end)
    }
    func days(ending now: Date, count: Int) -> [DayInterval] {
        (0..<count).map { day(containing: calendar.date(byAdding: .day, value: -$0, to: now)!) }
    }
    func weekStart(containing date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)!.start
    }
    /// Retention is a rolling duration; reporting boundaries are calendar days.
    func retrievableDays(now: Date) -> [DayInterval] {
        days(ending: now, count: 7).filter { $0.start >= now.addingTimeInterval(-7 * 24 * 60 * 60) }
    }
}

struct Measurement: Sendable {
    let steps: Int
    let measuredThrough: Date
    let queriedAt: Date
}

struct SnapshotValue: Sendable {
    var steps: Int
    var measuredThrough: Date
    var queriedAt: Date
    var revision: Int
    mutating func replace(with reading: Measurement) -> Bool {
        guard reading.steps >= 0,
              reading.measuredThrough >= measuredThrough,
              reading.queriedAt >= queriedAt else { return false }
        guard reading.steps != steps || reading.measuredThrough != measuredThrough || reading.queriedAt != queriedAt else { return false }
        let changed = steps != reading.steps || measuredThrough != reading.measuredThrough
        steps = reading.steps
        measuredThrough = reading.measuredThrough
        queriedAt = reading.queriedAt
        if changed { revision += 1 }
        return true
    }
}

struct ReadingContext: Equatable, Sendable {
    let owner: String
    let source: String
    let session: UUID
    let generation: UUID
}
