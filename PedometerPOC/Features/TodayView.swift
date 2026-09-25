import SwiftUI

struct TodayView: View {
    @Bindable var model: AppModel
    let showHistory: () -> Void
    @State private var showGoal = false
    @ScaledMetric(relativeTo: .largeTitle) private var stepSize = 108
    private var todayColor: Color {
        model.today.map { StepStyle.color(steps: $0.steps, goal: model.settings.goal) } ?? StepStyle.green
    }
    private var recentReadings: [StepDaySnapshot] {
        let days = model.boundaries.days(ending: model.now, count: 7)
        return model.snapshots.filter { days.contains($0.interval) }
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack {
                    Text("Pedometer").font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("View history", systemImage: "chart.xyaxis.line") { showHistory() }
                        .labelStyle(.iconOnly).font(.title3)
                        .frame(width: 44, height: 44)
                        .background(StepStyle.surface, in: Circle())
                        .overlay(Circle().strokeBorder(StepStyle.green.opacity(0.2)))
                }
                hero
                weeklyChart
                status
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28)
        }
        .stepSurface()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showGoal) { GoalEditor(model: model) }
        .refreshable { await model.refresh() }
    }
    private var hero: some View {
        VStack(spacing: 5) {
            Text("TODAY").font(.caption.weight(.bold)).tracking(3).foregroundStyle(StepStyle.muted)
            Text(model.today.map { $0.steps.formatted() } ?? "—")
                .font(.system(size: stepSize, weight: .medium, design: .rounded))
                .tracking(-4).lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(todayColor)
                .accessibilityLabel(model.today.map { "\($0.steps) steps today" } ?? "Steps unavailable")
            Text(model.today == nil ? (model.motionState == .unsupported ? "Steps unavailable on this device" : "Waiting for a phone reading") : "steps today")
                .font(.title3).foregroundStyle(StepStyle.muted)
            Button { showGoal = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: model.today.map { $0.steps >= model.settings.goal } == true ? "checkmark.circle.fill" : "scope")
                    Text(model.settings.startedAt == nil ? "Choose goal & home timezone" : "\(model.settings.goal.formatted()) daily goal")
                    Image(systemName: "chevron.right").font(.caption2.bold())
                }.font(.subheadline.weight(.semibold)).padding(.vertical, 11).padding(.horizontal, 16)
                    .background(StepStyle.surface, in: Capsule())
            }
            .accessibilityLabel(model.settings.startedAt == nil ? "Choose goal & home timezone" : "Edit personal goal")
            .padding(.top, 10)
            if let day = model.today {
                Text(day.steps >= model.settings.goal
                     ? "Goal reached · \(Int((Double(day.steps) / Double(model.settings.goal) * 100).rounded()))%"
                     : "\(max(0, model.settings.goal - day.steps).formatted()) steps to go")
                    .font(.subheadline.weight(.medium)).foregroundStyle(todayColor).padding(.top, 5)
            }
        }.frame(maxWidth: .infinity)
    }
    private var weeklyChart: some View {
        VStack(spacing: 16) {
            HStack {
                Text("LAST 7 DAYS").font(.caption.weight(.bold)).tracking(1.5)
                Spacer()
                Text("\(recentReadings.count)/7 recorded").font(.caption)
            }.foregroundStyle(StepStyle.muted)
            WeekBars(model: model, height: 215)
            HStack(spacing: 8) {
                Rectangle().fill(StepStyle.green.opacity(0.45)).frame(width: 20, height: 1)
                Text(recentReadings.isEmpty ? "No readings recorded" : "\(recentReadings.reduce(0) { $0 + $1.steps }.formatted()) recorded steps")
                    .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(StepStyle.green)
                Rectangle().fill(StepStyle.green.opacity(0.45)).frame(width: 20, height: 1)
            }
            if recentReadings.isEmpty {
                Text("No saved readings yet. Gaps are unknown, not zero.").font(.caption).foregroundStyle(StepStyle.muted)
            } else {
                Text("✓ Goal reached  ·  Orange: below goal  ·  Gray: no goal")
                    .font(.caption2).foregroundStyle(StepStyle.muted)
            }
        }
    }
    private var status: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(model.isDemo ? "Demo readings · not live measurements" : "This iPhone only", systemImage: "iphone")
                .font(.subheadline.weight(.semibold))
            if model.motionState != .authorized { Text(model.motionState.message).font(.subheadline) }
            if let day = model.today {
                Text("Measured through \(day.measuredThrough.formatted(date: .omitted, time: .shortened)) · \(model.settings.timezone)")
                    .font(.caption).foregroundStyle(StepStyle.muted)
            }
            if !model.online { Label("Offline · local tracking continues", systemImage: "wifi.slash") }
            if model.social.userID != nil {
                Label(model.sync.status, systemImage: "icloud")
                if let synced = model.sync.lastSuccess { Text("Cloud accepted \(synced.formatted(date: .omitted, time: .shortened))").font(.caption) }
            }
            if let error = model.sensorError { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(StepStyle.orange) }
            if let error = model.storageError { Label(error, systemImage: "externaldrive.badge.exclamationmark").foregroundStyle(StepStyle.orange) }
            if !model.settings.motionEnabled {
                Button("Enable Motion & Fitness") { Task { await model.enableMotion() } }
                    .buttonStyle(.borderedProminent).foregroundStyle(StepStyle.background).disabled(model.settings.startedAt == nil)
            } else if model.motionState == .denied {
                Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
            } else {
                Button("Refresh steps", systemImage: "arrow.clockwise") { Task { await model.refresh() } }.disabled(model.isRefreshing)
            }
            Text("Open regularly to preserve history. Your iPhone keeps about seven days available for retrieval.")
                .font(.caption).foregroundStyle(StepStyle.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(StepStyle.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}
