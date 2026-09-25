import Foundation

enum GoalProgress: Equatable {
    case low, building, close, reached
    static func level(steps: Int, goal: Int) -> Self {
        let ratio = Double(steps) / Double(max(1, goal))
        switch ratio {
        case ..<0.5: return .low
        case ..<0.8: return .building
        case ..<1: return .close
        default: return .reached
        }
    }
}

struct ActivityDay {
    let interval: DayInterval
    let steps: Int?
    let savedGoal: Int?
    let currentGoal: Int
    var goal: Int { savedGoal ?? currentGoal }
    var reached: Bool { steps.map { $0 >= goal } ?? false }
    var usesCurrentGoal: Bool { savedGoal == nil }
}

struct StreakRun: Equatable {
    let start: Int
    let end: Int
    var count: Int { end - start + 1 }
}

enum Streaks {
    /// Input is chronological. Missing days and gaps never become successes.
    static func runs(in days: [ActivityDay]) -> [StreakRun] {
        var result: [StreakRun] = []
        var start: Int?
        for index in days.indices {
            let consecutive = index == 0 || days[index - 1].interval.end == days[index].interval.start
            if !consecutive || !days[index].reached {
                if let first = start { result.append(StreakRun(start: first, end: index - 1)) }
                start = nil
            }
            if days[index].reached && start == nil { start = index }
        }
        if let start { result.append(StreakRun(start: start, end: days.count - 1)) }
        return result
    }
    static func current(in days: [ActivityDay], today: DayInterval) -> Int {
        // Today's unfinished goal does not break yesterday's streak before midnight.
        let endsToday = days.first { $0.interval == today }?.reached == true
        return runs(in: days).last(where: {
            endsToday ? days[$0.end].interval == today : days[$0.end].interval.end == today.start
        })?.count ?? 0
    }
    static func best(in days: [ActivityDay]) -> Int { runs(in: days).map(\.count).max() ?? 0 }
}
