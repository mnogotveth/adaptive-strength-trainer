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

extension ReadinessMetric {
    /// Наименьший размах оси Y в единицах графика: мс, уд/мин, ч. Это выбор вида, а не порог
    /// из литературы: обычная разница соседних дней должна выглядеть небольшой.
    var minimumSpan: Double {
        switch self {
        case .variability: 20
        case .restingHeartRate: 10
        case .sleep: 2
        }
    }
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
    /// Значение самого дня. Это главная линия графика у всех трёх показателей.
    let daily: [Int: Double]
    /// Среднее за окно, по которому считается зона. Только у вариабельности, у остальных пусто.
    let average: [Int: Double]
    let band: MetricBand?

    /// Куски главной линии. Между кусками на графике разрыв: соединить их значило бы показать
    /// данные, которых не было. Кусок из одного дня это просто точка.
    var dailySegments: [[Int]] { Self.runs(daily.keys) }

    /// Куски линии среднего. Кусков из одного дня нет: линию из одной точки не видно.
    var averageSegments: [[Int]] { Self.runs(average.keys).filter { $0.count > 1 } }

    /// Среднее, которое видно на графике. Одиночный день пунктира не даёт, поэтому и ось
    /// под него не строится: иначе вместо «данных нет» человек увидел бы пустое поле.
    var drawnAverage: [Int: Double] {
        let days = Set(averageSegments.joined())
        return average.filter { days.contains($0.key) }
    }

    /// Подряд идущие дни по возрастанию.
    private static func runs(_ days: some Sequence<Int>) -> [[Int]] {
        var result: [[Int]] = []
        for day in days.sorted() {
            if let last = result.last?.last, last + 1 == day {
                result[result.count - 1].append(day)
            } else {
                result.append([day])
            }
        }
        return result
    }

    var lastDay: Int? { daily.keys.max() }

    /// Дни с наибольшим и наименьшим значением: их числа подписаны на графике вместо оси Y.
    /// Из равных берётся последний. nil: значений меньше двух или после округления они одинаковые.
    var extremes: (highest: Int, lowest: Int)? {
        let days = daily.sorted { $0.key < $1.key }
        guard let high = days.map(\.value).max(), let low = days.map(\.value).min(), high > low,
              let highest = days.last(where: { $0.value == high })?.key,
              let lowest = days.last(where: { $0.value == low })?.key,
              // 45,1 и 45,4: две подписи «45» на разной высоте только запутали бы.
              labelText(on: highest) != labelText(on: lowest) else { return nil }
        return (highest, lowest)
    }

    /// Границы оси Y: данные и полоса с запасом 10 %. С нуля не начинаем: колебания
    /// в несколько миллисекунд превратились бы в прямую. Но и меньше `minimumSpan` ось не бывает,
    /// иначе разница в 2 удара выглядела бы обрывом на всю высоту. nil: показывать нечего.
    var scale: ClosedRange<Double>? {
        let shown = Array(daily.values) + Array(drawnAverage.values)
        guard !shown.isEmpty else { return nil }
        let values = shown + [band?.low, band?.high].compactMap { $0 }
        guard let low = values.min(), let high = values.max() else { return nil }
        let span = max(high - low, metric.minimumSpan)
        let middle = (low + high) / 2
        // Половина размаха и запас по 10 % с каждой стороны.
        return (middle - span * 0.6) ... (middle + span * 0.6)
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

    /// Дни на оси X: от первого дня с данными, но не меньше недели и не больше 14 дней.
    /// Пока часы носят несколько дней, пустые две трети графика ни о чём не говорят,
    /// а точки сжимаются к правому краю. Ось одна на все показатели: при переключении дни не едут.
    var visibleRange: ClosedRange<Int> {
        let first = series.values.flatMap { Array($0.daily.keys) + Array($0.drawnAverage.keys) }.min() ?? 0
        return max(min(first, Self.weekRange.lowerBound), Self.chartRange.lowerBound) ... Self.chartRange.upperBound
    }

    /// Номер дня под пальцем; nil для нечислового. За краями графика крайний день.
    static func dayNumber(at x: Double, in range: ClosedRange<Int>) -> Int? {
        guard x.isFinite else { return nil }
        // Сначала границы, потом Int: слишком большое число уронило бы программу.
        return Int(min(max(x, Double(range.lowerBound)), Double(range.upperBound)).rounded())
    }

    /// Дни −6…0, в которые была тренировка.
    static func trainingDays(_ dates: [Date], now: Date, calendar: Calendar) -> Set<Int> {
        Set(dates.map { ReadinessDays.dayOffset(of: $0, from: now, calendar: calendar) }.filter(weekRange.contains))
    }

    // MARK: - Ряды

    private static func variability(day: Date, factor: HRVFactor, readings: [HRVReading], calendar: Calendar,
                                    parameters: ReadinessParameters) -> MetricSeries {
        guard let channel = factor.channel else {
            return MetricSeries(metric: .variability, daily: [:], average: [:], band: nil)
        }
        let values = readings.filter { $0.channel == channel }.map { (date: $0.date, value: $0.lnValue) }
        // Логарифмы: в них считается зона, для графика они переводятся обратно в мс.
        let logs = ReadinessDays.dailyMeans(values, from: day, calendar: calendar, morningOnly: true)

        var daily: [Int: Double] = [:]
        var average: [Int: Double] = [:]
        for offset in chartRange {
            daily[offset] = logs[offset].map { exp($0) }
            // Дни сдвигаются так, чтобы offset стал нулём, и идут в тот же расчёт, что и зона.
            // Поэтому последнее среднее равно числу, по которому зона посчитана.
            let shifted = Dictionary(uniqueKeysWithValues: logs.map { ($0.key - offset, $0.value) })
            let baseline = RollingBaseline.compute(dailyValues: shifted, window: parameters.hrvWindow)
            if baseline.currentDays >= parameters.hrvWindow.minCurrentDays, let mean = baseline.currentMean {
                average[offset] = exp(mean)
            }
        }
        // Нижний край это граница зелёной зоны: среднее ниже него, зона жёлтая.
        var band: MetricBand?
        if let norm = readyNorm(factor.baseline) {
            band = MetricBand(low: exp(norm.mean - parameters.yellowBelowSD * norm.sd),
                              high: exp(norm.mean + parameters.yellowBelowSD * norm.sd))
        }
        return MetricSeries(metric: .variability, daily: daily, average: average, band: band)
    }

    private static func resting(day: Date, baseline: RollingBaseline, readings: [RestingHeartRateReading],
                                calendar: Calendar, parameters: ReadinessParameters) -> MetricSeries {
        let values = readings.filter { $0.bpm.isFinite && $0.bpm > 0 }.map { (date: $0.date, value: $0.bpm) }
        let daily = ReadinessDays.dailyMeans(values, from: day, calendar: calendar, morningOnly: false)
        let band = readyNorm(baseline).map { norm in
            MetricBand(low: norm.mean - parameters.restingHeartRateAboveSD * norm.sd,
                       high: norm.mean + parameters.restingHeartRateAboveSD * norm.sd)
        }
        return MetricSeries(metric: .restingHeartRate, daily: daily.filter { chartRange.contains($0.key) },
                            average: [:], band: band)
    }

    private static func sleep(day: Date, intervals: [DateInterval], calendar: Calendar,
                              parameters: ReadinessParameters) -> MetricSeries {
        var daily: [Int: Double] = [:]
        for night in chartRange {
            daily[night] = ReadinessDays.nightSleepSeconds(night: night, intervals: intervals, day: day, calendar: calendar)
                .map { $0 / 3600 }
        }
        return MetricSeries(metric: .sleep, daily: daily, average: [:],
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
