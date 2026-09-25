import SwiftUI
import Charts

struct HistoryView: View {
    @Bindable var model: AppModel
    @State private var count = 7
    @State private var showImport = false
    var days: [DayInterval] {
        count == 0 ? model.snapshots.map(\.interval).sorted { $0.start > $1.start } : model.boundaries.days(ending: model.now, count: count)
    }
    var recordedSteps: [Int] { days.compactMap { day in model.snapshots.first { $0.interval == day }?.steps } }
    var body: some View {
        List {
            Picker("History range", selection: $count) { Text("7 days").tag(7); Text("30 days").tag(30); Text("All").tag(0) }.pickerStyle(.segmented)
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text("RECORDED STEPS").font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(StepStyle.muted)
                    Text(recordedSteps.isEmpty ? "—" : recordedSteps.reduce(0, +).formatted())
                        .font(.system(size: 40, weight: .medium, design: .rounded)).foregroundStyle(StepStyle.green)
                    Text(count == 0 ? "All saved history" : "Last \(count) days · Saved on this iPhone").font(.caption).foregroundStyle(StepStyle.muted)
                }.padding(.vertical, 8)
                if count == 7 {
                    WeekBars(model: model, height: 160, chartBackground: StepStyle.surface).padding(.vertical, 12)
                } else if count == 30 {
                    Chart {
                        RuleMark(y: .value("Current goal", model.settings.goal))
                            .foregroundStyle(StepStyle.green.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .annotation(position: .top, alignment: .leading) { Text("Current goal").font(.caption2).foregroundStyle(StepStyle.muted) }
                        ForEach(Array(days.reversed()), id: \.label) { interval in
                        if let reading = model.snapshots.first(where: { $0.interval == interval }) {
                            let goal = model.activityDay(interval).goal
                            BarMark(x: .value("Date", interval.label), y: .value("Steps", reading.steps))
                                .foregroundStyle(StepStyle.color(steps: reading.steps, goal: goal))
                                .cornerRadius(3)
                                .accessibilityLabel("\(interval.label), \(reading.steps) steps")
                        }
                        }
                    }.chartXScale(domain: days.reversed().map(\.label)).chartXAxis(.hidden)
                        .chartYAxis { AxisMarks(position: .leading) }.frame(height: 180)
                        .accessibilityLabel("Daily steps. Missing days have no bar. See the list for coverage.")
                }
            }.listRowBackground(StepStyle.surface)
            Section {
                ForEach(days, id: \.label) { interval in
                    let reading = model.snapshots.first { $0.label == interval.label }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(interval.label).font(.headline)
                            Spacer()
                            Text(reading.map { "\($0.steps.formatted()) steps" } ?? "No data")
                                .foregroundStyle(reading.map { StepStyle.color(steps: $0.steps, goal: model.activityDay(interval).goal) } ?? StepStyle.muted)
                        }
                        if let reading {
                            if reading.isImported { Text("Imported · local history only").foregroundStyle(StepStyle.muted) }
                            let activity = model.activityDay(interval)
                            Text("\(activity.usesCurrentGoal ? "Current goal" : "Goal") \(activity.goal.formatted()) · \(activity.reached ? "Reached" : "Not reached")")
                            if !reading.isImported && reading.coverage != "complete" && interval.end <= model.now { Text("Partial coverage").foregroundStyle(.orange) }
                        } else {
                            Text(interval.start < model.now.addingTimeInterval(-604800) ? "Not saved; no longer retrievable from this iPhone" : "Not retrieved from this iPhone")
                                .foregroundStyle(.secondary)
                        }
                    }.font(.caption).accessibilityElement(children: .combine).listRowBackground(StepStyle.surface)
                }
            } header: { Text(TimeZonePresentation.name(model.settings.timezone)) } footer: {
                Text("Days before goal tracking are compared with your current goal. Saved historical goals stay unchanged. Gaps are unknown, not zero. Saved history stays on this phone; cloud sharing is not a full history backup.")
            }
        }.navigationTitle("History").stepSurface().refreshable { await model.refresh() }
            .toolbar { Button("Import history", systemImage: "square.and.arrow.down") { showImport = true } }
            .sheet(isPresented: $showImport) { HistoryImportView(model: model) }
    }
}
