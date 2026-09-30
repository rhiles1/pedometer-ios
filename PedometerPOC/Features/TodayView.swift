import SwiftUI

struct TodayView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    @State private var celebration: MilestoneCelebration?
    private struct CelebrationReading: Equatable {
        let key: String
        let steps: Int
        let goal: Int
    }
    private var celebrationReading: CelebrationReading? {
        model.today.map { CelebrationReading(key: $0.key, steps: $0.steps, goal: model.settings.goal) }
    }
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
                }
                hero
                weeklyChart
                trackingNotice
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28)
        }
        .stepSurface()
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await model.refresh() }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { replayConfetti() })
        .accessibilityAction(named: "Celebrate with confetti") { replayConfetti() }
        .overlay {
            if let celebration { MilestoneConfetti(celebration: celebration) }
        }
        .onAppear { isVisible = true; celebrateIfNeeded() }
        .onDisappear { isVisible = false; celebration = nil }
        .onChange(of: celebrationReading) { old, new in
            if old?.key != new?.key { celebration = nil }
            celebrateIfNeeded()
        }
        .onChange(of: model.isForeground) { _, active in if active { celebrateIfNeeded() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { celebrateIfNeeded() } else { celebration = nil }
        }
        .task(id: celebration?.id) {
            guard let celebration else { return }
            let haptic = UINotificationFeedbackGenerator()
            haptic.prepare()
            haptic.notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: celebration.message)
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self.celebration = nil
        }
    }
    private func replayConfetti() {
        guard isVisible, scenePhase == .active, model.isForeground else { return }
        let tier = StepMilestone.reached(steps: model.today?.steps ?? 0, goal: model.settings.goal)
        celebration = MilestoneCelebration(milestone: tier ?? .goal, goal: model.settings.goal,
                                          caption: tier == nil ? "Keep moving!" : nil)
    }
    private func celebrateIfNeeded() {
        guard isVisible, scenePhase == .active, model.isForeground,
              let day = model.today, day.interval == model.boundaries.day(containing: Date()) else { return }
        do {
            if let milestone = try StepMilestone.claim(day, goal: model.settings.goal, context: model.repository.context) {
                celebration = MilestoneCelebration(milestone: milestone, goal: model.settings.goal)
            }
        } catch { model.storageError = "Could not save your milestone. \(error.localizedDescription)" }
    }
    private var hero: some View {
        VStack(spacing: 5) {
            Text(model.today.map { $0.steps.formatted() } ?? "—")
                .font(.system(size: stepSize, weight: .medium, design: .rounded))
                .tracking(-4).lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(todayColor)
                .accessibilityLabel(model.today.map { "\($0.steps) steps today" } ?? "Steps unavailable")
            Text(model.today == nil ? (model.motionState == .unsupported ? "Steps unavailable on this device" : "Waiting for a phone reading") : "steps today")
                .font(.title3).foregroundStyle(StepStyle.muted)
            if model.settings.startedAt == nil {
                Text("Set your daily goal in Settings to begin.")
                    .font(.subheadline).foregroundStyle(StepStyle.muted).padding(.top, 10)
            }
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
                Label("\(model.currentStreak) day streak", systemImage: "flame.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(StepStyle.green)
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
                Text("Best streak · \(model.bestStreak) days   ·   \(recentReadings.count)/7 recorded")
                    .font(.caption).foregroundStyle(StepStyle.muted)
            }
        }
    }
    private var trackingNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.motionState != .authorized && model.motionState != .unsupported {
                Text(model.motionState.message).font(.subheadline)
            }
            if let error = model.sensorError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(StepStyle.orange)
            }
            if let error = model.storageError {
                Label(error, systemImage: "externaldrive.badge.exclamationmark").foregroundStyle(StepStyle.orange)
            }
            if model.motionState == .denied {
                Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
            } else if !model.settings.motionEnabled && model.motionState != .unsupported {
                Button("Enable Motion & Fitness") { Task { await model.enableMotion() } }
                    .buttonStyle(.borderedProminent).foregroundStyle(StepStyle.background).disabled(model.settings.startedAt == nil)
            }
        }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
    }
}
