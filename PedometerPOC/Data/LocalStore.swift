import Foundation
import SwiftData

@Model final class StepDaySnapshot {
    @Attribute(.unique) var key: String
    var owner: String
    var source: String
    var timezone: String
    var label: String
    var start: Date
    var end: Date
    var steps: Int
    var measuredThrough: Date
    var queriedAt: Date
    var revision: Int
    var coverage: String
    var synthetic: Bool
    /// Local presentation receipt; never included in shared step snapshots.
    var celebratedMilestone: Int? = nil
    var importedAt: Date? = nil
    var isImported: Bool { importedAt != nil }
    init(owner: String, source: String, interval: DayInterval, reading: Measurement, synthetic: Bool) {
        key = Self.key(owner: owner, source: source, interval: interval)
        self.owner = owner; self.source = source; timezone = interval.timezone; label = interval.label
        start = interval.start; end = interval.end; steps = reading.steps
        measuredThrough = reading.measuredThrough; queriedAt = reading.queriedAt; revision = 1
        coverage = reading.measuredThrough >= interval.end ? "complete" : "partial"
        self.synthetic = synthetic
    }
    static func key(owner: String, source: String, interval: DayInterval) -> String {
        "\(owner)|\(source)|\(interval.timezone)|\(interval.label)|\(interval.start.timeIntervalSince1970)|\(interval.end.timeIntervalSince1970)"
    }
    var interval: DayInterval { DayInterval(timezone: timezone, label: label, start: start, end: end) }
}

@Model final class PersonalSettings {
    @Attribute(.unique) var owner: String
    var timezone: String
    var goal: Int
    var startedAt: Date?
    var motionEnabled: Bool
    init(owner: String, timezone: String = TimeZone.current.identifier) {
        self.owner = owner; self.timezone = timezone; goal = 10000; motionEnabled = false
    }
}

@MainActor final class StepRepository {
    let context: ModelContext
    init(context: ModelContext) { self.context = context }
    func settings(owner: String) throws -> PersonalSettings {
        let predicate = #Predicate<PersonalSettings> { $0.owner == owner }
        if let result = try context.fetch(FetchDescriptor(predicate: predicate)).first { return result }
        let result = PersonalSettings(owner: owner)
        context.insert(result); try context.save(); return result
    }
    func all(owner: String, source: String, timezone: String) throws -> [StepDaySnapshot] {
        try context.fetch(FetchDescriptor(predicate: #Predicate<StepDaySnapshot> {
            $0.owner == owner && $0.source == source && $0.timezone == timezone
        }, sortBy: [SortDescriptor(\StepDaySnapshot.start, order: .reverse)]))
    }
    func find(owner: String, source: String, interval: DayInterval) throws -> StepDaySnapshot? {
        let key = StepDaySnapshot.key(owner: owner, source: source, interval: interval)
        return try context.fetch(FetchDescriptor(predicate: #Predicate<StepDaySnapshot> { $0.key == key })).first
    }
    @discardableResult func accept(_ reading: Measurement, interval: DayInterval, scope: ReadingContext, current: ReadingContext, synthetic: Bool) throws -> StepDaySnapshot? {
        guard scope == current, reading.steps >= 0, reading.measuredThrough >= interval.start,
              reading.measuredThrough <= interval.end else { return nil }
        let key = StepDaySnapshot.key(owner: scope.owner, source: scope.source, interval: interval)
        let existing = try context.fetch(FetchDescriptor(predicate: #Predicate<StepDaySnapshot> { $0.key == key })).first
        let result: StepDaySnapshot
        if let existing {
            var value = SnapshotValue(steps: existing.steps, measuredThrough: existing.measuredThrough, queriedAt: existing.queriedAt, revision: existing.revision)
            guard value.replace(with: reading) else { return nil }
            existing.steps = value.steps; existing.measuredThrough = value.measuredThrough
            existing.queriedAt = value.queriedAt; existing.revision = value.revision
            existing.coverage = reading.measuredThrough >= interval.end ? "complete" : "partial"
            result = existing
        } else {
            result = StepDaySnapshot(owner: scope.owner, source: scope.source, interval: interval, reading: reading, synthetic: synthetic)
            context.insert(result)
        }
        do { try context.save() } catch { context.rollback(); throw error }
        return result
    }
}
