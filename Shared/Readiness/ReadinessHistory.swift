import Foundation

// Ряды для графиков «Сегодня» и зоны прошлых дней.
//
// Правил расчёта здесь нет: ряды строятся теми же функциями, что и сама готовность
// (`ReadinessDays`, `RollingBaseline`, `ReadinessCalculator.assess`). Своя формула могла бы
// с ней разойтись, и график объяснял бы не ту зону, которую видит человек.

/// Показатель на графике.
enum ReadinessMetric: String, Sendable, CaseIterable {
    case variability, restingHeartRate, sleep
}

/// Бледная полоса за линией: личная норма, а у сна рекомендация.
struct MetricBand: Sendable, Codable, Equatable {
    let low: Double
    /// nil: сверху не ограничена (сон).
    let high: Double?
}

/// Ряд одного показателя. Единицы: мс, уд/мин, ч. Ключ: номер дня −13…0 относительно D,
/// а не дата: перевод часов на расстояния по оси не влияет. Нет ключа: нет данных.
struct MetricSeries: Sendable, Codable, Equatable {
    let metric: ReadinessMetric
    let line: [Int: Double]
    /// Отдельные дни. Только у вариабельности, где линия это среднее за неделю.
    let dots: [Int: Double]
    let band: MetricBand?

    /// Куски подряд идущих дней по возрастанию. Между кусками на графике разрыв:
    /// соединить их значило бы показать данные, которых не было.
    var segments: [[Int]] {
        var result: [[Int]] = []
        for day in line.keys.sorted() {
            if let last = result.last?.last, last + 1 == day {
                result[result.count - 1].append(day)
            } else {
                result.append([day])
            }
        }
        return result
    }

    var lastDay: Int? { line.keys.max() }

    /// Границы оси Y: данные и полоса с запасом 10 %. С нуля не начинаем: колебания
    /// в несколько миллисекунд превратились бы в прямую. nil: показывать нечего.
    var scale: ClosedRange<Double>? {
        guard !line.isEmpty || !dots.isEmpty else { return nil }
        let values = Array(line.values) + Array(dots.values) + [band?.low, band?.high].compactMap { $0 }
        guard let low = values.min(), let high = values.max() else { return nil }
        // Одно значение без полосы: размаха нет, а ось нулевой высоты не нарисовать.
        let margin = high > low ? (high - low) * 0.1 : 1
        return (low - margin) ... (high + margin)
    }
}

/// История для «Сегодня»: три ряда за 14 дней и зоны за неделю.
struct ReadinessHistory: Sendable, Codable, Equatable {
    static let chartDays = 14
    static let weekDays = 7
    static let chartRange = -(chartDays - 1) ... 0
    static let weekRange = -(weekDays - 1) ... 0

    /// Полночь дня D.
    let day: Date
    let series: [ReadinessMetric: MetricSeries]
    /// Ключи −6…0. Нет ключа: зоны не было или пересчитать её честно нельзя.
    let zones: [Int: ReadinessZone]

    /// - Parameters:
    ///   - result: готовый итог на день D: из него канал вариабельности, нормы и зона сегодня.
    ///   - canRebuildPastZones: замеры прочитаны с `readingStart`. Иначе норма прошлого дня
    ///     собралась бы по обрезанному окну и зона могла бы выйти другой.
    static func make(day: Date, result: ReadinessResult, hrv: [HRVReading],
                     restingHeartRate: [RestingHeartRateReading], asleepIntervals: [DateInterval],
                     canRebuildPastZones: Bool, calendar: Calendar,
                     parameters: ReadinessParameters = .standard) -> ReadinessHistory {
        precondition(parameters.isValid, "Неверные параметры индекса готовности")

        var zones: [Int: ReadinessZone] = [:]
        if case .zone(let zone) = result.status { zones[0] = zone }
        if canRebuildPastZones {
            for offset in weekRange where offset < 0 {
                let past = ReadinessCalculator.assess(
                    day: date(offset, from: day, calendar: calendar), hrv: hrv, restingHeartRate: restingHeartRate,
                    asleepIntervals: asleepIntervals, calendar: calendar, parameters: parameters)
                if case .zone(let zone) = past.status { zones[offset] = zone }
            }
        }

        return ReadinessHistory(
            day: calendar.startOfDay(for: day),
            series: [
                .variability: variability(day: day, factor: result.hrv, readings: hrv,
                                          calendar: calendar, parameters: parameters),
                .restingHeartRate: resting(day: day, baseline: result.restingHeartRate.baseline,
                                           readings: restingHeartRate, calendar: calendar, parameters: parameters),
                .sleep: sleep(day: day, intervals: asleepIntervals, calendar: calendar, parameters: parameters),
            ],
            zones: zones)
    }

    // MARK: - Что читать

    /// Начало дня D−14: ночь −13 начинается не раньше полудня D−14.
    static func sleepStart(for day: Date, calendar: Calendar) -> Date {
        date(-chartDays, from: day, calendar: calendar)
    }

    /// Начало самого дальнего окна для самого дальнего дня недели (по умолчанию D−42).
    static func readingStart(for day: Date, calendar: Calendar,
                             parameters: ReadinessParameters = .standard) -> Date {
        ReadinessCalculator.historyStart(for: date(weekRange.lowerBound, from: day, calendar: calendar),
                                         calendar: calendar, parameters: parameters)
    }

    /// Утренние серии дней −42…−37: те, что расчёт на сегодня не читает.
    static func extraSeriesToRead(_ series: [ReadinessInput.SeriesRef], day: Date, calendar: Calendar,
                                  parameters: ReadinessParameters = .standard) -> [ReadinessInput.SeriesRef] {
        let oldest = date(weekRange.lowerBound, from: day, calendar: calendar)
        let today = Set(ReadinessInput.seriesToRead(series, day: day, calendar: calendar, parameters: parameters).map(\.id))
        return ReadinessInput.seriesToRead(series, day: oldest, calendar: calendar, parameters: parameters)
            .filter { !today.contains($0.id) }
    }

    // MARK: - Экран

    /// Номер дня под пальцем; nil для нечислового. За краями графика крайний день.
    static func dayNumber(at x: Double) -> Int? {
        guard x.isFinite else { return nil }
        // Сначала границы, потом Int: слишком большое число уронило бы программу.
        return Int(min(max(x, Double(chartRange.lowerBound)), Double(chartRange.upperBound)).rounded())
    }

    /// Дни −6…0, в которые была тренировка.
    static func trainingDays(_ dates: [Date], now: Date, calendar: Calendar) -> Set<Int> {
        Set(dates.map { ReadinessDays.dayOffset(of: $0, from: now, calendar: calendar) }.filter(weekRange.contains))
    }

    // MARK: - Ряды

    private static func variability(day: Date, factor: HRVFactor, readings: [HRVReading], calendar: Calendar,
                                    parameters: ReadinessParameters) -> MetricSeries {
        guard let channel = factor.channel else {
            return MetricSeries(metric: .variability, line: [:], dots: [:], band: nil)
        }
        let values = readings.filter { $0.channel == channel }.map { (date: $0.date, value: $0.lnValue) }
        let daily = ReadinessDays.dailyMeans(values, from: day, calendar: calendar, morningOnly: true)

        var line: [Int: Double] = [:]
        var dots: [Int: Double] = [:]
        for offset in chartRange {
            dots[offset] = daily[offset].map { exp($0) }
            // Дни сдвигаются так, чтобы offset стал нулём, и идут в тот же расчёт, что и зона.
            // Поэтому последняя точка линии равна числу, по которому зона посчитана.
            let shifted = Dictionary(uniqueKeysWithValues: daily.map { ($0.key - offset, $0.value) })
            let baseline = RollingBaseline.compute(dailyValues: shifted, window: parameters.hrvWindow)
            if baseline.currentDays >= parameters.hrvWindow.minCurrentDays, let mean = baseline.currentMean {
                line[offset] = exp(mean)
            }
        }
        // Нижний край это граница зелёной зоны: ниже линия, жёлтая зона.
        var band: MetricBand?
        if let norm = readyNorm(factor.baseline) {
            band = MetricBand(low: exp(norm.mean - parameters.yellowBelowSD * norm.sd),
                              high: exp(norm.mean + parameters.yellowBelowSD * norm.sd))
        }
        return MetricSeries(metric: .variability, line: line, dots: dots, band: band)
    }

    private static func resting(day: Date, baseline: RollingBaseline, readings: [RestingHeartRateReading],
                                calendar: Calendar, parameters: ReadinessParameters) -> MetricSeries {
        let values = readings.filter { $0.bpm.isFinite && $0.bpm > 0 }.map { (date: $0.date, value: $0.bpm) }
        let daily = ReadinessDays.dailyMeans(values, from: day, calendar: calendar, morningOnly: false)
        let band = readyNorm(baseline).map { norm in
            MetricBand(low: norm.mean - parameters.restingHeartRateAboveSD * norm.sd,
                       high: norm.mean + parameters.restingHeartRateAboveSD * norm.sd)
        }
        return MetricSeries(metric: .restingHeartRate, line: daily.filter { chartRange.contains($0.key) },
                            dots: [:], band: band)
    }

    private static func sleep(day: Date, intervals: [DateInterval], calendar: Calendar,
                              parameters: ReadinessParameters) -> MetricSeries {
        var line: [Int: Double] = [:]
        for night in chartRange {
            line[night] = ReadinessDays.asleepSeconds(night: night, intervals: intervals, day: day, calendar: calendar)
                .map { $0 / 3600 }
        }
        return MetricSeries(metric: .sleep, line: line, dots: [:],
                            band: MetricBand(low: parameters.sleepEnoughHours, high: nil))
    }

    /// Норма, с которой расчёт сравнивал сегодня; nil, если он её не использовал.
    private static func readyNorm(_ baseline: RollingBaseline?) -> (mean: Double, sd: Double)? {
        guard let baseline, baseline.status == .ready, let mean = baseline.normMean, let sd = baseline.normSD else {
            return nil
        }
        return (mean, sd)
    }

    /// Полночь дня D+offset. Календарём, а не секундами: сутки бывают 23 и 25 часов.
    private static func date(_ offset: Int, from day: Date, calendar: Calendar) -> Date {
        guard let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: day)) else {
            preconditionFailure("Календарь не смог отсчитать дни")
        }
        return date
    }
}
