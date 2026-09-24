import Foundation
import SwiftData
import Testing
@testable import PedometerPOC

@MainActor private final class ControlledProvider: StepProvider {
    var state: MotionState = .authorized
    var isMock = true
    var fails = false
    func query(_ interval: DayInterval, through: Date) async throws -> PedometerPOC.Measurement {
        if fails { throw SensorFailure(message: "Synthetic test failure") }
        return Measurement(steps: 0, measuredThrough: min(interval.end, through), queriedAt: Date())
    }
    func start(_ interval: DayInterval, receive: @escaping @MainActor @Sendable (Result<PedometerPOC.Measurement, SensorFailure>) -> Void) {}
    func stop() {}
}
struct FailureTests {
    @Test @MainActor func failedRefreshPreservesSuccessfulZeroAndLabelsStale() async throws {
        let schema = Schema([StepDaySnapshot.self, PersonalSettings.self, GoalDaySnapshot.self, PendingStepSync.self, RemoteCache.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let provider = ControlledProvider()
        let model = try AppModel(container: container, provider: provider)
        try model.setGoal(8000)
        await model.enableMotion()
        #expect(model.today?.steps == 0)
        #expect(model.sensorError == nil)
        provider.fails = true
        await model.refresh()
        #expect(model.today?.steps == 0)
        #expect(model.sensorError != nil)
        provider.state = .denied
        await model.refresh()
        #expect(model.motionState == .denied)
        #expect(model.today?.steps == 0)
    }
    @Test @MainActor func differentIntervalsCannotOverwritePersonalDay() throws {
        let schema = Schema([StepDaySnapshot.self, PersonalSettings.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let repo = StepRepository(context: ModelContext(container))
        let day = DayBoundaryService(timezone: "UTC").day(containing: Date())
        let partial = DayInterval(timezone: day.timezone, label: day.label, start: day.start.addingTimeInterval(3600), end: day.end)
        let scope = ReadingContext(owner: "alice", source: "phone", session: UUID(), generation: UUID())
        try repo.accept(Measurement(steps: 1000, measuredThrough: day.end, queriedAt: day.end), interval: day, scope: scope, current: scope, synthetic: true)
        try repo.accept(Measurement(steps: 500, measuredThrough: day.end, queriedAt: day.end), interval: partial, scope: scope, current: scope, synthetic: true)
        #expect(try repo.find(owner: "alice", source: "phone", interval: day)?.steps == 1000)
        #expect(try repo.find(owner: "alice", source: "phone", interval: partial)?.steps == 500)
    }
}
