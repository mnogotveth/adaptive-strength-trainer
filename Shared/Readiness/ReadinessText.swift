import Foundation

// Тексты для экрана «Готовность».
// Числа: String(format:) без локали даёт точку, её меняем на запятую (русская запись).

extension ReadinessStatus {
    /// Заголовок статуса для экрана.
    var title: String {
        switch self {
        case .zone(.green): "Зелёная зона: тренировка по плану"
        case .zone(.yellow): "Жёлтая зона: облегчённая тренировка"
        case .zone(.red): "Красная зона: лучше отдохнуть"
        case .insufficientData: "Мало данных: тренировка по плану"
        }
    }
}

extension ReadinessReason {
    /// Короткая причина по-русски.
    var text: String {
        switch self {
        case .hrvNoData:
            "Вариабельность: замеров нет"
        case let .hrvCalibrating(days, required):
            "Вариабельность: норма набирается (дней с замерами \(days), нужно \(required))"
        case let .hrvTooFewRecent(days, required):
            "Вариабельность: мало замеров за неделю (дней с замерами \(days), нужно \(required))"
        case .hrvFlatNorm:
            "Вариабельность: в норме нет разброса, проверьте данные"
        case .hrvWithinNorm:
            "Вариабельность в норме"
        case let .hrvAboveNorm(z):
            "Вариабельность выше нормы на \(Self.sd(z)) SD, нагрузку не снижаем"
        case let .hrvBelowNorm(z):
            "Вариабельность ниже нормы на \(Self.sd(z)) SD"
        case let .hrvFarBelowNorm(z):
            "Вариабельность сильно ниже нормы, на \(Self.sd(z)) SD"
        case .hrvFallbackSDNN:
            "Вариабельность по SDNN от Apple: своих замеров RMSSD не хватило"
        case .restingHRNotEnoughData:
            "Пульс покоя: мало данных, не учитывается"
        case let .restingHRNormal(bpm, _):
            "Пульс покоя \(Self.number(bpm, digits: 0)) уд/мин, в норме"
        case let .restingHRElevated(bpm, normBpm, _):
            "Пульс покоя \(Self.number(bpm, digits: 0)) уд/мин, выше обычного (\(Self.number(normBpm, digits: 0)))"
        case .sleepNoData:
            "Сон: целой записи за ночь нет"
        case let .sleepEnough(seconds):
            "Сон \(Self.duration(seconds))"
        case let .sleepShort(seconds):
            "Сон \(Self.duration(seconds)), меньше рекомендуемого"
        case let .sleepDeprived(seconds):
            "Сон \(Self.duration(seconds)), недосып"
        case let .sleepDeprivedTwoNights(lastSeconds, _):
            "Сон \(Self.duration(lastSeconds)), недосып вторую ночь подряд"
        }
    }

    /// |z| с одним знаком после запятой: знак уже сказан словами «выше» или «ниже».
    private static func sd(_ z: Double) -> String {
        number(abs(z), digits: 1)
    }

    static func number(_ x: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", x).replacingOccurrences(of: ".", with: ",")
    }

    /// Секунды округляются до целых минут, дальше часы и минуты: «7 ч», «6 ч 30 мин», «45 мин».
    static func duration(_ seconds: TimeInterval) -> String {
        // Int(NaN) и Int(слишком большого) аварийно завершают программу; из расчёта такие
        // значения не приходят, но причину может собрать и экран (например, для превью).
        guard seconds.isFinite, seconds >= 0, seconds < 1e9 else { return "?" }
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 { return "\(minutes) мин" }
        return minutes == 0 ? "\(hours) ч" : "\(hours) ч \(minutes) мин"
    }
}
