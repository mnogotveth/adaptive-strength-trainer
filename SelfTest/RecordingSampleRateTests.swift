import Foundation

/// Группа Е: оценка фактической частоты замеров.
///
/// Все отметки строятся из целых (`Double(i) / 100`, микросекунды / 1e6),
/// поэтому ожидания точно выводятся из построения. Допуск 1e-9 для интервалов
/// и длительностей: ошибка вычитания соседних Double до 10^4 меньше 10^-11.
/// Для средней частоты допуск относительный 1e-9.
func recordingSampleRateTests(_ t: TestRunner) {
    t.section("Частота замеров: параметры по умолчанию")
    let defaults = Recording.SampleRateEstimator().summary()
    t.checkClose(defaults.nominalIntervalS, 0.01, tolerance: 1e-12, "номинальный интервал, с")
    t.checkClose(defaults.gapThresholdS, 0.025, tolerance: 1e-12, "порог разрыва 2,5·T, с")
    t.checkClose(defaults.histogramBinS, 0.0001, tolerance: 1e-12, "ширина ячейки гистограммы T/100, с")

    t.section("Частота замеров: ровные 100 Гц")
    let even = (0...1000).map { Double($0) / 100 }
    // Почему ячейка выбирается округлением: часть разностей соседних отметок
    // чуть меньше 0,01 с из-за двоичного представления Double.
    let shorter = zip(even.dropFirst(), even).filter { $0 - $1 < 0.01 }.count
    t.info("интервалов чуть меньше 0,01 с из-за округления Double: \(shorter) из 1000")
    recordingCheckRate(t, of: even, RecordingRateExpected(
        count: 1001, duration: 10, mean: 100,
        p5: 0.01, median: 0.01, p95: 0.01, max: 0.01))

    t.section("Частота замеров: позднее начало, 5000 с + ровные 100 Гц")
    let late = (0...1000).map { 5000 + Double($0) / 100 }
    let lateShorter = zip(late.dropFirst(), late).filter { $0 - $1 < 0.01 }.count
    t.info("интервалов чуть меньше 0,01 с: \(lateShorter) из 1000")
    recordingCheckRate(t, of: late, RecordingRateExpected(
        count: 1001, duration: 10, mean: 100,
        p5: 0.01, median: 0.01, p95: 0.01, max: 0.01))

    t.section("Частота замеров: дрожание 10, 10, 10, 8, 12 мс")
    // 1000 интервалов: 600 по 10 мс, 200 по 8 и 200 по 12. Ранги 50, 500, 950
    // из 1000 попадают в 8, 10 и 12 мс.
    let pattern = [10_000, 10_000, 10_000, 8_000, 12_000]  // микросекунды
    var micros = 0
    var jitter = [0.0]
    for k in 0..<1000 {
        micros += pattern[k % pattern.count]
        jitter.append(Double(micros) / 1e6)
    }
    recordingCheckRate(t, of: jitter, RecordingRateExpected(
        count: 1001, duration: 10, mean: 100,
        p5: 0.008, median: 0.010, p95: 0.012, max: 0.012))

    t.section("Частота замеров: ранг процентиля, 10 интервалов")
    // Интервалы по возрастанию: 10, 10, 10, 10, 10, 11, 11, 11, 11, 12 мс,
    // m = 10. Ранги r = ceil(q·m / 100): p5 ceil(0,5) = 1 → 10 мс; медиана
    // ровно 5 → 10 мс (шестой интервал уже 11); p95 ceil(9,5) = 10 → 12 мс
    // (с отбрасыванием дроби вышел бы ранг 9 и 11 мс). Длительность 106 мс.
    let rankPattern = [10_000, 10_000, 10_000, 10_000, 10_000, 11_000, 11_000, 11_000, 11_000, 12_000]
    var rankMicros = 0
    var ranked = [0.0]
    for interval in rankPattern {
        rankMicros += interval
        ranked.append(Double(rankMicros) / 1e6)
    }
    recordingCheckRate(t, of: ranked, RecordingRateExpected(
        count: 11, duration: 0.106, mean: 10 / 0.106,
        p5: 0.010, median: 0.010, p95: 0.012, max: 0.012))

    t.section("Частота замеров: интервал ровно на пороге разрыва")
    // Разрыв это интервал строго больше 2,5·T = 25 мс. Интервал 0 → 0,025
    // ровно равен порогу (проверяется побитно ниже), разрывом не считается.
    // Интервалы 25 и 10 мс: m = 2, p5 и медиана ранг 1 → 10 мс, p95 ранг 2.
    let boundary = [0, 0.025, 0.035]
    let threshold = Recording.SampleRateEstimator().gapThresholdS
    t.check(boundary[1] - boundary[0] == threshold,
            "построение: первый интервал \(boundary[1] - boundary[0]) с побитно равен порогу \(threshold) с")
    recordingCheckRate(t, of: boundary, RecordingRateExpected(
        count: 3, duration: 0.035, mean: 2 / 0.035,
        p5: 0.010, median: 0.010, p95: 0.025, max: 0.025, gaps: 0, gapTotal: 0))

    t.section("Частота замеров: выброшенные замеры")
    // Удалены i = 200, 500...504, 800...899: 106 замеров. Остались интервалы
    // 891 по 0,01 с и три длинных: 0,02, 0,06 и 1,01 с. Разрывы (> 0,025 с)
    // только 0,06 и 1,01: один пропущенный замер разрывом не считается.
    let removed = Set([200] + Array(500...504) + Array(800...899))
    let dropped = (0...1000).filter { !removed.contains($0) }.map { Double($0) / 100 }
    recordingCheckRate(t, of: dropped, RecordingRateExpected(
        count: 895, duration: 10, mean: 89.4,
        p5: 0.01, median: 0.01, p95: 0.01, max: 1.01,
        gaps: 2, gapTotal: 1.07))

    t.section("Частота замеров: 53 Гц (интервал 0,019 с, как на форуме Apple)")
    let slow = (0...530).map { Double(19 * $0) / 1000 }
    recordingCheckRate(t, of: slow, RecordingRateExpected(
        count: 531, duration: 10.07, mean: 530 / 10.07,
        p5: 0.019, median: 0.019, p95: 0.019, max: 0.019))

    t.section("Частота замеров: повторы, откаты и NaN")
    // Принимаются 0; 0,01; 0,02; 0,03; 0,04. Повтор 0,01 и откат 0,015
    // отброшены и не меняют последнюю отметку, NaN посчитан отдельно.
    let messy = [0, 0.01, 0.01, 0.02, 0.015, 0.03, .nan, 0.04]
    recordingCheckRate(t, of: messy, RecordingRateExpected(
        count: 5, nonMonotonic: 2, nonFinite: 1, duration: 0.04, mean: 100,
        p5: 0.01, median: 0.01, p95: 0.01, max: 0.01))

    t.section("Частота замеров: пустой ввод и одна отметка")
    recordingCheckRate(t, of: [], RecordingRateExpected(count: 0, duration: 0, mean: nil))
    recordingCheckRate(t, of: [5.0], RecordingRateExpected(count: 1, duration: 0, mean: nil))

    t.section("Частота замеров: переполнение гистограммы (5 Гц)")
    // Интервалы 0,2 с больше верхней ячейки (100 мс): процентили неизвестны,
    // но максимум и разрывы показывают, что произошло.
    let tooSlow = (0...9).map { Double($0) / 5 }
    recordingCheckRate(t, of: tooSlow, RecordingRateExpected(
        count: 10, duration: 1.8, mean: 5, max: 0.2, gaps: 9, gapTotal: 1.8))

    t.section("Частота замеров: null в JSON")
    let emptySummary = Recording.SampleRateEstimator().summary()
    let json = (try? JSONEncoder().encode(emptySummary))
        .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    t.check(json?["median_interval_s"] is NSNull, "у пустого ввода median_interval_s записан как null")
    let decoded = (try? JSONEncoder().encode(emptySummary))
        .flatMap { try? JSONDecoder().decode(Recording.SampleRateSummary.self, from: $0) }
    t.check(decoded == emptySummary, "сводка пустого ввода читается обратно той же")
}

/// Что должна дать оценка частоты для одного сценария.
fileprivate struct RecordingRateExpected {
    var count: Int
    var nonMonotonic = 0
    var nonFinite = 0
    var duration: Double
    var mean: Double?
    var p5: Double? = nil
    var median: Double? = nil
    var p95: Double? = nil
    var max: Double? = nil
    var gaps = 0
    var gapTotal = 0.0
}

/// Оба nil или оба числа в пределах допуска.
fileprivate func recordingClose(_ a: Double?, _ b: Double?, _ tolerance: Double) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (x?, y?): return abs(x - y) <= tolerance
    default: return false
    }
}

fileprivate func recordingShow(_ x: Double?) -> String {
    x.map { fmt($0, 6) } ?? "nil"
}

fileprivate func recordingCheckRate(_ t: TestRunner, of timestamps: [Double],
                                    _ expected: RecordingRateExpected) {
    var estimator = Recording.SampleRateEstimator()
    for timestamp in timestamps { estimator.add(timestamp) }
    let s = estimator.summary()
    t.info("получено: n = \(s.sampleCount), длительность \(fmt(s.durationS, 6)) с, "
           + "средняя \(recordingShow(s.meanRateHz)) Гц, p5 / медиана / p95 = "
           + "\(recordingShow(s.p5IntervalS)) / \(recordingShow(s.medianIntervalS)) / "
           + "\(recordingShow(s.p95IntervalS)) с, максимум \(recordingShow(s.maxIntervalS)) с, "
           + "разрывов \(s.gapCount) на \(fmt(s.gapTotalS, 6)) с")

    t.check(s.sampleCount == expected.count && s.nonMonotonicCount == expected.nonMonotonic
            && s.nonFiniteCount == expected.nonFinite,
            "счётчики: принято \(s.sampleCount), немонотонных \(s.nonMonotonicCount), нечисловых \(s.nonFiniteCount); "
            + "ожидалось \(expected.count), \(expected.nonMonotonic), \(expected.nonFinite)")
    t.check(abs(s.durationS - expected.duration) <= 1e-9,
            "длительность \(fmt(s.durationS, 6)) с, ожидалось \(fmt(expected.duration, 6)) ± 1e-9")
    // Относительный допуск для частоты: ошибка длительности 1e-11 на 10 с.
    let meanTolerance = 1e-9 * Swift.max(1, abs(expected.mean ?? 0))
    t.check(recordingClose(s.meanRateHz, expected.mean, meanTolerance),
            "средняя частота \(recordingShow(s.meanRateHz)) Гц, ожидалось \(recordingShow(expected.mean))")
    t.check(recordingClose(s.p5IntervalS, expected.p5, 1e-9)
            && recordingClose(s.medianIntervalS, expected.median, 1e-9)
            && recordingClose(s.p95IntervalS, expected.p95, 1e-9),
            "процентили интервала, ожидалось p5 / медиана / p95 = \(recordingShow(expected.p5)) / "
            + "\(recordingShow(expected.median)) / \(recordingShow(expected.p95)) с")
    t.check(recordingClose(s.maxIntervalS, expected.max, 1e-9),
            "максимальный интервал \(recordingShow(s.maxIntervalS)) с, ожидалось \(recordingShow(expected.max))")
    t.check(s.gapCount == expected.gaps && abs(s.gapTotalS - expected.gapTotal) <= 1e-9,
            "разрывы: \(s.gapCount) на \(fmt(s.gapTotalS, 6)) с, ожидалось \(expected.gaps) на \(fmt(expected.gapTotal, 6)) с")
}
