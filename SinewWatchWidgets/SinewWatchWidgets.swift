@preconcurrency import HealthKit
import SinewKit
import SwiftUI
import WidgetKit

/// The watch face complication: today's planned session and steps. See docs/SPEC.md section 3.10.
///
/// The plan comes from the phone through the watch app, which leaves it in the app group.
/// Steps are read from Apple Health, where the watch records them all day; Sinew doesn't
/// measure them itself.
@main
struct SinewWatchWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Today's session and steps.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

struct TodayEntry: TimelineEntry, Sendable {
    let date: Date
    let plan: WatchDayPlan?
    let steps: Double?
}

struct TodayProvider: TimelineProvider {
    /// How often steps are read again. WidgetKit may update less often than this.
    static let refreshInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> TodayEntry {
        let now = Date()
        return TodayEntry(
            date: now,
            plan: WatchDayPlan(day: CalendarDay(now), status: .planned, title: "Full body", exerciseCount: 6),
            steps: 4210
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let deliver = Deliver(completion)
        Task { deliver(await Self.entry(at: Date())) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let deliver = Deliver(completion)
        Task {
            let now = Date()
            let entry = await Self.entry(at: now)
            var entries = [entry]
            // At midnight yesterday's plan and steps no longer apply.
            let calendar = Calendar.current
            if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
               midnight < now.addingTimeInterval(Self.refreshInterval) {
                entries.append(TodayEntry(date: midnight, plan: entry.plan, steps: 0))
            }
            deliver(Timeline(entries: entries, policy: .after(now.addingTimeInterval(Self.refreshInterval))))
        }
    }

    private static func entry(at now: Date) async -> TodayEntry {
        let store = WatchComplicationStore()
        let day = CalendarDay(now)
        let steps = await readSteps(on: now) ?? store.steps(on: day)
        return TodayEntry(date: now, plan: store.dayPlan, steps: steps)
    }

    /// Today's steps from Apple Health, or nil if Health can't say (for example before the
    /// user has allowed it in the watch app).
    private static func readSteps(on now: Date) async -> Double? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let start = Calendar.current.startOfDay(for: now)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate),
            options: .cumulativeSum
        )
        let result = try? await descriptor.result(for: HKHealthStore())
        return result?.sumQuantity()?.doubleValue(for: .count())
    }
}

/// Hands WidgetKit's completion handler to the task that reads Health. WidgetKit calls it
/// once, from wherever.
private struct Deliver<Value>: @unchecked Sendable {
    let completion: (Value) -> Void

    init(_ completion: @escaping (Value) -> Void) {
        self.completion = completion
    }

    func callAsFunction(_ value: Value) {
        completion(value)
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(lines.headline, systemImage: "dumbbell.fill")
                    .font(.headline)
                    .widgetAccentable()
                if let detail = lines.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Label(stepsText, systemImage: "figure.walk")
                    .font(.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCircular:
            VStack(spacing: 0) {
                Image(systemName: "figure.walk")
                    .font(.footnote)
                    .widgetAccentable()
                Text(compactSteps)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .minimumScaleFactor(0.6)
            }
            .accessibilityLabel(stepsText)
        case .accessoryCorner:
            Image(systemName: "dumbbell.fill")
                .font(.title3)
                .widgetAccentable()
                .widgetLabel(inlineText)
        default:
            // Inline: one short line.
            Text(inlineText)
        }
    }

    private var lines: (headline: String, detail: String?) {
        entry.plan?.lines(on: entry.date) ?? ("Sinew", nil)
    }

    /// "Full body · 4.2K steps"
    private var inlineText: String {
        let plan = entry.plan?.inlineText(on: entry.date) ?? "Sinew"
        return entry.steps == nil ? plan : "\(plan) · \(compactSteps) steps"
    }

    private var stepsText: String {
        guard let steps = entry.steps else { return "— steps" }
        return "\(Int(steps).formatted()) steps"
    }

    private var compactSteps: String {
        guard let steps = entry.steps else { return "—" }
        return Int(steps).formatted(.number.notation(.compactName))
    }
}

#Preview(as: .accessoryRectangular) {
    TodayWidget()
} timeline: {
    TodayEntry(date: .now, plan: WatchDayPlan(day: CalendarDay(.now), status: .planned, title: "Full body", exerciseCount: 6), steps: 4210)
    TodayEntry(date: .now, plan: WatchDayPlan(day: CalendarDay(.now), status: .done, title: "Push", exerciseCount: 5), steps: 9876)
    TodayEntry(date: .now, plan: WatchDayPlan(day: CalendarDay(.now), status: .restDay), steps: nil)
}

#Preview(as: .accessoryInline) {
    TodayWidget()
} timeline: {
    TodayEntry(date: .now, plan: WatchDayPlan(day: CalendarDay(.now), status: .planned, title: "Full body", exerciseCount: 6), steps: 4210)
}
