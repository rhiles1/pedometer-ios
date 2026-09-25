import SwiftUI

/// Shared presentation only; goal and sensor values remain in the domain/store.
enum StepStyle {
    static let background = Color(red: 0.015, green: 0.075, blue: 0.025)
    static let surface = Color(red: 0.055, green: 0.13, blue: 0.075)
    static let green = Color(red: 0.18, green: 0.85, blue: 0.34)
    static let orange = Color(red: 1, green: 0.58, blue: 0.13)
    static let red = Color(red: 1, green: 0.29, blue: 0.32)
    static let yellow = Color(red: 1, green: 0.83, blue: 0.18)
    static let muted = Color(red: 0.65, green: 0.76, blue: 0.67)
    static func color(steps: Int, goal: Int?) -> Color {
        guard let goal else { return muted }
        switch GoalProgress.level(steps: steps, goal: goal) {
        case .low: return red
        case .building: return orange
        case .close: return yellow
        case .reached: return green
        }
    }
}

struct StepSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(StepStyle.background)
            .toolbarBackground(StepStyle.background, for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
    }
}
extension View {
    func stepSurface() -> some View { modifier(StepSurface()) }
}

/// Fixed calendar slots, a goal reference at each day's target, and streak brackets.
struct WeekBars: View {
    let model: AppModel
    var height: CGFloat = 245
    var chartBackground: Color = StepStyle.background
    private let spacing: CGFloat = 6
    private var days: [ActivityDay] { model.boundaries.days(ending: model.now, count: 7).reversed().map(model.activityDay) }
    private var peak: Double { Double(max(1, days.map { max($0.steps ?? 0, $0.goal) }.max() ?? 1)) }
    private var runs: [StreakRun] { Streaks.runs(in: days).filter { $0.count >= 2 } }
    private func weekday(_ day: DayInterval) -> String {
        let format = DateFormatter()
        format.timeZone = TimeZone(identifier: day.timezone)
        format.dateFormat = "EEE"
        return format.string(from: day.start)
    }
    var body: some View {
        VStack(spacing: 8) {
            if !runs.isEmpty {
                GeometryReader { geometry in
                    let pitch = (geometry.size.width + spacing) / 7
                    ForEach(runs, id: \.start) { run in
                        let left = CGFloat(run.start) * pitch + 1
                        let width = CGFloat(run.count) * pitch - spacing - 2
                        Path { path in
                            path.move(to: CGPoint(x: left, y: 25))
                            path.addQuadCurve(to: CGPoint(x: left + 8, y: 13), control: CGPoint(x: left, y: 13))
                            path.addLine(to: CGPoint(x: left + width - 8, y: 13))
                            path.addQuadCurve(to: CGPoint(x: left + width, y: 25), control: CGPoint(x: left + width, y: 13))
                        }.stroke(StepStyle.green, lineWidth: 1.5)
                        Text("\(run.count) days").font(.caption.weight(.semibold))
                            .foregroundStyle(StepStyle.green).padding(.horizontal, 5).background(chartBackground)
                            .position(x: left + width / 2, y: 13)
                    }
                }.frame(height: 28).accessibilityElement(children: .ignore)
                    .accessibilityLabel(runs.map { "\($0.count) consecutive days at goal" }.joined(separator: ", "))
            }
            GeometryReader { geometry in
                let pitch = (geometry.size.width + spacing) / 7
                let baseline = height + 24
                ZStack(alignment: .topLeading) {
                    // The line steps when saved historical goals differ; it never lies
                    // about which target was used to color a bar.
                    Path { path in
                        for index in days.indices {
                            let y = baseline - height * Double(days[index].goal) / peak
                            let left = CGFloat(index) * pitch
                            if index == 0 { path.move(to: CGPoint(x: 0, y: y)) }
                            else { path.addLine(to: CGPoint(x: left, y: y)) }
                            path.addLine(to: CGPoint(x: min(geometry.size.width, left + pitch), y: y))
                        }
                    }.stroke(StepStyle.green.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .accessibilityHidden(true)
                    HStack(alignment: .bottom, spacing: spacing) {
                        ForEach(days, id: \.interval.label) { day in
                            let color = day.steps.map { StepStyle.color(steps: $0, goal: day.goal) } ?? StepStyle.muted
                            VStack(spacing: 5) {
                                Text(day.steps.map { $0.formatted() } ?? "—")
                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(color)
                                if let steps = day.steps {
                                    UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9)
                                        .fill(color).frame(height: max(3, height * Double(steps) / peak))
                                        .overlay(alignment: .bottom) {
                                            if day.reached {
                                                Image(systemName: "checkmark").font(.caption2.bold())
                                                    .foregroundStyle(StepStyle.background).padding(.bottom, 9)
                                            }
                                        }
                                } else {
                                    RoundedRectangle(cornerRadius: 3).strokeBorder(StepStyle.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3]))
                                        .frame(height: 12)
                                }
                            }.frame(maxWidth: .infinity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(day.interval.label), \(day.steps.map { "\($0) steps" } ?? "No data")")
                                .accessibilityValue(day.steps == nil ? "Unknown, not zero" : "\(day.reached ? "Goal reached" : "Below goal"), \(day.goal) step \(day.usesCurrentGoal ? "current comparison goal" : "saved goal")")
                        }
                    }.frame(height: baseline, alignment: .bottom)
                }
            }.frame(height: height + 24)
            HStack(spacing: spacing) {
                ForEach(days, id: \.interval.label) { day in
                    Text(weekday(day.interval)).font(.caption)
                        .foregroundStyle(day.interval.label == model.boundaries.day(containing: model.now).label ? .white : StepStyle.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 6) {
                Line().stroke(StepStyle.green.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(width: 18, height: 1)
                Text(Set(days.map(\.goal)).count == 1 ? "Goal · \(days.first!.goal.formatted())" : "Daily goals · Today \(model.settings.goal.formatted())")
                    .font(.caption2.weight(.medium)).foregroundStyle(StepStyle.muted)
                Spacer()
            }.padding(.top, 2)
        }
    }
    private struct Line: Shape {
        func path(in rect: CGRect) -> Path { Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) } }
    }
}
