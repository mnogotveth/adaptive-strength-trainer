// Утро на старте: слово дня, причина, показатели кружками на полосе нормы, первое упражнение.
// Положения и причину посчитал iPhone (Shared/Readiness/ReadinessMarks.swift), здесь рисунок.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct MorningView: View {
    let zone: ReadinessZone
    let marks: ReadinessMarks
    let first: AssignedExercise?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: zone.watchWord)
                // Правее время системы: крупнее «Отдохните» до него достаёт.
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(WatchTheme.zone(zone))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: marks.reason)
                .font(.system(size: 13))
                .foregroundStyle(WatchTheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                // Высота не зависит от длины причины: полоса на всех экранах на одном месте.
                .frame(height: 17)
            MarksBand(marks: marks)
            if let first {
                let weight = WeightDisplay(first.weightKg, first.exercise.equipment)
                NameAndLoad(name: first.exercise.name, load: "\(weight.text) × \(first.reps)",
                            shortLoad: weight.text, weight: .semibold)
                    // Высота одна при любом шрифте: кнопка снизу не обрезает строку.
                    .frame(height: 18)
                    .padding(.top, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "Первое упражнение: \(first.exercise.name), \(weight.spoken), \(WorkoutText.reps(first.reps))"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Полоса нормы и три кружка. Выпавший показатель выделен дважды: местом и цветом,
/// поэтому различать цвета не обязательно.
private struct MarksBand: View {
    let marks: ReadinessMarks

    private static let bandHeight = 22.0
    private static let dotRadius = 5.5
    private static let outerSpace = 4.0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(WatchTheme.accent.opacity(0.2))
                    .frame(height: Self.bandHeight)
                columns { metric in
                    if let mark = marks[metric] {
                        Circle()
                            .strokeBorder(color(mark), lineWidth: 3)
                            .background(.black, in: Circle())
                            .frame(width: Self.dotRadius * 2, height: Self.dotRadius * 2)
                            // На экране «вверх» это минус.
                            .offset(y: -mark.offset(bandHalfHeight: Self.bandHeight / 2, dotRadius: Self.dotRadius,
                                                    outerSpace: Self.outerSpace))
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
            }
            // Место под самый дальний кружок с обеих сторон.
            .frame(height: Self.bandHeight + 2 * (2 * Self.dotRadius + Self.outerSpace))
            columns { metric in
                Image(systemName: metric.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(marks[metric].map { $0.isOut ? color($0) : WatchTheme.secondaryText }
                                     ?? WatchTheme.secondaryText.opacity(0.4))
                    .frame(height: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: marks.spoken))
    }

    private func columns<Item: View>(@ViewBuilder _ item: @escaping (ReadinessMetric) -> Item) -> some View {
        HStack(spacing: 0) {
            ForEach(ReadinessMetric.allCases, id: \.self) { metric in
                item(metric).frame(maxWidth: .infinity)
            }
        }
    }

    private func color(_ mark: ReadinessMark) -> Color {
        switch mark.level {
        case .normal: WatchTheme.accent
        case .low: WatchTheme.warning
        case .far: WatchTheme.danger
        }
    }
}

private extension ReadinessMetric {
    var symbol: String {
        switch self {
        case .variability: "waveform.path.ecg"
        case .restingHeartRate: "heart.fill"
        case .sleep: "moon.fill"
        }
    }
}
