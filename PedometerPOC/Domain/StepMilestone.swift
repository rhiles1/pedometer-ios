import Foundation
import SwiftData

enum StepMilestone: Int, CaseIterable, Sendable {
    case goal = 1
    case doubleGoal = 2
    case tripleGoal = 3

    static func reached(steps: Int, goal: Int = 10000, previouslyCelebrated: Int = 0) -> Self? {
        guard goal > 0, steps >= goal else { return nil }
        return allCases.last { steps / goal >= $0.rawValue && goal * $0.rawValue > previouslyCelebrated }
    }

    /// Claim only the highest newly reached tier, avoiding a backlog of bursts.
    /// The receipt shares the snapshot's exact account/source/calendar interval.
    @MainActor static func claim(_ day: StepDaySnapshot, goal: Int = 10000, context: ModelContext) throws -> Self? {
        guard let milestone = reached(steps: day.steps, goal: goal, previouslyCelebrated: day.celebratedMilestone ?? 0) else { return nil }
        let previous = day.celebratedMilestone
        // Keep receipts in steps so existing 10k/20k/30k receipts remain valid.
        day.celebratedMilestone = goal * milestone.rawValue
        do { try context.save() }
        catch { day.celebratedMilestone = previous; throw error }
        return milestone
    }
}
