import ShuaCrewCore
import SwiftUI

/// The plan Shua shows before a longer job. Until it starts you can strike a step out or move one up; after that it
/// stays as a checklist that ticks along with the work.
struct PlanCardView: View {
    @ObservedObject var m: NotchModel
    var plan: PlanEdit
    var title: String
    var locked: Bool
    /// The step Shua is on (1-based), once it's running.
    var at: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "list.bullet.clipboard.fill").foregroundStyle(Theme.accent)
                Text(title.isEmpty ? "The plan" : title).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 6)
                Text(plan.summary).font(Theme.font(11, .medium)).foregroundStyle(Theme.ink.opacity(0.55))
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(plan.steps.enumerated()), id: \.element.id) { i, s in
                    HStack(spacing: 8) {
                        mark(i, s).frame(width: 18, height: 18)
                        Text(s.text).font(Theme.font(12.5)).foregroundStyle(Theme.ink.opacity(s.on ? 0.92 : 0.38)).strikethrough(!s.on)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if !locked {
                            if i > 0 {
                                Button { m.editPlan { $0.moveUp(s.id) } } label: { Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)) }
                                    .buttonStyle(.plain).foregroundStyle(Theme.ink.opacity(0.5)).help("Do this one earlier")
                            }
                            Button { m.editPlan { $0.toggle(s.id) } } label: { Image(systemName: s.on ? "minus.circle" : "arrow.uturn.backward.circle").font(.system(size: 13)) }
                                .buttonStyle(.plain).foregroundStyle(Theme.ink.opacity(0.55)).help(s.on ? "Skip this step" : "Put it back")
                        }
                    }
                }
            }
            if !locked {
                HStack(spacing: 8) {
                    if let until = m.planDeadline {
                        TimelineView(.periodic(from: .now, by: 1)) { t in
                            Text("Starts in \(max(0, Int(until.timeIntervalSince(t.date).rounded(.up)))) s").font(Theme.font(11.5, .medium)).monospacedDigit().foregroundStyle(Theme.ink.opacity(0.55))
                        }
                    } else {
                        Text("Starts when you say go").font(Theme.font(11.5, .medium)).foregroundStyle(Theme.ink.opacity(0.55))
                    }
                    Spacer()
                    Button("Stop") { m.decidePlan(false) }.buttonStyle(PillStyle(primary: false))
                    Button("Go") { m.decidePlan(true) }.buttonStyle(PillStyle(primary: true))
                }
            }
        }
        .padding(12)
        .glass(16, tint: Theme.accent, selected: !locked)
    }

    @ViewBuilder private func mark(_ i: Int, _ s: PlanEdit.Step) -> some View {
        let n = plan.steps.prefix(i + 1).filter(\.on).count // its number among the steps still on
        if !s.on {
            Image(systemName: "minus").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink.opacity(0.3))
        } else if locked, let at, n < at {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Theme.accent)
        } else {
            Text("\(n)").font(Theme.font(10.5, .bold)).monospacedDigit().foregroundStyle(locked && at == n ? Color.black : Theme.ink.opacity(0.7))
                .frame(width: 18, height: 18).background(Circle().fill(locked && at == n ? Theme.accent : Color.white.opacity(0.09)))
        }
    }
}

/// The end-of-job check: what Shua actually saw when it looked, or the step that didn't take.
struct CheckBadge: View {
    var check: NotchModel.Check
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: check.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill").font(.system(size: 14))
                .foregroundStyle(check.ok ? Color.green : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.ok ? "Checked" : (check.missed.isEmpty ? "Didn't fully work" : "Didn't take: \(check.missed)")).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !check.saw.isEmpty {
                    Text(check.saw).font(Theme.font(11.5)).foregroundStyle(Theme.ink.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .glass(12, level: .inset)
    }
}

/// A rule Shua just took from your "no".
struct LessonChip: View {
    var text: String
    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "brain.head.profile").font(.system(size: 12)).foregroundStyle(Theme.accent)
            Text("Noted: \(text)").font(Theme.font(11.5)).foregroundStyle(Theme.ink.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .glass(12, level: .inset)
    }
}

/// The second opinion on a confirm card: a small model's one-line read of the action against what you asked.
struct OpinionLine: View {
    var opinion: NotchModel.Opinion?
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            if let o = opinion {
                Image(systemName: o.risk == "high" ? "exclamationmark.octagon.fill" : o.risk == "medium" ? "exclamationmark.circle.fill" : "checkmark.shield.fill")
                    .font(.system(size: 11.5)).foregroundStyle(o.risk == "high" ? Color.red : o.risk == "medium" ? Color.orange : Color.green)
                Text("Second opinion: \(o.note)").font(Theme.font(11.5)).foregroundStyle(Theme.ink.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "eyes").font(.system(size: 11)).foregroundStyle(Theme.ink.opacity(0.45))
                Text("Getting a second opinion…").font(Theme.font(11.5)).foregroundStyle(Theme.ink.opacity(0.45))
            }
            Spacer(minLength: 0)
        }
    }
}
