import Foundation
import SwiftData

@Model final class GoalDaySnapshot {
    @Attribute(.unique) var key: String
    var owner: String
    var label: String
    var target: Int
    init(owner: String, label: String, target: Int) {
        self.owner = owner; self.label = label; self.target = target
        key = "\(owner)|\(label)"
    }
}

@MainActor struct GoalService {
    let context: ModelContext
    func snapshots(owner: String) throws -> [GoalDaySnapshot] {
        try context.fetch(FetchDescriptor(predicate: #Predicate<GoalDaySnapshot> { $0.owner == owner }))
    }
    func preserveDays(settings: PersonalSettings, now: Date) throws {
        guard let started = settings.startedAt else { return }
        let boundary = DayBoundaryService(timezone: settings.timezone)
        let known = Set(try snapshots(owner: settings.owner).map(\.label))
        var day = boundary.day(containing: started)
        while day.start <= now {
            if !known.contains(day.label) {
                context.insert(GoalDaySnapshot(owner: settings.owner, label: day.label, target: settings.goal))
            }
            day = boundary.day(containing: day.end)
        }
        try context.save()
    }
    func change(to target: Int, settings: PersonalSettings, now: Date) throws {
        guard (1...Int(Int32.max)).contains(target) else { throw SensorFailure(message: "Choose a whole-number goal greater than zero that fits this field.") }
        if settings.startedAt == nil { settings.startedAt = now }
        try preserveDays(settings: settings, now: now)
        let today = DayBoundaryService(timezone: settings.timezone).day(containing: now).label
        for item in try snapshots(owner: settings.owner) where item.label == today { item.target = target }
        settings.goal = target
        try context.save()
    }
}
