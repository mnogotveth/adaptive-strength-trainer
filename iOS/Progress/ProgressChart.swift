// График рабочего веса: линия обычных дней, облегчённые отдельными кружками, выбранный день.
// Точки готовит Shared/Progress/ExerciseProgress.swift, здесь только рисование.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Charts
import SwiftUI

struct ProgressChart: View {
    let progress: ExerciseProgress
    let equipment: Equipment?
    let day: ExerciseProgress.Day
    /// День, показанный без касания: последний обычный.
    let initialDay: ExerciseProgress.Day
    let select: (Int) -> Void

    var body: some View {
        if let scale = progress.scale, let first = progress.plotted.first?.number, let last = progress.plotted.last?.number {
            VStack(spacing: 14) {
                plot(scale, first, last)
                footer(first, last)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(progress.measure == .weight ? "График рабочего веса" : "График повторений")
            .accessibilityValue(Text(verbatim: [DayName.day(ProgressScreen.date(day.number)), ProgressText.spoken(day, equipment),
                                                ProgressText.note(day)].filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityAdjustableAction { direction in
                let days = progress.plotted.map(\.number)
                guard let index = days.firstIndex(of: day.number) else { return }
                switch direction {
                case .increment: if index + 1 < days.count { select(days[index + 1]) }
                case .decrement: if index > 0 { select(days[index - 1]) }
                @unknown default: break
                }
            }
        }
    }

    private func plot(_ scale: ClosedRange<Double>, _ first: Int, _ last: Int) -> some View {
        // Поля по бокам, чтобы крайние точки не обрезались: 3 % ширины при любой длине истории.
        let margin = Double(last - first) * 0.03
        return ProgressPlot(progress: progress, day: day, scale: scale,
                            domain: (Double(first) - margin)...(Double(last) + margin),
                            // Человек смотрит на другой день: линия отступает.
                            isDimmed: day != initialDay) { x in
            if let found = progress.plottedDay(nearest: x) { select(found.number) }
        }
    }

    private func footer(_ first: Int, _ last: Int) -> some View {
        let dates = [first, last].map { DayName.short(ProgressScreen.date($0)) }
        let hasLight = progress.plotted.contains { $0.kind == .light }
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(verbatim: dates[0])
                Spacer(minLength: 8)
                if hasLight {
                    LightLegend()
                    Spacer(minLength: 8)
                }
                Text(verbatim: dates[1])
            }
            .lineLimit(1)
            // Не поместилось в строку: подпись отдельно, под датами.
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: dates[0])
                    Spacer(minLength: 8)
                    Text(verbatim: dates[1])
                }
                if hasLight { LightLegend() }
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
    }
}

/// Кружок облегчённого дня: на графике, в подписи и в списке один и тот же.
struct LightMark: View {
    var size: CGFloat = 9

    var body: some View {
        Circle()
            .strokeBorder(Theme.zone(.yellow), lineWidth: 2)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct LightLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            LightMark()
            Text("облегчённые дни")
        }
    }
}

private struct ProgressPlot: View {
    let progress: ExerciseProgress
    let day: ExerciseProgress.Day
    let scale: ClosedRange<Double>
    let domain: ClosedRange<Double>
    let isDimmed: Bool
    let choose: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Chart {
            ForEach(progress.regular, id: \.number) { item in
                // Монотонная кривая не выходит за значения точек: обычная гладкая
                // нарисовала бы вес, которого не поднимали.
                LineMark(x: .value("День", Double(item.number)), y: .value("Значение", progress.value(item)))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .foregroundStyle(Theme.accent.opacity(isDimmed ? 0.42 : 1))
            }
            RuleMark(x: .value("День", Double(day.number)))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(.white.opacity(0.22))
            ForEach(progress.plotted.filter { $0.kind == .light }, id: \.number) { item in
                PointMark(x: .value("День", Double(item.number)), y: .value("Значение", progress.value(item)))
                    .symbol { LightMark(size: 11) }
            }
            PointMark(x: .value("День", Double(day.number)), y: .value("Значение", progress.value(day)))
                .symbol { SelectedChartDot(color: day.kind == .light ? Theme.zone(.yellow) : Theme.accent) }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: scale)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartTouch(domain: domain, choose)
        .frame(height: 180)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDimmed)
    }
}
