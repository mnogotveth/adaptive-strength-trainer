import Foundation

// Оценка фактической частоты замеров движения.
//
// Запрашиваем у CMMotionManager 100 Гц, но на SE 1-го поколения настоящая
// частота не измерена, а на форуме Apple встречались частоты на 30-40 % ниже
// запрошенной и большие разрывы во время тренировки
// (docs/research/apple-platform.md, раздел 2). Поэтому часы считают частоту
// сами по отметкам времени замеров и пишут итог в meta.json.
//
// Отметки приходят по одной, сеанс длится до 2 часов (720 000 замеров), а
// память на часах дорогая. Поэтому хранятся не все интервалы, а гистограмма
// интервалов фиксированного размера: 1000 ячеек по 0,1 мс (8 КБ при любой
// длине сеанса).

extension Recording {
    /// Итог оценки частоты для meta.json (ключ motion_rate).
    struct SampleRateSummary: Codable, Equatable, Sendable {
        /// Принятые отметки (конечные и строго возрастающие).
        var sampleCount: Int
        /// Отброшенные отметки, равные предыдущей или меньше неё.
        var nonMonotonicCount: Int
        /// Отброшенные NaN и бесконечности.
        var nonFiniteCount: Int
        /// Последняя принятая отметка минус первая, с; 0 при меньше чем двух.
        var durationS: Double
        /// (n - 1) / длительность, Гц; nil при меньше чем двух отметках.
        var meanRateHz: Double?
        /// Процентили интервала, с; точность половина ячейки гистограммы.
        /// nil, если интервалов нет или ранг попал в переполнение.
        var medianIntervalS: Double?
        var p5IntervalS: Double?
        var p95IntervalS: Double?
        /// Наибольший интервал, с (точное значение, не из гистограммы).
        var maxIntervalS: Double?
        /// Параметры оценки: файл сам себя описывает.
        var nominalIntervalS: Double
        var gapThresholdS: Double
        /// Число интервалов длиннее порога и их суммарная длительность, с.
        var gapCount: Int
        var gapTotalS: Double
        var histogramBinS: Double

        enum CodingKeys: String, CodingKey {
            case sampleCount = "sample_count"
            case nonMonotonicCount = "non_monotonic_count"
            case nonFiniteCount = "non_finite_count"
            case durationS = "duration_s"
            case meanRateHz = "mean_rate_hz"
            case medianIntervalS = "median_interval_s"
            case p5IntervalS = "p5_interval_s"
            case p95IntervalS = "p95_interval_s"
            case maxIntervalS = "max_interval_s"
            case nominalIntervalS = "nominal_interval_s"
            case gapThresholdS = "gap_threshold_s"
            case gapCount = "gap_count"
            case gapTotalS = "gap_total_s"
            case histogramBinS = "histogram_bin_s"
        }

        /// Своя запись ради двух вещей: необязательные поля пишутся как null
        /// (синтезированная запись пропустила бы ключ, а в каждом файле нужен
        /// один и тот же набор ключей), а нечисловые значения тоже становятся
        /// null (JSONEncoder на NaN бросает ошибку). Разбор синтезированный:
        /// для необязательных полей он сам принимает и null, и отсутствие ключа.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(sampleCount, forKey: .sampleCount)
            try c.encode(nonMonotonicCount, forKey: .nonMonotonicCount)
            try c.encode(nonFiniteCount, forKey: .nonFiniteCount)
            try c.encode(durationS, forKey: .durationS)
            try c.encode(Recording.finiteOrNil(meanRateHz), forKey: .meanRateHz)
            try c.encode(Recording.finiteOrNil(medianIntervalS), forKey: .medianIntervalS)
            try c.encode(Recording.finiteOrNil(p5IntervalS), forKey: .p5IntervalS)
            try c.encode(Recording.finiteOrNil(p95IntervalS), forKey: .p95IntervalS)
            try c.encode(Recording.finiteOrNil(maxIntervalS), forKey: .maxIntervalS)
            try c.encode(nominalIntervalS, forKey: .nominalIntervalS)
            try c.encode(gapThresholdS, forKey: .gapThresholdS)
            try c.encode(gapCount, forKey: .gapCount)
            try c.encode(gapTotalS, forKey: .gapTotalS)
            try c.encode(histogramBinS, forKey: .histogramBinS)
        }
    }

    /// Потоковый накопитель: отметки времени добавляются по одной (`add`),
    /// память постоянная.
    ///
    /// Интервал dt между соседними принятыми отметками кладётся в ячейку
    /// k = round(dt / w), где w = T / 100 (T номинальный интервал). Ячейка k
    /// собирает интервалы k·w ± w/2. Округление, а не отбрасывание дроби:
    /// при ровных 100 Гц разность соседних отметок равна 0,01 с с ошибкой
    /// порядка 1e-12 то в большую, то в меньшую сторону, и floor разносил бы
    /// одинаковые интервалы по ячейкам 99 и 100.
    struct SampleRateEstimator: Sendable {
        static let binCount = 1000

        let nominalIntervalS: Double
        let gapThresholdS: Double
        let binWidthS: Double

        private var bins: [Int]
        private var overflowCount = 0
        private var count = 0
        private var firstTimestamp: Double?
        private var lastTimestamp: Double?
        private var nonMonotonicCount = 0
        private var nonFiniteCount = 0
        private var maxInterval: Double?
        private var gapCount = 0
        private var gapTotal = 0.0

        /// - Parameters:
        ///   - nominalIntervalS: номинальный интервал T, 1 / запрошенная частота.
        ///   - gapFactor: разрыв это интервал длиннее gapFactor·T. По умолчанию
        ///     2,5: один пропущенный замер даёт 2·T, два подряд 3·T, порог
        ///     посередине устойчив к дрожанию до ±0,5·T.
        init(nominalIntervalS: Double = 0.01, gapFactor: Double = 2.5) {
            precondition(nominalIntervalS.isFinite && nominalIntervalS > 0,
                         "Номинальный интервал должен быть положительным конечным числом")
            precondition(gapFactor.isFinite && gapFactor > 1,
                         "Множитель порога разрыва должен быть больше 1")
            self.nominalIntervalS = nominalIntervalS
            self.gapThresholdS = gapFactor * nominalIntervalS
            self.binWidthS = nominalIntervalS / 100
            self.bins = Array(repeating: 0, count: Self.binCount)
        }

        /// Добавить отметку времени замера, с.
        ///
        /// Равная или меньшая предыдущей принятой отметка не принимается и
        /// предыдущую не заменяет: так одиночная «отметка назад» не создаёт
        /// ложного разрыва. Цена: если шкала навсегда прыгнет назад, все
        /// дальнейшие отметки отбросятся, это будет видно по счётчику.
        mutating func add(_ timestamp: Double) {
            guard timestamp.isFinite else {
                nonFiniteCount += 1
                return
            }
            if let last = lastTimestamp {
                guard timestamp > last else {
                    nonMonotonicCount += 1
                    return
                }
                let dt = timestamp - last
                // Сравнение в Double до перевода в Int: огромный интервал не
                // переполнит Int, а просто уйдёт в переполнение гистограммы.
                let bin = (dt / binWidthS).rounded()
                if bin < Double(Self.binCount) {
                    bins[Int(bin)] += 1
                } else {
                    overflowCount += 1
                }
                maxInterval = max(maxInterval ?? dt, dt)
                if dt > gapThresholdS {
                    gapCount += 1
                    gapTotal += dt
                }
            } else {
                firstTimestamp = timestamp
            }
            lastTimestamp = timestamp
            count += 1
        }

        func summary() -> SampleRateSummary {
            var duration = 0.0
            var meanRate: Double?
            if count >= 2, let first = firstTimestamp, let last = lastTimestamp {
                duration = last - first
                // Отметки строго возрастают, поэтому duration > 0.
                meanRate = Double(count - 1) / duration
            }
            return SampleRateSummary(
                sampleCount: count,
                nonMonotonicCount: nonMonotonicCount,
                nonFiniteCount: nonFiniteCount,
                durationS: duration,
                meanRateHz: meanRate,
                medianIntervalS: percentile(50),
                p5IntervalS: percentile(5),
                p95IntervalS: percentile(95),
                maxIntervalS: maxInterval,
                nominalIntervalS: nominalIntervalS,
                gapThresholdS: gapThresholdS,
                gapCount: gapCount,
                gapTotalS: gapTotal,
                histogramBinS: binWidthS
            )
        }

        /// Процентиль интервала по ближайшему рангу: r = ceil(q·m / 100), где
        /// m число интервалов, но не меньше 1. Ранг считается в целых числах,
        /// чтобы 0.95·m в Double не дал лишнюю единицу после ceil.
        /// Идём по ячейкам, накапливая счёт, до первой ячейки с накопленным
        /// не меньше r. nil, если интервалов нет или ранг в переполнении.
        private func percentile(_ q: Int) -> Double? {
            let intervals = count - 1
            guard intervals > 0 else { return nil }
            let rank = max(1, (q * intervals + 99) / 100)
            var cumulative = 0
            for (bin, binCount) in bins.enumerated() {
                cumulative += binCount
                if cumulative >= rank {
                    return Double(bin) * binWidthS
                }
            }
            return nil
        }
    }

    /// Нечисловое значение превращается в nil: в meta.json оно пишется как null.
    static func finiteOrNil(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }
}
