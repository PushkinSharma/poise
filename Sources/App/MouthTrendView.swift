import Charts
import SwiftUI

/// Keeps the trend across launches.
final class MouthLog: ObservableObject {
    private static let key = "mouthTrend"
    @Published private(set) var trend: MouthTrend

    init() {
        trend = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(MouthTrend.self, from: $0) } ?? MouthTrend()
    }

    func add(isOpen: Bool) {
        trend.add(isOpen: isOpen, on: Date())
        if let data = try? JSONEncoder().encode(trend) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

struct MouthTrendView: View {
    private struct Bar: Identifiable {
        let date: Date
        let checks: Int
        let share: Double
        var id: Date { date }
    }

    @ObservedObject var log: MouthLog
    @State private var selected: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.title2.weight(.semibold))
                Text(comparison).foregroundStyle(.secondary)
            }
            if bars.isEmpty {
                Text("A day appears here after \(MouthTrend.minimumChecks) checks, about 10 minutes at your desk.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                chart
            }
            Text("Share of camera checks in which your mouth stayed open for 4 seconds or more. It covers time at your desk, not sleep, and shows an open mouth, not how you breathe.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 620, height: 420)
    }

    private var chart: some View {
        Chart {
            ForEach(bars) { bar in
                BarMark(x: .value("Day", bar.date, unit: .day), y: .value("Mouth open", bar.share), width: .ratio(0.7))
                    .cornerRadius(3)
                    .foregroundStyle(Color.accentColor)
                    .opacity(selectedBar == nil || selectedBar?.id == bar.id ? 1 : 0.4)
                    .accessibilityLabel(bar.date.formatted(date: .long, time: .omitted))
                    .accessibilityValue(percent(bar.share))
            }
            if let bar = selectedBar {
                RuleMark(x: .value("Day", bar.date, unit: .day)).foregroundStyle(.clear)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading) {
                            Text(percent(bar.share)).bold()
                            Text("\(bar.date.formatted(.dateTime.day().month())), \(bar.checks) checks").foregroundStyle(.secondary)
                        }
                        .font(.caption).padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartXScale(domain: range)
        .chartYScale(domain: 0...max(0.2, (bars.map(\.share).max() ?? 0) * 1.15))
        .chartYAxis { AxisMarks(format: FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(0))) }
        .chartXAxis {
            AxisMarks(values: [28, 21, 14, 7, 0].map(daysAgo)) { _ in
                AxisValueLabel(format: .dateTime.day().month(), anchor: .top, collisionResolution: .disabled)
            }
        }
        .chartXSelection(value: $selected)
    }

    private var today: Date { Calendar.current.startOfDay(for: Date()) }

    private func daysAgo(_ count: Int) -> Date { Calendar.current.date(byAdding: .day, value: -count, to: today) ?? today }

    private var range: ClosedRange<Date> { daysAgo(29)...daysAgo(-1) }

    private var bars: [Bar] {
        (0..<30).reversed().compactMap { offset in
            let date = daysAgo(offset)
            guard let day = log.trend.day(date), day.checks >= MouthTrend.minimumChecks else { return nil }
            return Bar(date: date, checks: day.checks, share: Double(day.open) / Double(day.checks))
        }
    }

    private var selectedBar: Bar? {
        selected.flatMap { date in bars.first { Calendar.current.isDate($0.date, inSameDayAs: date) } }
    }

    private var thisWeek: Double? { log.trend.share(days: 7, endingOn: today) }

    private var headline: String {
        guard let thisWeek else { return "Not enough data yet" }
        return "Mouth open in \(percent(thisWeek)) of checks over the last 7 days"
    }

    private var comparison: String {
        guard let thisWeek else { return "Leave Poise running while you work." }
        guard let before = log.trend.share(days: 7, endingOn: daysAgo(7)) else {
            return "The comparison with the week before appears once there is one."
        }
        let change = Int(((thisWeek - before) * 100).rounded())
        if change == 0 { return "About the same as the 7 days before." }
        return "\(change < 0 ? "Down" : "Up") from \(percent(before)) in the 7 days before."
    }

    private func percent(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(0))) }
}
