import SwiftUI

/// Shared presentation only; goal and sensor values remain in the domain/store.
enum StepStyle {
    static let background = Color(red: 0.015, green: 0.075, blue: 0.025)
    static let surface = Color(red: 0.055, green: 0.13, blue: 0.075)
    static let green = Color(red: 0.18, green: 0.85, blue: 0.34)
    static let orange = Color(red: 1, green: 0.58, blue: 0.13)
    static let muted = Color(red: 0.65, green: 0.76, blue: 0.67)
    static func color(steps: Int, goal: Int?) -> Color {
        guard let goal else { return muted }
        return steps >= goal ? green : orange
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

/// Seven fixed calendar slots. Unknown readings never become zero-height data.
struct WeekBars: View {
    let model: AppModel
    var height: CGFloat = 245
    private var days: [DayInterval] { Array(model.boundaries.days(ending: model.now, count: 7).reversed()) }
    private var peak: Double {
        max(1, Double(days.compactMap { day in model.snapshots.first { $0.interval == day }?.steps }.max() ?? model.settings.goal))
    }
    private func weekday(_ day: DayInterval) -> String {
        let format = DateFormatter()
        format.timeZone = TimeZone(identifier: day.timezone)
        format.dateFormat = "EEE"
        return format.string(from: day.start)
    }
    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(days, id: \.label) { day in
                let reading = model.snapshots.first { $0.interval == day }
                let goal = model.goals.first { $0.label == day.label }?.target
                let color = reading.map { StepStyle.color(steps: $0.steps, goal: goal) } ?? StepStyle.muted
                VStack(spacing: 8) {
                    VStack(spacing: 5) {
                        Spacer(minLength: 0)
                        Text(reading.map { $0.steps.formatted() } ?? "—")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(color)
                        if let reading {
                            UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9)
                                .fill(color)
                                .frame(height: max(3, height * Double(reading.steps) / peak))
                                .overlay(alignment: .bottom) {
                                    if let goal, reading.steps >= goal, reading.steps > 0 {
                                        Image(systemName: "checkmark").font(.caption2.bold())
                                            .foregroundStyle(StepStyle.background).padding(.bottom, 9)
                                    }
                                }
                        } else {
                            RoundedRectangle(cornerRadius: 3).strokeBorder(StepStyle.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3]))
                                .frame(height: 12)
                        }
                    }.frame(height: height + 22)
                    Text(weekday(day)).font(.caption)
                        .foregroundStyle(day.label == model.boundaries.day(containing: model.now).label ? .white : StepStyle.muted)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.label), \(reading.map { "\($0.steps) steps" } ?? "No data")")
                .accessibilityValue(reading.map { value in
                    let result = goal.map { value.steps >= $0 ? "Goal reached" : "Below goal" } ?? "No goal assigned"
                    return "\(result), \(value.coverage) coverage"
                } ?? "Unknown, not zero")
            }
        }
    }
}
