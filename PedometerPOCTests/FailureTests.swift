import Foundation
import SwiftData
import Testing
@testable import PedometerPOC

@MainActor private final class ControlledProvider: StepProvider {
    var state: MotionState = .authorized
    var isMock = true
    var fails = false
    var steps = 0
    var queries: [DayInterval] = []
    var starts: [DayInterval] = []
    var receiver: (@MainActor @Sendable (Result<PedometerPOC.Measurement, SensorFailure>) -> Void)?
    var holdNextQuery = false
    var heldQuery: CheckedContinuation<PedometerPOC.Measurement, any Error>?
    var queryHeld: CheckedContinuation<Void, Never>?
    func query(_ interval: DayInterval, through: Date) async throws -> PedometerPOC.Measurement {
        queries.append(interval)
        if holdNextQuery {
            holdNextQuery = false
            return try await withCheckedThrowingContinuation { continuation in
                heldQuery = continuation
                queryHeld?.resume(); queryHeld = nil
            }
        }
        if fails { throw SensorFailure(message: "Synthetic test failure") }
        return Measurement(steps: steps, measuredThrough: min(interval.end, through), queriedAt: Date())
    }
    func start(_ interval: DayInterval, receive: @escaping @MainActor @Sendable (Result<PedometerPOC.Measurement, SensorFailure>) -> Void) {
        starts.append(interval); receiver = receive
    }
    func stop() { receiver = nil }
    func waitForHeldQuery() async {
        if heldQuery != nil { return }
        await withCheckedContinuation { queryHeld = $0 }
    }
}
struct FailureTests {
    @MainActor private func trackingModel() throws -> (AppModel, ControlledProvider) {
        let schema = Schema([StepDaySnapshot.self, PersonalSettings.self, GoalDaySnapshot.self, PendingStepSync.self, RemoteCache.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let provider = ControlledProvider()
        let model = try AppModel(container: container, provider: provider)
        try model.setGoal(10000)
        return (model, provider)
    }

    @Test @MainActor func foregroundPollingKeepsLiveStreamAndReplacesTotals() async throws {
        let (model, provider) = try trackingModel()
        await model.enableMotion()
        let historyQueries = provider.queries.count
        #expect(provider.starts.count == 1)
        provider.steps = 100
        await model.tick()
        await model.tick()
        #expect(model.today?.steps == 100)
        #expect(provider.queries.count == historyQueries + 2)
        #expect(provider.queries.suffix(2).allSatisfy { $0 == model.boundaries.day(containing: model.now) })
        #expect(provider.starts.count == 1)
        // A newer live cumulative total must survive a slower, older query.
        provider.holdNextQuery = true
        let oldTime = Date()
        let pending = Task { await model.tick() }
        await provider.waitForHeldQuery()
        let queryCount = provider.queries.count
        await model.tick()
        #expect(provider.queries.count == queryCount) // No overlapping fast queries.
        let liveTime = Date().addingTimeInterval(1)
        provider.receiver?(.success(Measurement(steps: 120, measuredThrough: liveTime, queriedAt: liveTime)))
        provider.heldQuery?.resume(returning: Measurement(steps: 110, measuredThrough: oldTime, queriedAt: oldTime))
        provider.heldQuery = nil
        await pending.value
        #expect(model.today?.steps == 120)
        #expect(provider.starts.count == 1)
    }

    @Test @MainActor func backgroundAndAccountChangesRejectPendingForegroundReadings() async throws {
        let (model, provider) = try trackingModel()
        await model.enableMotion()
        let previousReceiver = provider.receiver
        provider.holdNextQuery = true
        let pending = Task { await model.tick() }
        await provider.waitForHeldQuery()
        let queryCount = provider.queries.count
        model.setForegroundActive(false)
        await model.tick()
        await model.refresh()
        #expect(provider.queries.count == queryCount)
        #expect(provider.receiver == nil)
        let time = Date()
        previousReceiver?(.success(Measurement(steps: 700, measuredThrough: time, queriedAt: time)))
        // An account transition while suspended must not revive the sensor.
        try await model.switchOwner("test-next-owner")
        provider.heldQuery?.resume(returning: Measurement(steps: 800, measuredThrough: time, queriedAt: time))
        provider.heldQuery = nil
        await pending.value
        #expect(model.today == nil)
        #expect(try model.repository.all(owner: "guest", source: model.source, timezone: model.settings.timezone).allSatisfy { $0.steps == 0 })
        #expect(provider.queries.count == queryCount)
    }

    @Test @MainActor func pollingRecoversFailuresAndRestartsAtDayBoundary() async throws {
        let (model, provider) = try trackingModel()
        await model.enableMotion()
        provider.fails = true
        await model.tick()
        #expect(model.today?.steps == 0)
        #expect(model.sensorError != nil)
        provider.fails = false; provider.steps = 50
        provider.receiver?(.failure(SensorFailure(message: "Test stream interrupted")))
        await model.tick()
        #expect(model.sensorError == nil)
        #expect(model.today?.steps == 50)
        #expect(provider.starts.count == 2)
        let oldReceiver = provider.receiver
        // Simulate the foreground loop noticing a new calendar day.
        model.now = model.boundaries.calendar.date(byAdding: .day, value: -1, to: Date())!
        await model.tick()
        #expect(provider.starts.count == 3)
        #expect(provider.starts.last == model.boundaries.day(containing: Date()))
        let time = Date()
        oldReceiver?(.success(Measurement(steps: 900, measuredThrough: time, queriedAt: time)))
        #expect(model.today?.steps == 50)
    }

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
