import Foundation

// Предварительная оценка, пока личная норма набирается.
//
// Расчёт тот же, `ReadinessCalculator.assess`, с теми же границами зон. Другие только окна:
// они короче, поэтому зона есть уже через неделю ношения часов, но ошибается она чаще.
// Отсюда два правила: на экране пометка «предварительно», и вес от этой зоны не зависит.

extension ReadinessParameters {
    /// Последние 3 дня против всех дней до них. Самый дальний день тот же, что у обычного
    /// расчёта (−36), поэтому читать из «Здоровья» больше не нужно.
    static let early: ReadinessParameters = {
        var parameters = ReadinessParameters.standard
        // 3 + 4 дня: первая оценка на седьмой день. Меньше 4 дней в норме нельзя:
        // разброс по ним почти случаен. Выбор наш, не из литературы.
        parameters.hrvWindow = BaselineWindow(currentDays: 3, currentEndOffset: 0, minCurrentDays: 2,
                                              normDays: 34, minNormDays: 4)
        parameters.restingHeartRateWindow.minNormDays = 4
        // Вес не меняется ни в какой зоне, даже если этот итог по ошибке попадёт в задание.
        parameters.greenMultiplier = 1
        parameters.yellowMultiplier = 1
        parameters.redMultiplier = 1
        return parameters
    }()
}

extension ReadinessCalculator {
    /// Предварительный итог на тот же день; nil, если обычный расчёт уже дал зону, если дело
    /// не в норме или дней не хватает и для коротких окон.
    ///
    /// Канал берётся тот же, что у обычного расчёта: рядом на экране стоит график этого канала,
    /// и оценка по другому показателю с ним бы расходилась.
    static func earlyEstimate(for result: ReadinessResult, hrv: [HRVReading],
                              restingHeartRate: [RestingHeartRateReading], asleepIntervals: [DateInterval],
                              calendar: Calendar) -> ReadinessResult? {
        guard case .insufficientData = result.status, case .hrvCalibrating = result.reasons.first,
              let channel = result.hrv.channel else { return nil }
        let early = assess(day: result.day, hrv: hrv.filter { $0.channel == channel },
                           restingHeartRate: restingHeartRate, asleepIntervals: asleepIntervals,
                           calendar: calendar, parameters: .early)
        guard case .zone = early.status else { return nil }
        return early
    }
}

/// Слова предварительной оценки.
enum EarlyReadinessText {
    static let mark = "предварительно"
    static let weights = "Веса пока не меняем"

    /// Под показателями на «Сегодня». Про последнюю неделю сказано прямо: в первый день оценки
    /// в личной норме ещё 0 дней, хотя часы носят уже неделю.
    static func progress(days: Int, required: Int, parameters: ReadinessParameters = .standard) -> String {
        "Личная норма: \(PlanText.days(days)) из \(required), последние \(PlanText.days(parameters.hrvWindow.currentDays)) "
            + "в неё ещё не входят. Пока она набирается, оценка может ошибаться. Надевайте часы на ночь."
    }

    /// На экране подробностей.
    static func explanation(parameters: ReadinessParameters = .early) -> String {
        "Последние \(PlanText.days(parameters.hrvWindow.currentDays)) сравниваются со всеми днями до них. "
            + "Дней мало, поэтому такая зона ошибается чаще обычной. На веса и на часы она не влияет "
            + "и пропадёт, когда наберётся личная норма."
    }
}
