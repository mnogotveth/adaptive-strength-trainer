import Foundation

// Что показать о готовности на «Сегодня».
// Выбор состояния и слова лежат здесь, а не в коде экрана: так их проверяет самотест.

/// Состояние готовности на экране.
enum TodayPanel: Sendable, Equatable {
    case unavailable
    case zone(ReadinessZone)
    /// Норма набирается: дней в ней сейчас и сколько нужно.
    case gathering(days: Int, required: Int)
    /// Норма набирается, но предварительная зона уже есть. На веса она не влияет.
    case early(ReadinessZone, days: Int, required: Int)
    case noZone(ReadinessReason)
    case failed(String)
    case loading
    case notCalculated

    /// Порядок проверок важен, первая подошедшая побеждает. Готовая зона стоит раньше загрузки
    /// и ошибки: неудачное обновление не повод прятать сегодняшний итог.
    static func resolve(isHealthAvailable: Bool, isLoading: Bool, accessError: String?, readErrors: [String],
                        readiness: TodayReadiness, result: ReadinessResult?,
                        early: ReadinessResult?) -> TodayPanel {
        guard isHealthAvailable else { return .unavailable }
        switch readiness {
        case .zone(let zone, _):
            return .zone(zone)
        case .insufficientData:
            let reason = result?.reasons.first ?? .hrvNoData
            if case let .hrvCalibrating(days, required) = reason {
                if case .zone(let zone) = early?.status { return .early(zone, days: days, required: required) }
                return .gathering(days: days, required: required)
            }
            // Замеров нет, потому что чтение упало: говорить «данных нет» было бы неправдой.
            if reason == .hrvNoData, let error = readErrors.first { return .failed(error) }
            return .noZone(reason)
        case .notCalculated:
            if isLoading { return .loading }
            if let accessError { return .failed(accessError) }
            return .notCalculated
        }
    }

    /// Показывать ли графики. Зона для них не нужна: пока норма набирается (это недели),
    /// человек уже видит свои дни, только без полосы нормы.
    var showsChart: Bool {
        switch self {
        case .zone, .gathering, .early, .noZone: true
        case .unavailable, .failed, .loading, .notCalculated: false
        }
    }

    /// Что готовность сделала с весом.
    /// - Parameter isLightened: хоть один вес в задании стал меньше планового.
    static func weightText(multiplier: Double, isLightened: Bool) -> String {
        guard multiplier.isFinite, multiplier > 0, multiplier < 1 else { return "Веса по плану" }
        // Пустой гриф легче не сделать: обещать снижение, которого нет, нельзя.
        guard isLightened else { return "Вес меньше уже не сделать" }
        // «Примерно»: после округления до блинов выходит не ровно столько.
        return "Вес примерно на \(Int(((1 - multiplier) * 100).rounded())) % ниже плана"
    }

    /// День недели словами: «19 декабря: полегче, была тренировка».
    static func dayText(_ date: String, zone: ReadinessZone?, hasTraining: Bool) -> String {
        "\(date): \(zone?.dayWord.lowercased() ?? "зоны нет")" + (hasTraining ? ", была тренировка" : "")
    }
}

extension ReadinessZone {
    /// Главное слово дня. `name` и `hint` остаются прежними: их берут часы.
    var dayWord: String {
        switch self {
        case .green: "По плану"
        case .yellow: "Полегче"
        case .red: "Лучше отдохнуть"
        }
    }
}

extension ReadinessResult {
    /// Причины, которые объясняют именно эту зону. В зелёной вариабельность и сон (если он есть),
    /// в остальных только то, что зону понизило: рядом с «Полегче» фраза «вариабельность
    /// в норме» сбивала бы с толку. Все причины остаются в подробностях.
    var mainReasons: [ReadinessReason] {
        // Порядок задан расчётом: вариабельность первая, пульс предпоследний, сон последний.
        guard case .zone(let zone) = status, reasons.count >= 3 else { return Array(reasons.prefix(1)) }
        let (variability, resting, sleepReason) = (reasons[0], reasons[reasons.count - 2], reasons[reasons.count - 1])
        if zone == .green {
            return sleep.lastNightSeconds == nil ? [variability] : [variability, sleepReason]
        }
        var main: [ReadinessReason] = []
        if hrv.zone != .green { main.append(variability) }
        if restingHeartRate.lowersZone { main.append(resting) }
        if sleep.lowersZone { main.append(sleepReason) }
        return main
    }

    /// Зона, которую дал бы один этот показатель при хорошей вариабельности; nil: сказать нечего.
    func indicatorZone(_ metric: ReadinessMetric) -> ReadinessZone? {
        switch metric {
        case .variability:
            return hrv.zone
        case .restingHeartRate:
            if restingHeartRate.isElevated { return .yellow }
            return restingHeartRate.baseline.status == .ready ? .green : nil
        case .sleep:
            switch sleep.sufficiency {
            case .noData: return nil
            case .enough, .short: return .green
            case .deprived, .deprivedTwoNights: return .yellow
            }
        }
    }

    /// Число, по которому показатель оценивался, в единицах графика; nil: данных нет.
    func indicatorValue(_ metric: ReadinessMetric) -> Double? {
        switch metric {
        case .variability: hrv.baseline?.currentMean.map { exp($0) }
        case .restingHeartRate: restingHeartRate.baseline.currentMean
        case .sleep: sleep.lastNightSeconds.map { $0 / 3600 }
        }
    }
}

extension ReadinessMetric {
    var title: String {
        switch self {
        case .variability: "Вариабельность"
        case .restingHeartRate: "Пульс покоя"
        case .sleep: "Сон"
        }
    }

    /// Подпись над числом на «Сегодня». У вариабельности и пульса это среднее за окно, а не
    /// сегодняшний замер, и окно названо: на графике рядом стоит значение одного дня.
    func tileTitle(parameters: ReadinessParameters = .standard) -> String {
        switch self {
        case .variability: "HRV за \(PlanText.days(parameters.hrvWindow.currentDays))"
        case .restingHeartRate: "Пульс за \(PlanText.days(parameters.restingHeartRateWindow.currentDays))"
        case .sleep: title
        }
    }

    /// «46 мс», «56 уд/мин», «7 ч 30 мин». Вход в единицах графика (сон в часах).
    func valueText(_ value: Double) -> String {
        switch self {
        case .variability: "\(ReadinessReason.number(value, digits: 0)) мс"
        case .restingHeartRate: "\(ReadinessReason.number(value, digits: 0)) уд/мин"
        case .sleep: ReadinessReason.duration(value * 3600)
        }
    }
}

extension MetricSeries {
    /// День, выбранный сначала: последний со значением.
    var initialDay: Int { lastDay ?? 0 }

    /// Значение самого дня, а не среднее: рядом написано, какой это день.
    func valueText(on day: Int) -> String {
        daily[day].map(metric.valueText) ?? "нет данных"
    }

    /// Число у точки на графике, без единицы: она стоит в значении над графиком.
    func labelText(on day: Int) -> String? {
        guard let value = daily[day] else { return nil }
        return metric == .sleep ? metric.valueText(value) : ReadinessReason.number(value, digits: 0)
    }

    /// Подпись под графиком: что значит пунктир или полоса.
    func caption(parameters: ReadinessParameters = .standard) -> String {
        switch metric {
        case .variability:
            // Пока среднего нет на графике, обещать пунктир нельзя.
            guard !averageSegments.isEmpty else { return normText }
            return "пунктир: среднее за \(PlanText.days(parameters.hrvWindow.currentDays)), \(normText)"
        case .restingHeartRate:
            return normText
        case .sleep:
            return "нужно от \(WeightText.kilograms(parameters.sleepEnoughHours)) часов"
        }
    }

    private var normText: String {
        guard let band, let high = band.high else { return "личной нормы пока нет" }
        return "ваша норма \(ReadinessReason.number(band.low, digits: 0))-\(ReadinessReason.number(high, digits: 0))"
    }
}
