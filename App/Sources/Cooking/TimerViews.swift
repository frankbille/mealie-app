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
            .background(.bar)
            if center.notificationsDenied {
                Label("Notifications are off, so timers only sound while Mealie is open.", systemImage: "bell.slash")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal).padding(.bottom, 4)
            }
        }
    }
}

/// What the pill says: next timer to finish, its recipe and how many more there are.
private struct TimerPillContent: View {
    let timers: [CookTimer]

    var body: some View {
        if let timer = timers.min(by: { $0.remaining() < $1.remaining() }) {
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(Theme.accent)
                if let end = timer.endDate {
                    Text(timerInterval: Date.now...max(end, .now.addingTimeInterval(1)), countsDown: true).monospacedDigit()
                } else { Text(DurationText.clock(timer.remaining())).monospacedDigit() }
                Text(timer.recipeName).lineLimit(1).foregroundStyle(.secondary)
                if timers.count > 1 { Text(verbatim: "+\(timers.count - 1)").foregroundStyle(.secondary) }
            }
            .font(.subheadline.weight(.semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Timer, \(DurationText.clock(timer.remaining())) left, \(timer.recipeName)")
        }
    }
}

/// The pill as a standalone glass capsule, for pages that own their bottom edge (the recipe page).
struct FloatingTimerPill: View {
    @Environment(TimerCenter.self) private var center
    @Environment(CookingCoordinator.self) private var coordinator

    var body: some View {
        if let timer = center.pillTimers.min(by: { $0.remaining() < $1.remaining() }) {
            Button { coordinator.cook(timer.recipeID, page: timer.stepIndex + 1) } label: {
                TimerPillContent(timers: center.pillTimers)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    // Page text scrolls underneath; the material keeps the pill readable.
                    .background(.regularMaterial, in: .capsule)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Returns to the recipe")
        }
    }
}

/// Content of the tab bar's bottom accessory, which supplies its own glass.
struct TimerAccessory: View {
    let center: TimerCenter
    let coordinator: CookingCoordinator

    var body: some View {
        if let timer = center.pillTimers.min(by: { $0.remaining() < $1.remaining() }) {
            Button { coordinator.cook(timer.recipeID, page: timer.stepIndex + 1) } label: {
                TimerPillContent(timers: center.pillTimers).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Returns to the recipe")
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
                    Text(verbatim: "\(timer.recipeName) · \(timer.label)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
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
