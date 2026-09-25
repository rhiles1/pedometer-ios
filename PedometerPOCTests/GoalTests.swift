import Foundation
import SwiftData
import Testing
@testable import PedometerPOC
struct GoalTests {
    @Test @MainActor func editsPreservePastAndDoNotInventPreOnboardingGoals() throws {
        let schema = Schema([GoalDaySnapshot.self, PersonalSettings.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let settings = PersonalSettings(owner: "guest", timezone: "America/New_York")
        #expect(settings.goal == 10000)
        context.insert(settings)
        let formatter = ISO8601DateFormatter()
        let first = formatter.date(from: "2026-03-07T15:00:00Z")!
        let second = formatter.date(from: "2026-03-09T15:00:00Z")!
        let service = GoalService(context: context)
        try service.change(to: 5000, settings: settings, now: first)
        try service.change(to: 10000, settings: settings, now: second)
        let goals = try service.snapshots(owner: "guest")
        #expect(goals.count == 3)
        #expect(goals.first { $0.label == "2026-03-07" }?.target == 5000)
        #expect(goals.first { $0.label == "2026-03-08" }?.target == 5000)
        #expect(goals.first { $0.label == "2026-03-09" }?.target == 10000)
        #expect(!goals.contains { $0.label == "2026-03-06" })
    }
}
