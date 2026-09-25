import Foundation
import Observation
import SwiftData
import Network
import UIKit
import Supabase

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
    var online = true
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var networkStarted = false
    @ObservationIgnored private var backgroundTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundID: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var todayQueryScope: ReadingContext?
    @ObservationIgnored private var liveInterval: DayInterval?
    private(set) var isForeground = true
    static let foregroundPollSeconds = 2
    var now = Date()
    var owner = "guest"
    var source: String
    var session = UUID()
    var generation = UUID()
    var boundaries: DayBoundaryService { DayBoundaryService(timezone: settings.timezone) }
    var scope: ReadingContext { ReadingContext(owner: owner, source: source, session: session, generation: generation) }
    var today: StepDaySnapshot? { snapshots.first { $0.label == boundaries.day(containing: now).label } }
    var isDemo: Bool { provider.isMock }
    func activityDay(_ interval: DayInterval) -> ActivityDay {
        ActivityDay(interval: interval, steps: snapshots.first { $0.interval == interval }?.steps,
                    savedGoal: goals.first { $0.label == interval.label }?.target, currentGoal: settings.goal)
    }
    var activityHistory: [ActivityDay] {
        let targets = Dictionary(uniqueKeysWithValues: goals.map { ($0.label, $0.target) })
        return snapshots.sorted { $0.start < $1.start }.map {
            ActivityDay(interval: $0.interval, steps: $0.steps, savedGoal: targets[$0.label], currentGoal: settings.goal)
        }
    }
    var currentStreak: Int { Streaks.current(in: activityHistory, today: boundaries.day(containing: now)) }
    var bestStreak: Int { Streaks.best(in: activityHistory) }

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
        let transitionSession = session
        let next = try repository.settings(owner: newOwner)
        var remote: RemoteSettings?
        var remoteChecked = newOwner == "guest"
        if newOwner != "guest" {
            do { remote = try await social.loadSettings(); remoteChecked = true }
            catch { social.error = "Using saved private settings; cloud settings could not be refreshed." }
        }
        guard session == transitionSession else { return }
        if next.startedAt == nil, let remote, TimeZone(identifier: remote.home_timezone) != nil {
            next.timezone = remote.home_timezone; next.goal = remote.daily_goal; next.startedAt = Date()
        }
        if associateGuest && newOwner != "guest" {
            let guest = try repository.settings(owner: "guest")
            let old = try repository.all(owner: "guest", source: source, timezone: guest.timezone)
            let existing = try repository.all(owner: newOwner, source: source, timezone: next.timezone)
            if !existing.isEmpty || (remote != nil && next.timezone != guest.timezone) || !remoteChecked {
                social.error = "Guest history was kept separate because this account already has history or a different home timezone."
            } else {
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
        }
        try repository.context.save()
        owner = newOwner; settings = next; sensorError = nil; snapshots = []; goals = []
        social.groups = []; social.profile = nil; social.avatar = nil
        let cache = Outbox(context: repository.context)
        if let (groups, _) = try cache.cached([WalkingGroup].self, owner: owner, kind: "groups") { social.groups = groups }
        if let (profile, fetchedAt) = try cache.cached(Profile.self, owner: owner, kind: "profile") { social.profile = profile; social.profileFetchedAt = fetchedAt }
        reload(); await refresh()
    }
    func signOut() async throws {
        suspend(); session = UUID(); sync.reset()
        try await social.signOut()
        try await switchOwner("guest")
    }
    func watchAuth() async {
        guard let client = social.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            if event == .signedOut && owner != "guest" {
                social.userID = nil; social.profile = nil; social.avatar = nil; social.groups = []
                do { try await switchOwner("guest") } catch { storageError = error.localizedDescription }
            }
        }
    }
    func startNetworkMonitoring() {
        guard !networkStarted else { return }; networkStarted = true
        network.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let restored = !self.online && reachable
                self.online = reachable
                if restored { await self.refresh(); await self.sync.perform(model: self, force: true) }
            }
        }
        network.start(queue: DispatchQueue(label: "Pedometer.connectivity"))
    }
    func enterBackground() {
        setForegroundActive(false)
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Flush saved step snapshots") { [weak self] in
            Task { @MainActor in self?.endBackground() }
        }
        backgroundTask = Task { [weak self] in
            guard let self else { return }
            await self.sync.perform(model: self, force: true, collectSensors: false)
            self.endBackground()
        }
    }
    func endBackground() {
        backgroundTask?.cancel(); backgroundTask = nil
        if backgroundID != .invalid { UIApplication.shared.endBackgroundTask(backgroundID); backgroundID = .invalid }
    }
    func exportHistory() throws -> URL {
        let values = try repository.all(owner: owner, source: source, timezone: settings.timezone)
        let rows = values.map { "\($0.label),\($0.timezone),\($0.steps),\($0.coverage),\($0.measuredThrough.ISO8601Format())" }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Pedometer-history-\(UUID().uuidString).csv")
        try ("date,timezone,steps,coverage,measured_through\n" + rows.joined(separator: "\n")).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    func deleteAccount(authorizationCode: String, eraseLocal: Bool) async throws {
        let deletedOwner = owner, capturedSession = session
        suspend()
        let client = try await social.authorizedClient()
        struct Request: Encodable { let confirm = "DELETE"; let authorization_code: String }
        struct Response: Decodable { let deleted: Bool }
        let response: Response = try await client.functions.invoke("delete-account", options: .init(body: Request(authorization_code: authorizationCode)))
        guard response.deleted, owner == deletedOwner, session == capturedSession else { throw SensorFailure(message: "Deletion result could not be confirmed for this session.") }
        if eraseLocal {
            let context = repository.context
            try context.delete(model: StepDaySnapshot.self, where: #Predicate { $0.owner == deletedOwner })
            try context.delete(model: GoalDaySnapshot.self, where: #Predicate { $0.owner == deletedOwner })
            try context.delete(model: PersonalSettings.self, where: #Predicate { $0.owner == deletedOwner })
        }
        try repository.context.delete(model: PendingStepSync.self, where: #Predicate { $0.owner == deletedOwner })
        try repository.context.delete(model: RemoteCache.self, where: #Predicate { $0.owner == deletedOwner })
        try repository.context.save()
        try await social.signOut()
        try await switchOwner("guest")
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
    func setForegroundActive(_ active: Bool) {
        isForeground = active
        if !active { suspend() }
    }
    func suspend() {
        provider.stop(); liveInterval = nil; todayQueryScope = nil
        generation = UUID(); isRefreshing = false
    }
    func tick() async {
        guard isForeground, !Task.isCancelled else { return }
        let oldDay = boundaries.day(containing: now)
        now = Date()
        if oldDay != boundaries.day(containing: now) || motionState != provider.state {
            await refresh()
        } else {
            await refreshToday()
        }
    }
    /// A short foreground query supplements the uninterrupted live stream.
    /// It never re-queries history or starts a network request on the fast loop.
    private func refreshToday() async {
        guard isForeground, !isRefreshing, todayQueryScope == nil,
              settings.motionEnabled, motionState == .authorized else { return }
        let captured = scope, interval = boundaries.day(containing: now)
        todayQueryScope = captured
        defer { if todayQueryScope == captured { todayQueryScope = nil } }
        startLive(interval, captured: captured)
        do {
            let reading = try await provider.query(interval, through: now)
            guard captured == scope, isForeground, !Task.isCancelled else { return }
            guard boundaries.day(containing: Date()) == interval else { await refresh(); return }
            try accept(reading, interval: interval, captured: captured)
            sensorError = nil
        } catch {
            guard captured == scope, isForeground, !Task.isCancelled else { return }
            sensorError = "Saved values may be stale. \(error.localizedDescription)"
        }
    }
    func refresh() async {
        guard isForeground, !Task.isCancelled else { return }
        suspend()
        let captured = scope
        now = Date(); motionState = provider.state
        reload()
        guard settings.motionEnabled, motionState == .authorized || motionState == .notDetermined else { return }
        isRefreshing = true
        defer { if captured == scope { isRefreshing = false; Task { await sync.perform(model: self) } } }
        let todayInterval = boundaries.day(containing: now)
        // Begin live delivery immediately; history retrieval must not delay it.
        if motionState == .authorized { startLive(todayInterval, captured: captured) }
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
            if motionState == .authorized { startLive(todayInterval, captured: captured) }
        }
        guard captured == scope, motionState == .authorized else { return }
        startLive(todayInterval, captured: captured)
    }
    private func startLive(_ todayInterval: DayInterval, captured: ReadingContext) {
        guard isForeground, captured == scope, liveInterval != todayInterval else { return }
        liveInterval = todayInterval
        provider.start(todayInterval) { [weak self] result in
            guard let self, self.isForeground, captured == self.scope else { return }
            // Never allow a cumulative old-day live stream to become today's total.
            guard self.boundaries.day(containing: Date()) == todayInterval else {
                Task { await self.refresh() }; return
            }
            switch result {
            case .success(let reading):
                do { try self.accept(reading, interval: todayInterval, captured: captured); self.sensorError = nil }
                catch { self.storageError = error.localizedDescription }
            case .failure(let error):
                self.liveInterval = nil // Retry the stream on the next foreground tick.
                self.sensorError = "Saved values may be stale. \(error.localizedDescription)"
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
