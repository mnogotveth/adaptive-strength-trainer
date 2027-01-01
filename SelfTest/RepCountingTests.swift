import Foundation

/// Проверки подсчёта повторений: проекция на вертикаль, детектор горбов,
/// генератор синтетики, счётчик на детерминированных и случайных подходах.
func runRepCountingTests(_ t: TestRunner) {
    runVerticalAccelerationTests(t)
    runDetectorTests(t)
    runReferenceHoldTests(t)
    runGeneratorTests(t)
    runDeterministicSetTests(t)
    runNoiseOnlyTests(t)
    runTimingTests(t)
    runLastSignalTests(t)
    runCutRecordTests(t)
    runRandomSetTests(t)
}

// MARK: - Общие помощники

private let defaultFs = 100.0

/// Время отсчёта i при шаге 0,01 с. Одно и то же выражение и в построении,
/// и в ожиданиях, поэтому сравнение времени точное.
private func gridTime(_ i: Int) -> Double {
    Double(i) * 0.01
}

/// Последовательность для проверки детектора, шаг 0,01 с.
private struct TestSequence {
    var values: [Double] = []

    var times: [Double] { values.indices.map(gridTime) }

    mutating func zeros(_ count: Int) {
        values += [Double](repeating: 0, count: count)
    }

    /// Полуволна h·sin(π·i/(m−1)), i = 0…m−1, m нечётное. Максимум ровно в среднем
    /// отсчёте и равен h: аргумент π·0,5 точный, sin(π/2) = 1.
    /// Возвращает индекс среднего отсчёта.
    @discardableResult
    mutating func halfWave(_ height: Double, width m: Int) -> Int {
        precondition(m % 2 == 1)
        let first = values.count
        values += (0..<m).map { height * sin(Double.pi * (Double($0) / Double(m - 1))) }
        return first + (m - 1) / 2
    }

    /// Ломаная по узлам, `steps` отсчётов на отрезок, узлы попадают в отсчёты точно.
    /// Возвращает индексы узлов.
    @discardableResult
    mutating func ramps(_ knots: [Double], steps: Int) -> [Int] {
        var indices: [Int] = []
        for k in 0..<(knots.count - 1) {
            indices.append(values.count)
            for j in 0..<steps {
                let fraction = Double(j) / Double(steps)
                values.append(j == 0 ? knots[k] : knots[k] + (knots[k + 1] - knots[k]) * fraction)
            }
        }
        indices.append(values.count)
        values.append(knots[knots.count - 1])
        return indices
    }
}

private func detectorParameters(_ change: (inout PeakDetectorParameters) -> Void) -> PeakDetectorParameters {
    var p = PeakDetectorParameters.default
    change(&p)
    return p
}

private func counterParameters(override turn: BarPosition? = nil,
                               _ change: (inout PeakDetectorParameters) -> Void = { _ in }) -> RepCounterParameters {
    var p = RepCounterParameters.default
    p.countedTurnOverride = turn
    change(&p.detector)
    return p
}

private func outcomesText(_ humps: [Hump]) -> String {
    humps.map { hump in
        switch hump.outcome {
        case .counted: return "+"
        case .notRearmed: return "н"
        case .tooSoon: return "р"
        }
    }.joined()
}

/// Отфильтрованное вертикальное ускорение, как его видит счётчик (до умножения на полярность).
private func filteredUpward(_ samples: [MotionSample]) -> [Double] {
    var filter = ButterworthLowPass(cutoffHz: RepCounterParameters.default.cutoffHz,
                                    sampleRateHz: RepCounterParameters.default.sampleRateHz)
    return samples.compactMap {
        VerticalAcceleration.upward(userAcceleration: $0.userAcceleration, gravity: $0.gravity)
    }.map { filter.process($0) }
}

// MARK: - 5.2. Вертикальное ускорение

private func runVerticalAccelerationTests(_ t: TestRunner) {
    t.section("Вертикальное ускорение запястья")
    t.info("Знак userAcceleration: S = \(fmt(VerticalAcceleration.userAccelerationSign)) (u = S · настоящее ускорение).")
    t.info("Вывод и проверка фактов: docs/research/coremotion-sign.md. Не подтверждено на часах:")
    t.info("окончательная проверка: резко поднять руку, a_up сначала должно стать положительным.")
    let tolerance = 1e-12  // точная арифметика, ошибка только округления
    func up(_ u: Vector3, _ g: Vector3) -> Double? {
        VerticalAcceleration.upward(userAcceleration: u, gravity: g)
    }
    t.checkClose(up(Vector3(0, 0, -0.1), Vector3(0, 0, -1)) ?? .nan, 0.1, tolerance: tolerance,
                 "экраном вверх g = (0, 0, −1), ускорение вверх 0,1 g даёт u = (0, 0, −0,1)")
    t.checkClose(up(Vector3(-0.1, 0, 0), Vector3(-1, 0, 0)) ?? .nan, 0.1, tolerance: tolerance,
                 "часы на боку g = (−1, 0, 0), ускорение вверх 0,1 g даёт u = (−0,1, 0, 0)")
    t.checkClose(up(Vector3(0.3, -0.2, 0), Vector3(0, 0, -1)) ?? .nan, 0, tolerance: tolerance,
                 "только горизонтальное ускорение (u ⟂ g)")
    // Два примера из проверки фактов (docs/research/coremotion-sign.md, раздел 3).
    t.checkClose(up(Vector3(0, 0, -0.5), Vector3(0, 0, -1)) ?? .nan, 0.5, tolerance: tolerance,
                 "пример проверки фактов: экраном вверх толчок вверх 0,5 g (сырое z = −1,5)")
    let tilted = Vector3(0.36, -0.48, -0.8)  // единичный вектор: 0,1296 + 0,2304 + 0,64 = 1
    t.checkClose(up(Vector3(-0.36, 0.48, 0.8), tilted) ?? .nan, -1, tolerance: tolerance,
                 "пример проверки фактов: свободное падение (сырое 0, u = −g) даёт −1 g")

    var rng = SeededRandom(seed: 2024)
    var worst = 0.0
    for _ in 0..<100 {
        let rotation = Matrix3.rotation(yaw: Double.random(in: -Double.pi...Double.pi, using: &rng),
                                        pitch: Double.random(in: -Double.pi / 2...Double.pi / 2, using: &rng),
                                        roll: Double.random(in: -Double.pi...Double.pi, using: &rng))
        let a = Vector3(Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng),
                        Double.random(in: -1...1, using: &rng))
        // Модель датчика без шума: g = Rᵀ(0, 0, −1), u = −Rᵀa.
        let reading = SensorModel.reading(trueAcceleration: a, rotation: rotation)
        worst = max(worst, abs((up(reading.userAcceleration, reading.gravity) ?? .nan) - a.z))
    }
    t.check(worst <= tolerance,
            "100 случайных ориентаций: upward = вертикальная составляющая настоящего ускорения, наибольшая ошибка \(fmt(worst, 2))")
    t.checkClose(up(Vector3(0, 0, -0.1), Vector3(0, 0, -0.98)) ?? .nan, 0.1, tolerance: tolerance,
                 "длина gravity 0,98 g: деление на |g| сохраняет масштаб")

    let nan = Double.nan
    let nanCases = [
        (Vector3(nan, 0, 0), Vector3(0, 0, -1)), (Vector3(0, nan, 0), Vector3(0, 0, -1)),
        (Vector3(0, 0, nan), Vector3(0, 0, -1)), (Vector3(0, 0, 0), Vector3(nan, 0, -1)),
        (Vector3(0, 0, 0), Vector3(0, nan, -1)), (Vector3(0, 0, 0), Vector3(0, 0, nan)),
        (Vector3(.infinity, 0, 0), Vector3(0, 0, -1)), (Vector3(0, 0, 0), Vector3(0, 0, -.infinity)),
    ]
    t.check(nanCases.allSatisfy { up($0.0, $0.1) == nil }, "NaN или бесконечность в любой компоненте u или g: нет значения")
    t.check(up(Vector3(0, 0, -0.1), Vector3(0, 0, 0)) == nil, "g = 0: нет значения")
    t.check(up(Vector3(0, 0, -0.1), Vector3(0, 0, -0.4)) == nil, "|g| = 0,4 g (меньше 0,5): нет значения")
    // Граница: |g| = 0,5 ровно (√0,25 = 0,5 точно) ещё допустима, отвергается только «< 0,5».
    // 0,1·0,5 и деление на 0,5 точны (степень двойки), поэтому ответ ровно 0,1.
    t.checkClose(up(Vector3(0, 0, -0.1), Vector3(0, 0, -0.5)) ?? .nan, 0.1, tolerance: tolerance,
                 "|g| = 0,5 g ровно (граница, отвергается только меньше 0,5): значение есть")
    t.check(up(Vector3(0, 0, -0.1), Vector3(0, 0, -0.6)) != nil, "|g| = 0,6 g: значение есть")
    t.check(up(Vector3(1e308, 1e308, 0), Vector3(1, 1, 0)) == nil, "переполнение (результат бесконечен): нет значения")
}

// MARK: - 5.3. Детектор на вручную построенных последовательностях

private func runDetectorTests(_ t: TestRunner) {
    t.section("Детектор горбов: простые случаи")
    var fresh = PeakDetector()
    t.check(PeakDetector.detect(times: [], values: []).isEmpty && fresh.finish() == nil,
            "пустой ввод: горбов нет, finish() нового детектора даёт nil")
    var single = PeakDetector()
    _ = single.process(time: 0, value: 0.5)
    let singleHump = single.finish()
    t.check(singleHump?.outcome == .notRearmed && single.count == 0,
            "один отсчёт 0,5: горб \(singleHump.map { "\($0.outcome)" } ?? "нет") (ожидался notRearmed), счёт \(single.count) (ожидался 0)")

    // 3. Чередование провалов и горбов.
    var alternating = TestSequence()
    alternating.zeros(50)
    var middles: [Int] = []
    for _ in 0..<5 {
        alternating.halfWave(-0.1, width: 51)
        middles.append(alternating.halfWave(0.1, width: 51))
    }
    alternating.zeros(50)
    let alternatingHumps = PeakDetector.detect(times: alternating.times, values: alternating.values)
    t.check(alternatingHumps.count == 5 && alternatingHumps.allSatisfy { $0.outcome == .counted },
            "5 пар (провал −0,1, горб +0,1): горбов \(alternatingHumps.count), исходы \(outcomesText(alternatingHumps)) (ожидалось +++++)")
    t.check(alternatingHumps.map(\.peakTime) == middles.map(gridTime),
            "время пика = время среднего отсчёта горба (точно)")
    t.check(alternatingHumps.allSatisfy { $0.peakValue == 0.1 }, "высота пика = 0,1 (точно)")
    // Начало и конец горба по построению полуволны 0,1·sin(π·i/50), i = 0…50, середина i = 25.
    // Порог входа здесь 0,03: опора от провала 0,25·0,1 = 0,025 ниже. Первый отсчёт выше 0,03:
    // i = 4 даёт 0,0249, i = 5 даёт 0,0309, то есть середина − 20. Первый отсчёт ниже порога
    // выхода 0,01 на спаде: i = 48 даёт 0,0125, i = 49 даёт 0,0063, то есть середина + 24.
    t.check(alternatingHumps.map(\.startTime) == middles.map { gridTime($0 - 20) }
            && alternatingHumps.map(\.endTime) == middles.map { gridTime($0 + 24) },
            "начало горба = первый отсчёт выше 0,03 (i = 5 полуволны, 0,0309), конец = первый отсчёт ниже 0,01 (i = 49, 0,0063)")

    // Плоская вершина: три равных максимума подряд, пиком остаётся первый.
    var flat = TestSequence()
    flat.zeros(20)
    flat.halfWave(-0.1, width: 51)
    let flatStart = flat.values.count
    flat.values += [0.02, 0.05, 0.08, 0.08, 0.08, 0.05, 0.02, 0]
    flat.zeros(20)
    let flatHumps = PeakDetector.detect(times: flat.times, values: flat.values)
    t.check(flatHumps.count == 1 && flatHumps.first?.peakTime == gridTime(flatStart + 2),
            "плоская вершина из трёх равных значений: время пика = первое из равных (\(fmt(gridTime(flatStart + 2))) с)")

    t.section("Детектор горбов: перевзвод, абсолютный и относительный порог")
    // Горбы +0,1 (ширина 51), между горбами 1 с, перед каждым провал глубины d (ширина 21).
    func rearmSequence(dipDepth d: Double?) -> TestSequence {
        var s = TestSequence()
        for _ in 0..<5 {
            if let d {
                s.zeros(100 - 21)
                s.halfWave(-d, width: 21)
            } else {
                s.zeros(100)
            }
            s.halfWave(0.1, width: 51)
        }
        s.zeros(50)
        return s
    }
    func runRearm(_ d: Double?, _ parameters: PeakDetectorParameters = .default) -> [Hump] {
        let s = rearmSequence(dipDepth: d)
        return PeakDetector.detect(times: s.times, values: s.values, parameters: parameters)
    }
    let cases: [(Double?, PeakDetectorParameters, Int, String)] = [
        (nil, .default, 0, "без провалов: перевзвода нет"),
        (0.015, .default, 0, "провалы 0,015 g: мельче порога перевзвода 0,02 g"),
        (0.022, .default, 1, "провалы 0,022 g: первый глубже max(0,02; 0,25·0), следующие мельче max(0,02; 0,25·0,1) = 0,025"),
        (0.03, .default, 5, "провалы 0,03 g: глубже 0,025, все засчитаны"),
        (nil, detectorParameters { $0.requiresRearm = false }, 5, "без провалов, перевзвод выключен (классический счётчик)"),
    ]
    for (d, parameters, expected, text) in cases {
        let humps = runRearm(d, parameters)
        let counted = humps.filter { $0.outcome == .counted }.count
        t.check(humps.count == 5 && counted == expected,
                "\(text): счёт \(counted) из \(humps.count) горбов (ожидалось \(expected) из 5), исходы \(outcomesText(humps))")
    }

    // 5. Эхо после сильного провала.
    var echo = TestSequence()
    echo.zeros(20)
    echo.halfWave(-1.0, width: 31)
    echo.halfWave(0.04, width: 31)
    echo.zeros(100)
    echo.halfWave(-0.1, width: 31)
    echo.halfWave(0.04, width: 31)
    echo.zeros(100)
    let echoHumps = PeakDetector.detect(times: echo.times, values: echo.values)
    t.check(echoHumps.count == 1 && echoHumps.first?.outcome == .counted,
            "горб 0,04 после провала −1,0 не признан (0,04 < 0,25·1,0), после провала −0,1 засчитан: горбов \(echoHumps.count), исходы \(outcomesText(echoHumps)) (ожидалось +)")
    let echoNoRelative = PeakDetector.detect(times: echo.times, values: echo.values,
                                             parameters: detectorParameters { $0.relativeThreshold = 0 })
    t.check(echoNoRelative.count == 2 && echoNoRelative.allSatisfy { $0.outcome == .counted },
            "то же без относительного порога: горбов \(echoNoRelative.count), исходы \(outcomesText(echoNoRelative)) (ожидалось ++)")

    t.section("Детектор горбов: гистерезис, минимальный интервал, строгие пороги")
    var hysteresis = TestSequence()
    hysteresis.zeros(20)
    hysteresis.halfWave(-0.05, width: 21)
    hysteresis.zeros(10)
    let knots = hysteresis.ramps([0, 0.05, 0.015, 0.05, 0.015, 0.06, 0.015, 0.05, 0], steps: 10)
    hysteresis.zeros(20)
    let hysteresisHumps = PeakDetector.detect(times: hysteresis.times, values: hysteresis.values)
    t.check(hysteresisHumps.count == 1 && hysteresisHumps.first?.outcome == .counted,
            "горб из четырёх подъёмов, между ними сигнал 0,015 (выше выхода 0,01, ниже входа 0,03): горбов \(hysteresisHumps.count) (ожидался 1), исходы \(outcomesText(hysteresisHumps))")
    t.check(hysteresisHumps.first?.peakValue == 0.06 && hysteresisHumps.first?.peakTime == gridTime(knots[5]),
            "пик горба = 0,06 в момент \(fmt(gridTime(knots[5]))) с")

    // 7. Минимальный интервал. Времена кратны 1/16 с и точно представимы в двоичном виде.
    func intervalHumps(secondPeak: Double) -> [Hump] {
        let d = secondPeak - 1.25  // сдвиг второго горба
        let points: [(Double, Double)] = [
            (0, 0), (0.25, -0.05), (0.5, 0), (0.75, 0.05), (1.0, 0.1), (1.0625, 0),
            (1.125 + d, -0.05), (1.1875 + d, 0.05), (1.25 + d, 0.1), (1.3125 + d, 0), (2.0, 0),
        ]
        return PeakDetector.detect(times: points.map(\.0), values: points.map(\.1),
                                   parameters: detectorParameters { $0.minInterval = 0.5 })
    }
    let tooSoon = intervalHumps(secondPeak: 1.25)
    t.check(tooSoon.map(\.outcome) == [.counted, .tooSoon],
            "minInterval 0,5 с, пики в 1,0 и 1,25 с: исходы \(outcomesText(tooSoon)) (ожидалось +р)")
    let exactlyInterval = intervalHumps(secondPeak: 1.5)
    t.check(exactlyInterval.map(\.outcome) == [.counted, .counted],
            "пики в 1,0 и 1,5 с (ровно 0,5 с): исходы \(outcomesText(exactlyInterval)) (ожидалось ++)")

    // 8. Строгие пороги.
    var atEnter = TestSequence()
    atEnter.zeros(20)
    atEnter.halfWave(-0.05, width: 21)
    atEnter.halfWave(PeakDetectorParameters.default.enterThreshold, width: 31)
    atEnter.zeros(20)
    let atEnterHumps = PeakDetector.detect(times: atEnter.times, values: atEnter.values)
    t.check(atEnterHumps.isEmpty, "горб с максимумом ровно 0,03 (порог входа) горбом не считается: горбов \(atEnterHumps.count)")
    var atRearm = TestSequence()
    atRearm.zeros(20)
    atRearm.halfWave(-PeakDetectorParameters.default.rearmThreshold, width: 21)
    atRearm.halfWave(0.1, width: 31)
    atRearm.zeros(20)
    let atRearmHumps = PeakDetector.detect(times: atRearm.times, values: atRearm.values)
    t.check(atRearmHumps.map(\.outcome) == [.notRearmed],
            "провал ровно −0,02 (порог перевзвода) не перевзводит: исходы \(outcomesText(atRearmHumps)) (ожидалось н)")

    // 9. Скачок через ноль за один отсчёт: 0,1 → −0,1 → 0.
    var jump = TestSequence()
    jump.zeros(20)
    jump.halfWave(-0.05, width: 21)
    jump.zeros(10)
    jump.values += [0.02, 0.05, 0.1]
    let jumpIndex = jump.values.count
    jump.values += [-0.1, 0]
    jump.zeros(80)
    jump.halfWave(0.1, width: 51)
    jump.zeros(20)
    let jumpHumps = PeakDetector.detect(times: jump.times, values: jump.values)
    t.check(jumpHumps.map(\.outcome) == [.counted, .counted] && jumpHumps.first?.endTime == gridTime(jumpIndex),
            "отсчёт −0,1 сразу после 0,1 закрывает горб и открывает провал: исходы \(outcomesText(jumpHumps)) (ожидалось ++)")

    // Обратный скачок: −0,05 → −0,1 → 0,1 → 0,05 → 0. Отсчёт 0,1 закрывает провал
    // и тем же отсчётом открывает горб (0,1 > max(0,03; 0,25·0,1)), поэтому начало
    // и пик горба в нём. Если бы он только закрывал провал, горб начался бы с 0,05.
    var backJump = TestSequence()
    backJump.zeros(20)
    backJump.values += [-0.05, -0.1]
    let backJumpIndex = backJump.values.count
    backJump.values += [0.1, 0.05, 0]
    backJump.zeros(20)
    let backJumpHumps = PeakDetector.detect(times: backJump.times, values: backJump.values)
    let backJumpHump = backJumpHumps.first
    t.check(backJumpHumps.count == 1 && backJumpHump?.outcome == .counted && backJumpHump?.peakValue == 0.1
            && backJumpHump?.peakTime == gridTime(backJumpIndex) && backJumpHump?.startTime == gridTime(backJumpIndex)
            && backJumpHump?.endTime == gridTime(backJumpIndex + 2),
            "отсчёт 0,1 сразу после −0,1 закрывает провал и открывает горб: горбов \(backJumpHumps.count) (ожидался 1), исходы \(outcomesText(backJumpHumps)), пик \(backJumpHump.map { fmt($0.peakValue) } ?? "нет") (ожидалось 0,1 в момент \(fmt(gridTime(backJumpIndex))) с)")

    t.section("Детектор горбов: память о прошлых лепестках (п. 3.4)")
    // Опора относительного порога: высота любого закрытого горба, даже незасчитанного.
    // Горб 0,5 без провала перед ним (notRearmed), затем провал −0,05: он мельче
    // 0,25·0,5 = 0,125 и не перевзводит, поэтому следующий горб 0,1 тоже notRearmed.
    var afterUncounted = TestSequence()
    afterUncounted.zeros(20)
    afterUncounted.halfWave(0.5, width: 31)
    afterUncounted.zeros(50)
    afterUncounted.halfWave(-0.05, width: 21)
    afterUncounted.zeros(50)
    afterUncounted.halfWave(0.1, width: 31)
    afterUncounted.zeros(20)
    let afterUncountedHumps = PeakDetector.detect(times: afterUncounted.times, values: afterUncounted.values)
    t.check(afterUncountedHumps.map(\.outcome) == [.notRearmed, .notRearmed],
            "незасчитанный горб 0,5 тоже опора: провал −0,05 мельче 0,25·0,5 = 0,125, не перевзводит, следующий горб 0,1 не засчитан: исходы \(outcomesText(afterUncountedHumps)) (ожидалось нн)")

    // Гистерезис провала: провал кончается выше −exitThreshold (−0,01), а не выше −0,02.
    // Провал −0,2, на выходе сигнал дрожит между −0,015 и −0,03: это один провал
    // глубины 0,2, и горб 0,04 после него не признан (0,04 < 0,25·0,2 = 0,05).
    // Если бы провал дробился, опорой стал бы последний кусок глубины 0,03, и горб прошёл бы.
    var jitteryDip = TestSequence()
    jitteryDip.zeros(20)
    jitteryDip.ramps([0, -0.2, -0.015, -0.03, -0.015, -0.03, 0], steps: 10)
    jitteryDip.zeros(20)
    jitteryDip.halfWave(0.04, width: 31)
    jitteryDip.zeros(20)
    let jitteryDipHumps = PeakDetector.detect(times: jitteryDip.times, values: jitteryDip.values)
    t.check(jitteryDipHumps.isEmpty,
            "провал −0,2 с дрожанием между −0,015 и −0,03 на выходе: один провал глубины 0,2, горб 0,04 после него не признан: горбов \(jitteryDipHumps.count) (ожидалось 0)")

    // tooSoon не сдвигает время прошлого повторения. Три горба с пиками через 5/16 с
    // (точно в двоичном виде), minInterval 0,5 с: второй слишком рано (0,3125 с после
    // первого), третий засчитан, потому что от первого засчитанного прошло 0,625 с.
    var triplePoints: [(Double, Double)] = [(0, 0)]
    let triplePeaks = (0..<3).map { 1.0 + 0.3125 * Double($0) }
    for p in triplePeaks {
        triplePoints += [(p - 0.1875, -0.05), (p - 0.125, 0), (p - 0.0625, 0.05), (p, 0.1), (p + 0.0625, 0)]
    }
    triplePoints.append((2.5, 0))
    let triple = PeakDetector.detect(times: triplePoints.map(\.0), values: triplePoints.map(\.1),
                                     parameters: detectorParameters { $0.minInterval = 0.5 })
    t.check(triple.map(\.outcome) == [.counted, .tooSoon, .counted] && triple.map(\.peakTime) == triplePeaks,
            "minInterval 0,5 с, пики в 1,0, 1,3125 и 1,625 с: исходы \(outcomesText(triple)) (ожидалось +р+: отсчёт интервала от последнего засчитанного, а не от tooSoon)")

    // finish() посреди провала запоминает его глубину, и детектор работает дальше.
    // Запись обрывается на дне провала −1,0, finish(), затем горб 0,1: он ниже
    // 0,25·1,0 и не признан.
    var dipCut = TestSequence()
    dipCut.zeros(20)
    let dipBottom = dipCut.halfWave(-1.0, width: 31)
    dipCut.values.removeLast(dipCut.values.count - dipBottom - 1)
    let cutIndex = dipCut.values.count
    dipCut.zeros(20)
    dipCut.halfWave(0.1, width: 31)
    dipCut.zeros(20)
    var dipCutDetector = PeakDetector()
    var dipCutHumps: [Hump] = []
    var finishedInDip: Hump?
    for (i, (time, value)) in zip(dipCut.times, dipCut.values).enumerated() {
        if i == cutIndex { finishedInDip = dipCutDetector.finish() }
        if let hump = dipCutDetector.process(time: time, value: value) { dipCutHumps.append(hump) }
    }
    if let hump = dipCutDetector.finish() { dipCutHumps.append(hump) }
    t.check(finishedInDip == nil && dipCutHumps.isEmpty,
            "finish() на дне провала −1,0 запоминает его глубину: горб 0,1 после этого не признан (0,1 < 0,25): горбов \(dipCutHumps.count) (ожидалось 0)")

    t.section("Детектор горбов: плохие отсчёты, неравномерное время, конец записи")
    // 10. Вставки, которые детектор должен проигнорировать. Значения большие,
    // чтобы принятая по ошибке вставка заметно изменила результат.
    var badTimes: [Double] = []
    var badValues: [Double] = []
    // В паузе до первого провала, перед пиком, на пике и на спаде горба, внутри провала, в паузе в конце.
    // Отсчёт с NaN в значении несёт время следующего настоящего отсчёта: если бы он стал
    // «прошлым принятым», следующий настоящий отсчёт с тем же временем пропал бы. Вставка
    // перед пиком четвёртого горба делает эту потерю заметной: пропал бы сам пик.
    let insertAfter = Set([20, middles[3] - 1, middles[1], middles[1] + 3, middles[2] + 40,
                           alternating.values.count - 20])
    for (i, (time, value)) in zip(alternating.times, alternating.values).enumerated() {
        badTimes.append(time)
        badValues.append(value)
        if insertAfter.contains(i) {
            badTimes += [gridTime(i + 1), .infinity, .nan, time, time - 0.3]
            badValues += [.nan, 0.5, 0.5, 0.9, -0.9]
        }
    }
    let badHumps = PeakDetector.detect(times: badTimes, values: badValues)
    t.check(badHumps == alternatingHumps,
            "NaN в значении (со временем следующего отсчёта), бесконечное и NaN время, повтор и откат времени (в горбе, перед пиком и в паузе) игнорируются: результат тот же")

    // 11. Неравномерное время.
    var jitterRng = SeededRandom(seed: 11)
    let jitteredTimes = alternating.values.indices.map {
        gridTime($0) + Double.random(in: -0.004...0.004, using: &jitterRng)
    }
    let jitteredHumps = PeakDetector.detect(times: jitteredTimes, values: alternating.values)
    t.check(jitteredHumps.map(\.peakTime) == middles.map { jitteredTimes[$0] }
            && jitteredHumps.allSatisfy { $0.outcome == .counted },
            "отметки i·0,01 + U(−0,004; 0,004): время пика = отметка отсчёта с максимумом, все 5 засчитаны")

    // 12. finish() внутри горба.
    var cut = TestSequence()
    cut.zeros(20)
    cut.halfWave(-0.1, width: 51)
    cut.values += (0..<20).map { 0.1 * sin(Double.pi * Double($0) / 50) }
    var cutDetector = PeakDetector()
    var cutClosed: [Hump] = []
    for (time, value) in zip(cut.times, cut.values) {
        if let hump = cutDetector.process(time: time, value: value) { cutClosed.append(hump) }
    }
    let finished = cutDetector.finish()
    let cutDetected = PeakDetector.detect(times: cut.times, values: cut.values)
    t.check(cutClosed.isEmpty && finished?.outcome == .counted && finished?.endTime == cut.times.last
            && cutDetected == [finished].compactMap { $0 },
            "запись оборвалась на подъёме горба: finish() возвращает засчитанный горб с концом в последнем отсчёте, detect его включает")

    // Обрыв на спаде после пика, пока сигнал выше порога выхода: последний отсчёт
    // i = 37 полуволны (0,1·sin(0,74π) = 0,073 > 0,01). Конец горба = этот отсчёт,
    // а не время пика; начало = середина − 20, как в чередовании.
    var cutAfterPeak = TestSequence()
    cutAfterPeak.zeros(20)
    cutAfterPeak.halfWave(-0.1, width: 51)
    let cutPeakIndex = cutAfterPeak.halfWave(0.1, width: 51)
    cutAfterPeak.values.removeLast(cutAfterPeak.values.count - (cutPeakIndex + 13))
    let cutAfterPeakHumps = PeakDetector.detect(times: cutAfterPeak.times, values: cutAfterPeak.values)
    let cutAfterPeakHump = cutAfterPeakHumps.first
    t.check(cutAfterPeakHumps.count == 1 && cutAfterPeakHump?.outcome == .counted
            && cutAfterPeakHump?.peakTime == gridTime(cutPeakIndex)
            && cutAfterPeakHump?.startTime == gridTime(cutPeakIndex - 20)
            && cutAfterPeakHump?.endTime == cutAfterPeak.times.last,
            "запись оборвалась на спаде горба: конец \(cutAfterPeakHump.map { fmt($0.endTime) } ?? "нет") с = последний отсчёт \(fmt(cutAfterPeak.times.last ?? .nan)) с (не пик \(fmt(gridTime(cutPeakIndex))) с), горб засчитан")

    // 14 (шаг 005, п. 5.1). После finish() на открытом горбе детектор в фазе idle:
    // им можно пользоваться дальше, и следующий горб начинается с чистого состояния.
    // Полуволна здесь A·sin(π·k/51), k = 0…50 (как в постановке 005).
    func wave51(_ height: Double) -> [Double] {
        (0..<51).map { height * sin(Double.pi * Double($0) / 51) }
    }
    var reuseValues = [Double](repeating: 0, count: 20) + wave51(-0.1) + Array(wave51(0.1).prefix(20))
    var reuseDetector = PeakDetector()
    var reuseClosedEarly = 0
    for (i, value) in reuseValues.enumerated() {
        if reuseDetector.process(time: gridTime(i), value: value) != nil { reuseClosedEarly += 1 }
    }
    let reuseFinished = reuseDetector.finish()
    t.check(reuseClosedEarly == 0 && reuseFinished?.outcome == .counted && reuseDetector.count == 1,
            "finish() на открытом горбе (20 отсчётов полуволны +0,1 после провала): вернул засчитанный горб, счёт \(reuseDetector.count) (ожидалось 1)")
    // Если бы фаза осталась «горб», первый же ноль закрыл бы тот же горб второй раз.
    var closedByZeros = 0
    for _ in 0..<10 {
        reuseValues.append(0)
        if reuseDetector.process(time: gridTime(reuseValues.count - 1), value: 0) != nil { closedByZeros += 1 }
    }
    let secondFinish = reuseDetector.finish()
    t.check(closedByZeros == 0 && secondFinish == nil && reuseDetector.count == 1,
            "после finish() 10 нулей не закрывают горб второй раз (закрыто \(closedByZeros)), повторный finish() даёт nil, счёт \(reuseDetector.count) (ожидалось 1)")
    reuseValues += wave51(-0.1)
    let newWaveStart = reuseValues.count
    reuseValues += wave51(0.1) + [Double](repeating: 0, count: 5)
    var reuseHumps: [Hump] = []
    for i in (newWaveStart - 51)..<reuseValues.count {
        if let hump = reuseDetector.process(time: gridTime(i), value: reuseValues[i]) { reuseHumps.append(hump) }
    }
    let reuseHump = reuseHumps.first
    // Начало: k = 5 (0,1·sin(5π/51) = 0,0303 > 0,03; k = 4 даёт 0,0244). Пик: k = 25, первый
    // из двух равных наибольших (k = 25 и 26). Между пиками 86 отсчётов: минимальный интервал не мешает.
    t.check(reuseHumps.count == 1 && reuseHump?.outcome == .counted && reuseDetector.count == 2
            && reuseHump?.startTime == gridTime(newWaveStart + 5)
            && reuseHump?.peakTime == gridTime(newWaveStart + 25),
            "следующий горб после finish(): закрыт \(reuseHumps.count) горб (ожидался 1), засчитан, счёт \(reuseDetector.count) (ожидалось 2), начало \(reuseHump.map { fmt($0.startTime) } ?? "нет") с (ожидалось \(fmt(gridTime(newWaveStart + 5)))), пик \(reuseHump.map { fmt($0.peakTime) } ?? "нет") с (ожидалось \(fmt(gridTime(newWaveStart + 25))))")
    t.checkClose(reuseHump?.peakValue ?? .nan, 0.1 * sin(25 * Double.pi / 51), tolerance: 1e-12,
                 "высота этого горба (начат с чистого состояния, старый пик не унаследован)")

    // 13. Поотсчётно и целиком; reset().
    let sequence = rearmSequence(dipDepth: 0.03)
    let whole = PeakDetector.detect(times: sequence.times, values: sequence.values)
    var streaming = PeakDetector()
    func stream(_ detector: inout PeakDetector) -> [Hump] {
        var humps: [Hump] = []
        for (time, value) in zip(sequence.times, sequence.values) {
            if let hump = detector.process(time: time, value: value) { humps.append(hump) }
        }
        if let hump = detector.finish() { humps.append(hump) }
        return humps
    }
    let first = stream(&streaming)
    let countBefore = streaming.count
    streaming.reset()
    let countAfterReset = streaming.count
    let second = stream(&streaming)
    t.check(first == whole && second == whole && countBefore == 5 && countAfterReset == 0,
            "поотсчётно = целой записью; после reset() счёт 0 и второй прогон тот же")

    t.section("Детектор горбов: проверка параметров")
    t.check(PeakDetectorParameters.default.isValid, "параметры по умолчанию верны")
    let invalid: [(String, PeakDetectorParameters)] = [
        ("вход = выход", detectorParameters { $0.enterThreshold = 0.01 }),
        ("вход < выход", detectorParameters { $0.enterThreshold = 0.005 }),
        ("перевзвод = выход", detectorParameters { $0.rearmThreshold = 0.01 }),
        ("выход < 0", detectorParameters { $0.exitThreshold = -0.001 }),
        ("относительный = 1", detectorParameters { $0.relativeThreshold = 1 }),
        ("относительный < 0", detectorParameters { $0.relativeThreshold = -0.1 }),
        ("интервал < 0", detectorParameters { $0.minInterval = -0.1 }),
        ("NaN во входе", detectorParameters { $0.enterThreshold = .nan }),
        ("NaN в выходе", detectorParameters { $0.exitThreshold = .nan }),
        ("NaN в перевзводе", detectorParameters { $0.rearmThreshold = .nan }),
        ("NaN в относительном", detectorParameters { $0.relativeThreshold = .nan }),
        ("NaN в интервале", detectorParameters { $0.minInterval = .nan }),
        ("бесконечный интервал", detectorParameters { $0.minInterval = .infinity }),
        ("срок опоры 0", detectorParameters { $0.referenceHoldTime = 0 }),
        ("срок опоры < 0", detectorParameters { $0.referenceHoldTime = -1 }),
        ("NaN в сроке опоры", detectorParameters { $0.referenceHoldTime = .nan }),
        ("бесконечный срок опоры", detectorParameters { $0.referenceHoldTime = .infinity }),
    ]
    let wronglyValid = invalid.filter { $0.1.isValid }.map(\.0)
    t.check(wronglyValid.isEmpty,
            "неверные параметры отвергаются (\(invalid.count) случаев)\(wronglyValid.isEmpty ? "" : ", приняты: " + wronglyValid.joined(separator: ", "))")
}

// MARK: - Срок действия опоры

/// Рывок из лепестков заданного знака (высота 1 g) и повторения 0,1 g до и после него.
private func joltSequence(_ jolt: [Double], repsBefore: Int, repsAfter: Int) -> TestSequence {
    var s = TestSequence()
    func reps(_ count: Int) {
        for _ in 0..<count {
            s.halfWave(-0.1, width: 75)
            s.halfWave(0.1, width: 75)
        }
    }
    s.zeros(50)
    reps(repsBefore)
    for height in jolt { s.halfWave(height, width: 51) }
    reps(repsAfter)
    s.zeros(50)
    return s
}

private func runReferenceHoldTests(_ t: TestRunner) {
    t.section("Детектор горбов: рывок 1 g не останавливает счёт повторений 0,1 g")
    // «+» засчитан, «н» не было разворота. Ожидания выведены в постановке 121, п. 5.1.
    let jolts: [(name: String, lobes: [Double], start: String, middle: String)] = [
        ("+1", [1], "нн+++++++", "++++нн+++"),
        ("−1", [-1], "++++++++", "++++++++"),
        ("−1, +1", [-1, 1], "+н+++++++", "+++++н+++"),
        ("+1, −1", [1, -1], "н++++++++", "++++н++++"),
    ]
    for jolt in jolts {
        let start = joltSequence(jolt.lobes, repsBefore: 0, repsAfter: 8)
        let middle = joltSequence(jolt.lobes, repsBefore: 4, repsAfter: 4)
        let startText = outcomesText(PeakDetector.detect(times: start.times, values: start.values))
        let middleText = outcomesText(PeakDetector.detect(times: middle.times, values: middle.values))
        t.check(startText == jolt.start, "рывок \(jolt.name) перед 8 повторениями: \(startText) (ожидалось \(jolt.start))")
        t.check(middleText == jolt.middle, "рывок \(jolt.name) между 4 и 4 повторениями: \(middleText) (ожидалось \(jolt.middle))")
    }

    t.section("Детектор горбов: эхо фильтра по-прежнему не считается")
    // Отклик настоящего фильтра на один отсчёт: большой лепесток и эхо обратного знака 4,34 %.
    // Знак перевёрнут: лепесток становится провалом глубины P, эхо положительным горбом.
    // 200 нулей впереди: к провалу возраст опоры уже больше срока, он обязан обнулиться при закрытии.
    var echoFilter = ButterworthLowPass(cutoffHz: 1.5, sampleRateHz: 100)
    var impulse = [Double](repeating: 0, count: 501)
    impulse[200] = 1
    let response = impulse.map { echoFilter.process($0) }
    let responsePeak = response.max() ?? .nan
    for depth in [1.0, 2, 4, 8] {
        let values = response.map { -depth / responsePeak * $0 }
        let times = values.indices.map(gridTime)
        let humps = PeakDetector.detect(times: times, values: values)
        let unprotected = PeakDetector.detect(times: times, values: values,
                                              parameters: detectorParameters { $0.relativeThreshold = 0 })
        t.check(humps.isEmpty && outcomesText(unprotected) == "+",
                "эхо после провала −\(fmt(depth)) g: горбов \(humps.count) (ожидалось 0), без относительного порога \(outcomesText(unprotected)) (ожидался один ложный «+»)")
    }

    t.section("Детектор горбов: граница срока, разрыв, finish()")
    // Шаг 1/128 с точен в двоичной записи: возраст опоры ровно k/128 с.
    func boundary(_ k: Int, opening: Double, probe: Double, laterHump: Double?) -> String {
        var values = [Double](repeating: 0, count: 260)
        values[0] = opening
        values[1 + k] = probe
        if let laterHump { values[200] = laterHump }
        return outcomesText(PeakDetector.detect(times: values.indices.map { Double($0) / 128 }, values: values))
    }
    let humpAt = boundary(128, opening: -1, probe: 0.04, laterHump: nil)
    let humpAfter = boundary(129, opening: -1, probe: 0.04, laterHump: nil)
    t.check(humpAt == "" && humpAfter == "+",
            "горб 0,04 после провала −1: через 1,0 с «\(humpAt)» (ожидалось пусто), через 1 + 1/128 с «\(humpAfter)» (ожидалось +)")
    let dipAt = boundary(128, opening: 1, probe: -0.05, laterHump: 0.1)
    let dipAfter = boundary(129, opening: 1, probe: -0.05, laterHump: 0.1)
    t.check(dipAt == "нн" && dipAfter == "н+",
            "провал −0,05 после горба +1: через 1,0 с «\(dipAt)» (ожидалось нн), через 1 + 1/128 с «\(dipAfter)» (ожидалось н+)")

    // Замеры пропали на 2 с сразу после сильного провала. Фильтр в разрыве стоит, поэтому
    // первый горб 0,04 может быть эхом; второй, через 1,3 с замеров, уже нет.
    var gap = TestSequence()
    gap.zeros(200)
    let gapBottom = gap.halfWave(-1, width: 31)
    gap.zeros(3)
    let gapStart = gap.values.count
    gap.halfWave(0.04, width: 31)
    gap.zeros(100)
    let gapSecond = gap.halfWave(0.04, width: 31)
    gap.zeros(10)
    let gapTimes = gap.values.indices.map { gridTime($0) + ($0 >= gapStart ? 2 : 0) }
    let gapHumps = PeakDetector.detect(times: gapTimes, values: gap.values)
    t.check(outcomesText(gapHumps) == "+" && gapHumps.first?.peakTime == gapTimes[gapSecond],
            "разрыв 2 с после провала −1: «\(outcomesText(gapHumps))», пик \(gapHumps.first.map { fmt($0.peakTime) } ?? "нет") с (ожидался один «+» в \(fmt(gapTimes[gapSecond])) с, второй горб)")

    // То же, но запись оборвана на дне провала и продолжена после finish().
    var resumed = PeakDetector()
    var resumedHumps: [Hump] = []
    for i in 0...gapBottom {
        if let hump = resumed.process(time: gapTimes[i], value: gap.values[i]) { resumedHumps.append(hump) }
    }
    if let hump = resumed.finish() { resumedHumps.append(hump) }
    for i in gapStart..<gap.values.count {
        if let hump = resumed.process(time: gapTimes[i], value: gap.values[i]) { resumedHumps.append(hump) }
    }
    t.check(outcomesText(resumedHumps) == "+" && resumedHumps.first?.peakTime == gapTimes[gapSecond],
            "finish() на дне провала, разрыв и продолжение: «\(outcomesText(resumedHumps))» (ожидался один «+», второй горб)")

    t.section("Детектор горбов: рывок, плохие отсчёты и поток")
    let clean = joltSequence([-1, 1], repsBefore: 0, repsAfter: 8)
    let cleanHumps = PeakDetector.detect(times: clean.times, values: clean.values)
    var dirtyTimes: [Double] = []
    var dirtyValues: [Double] = []
    for (i, pair) in zip(clean.times, clean.values).enumerated() {
        dirtyTimes.append(pair.0)
        dirtyValues.append(pair.1)
        guard i % 7 == 0 else { continue }
        // Плохое значение, плохое время, повтор времени, откат времени.
        dirtyTimes += [pair.0 + 0.005, pair.0 + 0.005, .nan, .infinity, pair.0, pair.0 - 1]
        dirtyValues += [.nan, .infinity, 5, 5, 5, -5]
    }
    let dirtyHumps = PeakDetector.detect(times: dirtyTimes, values: dirtyValues)
    t.check(dirtyHumps == cleanHumps && outcomesText(cleanHumps) == "+н+++++++",
            "NaN, бесконечность, повтор и откат времени в записи с рывком: горбы те же")
    var joltStream = PeakDetector()
    func joltPass() -> [Hump] {
        var humps = zip(clean.times, clean.values).compactMap { joltStream.process(time: $0, value: $1) }
        if let hump = joltStream.finish() { humps.append(hump) }
        return humps
    }
    let firstPass = joltPass()
    joltStream.reset()
    let secondPass = joltPass()
    t.check(firstPass == cleanHumps && secondPass == cleanHumps,
            "запись с рывком: поотсчётно = целой записью, после reset() то же")

    t.section("Счётчик: рывок 3 g перед подходом из 8 повторений")
    for exercise in Exercise.allCases {
        for (sign, expected) in [(1.0, 8), (-1.0, 9)] {
            var config = SyntheticSetConfig(exercise: exercise, reps: 8, eccentric: 1.5, concentric: 1.5)
            config.restBefore = 4
            let set = SyntheticSet(config)
            let polarity: Double = exercise.countedTurn == .bottom ? 1 : -1
            let samples = set.samples.map { sample -> MotionSample in
                guard sample.time >= 0.5, sample.time <= 1 else { return sample }
                let extra = sign * polarity * 3 * sin(2 * Double.pi * (sample.time - 0.5) / 0.5)
                // Добавка вдоль gravity меняет вертикальное ускорение ровно на extra.
                let along = (extra / sample.gravity.length) * sample.gravity
                return MotionSample(time: sample.time, userAcceleration: sample.userAcceleration + along,
                                    gravity: sample.gravity)
            }
            let analysis = RepCounter.analyze(samples, exercise: exercise)
            let inWindows = analysis.repTimes.suffix(8).enumerated().allSatisfy { k, time in
                set.window(k, margin: 0.2).contains(time)
            }
            t.check(analysis.count == expected && inWindows,
                    "\(exercise.displayName), рывок \(sign > 0 ? "горб и провал" : "провал и горб"): счёт \(analysis.count) (ожидалось \(expected)), последние 8 \(inWindows ? "в своих окнах" : "не в окнах")")
        }
    }
}

// MARK: - 5.4. Генератор подходов

/// Подход А: ровный темп, 8 повторений по 1,5 + 1,5 с без пауз.
private func setA(_ exercise: Exercise) -> SyntheticSetConfig {
    SyntheticSetConfig(exercise: exercise, reps: 8, eccentric: 1.5, concentric: 1.5)
}

/// Подход Б: усталость, концентрика k-го повторения 2,0 + 2,0·k/7 с (от 2 до 4 с).
private func setB(_ exercise: Exercise) -> SyntheticSetConfig {
    SyntheticSetConfig(exercise: exercise,
                       eccentric: Array(repeating: 1.5, count: 8),
                       concentric: (0..<8).map { 2.0 + 2.0 * Double($0) / 7 },
                       pauseAtFar: Array(repeating: 0, count: 8),
                       pauseAtStart: Array(repeating: 0, count: 8))
}

/// Подход В: пауза 1 с в дальней точке и 0,5 с у старта.
private func setC(_ exercise: Exercise) -> SyntheticSetConfig {
    SyntheticSetConfig(exercise: exercise, reps: 6, eccentric: 1.2, concentric: 1.5, pauseAtFar: 1.0, pauseAtStart: 0.5)
}

private func runGeneratorTests(_ t: TestRunner) {
    t.section("Генератор: модель датчика (G1)")
    let rest = SensorModel.reading(trueAcceleration: .zero, rotation: .identity)
    let fall = SensorModel.reading(trueAcceleration: Vector3(0, 0, -1), rotation: .identity)
    let push = SensorModel.reading(trueAcceleration: Vector3(0, 0, 0.5), rotation: .identity)
    func close(_ a: Vector3, _ b: Vector3) -> Bool { (a - b).length <= 1e-12 }
    t.check(close(rest.gravity + rest.userAcceleration, Vector3(0, 0, -1)),
            "покой экраном вверх: gravity + userAcceleration = (0, 0, −1)")
    t.check(close(fall.gravity + fall.userAcceleration, .zero), "свободное падение: gravity + userAcceleration = 0")
    t.check(close(push.userAcceleration, Vector3(0, 0, -0.5)),
            "толчок вверх 0,5 g экраном вверх: userAcceleration = (0, 0, −0,5)")

    t.section("Генератор: кинематика (G2)")
    t.info("Двойное интегрирование истинного a_up методом трапеций, шаг 0,01 с, все четыре упражнения.")
    for (name, make) in [("А", setA), ("Б", setB), ("В", setC)] as [(String, (Exercise) -> SyntheticSetConfig)] {
        var worstVelocity = 0.0
        var worstPosition = 0.0
        var worstTravel = 0.0
        for exercise in Exercise.allCases {
            let set = SyntheticSet(make(exercise))
            let dt = 1 / set.config.sampleRateHz
            let a = set.trueUp.map { $0 * standardGravity }
            var v = 0.0
            var x = 0.0
            var farthest = 0.0
            for i in 1..<a.count {
                let vNext = v + (a[i - 1] + a[i]) / 2 * dt
                x += (v + vNext) / 2 * dt
                v = vNext
                farthest = max(farthest, abs(x))
            }
            worstVelocity = max(worstVelocity, abs(v))
            worstPosition = max(worstPosition, abs(x))
            worstTravel = max(worstTravel, abs(farthest / set.config.distance - 1))
        }
        // Ошибка трапеций на фазу ≤ T·dt²·max|a''|/12 ≈ 3e-4 м/с, фаз не больше 24.
        t.check(worstVelocity <= 0.01 && worstPosition <= 0.01 && worstTravel <= 0.01,
                "подход \(name): конечная скорость \(fmt(worstVelocity, 2)) м/с (≤ 0,01), конечное смещение \(fmt(worstPosition, 2)) м (≤ 0,01), наибольший ход отличается от D на \(fmt(worstTravel * 100, 2)) % (≤ 1 %)")
    }

    t.section("Генератор: ориентация и gravity (G3)")
    var rng = SeededRandom(seed: 3)
    var worstOrthogonality = 0.0
    for _ in 0..<100 {
        let r = Matrix3.rotation(yaw: Double.random(in: -Double.pi...Double.pi, using: &rng),
                                 pitch: Double.random(in: -Double.pi / 2...Double.pi / 2, using: &rng),
                                 roll: Double.random(in: -Double.pi...Double.pi, using: &rng))
        let product = r.transposed * r
        let rows = [product.row0 - Vector3(1, 0, 0), product.row1 - Vector3(0, 1, 0), product.row2 - Vector3(0, 0, 1)]
        worstOrthogonality = max(worstOrthogonality, rows.map { max(abs($0.x), abs($0.y), abs($0.z)) }.max() ?? 0)
    }
    t.check(worstOrthogonality <= 1e-12, "100 случайных поворотов: |RᵀR − I| = \(fmt(worstOrthogonality, 2)) (≤ 1e-12)")
    var driftingConfig = setA(.squat)
    driftingConfig.orientation = .drifting(amplitudeDegrees: 20)
    driftingConfig.gravityErrorDegrees = 3
    driftingConfig.seed = 31
    let drifting = SyntheticSet(driftingConfig)
    let worstGravityLength = drifting.samples.map { abs($0.gravity.length - 1) }.max() ?? .nan
    t.check(worstGravityLength <= 1e-12,
            "|gravity| = 1 во всех \(drifting.samples.count) замерах подхода с меняющейся ориентацией: отклонение \(fmt(worstGravityLength, 2))")

    t.section("Генератор: проекция восстанавливает истину (G4, G5)")
    var g4 = setA(.squat)
    g4.orientation = .drifting(amplitudeDegrees: 20)
    g4.swayAmplitude = 0.05
    g4.seed = 41
    let set4 = SyntheticSet(g4)
    let error4 = projectionErrors(set4).max() ?? .nan
    t.check(error4 <= 1e-12,
            "меняющаяся ориентация, раскачивание 0,05 g, без шума: |upward − истинное a_up| ≤ \(fmt(error4, 2)) (≤ 1e-12)")
    var g5 = g4
    g5.gravityErrorDegrees = 3
    let set5 = SyntheticSet(g5)
    let error5 = projectionErrors(set5).max() ?? .nan
    let beta = radians(3)
    let maxUp = set5.trueUp.map(abs).max() ?? 0
    let maxHorizontal = set5.trueAcceleration.map { ($0.x * $0.x + $0.y * $0.y).squareRoot() }.max() ?? 0
    // upward = cos β − 1 + a_up·cos β − sin β·(a_w·ĥ), отсюда граница ошибки.
    let bound = (1 - cos(beta)) * (1 + maxUp) + sin(beta) * maxHorizontal
    t.check(error5 <= bound + 1e-12,
            "ошибка оценки гравитации 3°: |upward − истинное| ≤ \(fmt(error5, 3)) g, граница (1 − cos β)(1 + \(fmt(maxUp, 3))) + sin β·\(fmt(maxHorizontal, 3)) = \(fmt(bound, 3)) g")
}

private func projectionErrors(_ set: SyntheticSet) -> [Double] {
    zip(set.samples, set.trueUp).map { sample, truth in
        abs((VerticalAcceleration.upward(userAcceleration: sample.userAcceleration, gravity: sample.gravity) ?? .nan) - truth)
    }
}

// MARK: - 5.5. Счётчик на детерминированных подходах

/// Все засчитанные повторения лежат каждое в своём окне. Окно задаётся в собственном
/// времени подхода, поэтому из времени повторения вычитается timeOffset.
private func repsInWindows(_ analysis: RepAnalysis, _ set: SyntheticSet, margin: Double = 0.2) -> Bool {
    analysis.repTimes.count == set.reps.count
        && analysis.repTimes.enumerated().allSatisfy { k, time in
            set.window(k, margin: margin).contains(time - set.config.timeOffset)
        }
}

private func runDeterministicSetTests(_ t: TestRunner) {
    t.section("Счётчик, подход А: ровный темп, 8 повторений по 1,5 + 1,5 с")
    t.info("Ориентация (30°, 40°, −70°), без шума. Окно повторения: [середина ухода; середина возврата + 0,2 с].")
    for exercise in Exercise.allCases {
        let set = SyntheticSet(setA(exercise))
        let far = RepCounter.analyze(set.samples, exercise: exercise)
        let startTurn = exercise.startPosition
        let start = RepCounter.analyze(set.samples, exercise: exercise, parameters: counterParameters(override: startTurn))
        let classic = RepCounter.analyze(set.samples, exercise: exercise,
                                         parameters: counterParameters(override: startTurn) { $0.requiresRearm = false })
        let name = exercise.displayName
        t.check(far.count == 8 && repsInWindows(far, set),
                "\(name): по дальней точке (\(exercise.countedTurn.rawValue)) \(far.count) (ожидалось 8), все в своих окнах")
        t.check(start.count == 8 && start.humps.first?.outcome == .notRearmed,
                "\(name): по стартовой точке \(start.count) (ожидалось 8), первый горб \(start.humps.first.map { "\($0.outcome)" } ?? "нет") (ожидался notRearmed)")
        t.check(classic.count == 9, "\(name): по стартовой точке без перевзвода \(classic.count) (ожидалось 9 = n + 1)")
        // Условие вывода «n + 1»: каждый разворот даёт ровно один горб, то есть
        // через 0,15 с после разворота (задержка фильтра) сигнал выше порога выхода.
        let filtered = filteredUpward(set.samples)
        let turns = set.reps.map(\.farArrival) + set.reps.dropLast().map(\.startArrival)
        let atTurns = turns.map { abs(filtered[Int(((($0 + 0.15) * defaultFs)).rounded())]) }
        let weakest = atTurns.min() ?? 0
        t.check(weakest > PeakDetectorParameters.default.exitThreshold,
                "\(name): |s| через 0,15 с после разворотов от \(fmt(weakest, 3)) до \(fmt(atTurns.max() ?? 0, 3)) g, выше порога выхода 0,01")
    }

    t.section("Счётчик, подход Б: усталость, концентрика от 2 до 4 с")
    t.info("Одинарный горб последнего возврата к старту (пиковое ускорение циклоиды A = 2πD/(T²·g0)):")
    for exercise in Exercise.allCases {
        let set = SyntheticSet(setB(exercise))
        let lastReturn = exercise.startPosition == .top ? set.config.concentric[7] : set.config.eccentric[7]
        t.info("  \(exercise.displayName): A(\(fmt(set.config.distance, 2)) м; \(fmt(lastReturn, 2)) с) = \(fmt(cycloidPeak(distance: set.config.distance, duration: lastReturn), 3)) g")
    }
    let expectedStartB: [Exercise: Int] = [.squat: 7, .benchPress: 7, .deadlift: 8, .overheadPress: 8]
    for exercise in Exercise.allCases {
        let set = SyntheticSet(setB(exercise))
        let far = RepCounter.analyze(set.samples, exercise: exercise)
        let start = RepCounter.analyze(set.samples, exercise: exercise,
                                       parameters: counterParameters(override: exercise.startPosition))
        let expected = expectedStartB[exercise] ?? -1
        t.check(far.count == 8 && repsInWindows(far, set),
                "\(exercise.displayName): по дальней точке \(far.count) (ожидалось 8), все в своих окнах")
        t.check(start.count == expected && start.humps.first?.outcome == .notRearmed,
                "\(exercise.displayName): по стартовой точке \(start.count) (ожидалось \(expected)), первый горб notRearmed")
    }

    t.section("Счётчик, подход В: пауза 1 с в дальней точке")
    for exercise in Exercise.allCases {
        let set = SyntheticSet(setC(exercise))
        let normal = RepCounter.analyze(set.samples, exercise: exercise)
        let classic = RepCounter.analyze(set.samples, exercise: exercise,
                                         parameters: counterParameters { $0.requiresRearm = false })
        let alternating = normal.humps.count == 12 && normal.humps.enumerated().allSatisfy { i, hump in
            hump.outcome == (i % 2 == 0 ? .counted : .notRearmed)
        }
        let latest = zip(normal.repTimes, set.reps).map { $0 - $1.farArrival }.max() ?? .nan
        t.check(normal.count == 6 && alternating,
                "\(exercise.displayName): с перевзводом \(normal.count) (ожидалось 6), горбов \(normal.humps.count), исходы \(outcomesText(normal.humps)) (ожидалось 12, +н чередуются)")
        t.check(classic.count == 12, "\(exercise.displayName): без перевзвода \(classic.count) (ожидалось 12 = 2n)")
        t.check(normal.repTimes.count == 6 && latest <= 0.2,
                "\(exercise.displayName): время повторения минус приход в дальнюю точку не больше \(fmt(latest, 3)) с (≤ 0,2 с: засчитано торможение, а не разгон после паузы)")
    }
}

// MARK: - 5.6. Шум без движения

private func restConfig(_ exercise: Exercise, seed: UInt64) -> SyntheticSetConfig {
    var config = SyntheticSetConfig(exercise: exercise, reps: 0, eccentric: 1, concentric: 1)
    config.restBefore = 60
    config.restAfter = 0
    config.noiseSigma = 0.01
    config.seed = seed
    return config
}

private func runNoiseOnlyTests(_ t: TestRunner) {
    t.section("Счётчик: шум без движения")
    let gain = filterNoiseGain(cutoffHz: 1.5, sampleRateHz: defaultFs)
    var sum = 0.0
    var sumSquares = 0.0
    var n = 0.0
    for seed in 1...20 {
        let set = SyntheticSet(restConfig(.squat, seed: UInt64(seed)))
        // Первые 5 с не учитываем: фильтр выходит на режим.
        for value in filteredUpward(set.samples).dropFirst(Int(5 * defaultFs)) {
            sum += value
            sumSquares += value * value
            n += 1
        }
    }
    let mean = sum / n
    let sigma = (sumSquares / n - mean * mean).squareRoot()
    let expectedSigma = 0.01 * gain
    // ±5 %: около 4000 независимых отсчётов на 20 записях, ошибка оценки σ около 1 %, запас пятикратный.
    t.checkClose(sigma, expectedSigma, tolerance: 0.05 * expectedSigma,
                 "шум 0,01 g на ось, 20 записей по 60 с: σ отфильтрованного a_up (ожидание 0,01 · шумовое усиление \(fmt(gain)))")

    var total = 0
    var largest = 0.0
    for exercise in Exercise.allCases {
        for seed in 1...20 {
            var config = restConfig(exercise, seed: UInt64(100 + seed))
            config.orientation = .drifting(amplitudeDegrees: 20)
            config.biasMagnitude = 0.003
            config.gravityErrorDegrees = 3
            let set = SyntheticSet(config)
            total += RepCounter.analyze(set.samples, exercise: exercise).count
            largest = max(largest, filteredUpward(set.samples).map(abs).max() ?? 0)
        }
    }
    t.check(total == 0, "20 зёрен × 4 упражнения, покой 60 с, шум, смещение 0,003 g, ошибка гравитации 3°: повторений \(total) (ожидалось 0)")
    t.check(largest < PeakDetectorParameters.default.rearmThreshold,
            "наибольшее |s| \(fmt(largest, 3)) g (\(fmt(largest / expectedSigma, 3)) σ шума) меньше порога перевзвода 0,02 g")
}

// MARK: - 5.8. Время, пропуски, плохие замеры

private func runTimingTests(_ t: TestRunner) {
    t.section("Счётчик: время повторения из отметок времени")
    let plainSet = SyntheticSet(setA(.squat))
    let plain = RepCounter.analyze(plainSet.samples, exercise: .squat)
    var shiftedConfig = setA(.squat)
    shiftedConfig.timeOffset = 123456
    let shifted = RepCounter.analyze(SyntheticSet(shiftedConfig).samples, exercise: .squat)
    let shiftError = zip(shifted.repTimes, plain.repTimes).map { abs($0 - $1 - 123456) }.max() ?? .nan
    // Допуск 1e-6 с: ошибка округления Double около 1e5 с порядка 1e-11.
    t.check(plain.count == 8 && shifted.count == 8 && shiftError <= 1e-6,
            "отметки 123456 + i/100: времена повторений сдвинуты ровно на 123456 с (ошибка \(fmt(shiftError, 2)) с)")

    var distortedConfig = setA(.squat)
    distortedConfig.timestampJitter = 0.002
    distortedConfig.dropProbability = 0.01
    distortedConfig.seed = 58
    let distortedSet = SyntheticSet(distortedConfig)
    let distorted = RepCounter.analyze(distortedSet.samples, exercise: .squat)
    let dropped = plainSet.samples.count - distortedSet.samples.count
    let timeShift = zip(distorted.repTimes, plain.repTimes).map { abs($0 - $1) }.max() ?? .nan
    // Допуск 0,05 с: дрожание 2 мс плюс сдвиг из-за пропусков в памяти фильтра, с запасом.
    t.check(distorted.count == 8 && timeShift <= 0.05,
            "дрожание ±2 мс и \(dropped) выброшенных замеров из \(plainSet.samples.count): счёт \(distorted.count) (ожидалось 8), времена сдвинуты не больше \(fmt(timeShift, 2)) с (≤ 0,05)")

    t.section("Счётчик: плохие замеры, поотсчётно и целиком")
    // Вставки посреди горбов: если бы их приняли, результат бы изменился. Ускорение 5 g
    // в принятом по ошибке замере заметно исказило бы фильтр, а принятое время NaN или +∞
    // сломало бы проверку порядка времени до конца подхода.
    // Замеры, отвергнутые из-за содержимого (NaN в ускорении, gravity = 0), несут время
    // следующего настоящего замера: отвергнутый замер не должен становиться «прошлым
    // принятым», иначе следующий настоящий замер с тем же временем тоже пропал бы.
    let middle = { (k: Int) in Int((plainSet.reps[k].farArrival * defaultFs).rounded()) }
    let nextTime = { (i: Int) in plainSet.samples[i + 1].time }
    let faceUp = Vector3(0, 0, -1)
    let jolt = Vector3(0, 0, 5)
    let inserts: [Int: [MotionSample]] = [
        middle(1): [MotionSample(time: nextTime(middle(1)), userAcceleration: Vector3(.nan, 0, 0), gravity: faceUp)],
        middle(2): [MotionSample(time: .nan, userAcceleration: jolt, gravity: faceUp)],
        middle(3): [MotionSample(time: plainSet.samples[middle(3)].time, userAcceleration: jolt, gravity: faceUp)],
        middle(4): [MotionSample(time: .infinity, userAcceleration: jolt, gravity: faceUp),
                    MotionSample(time: plainSet.samples[middle(4)].time - 0.3, userAcceleration: jolt, gravity: faceUp)],
        middle(5): [MotionSample(time: nextTime(middle(5)), userAcceleration: Vector3(0, 0, 0.3), gravity: .zero)],
    ]
    var corrupted: [MotionSample] = []
    for (i, sample) in plainSet.samples.enumerated() {
        corrupted.append(sample)
        corrupted += inserts[i] ?? []
    }
    let insertedCount = inserts.values.map(\.count).reduce(0, +)
    let corruptedAnalysis = RepCounter.analyze(corrupted, exercise: .squat)
    t.check(corruptedAnalysis.skippedSampleCount == insertedCount && corruptedAnalysis.repTimes == plain.repTimes
            && corruptedAnalysis.humps == plain.humps,
            "замеры с NaN в ускорении, NaN и +∞ во времени, повтором и откатом времени, gravity = 0: пропущено \(corruptedAnalysis.skippedSampleCount) (ожидалось \(insertedCount)), повторения и горбы те же")
    t.info("Отвергнутые по содержимому замеры (NaN в ускорении, gravity = 0) имели время следующего настоящего замера: тот всё равно принят.")

    var counter = RepCounter(exercise: .squat)
    func stream(_ counter: inout RepCounter) -> RepAnalysis {
        var humps: [Hump] = []
        for sample in corrupted {
            if let hump = counter.process(sample) { humps.append(hump) }
        }
        if let hump = counter.finish() { humps.append(hump) }
        return RepAnalysis(count: counter.count, repTimes: counter.repTimes, humps: humps,
                           skippedSampleCount: counter.skippedSampleCount)
    }
    let streamed = stream(&counter)
    t.check(streamed == corruptedAnalysis, "analyze = поотсчётная обработка (process и finish): счёт, времена, горбы, пропуски")
    counter.reset()
    let clean = counter.count == 0 && counter.skippedSampleCount == 0 && counter.repTimes.isEmpty
    let again = stream(&counter)
    t.check(clean && again == corruptedAnalysis, "после reset() счётчик пуст (счёт 0, пропусков 0) и второй прогон тот же")
    let empty = RepCounter.analyze([], exercise: .benchPress)
    t.check(empty.count == 0 && empty.humps.isEmpty && empty.skippedSampleCount == 0 && empty.repTimes.isEmpty,
            "пустая запись: счёт 0, горбов нет, пропусков 0")

    t.section("Счётчик: на экран попадают только засчитанные горбы")
    // Подход А (присед): дальние точки ровно через 3 с (1,5 + 1,5 с), все повторения
    // одинаковы, поэтому пики тоже ровно через 3 с. С minInterval 4,5 с (между 3 и 6)
    // засчитываются повторения 1, 3, 5, 7, а 2, 4, 6, 8 приходят через 3 с после
    // засчитанного и получают tooSoon. Счёт и времена на экране берутся у счётчика
    // (repTimes), поэтому проверяется именно он, поотсчётно, как на часах.
    var sparseParameters = RepCounterParameters.default
    sparseParameters.detector.minInterval = 4.5
    var sparseCounter = RepCounter(exercise: .squat, parameters: sparseParameters)
    var sparseHumps: [Hump] = []
    for sample in plainSet.samples {
        if let hump = sparseCounter.process(sample) { sparseHumps.append(hump) }
    }
    if let hump = sparseCounter.finish() { sparseHumps.append(hump) }
    let expectedSparse: [HumpOutcome] = (0..<8).map { $0 % 2 == 0 ? .counted : .tooSoon }
    let countedSparse = sparseHumps.filter { $0.outcome == .counted }
    t.check(plain.humps.count == 8 && plain.humps.allSatisfy { $0.outcome == .counted },
            "условие построения: с обычными параметрами 8 горбов, все засчитаны, исходы \(outcomesText(plain.humps))")
    t.check(sparseHumps.map(\.outcome) == expectedSparse,
            "minInterval 4,5 с при шаге повторений 3 с: исходы \(outcomesText(sparseHumps)) (ожидалось +р+р+р+р)")
    t.check(sparseCounter.count == 4 && sparseCounter.count == countedSparse.count
            && sparseCounter.repTimes == countedSparse.map(\.peakTime)
            && plain.repTimes.count == 8
            && sparseCounter.repTimes == stride(from: 0, to: 8, by: 2).map { plain.repTimes[$0] },
            "счётчик: счёт \(sparseCounter.count) (ожидалось 4 = число горбов counted), времена = пики повторений 1, 3, 5, 7 без ограничения; tooSoon в счёт не попал")

    t.section("Упражнения и параметры счётчика")
    for exercise in Exercise.allCases {
        t.info("\(exercise.displayName): старт \(exercise.startPosition.rawValue), считаем \(exercise.countedTurn.rawValue)")
    }
    t.check(Exercise.allCases.allSatisfy { $0.countedTurn == $0.startPosition.opposite && !$0.displayName.isEmpty },
            "у всех упражнений считается точка, противоположная старту, названия не пусты")
    t.check(Exercise.squat.countedTurn == .bottom && Exercise.benchPress.countedTurn == .bottom
            && Exercise.deadlift.countedTurn == .top && Exercise.overheadPress.countedTurn == .top,
            "присед и жим лёжа считают нижнюю точку, становая и жим стоя верхнюю")
    var p = RepCounterParameters.default
    let defaultValid = p.isValid
    p.cutoffHz = 50
    let atNyquist = p.isValid
    p = .default
    p.sampleRateHz = 0
    let zeroRate = p.isValid
    p = .default
    p.cutoffHz = .nan
    let nanCutoff = p.isValid
    p = .default
    p.detector.enterThreshold = 0.001
    let badDetector = p.isValid
    t.check(defaultValid && !atNyquist && !zeroRate && !nanCutoff && !badDetector,
            "параметры по умолчанию верны; fc = fs/2, fs = 0, NaN, неверный детектор отвергаются")
}

// MARK: - Обрыв записи на последнем горбе (найдено при проверке)

/// Запись подхода кончилась, пока горб последнего повторения ещё открыт (пользователь нажал
/// «конец подхода» сразу после последнего разворота). Последнее повторение засчитывает только
/// finish() счётчика, поэтому проверяется путь до счёта на экране: и в analyze, и поотсчётно.
///
/// Построение: подход А обрезается в момент (peakTime + endTime)/2 последнего горба полной
/// записи. Фильтр причинный, поэтому до момента обрыва сигнал тот же, что в полной записи:
/// первые 7 горбов закрываются так же, а последний открыт (его конец позже обрыва), и его пик
/// уже пройден (пик раньше обрыва). Отсюда ожидания: 7 повторений до finish(), finish() даёт
/// засчитанный горб с тем же началом и пиком, его конец = время последнего замера, счёт 8,
/// времена повторений как в полной записи.
// MARK: - Шаг 005, п. 5.2. Сигнал детектора наружу

private func runLastSignalTests(_ t: TestRunner) {
    t.section("Счётчик: lastSignal, точка сигнала детектора (для расчёта темпа)")
    for exercise in [Exercise.squat, .deadlift] {
        let name = exercise.displayName
        let set = SyntheticSet(setA(exercise))
        // Независимая цепочка: свой фильтр и знак по упражнению (+1 у приседа, −1 у становой).
        let expectedPolarity: Double = exercise == .squat ? 1 : -1
        var filter = ButterworthLowPass(cutoffHz: RepCounterParameters.default.cutoffHz,
                                        sampleRateHz: RepCounterParameters.default.sampleRateHz)
        var counter = RepCounter(exercise: exercise)
        t.check(counter.lastSignal == nil, "\(name): до первого замера lastSignal == nil")
        var timeMismatches = 0
        var worstValueError = 0.0
        var changedByBadSample = 0
        let nan = Vector3(.nan, 0, 0)
        for (i, sample) in set.samples.enumerated() {
            _ = counter.process(sample)
            guard let up = VerticalAcceleration.upward(userAcceleration: sample.userAcceleration,
                                                       gravity: sample.gravity),
                  let point = counter.lastSignal else {
                timeMismatches += 1
                continue
            }
            if point.time != sample.time { timeMismatches += 1 }
            worstValueError = max(worstValueError, abs(point.value - expectedPolarity * filter.process(up)))
            if i % 100 == 50 {
                // Замер, который счётчик пропускает: NaN в ускорении, повтор времени.
                _ = counter.process(MotionSample(time: sample.time + 0.005, userAcceleration: nan,
                                                 gravity: sample.gravity))
                _ = counter.process(sample)
                if counter.lastSignal != point { changedByBadSample += 1 }
            }
        }
        t.check(timeMismatches == 0,
                "\(name): после каждого принятого замера lastSignal.time = время замера (расхождений \(timeMismatches) из \(set.samples.count))")
        t.check(worstValueError <= 1e-12,
                "\(name): lastSignal.value = \(expectedPolarity > 0 ? "+" : "−")отфильтрованное a_up, наибольшее расхождение \(fmt(worstValueError)) (допуск 1e-12)")
        t.check(changedByBadSample == 0 && counter.skippedSampleCount > 0,
                "\(name): пропущенные замеры (NaN, повтор времени; пропущено \(counter.skippedSampleCount)) не меняют lastSignal")
        counter.reset()
        t.check(counter.lastSignal == nil, "\(name): после reset() lastSignal == nil")
    }
}

private func runCutRecordTests(_ t: TestRunner) {
    t.section("Счётчик: запись оборвалась на последнем горбе")
    t.info("Подход А обрезан посередине между пиком и концом последнего горба: последнее повторение закрывает finish().")
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        let full = SyntheticSet(setA(exercise))
        let fullAnalysis = RepCounter.analyze(full.samples, exercise: exercise)
        guard fullAnalysis.humps.count == 8, fullAnalysis.humps.allSatisfy({ $0.outcome == .counted }),
              let last = fullAnalysis.humps.last else {
            t.check(false, "\(name): условие построения: в полной записи 8 горбов, все засчитаны (получено \(outcomesText(fullAnalysis.humps)))")
            continue
        }
        let cutTime = (last.peakTime + last.endTime) / 2
        let cutSamples = Array(full.samples.prefix { $0.time <= cutTime })
        let lastSampleTime = cutSamples.last?.time ?? .nan
        t.check(last.peakTime <= lastSampleTime && lastSampleTime < last.endTime,
                "\(name): условие построения: последний горб полной записи с пиком \(fmt(last.peakTime)) с и концом \(fmt(last.endTime)) с, запись обрезана на \(fmt(lastSampleTime)) с (между ними)")

        let cut = RepCounter.analyze(cutSamples, exercise: exercise)
        let cutLast = cut.humps.last
        t.check(cut.count == 8 && cut.humps.count == 8 && cut.repTimes == fullAnalysis.repTimes
                && Array(cut.humps.prefix(7)) == Array(fullAnalysis.humps.prefix(7))
                && cutLast?.outcome == .counted && cutLast?.endTime == lastSampleTime
                && cutLast?.startTime == last.startTime && cutLast?.peakTime == last.peakTime
                && cutLast?.peakValue == last.peakValue,
                "\(name): analyze обрезанной записи: счёт \(cut.count) (ожидалось 8), горбов \(cut.humps.count), исходы \(outcomesText(cut.humps)), последний горб кончается в \(cutLast.map { fmt($0.endTime) } ?? "нет") с (= последний замер), времена повторений как в полной записи")

        var counter = RepCounter(exercise: exercise)
        var streamedHumps: [Hump] = []
        for sample in cutSamples {
            if let hump = counter.process(sample) { streamedHumps.append(hump) }
        }
        let countBeforeFinish = counter.count
        let finished = counter.finish()
        if let finished { streamedHumps.append(finished) }
        t.check(countBeforeFinish == 7 && finished?.outcome == .counted && counter.count == 8
                && counter.repTimes == cut.repTimes && streamedHumps == cut.humps,
                "\(name): поотсчётно до finish() счёт \(countBeforeFinish) (ожидалось 7), finish() даёт горб \(finished.map { "\($0.outcome)" } ?? "нет") (ожидался counted), после него счёт \(counter.count) (ожидалось 8), как в analyze")
    }
}

// MARK: - 5.7. Случайные подходы

struct Scenario {
    let name: String
    let eccentric: ClosedRange<Double>
    let concentric: ClosedRange<Double>
    let fatigue: ClosedRange<Double>
    let pauseAtFar: ClosedRange<Double>
    let pauseAtStart: ClosedRange<Double>
}

let scenarios = [
    Scenario(name: "обычный", eccentric: 1.0...2.0, concentric: 1.0...2.0, fatigue: 1.0...1.6,
             pauseAtFar: 0...0, pauseAtStart: 0...1),
    Scenario(name: "пауза в дальней точке", eccentric: 1.0...2.0, concentric: 1.0...2.0, fatigue: 1.0...1.6,
             pauseAtFar: 0.5...2.0, pauseAtStart: 0...1),
    Scenario(name: "быстрый", eccentric: 0.5...0.6, concentric: 0.5...0.6, fatigue: 1.0...1.0,
             pauseAtFar: 0...0, pauseAtStart: 0...0),
    Scenario(name: "медленный с усталостью", eccentric: 1.5...2.0, concentric: 2.0...2.5, fatigue: 1.6...1.6,
             pauseAtFar: 0...0, pauseAtStart: 0...1),
    Scenario(name: "долгие паузы у старта", eccentric: 1.0...2.0, concentric: 1.0...2.0, fatigue: 1.0...1.6,
             pauseAtFar: 0...0, pauseAtStart: 2...5),
]

/// Разброс хода запястья относительно номинала и разброс концентрики от повторения к повторению.
let travelSpread = 0.8...1.2
let concentricSpread = 0.95...1.05

func randomConfig(_ scenario: Scenario, _ exercise: Exercise, seed: UInt64) -> SyntheticSetConfig {
    var rng = SeededRandom(seed: seed)
    func uniform(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &rng) }
    let n = Int.random(in: 3...12, using: &rng)
    let distance = exercise.nominalWristTravel * uniform(travelSpread)
    let eccentric = uniform(scenario.eccentric)
    let c0 = uniform(scenario.concentric)
    let fatigue = uniform(scenario.fatigue)
    // Концентрика k-го повторения: c0 · (1 + (усталость − 1)·k/(n − 1)) · U(0,95; 1,05).
    var concentric: [Double] = []
    for k in 0..<n {
        let slowdown: Double = 1 + (fatigue - 1) * Double(k) / Double(n - 1)
        concentric.append(c0 * slowdown * uniform(concentricSpread))
    }
    let pausesFar = (0..<n).map { _ in uniform(scenario.pauseAtFar) }
    let pausesStart = (0..<n).map { _ in uniform(scenario.pauseAtStart) }
    var config = SyntheticSetConfig(exercise: exercise, eccentric: Array(repeating: eccentric, count: n),
                                    concentric: concentric, pauseAtFar: pausesFar, pauseAtStart: pausesStart,
                                    distance: distance)
    config.restBefore = uniform(1.5...3)
    config.restAfter = uniform(1.5...3)
    config.orientation = .drifting(amplitudeDegrees: 20)
    config.swayAmplitude = uniform(0...0.05)
    config.gravityErrorDegrees = uniform(0...3)
    config.biasMagnitude = uniform(0...0.003)
    config.noiseSigma = 0.01
    config.timeOffset = uniform(1e4...1e5)
    config.timestampJitter = 0.002
    config.dropProbability = 0.01
    config.seed = rng.next()
    return config
}

/// Глубина первого провала: уход от старта даёт ускорение к дальней точке, то есть
/// провал в сигнале s = p·(отфильтрованное a_up), и этот провал взводит детектор перед
/// первым повторением. Берётся наименьшее s от начала записи до прихода в дальнюю
/// точку первого повторения (провал фильтра кончается раньше: задержка ≤ 0,18 с,
/// а от середины ухода до прихода не меньше 0,25 с даже в быстром сценарии).
private func firstDipDepth(_ set: SyntheticSet) -> Double {
    let polarity: Double = set.config.exercise.countedTurn == .bottom ? 1 : -1
    var filter = ButterworthLowPass(cutoffHz: RepCounterParameters.default.cutoffHz,
                                    sampleRateHz: RepCounterParameters.default.sampleRateHz)
    var lowest = 0.0
    for (sample, time) in zip(set.samples, set.setTimes) where time <= set.reps[0].farArrival {
        guard let up = VerticalAcceleration.upward(userAcceleration: sample.userAcceleration,
                                                   gravity: sample.gravity) else { continue }
        lowest = min(lowest, polarity * filter.process(up))
    }
    return -lowest
}

private func runRandomSetTests(_ t: TestRunner) {
    let seedsPerCase = 25
    t.section("Счётчик: случайные подходы (\(scenarios.count) сценариев × 4 упражнения × \(seedsPerCase) зёрен)")
    t.info("n от 3 до 12, ход ±20 %, ориентация меняется, раскачивание до 0,05 g, ошибка гравитации до 3°,")
    t.info("смещение до 0,003 g, шум 0,01 g, дрожание отметок ±2 мс, 1 % замеров выброшен.")
    t.info("Для сравнения те же подходы считаются без относительного порога и без перевзвода.")
    let noRelative = counterParameters { $0.relativeThreshold = 0 }
    let noRearm = counterParameters { $0.requiresRearm = false }
    var totalSets = 0
    var totalReps = 0
    var totalErrors = 0
    // Первый уход от старта: расчётный пик циклоиды и глубина провала после фильтра.
    var weakestDeparture = (value: Double.infinity, place: "")
    var shallowestFirstDip = (value: Double.infinity, place: "")
    for (scenarioIndex, scenario) in scenarios.enumerated() {
        t.info("Сценарий «\(scenario.name)»:")
        for (exerciseIndex, exercise) in Exercise.allCases.enumerated() {
            var reps = 0
            var countErrors = 0
            var windowErrors = 0
            var weakestPeak = Double.infinity
            var absorbed = 0
            var tooSoon = 0
            var errorsNoRelative = 0
            var errorsNoRearm = 0
            for s in 0..<seedsPerCase {
                let seed = UInt64(1000 * scenarioIndex + 100 * exerciseIndex + s + 1)
                let set = SyntheticSet(randomConfig(scenario, exercise, seed: seed))
                let n = set.config.repCount
                let analysis = RepCounter.analyze(set.samples, exercise: exercise)
                let departure = exercise.startPosition == .top ? set.config.eccentric[0] : set.config.concentric[0]
                let departurePeak = cycloidPeak(distance: set.config.distance, duration: departure)
                let place = "\(exercise.displayName), «\(scenario.name)», зерно \(seed): D = \(fmt(set.config.distance, 3)) м, T = \(fmt(departure, 3)) с"
                if departurePeak < weakestDeparture.value { weakestDeparture = (departurePeak, place) }
                let dip = firstDipDepth(set)
                if dip < shallowestFirstDip.value { shallowestFirstDip = (dip, place) }
                reps += n
                if analysis.count != n {
                    countErrors += 1
                    t.info("    ошибка: зерно \(seed), n = \(n), насчитано \(analysis.count), исходы \(outcomesText(analysis.humps))")
                    t.info("    пики: \(analysis.humps.map { fmt($0.peakValue, 3) }.joined(separator: " "))")
                } else if !repsInWindows(analysis, set) {
                    windowErrors += 1
                    t.info("    повторение вне окна: зерно \(seed)")
                }
                let counted = analysis.humps.filter { $0.outcome == .counted }
                weakestPeak = min(weakestPeak, counted.map(\.peakValue).min() ?? .infinity)
                absorbed += analysis.humps.filter { $0.outcome == .notRearmed }.count
                tooSoon += analysis.humps.filter { $0.outcome == .tooSoon }.count
                if RepCounter.analyze(set.samples, exercise: exercise, parameters: noRelative).count != n {
                    errorsNoRelative += 1
                }
                if RepCounter.analyze(set.samples, exercise: exercise, parameters: noRearm).count != n {
                    errorsNoRearm += 1
                }
            }
            totalSets += seedsPerCase
            totalReps += reps
            totalErrors += countErrors + windowErrors
            t.info("  \(exercise.displayName): подходов \(seedsPerCase), повторений \(reps), ошибок \(countErrors); наименьший засчитанный пик \(fmt(weakestPeak, 3)) g; поглощено горбов \(absorbed) (notRearmed), \(tooSoon) (tooSoon); ошибок без относительного порога \(errorsNoRelative), без перевзвода \(errorsNoRearm)")
            t.check(countErrors == 0 && windowErrors == 0,
                    "«\(scenario.name)», \(exercise.displayName): счёт = n и повторения в своих окнах во всех \(seedsPerCase) подходах (ошибок счёта \(countErrors), вне окна \(windowErrors))")
        }
    }
    t.info("Итого: \(totalSets) подходов, \(totalReps) повторений, ошибок \(totalErrors).")
    // Худший случай по диапазонам сценариев: самый короткий ход и самая долгая первая фаза ухода
    // (у старта сверху это эксцентрика, у старта снизу концентрика первого повторения, без усталости).
    var departureBound = (value: Double.infinity, place: "")
    for scenario in scenarios {
        for exercise in Exercise.allCases {
            let shortest = exercise.nominalWristTravel * travelSpread.lowerBound
            let longest = exercise.startPosition == .top
                ? scenario.eccentric.upperBound
                : scenario.concentric.upperBound * concentricSpread.upperBound
            let bound = cycloidPeak(distance: shortest, duration: longest)
            if bound < departureBound.value {
                departureBound = (bound, "\(exercise.displayName), «\(scenario.name)»: A(\(fmt(shortest, 3)) м; \(fmt(longest, 4)) с)")
            }
        }
    }
    t.info("Первый уход от старта (его провал взводит детектор перед первым повторением), порог перевзвода 0,02 g:")
    t.info("  нижняя граница по диапазонам сценариев \(fmt(departureBound.value, 3)) g (\(departureBound.place));")
    t.info("  наименьший расчётный пик A(D, T) = \(fmt(weakestDeparture.value, 3)) g (\(weakestDeparture.place));")
    t.info("  наименьшая глубина первого провала после фильтра (с шумом) \(fmt(shallowestFirstDip.value, 3)) g (\(shallowestFirstDip.place)).")
}
