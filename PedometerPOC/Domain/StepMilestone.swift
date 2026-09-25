import Foundation
import SwiftData

enum StepMilestone: Int, CaseIterable, Sendable {
    case tenThousand = 10000
    case twentyThousand = 20000
    case thirtyThousand = 30000

    static func reached(steps: Int, previouslyCelebrated: Int = 0) -> Self? {
        allCases.last { $0.rawValue <= steps && $0.rawValue > previouslyCelebrated }
    }

    /// Claim only the highest newly reached tier, avoiding a backlog of bursts.
    /// The receipt shares the snapshot's exact account/source/calendar interval.
    @MainActor static func claim(_ day: StepDaySnapshot, context: ModelContext) throws -> Self? {
        guard let milestone = reached(steps: day.steps, previouslyCelebrated: day.celebratedMilestone ?? 0) else { return nil }
        let previous = day.celebratedMilestone
        day.celebratedMilestone = milestone.rawValue
        do { try context.save() }
        catch { day.celebratedMilestone = previous; throw error }
        return milestone
    }
}
