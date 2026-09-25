import Foundation
import Testing
@testable import PedometerPOC

struct ActivityProgressTests {
    let boundary = DayBoundaryService(timezone: "America/New_York")
    func day(_ label: String, steps: Int?, savedGoal: Int? = nil) -> ActivityDay {
        let date = ISO8601DateFormatter().date(from: "\(label)T17:00:00Z")!
        return ActivityDay(interval: boundary.day(containing: date), steps: steps, savedGoal: savedGoal, currentGoal: 10000)
    }
    @Test func underGoalColorsAndImportedComparison() {
        #expect(GoalProgress.level(steps: 0, goal: 10000) == .low)
        #expect(GoalProgress.level(steps: 4999, goal: 10000) == .low)
        #expect(GoalProgress.level(steps: 5000, goal: 10000) == .building)
        #expect(GoalProgress.level(steps: 7999, goal: 10000) == .building)
        #expect(GoalProgress.level(steps: 8000, goal: 10000) == .close)
        #expect(GoalProgress.level(steps: 9999, goal: 10000) == .close)
        #expect(GoalProgress.level(steps: 10000, goal: 10000) == .reached)
        let imported = day("2026-09-19", steps: 5517)
        #expect(imported.usesCurrentGoal && !imported.reached)
        #expect(GoalProgress.level(steps: imported.steps!, goal: imported.goal) == .building)
        let saved = day("2026-09-19", steps: 5517, savedGoal: 5000)
        #expect(saved.reached && !saved.usesCurrentGoal)
    }
    @Test func fiveDayStreakAndUnfinishedToday() {
        var days = zip(18...24, [13739, 5517, 22008, 20727, 21559, 13216, 30341]).map {
            day("2026-09-\($0.0)", steps: $0.1)
        }
        let today = days.last!.interval
        #expect(Streaks.runs(in: days) == [StreakRun(start: 0, end: 0), StreakRun(start: 2, end: 6)])
        #expect(Streaks.current(in: days, today: today) == 5)
        #expect(Streaks.best(in: days) == 5)
        days[6] = day("2026-09-24", steps: 2000)
        #expect(Streaks.current(in: days, today: today) == 4)
        #expect(Streaks.current(in: days, today: boundary.day(containing: today.end)) == 0)
    }
    @Test func gapsAndCalendarBoundaries() {
        let days = [day("2026-10-31", steps: 10000), day("2026-11-01", steps: 11000), day("2026-11-02", steps: 12000)]
        #expect(days[1].interval.end.timeIntervalSince(days[1].interval.start) == 25 * 3600)
        #expect(Streaks.best(in: days) == 3)
        #expect(Streaks.best(in: [days[0], days[2]]) == 1)
        #expect(Streaks.best(in: [days[0], day("2026-11-01", steps: nil), days[2]]) == 1)
        #expect(Streaks.current(in: [], today: days[2].interval) == 0)
        #expect(Streaks.best(in: [day("2026-11-01", steps: 0)]) == 0)
    }
}
