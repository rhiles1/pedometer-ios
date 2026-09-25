import SwiftUI

extension StepMilestone {
    var palette: [Color] {
        switch self {
        case .tenThousand: [StepStyle.green, Color.mint, Color.yellow, Color.white]
        case .twentyThousand: [Color.cyan, Color.blue, Color.teal, Color.white]
        case .thirtyThousand: [Color.purple, Color.pink, Color.orange, Color.yellow]
        }
    }
    var message: String { "\(rawValue.formatted()) steps!" }
}

struct MilestoneCelebration: Identifiable {
    let id = UUID()
    let milestone: StepMilestone
    let startedAt = Date()
    var caption: String? = nil
    var message: String { caption ?? milestone.message }
}

/// Bounded, decorative particles only. This view never creates step readings.
struct MilestoneConfetti: View {
    let celebration: MilestoneCelebration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    Canvas { context, size in
                        let elapsed = max(0, timeline.date.timeIntervalSince(celebration.startedAt))
                        let colors = celebration.milestone.palette
                        for index in 0..<110 {
                            let delay = Double(index % 11) * 0.055
                            let age = elapsed - delay
                            guard age >= 0, age < 3.6 else { continue }
                            let seed = Double((index * 73 + 19) % 101) / 100
                            let origin = Double((index * 37 + 7) % 113) / 112
                            let x = origin * size.width + sin(age * 3 + Double(index)) * (14 + seed * 25)
                            let y = -25 + age * (95 + seed * 95) + age * age * 48
                            var particle = context
                            particle.opacity = min(1, max(0, (3.6 - age) / 0.7))
                            particle.translateBy(x: x, y: y)
                            particle.rotate(by: .radians(age * (3 + seed * 6) + Double(index)))
                            particle.scaleBy(x: 1, y: 0.35 + abs(cos(age * 5 + Double(index))) * 0.65)
                            let rect = CGRect(x: -3, y: -5, width: 5 + seed * 4, height: 9 + seed * 6)
                            let shape = index.isMultiple(of: 5) ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 1)
                            particle.fill(shape, with: .color(colors[index % colors.count]))
                        }
                    }
                }.clipped()
            }
            Label(celebration.message, systemImage: "sparkles")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(celebration.milestone.palette[0])
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(StepStyle.surface.opacity(0.96), in: Capsule())
                .overlay(Capsule().strokeBorder(celebration.milestone.palette[0].opacity(0.5)))
                .padding(.top, 72)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true) // Announced once by Today; never takes navigation focus.
    }
}

#Preview("10k · Green") { MilestoneConfetti(celebration: .init(milestone: .tenThousand)).background(StepStyle.background) }
#Preview("20k · Blue") { MilestoneConfetti(celebration: .init(milestone: .twentyThousand)).background(StepStyle.background) }
#Preview("30k · Purple & gold") { MilestoneConfetti(celebration: .init(milestone: .thirtyThousand)).background(StepStyle.background) }
