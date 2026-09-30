import Foundation
import SwiftData
import Testing
@testable import PedometerPOC

struct MilestoneTests {
    @Test(arguments: [5000, 8000, 10000, 17500, 30000])
    func tiersFollowPersonalGoal(goal: Int) {
        #expect(StepMilestone.reached(steps: goal - 1, goal: goal) == nil)
        #expect(StepMilestone.reached(steps: goal, goal: goal) == .goal)
        #expect(StepMilestone.reached(steps: goal * 2 - 1, goal: goal) == .goal)
        #expect(StepMilestone.reached(steps: goal * 2, goal: goal) == .doubleGoal)
        #expect(StepMilestone.reached(steps: goal * 3 - 1, goal: goal) == .doubleGoal)
        #expect(StepMilestone.reached(steps: goal * 3, goal: goal) == .tripleGoal)
        #expect(StepMilestone.reached(steps: goal * 4, goal: goal) == .tripleGoal)
        // Automatic repeats are suppressed; replay always uses the current tier.
        #expect(StepMilestone.reached(steps: goal * 2, goal: goal, previouslyCelebrated: goal * 2) == nil)
        #expect(StepMilestone.reached(steps: goal * 2, goal: goal) == .doubleGoal)
    }

    @Test @MainActor func customGoalReceiptsAndReplay() throws {
        let store = try ModelContainer(for: StepDaySnapshot.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(store)
        let interval = DayBoundaryService(timezone: "UTC").day(containing: Date())
        let day = StepDaySnapshot(owner: "alice", source: "phone", interval: interval,
            reading: Measurement(steps: 16000, measuredThrough: interval.end, queriedAt: interval.end), synthetic: true)
        context.insert(day)
        #expect(try StepMilestone.claim(day, goal: 8000, context: context) == .doubleGoal)
        #expect(day.celebratedMilestone == 16000)
        #expect(try StepMilestone.claim(day, goal: 8000, context: context) == nil)
        let tier = try #require(StepMilestone.reached(steps: day.steps, goal: 8000))
        let first = MilestoneCelebration(milestone: tier, goal: 8000)
        let replay = MilestoneCelebration(milestone: tier, goal: 8000)
        #expect(first.id != replay.id) // Restarts the animation, dismissal timer and haptic.
        #expect(replay.message == "\(16000.formatted()) steps!")
        #expect(day.celebratedMilestone == 16000)
        #expect(day.revision == 1)
        day.steps = 24000
        #expect(try StepMilestone.claim(day, goal: 8000, context: context) == .tripleGoal)
        #expect(day.celebratedMilestone == 24000)
    }

    @Test func thresholdsAndSkippedTiers() {
        #expect(StepMilestone.reached(steps: 9999) == nil)
        #expect(StepMilestone.reached(steps: 10000) == .goal)
        #expect(StepMilestone.reached(steps: 19999, previouslyCelebrated: 10000) == nil)
        #expect(StepMilestone.reached(steps: 20000, previouslyCelebrated: 10000) == .doubleGoal)
        #expect(StepMilestone.reached(steps: 29999, previouslyCelebrated: 20000) == nil)
        #expect(StepMilestone.reached(steps: 30000, previouslyCelebrated: 20000) == .tripleGoal)
        #expect(StepMilestone.reached(steps: 35000) == .tripleGoal)
        #expect(StepMilestone.reached(steps: 9000, previouslyCelebrated: 10000) == nil)
        #expect(StepMilestone.reached(steps: 10000, previouslyCelebrated: 10000) == nil)
        #expect(StepMilestone.reached(steps: 50000, previouslyCelebrated: 30000) == nil)
    }

    @Test @MainActor func receiptsSurviveRelaunchAndStayScoped() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let schema = Schema([StepDaySnapshot.self])
        let configuration = ModelConfiguration(schema: schema, url: folder.appendingPathComponent("milestone.store"), cloudKitDatabase: .none)
        let now = ISO8601DateFormatter().date(from: "2026-11-01T17:00:00Z")!
        let boundary = DayBoundaryService(timezone: "America/New_York")
        let today = boundary.day(containing: now)
        func snapshot(owner: String = "alice", source: String = "phone-a", day: DayInterval) -> StepDaySnapshot {
            StepDaySnapshot(owner: owner, source: source, interval: day,
                reading: Measurement(steps: 10000, measuredThrough: day.end, queriedAt: day.end), synthetic: true)
        }
        do {
            let store = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(store)
            let day = snapshot(day: today)
            context.insert(day)
            #expect(try StepMilestone.claim(day, context: context) == .goal)
            #expect(day.celebratedMilestone == 10000)
            #expect(try StepMilestone.claim(day, context: context) == nil)
            #expect(day.steps == 10000)
            #expect(day.revision == 1) // Presentation cannot change shared measurement revisions.
        }
        let reopened = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(reopened)
        let day = try #require(context.fetch(FetchDescriptor<StepDaySnapshot>()).first)
        #expect(try StepMilestone.claim(day, context: context) == nil)
        day.steps = 9000
        #expect(try StepMilestone.claim(day, context: context) == nil)
        day.steps = 10000
        #expect(try StepMilestone.claim(day, context: context) == nil)
        day.steps = 20000
        #expect(try StepMilestone.claim(day, context: context) == .doubleGoal)
        day.steps = 30000
        #expect(try StepMilestone.claim(day, context: context) == .tripleGoal)
        // The day after this 25-hour DST day is an independent celebration.
        let tomorrow = boundary.day(containing: today.end)
        for other in [snapshot(owner: "bob", day: today), snapshot(source: "phone-b", day: today), snapshot(day: tomorrow)] {
            context.insert(other)
            #expect(try StepMilestone.claim(other, context: context) == .goal)
        }
    }
}
