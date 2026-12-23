import SwiftUI

/// The remaining time, counting by itself. As wide as its longest value, so neighbours don't move as it counts.
private struct Countdown: View {
    let timer: CookTimer

    var body: some View {
        Text(DurationText.clock(timer.duration)).hidden()
            .overlay(alignment: .trailing) {
                Text(timerInterval: Date.now...max(timer.endDate, .now.addingTimeInterval(1)), countsDown: true)
                    .multilineTextAlignment(.trailing)
            }
            .monospacedDigit().lineLimit(1)
    }
}

/// Goes to the step the timer was started on, and offers to cancel it.
private struct TimerActions: ViewModifier {
    let timer: CookTimer
    let center: TimerCenter
    let coordinator: CookingCoordinator

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Go to step \(timer.stepIndex + 1)", systemImage: "arrow.turn.down.right") { coordinator.show(timer) }
                Button("Cancel timer", systemImage: "xmark", role: .destructive) { center.dismiss(timer.id) }
            }
            .accessibilityAction(named: "Cancel timer") { center.dismiss(timer.id) }
    }
}

/// One timer in the preparation view: a wide capsule when it is alone, a tile when there are more.
private struct TimerTile: View {
    let timer: CookTimer
    let alone: Bool
    let glass: Namespace.ID
    @Environment(TimerCenter.self) private var center
    @Environment(CookingCoordinator.self) private var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape: AnyShape = alone ? AnyShape(.capsule) : AnyShape(.rect(cornerRadius: 18))
        Button { coordinator.show(timer) } label: {
            // Redraws once a second; the linear animation in between keeps the progress moving.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let fraction = timer.duration > 0 ? min(1, timer.remaining(at: context.date) / timer.duration) : 0
                Group {
                    if alone { wide(fraction) } else { tile(fraction) }
                }
                .animation(reduceMotion ? nil : .linear(duration: 1), value: fraction)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(timer.title), \(DurationText.clock(timer.remaining(at: context.date))) left")
            }
            .contentShape(.rect)
            // Inside the label, like the pill: interactive glass around the button takes the long press.
            .glassEffect(.regular.interactive(), in: shape)
            .glassEffectID(timer.id, in: glass)
        }
        .buttonStyle(.plain)
        .contentShape(.contextMenuPreview, shape)
        .modifier(TimerActions(timer: timer, center: center, coordinator: coordinator))
        .accessibilityIdentifier("cooking-timer")
    }

    private func wide(_ fraction: Double) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 4)
                Circle().trim(from: 0, to: fraction).stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 30, height: 30)
            Text(timer.title).font(.headline).lineLimit(1)
            Spacer(minLength: 8)
            Countdown(timer: timer).font(.title2.weight(.semibold))
        }
        .padding(.leading, 13).padding(.trailing, 22)
        .frame(maxWidth: .infinity, minHeight: 56)
    }

    private func tile(_ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(timer.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            Countdown(timer: timer).font(.title3.weight(.semibold))
            Capsule().fill(.quaternary).frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(Theme.accent).frame(width: $0.size.width * fraction) }
                }
                .padding(.top, 3)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The running timers of one recipe, between the steps and the step buttons.
struct TimerBar: View {
    let recipeID: UUID
    @Environment(TimerCenter.self) private var center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    @State private var width: CGFloat = 0

    private static let spacing: CGFloat = 10
    private static let narrowest: CGFloat = 150

    /// Equal shares of the width. When those get too narrow the row scrolls, with part of the next one showing.
    private func tileWidth(_ count: Int) -> CGFloat {
        let share = (width - Self.spacing * CGFloat(count - 1)) / CGFloat(count)
        if share >= Self.narrowest { return share }
        let peek: CGFloat = 36
        let visible = max(1, ((width - peek) / (Self.narrowest + Self.spacing)).rounded(.down))
        return max(0, (width - peek - Self.spacing * visible) / visible)
    }

    var body: some View {
        // Finished ones are in the banner or the system's alert.
        let timers = center.timers(forRecipe: recipeID).filter { !center.ringing.contains($0.id) }
        VStack(spacing: 0) {
            if !timers.isEmpty {
                GlassEffectContainer(spacing: 8) {
                    if timers.count == 1, let timer = timers.first {
                        TimerTile(timer: timer, alone: true, glass: glass)
                    } else {
                        ScrollView(.horizontal) {
                            HStack(spacing: Self.spacing) {
                                ForEach(timers) { TimerTile(timer: $0, alone: false, glass: glass).frame(width: tileWidth(timers.count)) }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .padding(.vertical, 6)
                if center.alertsUnavailable {
                    Label("Notifications are off, so timers only sound while Mealie is open.", systemImage: "bell.slash")
                        .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 4)
                }
            }
        }
        .frame(maxWidth: 700)
        .padding(.horizontal, 16)
        .animation(reduceMotion ? nil : .snappy, value: timers.map(\.id))
    }
}

/// Stands where the start button was while that step's timer runs.
struct RunningTimerRow: View {
    let timer: CookTimer
    /// Passed in for the same reason as `StepPage.timers`.
    let timers: TimerCenter

    var body: some View {
        let done = timers.ringing.contains(timer.id)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { status(done); cancel(done) }
            VStack(alignment: .leading, spacing: 10) { status(done); cancel(done) }
        }
    }

    private func status(_ done: Bool) -> some View {
        Label {
            if done { Text("Timer done") } else { Text("\(timer.label) timer running") }
        } icon: { Image(systemName: done ? "bell.fill" : "timer").foregroundStyle(Theme.accent) }
        .font(.title3.weight(.semibold))
    }

    private func cancel(_ done: Bool) -> some View {
        Button { timers.dismiss(timer.id) } label: {
            Text(done ? "Stop" : "Cancel").font(.title3.weight(.semibold)).frame(minHeight: 56).padding(.horizontal, 12)
        }
        .buttonStyle(.glass).buttonBorderShape(.capsule).tint(.red)
        .accessibilityLabel(done ? "Stop timer" : "Cancel timer")
        .accessibilityIdentifier("step-timer-cancel")
    }
}

/// What the pill says: the next timer to finish and how many more there are.
private struct TimerPillContent: View {
    let timers: [CookTimer]
    /// On a recipe page, another recipe's timer is named by that recipe.
    var recipeID: UUID?

    var body: some View {
        if let timer = timers.first {
            let title = recipeID == nil || recipeID == timer.recipeID ? timer.title : timer.recipeName
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(Theme.accent)
                Text(timerInterval: Date.now...max(timer.endDate, .now.addingTimeInterval(1)), countsDown: true).monospacedDigit()
                Text(title).lineLimit(1).foregroundStyle(.secondary)
                if timers.count > 1 { Text(verbatim: "+\(timers.count - 1)").foregroundStyle(.secondary) }
            }
            .font(.subheadline.weight(.semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Timer, \(DurationText.clock(timer.remaining())) left, \(title)")
        }
    }
}

/// A tap goes to the soonest timer's step. With only one timer, holding offers to cancel it.
private struct PillButton<Label: View>: View {
    let center: TimerCenter
    let coordinator: CookingCoordinator
    @ViewBuilder let label: Label

    var body: some View {
        if let timer = center.pillTimers.first {
            let button = Button { coordinator.show(timer) } label: { label }
                .buttonStyle(.plain)
                .accessibilityHint("Returns to the recipe")
            if center.pillTimers.count == 1 {
                button.modifier(TimerActions(timer: timer, center: center, coordinator: coordinator))
            } else {
                button
            }
        }
    }
}

/// The pill as a standalone glass capsule, for pages that own their bottom edge (the recipe page).
struct FloatingTimerPill: View {
    var recipeID: UUID?
    @Environment(TimerCenter.self) private var center
    @Environment(CookingCoordinator.self) private var coordinator

    var body: some View {
        PillButton(center: center, coordinator: coordinator) {
            TimerPillContent(timers: center.pillTimers, recipeID: recipeID)
                .padding(.horizontal, 16).frame(minHeight: 44)
                // Page text scrolls underneath; the material keeps the pill readable.
                .background(.regularMaterial, in: .capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
        }
    }
}

/// Content of the tab bar's bottom accessory, which supplies its own glass.
struct TimerAccessory: View {
    let center: TimerCenter
    let coordinator: CookingCoordinator

    var body: some View {
        PillButton(center: center, coordinator: coordinator) {
            TimerPillContent(timers: center.pillTimers).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
    }
}

extension View {
    /// Marks a page that shows `FloatingTimerPill` itself, so the tab bar accessory steps aside.
    func hostsTimerPill() -> some View { modifier(HostsTimerPill()) }
}

private struct HostsTimerPill: ViewModifier {
    @Environment(TimerCenter.self) private var center

    func body(content: Content) -> some View {
        content
            .onAppear { center.pageHostsPill += 1 }
            .onDisappear { center.pageHostsPill = max(0, center.pageHostsPill - 1) }
    }
}

/// Full-width alarm for finished timers that the system doesn't announce.
struct RingingBanner: View {
    @Environment(TimerCenter.self) private var center
    @Environment(CookingCoordinator.self) private var coordinator

    var body: some View {
        if let timer = center.bannerTimers.first {
            HStack(spacing: 12) {
                Image(systemName: "bell.fill").font(.title2).foregroundStyle(.red).symbolEffect(.bounce, options: .repeating)
                VStack(alignment: .leading) {
                    Text("Timer done").font(.headline)
                    Text(verbatim: "\(timer.title) · \(timer.recipeName)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Stop") { center.dismissAllRinging() }.buttonStyle(.glassProminent).tint(.red)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .contentShape(.rect)
            .onTapGesture { coordinator.show(timer) }
            .accessibilityElement(children: .combine)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
