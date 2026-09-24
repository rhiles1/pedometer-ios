import SwiftUI

struct LeaderboardRow: Decodable, Identifiable, Sendable {
    var id: UUID { membership_id }
    let membership_id: UUID
    let user_id: UUID
    let display_name: String
    let avatar_path: String?
    let steps: Int?
    let rank: Int?
    let measured_through: Date?
    let received_at: Date?
    let days_received: Int
    let days_expected: Int
    let incomplete_days: Int
}

struct LeaderboardView: View {
    @Bindable var model: AppModel
    let group: WalkingGroup
    @State private var period = "today"
    @State private var rows: [LeaderboardRow] = []
    @State private var error: String?
    @State private var loading = false
    var body: some View {
        Section("Rankings · raw steps") {
            Picker("Ranking period", selection: $period) { Text("Today").tag("today"); Text("This Week").tag("week") }.pickerStyle(.segmented)
            Text(period == "week" ? "Monday through now · \(group.timezone)" : "Today · \(group.timezone)").font(.caption)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    Text(row.rank.map { "#\($0)" } ?? "—").font(.headline).frame(minWidth: 35)
                    PeerAvatar(model: model, path: row.avatar_path, name: row.display_name)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.display_name).font(.headline)
                        Text(row.steps.map { "\($0.formatted()) steps" } ?? "Not synced yet")
                        if let measured = row.measured_through {
                            Text("Measured \(measured, style: .relative) ago").font(.caption).foregroundStyle(.secondary)
                        }
                        if row.days_received < row.days_expected || row.incomplete_days > 0 {
                            Text("Incomplete: \(row.days_received)/\(row.days_expected) days received\(row.incomplete_days > 0 ? "; \(row.incomplete_days) partial" : "")").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }.accessibilityElement(children: .combine)
            }
            if rows.isEmpty && !loading && error == nil { Text("No ranked measurements yet.") }
            if loading { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            Button("Sync my steps & refresh rankings") { Task { await model.sync.perform(model: model, force: true); await load() } }
            Text(model.sync.status).font(.caption)
            Text("Friends update when their phones upload. Refreshing this list cannot wake their phones. Late uploads may change rankings.").font(.footnote).foregroundStyle(.secondary)
        }
        .task(id: period) { await load() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }; await load()
            }
        }
        .onChange(of: model.sync.lastSuccess) { _, _ in Task { await load() } }
    }
    func load() async {
        guard let client = model.social.client else { return }
        let owner = model.owner, requestedPeriod = period
        loading = true
        defer { loading = false }
        do {
            let value: [LeaderboardRow] = try await client.rpc("get_group_leaderboard", params: ["p_group_id": group.id.uuidString, "p_period": requestedPeriod]).execute().value
            guard owner == model.owner, requestedPeriod == period else { return }
            rows = value; error = nil
        } catch { rows = []; self.error = "Rankings unavailable. \(error.localizedDescription)" }
    }
}

struct PeerAvatar: View {
    let model: AppModel
    let path: String?
    let name: String
    @State private var data: Data?
    var body: some View {
        AvatarView(data: data, name: name)
            .task(id: path) {
                data = nil
                let owner = model.owner
                if let path, let client = model.social.client {
                    let fetched = try? await client.storage.from("avatars").download(path: path)
                    if owner == model.owner { data = fetched }
                }
            }
    }
}
