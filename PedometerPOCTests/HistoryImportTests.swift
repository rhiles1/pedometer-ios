import Foundation
import SwiftData
import Testing
@testable import PedometerPOC

struct HistoryImportTests {
    let now = ISO8601DateFormatter().date(from: "2026-09-24T20:00:00Z")!
    func parse(_ csv: String) throws -> [HistoryImportRow] {
        try HistoryCSV.parse(Data(csv.utf8), timezone: "America/New_York", now: now)
    }

    @Test func quotedTotalsDuplicatesZeroAndDST() throws {
        let rows = try parse("\u{FEFF}date,steps,timezone\r\n2026-03-08,\"12,345\",America/New_York\r\n2026-03-08,12345,America/New_York\r\n2026-03-09,0,America/New_York\r\n")
        #expect(rows.count == 2)
        #expect(rows[0].steps == 12345)
        #expect(rows[0].interval.end.timeIntervalSince(rows[0].interval.start) == 23 * 3600)
        #expect(rows[1].steps == 0)
    }

    @Test(arguments: [
        "date,steps\n2026-09-24,100",
        "date,steps\n2027-01-01,100",
        "date,steps\n2026-02-30,100",
        "date,steps\n2026-01-01,-1",
        "date,steps\n2026-01-01,1.5",
        "date,steps\n2026-01-01,300001",
        "date,steps\n2026-01-01,",
        "date,steps\n2026-01-01,100\n2026-01-01,200",
        "date,steps,timezone\n2026-01-01,100,UTC",
        "date,steps\n2026-01-01,\"100",
        "date,steps\n2026-01-01,\"100\"oops",
        "date,date,steps\n2026-01-01,2026-01-01,100",
        "date,steps\n2026-01-01,1,000"
    ]) func invalidImportIsRejected(csv: String) {
        #expect(throws: (any Error).self) { try parse(csv) }
    }

    @Test @MainActor func repeatedImportsPreservePhoneHistoryAndNeverUpload() throws {
        let schema = Schema([StepDaySnapshot.self, PersonalSettings.self, PendingStepSync.self, RemoteCache.self])
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let repository = StepRepository(context: ModelContext(store))
        let settings = try repository.settings(owner: "alice")
        settings.timezone = "America/New_York"
        let rows = try parse("date,steps\n2026-01-01,12000\n2026-01-02,0")
        let phone = StepDaySnapshot(owner: "alice", source: "phone", interval: rows[0].interval,
            reading: Measurement(steps: 13000, measuredThrough: rows[0].interval.end, queriedAt: now), synthetic: false)
        repository.context.insert(phone); try repository.context.save()
        #expect(try HistoryImporter.apply(rows, repository: repository, owner: "alice", source: "phone", now: now) == 1)
        #expect(try HistoryImporter.apply(rows, repository: repository, owner: "alice", source: "phone", now: now) == 0)
        #expect(phone.steps == 13000 && !phone.isImported)
        let found = try repository.find(owner: "alice", source: "phone", interval: rows[1].interval)
        let imported = try #require(found)
        #expect(imported.steps == 0 && imported.isImported)
        #expect(settings.startedAt == now)
        #expect(try repository.all(owner: "bob", source: "phone", timezone: "America/New_York").isEmpty)
        let outbox = Outbox(context: repository.context)
        #expect(throws: (any Error).self) {
            try outbox.enqueue(owner: "alice", sourceID: UUID(), snapshot: imported, membership: UUID())
        }
        #expect(try outbox.entries(owner: "alice").isEmpty)
        settings.timezone = "UTC"
        #expect(throws: (any Error).self) {
            try HistoryImporter.apply(rows, repository: repository, owner: "alice", source: "phone", now: now)
        }
    }
}
