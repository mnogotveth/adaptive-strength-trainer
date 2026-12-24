import Foundation

/// Параметры расчёта RMSSD и очистки артефактов.
///
/// Откуда числа: docs/defense/rmssd.md.
/// Пороги надёжности (30 разностей, 20 % артефактов) инженерные: уточняются
/// по реальным сериям ударов с часов.
struct RMSSDParameters: Sendable, Equatable {
    /// Нижняя граница интервала, мс (включительно допустима). 400 мс = пульс 150 уд/мин.
    var minIntervalMs: Double = 400
    /// Верхняя граница интервала, мс (включительно допустима). 2000 мс = пульс 30 уд/мин.
    /// Обе границы как в примерах PhysioNet HRV Toolkit (0,4 и 2,0 с).
    var maxIntervalMs: Double = 2000
    /// Сколько соседей-кандидатов брать с каждой стороны для медианы.
    /// ±3: самое узкое окно, при котором два артефакта подряд (лишний удар: два коротких
    /// интервала) не сдвигают медиану нормального соседа; при ±1 и ±2 сдвигают (проверка 5.5).
    /// Шире не берём: на синтетической дыхательной волне (5.11) окна ±4, ±5 и ±10 в середине
    /// ряда ошибаются при меньшей амплитуде, чем ±3. Слабое место ±3: край ряда, где соседи
    /// только с одной стороны.
    var neighborsPerSide: Int = 3
    /// Интервал считается артефактом, если |RR − медиана| / медиана больше этого.
    var maxRelativeDeviation: Double = 0.20
    /// Меньше стольких последовательных разностей: результат ненадёжен.
    var minDifferenceCount: Int = 30
    /// Доля артефактов среди измеренных интервалов, выше которой результат ненадёжен.
    var maxArtifactFraction: Double = 0.20

    static let standard = RMSSDParameters()

    /// min конечное > 0; max конечное > min; neighborsPerSide ≥ 1;
    /// maxRelativeDeviation конечное > 0; minDifferenceCount ≥ 1;
    /// maxArtifactFraction конечное, 0...1.
    var isValid: Bool {
        minIntervalMs.isFinite && minIntervalMs > 0
            && maxIntervalMs.isFinite && maxIntervalMs > minIntervalMs
            && neighborsPerSide >= 1
            && maxRelativeDeviation.isFinite && maxRelativeDeviation > 0
            && minDifferenceCount >= 1
            && maxArtifactFraction.isFinite && maxArtifactFraction >= 0 && maxArtifactFraction <= 1
    }
}

/// Почему результат ненадёжен. Порядок в отчёте фиксированный (как объявлены случаи).
enum HRVIssue: Sendable, Equatable {
    /// Годных последовательных разностей меньше требуемого.
    case tooFewDifferences(count: Int, required: Int)
    /// Доля артефактов среди измеренных интервалов больше предела.
    case tooManyArtifacts(fraction: Double, limit: Double)
    /// Все разности нулевые: у живого сердца так не бывает, данные испорчены.
    case zeroVariability
}

/// Итог разбора одной серии ударов.
///
/// Намеренно без `Equatable`: в `durationMs` может быть NaN, а NaN не равен сам себе.
struct RMSSDReport: Sendable {
    let beatCount: Int
    /// Все n − 1 интервалов по порядку, включая `gap`.
    let intervals: [RRInterval]
    /// K: число последовательных разностей между двумя соседними принятыми интервалами.
    let differenceCount: Int
    /// nil, если разностей 0.
    let rmssdMs: Double?
    /// Натуральный логарифм RMSSD в мс. nil, если `rmssdMs` nil или нулевой.
    let lnRMSSD: Double?
    /// Выборочное отклонение принятых интервалов (делитель N − 1). nil, если принятых < 2.
    let sdnnMs: Double?
    /// nil, если принятых 0.
    let meanRRMs: Double?
    /// 60000 / meanRR. nil, если принятых 0.
    let meanHeartRateBpm: Double?
    let issues: [HRVIssue]

    func count(_ status: RRIntervalStatus) -> Int {
        intervals.reduce(0) { $0 + ($1.status == status ? 1 : 0) }
    }

    var acceptedCount: Int {
        count(.accepted)
    }

    /// Все интервалы, кроме `gap`: только у них вообще есть измеренная длительность.
    var measuredCount: Int {
        intervals.count - count(.gap)
    }

    var artifactCount: Int {
        count(.invalidTime) + count(.outOfRange) + count(.relativeDeviation)
    }

    /// artifactCount / measuredCount; 0, если измеренных нет.
    var artifactFraction: Double {
        measuredCount == 0 ? 0 : Double(artifactCount) / Double(measuredCount)
    }

    /// Шаг 004 (индекс готовности) берёт `lnRMSSD` только из надёжных отчётов.
    var isReliable: Bool {
        issues.isEmpty
    }
}

/// Расчёт RMSSD по одной серии ударов: интервалы → очистка → разности → показатели.
///
/// Формулы по Task Force 1996. Удалённые интервалы не заменяются интерполяцией:
/// разность просто не берётся, если в ней участвует не принятый интервал.
enum RMSSDCalculator {
    /// RMSSD меньше этого (мс) считается нулевым. Настоящая вариабельность измеряется
    /// миллисекундами, а при постоянном интервале, не представимом точно в двоичной
    /// записи (например 0,9 с), разности времени дают ошибку округления порядка 1e-13 мс.
    /// Без этого допуска такой испорченный ряд дал бы ln(RMSSD) около −30 и прошёл бы
    /// как надёжный.
    static let zeroVariabilityToleranceMs = 1e-6

    /// Интервалы со статусами (п. 3.1, 3.2 постановки).
    static func classify(_ beats: [Heartbeat], parameters: RMSSDParameters = .standard) -> [RRInterval] {
        precondition(parameters.isValid, "Неверные параметры расчёта RMSSD")
        guard beats.count >= 2 else { return [] }

        // Проход 1: проверки, которым соседи не нужны. Порядок важен: пропуск первым,
        // потому что интервал через пропуск обычно длиннее 2 с, но причина у него
        // «нет данных», а не «артефакт».
        var durations: [Double] = []
        var statuses: [RRIntervalStatus] = []
        durations.reserveCapacity(beats.count - 1)
        statuses.reserveCapacity(beats.count - 1)
        for i in 1..<beats.count {
            let previous = beats[i - 1].timeSinceSeriesStart
            let current = beats[i].timeSinceSeriesStart
            let duration = (current - previous) * 1000
            let status: RRIntervalStatus
            if beats[i].precededByGap {
                status = .gap
            } else if !previous.isFinite || !current.isFinite || !(duration > 0) {
                status = .invalidTime
            } else if duration < parameters.minIntervalMs || duration > parameters.maxIntervalMs {
                status = .outOfRange
            } else {
                status = .accepted  // пока кандидат, проход 2 может забраковать
            }
            durations.append(duration)
            statuses.append(status)
        }

        // Проход 2: сравнение с медианой соседей. Соседи берутся среди кандидатов
        // через пропуски и отброшенные интервалы: внутри минутной серии уровень пульса
        // через пропуск не меняется, а соседей так больше. Медиана считается по всем
        // кандидатам, в том числе тем, кто сам окажется артефактом: она устойчива,
        // один-два выброса из шести соседей её не сдвигают.
        let candidates = statuses.indices.filter { statuses[$0] == .accepted }
        let k = parameters.neighborsPerSide
        var neighbors: [Double] = []
        neighbors.reserveCapacity(2 * k)
        for (p, index) in candidates.enumerated() {
            neighbors.removeAll(keepingCapacity: true)
            for q in max(0, p - k)...min(candidates.count - 1, p + k) where q != p {
                neighbors.append(durations[candidates[q]])
            }
            // Меньше двух соседей: сравнивать не с чем, интервал принимается.
            // Такой короткий ряд всё равно не наберёт минимума разностей.
            guard neighbors.count >= 2 else { continue }
            let m = median(&neighbors)
            if abs(durations[index] - m) / m > parameters.maxRelativeDeviation {
                statuses[index] = .relativeDeviation
            }
        }

        return durations.indices.map {
            RRInterval(endBeatIndex: $0 + 1, durationMs: durations[$0], status: statuses[$0])
        }
    }

    /// Полный отчёт (п. 3.1–3.4 постановки).
    static func analyze(_ beats: [Heartbeat], parameters: RMSSDParameters = .standard) -> RMSSDReport {
        let intervals = classify(beats, parameters: parameters)

        // Разность только для двух соседних в исходном ряду интервалов, оба приняты.
        // Через пропуск или отброшенный интервал разность не берётся: иначе склеились бы
        // интервалы, между которыми были другие удары.
        var sumOfSquares = 0.0
        var differenceCount = 0
        if intervals.count >= 2 {
            for i in 1..<intervals.count
            where intervals[i].status == .accepted && intervals[i - 1].status == .accepted {
                let d = intervals[i].durationMs - intervals[i - 1].durationMs
                sumOfSquares += d * d
                differenceCount += 1
            }
        }
        let rmssd: Double? = differenceCount > 0 ? (sumOfSquares / Double(differenceCount)).squareRoot() : nil
        let isZero = rmssd.map { $0 < zeroVariabilityToleranceMs } ?? false
        // Логарифм натуральный: в мониторинге готовности принят ln(RMSSD в мс),
        // потому что распределение RMSSD скошено вправо.
        let lnRMSSD: Double? = isZero ? nil : rmssd.map { log($0) }

        // Среднее и SDNN по всем принятым интервалам: соседство для них не нужно.
        // SDNN в два прохода (сначала среднее): так нет потери точности на вычитании
        // больших близких сумм.
        let accepted = intervals.filter { $0.status == .accepted }.map(\.durationMs)
        let meanRR: Double? = accepted.isEmpty ? nil : accepted.reduce(0, +) / Double(accepted.count)
        var sdnn: Double?
        if let meanRR, accepted.count >= 2 {
            let squares = accepted.reduce(0) { $0 + ($1 - meanRR) * ($1 - meanRR) }
            sdnn = (squares / Double(accepted.count - 1)).squareRoot()
        }
        // Пульс из среднего интервала, а не среднее от 60000/RR: так он соответствует
        // числу ударов за время записи.
        let meanHeartRate = meanRR.map { 60_000 / $0 }

        let draft = RMSSDReport(
            beatCount: beats.count,
            intervals: intervals,
            differenceCount: differenceCount,
            rmssdMs: rmssd,
            lnRMSSD: lnRMSSD,
            sdnnMs: sdnn,
            meanRRMs: meanRR,
            meanHeartRateBpm: meanHeartRate,
            issues: []
        )
        return draft.with(issues: issues(of: draft, isZero: isZero, parameters: parameters))
    }

    /// Список проблем в фиксированном порядке (п. 3.4).
    private static func issues(of report: RMSSDReport, isZero: Bool, parameters: RMSSDParameters) -> [HRVIssue] {
        var result: [HRVIssue] = []
        if report.differenceCount < parameters.minDifferenceCount {
            result.append(.tooFewDifferences(count: report.differenceCount, required: parameters.minDifferenceCount))
        }
        if report.measuredCount > 0 && report.artifactFraction > parameters.maxArtifactFraction {
            result.append(.tooManyArtifacts(fraction: report.artifactFraction, limit: parameters.maxArtifactFraction))
        }
        if isZero {
            result.append(.zeroVariability)
        }
        return result
    }

    /// Медиана непустого массива; при чётном числе среднее двух средних. Массив сортируется на месте.
    private static func median(_ values: inout [Double]) -> Double {
        values.sort()
        let n = values.count
        return n % 2 == 1 ? values[n / 2] : (values[n / 2 - 1] + values[n / 2]) / 2
    }
}

private extension RMSSDReport {
    /// Копия с другим списком проблем: счётчики (measuredCount, artifactFraction)
    /// удобнее брать у уже собранного отчёта, чтобы формула доли была в одном месте.
    func with(issues: [HRVIssue]) -> RMSSDReport {
        RMSSDReport(
            beatCount: beatCount,
            intervals: intervals,
            differenceCount: differenceCount,
            rmssdMs: rmssdMs,
            lnRMSSD: lnRMSSD,
            sdnnMs: sdnnMs,
            meanRRMs: meanRRMs,
            meanHeartRateBpm: meanHeartRateBpm,
            issues: issues
        )
    }
}
