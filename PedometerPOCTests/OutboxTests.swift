import Foundation
import SwiftData
import Testing
@testable import PedometerPOC
struct OutboxTests {
    @Test @MainActor func revisionsOwnershipAndSyntheticIsolation() throws {
        let schema = Schema([PendingStepSync.self, RemoteCache.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let outbox = Outbox(context: ModelContext(container))
        let interval = DayBoundaryService(timezone: "UTC").day(containing: Date())
        let source = UUID(), membership = UUID()
        let snapshot = StepDaySnapshot(owner: "alice", source: "phone", interval: interval, reading: Measurement(steps: 500, measuredThrough: Date(), queriedAt: Date()), synthetic: false)
        try outbox.enqueue(owner: "alice", sourceID: source, snapshot: snapshot, membership: membership)
        snapshot.revision = 2; snapshot.steps = 450
        try outbox.enqueue(owner: "alice", sourceID: source, snapshot: snapshot, membership: membership)
        try outbox.acknowledge(SnapshotAck(membership_id: membership, day: interval.label, source_id: source, revision: 1, received_at: Date()), owner: "alice")
        #expect(try outbox.entries(owner: "alice").first?.revision == 2)
        #expect(try outbox.entries(owner: "bob").isEmpty)
        try outbox.acknowledge(SnapshotAck(membership_id: membership, day: interval.label, source_id: source, revision: 2, received_at: Date()), owner: "alice")
        try outbox.enqueue(owner: "alice", sourceID: source, snapshot: snapshot, membership: membership)
        #expect(try outbox.entries(owner: "alice").isEmpty)
        snapshot.synthetic = true
        #expect(throws: (any Error).self) { try outbox.enqueue(owner: "alice", sourceID: source, snapshot: snapshot, membership: membership) }
    }
    @Test @MainActor func retryIsBounded() {
        #expect(SyncCoordinator.retryDelay(attempt: 1, jitter: 1) == 10)
        #expect(SyncCoordinator.retryDelay(attempt: 100, jitter: 1) == 3600)
    }
}

struct PersistenceTests {
    @Test @MainActor func pendingWriteSurvivesReopeningDiskStore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let schema = Schema([PendingStepSync.self, RemoteCache.self])
        let configuration = ModelConfiguration(schema: schema, url: folder.appendingPathComponent("test.store"), cloudKitDatabase: .none)
        let interval = DayBoundaryService(timezone: "UTC").day(containing: Date())
        do {
            let store = try ModelContainer(for: schema, configurations: [configuration])
            let outbox = Outbox(context: ModelContext(store))
            let item = StepDaySnapshot(owner: "test-owner", source: "test-phone", interval: interval, reading: Measurement(steps: 123, measuredThrough: Date(), queriedAt: Date()), synthetic: false)
            try outbox.enqueue(owner: "test-owner", sourceID: UUID(), snapshot: item, membership: UUID())
        }
        let reopened = try ModelContainer(for: schema, configurations: [configuration])
        let pending = try Outbox(context: ModelContext(reopened)).entries(owner: "test-owner")
        #expect(pending.count == 1)
        #expect(try JSONDecoder().decode(SnapshotPayload.self, from: pending[0].payload).steps == 123)
    }
}
