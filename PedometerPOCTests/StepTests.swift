import Foundation
import SwiftData
import Testing
@testable import PedometerPOC

struct StepTests {
    func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    @Test func dstBoundaries() {
        let service = DayBoundaryService(timezone: "America/New_York")
        let spring = service.day(containing: date("2026-03-08T16:00:00Z"))
        let autumn = service.day(containing: date("2026-11-01T16:00:00Z"))
        #expect(spring.end.timeIntervalSince(spring.start) == 23 * 3600)
        #expect(autumn.end.timeIntervalSince(autumn.start) == 25 * 3600)
        #expect(service.weekStart(containing: date("2026-09-24T16:00:00Z")) == date("2026-09-21T04:00:00Z"))
    }
    @Test func replacementsAndCorrections() {
        let time = date("2026-09-24T12:00:00Z")
        var snapshot = SnapshotValue(steps: 500, measuredThrough: time, queriedAt: time, revision: 1)
        let duplicate = snapshot.replace(with: Measurement(steps: 500, measuredThrough: time, queriedAt: time))
        #expect(!duplicate)
        let corrected = snapshot.replace(with: Measurement(steps: 480, measuredThrough: time.addingTimeInterval(1), queriedAt: time.addingTimeInterval(1)))
        #expect(corrected)
        #expect(snapshot.steps == 480)
        #expect(snapshot.revision == 2)
        let older = snapshot.replace(with: Measurement(steps: 900, measuredThrough: time, queriedAt: time))
        #expect(!older)
    }
    @Test @MainActor func durableScopeAndValidZero() throws {
        let schema = Schema([StepDaySnapshot.self, PersonalSettings.self, GoalDaySnapshot.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let repository = StepRepository(context: ModelContext(container))
        let interval = DayBoundaryService(timezone: "UTC").day(containing: Date())
        let scope = ReadingContext(owner: "alice", source: "phone1", session: UUID(), generation: UUID())
        let reading = Measurement(steps: 0, measuredThrough: interval.end, queriedAt: interval.end)
        #expect(try repository.accept(reading, interval: interval, scope: scope, current: scope, synthetic: false)?.steps == 0)
        let another = ReadingContext(owner: "bob", source: "phone1", session: UUID(), generation: UUID())
        #expect(try repository.accept(reading, interval: interval, scope: scope, current: another, synthetic: false) == nil)
        #expect(try repository.all(owner: "bob", source: "phone1", timezone: "UTC").isEmpty)
        let reopened = StepRepository(context: ModelContext(container))
        #expect(try reopened.all(owner: "alice", source: "phone1", timezone: "UTC").count == 1)
    }
    @Test func retentionNeverClaimsClippedDay() {
        let now = date("2026-11-02T04:30:00Z")
        let intervals = DayBoundaryService(timezone: "America/New_York").retrievableDays(now: now)
        #expect(intervals.allSatisfy { $0.start >= now.addingTimeInterval(-604800) })
    }
}
