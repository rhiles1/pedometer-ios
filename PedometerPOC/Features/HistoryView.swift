import SwiftUI
import Charts

struct HistoryView: View {
    @Bindable var model: AppModel
    @State private var count = 7
    var days: [DayInterval] { model.boundaries.days(ending: model.now, count: count) }
    var recordedSteps: [Int] { days.compactMap { day in model.snapshots.first { $0.interval == day }?.steps } }
    var body: some View {
        List {
            Picker("History range", selection: $count) { Text("7 days").tag(7); Text("30 days").tag(30) }.pickerStyle(.segmented)
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text("RECORDED STEPS").font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(StepStyle.muted)
                    Text(recordedSteps.isEmpty ? "—" : recordedSteps.reduce(0, +).formatted())
                        .font(.system(size: 40, weight: .medium, design: .rounded)).foregroundStyle(StepStyle.green)
                    Text("Last \(count) days · Saved on this iPhone").font(.caption).foregroundStyle(StepStyle.muted)
                }.padding(.vertical, 8)
                if count == 7 {
                    WeekBars(model: model, height: 160).padding(.vertical, 12)
                } else {
                    Chart(days.reversed(), id: \.label) { interval in
                        if let reading = model.snapshots.first(where: { $0.interval == interval }) {
                            let goal = model.goals.first { $0.label == interval.label }?.target
                            BarMark(x: .value("Date", interval.label), y: .value("Steps", reading.steps))
                                .foregroundStyle(StepStyle.color(steps: reading.steps, goal: goal))
                                .cornerRadius(3)
                                .accessibilityLabel("\(interval.label), \(reading.steps) steps")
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
                                .foregroundStyle(reading.map { StepStyle.color(steps: $0.steps, goal: model.goals.first { goal in goal.label == interval.label }?.target) } ?? StepStyle.muted)
                        }
                        if let reading {
                            let goal = model.goals.first { $0.label == interval.label }?.target
                            if let goal {
                                Text("Goal \(goal.formatted()) · \(reading.steps >= goal ? "Reached" : "Not reached")")
                            } else { Text("Before goal tracking · No goal assigned") }
                            if reading.coverage != "complete" && interval.end <= model.now { Text("Partial coverage").foregroundStyle(.orange) }
                        } else {
                            Text(interval.start < model.now.addingTimeInterval(-604800) ? "Not saved; no longer retrievable from this iPhone" : "Not retrieved from this iPhone")
                                .foregroundStyle(.secondary)
                        }
                    }.font(.caption).accessibilityElement(children: .combine).listRowBackground(StepStyle.surface)
                }
            } header: { Text(model.settings.timezone) } footer: {
                Text("Gaps are unknown, not zero. Saved history stays on this phone. Uninstalling can lose older history; cloud sharing is not a full history backup.")
            }
        }.navigationTitle("History").stepSurface().refreshable { await model.refresh() }
    }
}

struct GoalEditor: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var target = "10000"
    @State private var timezone = TimeZone.current.identifier
    @State private var error: String?
    @FocusState private var customFocused: Bool
    var presets: some View {
        ForEach([5000, 8000, 10000, 15000, 20000, 30000], id: \.self) { value in
            Button(value.formatted()) { target = String(value); customFocused = false }
                .buttonStyle(.bordered)
                .tint(target == String(value) ? StepStyle.green : StepStyle.muted)
                .frame(maxWidth: .infinity)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Your daily goal") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 10) { presets }
                    Button("Custom", systemImage: "pencil") { customFocused = true }
                    HStack {
                        Text("Custom goal")
                        TextField("Steps", text: $target).keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing).focused($customFocused)
                            .accessibilityLabel("Custom goal in steps").accessibilityIdentifier("goalInput")
                    }
                    Text("10,000 is the default. Choose the daily goal that works for you.").font(.footnote)
                }
                Section("Your day") {
                    if model.settings.startedAt == nil {
                        Picker("Home timezone", selection: $timezone) {
                            ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                        }
                    } else { Text(model.settings.timezone) }
                    Text("Your home timezone stays fixed for this POC, including when you travel. Goal changes affect today and future days.").font(.footnote)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("Personal goal").stepSurface().toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = Int(target), (1...Int(Int32.max)).contains(value) else { error = "Enter a positive whole number."; return }
                        if model.settings.startedAt == nil { model.settings.timezone = timezone }
                        do { try model.setGoal(value); dismiss() } catch { self.error = error.localizedDescription }
                    }.accessibilityIdentifier("saveGoal")
                }
            }
            .onAppear { target = String(model.settings.goal); timezone = model.settings.timezone }
        }
    }
}
