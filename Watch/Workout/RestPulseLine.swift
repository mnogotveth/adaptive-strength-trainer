// Линия пульса на отдыхе и пунктир цели. Точки, разрывы и масштаб считает
// Shared/WatchFlow/RestPulseTrace.swift.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Charts
import SwiftUI

struct RestPulseLine: View {
    let line: WatchFlow.RestPulseTrace.Chart
    let targetBpm: Double?

    var body: some View {
        Chart {
            if let y = line.targetY {
                RuleMark(y: .value("Цель", y))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(WatchTheme.secondaryText)
                    // Подпись с той стороны, где есть место.
                    .annotation(position: y > 0.6 ? .bottom : .top, alignment: .trailing, spacing: 1) {
                        Text(verbatim: WorkoutText.heartRate(targetBpm))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(WatchTheme.secondaryText)
                    }
            }
            ForEach(Array(line.segments.enumerated()), id: \.offset) { index, segment in
                ForEach(segment, id: \.x) { place in
                    // Монотонное сглаживание: линия не выходит за значения замеров.
                    LineMark(x: .value("Время", place.x), y: .value("Пульс", place.y), series: .value("Кусок", index))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(WatchTheme.accent)
                }
                // Один замер между разрывами линией не нарисовать.
                if segment.count == 1, let place = segment.first { dot(place, size: 10) }
            }
            if let last = line.last { dot(last, size: 45) }
        }
        // Запас по краям: кружок и толщина линии не обрезаются.
        .chartXScale(domain: -0.03...1.03)
        .chartYScale(domain: -0.12...1.12)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }

    private func dot(_ place: WatchFlow.RestPulseTrace.Place, size: CGFloat) -> some ChartContent {
        PointMark(x: .value("Время", place.x), y: .value("Пульс", place.y))
            .symbolSize(size)
            .foregroundStyle(WatchTheme.accent)
    }
}
