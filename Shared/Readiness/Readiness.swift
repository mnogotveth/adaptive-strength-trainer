import Foundation

// Утренний индекс готовности на день D.
// Вариабельность относительно личной нормы задаёт базовую зону, пульс покоя и сон только поправляют.
// Источники и выводы: docs/research/hrv-readiness.md (разделы A3, A4, C1-C6).

/// Зона готовности. Числа задают порядок: чем больше, тем хуже.
enum ReadinessZone: Int, Sendable, Codable, CaseIterable {
    case green = 0
    case yellow = 1
    case red = 2

    /// На одну ступень ниже; красная остаётся красной.
    func lowered() -> ReadinessZone {
        ReadinessZone(rawValue: rawValue + 1) ?? .red
    }
}

/// Итог для экрана: зона или «мало данных» (норма вариабельности ещё не набралась).
enum ReadinessStatus: Sendable, Codable, Equatable {
    case zone(ReadinessZone)
    case insufficientData
}

/// Категория сна по длительности ночи D (п. 3.6).
enum SleepSufficiency: String, Sendable, Codable, CaseIterable {
    /// У ночи D нет интервалов сна.
    case noData
    /// 7 ч и больше.
    case enough
    /// Больше 6 ч, но меньше 7 ч: только причина, зону не меняет.
    case short
    /// 6 ч и меньше, ночь D−1 больше 6 ч или нет данных.
    case deprived
    /// 6 ч и меньше две ночи подряд.
    case deprivedTwoNights
}

/// Вклад вариабельности.
struct HRVFactor: Sendable, Codable, Equatable {
    /// Канал, по которому посчитана зона, или канал для причины «мало данных»; nil, если замеров нет.
    let channel: HRVChannel?
    let baseline: RollingBaseline?
    /// Зона по одной вариабельности (до поправок); nil, если не готово.
    let zone: ReadinessZone?
}

/// Вклад пульса покоя.
struct RestingHeartRateFactor: Sendable, Codable, Equatable {
    let baseline: RollingBaseline
    /// Текущее значение выше нормы больше чем на `restingHeartRateAboveSD`.
    let isElevated: Bool
    /// Этот показатель опустил зону (п. 3.7). false при «мало данных» и при красной базе.
    let lowersZone: Bool
}

/// Вклад сна.
struct SleepFactor: Sendable, Codable, Equatable {
    /// Длительность сна ночи D, с; nil, если данных нет.
    let lastNightSeconds: TimeInterval?
    /// Длительность сна ночи D−1, с; nil, если данных нет.
    let previousNightSeconds: TimeInterval?
    let sufficiency: SleepSufficiency
    /// Этот показатель опустил зону (п. 3.7).
    let lowersZone: Bool
}

/// Причина для показа. Хранится перечислением, чтобы проверять точно; текст строится в ReadinessText.swift.
enum ReadinessReason: Sendable, Codable, Equatable {
    case hrvNoData
    case hrvCalibrating(days: Int, required: Int)
    case hrvTooFewRecent(days: Int, required: Int)
    case hrvFlatNorm
    case hrvWithinNorm(deviationSD: Double)
    case hrvAboveNorm(deviationSD: Double)
    case hrvBelowNorm(deviationSD: Double)
    case hrvFarBelowNorm(deviationSD: Double)
    case hrvFallbackSDNN
    case restingHRNotEnoughData
    case restingHRNormal(bpm: Double, normBpm: Double)
    case restingHRElevated(bpm: Double, normBpm: Double, deviationSD: Double)
    case sleepNoData
    case sleepEnough(seconds: TimeInterval)
    case sleepShort(seconds: TimeInterval)
    case sleepDeprived(seconds: TimeInterval)
    case sleepDeprivedTwoNights(lastSeconds: TimeInterval, previousSeconds: TimeInterval)
}

/// Параметры индекса. Откуда числа: docs/defense/readiness.md.
/// Границы 0,5 и 1 SD, 7 ч, 6 ч и 25 % взяты из литературы; остальное выбор по умолчанию,
/// уточняется в исследовательской части.
struct ReadinessParameters: Sendable, Equatable {
    /// Вариабельность: текущее значение 7 дней включая сегодня, не меньше 3 дней с замерами
    /// (Plews 2013, 2014); норма 30 дней перед ними, не меньше 14 (Vesterinen, Javaloyes, DeBlauw).
    var hrvWindow = BaselineWindow(currentDays: 7, currentEndOffset: 0, minCurrentDays: 3,
                                   normDays: 30, minNormDays: 14)
    /// Пульс покоя: Apple публикует значение в конце дня, утром сегодняшнего нет, поэтому окно
    /// кончается вчера. Среднее за 3 дня, не меньше 2 (Buchheit 2014 советует усреднять 3-4 дня).
    var restingHeartRateWindow = BaselineWindow(currentDays: 3, currentEndOffset: 1, minCurrentDays: 2,
                                                normDays: 30, minNormDays: 14)
    /// z < −yellowBelowSD: жёлтая; при z > +yellowBelowSD причина «выше нормы» (без штрафа).
    var yellowBelowSD = 0.5
    /// z < −redBelowSD: красная.
    var redBelowSD = 1.0
    /// Пульс повышен при z > этого (строго).
    var restingHeartRateAboveSD = 1.0
    /// 7 ч и больше: сна достаточно (AASM/SRS, Watson 2015).
    var sleepEnoughHours = 7.0
    /// 6 ч и меньше: недосып (Craven 2022).
    var sleepDeprivedHours = 6.0
    var greenMultiplier = 1.0
    /// DeBlauw 2021: между 0,5 и 1 SD объём и вес на штанге минус 25 %.
    var yellowMultiplier = 0.75
    /// У DeBlauw за 1 SD лёгкая работа вместо тренировки; половина веса наш перевод «лёгкой работы».
    var redMultiplier = 0.5
    /// Свой RMSSD раньше SDNN (SDNN запасной вход); «Дыхание» раньше фоновых серий
    /// (одинаковые условия замера каждое утро). Каналов вне списка индекс не использует.
    var channelPriority: [HRVChannel] = [
        HRVChannel(metric: .rmssd, context: .breathing), HRVChannel(metric: .rmssd, context: .background),
        HRVChannel(metric: .sdnn, context: .breathing), HRVChannel(metric: .sdnn, context: .background),
    ]

    static let standard = ReadinessParameters()

    /// Оба окна верны; 0 < yellowBelowSD < redBelowSD, конечные; restingHeartRateAboveSD конечное > 0;
    /// 0 < sleepDeprivedHours < sleepEnoughHours, конечные; 0 < red ≤ yellow ≤ green, конечные;
    /// channelPriority не пуст и без повторов.
    var isValid: Bool {
        hrvWindow.isValid && restingHeartRateWindow.isValid
            && yellowBelowSD.isFinite && redBelowSD.isFinite && yellowBelowSD > 0 && yellowBelowSD < redBelowSD
            && restingHeartRateAboveSD.isFinite && restingHeartRateAboveSD > 0
            && sleepEnoughHours.isFinite && sleepDeprivedHours.isFinite
            && sleepDeprivedHours > 0 && sleepDeprivedHours < sleepEnoughHours
            && greenMultiplier.isFinite && yellowMultiplier.isFinite && redMultiplier.isFinite
            && redMultiplier > 0 && redMultiplier <= yellowMultiplier && yellowMultiplier <= greenMultiplier
            && !channelPriority.isEmpty && Set(channelPriority).count == channelPriority.count
    }

    func loadMultiplier(for zone: ReadinessZone) -> Double {
        switch zone {
        case .green: greenMultiplier
        case .yellow: yellowMultiplier
        case .red: redMultiplier
        }
    }
}

/// Индекс готовности на день D.
struct ReadinessResult: Sendable, Codable, Equatable {
    /// calendar.startOfDay(for: day).
    let day: Date
    let status: ReadinessStatus
    /// На него шаг 006 умножает вес следующей тренировки.
    let loadMultiplier: Double
    let hrv: HRVFactor
    let restingHeartRate: RestingHeartRateFactor
    let sleep: SleepFactor
    /// Порядок: вариабельность, (запасной SDNN), пульс покоя, сон. 3 или 4 причины.
    let reasons: [ReadinessReason]
}

enum ReadinessCalculator {
    /// Множитель при «мало данных»: в базовый период исследований тренировались по плану
    /// (DeBlauw, Vesterinen). Не берётся из greenMultiplier: «по плану» значит без изменений.
    static let insufficientDataMultiplier = 1.0

    /// Индекс на день `day` (любой момент дня). Все входы уже переведены на краю приложения;
    /// день любого входа определяется только через `ReadinessDays` и `calendar`.
    static func assess(day: Date,
                       hrv: [HRVReading],
                       restingHeartRate: [RestingHeartRateReading],
                       asleepIntervals: [DateInterval],
                       calendar: Calendar,
                       parameters: ReadinessParameters = .standard) -> ReadinessResult {
        precondition(parameters.isValid, "Неверные параметры индекса готовности")

        // 3.4. Вариабельность.
        let hrvFactor = hrvFactor(day: day, readings: hrv, calendar: calendar, parameters: parameters)

        // 3.5. Пульс покоя: день по дате образца, несколько значений за день усредняются.
        // Сегодняшний и будущие дни отсекает окно (оно кончается вчера).
        let rhrValues = restingHeartRate
            .filter { $0.bpm.isFinite && $0.bpm > 0 }
            .map { (date: $0.date, value: $0.bpm) }
        let rhrDaily = ReadinessDays.dailyMeans(rhrValues, from: day, calendar: calendar, morningOnly: false)
        let rhrBaseline = RollingBaseline.compute(dailyValues: rhrDaily, window: parameters.restingHeartRateWindow)
        var isElevated = false
        if rhrBaseline.status == .ready, let z = rhrBaseline.deviationSD {
            isElevated = z > parameters.restingHeartRateAboveSD
        }

        // 3.6. Сон: ночь D и ночь D−1.
        let lastNight = ReadinessDays.nightSleepSeconds(night: 0, intervals: asleepIntervals, day: day, calendar: calendar)
        let previousNight = ReadinessDays.nightSleepSeconds(night: -1, intervals: asleepIntervals, day: day, calendar: calendar)
        let sufficiency = sleepSufficiency(last: lastNight, previous: previousNight, parameters: parameters)

        // 3.7. Итоговая зона. Одна ночь ≤ 6 ч делает зону не выше жёлтой; две такие ночи подряд
        // или повышенный пульс опускают на одну ступень; вместе тоже не больше чем на одну ступень:
        // одна короткая ночь мало влияет на силу, пульс менее чувствителен, чем вариабельность (C3, C4).
        let status: ReadinessStatus
        let multiplier: Double
        var rhrLowers = false
        var sleepLowers = false
        if let base = hrvFactor.zone {
            rhrLowers = isElevated && base != .red
            sleepLowers = (sufficiency == .deprivedTwoNights && base != .red)
                || (sufficiency == .deprived && base == .green)
            let final = (rhrLowers || sleepLowers) ? base.lowered() : base
            status = .zone(final)
            multiplier = parameters.loadMultiplier(for: final)
        } else {
            // Норма вариабельности не готова: пульс и сон зону не меняют (менять нечего).
            status = .insufficientData
            multiplier = insufficientDataMultiplier
        }

        let rhrFactor = RestingHeartRateFactor(baseline: rhrBaseline, isElevated: isElevated, lowersZone: rhrLowers)
        let sleepFactor = SleepFactor(lastNightSeconds: lastNight, previousNightSeconds: previousNight,
                                      sufficiency: sufficiency, lowersZone: sleepLowers)

        // 3.8. Причины: по одной на показатель.
        var reasons = [hrvReason(hrvFactor, parameters: parameters)]
        if hrvFactor.channel?.metric == .sdnn {
            reasons.append(.hrvFallbackSDNN)
        }
        reasons.append(restingHeartRateReason(rhrFactor))
        reasons.append(sleepReason(sleepFactor))

        return ReadinessResult(
            day: calendar.startOfDay(for: day),
            status: status,
            loadMultiplier: multiplier,
            hrv: hrvFactor,
            restingHeartRate: rhrFactor,
            sleep: sleepFactor,
            reasons: reasons
        )
    }

    /// С какого момента краю читать историю: начало дня D минус самое дальнее окно
    /// (по умолчанию 36 дней: норма вариабельности −36…−7). Сон требует 2 дня, пульс 33.
    static func historyStart(for day: Date, calendar: Calendar,
                             parameters: ReadinessParameters = .standard) -> Date {
        precondition(parameters.isValid, "Неверные параметры индекса готовности")
        // Ночь D−1 начинается не раньше D−2 12:00, поэтому сну хватает двух дней.
        let sleepDays = 2
        let days = max(-parameters.hrvWindow.normRange.lowerBound,
                       -parameters.restingHeartRateWindow.normRange.lowerBound,
                       sleepDays)
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: day)) else {
            preconditionFailure("Календарь не смог отсчитать дни назад")
        }
        return start
    }

    /// Зона по одной вариабельности. Ровно −0,5 SD зелёная («не ниже нормы минус 0,5 SD»),
    /// ровно −1 SD жёлтая (красная «ниже −1 SD»). Выход выше нормы не штрафуется.
    static func hrvZone(deviationSD z: Double, parameters: ReadinessParameters) -> ReadinessZone {
        if z < -parameters.redBelowSD { return .red }
        if z < -parameters.yellowBelowSD { return .yellow }
        return .green
    }

    // MARK: - Части расчёта

    /// 3.4: норма по каждому каналу из channelPriority, выбор канала.
    private static func hrvFactor(day: Date, readings: [HRVReading], calendar: Calendar,
                                  parameters: ReadinessParameters) -> HRVFactor {
        let evaluated = parameters.channelPriority.map { channel -> (channel: HRVChannel, baseline: RollingBaseline) in
            let values = readings
                .filter { $0.channel == channel }
                .map { (date: $0.date, value: $0.lnValue) }
            let daily = ReadinessDays.dailyMeans(values, from: day, calendar: calendar, morningOnly: true)
            return (channel, RollingBaseline.compute(dailyValues: daily, window: parameters.hrvWindow))
        }

        // 1. Первый по порядку готовый канал: по нему считается зона.
        if let chosen = evaluated.first(where: { $0.baseline.status == .ready }) {
            let zone = chosen.baseline.deviationSD.map { hrvZone(deviationSD: $0, parameters: parameters) }
            return HRVFactor(channel: chosen.channel, baseline: chosen.baseline, zone: zone)
        }

        // 2. Готовых нет: для причины канал с наибольшим числом дней в норме среди каналов,
        // у которых есть хоть один день в окнах. При равенстве раньше по порядку (строгое «больше»):
        // так причина говорит о канале, который ближе всего к готовности.
        var best: (channel: HRVChannel, baseline: RollingBaseline)?
        for item in evaluated where item.baseline.normDays + item.baseline.currentDays > 0 {
            if let current = best, item.baseline.normDays <= current.baseline.normDays { continue }
            best = item
        }
        return HRVFactor(channel: best?.channel, baseline: best?.baseline, zone: nil)
    }

    /// 3.6. Сравнение по точным секундам (6 ч = 21 600 с), округление только в тексте.
    private static func sleepSufficiency(last: TimeInterval?, previous: TimeInterval?,
                                         parameters: ReadinessParameters) -> SleepSufficiency {
        let enoughSeconds = parameters.sleepEnoughHours * 3600
        let deprivedSeconds = parameters.sleepDeprivedHours * 3600
        guard let last else { return .noData }
        if last >= enoughSeconds { return .enough }
        if last > deprivedSeconds { return .short }
        if let previous, previous <= deprivedSeconds { return .deprivedTwoNights }
        return .deprived
    }

    private static func hrvReason(_ factor: HRVFactor, parameters: ReadinessParameters) -> ReadinessReason {
        guard let baseline = factor.baseline else { return .hrvNoData }
        switch baseline.status {
        case .calibrating:
            return .hrvCalibrating(days: baseline.normDays, required: parameters.hrvWindow.minNormDays)
        case .tooFewRecent:
            return .hrvTooFewRecent(days: baseline.currentDays, required: parameters.hrvWindow.minCurrentDays)
        case .flatNorm:
            return .hrvFlatNorm
        case .ready:
            guard let z = baseline.deviationSD, let zone = factor.zone else {
                preconditionFailure("У готовой нормы всегда есть отклонение и зона")
            }
            switch zone {
            // «Выше нормы» с той же шириной коридора 0,5 SD, что и жёлтая граница снизу.
            case .green: return z > parameters.yellowBelowSD ? .hrvAboveNorm(deviationSD: z) : .hrvWithinNorm(deviationSD: z)
            case .yellow: return .hrvBelowNorm(deviationSD: z)
            case .red: return .hrvFarBelowNorm(deviationSD: z)
            }
        }
    }

    private static func restingHeartRateReason(_ factor: RestingHeartRateFactor) -> ReadinessReason {
        let baseline = factor.baseline
        guard baseline.status == .ready, let bpm = baseline.currentMean, let norm = baseline.normMean,
              let z = baseline.deviationSD else {
            return .restingHRNotEnoughData
        }
        return factor.isElevated
            ? .restingHRElevated(bpm: bpm, normBpm: norm, deviationSD: z)
            : .restingHRNormal(bpm: bpm, normBpm: norm)
    }

    private static func sleepReason(_ factor: SleepFactor) -> ReadinessReason {
        guard let last = factor.lastNightSeconds else { return .sleepNoData }
        switch factor.sufficiency {
        case .noData: return .sleepNoData
        case .enough: return .sleepEnough(seconds: last)
        case .short: return .sleepShort(seconds: last)
        case .deprived: return .sleepDeprived(seconds: last)
        case .deprivedTwoNights:
            return .sleepDeprivedTwoNights(lastSeconds: last, previousSeconds: factor.previousNightSeconds ?? 0)
        }
    }
}
