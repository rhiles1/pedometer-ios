import Foundation
import Observation
import SwiftData

@MainActor @Observable final class AppModel {
    let repository: StepRepository
    let provider: any StepProvider
    let social: SocialModel
    let sync = SyncCoordinator()
    var settings: PersonalSettings
    var snapshots: [StepDaySnapshot] = []
    var goals: [GoalDaySnapshot] = []
    var motionState: MotionState
    var sensorError: String?
    var storageError: String?
    var isRefreshing = false
    var now = Date()
    var owner = "guest"
    var source: String
    var session = UUID()
    var generation = UUID()
    var boundaries: DayBoundaryService { DayBoundaryService(timezone: settings.timezone) }
    var scope: ReadingContext { ReadingContext(owner: owner, source: source, session: session, generation: generation) }
    var today: StepDaySnapshot? { snapshots.first { $0.label == boundaries.day(containing: now).label } }
    var isDemo: Bool { provider.isMock }

    init(container: ModelContainer, provider: any StepProvider) throws {
        repository = StepRepository(context: ModelContext(container))
        self.provider = provider
        social = SocialModel(isDemo: provider.isMock)
        motionState = provider.state
        let defaults = UserDefaults.standard
        let installation = defaults.string(forKey: "installation") ?? UUID().uuidString
        defaults.set(installation, forKey: "installation")
        source = installation
        settings = try repository.settings(owner: "guest")
        reload()
    }
    func reload() {
        do {
            let service = GoalService(context: repository.context)
            try service.preserveDays(settings: settings, now: now)
            goals = try service.snapshots(owner: owner)
            snapshots = try repository.all(owner: owner, source: source, timezone: settings.timezone).filter { $0.start == boundaries.day(containing: $0.start).start }
        }
        catch { storageError = "Could not read local history: \(error.localizedDescription)" }
    }
    func restoreAccount() async {
        if let id = await social.restore() {
            do {
                try await switchOwner(id.uuidString.lowercased())
                try await social.loadProfile()
                if let profile = social.profile { try Outbox(context: repository.context).cache(profile, owner: owner, kind: "profile") }
            } catch { social.error = error.localizedDescription }
        }
    }
    func switchOwner(_ newOwner: String, associateGuest: Bool = false) async throws {
        suspend(); session = UUID(); sync.reset()
        let next = try repository.settings(owner: newOwner)
        if associateGuest && newOwner != "guest" {
            let guest = try repository.settings(owner: "guest")
            let old = try repository.all(owner: "guest", source: source, timezone: guest.timezone)
            let existing = try repository.all(owner: newOwner, source: source, timezone: next.timezone)
            guard existing.isEmpty else { throw SensorFailure(message: "This account already has phone history. Guest history was kept separate.") }
            next.timezone = guest.timezone; next.goal = guest.goal; next.startedAt = guest.startedAt; next.motionEnabled = guest.motionEnabled
            for day in old {
                day.owner = newOwner
                day.key = StepDaySnapshot.key(owner: newOwner, source: source, interval: day.interval)
            }
            for goal in try GoalService(context: repository.context).snapshots(owner: "guest") {
                repository.context.insert(GoalDaySnapshot(owner: newOwner, label: goal.label, target: goal.target))
                repository.context.delete(goal)
            }
            guest.startedAt = nil; guest.motionEnabled = false
            try repository.context.save()
        }
        owner = newOwner; settings = next; sensorError = nil; snapshots = []; goals = []
        social.groups = []
        let cache = Outbox(context: repository.context)
        if let (groups, _) = try cache.cached([WalkingGroup].self, owner: owner, kind: "groups") { social.groups = groups }
        if let (profile, fetchedAt) = try cache.cached(Profile.self, owner: owner, kind: "profile") { social.profile = profile; social.profileFetchedAt = fetchedAt }
        reload(); await refresh()
    }
    func setGoal(_ target: Int) throws {
        try GoalService(context: repository.context).change(to: target, settings: settings, now: Date())
        reload()
    }
    func enableMotion() async {
        settings.motionEnabled = true
        if settings.startedAt == nil { settings.startedAt = Date() }
        do { try repository.context.save() } catch { storageError = error.localizedDescription; return }
        await refresh()
    }
    func suspend() { provider.stop(); generation = UUID(); isRefreshing = false }
    func tick() async {
        let oldDay = boundaries.day(containing: now)
        now = Date()
        if oldDay != boundaries.day(containing: now) { await refresh() }
        await sync.perform(model: self)
    }
    func refresh() async {
        provider.stop(); generation = UUID()
        let captured = scope
        now = Date(); motionState = provider.state
        reload()
        guard settings.motionEnabled, motionState == .authorized || motionState == .notDetermined else { return }
        isRefreshing = true
        defer { if captured == scope { isRefreshing = false; Task { await sync.perform(model: self) } } }
        let todayInterval = boundaries.day(containing: now)
        for interval in boundaries.retrievableDays(now: now) {
            do {
                let reading = try await provider.query(interval, through: now)
                guard captured == scope else { return }
                try accept(reading, interval: interval, captured: captured)
                if interval == todayInterval { sensorError = nil }
            } catch {
                guard captured == scope else { return }
                sensorError = "Saved values may be stale. \(error.localizedDescription)"
            }
            motionState = provider.state
            if motionState == .denied || motionState == .restricted { break }
        }
        guard captured == scope, motionState == .authorized else { return }
        provider.start(todayInterval) { [weak self] result in
            guard let self, captured == self.scope else { return }
            // Never allow a cumulative old-day live stream to become today's total.
            guard self.boundaries.day(containing: Date()) == todayInterval else {
                Task { await self.refresh() }; return
            }
            switch result {
            case .success(let reading):
                do { try self.accept(reading, interval: todayInterval, captured: captured); self.sensorError = nil }
                catch { self.storageError = error.localizedDescription }
            case .failure(let error): self.sensorError = "Saved values may be stale. \(error.localizedDescription)"
            }
        }
    }
    func accept(_ reading: Measurement, interval: DayInterval, captured: ReadingContext) throws {
        if let snapshot = try repository.accept(reading, interval: interval, scope: captured, current: scope, synthetic: isDemo) {
            try sync.enqueueKnown(snapshot, model: self)
        }
        reload()
    }
}
