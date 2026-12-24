import Foundation

// Проверки расчёта RMSSD.
// Номера интервалов в выводе считаются с 1: RR_1 идёт от удара 0 до удара 1,
// в массиве это индекс 0.
//
// Допуск 1e-9 мс, где не сказано иное: удары строятся накопленной суммой времени в секундах,
// ошибка округления времени при t до 70 с порядка 1e-14 с, то есть 1e-11 мс.
private let tolMs = 1e-9

func runRMSSDTests(_ t: TestRunner) {
    testHandExample(t)
    testSeriesA(t)
    testGap(t)
    testMissedBeat(t)
    testExtraBeat(t)
    testPrematureBeat(t)
    testRange(t)
    testInvalidTime(t)
    testEdgeCases(t)
    testReliabilityThresholds(t)
    testRespiratoryArrhythmia(t)
    testRealisticSeries(t)
    // Дополнения после повторной проверки: закрепляют порог 20 % и устройство окна,
    // которые проверки 5.1–5.12 пропускали с запасом.
    testThresholdBoundary(t)
    testWindowMembership(t)
}

// MARK: - Помощники

/// Удары накопленной суммой: t_0 = 0, t_i = t_{i−1} + RR_i / 1000.
/// gapBeats: номера ударов, у которых стоит precededByGap.
private func beats(fromIntervalsMs intervals: [Double], gapBeats: Set<Int> = []) -> [Heartbeat] {
    var result = [Heartbeat(timeSinceSeriesStart: 0, precededByGap: gapBeats.contains(0))]
    var time = 0.0
    for (index, rr) in intervals.enumerated() {
        time += rr / 1000
        result.append(Heartbeat(timeSinceSeriesStart: time, precededByGap: gapBeats.contains(index + 1)))
    }
    return result
}

/// Ряд A: RR_i для i = 1…n, нечётные 1000 мс, чётные 1040 мс. Все разности ±40 мс.
private func seriesA(_ n: Int) -> [Double] {
    (1...n).map { $0 % 2 == 1 ? 1000 : 1040 }
}

/// Номера интервалов (с 1) с данным статусом.
private func numbers(_ report: RMSSDReport, _ status: RRIntervalStatus) -> [Int] {
    report.intervals.filter { $0.status == status }.map(\.endBeatIndex)
}

/// Список проблем без имени модуля: «[tooFewDifferences(4, 30)]».
private func text(_ issues: [HRVIssue]) -> String {
    let items = issues.map { issue -> String in
        switch issue {
        case let .tooFewDifferences(count, required): "tooFewDifferences(\(count), \(required))"
        case let .tooManyArtifacts(fraction, limit): "tooManyArtifacts(\(fmt(fraction, 6)), \(fmt(limit)))"
        case .zeroVariability: "zeroVariability"
        }
    }
    return "[" + items.joined(separator: ", ") + "]"
}

/// Короткая сводка отчёта для вывода.
private func summary(_ r: RMSSDReport) -> String {
    let counts = RRIntervalStatus.allCases
        .map { "\($0.rawValue) \(r.count($0))" }
        .joined(separator: ", ")
    return "интервалов \(r.intervals.count): \(counts); разностей \(r.differenceCount); "
        + "RMSSD \(r.rmssdMs.map { fmt($0, 9) } ?? "nil"); issues \(text(r.issues))"
}

private func checkClose(_ t: TestRunner, _ actual: Double?, _ expected: Double,
                        tolerance: Double = tolMs, _ description: String) {
    guard let actual else {
        t.check(false, "\(description): получено nil, ожидалось \(fmt(expected, 9))")
        return
    }
    t.check(abs(actual - expected) <= tolerance,
            "\(description): получено \(fmt(actual, 9)), ожидалось \(fmt(expected, 9)) ± \(fmt(tolerance))")
}

private func checkCount(_ t: TestRunner, _ actual: Int, _ expected: Int, _ description: String) {
    t.check(actual == expected, "\(description): получено \(actual), ожидалось \(expected)")
}

// MARK: - 5.1 Ручной расчёт

private func testHandExample(_ t: TestRunner) {
    t.section("RMSSD 5.1: ручной пример 1000, 1020, 990, 1010, 1000 мс")
    t.info("Разности 20, −30, 20, −10; сумма квадратов 1800; RMSSD = √(1800/4) = √450.")
    let input = beats(fromIntervalsMs: [1000, 1020, 990, 1010, 1000])
    let r = RMSSDCalculator.analyze(input)
    t.info(summary(r))
    checkCount(t, r.acceptedCount, 5, "все 5 интервалов приняты (наибольшее отклонение от медианы 2 %)")
    checkCount(t, r.differenceCount, 4, "разностей")
    checkClose(t, r.rmssdMs, 450.0.squareRoot(), "RMSSD = √450, мс")
    checkClose(t, r.lnRMSSD, log(450.0.squareRoot()), tolerance: 1e-12, "ln(RMSSD) = ln √450 = 3,05462379")
    checkClose(t, r.sdnnMs, (520.0 / 4).squareRoot(), "SDNN = √(520/4) (делитель N − 1), мс")
    checkClose(t, r.meanRRMs, 1004, "средний интервал, мс")
    checkClose(t, r.meanHeartRateBpm, 60_000.0 / 1004, "пульс = 60000 / 1004 (не среднее от 60000/RR = 59,767), уд/мин")
    t.check(r.issues == [.tooFewDifferences(count: 4, required: 30)],
            "с .standard: issues \(text(r.issues)), ожидалось [tooFewDifferences(4, 30)], показатели посчитаны")
    t.check(!r.isReliable, "ненадёжен при 4 разностях")

    var p = RMSSDParameters.standard
    p.minDifferenceCount = 4
    let r4 = RMSSDCalculator.analyze(input, parameters: p)
    t.check(r4.issues.isEmpty && r4.isReliable, "с minDifferenceCount = 4: issues \(text(r4.issues)), ожидалось []")
}

// MARK: - 5.2 Ряд A

private func testSeriesA(_ t: TestRunner) {
    t.section("RMSSD 5.2: ряд A, 60 интервалов 1000/1040 мс")
    let r = RMSSDCalculator.analyze(beats(fromIntervalsMs: seriesA(60)))
    t.info(summary(r))
    checkCount(t, r.acceptedCount, 60, "принято")
    checkCount(t, r.differenceCount, 59, "разностей")
    checkClose(t, r.rmssdMs, 40, "RMSSD (все разности ±40), мс")
    checkClose(t, r.lnRMSSD, log(40.0), tolerance: 1e-12, "ln(RMSSD) = ln 40 = 3,68887945")
    checkClose(t, r.sdnnMs, (60.0 * 400 / 59).squareRoot(), "SDNN = √(60·400/59), мс")
    checkClose(t, r.meanRRMs, 1020, "средний интервал, мс")
    checkClose(t, r.meanHeartRateBpm, 60_000.0 / 1020, "пульс = 60000/1020, уд/мин")
    t.check(r.issues.isEmpty, "issues пуст: \(text(r.issues))")

    // Флаг пропуска у удара 0 ничего не значит: интервала перед ним нет.
    let r0 = RMSSDCalculator.analyze(beats(fromIntervalsMs: seriesA(60), gapBeats: [0]))
    t.check(r0.acceptedCount == 60 && r0.differenceCount == 59 && r0.count(.gap) == 0,
            "precededByGap у удара 0 игнорируется: принято \(r0.acceptedCount), разностей \(r0.differenceCount), gap \(r0.count(.gap))")
    checkClose(t, r0.rmssdMs, 40, "RMSSD с флагом у удара 0, мс")
}

// MARK: - 5.3 Пропуск

private func testGap(_ t: TestRunner) {
    t.section("RMSSD 5.3: пропуск записи перед ударом 30")
    t.info("RR_30 = 1020 и precededByGap у удара 30. Если флаг не учтён: RMSSD 39,4882518;")
    t.info("если разность 29–31 склеена через пропуск: 39,6536731.")
    var rr = seriesA(60)
    rr[29] = 1020
    let r = RMSSDCalculator.analyze(beats(fromIntervalsMs: rr, gapBeats: [30]))
    t.info(summary(r))
    t.check(numbers(r, .gap) == [30], "gap только интервал 30: \(numbers(r, .gap))")
    checkCount(t, r.acceptedCount, 59, "принято")
    checkCount(t, r.differenceCount, 57, "разностей (выпали пары 29–30 и 30–31)")
    checkClose(t, r.rmssdMs, 40, "RMSSD, мс")
    checkClose(t, r.meanRRMs, 60_160.0 / 59, "средний интервал = 60160/59, мс")
    checkCount(t, r.artifactCount, 0, "пропуск не артефакт")
    checkCount(t, r.measuredCount, 59, "измеренных (все, кроме gap)")
}

// MARK: - 5.4 Пропущенный удар

private func testMissedBeat(_ t: TestRunner) {
    t.section("RMSSD 5.4: пропущенный удар (RR_30 + RR_31 = 1640 мс)")
    var rr: [Double] = (1...61).map { $0 % 2 == 1 ? 800 : 840 }
    rr[29] = rr[29] + rr[30]   // 840 + 800
    rr.remove(at: 30)
    let r = RMSSDCalculator.analyze(beats(fromIntervalsMs: rr))
    t.info(summary(r))
    t.check(numbers(r, .relativeDeviation) == [30],
            "отбракован только слитый интервал 30 (медиана соседей 820, отклонение 100 %): \(numbers(r, .relativeDeviation))")
    checkCount(t, r.acceptedCount, 59, "принято")
    checkCount(t, r.differenceCount, 57, "разностей")
    checkClose(t, r.rmssdMs, 40, "RMSSD, мс")
    checkClose(t, r.meanRRMs, 48_360.0 / 59, "средний интервал = 48360/59, мс")
}

// MARK: - 5.5 Лишний удар

private func testExtraBeat(_ t: TestRunner) {
    t.section("RMSSD 5.5: лишний удар (RR_30 = 1040 разбит на 520 + 520)")
    var rr = seriesA(60)
    rr[29] = 520
    rr.insert(520, at: 30)
    let r = RMSSDCalculator.analyze(beats(fromIntervalsMs: rr))
    t.info(summary(r))
    checkCount(t, r.intervals.count, 61, "интервалов")
    t.check(numbers(r, .relativeDeviation) == [30, 31],
            "отбракованы оба 520 (медиана 1000, отклонение 48 %), соседи 29 и 32 приняты: \(numbers(r, .relativeDeviation))")
    checkCount(t, r.acceptedCount, 59, "принято")
    checkCount(t, r.differenceCount, 57, "разностей")
    checkClose(t, r.rmssdMs, 40, "RMSSD, мс")
}

// MARK: - 5.6 Внеочередное сокращение

private func testPrematureBeat(_ t: TestRunner) {
    t.section("RMSSD 5.6: внеочередное сокращение (RR_30 = 700, RR_31 = 1340, сумма 2040)")
    var rr = seriesA(60)
    rr[29] = 700
    rr[30] = 1340
    let r = RMSSDCalculator.analyze(beats(fromIntervalsMs: rr))
    t.info(summary(r))
    t.check(numbers(r, .relativeDeviation) == [30, 31],
            "отбракованы 30 и 31 (медиана 1020, отклонение 31,4 %): \(numbers(r, .relativeDeviation))")
    checkCount(t, r.acceptedCount, 58, "принято")
    checkCount(t, r.differenceCount, 56, "разностей")
    checkClose(t, r.rmssdMs, 40, "RMSSD, мс")
}

// MARK: - 5.7 Диапазон и границы

private func testRange(_ t: TestRunner) {
    t.section("RMSSD 5.7: физиологический диапазон, границы включительно")
    var p = RMSSDParameters.standard
    p.minIntervalMs = 500
    p.maxIntervalMs = 2000
    p.maxRelativeDeviation = 10   // относительная проверка не мешает
    p.minDifferenceCount = 1
    // Секунды точно представимы в двоичной записи, поэтому длительности получаются ровно.
    let input = beats(fromIntervalsMs: [500, 2000, 492.1875, 2007.8125, 500])
    let r = RMSSDCalculator.analyze(input, parameters: p)
    t.info(summary(r))
    let statuses = r.intervals.map(\.status)
    t.check(statuses == [.accepted, .accepted, .outOfRange, .outOfRange, .accepted],
            "статусы \(statuses.map(\.rawValue)), ожидалось accepted, accepted, outOfRange, outOfRange, accepted")
    t.check(r.intervals.count == 5 && r.intervals[0].durationMs == 500 && r.intervals[1].durationMs == 2000,
            "длительности на границах ровно 500 и 2000 мс: \(r.intervals.prefix(2).map(\.durationMs))")
    checkCount(t, r.differenceCount, 1, "разностей (только 1–2)")
    checkClose(t, r.rmssdMs, 1500, "RMSSD = |2000 − 500|, мс")

    var rr = seriesA(60)
    rr[19] = 2100
    rr[39] = 350
    let r2 = RMSSDCalculator.analyze(beats(fromIntervalsMs: rr))
    t.info("Ряд A, RR_20 = 2100, RR_40 = 350, .standard: " + summary(r2))
    t.check(numbers(r2, .outOfRange) == [20, 40], "outOfRange интервалы 20 и 40: \(numbers(r2, .outOfRange))")
    checkCount(t, r2.count(.relativeDeviation), 0, "relativeDeviation (диапазон проверяется раньше)")
    checkCount(t, r2.differenceCount, 55, "разностей")
    checkClose(t, r2.rmssdMs, 40, "RMSSD, мс")
}

// MARK: - 5.8 Плохое время

private func testInvalidTime(_ t: TestRunner) {
    t.section("RMSSD 5.8: плохое время удара")
    var input = beats(fromIntervalsMs: seriesA(60))
    input[30].timeSinceSeriesStart = .nan
    let r = RMSSDCalculator.analyze(input)
    t.info("Время удара 30 = NaN: " + summary(r))
    t.check(numbers(r, .invalidTime) == [30, 31], "invalidTime интервалы 30 и 31: \(numbers(r, .invalidTime))")
    checkCount(t, r.acceptedCount, 58, "принято")
    checkCount(t, r.differenceCount, 56, "разностей")
    checkClose(t, r.rmssdMs, 40, "RMSSD конечный, мс")
    t.check(r.sdnnMs?.isFinite == true && r.meanRRMs?.isFinite == true,
            "SDNN и средний интервал конечны: \(String(describing: r.sdnnMs)), \(String(describing: r.meanRRMs))")

    var repeated = beats(fromIntervalsMs: seriesA(60))
    repeated[40].timeSinceSeriesStart = repeated[39].timeSinceSeriesStart
    let r2 = RMSSDCalculator.analyze(repeated)
    t.info("Время удара 40 = времени удара 39: " + summary(r2))
    t.check(numbers(r2, .invalidTime) == [40] && r2.intervals[39].durationMs == 0,
            "RR_40 = 0 → invalidTime: \(numbers(r2, .invalidTime)), длительность \(r2.intervals[39].durationMs)")
    t.check(numbers(r2, .outOfRange) == [41], "RR_41 = 2040 → outOfRange: \(numbers(r2, .outOfRange))")
    checkClose(t, r2.intervals[40].durationMs, 2040, "длительность RR_41 = 1040 + 1000, мс")
    checkCount(t, r2.differenceCount, 56, "разностей")
}

// MARK: - 5.9 Крайние случаи

private func testEdgeCases(_ t: TestRunner) {
    t.section("RMSSD 5.9: крайние случаи")
    for (name, input) in [("пустой ввод", [Heartbeat]()),
                          ("один удар", [Heartbeat(timeSinceSeriesStart: 0, precededByGap: false)])] {
        let r = RMSSDCalculator.analyze(input)
        t.check(r.intervals.isEmpty && r.rmssdMs == nil && r.lnRMSSD == nil && r.sdnnMs == nil
                    && r.meanRRMs == nil && r.meanHeartRateBpm == nil && r.artifactFraction == 0
                    && r.issues == [.tooFewDifferences(count: 0, required: 30)],
                "\(name): интервалов нет, все показатели nil, issues \(text(r.issues))")
    }

    let two = RMSSDCalculator.analyze([Heartbeat(timeSinceSeriesStart: 0, precededByGap: false),
                                       Heartbeat(timeSinceSeriesStart: 1.0, precededByGap: false)])
    t.check(two.acceptedCount == 1 && two.rmssdMs == nil && two.sdnnMs == nil,
            "два удара: один принятый интервал, RMSSD и SDNN nil (\(summary(two)))")
    checkClose(t, two.meanRRMs, 1000, "два удара: средний интервал, мс")
    checkClose(t, two.meanHeartRateBpm, 60, "два удара: пульс, уд/мин")

    let three = RMSSDCalculator.analyze(beats(fromIntervalsMs: [1000, 1500]))
    t.check(three.acceptedCount == 2, "три удара: оба интервала приняты (соседей меньше 2, сравнивать не с чем)")
    checkClose(t, three.rmssdMs, 500, "три удара: RMSSD, мс")
    checkClose(t, three.sdnnMs, 500 / 2.0.squareRoot(), "три удара: SDNN = 500/√2, мс")

    let allGaps = RMSSDCalculator.analyze(beats(fromIntervalsMs: Array(repeating: 1000, count: 9),
                                                gapBeats: Set(0...9)))
    t.check(allGaps.count(.gap) == 9 && allGaps.measuredCount == 0 && allGaps.artifactFraction == 0
                && allGaps.issues == [.tooFewDifferences(count: 0, required: 30)],
            "10 ударов, все с пропуском: gap \(allGaps.count(.gap)), измеренных \(allGaps.measuredCount), issues \(text(allGaps.issues))")

    let flat = RMSSDCalculator.analyze(beats(fromIntervalsMs: Array(repeating: 1000, count: 40)))
    t.check(flat.rmssdMs == 0 && flat.lnRMSSD == nil && flat.sdnnMs == 0 && flat.issues == [.zeroVariability],
            "40 интервалов по 1000: RMSSD \(String(describing: flat.rmssdMs)), ln nil, SDNN 0, issues \(text(flat.issues))")

    // Дополнение: постоянный интервал 0,9 с не представим точно в двоичной записи,
    // разности времени дают шум округления вместо ровного нуля. Такой ряд всё равно испорчен.
    let flat09 = RMSSDCalculator.analyze(beats(fromIntervalsMs: Array(repeating: 900, count: 40)))
    let raw = flat09.rmssdMs ?? .nan
    t.info("40 интервалов по 900 мс накопленной суммой 0,9 с: RMSSD = \(fmt(raw, 3)) мс (ошибка округления)")
    t.check(raw > 0 && raw < RMSSDCalculator.zeroVariabilityToleranceMs,
            "ряд действительно даёт не ровно 0, а шум округления меньше 1e-6 мс")
    t.check(flat09.lnRMSSD == nil && flat09.issues == [.zeroVariability],
            "шум округления считается нулевой вариабельностью: ln nil, issues \(text(flat09.issues))")

    t.check(RMSSDParameters.standard.isValid, ".standard верен")
    let broken: [(String, (inout RMSSDParameters) -> Void)] = [
        ("min = 0", { $0.minIntervalMs = 0 }),
        ("max = min", { $0.maxIntervalMs = $0.minIntervalMs }),
        ("max < min", { $0.maxIntervalMs = 300 }),
        ("min = NaN", { $0.minIntervalMs = .nan }),
        ("max = ∞", { $0.maxIntervalMs = .infinity }),
        ("neighborsPerSide = 0", { $0.neighborsPerSide = 0 }),
        ("maxRelativeDeviation = 0", { $0.maxRelativeDeviation = 0 }),
        ("minDifferenceCount = 0", { $0.minDifferenceCount = 0 }),
        ("maxArtifactFraction = 1,5", { $0.maxArtifactFraction = 1.5 }),
        ("maxArtifactFraction = −0,1", { $0.maxArtifactFraction = -0.1 }),
    ]
    for (name, change) in broken {
        var p = RMSSDParameters.standard
        change(&p)
        t.check(!p.isValid, "isValid ложно: \(name)")
    }
}

// MARK: - 5.10 Пороги надёжности

private func testReliabilityThresholds(_ t: TestRunner) {
    t.section("RMSSD 5.10: пороги надёжности")
    let r31 = RMSSDCalculator.analyze(beats(fromIntervalsMs: seriesA(31)))
    t.check(r31.differenceCount == 30 && r31.issues.isEmpty,
            "31 интервал: разностей \(r31.differenceCount), issues \(text(r31.issues)), ожидалось 30 и []")
    let r30 = RMSSDCalculator.analyze(beats(fromIntervalsMs: seriesA(30)))
    t.check(r30.issues == [.tooFewDifferences(count: 29, required: 30)],
            "30 интервалов: issues \(text(r30.issues)), ожидалось [tooFewDifferences(29, 30)]")

    var p = RMSSDParameters.standard
    p.minDifferenceCount = 1
    // 10 артефактов по 1600 мс через 5 интервалов: в окне из 6 соседей не больше двух,
    // медиана остаётся нормальной, нормальные интервалы не бракуются.
    var rr = seriesA(50)
    for j in stride(from: 3, through: 48, by: 5) {
        rr[j - 1] = 1600
    }
    let r50 = RMSSDCalculator.analyze(beats(fromIntervalsMs: rr), parameters: p)
    t.info("50 интервалов, 10 артефактов: " + summary(r50))
    t.check(numbers(r50, .relativeDeviation) == Array(stride(from: 3, through: 48, by: 5)),
            "отбракованы ровно 3, 8, …, 48: \(numbers(r50, .relativeDeviation))")
    t.check(r50.artifactFraction == 0.2 && r50.issues.isEmpty,
            "доля 10/50 = \(r50.artifactFraction) (ровно 0,2, на границе): issues \(text(r50.issues)), ожидалось []")

    let r49 = RMSSDCalculator.analyze(beats(fromIntervalsMs: Array(rr.prefix(49))), parameters: p)
    t.check(r49.count(.relativeDeviation) == 10
                && r49.issues == [.tooManyArtifacts(fraction: 10.0 / 49.0, limit: 0.2)],
            "49 интервалов: доля \(fmt(r49.artifactFraction, 6)), issues \(text(r49.issues)), ожидалось [tooManyArtifacts(10/49, 0.2)]")
}

// MARK: - 5.11 Дыхательная аритмия

private func respiratorySeries(amplitude: Double, period: Double = 10, count: Int = 61) -> [Double] {
    (1...count).map { 1000 + amplitude * sin(2 * Double.pi * Double($0) / period) }
}

private func testRespiratoryArrhythmia(_ t: TestRunner) {
    t.section("RMSSD 5.11: дыхательная аритмия RR_i = 1000 + 100·sin(2πi/10), 6 вдохов в минуту")
    t.info("d_i = 2A·sin(π/P)·cos(2π(i−½)/P), за целое число периодов среднее cos² = ½,")
    t.info("значит RMSSD = √2·A·sin(π/P).")
    let r = RMSSDCalculator.analyze(beats(fromIntervalsMs: respiratorySeries(amplitude: 100)))
    t.info(summary(r))
    checkCount(t, r.acceptedCount, 61, "принято (наибольшее отклонение от медианы около 12,5 %)")
    checkCount(t, r.differenceCount, 60, "разностей (ровно 6 периодов)")
    // Допуск 1e-6 мс: значения синуса и сумма 60 квадратов дают ошибку порядка 1e-12 мс,
    // допуск берём с большим запасом.
    checkClose(t, r.rmssdMs, 2.0.squareRoot() * 100 * sin(Double.pi / 10), tolerance: 1e-6,
               "RMSSD = √2·100·sin(π/10), мс")

    // Для информации: с какой амплитуды медиана ±3 соседей начинает ошибаться.
    var firstRejecting: (amplitude: Double, intervals: [Int])?
    for amplitude in stride(from: 100.0, through: 200.0, by: 5) {
        let ra = RMSSDCalculator.analyze(beats(fromIntervalsMs: respiratorySeries(amplitude: amplitude)))
        let rejected = numbers(ra, .relativeDeviation) + numbers(ra, .outOfRange)
        if !rejected.isEmpty {
            firstRejecting = (amplitude, rejected)
            break
        }
    }
    if let firstRejecting {
        t.info("Первая ложная отбраковка при A = \(fmt(firstRejecting.amplitude)) мс, интервалы \(firstRejecting.intervals) (из 61)")
    } else {
        t.info("При A от 100 до 200 мс ложных отбраковок нет")
    }

    // Для информации: тот же перебор при разной ширине окна, A до 400 мс (RR от 620 до 1380,
    // в диапазон 400–2000 укладывается). Край и середина ряда отдельно: у первых и последних
    // k интервалов соседи только с одной стороны, это другое поведение, чем у полного окна.
    t.info("Ширина окна, A = 100…400 мс с шагом 5. «Внутри»: у интервала k соседей с каждой стороны.")
    for k in [1, 2, 3, 4, 5, 10] {
        var p = RMSSDParameters.standard
        p.neighborsPerSide = k
        var firstAny: (amplitude: Double, intervals: [Int])?
        var firstInterior: (amplitude: Double, intervals: [Int])?
        for amplitude in stride(from: 100.0, through: 400.0, by: 5) {
            let ra = RMSSDCalculator.analyze(beats(fromIntervalsMs: respiratorySeries(amplitude: amplitude)),
                                             parameters: p)
            let rejected = numbers(ra, .relativeDeviation) + numbers(ra, .outOfRange)
            let interior = rejected.filter { $0 > k && $0 <= 61 - k }
            if firstAny == nil && !rejected.isEmpty {
                firstAny = (amplitude, rejected)
            }
            if !interior.isEmpty {
                firstInterior = (amplitude, interior)
                break
            }
        }
        func describe(_ found: (amplitude: Double, intervals: [Int])?) -> String {
            guard let found else { return "нет до 400" }
            let list = found.intervals.count <= 4
                ? "\(found.intervals)"
                : "\(found.intervals.count) интервалов, \(found.intervals.prefix(3))…"
            return "A = \(fmt(found.amplitude)), \(list)"
        }
        t.info("  ±\(k): первая где угодно \(describe(firstAny)); первая внутри \(describe(firstInterior))")
    }
}

// MARK: - 5.12 Реалистичный ряд

private enum Label {
    case clean, gap, corrupt
}

private typealias LabeledInterval = (duration: Double, label: Label)

/// Ряд 5.12 для данного зерна: чистые интервалы c_1…c_70 и ряд после порчи с метками построения.
private func realisticSeries(seed: UInt64) -> (clean: [Double], built: [LabeledInterval]) {
    var rng = SeededRandom(seed: seed)
    // c_j = 900 + 40·sin(2πj/4) + шум, шум обрезан до ±30 мс: c_j в пределах 830…970.
    let clean: [Double] = (1...70).map { j in
        let noise = min(30, max(-30, rng.gaussian(sigma: 10)))
        return 900 + 40 * sin(2 * Double.pi * Double(j) / 4) + noise
    }
    func c(_ j: Int) -> Double { clean[j - 1] }

    let gapStarts: Set<Int> = [10, 28, 52, 58, 64]   // c_j, c_{j+1}, c_{j+2} сливаются, 2 удара удалены
    let shortenings: Set<Int> = [17, 43]             // c_j = 540, c_{j+1} = 1260
    let missedBeat = 35                              // c_35 + c_36 слиты

    var built: [LabeledInterval] = []
    var j = 1
    while j <= 70 {
        if gapStarts.contains(j) {
            built.append((c(j) + c(j + 1) + c(j + 2), .gap))
            j += 3
        } else if shortenings.contains(j) {
            built.append((540, .corrupt))
            built.append((1260, .corrupt))
            j += 2
        } else if j == missedBeat {
            built.append((c(j) + c(j + 1), .corrupt))
            j += 2
        } else {
            built.append((c(j), .clean))
            j += 1
        }
    }
    return (clean, built)
}

/// Расчёт по ряду с метками: у интервалов с меткой «пропуск» конечный удар получает precededByGap.
private func analyzeLabeled(_ built: [LabeledInterval]) -> RMSSDReport {
    let gapBeats = Set(built.indices.filter { built[$0].label == .gap }.map { $0 + 1 })
    return RMSSDCalculator.analyze(beats(fromIntervalsMs: built.map(\.duration), gapBeats: gapBeats))
}

/// Какой статус должен получить каждый интервал по метке построения.
private func expectedStatuses(_ built: [LabeledInterval]) -> [RRIntervalStatus] {
    built.map {
        switch $0.label {
        case .clean: .accepted
        case .gap: .gap
        case .corrupt: .relativeDeviation
        }
    }
}

/// Эталон по меткам построения: разности только между соседними чистыми интервалами,
/// длительности берутся заданные, а не восстановленные из времени ударов.
private func referenceRMSSD(_ built: [LabeledInterval]) -> (rmssd: Double, count: Int) {
    var sum = 0.0
    var k = 0
    for i in 1..<built.count where built[i].label == .clean && built[i - 1].label == .clean {
        let d = built[i].duration - built[i - 1].duration
        sum += d * d
        k += 1
    }
    return ((sum / Double(k)).squareRoot(), k)
}

private func testRealisticSeries(_ t: TestRunner) {
    t.section("RMSSD 5.12: реалистичный ряд (70 чистых интервалов, пропуски, сокращения, пропущенный удар)")
    let (clean, built) = realisticSeries(seed: 7)
    let r = analyzeLabeled(built)
    t.info(summary(r))

    checkCount(t, r.intervals.count, 59, "интервалов")
    checkCount(t, r.count(.gap), 5, "gap (около 2700 мс, но причина «нет данных», а не outOfRange)")
    checkCount(t, r.count(.relativeDeviation), 5, "relativeDeviation")
    checkCount(t, r.count(.outOfRange), 0, "outOfRange")
    checkCount(t, r.count(.invalidTime), 0, "invalidTime")
    checkCount(t, r.acceptedCount, 49, "принято")
    checkCount(t, r.differenceCount, 40, "разностей")
    let expectedStatus = expectedStatuses(built)
    let mismatches = r.intervals.indices.filter { r.intervals[$0].status != expectedStatus[$0] }.map { $0 + 1 }
    t.check(mismatches.isEmpty, "статус каждого интервала совпал с меткой построения (расхождения: \(mismatches))")
    t.check(r.artifactFraction == 5.0 / 54.0, "доля артефактов \(fmt(r.artifactFraction, 6)), ожидалось 5/54")
    t.check(r.issues.isEmpty, "issues пуст: \(text(r.issues))")

    let reference = referenceRMSSD(built)
    checkCount(t, reference.count, 40, "разностей в эталоне по меткам")
    checkClose(t, r.rmssdMs, reference.rmssd, "RMSSD совпадает с эталоном по меткам, мс")

    let fullClean = rms((1..<clean.count).map { clean[$0] - clean[$0 - 1] })
    let rmssd = r.rmssdMs ?? .nan
    t.info("RMSSD всего чистого ряда без порчи (69 разностей): \(fmt(fullClean, 6)) мс; "
           + "после порчи и очистки: \(fmt(rmssd, 6)) мс; отличие \(fmt(100 * (rmssd - fullClean) / fullClean, 3)) %")

    // Устойчивость к шуму: тот же ряд на 200 зёрнах. Ответ известен из построения при любом зерне:
    // шум обрезан до ±30 мс, поэтому чистый интервал отличается от медианы не больше чем на 16,9 %,
    // а порча не меньше чем на 29,9 % (постановка, п. 5.12).
    let seeds: [UInt64] = Array(1...200)
    var badSeeds: [UInt64] = []
    var mismatchedIntervals = 0
    var maxError = 0.0
    var relativeDifferences: [Double] = []
    for seed in seeds {
        let (cleanS, builtS) = realisticSeries(seed: seed)
        let rs = analyzeLabeled(builtS)
        let expected = expectedStatuses(builtS)
        let wrong = rs.intervals.indices.filter { rs.intervals[$0].status != expected[$0] }.count
        let error = abs((rs.rmssdMs ?? .nan) - referenceRMSSD(builtS).rmssd)
        if wrong > 0 || !(error <= tolMs) || !rs.issues.isEmpty {
            badSeeds.append(seed)
        }
        mismatchedIntervals += wrong
        maxError = max(maxError, error.isNaN ? .infinity : error)
        let full = rms((1..<cleanS.count).map { cleanS[$0] - cleanS[$0 - 1] })
        relativeDifferences.append(100 * ((rs.rmssdMs ?? .nan) - full) / full)
    }
    let meanDifference = relativeDifferences.reduce(0, +) / Double(relativeDifferences.count)
    t.info("Зёрна 1…200: интервалов с неверным статусом \(mismatchedIntervals) из \(seeds.count * 59); "
           + "наибольшая |RMSSD − эталон по меткам| = \(fmt(maxError, 3)) мс")
    t.info("Отличие RMSSD после порчи от RMSSD всего чистого ряда: от \(fmt(relativeDifferences.min() ?? .nan, 3)) % "
           + "до \(fmt(relativeDifferences.max() ?? .nan, 3)) %, в среднем \(fmt(meanDifference, 3)) %")
    t.check(badSeeds.isEmpty,
            "на всех \(seeds.count) зёрнах статусы совпали с метками, RMSSD = эталону ± 1e-9 мс, issues пуст "
            + "(зёрна с расхождениями: \(badSeeds))")
}

// MARK: - Д1 Граница порога 20 % и медиана при чётном числе соседей

private func testThresholdBoundary(_ t: TestRunner) {
    t.section("RMSSD Д1: граница порога 20 % и медиана при чётном числе соседей")
    t.info("Ряд 1125, 1375, 1125, X, 1375, 1125, 1375 мс. У X ровно 6 соседей (три 1125 и три 1375),")
    t.info("медиана = среднее двух средних = (1125 + 1375)/2 = 1250. Все времена кратны 1/1024 с,")
    t.info("поэтому длительности получаются ровно, а 250/1250 даёт то же число, что литерал 0,20.")
    // 1/1024 с: наименьшая добавка, при которой времена ударов остаются точными в двоичной записи.
    let step = 1000.0 / 1024
    let cases: [(x: Double, expected: RRIntervalStatus, note: String)] = [
        (1500, .accepted, "ровно +20 %: порог строгий, «больше 20 %»"),
        (1000, .accepted, "ровно −20 %; от самого интервала было бы 25 %, от верхней середины 1375 было бы 27,3 %"),
        (1500 + step, .relativeDeviation, "+20,08 %; с самим интервалом в окне медиана 1375 и было бы 9,2 %"),
        (1000 - step, .relativeDeviation, "−20,08 %; от нижней середины 1125 было бы 11,2 %"),
    ]
    for (x, expected, note) in cases {
        let r = RMSSDCalculator.classify(beats(fromIntervalsMs: [1125, 1375, 1125, x, 1375, 1125, 1375]))
        let target = r[3]
        let deviation = 100 * abs(x - 1250) / 1250
        t.check(target.durationMs == x && target.status == expected,
                "X = \(fmt(x, 8)) мс (отклонение \(fmt(deviation, 6)) %, \(note)): "
                + "статус \(target.status.rawValue), ожидалось \(expected.rawValue); "
                + "длительность ровно \(fmt(target.durationMs, 8))")
    }
}

// MARK: - Д2 Окно ровно ±3 кандидата

private func testWindowMembership(_ t: TestRunner) {
    t.section("RMSSD Д2: в окно входят ровно 3 кандидата слева и 3 справа")
    // Искусственный ряд: он нужен только чтобы проверить, какие соседи попадают в окно.
    // a = 1000, b = 1750, X = (a + b)/2 = 1375 (интервал 6).
    let a = 1000.0, b = 1750.0, x = 1375.0
    let rr = [a, a, b, a, a, x, a, b, b, a, a]
    t.info("Ряд a, a, b, a, a, X, a, b, b, a, a; a = 1000, b = 1750, X = 1375 (интервал 6).")
    t.info("±3: соседи b, a, a | a, b, b, это три a и три b, медиана (a + b)/2 = X, отклонение 0.")
    t.info("Любое другое окно даёт медиану a = 1000 (отклонение X 37,5 %) или b = 1750 (21,4 %):")
    t.info("±1 и ±2: a; ±4: пять a и три b → a; ±5: a; 2 слева и 3 справа (или наоборот): a;")
    t.info("4 слева и 3 справа (или наоборот): 4-й из семи = a.")
    let r = RMSSDCalculator.classify(beats(fromIntervalsMs: rr))
    t.check(r[5].status == .accepted,
            "окно по умолчанию (±3): интервал 6 \(r[5].status.rawValue), ожидалось accepted")
    for k in [2, 4] {
        var p = RMSSDParameters.standard
        p.neighborsPerSide = k
        let rk = RMSSDCalculator.classify(beats(fromIntervalsMs: rr), parameters: p)
        t.check(rk[5].status == .relativeDeviation,
                "neighborsPerSide = \(k): интервал 6 \(rk[5].status.rawValue), ожидалось relativeDeviation (медиана a)")
    }
}
