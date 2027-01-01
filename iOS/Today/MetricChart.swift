// График показателя готовности на «Сегодня»: дни, среднее пунктиром, полоса нормы, выбранный день.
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
                let range = history.visibleRange
                // Сегодняшнего значения может ещё не быть: тогда выбран последний день с данными.
                let initialDay = series.initialDay
                let day = selectedDay ?? initialDay
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(title: metric.title, note: note(series, day))
                    if let scale = series.scale {
                        VStack(spacing: 6) {
                            MetricPlot(series: series, scale: scale, range: range, day: day, isDimmed: day != initialDay) {
                                selectedDay = $0
                            }
                            DayLabels(range: range, day: day, now: now)
                        }
                        Text(verbatim: series.caption())
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    } else {
                        Text("За \(PlanText.days(ReadinessHistory.chartDays)) данных нет")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 130)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(metric.title), график за \(PlanText.days(range.count))"))
                .accessibilityValue(Text(verbatim: series.scale == nil
                    ? "данных нет" : "\(series.valueText(on: day)), \(dayText(day)), \(series.caption())"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: selectedDay = ReadinessHistory.dayNumber(at: Double(day + 1), in: range)
                    case .decrement: selectedDay = ReadinessHistory.dayNumber(at: Double(day - 1), in: range)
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
}

/// Дни под графиком. Столбцы той же ширины, что и дни на оси, поэтому подпись стоит под точкой.
private struct DayLabels: View {
    let range: ClosedRange<Int>
    let day: Int
    let now: Date

    var body: some View {
        HStack(spacing: 0) {
            ForEach(range, id: \.self) { item in
                Text(verbatim: text(item))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(item == day ? .white : Theme.secondaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
        }
        // До 14 столбцов: крупнее подписи налезли бы друг на друга, а выбранный день есть в заголовке.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// За неделю хватает дня недели. На оси длиннее он повторяется, там число месяца.
    private func text(_ item: Int) -> String {
        let date = DayName.date(item, from: now)
        return range.count <= ReadinessHistory.weekDays
            ? DayName.weekday(date) : String(ReadinessModel.calendarNow().component(.day, from: date))
    }
}

private struct MetricPlot: View {
    let series: MetricSeries
    let scale: ClosedRange<Double>
    let range: ClosedRange<Int>
    let day: Int
    /// Человек смотрит на другой день: линия отступает, значение выходит вперёд.
    let isDimmed: Bool
    let select: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// По полдня с боков: у каждого дня свой столбец, как у подписей под графиком.
    private var domain: ClosedRange<Double> { Double(range.lowerBound) - 0.5 ... Double(range.upperBound) + 0.5 }

    private var accent: Color { Theme.accent.opacity(isDimmed ? 0.42 : 1) }

    var body: some View {
        Chart {
            if let band = series.band {
                RectangleMark(xStart: .value("", domain.lowerBound), xEnd: .value("", domain.upperBound),
                              yStart: .value("", band.low), yEnd: .value("", band.high ?? scale.upperBound))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.17), Theme.accent.opacity(0.05)],
                                                    startPoint: .top, endPoint: .bottom))
                    .cornerRadius(10)
            }
            lines(series.averageSegments, series.average, name: "Среднее",
                  style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 5]), color: Theme.secondaryText.opacity(0.8))
            // Отрезки прямые: точек мало, и сглаживание рисовало бы волну, которой в данных нет.
            lines(series.dailySegments, series.daily, name: "День",
                  style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round), color: accent)
            RuleMark(x: .value("День", Double(day)))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(.white.opacity(0.22))
            ForEach(series.daily.sorted { $0.key < $1.key }, id: \.key) { item in
                PointMark(x: .value("День", Double(item.key)), y: .value("Значение", item.value))
                    .symbol { Circle().fill(accent).frame(width: 6, height: 6) }
            }
            if let value = series.daily[day] {
                PointMark(x: .value("День", Double(day)), y: .value("Значение", value))
                    .symbol { SelectedChartDot() }
            }
            if let extremes = series.extremes {
                label(extremes.highest, .top)
                label(extremes.lowest, .bottom)
            }
        }
        .chartXScale(domain: domain)
        // Сверху и снизу место под числа у крайних точек.
        .chartYScale(domain: scale, range: .plotDimension(padding: 14))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartTouch(domain: domain) { x in
            if let day = ReadinessHistory.dayNumber(at: x, in: range) { select(day) }
        }
        .frame(height: 150)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDimmed)
    }

    /// Отдельная серия на каждый кусок: иначе линия прошла бы через дни без данных.
    private func lines(_ segments: [[Int]], _ values: [Int: Double], name: String, style: StrokeStyle,
                       color: Color) -> some ChartContent {
        ForEach(segments, id: \.first) { segment in
            ForEach(segment, id: \.self) { item in
                if let value = values[item] {
                    LineMark(x: .value("День", Double(item)), y: .value("Значение", value),
                             series: .value("Кусок", "\(name) \(segment[0])"))
                        .lineStyle(style)
                        .foregroundStyle(color)
                }
            }
        }
    }

    /// Число у крайней точки: заменяет ось Y, по двум числам виден размах.
    /// У выбранного дня его нет: оно уже стоит над графиком, а здесь его перечеркнула бы черта.
    @ChartContentBuilder
    private func label(_ item: Int, _ position: AnnotationPosition) -> some ChartContent {
        if item != day, let value = series.daily[item], let text = series.labelText(on: item) {
            PointMark(x: .value("День", Double(item)), y: .value("Значение", value))
                .symbolSize(0)
                .annotation(position: position, spacing: 6,
                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                    Text(verbatim: text)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }
        }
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
