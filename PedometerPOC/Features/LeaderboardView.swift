import SwiftUI
import Charts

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
    @State private var period = "week"
    @State private var rows: [LeaderboardRow] = []
    @State private var error: String?
    @State private var loading = false
    @State private var weekDays: [GroupDay] = []
    @State private var requestID = UUID()
    var body: some View {
        Section("Leaderboard") {
            Picker("Ranking period", selection: $period) { Text("Today").tag("today"); Text("This Week").tag("week") }.pickerStyle(.segmented)
            Text(period == "week" ? "Monday through now · \(TimeZonePresentation.city(group.timezone))" : "Today · \(TimeZonePresentation.city(group.timezone))").font(.caption)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    Text(row.rank.map { "#\($0)" } ?? "—").font(.headline).frame(minWidth: 35)
                    PeerAvatar(model: model, path: row.avatar_path, name: row.display_name)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.display_name).font(.headline)
                        Text(row.steps.map { "\($0.formatted()) steps" } ?? "Not synced yet")
                        if period == "week" {
                            MemberWeekChart(days: weekDays.filter { $0.membership_id == row.membership_id },
                                            peak: max(1, weekDays.compactMap(\.steps).max() ?? 1))
                        }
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
        guard let repository = model.social.groupRepository else { return }
        let owner = model.owner, requestedPeriod = period, request = UUID()
        requestID = request; loading = true
        defer { if requestID == request { loading = false } }
        do {
            let value = try await repository.leaderboard(group: group.id, period: requestedPeriod)
            let series = requestedPeriod == "week" ? try await repository.weekDays(group: group.id) : []
            guard owner == model.owner, requestedPeriod == period, requestID == request, !Task.isCancelled else { return }
            rows = value; weekDays = series; error = nil
        } catch {
            guard owner == model.owner, requestedPeriod == period, requestID == request, !Task.isCancelled else { return }
            rows = []; weekDays = []; self.error = "Rankings unavailable. \(error.localizedDescription)"
        }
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
                if let path {
                    let fetched = try? await model.social.downloadAvatar(path)
                    if owner == model.owner && !Task.isCancelled { data = fetched }
                }
            }
    }
}

struct MemberWeekChart: View {
    let days: [GroupDay]
    let peak: Int
    var body: some View {
        if days.isEmpty {
            Text("Weekly history unavailable").font(.caption2).foregroundStyle(StepStyle.muted)
        } else {
            Chart {
                ForEach(days) { day in
                    if let steps = day.steps {
                        BarMark(x: .value("Day", day.day), y: .value("Steps", steps))
                            .foregroundStyle(StepStyle.green).cornerRadius(3)
                            .accessibilityLabel("\(day.day), \(steps) steps, \(day.coverage ?? "unknown") coverage")
                        if steps == 0 {
                            PointMark(x: .value("Day", day.day), y: .value("Steps", 0)).foregroundStyle(StepStyle.green).symbolSize(8)
                        }
                    }
                }
            }.chartXScale(domain: days.map(\.day)).chartYScale(domain: 0...max(1, peak))
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: days.map(\.day)) { axis in
                        AxisValueLabel { if let date = axis.as(String.self) { Text(weekday(date)).font(.system(size: 9)) } }
                    }
                }.frame(height: 82)
                .accessibilityLabel("Weekly daily steps. Blank days are unavailable or outside membership, not zero.")
            if days.allSatisfy({ $0.steps == nil }) {
                Text("Not synced this week").font(.caption2).foregroundStyle(StepStyle.muted)
            }
        }
    }
    private func weekday(_ label: String) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0); format.dateFormat = "yyyy-MM-dd"
        guard let date = format.date(from: label) else { return label }
        format.locale = .current; format.dateFormat = "EEEEE"
        return format.string(from: date)
    }
}
