import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TimerWidgets: WidgetBundle {
    var body: some Widget { TimerLiveActivity() }
}

/// A running alarm on the Lock Screen and in the Dynamic Island. Every mode draws something: an activity with
/// nothing in it stays behind as an empty shape that can't be tapped away.
struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<TimerMetadata>.self) { context in
            let timer = Shown(context)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(timer.title).font(.headline).lineLimit(2)
                        Text(timer.recipeName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    TimeLeft(mode: context.state.mode)
                        .font(.system(size: 40, weight: .semibold)).multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140, alignment: .trailing)
                }
                Progress(mode: context.state.mode, tint: context.attributes.tintColor)
                CancelButton(state: context.state)
            }
            .padding(16)
            .widgetURL(TimerLink.url(context.state.alarmID))
        } dynamicIsland: { context in
            let timer = Shown(context)
            let tint = context.attributes.tintColor
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "timer").font(.title).foregroundStyle(tint).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimeLeft(mode: context.state.mode).font(.title.weight(.semibold))
                        .multilineTextAlignment(.trailing).frame(maxWidth: 120, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(timer.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        Text(timer.recipeName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        Progress(mode: context.state.mode, tint: tint)
                        CancelButton(state: context.state)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(tint)
            } compactTrailing: {
                TimeLeft(mode: context.state.mode).foregroundStyle(tint)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 56)
            } minimal: {
                if case .countdown(let countdown) = context.state.mode {
                    ProgressView(timerInterval: countdown.interval, countsDown: true, label: {}, currentValueLabel: {
                        Image(systemName: "timer").font(.caption2)
                    })
                    .progressViewStyle(.circular).tint(tint)
                } else {
                    Image(systemName: "timer").foregroundStyle(tint)
                }
            }
            .keylineTint(tint)
            .widgetURL(TimerLink.url(context.state.alarmID))
        }
    }
}

/// Texts of a timer, from the metadata the app gave the alarm.
private struct Shown {
    var title: String
    var recipeName: String

    init(_ context: ActivityViewContext<AlarmAttributes<TimerMetadata>>) {
        title = context.attributes.metadata?.title ?? String(localized: context.attributes.presentation.alert.title)
        recipeName = context.attributes.metadata?.recipeName ?? ""
    }
}

private extension AlarmPresentationState.Mode.Countdown {
    /// From a start as long before the end as the whole timer, so progress is of the whole.
    var interval: ClosedRange<Date> { fireDate.addingTimeInterval(-max(1, totalCountdownDuration))...fireDate }
}

private struct TimeLeft: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        Group {
            switch mode {
            case .countdown(let countdown):
                Text(timerInterval: countdown.interval, countsDown: true)
            case .paused(let paused):
                Text(Duration.seconds(paused.totalCountdownDuration - paused.previouslyElapsedDuration),
                     format: .time(pattern: .minuteSecond))
            default:
                Text(verbatim: "0:00")
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
    }
}

private struct Progress: View {
    let mode: AlarmPresentationState.Mode
    let tint: Color

    var body: some View {
        Group {
            switch mode {
            case .countdown(let countdown):
                ProgressView(timerInterval: countdown.interval, countsDown: true, label: {}, currentValueLabel: {})
            case .paused(let paused):
                ProgressView(value: max(0, 1 - paused.previouslyElapsedDuration / max(1, paused.totalCountdownDuration)))
            default:
                ProgressView(value: 0)
            }
        }
        .progressViewStyle(.linear).tint(tint)
    }
}

private struct CancelButton: View {
    let state: AlarmPresentationState

    var body: some View {
        Button(intent: CancelTimerIntent(alarmID: state.alarmID)) {
            Group {
                if case .alert = state.mode { Text("Stop") } else { Text("Cancel") }
            }
            .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.red)
    }
}
