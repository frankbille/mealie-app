import SwiftUI

/// One timer: name, remaining time, pause, +1 min, cancel. Finished timers offer a single Stop button.
struct TimerCard: View {
    let timer: CookTimer
    var showsRecipe = false
    @Environment(TimerCenter.self) private var center

    var body: some View {
        let done = center.ringing.contains(timer.id)
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(showsRecipe ? timer.recipeName : timer.label)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                remaining(done: done)
            }
            .frame(minWidth: 72, alignment: .leading)
            .padding(.leading, 6)
            if done {
                control("Stop timer", "bell.slash.fill") { center.dismiss(timer.id) }
            } else {
                control(timer.isRunning ? "Pause" : "Resume", timer.isRunning ? "pause.fill" : "play.fill") { center.togglePause(timer.id) }
                control("Add one minute", "plus") { center.addMinute(timer.id) }
                control("Cancel timer", "xmark") { center.dismiss(timer.id) }
            }
        }
        .padding(6)
        .glassEffect(done ? .regular.tint(.red.opacity(0.5)) : .regular, in: .capsule)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func remaining(done: Bool) -> some View {
        Group {
            if done { Text("Done!") }
            else if let end = timer.endDate { Text(timerInterval: Date.now...max(end, .now.addingTimeInterval(1)), countsDown: true) }
            else { Text(DurationText.clock(timer.remaining())).foregroundStyle(.secondary) }
        }
        .font(.title3.weight(.semibold)).monospacedDigit()
    }

    private func control(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 40, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Compact strip of the timers belonging to one recipe, shown above the step navigation.
struct TimerBar: View {
    let recipeID: UUID
    @Environment(TimerCenter.self) private var center

    var body: some View {
        let timers = center.timers(forRecipe: recipeID)
        if !timers.isEmpty {
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) { ForEach(timers) { TimerCard(timer: $0) } }.padding(.horizontal)
                }
            }
            .scrollIndicators(.hidden)
            .padding(.vertical, 6)
            if center.notificationsDenied {
                Label("Notifications are off, so timers only sound while Mealie is open.", systemImage: "bell.slash")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal).padding(.bottom, 4)
            }
        }
    }
}

/// Visible on every screen outside the preparation view while any timer exists.
struct FloatingTimerPill: View {
    static let clearance: CGFloat = 56
    @Environment(TimerCenter.self) private var center
    @Environment(CookingCoordinator.self) private var coordinator

    var body: some View {
        if let timer = center.timers.min(by: { $0.remaining() < $1.remaining() }) {
            Button { coordinator.cook(timer.recipeID, page: timer.stepIndex + 1) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "timer").foregroundStyle(Theme.accent)
                    if center.ringing.contains(timer.id) { Text("Done") }
                    else if let end = timer.endDate {
                        Text(timerInterval: Date.now...max(end, .now.addingTimeInterval(1)), countsDown: true).monospacedDigit()
                    } else { Text(DurationText.clock(timer.remaining())).monospacedDigit() }
                    Text(timer.recipeName).lineLimit(1).foregroundStyle(.secondary)
                    if center.timers.count > 1 { Text("+\(center.timers.count - 1)").foregroundStyle(.secondary) }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).frame(minHeight: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 6)
            .accessibilityLabel("Timer, \(DurationText.clock(timer.remaining())) left, \(timer.recipeName)")
            .accessibilityHint("Returns to the recipe")
        }
    }
}

/// Full-width alarm shown outside the preparation view when a timer finishes.
struct RingingBanner: View {
    @Environment(TimerCenter.self) private var center
    @Environment(CookingCoordinator.self) private var coordinator

    var body: some View {
        if let timer = center.timers.first(where: { center.ringing.contains($0.id) }) {
            HStack(spacing: 12) {
                Image(systemName: "bell.fill").font(.title2).foregroundStyle(.red).symbolEffect(.bounce, options: .repeating)
                VStack(alignment: .leading) {
                    Text("Timer done").font(.headline)
                    Text("\(timer.recipeName) · \(timer.label)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Stop") { center.dismissAllRinging() }.buttonStyle(.glassProminent).tint(.red)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .contentShape(.rect)
            .onTapGesture { coordinator.cook(timer.recipeID, page: timer.stepIndex + 1) }
            .accessibilityElement(children: .combine)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
