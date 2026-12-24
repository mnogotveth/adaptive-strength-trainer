// Группировка интервалов сна по ночам: для каждой ночи крайние точки
// и суммы по источникам и стадиям. Это проверка сырых данных, поэтому
// пересечения не объединяются (объединение будет в шаге индекса готовности).
// Только Foundation, строгий Swift 6; потом переедет в Shared/.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation

struct SleepNightSummary: Sendable, Equatable {
    struct StageTotal: Sendable, Equatable {
        let stage: SleepStage
        let count: Int
        /// Сумма end - start по интервалам этой стадии, с.
        let seconds: TimeInterval
    }

    struct SourceTotals: Sendable, Equatable {
        let source: HealthSource
        let stages: [StageTotal]      // порядок SleepStage.displayOrder
    }

    let night: Date                   // 00:00 дня пробуждения в переданном календаре
    let earliestStart: Date
    let latestEnd: Date
    let sources: [SourceTotals]       // по shortLabel, затем bundleIdentifier

    /// Сдвиг границы ночи: интервал относится к ночи на день D, если начался
    /// в [D-1 12:00; D 12:00). Полдень наш выбор, не правило Apple: так весь
    /// ночной сон попадает в одну ночь, подписанную днём пробуждения.
    static let dayShift: TimeInterval = 12 * 3600

    static func nightKey(for start: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: start.addingTimeInterval(dayShift))
    }

    /// Ночи от новой к старой. Пустой вход: пустой массив.
    static func group(_ segments: [SleepSegment], calendar: Calendar) -> [SleepNightSummary] {
        let byNight = Dictionary(grouping: segments) { nightKey(for: $0.start, calendar: calendar) }
        return byNight
            .compactMap { night, items in summarize(night: night, segments: items) }
            .sorted { $0.night > $1.night }
    }

    /// Сводка одной ночи. nil только для пустого списка, а группировка
    /// пустых списков не создаёт.
    private static func summarize(night: Date, segments: [SleepSegment]) -> SleepNightSummary? {
        guard let first = segments.first else { return nil }
        var earliest = first.start
        var latest = first.end
        for segment in segments {
            earliest = min(earliest, segment.start)
            latest = max(latest, segment.end)
        }

        // Источники различаются полным равенством HealthSource: часы до и после
        // обновления watchOS окажутся разными строками, и это видно в отчёте.
        let bySource = Dictionary(grouping: segments) { $0.source }
        let sources = bySource
            .map { source, items in SourceTotals(source: source, stages: stageTotals(items)) }
            .sorted(by: sourceOrder)

        return SleepNightSummary(night: night, earliestStart: earliest, latestEnd: latest, sources: sources)
    }

    private static func stageTotals(_ segments: [SleepSegment]) -> [StageTotal] {
        let byStage = Dictionary(grouping: segments) { $0.stage }
        return byStage
            .map { stage, items in
                // HealthKit требует endDate ≥ startDate, отрицательных длительностей нет.
                let seconds = items.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
                return StageTotal(stage: stage, count: items.count, seconds: seconds)
            }
            .sorted { SleepStage.displayOrder($0.stage, $1.stage) }
    }

    /// По shortLabel, затем по bundleIdentifier. Третий ключ, полное описание,
    /// нужен, чтобы порядок не зависел от словаря, если у двух источников
    /// совпали и подпись, и bundle (например, разные версии watchOS).
    private static func sourceOrder(_ a: SourceTotals, _ b: SourceTotals) -> Bool {
        if a.source.shortLabel != b.source.shortLabel {
            return a.source.shortLabel < b.source.shortLabel
        }
        if a.source.bundleIdentifier != b.source.bundleIdentifier {
            return a.source.bundleIdentifier < b.source.bundleIdentifier
        }
        return a.source.fullDescription < b.source.fullDescription
    }
}
