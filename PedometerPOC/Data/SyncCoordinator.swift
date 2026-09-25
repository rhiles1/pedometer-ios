import Foundation
import SwiftData
import Observation
import Supabase

struct SnapshotPayload: Codable, Sendable {
    let membership_id: UUID
    let day: String
    let interval_start: Date
    let interval_end: Date
    let steps: Int
    let measured_through: Date
    let queried_at: Date
    let revision: Int
    let coverage: String
}
struct SnapshotAck: Decodable, Sendable {
    let membership_id: UUID
    let day: String
    let source_id: UUID
    let revision: Int
    let received_at: Date
}
struct PrimarySource: Codable, Sendable {
    let source_id: UUID?
    let can_upload: Bool
    let starts_after: Date?
}
struct SourceRegistration: Encodable { let p_installation_id: UUID; let p_device_token: String; let p_replace: Bool }
struct SnapshotBatch: Encodable { let p_source_id: UUID; let p_device_token: String; let p_batch: [SnapshotPayload] }

@Model final class PendingStepSync {
    @Attribute(.unique) var key: String
    var owner: String
    var sourceID: UUID
    var membershipID: UUID
    var day: String
    var revision: Int
    var payload: Data
    var attempts: Int
    var nextAttempt: Date
    var rejection: String?
    init(owner: String, sourceID: UUID, payload: SnapshotPayload) throws {
        key = "\(owner)|\(sourceID)|\(payload.membership_id)|\(payload.day)"
        self.owner = owner; self.sourceID = sourceID; membershipID = payload.membership_id; day = payload.day
        revision = payload.revision; self.payload = try JSONEncoder().encode(payload)
        attempts = 0; nextAttempt = .distantPast
    }
}
@Model final class RemoteCache {
    @Attribute(.unique) var key: String
    var owner: String
    var kind: String
    var data: Data
    var fetchedAt: Date
    init(owner: String, kind: String, data: Data) {
        self.owner = owner; self.kind = kind; self.data = data; key = "\(owner)|\(kind)"; fetchedAt = Date()
    }
}

@MainActor struct Outbox {
    let context: ModelContext
    func entries(owner: String) throws -> [PendingStepSync] {
        try context.fetch(FetchDescriptor(predicate: #Predicate<PendingStepSync> { $0.owner == owner }))
    }
    func enqueue(owner: String, sourceID: UUID, snapshot: StepDaySnapshot, membership: UUID) throws {
        guard !snapshot.synthetic, !snapshot.isImported, snapshot.owner == owner else { throw SensorFailure(message: "Only this account's real phone measurements can be shared. Imported history stays local.") }
        let receiptKey = "receipt.\(sourceID).\(membership).\(snapshot.label)"
        if let (acknowledged, _) = try cached(Int.self, owner: owner, kind: receiptKey), acknowledged >= snapshot.revision { return }
        let payload = SnapshotPayload(membership_id: membership, day: snapshot.label, interval_start: snapshot.start, interval_end: snapshot.end, steps: snapshot.steps, measured_through: snapshot.measuredThrough, queried_at: snapshot.queriedAt, revision: snapshot.revision, coverage: snapshot.coverage)
        let key = "\(owner)|\(sourceID)|\(membership)|\(snapshot.label)"
        if let prior = try context.fetch(FetchDescriptor(predicate: #Predicate<PendingStepSync> { $0.key == key })).first {
            guard prior.revision < payload.revision, prior.rejection == nil else { return }
            prior.payload = try JSONEncoder().encode(payload); prior.revision = payload.revision
            // Do not reset backoff on every sensor callback.
        } else { context.insert(try PendingStepSync(owner: owner, sourceID: sourceID, payload: payload)) }
        try context.save()
    }
    func acknowledge(_ ack: SnapshotAck, owner: String) throws {
        try cache(ack.revision, owner: owner, kind: "receipt.\(ack.source_id).\(ack.membership_id).\(ack.day)")
        for item in try entries(owner: owner) where item.membershipID == ack.membership_id && item.day == ack.day && item.sourceID == ack.source_id && item.revision <= ack.revision {
            context.delete(item)
        }
        try context.save()
    }
    func cache<T: Encodable>(_ value: T, owner: String, kind: String) throws {
        let key = "\(owner)|\(kind)"
        let data = try JSONEncoder().encode(value)
        if let existing = try context.fetch(FetchDescriptor(predicate: #Predicate<RemoteCache> { $0.key == key })).first {
            existing.data = data; existing.fetchedAt = Date()
        } else { context.insert(RemoteCache(owner: owner, kind: kind, data: data)) }
        try context.save()
    }
    func cached<T: Decodable>(_ type: T.Type, owner: String, kind: String) throws -> (T, Date)? {
        let key = "\(owner)|\(kind)"
        guard let item = try context.fetch(FetchDescriptor(predicate: #Predicate<RemoteCache> { $0.key == key })).first else { return nil }
        return (try JSONDecoder().decode(type, from: item.data), item.fetchedAt)
    }
}

@MainActor @Observable final class SyncCoordinator {
    var status = "Not shared"
    var lastSuccess: Date?
    var source: PrimarySource?
    var pendingCount = 0
    var isRunning = false
    private var lastAttempt = Date.distantPast
    private var activeOwner: String?
    private var retryAfter = Date.distantPast
    private var failures = 0

    func reset() {
        activeOwner = nil; source = nil; lastSuccess = nil; pendingCount = 0; status = "Not shared"
        lastAttempt = .distantPast; retryAfter = .distantPast; failures = 0
    }
    func proof(owner: String, installation: String) throws -> String {
        let store = SecureStore(), key = "source-proof.\(owner).\(installation)"
        if let bytes = try store.retrieve(key: key), let token = String(data: bytes, encoding: .utf8) { return token }
        let token = try SecureStore.randomToken(); try store.store(key: key, value: Data(token.utf8)); return token
    }
    func register(model: AppModel, replace: Bool = false) async throws -> PrimarySource {
        guard model.social.client != nil, let installation = UUID(uuidString: model.source), !model.isDemo, model.owner != "guest" else { throw SensorFailure(message: "Sign in to register this phone.") }
        let captured = model.scope
        let client = try await model.social.authorizedClient()
        let result: PrimarySource = try await client.rpc("register_primary_source", params: SourceRegistration(p_installation_id: installation, p_device_token: proof(owner: model.owner, installation: model.source), p_replace: replace)).execute().value
        guard captured == model.scope else { throw CancellationError() }
        source = result
        try Outbox(context: model.repository.context).cache(result, owner: model.owner, kind: "primary")
        return result
    }
    func perform(model: AppModel, force: Bool = false, collectSensors: Bool = true) async {
        guard !isRunning, !model.isDemo, model.owner != "guest", model.social.userID?.uuidString.lowercased() == model.owner,
              model.social.client != nil, model.social.profile != nil else { return }
        let owner = model.owner
        if activeOwner != owner { reset(); activeOwner = owner }
        let now = Date()
        guard force || (now.timeIntervalSince(lastAttempt) >= 60 && now >= retryAfter) else { return }
        isRunning = true; lastAttempt = now
        let captured = model.scope
        let outbox = Outbox(context: model.repository.context)
        defer { isRunning = false }
        do {
            // Offline collection uses previously authorized, owner-scoped metadata. Server rechecks every upload.
            if source == nil { source = try outbox.cached(PrimarySource.self, owner: owner, kind: "primary")?.0 }
            if collectSensors, let source { try await collect(model: model, groups: model.social.groups, primary: source, captured: captured, now: now) }
            guard captured == model.scope else { return }
            let primary = try await register(model: model)
            guard captured == model.scope else { return }
            guard primary.can_upload, let sourceID = primary.source_id else {
                status = "View only: another iPhone is primary. Replace it explicitly in Profile."; return
            }
            let client = try await model.social.authorizedClient()
            let groups: [WalkingGroup] = try await client.rpc("get_my_groups_with_photos").execute().value
            guard captured == model.scope else { return }
            model.social.groups = groups
            try outbox.cache(groups, owner: owner, kind: "groups")
            let active = Set(groups.map(\.membership_id))
            for item in try outbox.entries(owner: owner) where !active.contains(item.membershipID) || item.sourceID != sourceID {
                // Deliberate non-retryable handling; retain metadata to make rejection visible.
                item.rejection = "Membership ended or source replaced. This snapshot will not be uploaded."
            }
            try model.repository.context.save()
            if collectSensors { try await collect(model: model, groups: groups, primary: primary, captured: captured, now: now) }
            guard captured == model.scope else { return }
            // Send entries independently: one revoked membership must not block unrelated groups.
            for item in try outbox.entries(owner: owner) where item.rejection == nil && item.nextAttempt <= now {
                guard !Task.isCancelled, captured == model.scope, item.sourceID == sourceID else { return }
                let payload = try JSONDecoder().decode(SnapshotPayload.self, from: item.payload)
                do {
                    let acknowledgments: [SnapshotAck] = try await client.rpc("upsert_group_step_snapshots", params: SnapshotBatch(p_source_id: sourceID, p_device_token: proof(owner: owner, installation: model.source), p_batch: [payload])).execute().value
                    guard captured == model.scope else { return }
                    for ack in acknowledgments { try outbox.acknowledge(ack, owner: owner); lastSuccess = ack.received_at }
                } catch {
                    guard captured == model.scope else { return }
                    let text = error.localizedDescription
                    if ["membership_revoked","source_revoked","source_starts_next_midnight","ineligible_day","invalid_boundaries","invalid_measurement","overlapping_source"].contains(where: text.contains) {
                        item.rejection = text
                    } else {
                        item.attempts += 1
                        item.nextAttempt = Date().addingTimeInterval(Self.retryDelay(attempt: item.attempts))
                    }
                    try model.repository.context.save()
                    status = "Sync pending: \(text)"
                }
            }
            let entries = try outbox.entries(owner: owner)
            pendingCount = entries.filter { $0.rejection == nil }.count
            let rejected = entries.filter { $0.rejection != nil }.count
            status = rejected > 0 ? "\(rejected) snapshots rejected; \(pendingCount) pending. Refresh groups or primary-phone settings." : (pendingCount > 0 ? "\(pendingCount) snapshots pending" : (groups.isEmpty ? "Join a group to share steps" : "Shared snapshots are up to date"))
            failures = 0
        } catch {
            guard captured == model.scope else { return }
            failures += 1; retryAfter = Date().addingTimeInterval(Self.retryDelay(attempt: failures))
            pendingCount = (try? outbox.entries(owner: owner).filter { $0.rejection == nil }.count) ?? 0
            status = "Offline or cloud unavailable. Local steps are saved. \(error.localizedDescription)"
        }
    }
    func collect(model: AppModel, groups: [WalkingGroup], primary: PrimarySource, captured: ReadingContext, now: Date) async throws {
        guard primary.can_upload, let sourceID = primary.source_id else { return }
        let owner = captured.owner
        let outbox = Outbox(context: model.repository.context)
            var readings: [DayInterval: StepDaySnapshot] = [:]
            if model.settings.motionEnabled && model.provider.state == .authorized {
                for group in groups {
                    let boundary = DayBoundaryService(timezone: group.timezone)
                    for day in boundary.retrievableDays(now: now) where day.label >= group.eligible_from {
                        if let start = primary.starts_after, day.start <= boundary.day(containing: start).start { continue }
                        let interval = DayInterval(timezone: day.timezone, label: day.label, start: max(day.start, group.created_at), end: day.end)
                        guard interval.start < min(interval.end, now) else { continue }
                        let snapshot: StepDaySnapshot?
                        if let reused = readings[interval] { snapshot = reused }
                        else if let personal = model.snapshots.first(where: { $0.interval == interval && !$0.isImported }) { snapshot = personal; readings[interval] = personal }
                        else {
                            do {
                                let reading = try await model.provider.query(interval, through: now)
                                guard captured == model.scope else { return }
                                snapshot = try model.repository.accept(reading, interval: interval, scope: captured, current: model.scope, synthetic: false)
                                    ?? model.repository.find(owner: owner, source: model.source, interval: interval)
                                if let snapshot { readings[interval] = snapshot }
                            } catch { model.sensorError = "Some group intervals could not be refreshed. Saved values retained."; continue }
                        }
                        if let snapshot { try outbox.enqueue(owner: owner, sourceID: sourceID, snapshot: snapshot, membership: group.membership_id) }
                    }
                }
            }
    }
    func enqueueKnown(_ snapshot: StepDaySnapshot, model: AppModel) throws {
        guard !model.isDemo, !snapshot.isImported, model.owner != "guest", let primary = source, primary.can_upload, let sourceID = primary.source_id else { return }
        for group in model.social.groups {
            let boundary = DayBoundaryService(timezone: group.timezone)
            let day = boundary.day(containing: snapshot.start)
            guard snapshot.timezone == group.timezone, snapshot.label >= group.eligible_from,
                  snapshot.start == max(day.start, group.created_at), snapshot.end == day.end else { continue }
            if let starts = primary.starts_after, day.start <= boundary.day(containing: starts).start { continue }
            try Outbox(context: model.repository.context).enqueue(owner: model.owner, sourceID: sourceID, snapshot: snapshot, membership: group.membership_id)
        }
    }
    static func retryDelay(attempt: Int, jitter: Double = Double.random(in: 0.8...1.2)) -> TimeInterval {
        min(3600, pow(2, Double(min(attempt, 10))) * 5) * jitter
    }
}
