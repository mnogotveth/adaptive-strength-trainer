import Foundation

// Показатели утра кружками относительно полосы нормы: экран «Старт» на часах. Считает iPhone, часы только рисуют:
// замеров за месяц, по которым строится норма, на часах нет.

extension ReadinessMetric: Codable {}

/// Один показатель.
struct ReadinessMark: Codable, Sendable, Equatable {
    /// Насколько показатель выпал. Слово, а не число: в файле и при разборе ошибок понятнее.
    enum Level: String, Codable, Sendable {
        case normal, low, far
    }

    var metric: ReadinessMetric
    /// Место относительно полосы: 0 середина, −1 нижний край, +1 верхний, вверх значит «больше».
    /// Положение и уровень отдельно: ровно на границе 0,5 SD показатель ещё в норме, а сон
    /// ровно 6 ч уже недосып, и по одному числу ±1 этого не различить.
    var position: Double
    var level: Level

    /// Дальше этого кружок не уходит: разница между «сильно» и «очень сильно» решения не меняет,
    /// а экран конечен.
    static let limit = 3.0

    var isOut: Bool { level != .normal }

    /// Сдвиг центра кружка от середины полосы, вверх плюс.
    ///
    /// Сторону края решает уровень, а не положение: кружок «в норме» целиком внутри полосы,
    /// выпавший целиком снаружи. Иначе у самой границы цвет спорил бы с местом.
    /// - Parameter outerSpace: сколько места за полосой есть сверх самого кружка.
    func offset(bandHalfHeight: Double, dotRadius: Double, outerSpace: Double) -> Double {
        let place = position.isFinite ? position : 0
        if !isOut { return min(max(place, -1), 1) * (bandHalfHeight - dotRadius) }
        let beyond = (min(max(abs(place), 1), Self.limit) - 1) / (Self.limit - 1)
        return (place < 0 ? -1 : 1) * (bandHalfHeight + dotRadius + beyond * outerSpace)
    }

    /// Для VoiceOver: «сон: мало».
    var spoken: String {
        let state = switch (metric, level) {
        case (_, .normal): "в норме"
        case (.variability, .low): "ниже нормы"
        case (.variability, .far): "сильно ниже нормы"
        case (.restingHeartRate, _): "выше обычного"
        case (.sleep, _): "мало"
        }
        return "\(metric.title.lowercased()): \(state)"
    }
}

extension ReadinessZone {
    /// Слово дня на часах. Отличается от `dayWord` только в красной зоне: «Лучше отдохнуть»
    /// на 40 мм налезает на время в углу экрана.
    var watchWord: String { self == .red ? "Отдохните" : dayWord }
}

/// Показатели утра и короткая причина зоны.
struct ReadinessMarks: Codable, Sendable, Equatable {
    /// Показателя, о котором нет данных, здесь нет: место в середине полосы значило бы «в норме».
    var marks: [ReadinessMark]
    var reason: String

    subscript(metric: ReadinessMetric) -> ReadinessMark? { marks.first { $0.metric == metric } }

    /// Все три показателя одной фразой, включая те, о которых данных нет.
    var spoken: String {
        ReadinessMetric.allCases
            .map { self[$0]?.spoken ?? "\($0.title.lowercased()): нет данных" }
            .joined(separator: ", ")
    }
}

extension ReadinessResult {
    /// nil, если зоны нет: без нормы нет и полосы.
    ///
    /// Полоса у всех трёх одна и значит «этот показатель зону не снижает». Край это порог
    /// расчёта: −0,5 SD у вариабельности, +1 SD у пульса покоя, 6 часов у сна. Второго края
    /// у порогов нет (вариабельность выше нормы и длинный сон не штрафуются), поэтому
    /// хорошая сторона упирается в край полосы.
    func readinessMarks(parameters: ReadinessParameters = .standard) -> ReadinessMarks? {
        guard case .zone = status else { return nil }
        let limit = ReadinessMark.limit
        var marks: [ReadinessMark] = []
        func add(_ metric: ReadinessMetric, _ position: Double?, _ range: ClosedRange<Double>) {
            guard let position, position.isFinite, let zone = indicatorZone(metric) else { return }
            let level: ReadinessMark.Level = switch zone {
            case .green: .normal
            case .yellow: .low
            case .red: .far
            }
            marks.append(ReadinessMark(metric: metric, position: min(max(position, range.lowerBound), range.upperBound),
                                       level: level))
        }
        add(.variability, hrv.baseline?.deviationSD.map { $0 / parameters.yellowBelowSD }, -limit...1)
        add(.restingHeartRate, restingHeartRate.baseline.deviationSD.map { $0 / parameters.restingHeartRateAboveSD }, -1...limit)
        // У сна нормы в SD нет: край 6 часов, середина 7.
        let (enough, deprived) = (parameters.sleepEnoughHours, parameters.sleepDeprivedHours)
        add(.sleep, sleep.lastNightSeconds.map { ($0 / 3600 - enough) / (enough - deprived) }, -limit...1)
        return ReadinessMarks(marks: marks, reason: shortReason(marks, parameters: parameters))
    }

    /// Причина в одну строку часов. Речь обо всех выпавших показателях, а не только о тех, что понизили
    /// зону: строка стоит над кружками и обязана совпадать с тем, что на них видно.
    /// Длиннее 26 букв нельзя: на 40 мм строка обрежется.
    private func shortReason(_ marks: [ReadinessMark], parameters: ReadinessParameters) -> String {
        let out = marks.filter(\.isOut)
        guard let first = out.first else {
            if sleep.sufficiency == .short, let seconds = sleep.lastNightSeconds {
                return "сон \(ReadinessReason.duration(seconds)), меньше \(WeightText.kilograms(parameters.sleepEnoughHours)) ч"
            }
            if marks.count < ReadinessMetric.allCases.count { return "вариабельность в норме" }
            if let z = hrv.baseline?.deviationSD, z > parameters.yellowBelowSD { return "показатели не хуже нормы" }
            return "все показатели в норме"
        }
        if out.count == ReadinessMetric.allCases.count { return "выпали все три показателя" }
        // Какие два, видно по цвету кружков и значков; названия вдвоём в строку не помещаются.
        if out.count > 1 { return "выпали два показателя" }
        switch first.metric {
        case .variability: return first.level == .far ? "вариабельность низкая" : "вариабельность снижена"
        case .restingHeartRate: return "пульс покоя выше обычного"
        case .sleep:
            if sleep.sufficiency == .deprivedTwoNights { return "две короткие ночи подряд" }
            return "короткая ночь, \(ReadinessReason.duration(sleep.lastNightSeconds ?? 0))"
        }
    }
}
