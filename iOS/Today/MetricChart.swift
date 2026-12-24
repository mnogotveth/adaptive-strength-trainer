// График показателя готовности за 14 дней на «Сегодня»: линия, полоса нормы, выбранный день.
// Ряды готовит Shared/Readiness/ReadinessHistory.swift, здесь только рисование.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Charts
import SwiftUI

struct MetricChart: View {
    let history: ReadinessHistory
    let errors: [String]
    let now: Date
    @Binding var metric: ReadinessMetric
    /// nil: человек день не выбирал.
    @Binding var selectedDay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let series = history.series[metric] {
                // У пульса покоя сегодняшнего значения утром обычно нет: Apple пишет его позже.
                let initialDay = series.initialDay
                let day = selectedDay ?? initialDay
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(title: metric.chartTitle, note: note(series, day))
                    if let scale = series.scale {
                        MetricPlot(series: series, scale: scale, day: day, isDimmed: day != initialDay) {
                            selectedDay = $0
                        }
                        footer(series)
                    } else {
                        Text("За \(PlanText.days(ReadinessHistory.chartDays)) данных нет")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 130)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(metric.chartTitle), график за \(PlanText.days(ReadinessHistory.chartDays))"))
                .accessibilityValue(Text(verbatim: series.scale == nil
                    ? "данных нет" : "\(series.valueText(on: day)), \(dayText(day)), \(series.caption())"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: selectedDay = ReadinessHistory.dayNumber(at: Double(day + 1))
                    case .decrement: selectedDay = ReadinessHistory.dayNumber(at: Double(day - 1))
                    @unknown default: break
                    }
                }
            }
            SegmentSwitch(items: ReadinessMetric.allCases, selection: $metric,
                          title: \.shortTitle, spokenTitle: \.title)
            ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                ProblemText("История неполная. \(error)")
            }
        }
        .onChange(of: metric) { selectedDay = nil }
    }

    private func note(_ series: MetricSeries, _ day: Int) -> Text? {
        guard series.scale != nil else { return nil }
        return Text(verbatim: series.valueText(on: day)).fontWeight(.semibold).foregroundStyle(.white)
            + Text(verbatim: ", \(dayText(day))")
    }

    private func dayText(_ day: Int) -> String {
        day == 0 ? "сегодня" : DayName.day(DayName.date(day, from: now))
    }

    private func footer(_ series: MetricSeries) -> some View {
        let first = DayName.short(DayName.date(ReadinessHistory.chartRange.lowerBound, from: now))
        let last = DayName.short(now)
        // Не поместилось в строку: подпись отдельно, даты под ней.
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(verbatim: first)
                Spacer(minLength: 8)
                Text(verbatim: series.caption())
                Spacer(minLength: 8)
                Text(verbatim: last)
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: first)
                    Spacer(minLength: 8)
                    Text(verbatim: last)
                }
                Text(verbatim: series.caption())
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
    }
}

private struct MetricPlot: View {
    let series: MetricSeries
    let scale: ClosedRange<Double>
    let day: Int
    /// Человек смотрит на другой день: линия отступает, значение выходит вперёд.
    let isDimmed: Bool
    let select: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Поля по бокам, чтобы крайние точки не обрезались.
    private static let sides = Double(ReadinessHistory.chartRange.lowerBound) - 0.35 ... 0.35

    var body: some View {
        Chart {
            if let band = series.band {
                RectangleMark(xStart: .value("", Self.sides.lowerBound), xEnd: .value("", Self.sides.upperBound),
                              yStart: .value("", band.low), yEnd: .value("", band.high ?? scale.upperBound))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.17), Theme.accent.opacity(0.05)],
                                                    startPoint: .top, endPoint: .bottom))
                    .cornerRadius(10)
            }
            ForEach(series.dots.sorted { $0.key < $1.key }, id: \.key) { item in
                PointMark(x: .value("День", Double(item.key)), y: .value("Значение", item.value))
                    .symbol { Circle().fill(Theme.secondaryText.opacity(0.55)).frame(width: 5, height: 5) }
            }
            // Отдельная серия на каждый кусок: иначе линия прошла бы через дни без данных.
            ForEach(series.segments, id: \.first) { segment in
                ForEach(segment, id: \.self) { item in
                    if let value = series.line[item] {
                        if segment.count > 1 {
                            // Монотонная кривая не выходит за значения точек, обычная гладкая
                            // нарисовала бы пики, которых не было.
                            LineMark(x: .value("День", Double(item)), y: .value("Значение", value),
                                     series: .value("Кусок", segment[0]))
                                .interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                                .foregroundStyle(Theme.accent.opacity(isDimmed ? 0.42 : 1))
                        } else {
                            // Линии из одной точки не видно.
                            PointMark(x: .value("День", Double(item)), y: .value("Значение", value))
                                .symbol {
                                    Circle().fill(Theme.accent.opacity(isDimmed ? 0.42 : 1)).frame(width: 6, height: 6)
                                }
                        }
                    }
                }
            }
            RuleMark(x: .value("День", Double(day)))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(.white.opacity(0.22))
            if let value = series.line[day] {
                PointMark(x: .value("День", Double(day)), y: .value("Значение", value))
                    .symbol { SelectedChartDot() }
            }
        }
        .chartXScale(domain: Self.sides)
        .chartYScale(domain: scale)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartTouch(domain: Self.sides) { x in
            if let day = ReadinessHistory.dayNumber(at: x) { select(day) }
        }
        .frame(height: 130)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDimmed)
    }
}

private extension ReadinessMetric {
    /// Короткое название для переключателя: полное в треть экрана не помещается.
    var shortTitle: String {
        switch self {
        case .variability: "HRV"
        case .restingHeartRate: "Пульс"
        case .sleep: "Сон"
        }
    }
}
