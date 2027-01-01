import Foundation

// Готовность числами для записи тренировки.
//
// Путь: iPhone считает, кладёт в задание на день, часы пишут в events.csv событием readiness.
// Кружков `ReadinessMarks` для исследования мало: положение обрезано краем полосы, и все дни
// с вариабельностью выше нормы выглядели бы одинаково.

/// Нет значения, нет ключа.
struct ReadinessNumbers: Codable, Sendable, Equatable {
    /// Отклонение вариабельности от личной нормы, SD. nil: зоны нет, норма ещё не набралась.
    var hrvDeviationSD: Double?
    /// То же для пульса покоя.
    var restingHeartRateDeviationSD: Double?
    var sleepHours: Double?

    enum CodingKeys: String, CodingKey {
        case hrvDeviationSD = "hrv_sd"
        case restingHeartRateDeviationSD = "rhr_sd"
        case sleepHours = "sleep_h"
    }
}

extension ReadinessResult {
    /// Два знака, как в событии: меньшая разница ничего не значит, а задание из-за неё
    /// отправлялось бы на часы заново.
    var numbers: ReadinessNumbers {
        func rounded(_ value: Double?) -> Double? {
            value.flatMap { $0.isFinite ? ($0 * 100).rounded() / 100 : nil }
        }
        let hasZone = if case .zone = status { true } else { false }
        return ReadinessNumbers(
            hrvDeviationSD: hasZone ? rounded(hrv.baseline?.deviationSD) : nil,
            restingHeartRateDeviationSD: rounded(restingHeartRate.baseline.deviationSD),
            sleepHours: rounded(sleep.lastNightSeconds.map { $0 / 3600 }))
    }
}

extension DayAssignment {
    /// То же задание с числами готовности. Есть и без зоны, если расчёт сегодня был: «норма ещё
    /// набирается» и «сегодня не считали» для исследования разные случаи.
    func withNumbers(from result: ReadinessResult?, today: TodayReadiness) -> DayAssignment {
        var copy = self
        copy.readinessNumbers = today == .notCalculated ? nil : result?.numbers
        return copy
    }

    /// Что записать в начале тренировки. nil: задание не сегодняшнее (его готовность говорит
    /// о другом утре) или готовность сегодня не считали.
    func readinessStamp(now: Date, calendar: Calendar) -> Recording.ReadinessStamp? {
        guard calendar.isDate(createdAt, inSameDayAs: now), readinessZone != nil || readinessNumbers != nil else {
            return nil
        }
        return Recording.ReadinessStamp(
            zone: ReadinessZone.allCases.first { $0.code == readinessZone }, multiplier: readinessMultiplier,
            hrvDeviationSD: readinessNumbers?.hrvDeviationSD,
            restingHeartRateDeviationSD: readinessNumbers?.restingHeartRateDeviationSD,
            sleepHours: readinessNumbers?.sleepHours)
    }
}
