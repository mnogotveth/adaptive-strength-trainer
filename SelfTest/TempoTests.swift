import Foundation

/// Проверки темпа: интервалы и замедление (TempoAnalyzer), трекер пиков скорости
/// (SpeedPeakTracker), отметки повторений (TempoTracker) на синтетических подходах.
func runTempoTests(_ t: TestRunner) {
    runTempoAnalyzerTests(t)
    runSpeedPeakTrackerTests(t)
    runFatigueSetTests(t)
    runPauseSetTests(t)
    runSharpLiftTests(t)
    runRandomTempoTests(t)
    runTempoStreamTests(t)
    runManualMarkTests(t)
    runSlowLoweringTests(t)
    runSharpLiftSlowLoweringTests(t)
    runSampleGapTests(t)
}

// MARK: - Общие помощники

/// Допуск интервала, с: разброс групповой задержки фильтра 0,031 с (0,150–0,181 с,
/// docs/defense/butterworth-filter.md) плюс шаг замеров 0,01 с.
private let intervalTolerance = 0.041
/// Допуск замедления: δS ≤ δd·(2 + S)/d_опор = 0,041·2,7/3,0 = 0,037 (S до 0,7, опора 3 с).
private let slowdownTolerance = 0.04

private func tempoGridTime(_ i: Int) -> Double {
    Double(i) * 0.01
}

/// Полуволна A·sin(π·k/N), k = 0…N−1: первый отсчёт равен 0, следующая полуволна
/// начинается ровно в нуле.
private func halfWave(_ height: Double, _ n: Int) -> [Double] {
    (0..<n).map { height * sin(Double.pi * Double($0) / Double(n)) }
}

private func zeros(_ n: Int) -> [Double] {
    [Double](repeating: 0, count: n)
}

private func levelText(_ level: TempoLevel?) -> String {
    switch level {
    case .steady?: return "ровно"
    case .slowing?: return "замедление"
    case .strongSlowing?: return "сильное"
    case nil: return "нет"
    }
}

private func levelsText(_ levels: [TempoLevel?]) -> String {
    levels.map(levelText).joined(separator: ", ")
}

private func numbersText(_ values: [Double], _ digits: Int = 3) -> String {
    values.map { String(format: "%.\(digits)f", $0) }.joined(separator: "; ")
}

private func differences(_ marks: [Double]) -> [Double] {
    guard marks.count > 1 else { return [] }
    return (1..<marks.count).map { marks[$0] - marks[$0 - 1] }
}

/// Истинные отметки по построению: середина опускания каждого повторения, во времени замеров.
/// У старта сверху опускание это уход от старта, у старта снизу возврат.
private func trueMarks(_ set: SyntheticSet) -> [Double] {
    let top = set.config.exercise.startPosition == .top
    return set.reps.map { set.config.timeOffset + (top ? $0.departureMid : $0.returnMid) }
}

/// Наибольшая по модулю разность двух списков; бесконечность, если длины разные.
private func worstDifference(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == b.count else { return .infinity }
    return zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

/// Поотсчётный прогон, как на часах (образец вызова из постановки, раздел 4).
/// Возвращает трекер после finish и уровень сразу после появления каждой отметки.
private func streamTempo(_ samples: [MotionSample], exercise: Exercise,
                         tracker: inout TempoTracker)
    -> (levels: [TempoLevel?], countMismatches: Int)
{
    var counter = RepCounter(exercise: exercise)
    var levels: [TempoLevel?] = []
    var mismatches = 0
    let top = exercise.startPosition == .top
    func note(_ tracker: TempoTracker) {
        while levels.count < tracker.marks.count {
            levels.append(tracker.analysis.confirmedLevel)
        }
    }
    for sample in samples {
        let hump = counter.process(sample)
        if let point = counter.lastSignal {
            tracker.process(time: point.time, signal: point.value, closedHump: hump)
        }
        // У старта сверху отметка готова в момент засчитывания; у старта снизу она
        // приходит позже, после середины опускания.
        let lag = counter.count - tracker.marks.count
        if top ? lag != 0 : !(lag == 0 || lag == 1) { mismatches += 1 }
        note(tracker)
    }
    tracker.finish(closedHump: counter.finish())
    if tracker.marks.count != counter.count { mismatches += 1 }
    note(tracker)
    return (levels, mismatches)
}

// MARK: - 5.3. TempoAnalyzer на числах, посчитанных вручную

private func runTempoAnalyzerTests(_ t: TestRunner) {
    t.section("Темп: интервалы, опора и замедление на числах, посчитанных вручную")
    let exact = 1e-9

    // 1. Пусто и одна отметка.
    for (marks, count) in [([Double](), 0), ([5.0], 1)] {
        let a = TempoAnalyzer.analyze(marks: marks)
        t.check(a.repCount == count && a.intervals.isEmpty && a.referenceInterval == nil
                && a.lastSlowdown == nil && a.lastTwoMeanSlowdown == nil && a.confirmedLevel == nil
                && a.gapCount == 0 && a.droppedMarkCount == 0,
                "отметок \(count): повторений \(a.repCount), интервалов нет, опоры и итогов нет")
    }

    // 2. Две и три отметки.
    let two = TempoAnalyzer.analyze(marks: [0, 3])
    t.check(two.repCount == 2 && two.intervals.count == 1 && two.intervals.first?.duration == 3
            && two.intervals.first?.slowdown == nil && two.intervals.first?.isGap == false
            && two.intervals.first?.level == nil && two.referenceInterval == nil && two.confirmedLevel == nil,
            "две отметки 0; 3: один интервал 3 с, опоры нет, замедление не считается")
    let three = TempoAnalyzer.analyze(marks: [0, 3, 6])
    t.check(three.referenceInterval == 3 && three.intervals.map(\.slowdown) == [0, 0]
            && three.confirmedLevel == .steady && three.lastSlowdown == 0 && three.lastTwoMeanSlowdown == 0,
            "три отметки 0; 3; 6: опора 3 с, S = 0; 0, уровень «ровно»")

    // 3. Основной пример: опора по второму интервалу (min, а не первый).
    let mainMarks = [0, 3.2, 6.2, 9.2, 12.35, 15.8, 19.7, 24.2]
    let mainSlowdowns = [0.2 / 3, 0, 0, 0.05, 0.15, 0.30, 0.50]
    let main = TempoAnalyzer.analyze(marks: mainMarks)
    t.check(main.repCount == 8 && main.intervals.count == 7 && main.gapCount == 0 && main.droppedMarkCount == 0,
            "основной пример: 8 отметок, 7 интервалов, разрывов нет")
    t.checkClose(main.referenceInterval ?? .nan, 3.0, tolerance: exact,
                 "основной пример: опора = min(3,2; 3,0), второй интервал")
    t.check(worstDifference(main.intervals.map(\.duration), [3.2, 3.0, 3.0, 3.15, 3.45, 3.9, 4.5]) <= exact,
            "основной пример: интервалы \(numbersText(main.intervals.map(\.duration), 2)) (ожидалось 3,20; 3,00; 3,00; 3,15; 3,45; 3,90; 4,50)")
    t.check(worstDifference(main.intervals.map { $0.slowdown ?? .nan }, mainSlowdowns) <= exact,
            "основной пример: S = \(numbersText(main.intervals.map { $0.slowdown ?? .nan }, 4)) (ожидалось 0,0667; 0; 0; 0,05; 0,15; 0,30; 0,50)")
    t.check(main.intervals.map(\.level) == [.steady, .steady, .steady, .steady, .slowing, .strongSlowing, .strongSlowing]
            && main.intervals.allSatisfy { !$0.isGap },
            "основной пример: уровни \(levelsText(main.intervals.map(\.level))) (ожидалось ровно ×4, замедление, сильное ×2)")
    t.checkClose(main.lastSlowdown ?? .nan, 0.5, tolerance: exact, "основной пример: замедление последнего интервала")
    t.checkClose(main.lastTwoMeanSlowdown ?? .nan, 0.4, tolerance: exact,
                 "основной пример: среднее замедление двух последних интервалов")
    t.check(main.confirmedLevel == .strongSlowing,
            "основной пример: подтверждённый уровень \(levelText(main.confirmedLevel)) (ожидалось сильное: min(0,30; 0,50) ≥ 0,25)")

    // 4. По префиксам: как признак появляется на экране по мере прихода повторений.
    let prefixLevels = (1...8).map { TempoAnalyzer.analyze(marks: Array(mainMarks.prefix($0))).confirmedLevel }
    t.check(prefixLevels == [nil, nil, .steady, .steady, .steady, .steady, .slowing, .strongSlowing],
            "основной пример по префиксам 1…8 отметок: \(levelsText(prefixLevels)) (ожидалось нет, нет, ровно ×4, замедление, сильное)")

    // 5. Пауза и одиночный длинный интервал.
    let pauseMarks = [0, 3, 6, 9, 16, 19, 23.2, 26.2]
    let pause = TempoAnalyzer.analyze(marks: pauseMarks)
    t.check(pause.intervals.count == 7 && pause.intervals[3].isGap && pause.intervals[3].level == nil
            && abs((pause.intervals[3].slowdown ?? .nan) - 4.0 / 3) <= exact && pause.gapCount == 1
            && pause.intervals.enumerated().allSatisfy { $0.offset == 3 || !$0.element.isGap },
            "пауза: четвёртый интервал 7 с, S = \(fmt(pause.intervals[3].slowdown ?? .nan)) (ожидалось 1,333): разрыв без уровня, разрывов \(pause.gapCount) (ожидался 1)")
    t.check(abs((pause.intervals[5].slowdown ?? .nan) - 0.4) <= exact && pause.intervals[5].level == .strongSlowing,
            "пауза: шестой интервал 4,2 с, S = \(fmt(pause.intervals[5].slowdown ?? .nan)) (ожидалось 0,4), уровень интервала «сильное»")
    let pauseSeven = TempoAnalyzer.analyze(marks: Array(pauseMarks.prefix(7)))
    t.check(pauseSeven.confirmedLevel == .steady && pause.confirmedLevel == .steady,
            "пауза: одиночный длинный интервал признак не поднимает: после 7 отметок \(levelText(pauseSeven.confirmedLevel)), после 8 \(levelText(pause.confirmedLevel)) (ожидалось ровно оба раза)")
    // Сразу после паузы (6 отметок: 3; 3; 3; 7; 3) разрыв в итог не идёт.
    let pauseSix = TempoAnalyzer.analyze(marks: Array(pauseMarks.prefix(6)))
    t.check(pauseSix.lastTwoMeanSlowdown == 0 && pauseSix.lastSlowdown == 0 && pauseSix.confirmedLevel == .steady,
            "пауза: сразу после неё (6 отметок) среднее двух последних S = \(fmt(pauseSix.lastTwoMeanSlowdown ?? .nan)) (ожидалось 0: разрыв 1,333 не участвует)")
    t.checkClose(pause.lastSlowdown ?? .nan, 0, tolerance: exact, "пауза: замедление последнего интервала")
    t.checkClose(pause.lastTwoMeanSlowdown ?? .nan, 0.2, tolerance: exact,
                 "пауза: среднее двух последних интервалов (0,4 и 0)")

    // 6. Разрыв последним, пропущенное повторение, разрыв среди первых двух.
    let gapLast = TempoAnalyzer.analyze(marks: [0, 3, 6, 9, 16])
    t.check(gapLast.lastSlowdown == 0 && gapLast.confirmedLevel == .steady && gapLast.gapCount == 1
            && gapLast.lastTwoMeanSlowdown == 0 && gapLast.intervals.last?.isGap == true,
            "разрыв последним (0; 3; 6; 9; 16): итог по интервалам до него: S = \(fmt(gapLast.lastSlowdown ?? .nan)) (ожидалось 0), уровень \(levelText(gapLast.confirmedLevel)), разрывов \(gapLast.gapCount)")
    let missed = TempoAnalyzer.analyze(marks: [0, 3, 6, 12, 15])
    t.check(missed.intervals[2].isGap && missed.intervals[2].slowdown == 1 && missed.gapCount == 1
            && missed.confirmedLevel == .steady,
            "пропущенное повторение (0; 3; 6; 12; 15): третий интервал 6 с, S = 1,0: разрыв")
    let earlyGap = TempoAnalyzer.analyze(marks: [0, 3, 10, 13])
    t.check(earlyGap.referenceInterval == 3 && earlyGap.intervals[1].isGap && !earlyGap.intervals[0].isGap
            && earlyGap.gapCount == 1 && earlyGap.lastSlowdown == 0 && earlyGap.confirmedLevel == .steady,
            "разрыв среди первых двух (0; 3; 10; 13): опора 3 с, второй интервал разрыв, уровень \(levelText(earlyGap.confirmedLevel)) (ожидалось ровно)")

    // Разрыв первым интервалом: опора берётся по второму, а первый всё равно разрыв.
    let firstGap = TempoAnalyzer.analyze(marks: [0, 7, 10, 13])
    t.check(firstGap.referenceInterval == 3 && firstGap.intervals[0].isGap && firstGap.intervals[0].level == nil
            && abs((firstGap.intervals[0].slowdown ?? .nan) - 4.0 / 3) <= exact
            && !firstGap.intervals[1].isGap && !firstGap.intervals[2].isGap
            && firstGap.gapCount == 1 && firstGap.lastSlowdown == 0 && firstGap.confirmedLevel == .steady,
            "разрыв первым интервалом (0; 7; 10; 13): опора \(fmt(firstGap.referenceInterval ?? .nan)) с (ожидалось 3), S первого \(fmt(firstGap.intervals[0].slowdown ?? .nan)) (ожидалось 1,333): разрыв, разрывов \(firstGap.gapCount) (ожидался 1), уровень \(levelText(firstGap.confirmedLevel)) (ожидалось ровно)")

    // Интервалов без разрывов меньше двух: правило «два подряд» применить не к чему.
    let lonely = TempoAnalyzer.analyze(marks: [0, 3, 10])
    t.check(lonely.lastSlowdown == 0 && lonely.lastTwoMeanSlowdown == nil && lonely.confirmedLevel == nil
            && lonely.gapCount == 1 && lonely.referenceInterval == 3,
            "один интервал и разрыв (0; 3; 10): последнее S = \(fmt(lonely.lastSlowdown ?? .nan)) (ожидалось 0), среднего двух последних и подтверждённого уровня нет (получено \(levelText(lonely.confirmedLevel))), разрывов \(lonely.gapCount) (ожидался 1)")

    // 7. Границы включительно снизу. Числа представимы в двоичном виде точно.
    var boundary = TempoParameters.default
    boundary.slowingThreshold = 0.125
    boundary.strongThreshold = 0.25
    boundary.gapThreshold = 1.0
    func lastInterval(_ lastMark: Double) -> TempoInterval? {
        TempoAnalyzer.analyze(marks: [0, 4, 8, lastMark], parameters: boundary).intervals.last
    }
    t.check(lastInterval(12.5)?.slowdown == 0.125 && lastInterval(12.5)?.level == .slowing,
            "граница: S = 0,125 при пороге 0,125 это «замедление» (получено \(levelText(lastInterval(12.5)?.level)))")
    t.check(lastInterval(13)?.slowdown == 0.25 && lastInterval(13)?.level == .strongSlowing,
            "граница: S = 0,25 при пороге 0,25 это «сильное» (получено \(levelText(lastInterval(13)?.level)))")
    t.check(lastInterval(16)?.slowdown == 1.0 && lastInterval(16)?.isGap == true && lastInterval(16)?.level == nil,
            "граница: S = 1,0 при пороге разрыва 1,0 это разрыв")
    t.check(lastInterval(12.25)?.slowdown == 0.0625 && lastInterval(12.25)?.level == .steady
            && lastInterval(12.25)?.isGap == false,
            "граница: S = 0,0625 ниже 0,125 это «ровно» (получено \(levelText(lastInterval(12.25)?.level)))")

    // 8. Плохие отметки.
    let bad = TempoAnalyzer.analyze(marks: [0, 3, .nan, 6, 6, 5, .infinity, 9])
    t.check(bad.repCount == 4 && bad.droppedMarkCount == 4 && bad.intervals.map(\.duration) == [3, 3, 3]
            && bad.confirmedLevel == .steady,
            "плохие отметки (NaN, повтор, откат, +∞): принято \(bad.repCount) (ожидалось 4: 0; 3; 6; 9), отброшено \(bad.droppedMarkCount) (ожидалось 4)")

    // 9. Сдвиг начала отсчёта и растяжение времени замедление не меняют.
    // Допуск при сдвиге 1e-9: у отметок около 1e5 с шаг чисел 1,5e-11 с, после деления на опору 3 с
    // ошибка до 1e-11. При умножении на 2 двоичные числа меняются точно: допуск 1e-12.
    let shifted = TempoAnalyzer.analyze(marks: mainMarks.map { $0 + 100_000 })
    let scaled = TempoAnalyzer.analyze(marks: mainMarks.map { $0 * 2 })
    let mainS = main.intervals.map { $0.slowdown ?? .nan }
    let shiftError = worstDifference(shifted.intervals.map { $0.slowdown ?? .nan }, mainS)
    let scaleError = worstDifference(scaled.intervals.map { $0.slowdown ?? .nan }, mainS)
    t.check(shiftError <= 1e-9 && shifted.confirmedLevel == main.confirmedLevel,
            "сдвиг отметок на 100000 с: S те же, расхождение \(fmt(shiftError)) (допуск 1e-9)")
    t.check(scaleError <= 1e-12 && scaled.confirmedLevel == main.confirmedLevel,
            "умножение отметок на 2: S те же, расхождение \(fmt(scaleError)) (допуск 1e-12)")

    // 10. Правка счёта колёсиком.
    t.check(main.agrees(withActualReps: 8) && !main.agrees(withActualReps: 7) && !main.agrees(withActualReps: 9),
            "agrees(withActualReps:): 8 отметок и 8 повторений да; 7 и 9 (счёт поправлен колёсиком) нет")

    // 11. Проверка параметров.
    func invalid(_ change: (inout TempoParameters) -> Void) -> Bool {
        var p = TempoParameters.default
        change(&p)
        return !p.isValid
    }
    t.check(TempoParameters.default.isValid, "параметры по умолчанию верны")
    t.check(invalid { $0.speedPeakThreshold = .nan } && invalid { $0.gapThreshold = .nan }
            && invalid { $0.envelopeTimeConstant = .infinity },
            "параметры с NaN или бесконечностью неверны")
    t.check(invalid { $0.speedPeakThreshold = 0 } && invalid { $0.relativeThreshold = 1 }
            && invalid { $0.relativeThreshold = -0.1 } && invalid { $0.envelopeTimeConstant = 0 },
            "неверны: порог пика 0, относительный порог 1 и −0,1, постоянная забывания 0")
    t.check(invalid { $0.maxConfirmationDelay = 0 } && invalid { $0.maxConfirmationDelay = -1 }
            && invalid { $0.maxConfirmationDelay = .nan },
            "неверны: наибольшая задержка подтверждения 0, −1 и NaN")
    t.check(invalid { $0.slowingThreshold = 0 } && invalid { $0.slowingThreshold = 0.25 }
            && invalid { $0.slowingThreshold = 0.3 } && invalid { $0.strongThreshold = 0.9 }
            && invalid { $0.strongThreshold = 1.2 },
            "неверны: порог замедления 0, пороги не по возрастанию (0,10 < 0,25 < 0,90)")
}

// MARK: - 5.4. SpeedPeakTracker на построенных последовательностях

/// Событие вместе с номером отсчёта, на котором оно выдано.
private struct EmittedEvent {
    let event: SpeedPeakEvent
    let index: Int
}

private func runTracker(_ tracker: inout SpeedPeakTracker, times: [Double], values: [Double]) -> [EmittedEvent] {
    var events: [EmittedEvent] = []
    for (i, (time, value)) in zip(times, values).enumerated() {
        if let event = tracker.process(time: time, value: value) {
            events.append(EmittedEvent(event: event, index: i))
        }
    }
    return events
}

private func runTracker(_ values: [Double]) -> [EmittedEvent] {
    var tracker = SpeedPeakTracker()
    return runTracker(&tracker, times: values.indices.map(tempoGridTime), values: values)
}

private func eventsText(_ events: [EmittedEvent]) -> String {
    if events.isEmpty { return "нет" }
    return events.map { emitted in
        switch emitted.event {
        case let .departure(time): return "уход \(String(format: "%.3f", time))"
        case let .returning(time): return "возврат \(String(format: "%.3f", time))"
        }
    }.joined(separator: ", ")
}

/// Сравнение со списком ожидаемых событий: вид совпадает, время в пределах допуска.
private func eventsMatch(_ events: [EmittedEvent], _ expected: [SpeedPeakEvent], tolerance: Double = 1e-9) -> Bool {
    guard events.count == expected.count else { return false }
    return zip(events, expected).allSatisfy { emitted, want in
        switch (emitted.event, want) {
        case let (.departure(a), .departure(b)), let (.returning(a), .returning(b)):
            return abs(a - b) <= tolerance
        default:
            return false
        }
    }
}

private func departures(_ events: [EmittedEvent]) -> [EmittedEvent] {
    events.filter {
        if case .departure = $0.event { return true }
        return false
    }
}

private func runSpeedPeakTrackerTests(_ t: TestRunner) {
    t.section("Трекер пиков скорости: построенные последовательности, шаг 0,01 с")
    t.info("Пороги: h = 0,02 g, взвод от 25 % огибающей, забывание 1 с. Время события = пересечение нуля.")

    // 1. Чередование. Пересечения лежат на границах полуволн: первый отсчёт каждой равен 0.
    var alternating = zeros(20)
    for _ in 0..<3 { alternating += halfWave(-0.1, 50) + halfWave(0.1, 50) }
    alternating += zeros(20)
    let alternatingExpected: [SpeedPeakEvent] = [
        .departure(time: tempoGridTime(70)), .returning(time: tempoGridTime(120)),
        .departure(time: tempoGridTime(170)), .returning(time: tempoGridTime(220)),
        .departure(time: tempoGridTime(270)),
    ]
    let alternatingEvents = runTracker(alternating)
    t.check(eventsMatch(alternatingEvents, alternatingExpected),
            "чередование 3 × [провал −0,1; горб +0,1]: \(eventsText(alternatingEvents)) (ожидалось уход 0,70, возврат 1,20, уход 1,70, возврат 2,20, уход 2,70; шестого нет: сигнал не ушёл ниже −h)")

    // 2. Шум в паузе между двумя провалами: ложный кандидат сбрасывается следующим глубоким отсчётом.
    let ripple = (0..<50).map { $0 % 2 == 0 ? 0.005 : -0.005 }
    let noisyPause = zeros(20) + halfWave(-0.1, 50) + ripple + halfWave(-0.1, 50) + halfWave(0.1, 50) + zeros(20)
    let noisyEvents = runTracker(noisyPause)
    t.check(eventsMatch(noisyEvents, [.departure(time: tempoGridTime(170))]),
            "шум ±0,005 в паузе между провалами: \(eventsText(noisyEvents)) (ожидался один уход 1,70: граница второго провала и горба, а не 0,69 в начале шума)")

    // 3. Слабое торможение (ниже h) после пересечения время не сдвигает и событие не выдаёт.
    let weak = zeros(20) + halfWave(-0.1, 50) + halfWave(0.015, 50) + zeros(30) + halfWave(0.1, 50)
    let weakEvents = runTracker(weak)
    t.check(eventsMatch(weakEvents, [.departure(time: tempoGridTime(70))])
            && (weakEvents.first?.index ?? 0) > 150,
            "слабое торможение +0,015, потом горб +0,1: \(eventsText(weakEvents)) (ожидался один уход 0,70: первое пересечение), выдано на отсчёте \(weakEvents.first?.index ?? -1) (ожидалось после 150: когда сигнал превысил h)")

    // 4. Эхо 4 % после сильного горба трекер не взводит.
    let echo = zeros(20) + halfWave(1.0, 50) + halfWave(-0.04, 30) + halfWave(0.1, 50) + halfWave(-0.1, 50)
        + halfWave(0.1, 50)
    let echoEvents = runTracker(echo)
    t.check(eventsMatch(echoEvents, [.returning(time: tempoGridTime(70)), .returning(time: tempoGridTime(150)),
                                     .departure(time: tempoGridTime(200))]),
            "горб +1,0 и «эхо» −0,04: \(eventsText(echoEvents)) (ожидалось возврат 0,70 (ложный, допустим), возврат 1,50, уход 2,00; ухода в 1,00 нет: 0,04 < 25 % огибающей 0,67)")

    // 5. Толчок в 10 раз сильнее повторений и забывание огибающей.
    var shock = zeros(20) + halfWave(-1.0, 50) + halfWave(1.0, 50)
    for _ in 0..<6 { shock += halfWave(-0.1, 75) + halfWave(0.1, 75) }
    shock += zeros(20)
    let shockDepartures = departures(runTracker(shock))
    let shockExpected = [70, 345, 495, 645, 795, 945].map { SpeedPeakEvent.departure(time: tempoGridTime($0)) }
    t.check(eventsMatch(shockDepartures, shockExpected),
            "толчок ±1,0 и шесть повторений ±0,1: \(eventsText(shockDepartures)) (ожидалось уход 0,70; 3,45; 4,95; 6,45; 7,95; 9,45: первое повторение после толчка (1,95) потеряно, остальные найдены)")
    let shockHumps = PeakDetector.detect(times: shock.indices.map(tempoGridTime), values: shock)
    // Засчитан сам толчок (провал и горб), первое повторение потеряно, остальные найдены (постановка 121).
    let shockOutcomes = shockHumps.map { $0.outcome == .counted ? "+" : "н" }.joined()
    t.check(shockOutcomes == "+н+++++",
            "PeakDetector на той же последовательности: \(shockOutcomes) (ожидалось +н+++++)")

    // 5а. Забывание идёт по настоящему времени, а не по числу отсчётов: один и тот же сигнал
    // на сетках 0,01 и 0,02 с даёт одни события. Сигнал: толчок −1,0 и +1,0 (по 0,5 с), пауза
    // 0,8 с, повторение −0,1 и +0,1 (по 0,5 с). Вершина толчка в 0,95 с, вершина провала
    // повторения в 2,25 с: через 1,3 с порог взвода 0,25·e^(−1,3) = 0,068 < 0,1, трекер
    // взводится, уход 2,50 найден. Если бы забывание шло по отсчётам сетки 0,01 с, на сетке
    // 0,02 с оно было бы вдвое медленнее: 0,25·e^(−0,65) = 0,131 > 0,1, ухода 2,50 нет.
    func shockSignal(_ time: Double) -> Double {
        func lobe(_ height: Double, from start: Double) -> Double {
            height * sin(Double.pi * (time - start) / 0.5)
        }
        switch time {
        case 0.2..<0.7: return lobe(-1.0, from: 0.2)
        case 0.7..<1.2: return lobe(1.0, from: 0.7)
        case 2.0..<2.5: return lobe(-0.1, from: 2.0)
        case 2.5..<3.0: return lobe(0.1, from: 2.5)
        default: return 0
        }
    }
    // Допуск 1e-6 с: узлы сетки (0,7 = 70·0,01 и т. п.) попадают в ноль синуса с ошибкой
    // округления около 1e-16 по времени, после интерполяции остаётся не больше 1e-12.
    let rateExpected: [SpeedPeakEvent] = [.departure(time: 0.7), .returning(time: 2.0), .departure(time: 2.5)]
    for (step, count) in [(0.01, 320), (0.02, 160)] {
        let times = (0..<count).map { Double($0) * step }
        var rateTracker = SpeedPeakTracker()
        let rateEvents = runTracker(&rateTracker, times: times, values: times.map(shockSignal))
        t.check(eventsMatch(rateEvents, rateExpected, tolerance: 1e-6),
                "толчок ±1,0, пауза 0,8 с, повторение ±0,1 на сетке \(step) с: \(eventsText(rateEvents)) (ожидалось уход 0,70, возврат 2,00, уход 2,50: огибающая забывается по времени, а не по числу отсчётов)")
    }

    // 6. Крутой скачок: между −h и +h нет ни одного отсчёта, время из интерполяции.
    var jumpTracker = SpeedPeakTracker()
    let jumpEvents = runTracker(&jumpTracker, times: [0, 0.01, 0.02, 0.03], values: [-0.5, -0.5, 0.5, 0.5])
    t.check(eventsMatch(jumpEvents, [.departure(time: 0.015)]) && jumpEvents.first?.index == 2,
            "скачок −0,5 → +0,5 между 0,01 и 0,02 с: \(eventsText(jumpEvents)) на отсчёте \(jumpEvents.first?.index ?? -1) (ожидался уход 0,015 на третьем отсчёте)")

    // 7. Плохой ввод и reset(). Значения вставок большие: принятая по ошибке заметно всё изменит.
    var badTimes: [Double] = []
    var badValues: [Double] = []
    let insertAfter = Set([10, 45, 69, 70, 95, 120, 145, 230])
    for (i, value) in alternating.enumerated() {
        badTimes.append(tempoGridTime(i))
        badValues.append(value)
        if insertAfter.contains(i) {
            // NaN в значении несёт время следующего настоящего отсчёта: если бы он был
            // принят, следующий настоящий отсчёт пропал бы как повтор времени.
            badTimes += [tempoGridTime(i + 1), tempoGridTime(i) + 0.005, .infinity, .nan, tempoGridTime(i), tempoGridTime(i) - 0.3]
            badValues += [.nan, .infinity, 0.9, -0.9, 0.9, -0.9]
        }
    }
    var badTracker = SpeedPeakTracker()
    let badEvents = runTracker(&badTracker, times: badTimes, values: badValues)
    t.check(eventsMatch(badEvents, alternatingExpected, tolerance: 0),
            "NaN и +∞ в значении и во времени, повтор и откат времени игнорируются: \(eventsText(badEvents)) (ожидались те же 5 событий)")
    badTracker.reset()
    let afterReset = runTracker(&badTracker, times: alternating.indices.map(tempoGridTime), values: alternating)
    t.check(eventsMatch(afterReset, alternatingExpected, tolerance: 0)
            && afterReset.map(\.index) == alternatingEvents.map(\.index),
            "после reset() повторный прогон даёт те же события на тех же отсчётах")
}

// MARK: - 5.5, 5.6. Подход Т: утомление

/// Подход Т: 8 повторений, опускание 1,5 с, подъём растёт от 1,5 до 3,6 с, пауз нет.
private let fatigueConcentric = [1.5, 1.5, 1.5, 1.65, 1.95, 2.4, 3.0, 3.6]

// Доступен и проверкам хода тренировки (WatchFlowTests): там он должен дать строку о темпе.
func fatigueSet(_ exercise: Exercise, disturbed: Bool) -> SyntheticSetConfig {
    var config = SyntheticSetConfig(exercise: exercise,
                                    eccentric: Array(repeating: 1.5, count: 8),
                                    concentric: fatigueConcentric,
                                    pauseAtFar: Array(repeating: 0, count: 8),
                                    pauseAtStart: Array(repeating: 0, count: 8))
    if disturbed {
        config.noiseSigma = 0.01
        config.orientation = .drifting(amplitudeDegrees: 20)
        config.swayAmplitude = 0.03
        config.timestampJitter = 0.002
        config.dropProbability = 0.01
        config.timeOffset = 5000
        config.seed = 505
    }
    return config
}

/// Истинные интервалы и замедления подхода Т, записанные числами из постановки
/// (а не посчитанные из генератора: вторая, независимая запись ответа).
private func fatigueTruth(_ exercise: Exercise) -> (intervals: [Double], slowdowns: [Double], levels: [TempoLevel?]) {
    if exercise.startPosition == .top {
        // 1,5 + подъём k: подъём последнего повторения не попадает ни в один интервал.
        return ([3.0, 3.0, 3.0, 3.15, 3.45, 3.9, 4.5], [0, 0, 0, 0.05, 0.15, 0.30, 0.50],
                [.steady, .steady, .steady, .steady, .slowing, .strongSlowing, .strongSlowing])
    }
    // 1,5 + подъём k+1: не попадает подъём первого повторения.
    return ([3.0, 3.0, 3.15, 3.45, 3.9, 4.5, 5.1], [0, 0, 0.05, 0.15, 0.30, 0.50, 0.70],
            [.steady, .steady, .steady, .slowing, .strongSlowing, .strongSlowing, .strongSlowing])
}

/// Проверки 5.5.1–5.5.3 и 5.5.5, общие для подхода без помех и с помехами.
private func checkFatigueRecord(_ t: TestRunner, _ record: TempoRecord, _ exercise: Exercise) {
    let name = exercise.displayName
    let truth = fatigueTruth(exercise)
    t.check(record.reps.count == 8 && record.marks.count == 8 && record.fallbackMarkCount == 0
            && record.lateMarkCount == 0 && record.hasOnlyRegularMarks,
            "\(name): повторений \(record.reps.count), отметок \(record.marks.count) (ожидалось 8 и 8), запасных отметок \(record.fallbackMarkCount), поздних \(record.lateMarkCount) (ожидалось 0 и 0)")
    let intervals = record.tempo.intervals.map(\.duration)
    let intervalError = worstDifference(intervals, truth.intervals)
    t.check(intervalError <= intervalTolerance,
            "\(name): интервалы \(numbersText(intervals)) с; наибольшее отличие от истинных \(fmt(intervalError, 3)) с (допуск \(intervalTolerance) с)")
    let slowdowns = record.tempo.intervals.map { $0.slowdown ?? .nan }
    let slowdownError = worstDifference(slowdowns, truth.slowdowns)
    t.check(slowdownError <= slowdownTolerance,
            "\(name): S = \(numbersText(slowdowns)); наибольшее отличие от истинных \(fmt(slowdownError, 3)) (допуск \(slowdownTolerance))")
    t.check(record.tempo.intervals.map(\.level) == truth.levels && record.tempo.gapCount == 0,
            "\(name): уровни интервалов \(levelsText(record.tempo.intervals.map(\.level))) (ожидалось \(levelsText(truth.levels)))")
    let lastTrue = truth.slowdowns[6]
    let meanTrue = (truth.slowdowns[5] + truth.slowdowns[6]) / 2
    t.check(record.tempo.confirmedLevel == .strongSlowing
            && abs((record.tempo.lastSlowdown ?? .nan) - lastTrue) <= slowdownTolerance
            && abs((record.tempo.lastTwoMeanSlowdown ?? .nan) - meanTrue) <= slowdownTolerance,
            "\(name): итог: уровень \(levelText(record.tempo.confirmedLevel)) (ожидалось сильное), последнее S \(fmt(record.tempo.lastSlowdown ?? .nan, 3)) (ожидалось \(fmt(lastTrue, 3)) ± \(slowdownTolerance)), среднее двух последних \(fmt(record.tempo.lastTwoMeanSlowdown ?? .nan, 3)) (ожидалось \(fmt(meanTrue, 3)) ± \(slowdownTolerance))")
}

private func runFatigueSetTests(_ t: TestRunner) {
    t.section("Темп, подход Т без помех: подъём растёт 1,5 → 3,6 с, опускание 1,5 с")
    t.info("Истинный интервал: от середины опускания до середины следующего опускания.")
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        let set = SyntheticSet(fatigueSet(exercise, disturbed: false))
        let truth = fatigueTruth(exercise)
        // Условие построения: числа из постановки совпадают с тем, что построил генератор.
        t.check(worstDifference(differences(trueMarks(set)), truth.intervals) <= 1e-9,
                "\(name): условие построения: истинные интервалы генератора \(numbersText(differences(trueMarks(set)), 2)) с совпадают с расчётом")
        let record = TempoTracker.analyze(set.samples, exercise: exercise)
        checkFatigueRecord(t, record, exercise)

        // 4. Сдвиг отметки от истинной середины опускания: групповая задержка фильтра
        // 0,150–0,181 с ± 0,02 с (шаг замеров и интерполяция).
        let offsets = zip(record.marks, trueMarks(set)).map { $0 - $1 }
        let (low, high) = (offsets.min() ?? .nan, offsets.max() ?? .nan)
        t.check(offsets.count == 8 && low >= 0.13 && high <= 0.20,
                "\(name): отметка позже истинной середины опускания на \(fmt(low, 3))…\(fmt(high, 3)) с (ожидалось 0,13…0,20: задержка фильтра); разброс \(fmt(high - low, 2)) с")

        // 6. Поотсчётно, как на часах.
        var tracker = TempoTracker(exercise: exercise)
        let streamed = streamTempo(set.samples, exercise: exercise, tracker: &tracker)
        let expectedLevels: [TempoLevel?] = exercise.startPosition == .top
            ? [nil, nil, .steady, .steady, .steady, .steady, .slowing, .strongSlowing]
            : [nil, nil, .steady, .steady, .steady, .slowing, .strongSlowing, .strongSlowing]
        t.check(streamed.levels == expectedLevels,
                "\(name): уровень на экране после 1…8-й отметки: \(levelsText(streamed.levels)) (ожидалось \(levelsText(expectedLevels)))")
        t.check(streamed.countMismatches == 0 && tracker.countedRepCount == 8,
                exercise.startPosition == .top
                    ? "\(name): после каждого замера отметок столько же, сколько повторений на счётчике (расхождений \(streamed.countMismatches))"
                    : "\(name): после каждого замера отметок столько же или на одну меньше, чем повторений; после finish поровну (расхождений \(streamed.countMismatches))")

        // 7. Ограничение 9 счётчика: интервалы по пикам горбов.
        let peakIntervals = differences(record.reps.repTimes)
        let peakError = worstDifference(peakIntervals, truth.intervals)
        let peakSlowdowns = TempoAnalyzer.analyze(marks: record.reps.repTimes).intervals.map { $0.slowdown ?? .nan }
        t.info("\(name): S по отметкам: \(numbersText(record.tempo.intervals.map { $0.slowdown ?? .nan }, 2))")
        t.info("\(name): S по пикам горбов: \(numbersText(peakSlowdowns, 2)); наибольшая ошибка интервала по пикам \(fmt(peakError, 3)) с")
        if exercise.startPosition == .bottom {
            // Скачок между половинами горба не меньше четверти подъёма плюс четверти
            // опускания: (1,5 + 1,5)/4 = 0,75 с. 0,3 с это 10 % опоры: хватает для смены уровня.
            t.check(peakError > 0.3,
                    "\(name): ограничение 9 воспроизводится: по пикам горбов интервал ошибается на \(fmt(peakError, 3)) с (> 0,3 с), по отметкам не больше \(intervalTolerance) с")
        }
    }

    t.section("Темп, подход Т с помехами: шум 0,01 g, дрейф ориентации 20°, раскачивание 0,03 g, пропуски 1 %")
    t.info("Шум сдвигает пересечение не больше чем на 3σ/наклон = 3·0,0018/0,48 = 0,011 с: допуски те же.")
    for exercise in Exercise.allCases {
        let set = SyntheticSet(fatigueSet(exercise, disturbed: true))
        checkFatigueRecord(t, TempoTracker.analyze(set.samples, exercise: exercise), exercise)
    }
}

// MARK: - 5.7. Паузы

private func runPauseSetTests(_ t: TestRunner) {
    t.section("Темп, подход П: паузы у старта 4,0 с (отдых) и 1,2 с (лишний вдох)")
    let pauses = [0, 0, 0, 4.0, 0, 1.2, 0, 0]
    let trueIntervals = [3, 3, 3, 7, 3, 4.2, 3]
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        let set = SyntheticSet(SyntheticSetConfig(exercise: exercise,
                                                  eccentric: Array(repeating: 1.5, count: 8),
                                                  concentric: Array(repeating: 1.5, count: 8),
                                                  pauseAtFar: Array(repeating: 0, count: 8),
                                                  pauseAtStart: pauses))
        let record = TempoTracker.analyze(set.samples, exercise: exercise)
        let intervals = record.tempo.intervals
        let intervalError = worstDifference(intervals.map(\.duration), trueIntervals)
        t.check(record.reps.count == 8 && record.fallbackMarkCount == 0 && intervalError <= intervalTolerance,
                "\(name): интервалы \(numbersText(intervals.map(\.duration))) с (ожидалось 3; 3; 3; 7; 3; 4,2; 3 ± \(intervalTolerance)), наибольшее отличие \(fmt(intervalError, 3)) с")
        guard intervals.count == 7 else { continue }
        t.check(intervals[3].isGap && intervals[3].level == nil && record.tempo.gapCount == 1,
                "\(name): интервал с отдыхом 4 с (S = \(fmt(intervals[3].slowdown ?? .nan, 3))) это разрыв, а не замедление; разрывов \(record.tempo.gapCount) (ожидался 1)")
        t.check(abs((intervals[5].slowdown ?? .nan) - 0.4) <= slowdownTolerance && intervals[5].level == .strongSlowing,
                "\(name): интервал с паузой 1,2 с: S = \(fmt(intervals[5].slowdown ?? .nan, 3)) (ожидалось 0,4 ± \(slowdownTolerance)), уровень интервала «сильное»")
        var tracker = TempoTracker(exercise: exercise)
        let streamed = streamTempo(set.samples, exercise: exercise, tracker: &tracker)
        let raised = streamed.levels.filter { $0 == .slowing || $0 == .strongSlowing }.count
        t.check(raised == 0 && streamed.levels.count == 8 && record.tempo.confirmedLevel == .steady
                && abs(record.tempo.lastSlowdown ?? .nan) <= slowdownTolerance,
                "\(name): на экране уровень ни разу не поднялся выше «ровно» (\(levelsText(streamed.levels))), в конце \(levelText(record.tempo.confirmedLevel)), последнее S \(fmt(record.tempo.lastSlowdown ?? .nan, 3)) (ожидалось 0 ± \(slowdownTolerance))")
    }

    t.section("Темп: пауза 1 с в дальней точке на интервал не влияет")
    for exercise in Exercise.allCases {
        let set = SyntheticSet(SyntheticSetConfig(exercise: exercise, reps: 6, eccentric: 1.2, concentric: 1.5,
                                                  pauseAtFar: 1.0, pauseAtStart: 0.5))
        let record = TempoTracker.analyze(set.samples, exercise: exercise)
        let intervals = record.tempo.intervals
        let intervalError = worstDifference(intervals.map(\.duration), Array(repeating: 4.2, count: 5))
        t.check(record.reps.count == 6 && record.fallbackMarkCount == 0 && intervalError <= intervalTolerance
                && intervals.allSatisfy { $0.level == .steady },
                "\(exercise.displayName): 6 × (1,2 + пауза 1,0 + 1,5 + пауза 0,5 с): интервалы \(numbersText(intervals.map(\.duration))) с (ожидалось 4,2 ± \(intervalTolerance)), все «ровно»")
    }
}

// MARK: - 5.8. Резкий подъём и эхо

private func runSharpLiftTests(_ t: TestRunner) {
    t.section("Темп: резкий подъём 0,6…1,2 с, опускание 2,0 с")
    t.info("Здесь отметки по началу и концу горба ошибаются на 0,5–1,4 с (расчёт), а эхо")
    t.info("резкого торможения подъёма у становой и жима стоя даёт ложное событие в паузе наверху.")
    let concentric = (0..<8).map { 0.6 * (1 + Double($0) / 7) }
    for exercise in Exercise.allCases {
        let top = exercise.startPosition == .top
        // Старт сверху: пауз нет. Старт снизу: пауза 0,5 с в дальней (верхней) точке.
        let set = SyntheticSet(SyntheticSetConfig(exercise: exercise,
                                                  eccentric: Array(repeating: 2.0, count: 8),
                                                  concentric: concentric,
                                                  pauseAtFar: Array(repeating: top ? 0 : 0.5, count: 8),
                                                  pauseAtStart: Array(repeating: 0, count: 8)))
        // Старт сверху: 2,0 + подъём k. Старт снизу: 2,5 + подъём k+1.
        let trueIntervals = (0..<7).map { top ? 2.0 + concentric[$0] : 2.5 + concentric[$0 + 1] }
        let record = TempoTracker.analyze(set.samples, exercise: exercise)
        let intervals = record.tempo.intervals.map(\.duration)
        let intervalError = worstDifference(intervals, trueIntervals)
        t.check(record.reps.count == 8 && record.marks.count == 8 && record.fallbackMarkCount == 0
                && intervalError <= intervalTolerance,
                "\(exercise.displayName): интервалы \(numbersText(intervals)) с (ожидалось \(numbersText(trueIntervals)) ± \(intervalTolerance)), наибольшее отличие \(fmt(intervalError, 3)) с, запасных отметок \(record.fallbackMarkCount)")
    }
}

// MARK: - 5.9. 500 случайных подходов

private func runRandomTempoTests(_ t: TestRunner) {
    let seedsPerCase = 25
    t.section("Темп: случайные подходы (\(scenarios.count) сценариев × 4 упражнения × \(seedsPerCase) зёрен, те же, что у счётчика)")
    t.info("Интервал по отметкам должен отличаться от истинного не больше чем на 5 % своей длины:")
    t.info("это половина наименьшего порога решения (10 %).")
    var worstPeakPercent = 0.0
    var totalFallbacks = 0
    for (scenarioIndex, scenario) in scenarios.enumerated() {
        var scenarioMark = (seconds: 0.0, percent: 0.0)
        var scenarioPeak = (seconds: 0.0, percent: 0.0)
        for (exerciseIndex, exercise) in Exercise.allCases.enumerated() {
            var countErrors = 0
            var markCountErrors = 0
            var fallbacks = 0
            var lateMarks = 0
            var badIntervals = 0
            var worstPercent = 0.0
            for s in 0..<seedsPerCase {
                let seed = UInt64(1000 * scenarioIndex + 100 * exerciseIndex + s + 1)
                let set = SyntheticSet(randomConfig(scenario, exercise, seed: seed))
                let n = set.config.repCount
                let record = TempoTracker.analyze(set.samples, exercise: exercise)
                if record.reps.count != n { countErrors += 1 }
                if record.marks.count != n { markCountErrors += 1 }
                fallbacks += record.fallbackMarkCount
                lateMarks += record.lateMarkCount
                let truth = differences(trueMarks(set))
                let byMarks = differences(record.marks)
                if byMarks.count == truth.count {
                    for (measured, real) in zip(byMarks, truth) {
                        let error = abs(measured - real)
                        if error > 0.05 * real { badIntervals += 1 }
                        worstPercent = max(worstPercent, 100 * error / real)
                        scenarioMark.seconds = max(scenarioMark.seconds, error)
                        scenarioMark.percent = max(scenarioMark.percent, 100 * error / real)
                    }
                }
                let byPeaks = differences(record.reps.repTimes)
                if byPeaks.count == truth.count {
                    for (measured, real) in zip(byPeaks, truth) {
                        let error = abs(measured - real)
                        scenarioPeak.seconds = max(scenarioPeak.seconds, error)
                        scenarioPeak.percent = max(scenarioPeak.percent, 100 * error / real)
                    }
                }
            }
            totalFallbacks += fallbacks
            t.check(countErrors == 0 && markCountErrors == 0 && fallbacks == 0 && lateMarks == 0 && badIntervals == 0,
                    "«\(scenario.name)», \(exercise.displayName): счёт = n (ошибок \(countErrors)), отметок = n (ошибок \(markCountErrors)), запасных отметок \(fallbacks), поздних \(lateMarks), интервалов с ошибкой больше 5 %: \(badIntervals); наибольшая ошибка \(fmt(worstPercent, 2)) %")
        }
        worstPeakPercent = max(worstPeakPercent, scenarioPeak.percent)
        t.info("  «\(scenario.name)»: наибольшая ошибка интервала по отметкам \(fmt(scenarioMark.seconds, 2)) с (\(fmt(scenarioMark.percent, 2)) %), по пикам горбов \(fmt(scenarioPeak.seconds, 3)) с (\(fmt(scenarioPeak.percent, 3)) %)")
    }
    t.check(worstPeakPercent > 10,
            "ограничение 9 на случайных подходах: по пикам горбов (repTimes) наибольшая ошибка интервала \(fmt(worstPeakPercent, 3)) % (> 10 %), поэтому темп считается по отметкам; запасных отметок всего \(totalFallbacks)")
}

// MARK: - 5.10. Конец записи, поток и сброс

private func runTempoStreamTests(_ t: TestRunner) {
    t.section("Темп: запись оборвалась на последнем опускании")
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        let full = SyntheticSet(SyntheticSetConfig(exercise: exercise, reps: 8, eccentric: 1.5, concentric: 1.5))
        // Через 0,3 с после начала возврата последнего повторения: у старта снизу разгон
        // последнего опускания ещё идёт, события returning уже не будет.
        let cutTime = full.reps[7].returnStart + 0.3
        let cutSamples = Array(zip(full.samples, full.setTimes).filter { $0.1 <= cutTime }.map(\.0))
        let cut = TempoTracker.analyze(cutSamples, exercise: exercise)
        let whole = TempoTracker.analyze(full.samples, exercise: exercise)
        // Счёт внутри разбора темпа тот же, что у самого счётчика, включая горб, который
        // закрывает finish() (у старта снизу здесь это горб последнего повторения).
        let counted = RepCounter.analyze(cutSamples, exercise: exercise)
        let closedByFinish = counted.humps.last?.endTime == cutSamples.last?.time
        t.check(cut.reps == counted && whole.reps == RepCounter.analyze(full.samples, exercise: exercise)
                && (exercise.startPosition == .top || closedByFinish),
                "\(name): счёт и горбы в разборе темпа точно те же, что у RepCounter.analyze (горбов \(cut.reps.humps.count)\(closedByFinish ? ", последний закрыт finish()" : ""))")
        if exercise.startPosition == .bottom {
            t.check(cut.reps.count == 8 && cut.marks.count == 8 && cut.fallbackMarkCount == 1
                    && cut.marks.last == cutSamples.last?.time
                    && Array(cut.marks.prefix(7)) == Array(whole.marks.prefix(7)),
                    "\(name): повторений \(cut.reps.count), отметок \(cut.marks.count) (ожидалось 8 и 8), запасных \(cut.fallbackMarkCount) (ожидалась 1), последняя отметка \(fmt(cut.marks.last ?? .nan)) с = последний замер \(fmt(cutSamples.last?.time ?? .nan)) с, первые 7 как в полной записи")
        } else {
            t.check(cut.reps.count == 8 && cut.fallbackMarkCount == 0 && cut.marks == whole.marks
                    && whole.marks.count == 8,
                    "\(name): опускание последнего повторения уже позади: повторений \(cut.reps.count), запасных отметок \(cut.fallbackMarkCount) (ожидалось 0), все 8 отметок те же, что в полной записи")
        }
    }

    t.section("Темп: запись оборвалась в паузе наверху после резкого подъёма (становая, жим стоя)")
    t.info("5 × (подъём 0,6 с, пауза наверху 1,5 с, опускание 2,0 с), обрыв через 1,2 с после конца 5-го подъёма.")
    for exercise in Exercise.allCases where exercise.startPosition == .bottom {
        let name = exercise.displayName
        let full = SyntheticSet(SyntheticSetConfig(exercise: exercise, reps: 5, eccentric: 2.0, concentric: 0.6,
                                                  pauseAtFar: 1.5, pauseAtStart: 0))
        let cutTime = full.reps[4].farArrival + 1.2
        let cutSamples = Array(zip(full.samples, full.setTimes).filter { $0.1 <= cutTime }.map(\.0))
        let cut = TempoTracker.analyze(cutSamples, exercise: exercise)
        let whole = TempoTracker.analyze(full.samples, exercise: exercise)
        // В полной записи ложное событие от эха заменяется настоящим (последнее побеждает).
        let wholeOffset = (whole.marks.last ?? .nan) - full.reps[4].returnMid
        t.check(whole.marks.count == 5 && whole.hasOnlyRegularMarks && wholeOffset >= 0.13 && wholeOffset <= 0.20,
                "\(name): полная запись: последняя отметка \(fmt(whole.marks.last ?? .nan)) с, позже истинной середины опускания \(fmt(full.reps[4].returnMid)) с на \(fmt(wholeOffset, 3)) с (ожидалось 0,13…0,20: задержка фильтра)")
        t.check(cut.reps.count == 5 && cut.marks.count == 5
                && Array(cut.marks.prefix(4)) == Array(whole.marks.prefix(4)),
                "\(name): обрезанная запись: повторений \(cut.reps.count), отметок \(cut.marks.count) (ожидалось 5 и 5), первые 4 отметки как в полной записи")
        t.info("\(name): ограничение: последняя отметка обрезанной записи \(fmt(cut.marks.last ?? .nan)) с стоит в паузе наверху (подъём кончился в \(fmt(full.reps[4].farArrival)) с, опускание началось бы в \(fmt(full.reps[4].returnStart)) с): это ложное событие от эха фильтра. Запасных отметок \(cut.fallbackMarkCount), поздних \(cut.lateMarkCount): признака ненадёжности нет.")
    }

    t.section("Темп: поток равен разбору записи, сброс, пустая запись и покой")
    for exercise in Exercise.allCases {
        let set = SyntheticSet(fatigueSet(exercise, disturbed: true))
        let record = TempoTracker.analyze(set.samples, exercise: exercise)
        var tracker = TempoTracker(exercise: exercise)
        _ = streamTempo(set.samples, exercise: exercise, tracker: &tracker)
        let first = (tracker.marks, tracker.fallbackMarkCount, tracker.analysis, tracker.countedRepCount,
                     tracker.lateMarkCount)
        tracker.reset()
        let clean = tracker.marks.isEmpty && tracker.countedRepCount == 0 && tracker.fallbackMarkCount == 0
            && tracker.lateMarkCount == 0
        _ = streamTempo(set.samples, exercise: exercise, tracker: &tracker)
        t.check(first.0 == record.marks && first.1 == record.fallbackMarkCount && first.2 == record.tempo
                && first.3 == record.reps.count && first.4 == record.lateMarkCount,
                "\(exercise.displayName): поотсчётно, как на часах: отметки, запасные отметки и темп точно те же, что у TempoTracker.analyze")
        t.check(clean && tracker.marks == record.marks && tracker.analysis == record.tempo,
                "\(exercise.displayName): после reset() отметок нет, повторный прогон даёт тот же результат")
    }
    for exercise in Exercise.allCases {
        let empty = TempoTracker.analyze([], exercise: exercise)
        var config = SyntheticSetConfig(exercise: exercise, eccentric: [], concentric: [], pauseAtFar: [], pauseAtStart: [])
        config.restBefore = 15
        config.restAfter = 15
        config.noiseSigma = 0.01
        config.seed = 77
        let rest = TempoTracker.analyze(SyntheticSet(config).samples, exercise: exercise)
        let quiet = { (record: TempoRecord) in
            record.marks.isEmpty && record.fallbackMarkCount == 0 && record.tempo.repCount == 0
                && record.tempo.intervals.isEmpty && record.tempo.referenceInterval == nil
                && record.tempo.lastSlowdown == nil && record.tempo.confirmedLevel == nil
        }
        t.check(quiet(empty) && quiet(rest) && rest.reps.count == 0,
                "\(exercise.displayName): пустая запись и 30 с покоя с шумом 0,01 g: отметок нет, итоги темпа nil")
    }
}

// MARK: - Запасные и поздние отметки на построенных вручную вызовах

private func manualHump(_ start: Double, _ end: Double, _ outcome: HumpOutcome = .counted) -> Hump {
    // Пик посередине: отметка, взятая по ошибке из пика, отличается и от начала, и от конца.
    Hump(startTime: start, peakTime: (start + end) / 2, peakValue: 0.1, endTime: end, outcome: outcome)
}

/// Состояние трекера после шага: отметки (допуск 1e-9: время события из интерполяции),
/// счётчики запасных и поздних отметок, число засчитанных горбов.
private func checkTracker(_ t: TestRunner, _ tracker: TempoTracker, marks: [Double], fallback: Int, late: Int,
                          counted: Int, _ what: String) {
    t.check(worstDifference(tracker.marks, marks) <= 1e-9 && tracker.fallbackMarkCount == fallback
            && tracker.lateMarkCount == late && tracker.countedRepCount == counted,
            "\(what): отметки [\(numbersText(tracker.marks, 2))] (ожидалось [\(numbersText(marks, 2))]), запасных \(tracker.fallbackMarkCount) (ожидалось \(fallback)), поздних \(tracker.lateMarkCount) (ожидалось \(late)), засчитано горбов \(tracker.countedRepCount) (ожидалось \(counted))")
}

private func runManualMarkTests(_ t: TestRunner) {
    t.section("Темп: запасные и поздние отметки, старт сверху (присед), вызовы построены вручную")
    t.info("Сигнал ±0,1 g (порог 0,02 g). Горб задан началом и концом, пик посередине. Наибольшая задержка подтверждения 1,5 с.")
    var top = TempoTracker(exercise: .squat)
    top.process(time: 0.8, signal: 0, closedHump: manualHump(0.5, 0.8))
    checkTracker(t, top, marks: [0.5], fallback: 1, late: 0, counted: 1,
                 "засчитанный горб 0,5…0,8 с без события: запасная отметка = начало горба")
    top.process(time: 1.0, signal: 0, closedHump: manualHump(0.9, 1.0, .notRearmed))
    checkTracker(t, top, marks: [0.5], fallback: 1, late: 0, counted: 1,
                 "незасчитанный горб: ничего не меняется")
    top.process(time: 2.0, signal: -0.1, closedHump: nil)
    top.process(time: 2.1, signal: 0.1, closedHump: nil)
    checkTracker(t, top, marks: [0.5], fallback: 1, late: 0, counted: 1,
                 "событие ухода 2,05 с (ноль между −0,1 в 2,0 с и +0,1 в 2,1 с) само отметку не ставит")
    top.process(time: 2.4, signal: 0.1, closedHump: manualHump(2.1, 2.4))
    checkTracker(t, top, marks: [0.5, 2.05], fallback: 1, late: 0, counted: 2,
                 "засчитанный горб 2,1…2,4 с после события: отметка = время события")
    top.process(time: 3.7, signal: 0.1, closedHump: manualHump(3.4, 3.7))
    checkTracker(t, top, marks: [0.5, 2.05, 3.4], fallback: 2, late: 0, counted: 3,
                 "засчитанный горб 3,4…3,7 с без нового события: старое (2,05) повторно не берётся, запасная отметка")
    // Ноль ровно в 10,5 с (отсчёт равен 0), подтверждение в 12,25 с: задержка 1,75 с.
    top.process(time: 10.0, signal: -0.1, closedHump: nil)
    top.process(time: 10.5, signal: 0, closedHump: nil)
    top.process(time: 12.25, signal: 0.1, closedHump: nil)
    top.process(time: 12.5, signal: 0.1, closedHump: manualHump(12.25, 12.5))
    checkTracker(t, top, marks: [0.5, 2.05, 3.4, 10.5], fallback: 2, late: 1, counted: 4,
                 "событие 10,5 с подтверждено в 12,25 с (через 1,75 с > 1,5 с): отметка по событию, но поздняя")
    // Задержка ровно 1,5 с (числа точные в двоичном виде): ещё не поздняя.
    top.process(time: 20.0, signal: -0.1, closedHump: nil)
    top.process(time: 20.5, signal: 0, closedHump: nil)
    top.process(time: 22.0, signal: 0.1, closedHump: nil)
    top.finish(closedHump: manualHump(22.0, 22.3))
    checkTracker(t, top, marks: [0.5, 2.05, 3.4, 10.5, 20.5], fallback: 2, late: 1, counted: 5,
                 "событие 20,5 с подтверждено в 22,0 с (ровно 1,5 с): отметка обычная; горб пришёл через finish")

    t.section("Темп: запасные и поздние отметки, старт снизу (становая), вызовы построены вручную")
    var early = TempoTracker(exercise: .deadlift)
    early.process(time: 0.5, signal: 0.1, closedHump: nil)
    early.process(time: 0.6, signal: -0.1, closedHump: nil)
    early.finish(closedHump: nil)
    checkTracker(t, early, marks: [], fallback: 0, late: 0, counted: 0,
                 "событие возврата до первого засчитанного горба и finish без горбов: отметок нет")

    var bottom = TempoTracker(exercise: .deadlift)
    bottom.process(time: 1.0, signal: 0, closedHump: manualHump(0.6, 1.0))
    checkTracker(t, bottom, marks: [], fallback: 0, late: 0, counted: 1,
                 "засчитанный горб 0,6…1,0 с: повторение открыто, отметки ещё нет")
    bottom.process(time: 1.5, signal: 0, closedHump: manualHump(1.2, 1.5, .notRearmed))
    checkTracker(t, bottom, marks: [], fallback: 0, late: 0, counted: 1,
                 "незасчитанный горб 1,2…1,5 с той же группы: отметки ещё нет")
    bottom.process(time: 4.0, signal: 0, closedHump: manualHump(3.5, 4.0))
    checkTracker(t, bottom, marks: [1.5], fallback: 1, late: 0, counted: 2,
                 "следующий засчитанный горб закрывает повторение без события: запасная отметка = конец последнего горба группы (1,5, а не 1,0)")
    bottom.process(time: 5.0, signal: 0.1, closedHump: nil)
    bottom.process(time: 5.5, signal: 0, closedHump: nil)
    bottom.process(time: 6.0, signal: -0.1, closedHump: nil)
    checkTracker(t, bottom, marks: [1.5, 5.5], fallback: 1, late: 0, counted: 2,
                 "событие возврата 5,5 с (подтверждено в 6,0 с): отметка второго повторения")
    bottom.process(time: 6.2, signal: -0.1, closedHump: manualHump(6.0, 6.2, .tooSoon))
    checkTracker(t, bottom, marks: [1.5, 5.5], fallback: 1, late: 0, counted: 2,
                 "незасчитанный горб после отметки: ничего не меняется")
    bottom.process(time: 7.0, signal: 0.1, closedHump: nil)
    bottom.process(time: 7.5, signal: 0, closedHump: nil)
    bottom.process(time: 9.5, signal: -0.1, closedHump: nil)
    checkTracker(t, bottom, marks: [1.5, 7.5], fallback: 1, late: 1, counted: 2,
                 "второе событие того же повторения 7,5 с, подтверждено в 9,5 с (через 2,0 с): отметка заменена и стала поздней")
    bottom.process(time: 10.0, signal: 0.1, closedHump: nil)
    bottom.process(time: 10.5, signal: 0, closedHump: nil)
    bottom.process(time: 11.0, signal: -0.1, closedHump: nil)
    checkTracker(t, bottom, marks: [1.5, 10.5], fallback: 1, late: 0, counted: 2,
                 "третье событие 10,5 с, подтверждено в 11,0 с: отметка заменена, поздней больше не считается")
    bottom.process(time: 12.0, signal: 0, closedHump: manualHump(11.5, 12.0))
    checkTracker(t, bottom, marks: [1.5, 10.5], fallback: 1, late: 0, counted: 3,
                 "засчитанный горб 11,5…12,0 с: у прошлого повторения отметка есть, запасная не нужна")
    // Два конца подхода из одного состояния (трекер это значение, копия независима).
    var withHump = bottom
    bottom.finish(closedHump: nil)
    checkTracker(t, bottom, marks: [1.5, 10.5, 12.0], fallback: 2, late: 0, counted: 3,
                 "finish без горба: запасная отметка третьего повторения = конец его горба")
    withHump.finish(closedHump: manualHump(13.0, 13.5))
    checkTracker(t, withHump, marks: [1.5, 10.5, 12.0, 13.5], fallback: 3, late: 0, counted: 4,
                 "finish с засчитанным горбом 13,0…13,5 с: запасные отметки третьего и четвёртого повторений")
}

// MARK: - Медленное опускание

/// Статистика по сетке подходов с одинаковыми повторениями. Истинный темп таких подходов
/// ровный по построению: все интервалы равны, разрывов и замедления нет.
private struct LoweringStats {
    var sets = 0
    /// Подходы с неверным счётом: в сравнение интервалов не идут (agrees(withActualReps:)).
    var countErrors = 0
    /// Подходы, где число отметок не равно числу засчитанных повторений (так быть не должно).
    var markCountMismatches = 0
    /// Подходы хотя бы с одной запасной или поздней отметкой.
    var flagged = 0
    var fallbacks = 0
    var lateMarks = 0
    /// Подходы с верным счётом и ошибкой интервала больше 5 % и больше 10 %.
    var over5 = 0
    var over10 = 0
    /// Из over10: без единой пометки (ошибку ничто не выдаёт).
    var hiddenOver10 = 0
    /// Подходы с верным счётом и без пометок, где какой-то интервал получил разрыв или
    /// уровень выше «ровно», и где итоговый уровень выше «ровно».
    var hiddenWrongInterval = 0
    var hiddenWrongLevel = 0
    var worst = 0.0
    var worstRegular = 0.0
    /// Отметки (не запасные) в подходах с верным счётом. Верная: ближе 0,5 с к истинной
    /// середине опускания с поправкой на задержку фильтра. Ложная: дальше 1 с.
    var trueMarkCount = 0
    var falseMarkCount = 0
    var unclearMarkCount = 0
    /// Задержка подтверждения (от пересечения нуля до ухода сигнала за порог), с.
    var trueMaxDelay = 0.0
    /// Сколько верных отметок подтверждено позже порога поздней отметки.
    var trueLateCount = 0
    var falseMinDelay = Double.infinity
    var falseMaxDelay = 0.0

    mutating func merge(_ other: LoweringStats) {
        sets += other.sets
        countErrors += other.countErrors
        markCountMismatches += other.markCountMismatches
        flagged += other.flagged
        fallbacks += other.fallbacks
        lateMarks += other.lateMarks
        over5 += other.over5
        over10 += other.over10
        hiddenOver10 += other.hiddenOver10
        hiddenWrongInterval += other.hiddenWrongInterval
        hiddenWrongLevel += other.hiddenWrongLevel
        worst = max(worst, other.worst)
        worstRegular = max(worstRegular, other.worstRegular)
        trueMarkCount += other.trueMarkCount
        falseMarkCount += other.falseMarkCount
        unclearMarkCount += other.unclearMarkCount
        trueMaxDelay = max(trueMaxDelay, other.trueMaxDelay)
        trueLateCount += other.trueLateCount
        falseMinDelay = min(falseMinDelay, other.falseMinDelay)
        falseMaxDelay = max(falseMaxDelay, other.falseMaxDelay)
    }

    var delayText: String {
        let falseText = falseMarkCount == 0
            ? "ложных отметок нет"
            : "ложных отметок \(falseMarkCount), задержка подтверждения от \(fmt(falseMinDelay, 3)) до \(fmt(falseMaxDelay, 3)) с"
        return "верных отметок \(trueMarkCount), задержка подтверждения до \(fmt(trueMaxDelay, 3)) с, из них позже порога \(trueLateCount); \(falseText); между верной и ложной (0,5–1 с от истинной) \(unclearMarkCount)"
    }
}

/// Номинальная задержка фильтра, с (docs/defense/butterworth-filter.md: 0,150–0,181 с):
/// на столько отметка позже истинной середины опускания.
private let nominalFilterDelay = 0.16

/// Разбор подхода одним проходом, как на часах (образец вызова из постановки), и заодно
/// задержки подтверждения событий опускания: время пересечения нуля → через сколько секунд
/// сигнал ушёл за порог. Задержки считает отдельный трекер пиков на том же сигнале:
/// TempoTracker их наружу не отдаёт. Что поток равен TempoTracker.analyze, проверено выше.
private func streamWithDelays(_ samples: [MotionSample], exercise: Exercise)
    -> (count: Int, tempo: TempoTracker, delays: [Double: Double])
{
    var counter = RepCounter(exercise: exercise)
    var tempo = TempoTracker(exercise: exercise)
    var peaks = SpeedPeakTracker()
    var delays: [Double: Double] = [:]
    let top = exercise.startPosition == .top
    for sample in samples {
        let hump = counter.process(sample)
        guard let point = counter.lastSignal else { continue }
        tempo.process(time: point.time, signal: point.value, closedHump: hump)
        guard let event = peaks.process(time: point.time, value: point.value) else { continue }
        switch event {
        case let .departure(time): if top { delays[time] = point.time - time }
        case let .returning(time): if !top { delays[time] = point.time - time }
        }
    }
    tempo.finish(closedHump: counter.finish())
    return (counter.count, tempo, delays)
}

/// Прогоняет сетку подходов (6 одинаковых повторений, шум 0,01 g) и собирает статистику.
private func loweringStats(exercise: Exercise, eccentric: Double, concentric: Double,
                           startPauses: [Double], farPauses: [Double], seeds: Int) -> LoweringStats {
    var stats = LoweringStats()
    for startPause in startPauses {
        for farPause in farPauses {
            for seed in 1...seeds {
                var config = SyntheticSetConfig(exercise: exercise, reps: 6, eccentric: eccentric,
                                                concentric: concentric, pauseAtFar: farPause,
                                                pauseAtStart: startPause)
                config.noiseSigma = 0.01
                config.seed = UInt64(seed)
                let set = SyntheticSet(config)
                let (count, tempo, delays) = streamWithDelays(set.samples, exercise: exercise)
                let analysis = tempo.analysis
                let regular = tempo.fallbackMarkCount == 0 && tempo.lateMarkCount == 0
                stats.sets += 1
                stats.fallbacks += tempo.fallbackMarkCount
                stats.lateMarks += tempo.lateMarkCount
                if !regular { stats.flagged += 1 }
                if tempo.marks.count != count { stats.markCountMismatches += 1 }
                // Неверный счёт: темп такого подхода и так помечается (agrees(withActualReps:)).
                guard count == 6, tempo.marks.count == 6 else {
                    stats.countErrors += 1
                    continue
                }
                let truth = trueMarks(set)
                var setWorst = 0.0
                var setWorstShare = 0.0
                for (measured, real) in zip(differences(tempo.marks), differences(truth)) {
                    setWorst = max(setWorst, abs(measured - real))
                    setWorstShare = max(setWorstShare, abs(measured - real) / real)
                }
                stats.worst = max(stats.worst, setWorst)
                if setWorstShare > 0.05 { stats.over5 += 1 }
                if setWorstShare > 0.10 {
                    stats.over10 += 1
                    if regular { stats.hiddenOver10 += 1 }
                }
                if regular {
                    stats.worstRegular = max(stats.worstRegular, setWorst)
                    if analysis.intervals.contains(where: { $0.isGap || $0.level != .steady }) {
                        stats.hiddenWrongInterval += 1
                    }
                    if analysis.confirmedLevel != .steady { stats.hiddenWrongLevel += 1 }
                }
                // Задержки подтверждения. У запасной отметки события нет: её здесь не будет.
                for (mark, real) in zip(tempo.marks, truth) {
                    guard let delay = delays[mark] else { continue }
                    let offset = abs(mark - real - nominalFilterDelay)
                    if offset <= 0.5 {
                        stats.trueMarkCount += 1
                        stats.trueMaxDelay = max(stats.trueMaxDelay, delay)
                        if delay > TempoParameters.default.maxConfirmationDelay { stats.trueLateCount += 1 }
                    } else if offset > 1.0 {
                        stats.falseMarkCount += 1
                        stats.falseMinDelay = min(stats.falseMinDelay, delay)
                        stats.falseMaxDelay = max(stats.falseMaxDelay, delay)
                    } else {
                        stats.unclearMarkCount += 1
                    }
                }
            }
        }
    }
    return stats
}

private func runSlowLoweringTests(_ t: TestRunner) {
    let seeds = 20
    t.section("Темп: медленное опускание 3,0 / 3,5 / 4,0 с при плавном подъёме 1,5 с (6 повторений, шум 0,01 g, пауза у старта 0 и 1 с, по \(seeds) зёрен)")
    t.info("Пиковое ускорение опускания 2πD/(T²·g0): при ходе 0,4–0,55 м и T = 3,0 с это 0,028–0,039 g, при 3,5 с")
    t.info("0,021–0,029 g, при 4,0 с 0,016–0,022 g: вокруг порога 0,02 g. Если разгон опускания до порога не дошёл,")
    t.info("трекер берёт пересечение нуля до опускания (в паузе или на шуме), а подтверждает его следующая фаза:")
    t.info("событие есть, запасной отметки нет, время неверное. Такие отметки ловит счётчик поздних (lateMarkCount).")
    t.info("Проверяется: 3,0 с считается точно (ошибка интервала до 5 %); при 3,5 и 4,0 с подход с верным счётом")
    t.info("и ошибкой интервала больше 10 % (наименьший порог решения) помечен запасной или поздней отметкой.")
    t.info("Проверка ставится только там, где такие подходы есть; где сравнивать нечего, строка печатается без проверки.")
    t.info("Шум сам сдвигает ноль медленного опускания до 3σ/наклон = 0,0054/0,031 = 0,17 с (T = 4 с): в интервале")
    t.info("до 0,34 + 0,04 = 0,38 с, это меньше 10 % интервала (0,55 с), поэтому порог пометки именно 10 %.")
    t.info("Это верно только при плавном подъёме: резкий подъём разобран в следующем разделе.")
    var total = LoweringStats()
    var delayLines: [String] = []
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        for eccentric in [3.0, 3.5, 4.0] {
            let s = loweringStats(exercise: exercise, eccentric: eccentric, concentric: 1.5,
                                  startPauses: [0, 1], farPauses: [0], seeds: seeds)
            total.merge(s)
            delayLines.append("\(name), опускание \(String(format: "%.1f", eccentric)) с: \(s.delayText)")
            let stats = "подходов \(s.sets), неверный счёт \(s.countErrors), с ошибкой интервала больше 10 %: \(s.over10), запасных отметок \(s.fallbacks), поздних \(s.lateMarks), помечено подходов \(s.flagged), наибольшая ошибка интервала \(fmt(s.worst, 3)) с"
            let label = "\(name), опускание \(String(format: "%.1f", eccentric)) с"
            if eccentric == 3.0 {
                t.check(s.countErrors == 0 && s.flagged == 0 && s.over5 == 0,
                        "\(label): счёт верный, запасных и поздних отметок нет, интервалов с ошибкой больше 5 % нет (подходов \(s.over5)); \(stats)")
            } else if s.over10 > 0 {
                t.check(s.hiddenOver10 == 0,
                        "\(label): подходов с ошибкой больше 10 % без пометки \(s.hiddenOver10) (ожидалось 0); \(stats); в подходах без пометок ошибка до \(fmt(s.worstRegular, 3)) с")
            } else {
                t.info("\(label): проверять нечего, подходов с верным счётом и ошибкой больше 10 % нет; \(stats); в подходах без пометок ошибка до \(fmt(s.worstRegular, 3)) с")
            }
        }
    }
    t.info("Задержка подтверждения (от пересечения нуля до ухода сигнала за порог), порог поздней отметки \(TempoParameters.default.maxConfirmationDelay) с.")
    t.info("Верная отметка: ближе 0,5 с к истинной середине опускания (с поправкой на задержку фильтра 0,16 с), ложная: дальше 1 с.")
    for line in delayLines { t.info("  \(line)") }
    t.info("  По всей сетке: \(total.delayText).")
    t.check(total.markCountMismatches == 0,
            "число отметок равно числу засчитанных повторений во всех \(total.sets) подходах (не совпало в \(total.markCountMismatches))")
}

// MARK: - Резкий подъём и медленное опускание

private func runSharpLiftSlowLoweringTests(_ t: TestRunner) {
    // 10 зёрен, а не 20, как в прошлом разделе: строк здесь 64, и время самотеста
    // определяет построение подходов.
    let seeds = 10
    t.section("Темп, ограничение: резкий подъём 0,5 / 0,6 / 0,8 с и медленное опускание 3,0…4,0 с (6 повторений, шум 0,01 g, паузы у старта и в дальней точке 0 / 0,5 / 1 с, по \(seeds) зёрен: \(9 * seeds) подходов на строку)")
    t.info("Ограничение, а не защита. Торможение резкого подъёма это сильный лепесток (при 0,5 с около 1 g), фильтр")
    t.info("после него даёт обратный выброс («эхо», до 4,34 %) выше порога 0,02 g. Эхо сразу подтверждает пересечение")
    t.info("нуля в конце подъёма: ложное событие с быстрым подтверждением, поздней отметкой оно не считается.")
    t.info("Настоящее событие опускания не приходит: разгон опускания (около 0,03 g) выше порога 0,02 g, но ниже")
    t.info("25 % огибающей лепестка разгона подъёма, которая за секунду-полторы ещё не забылась, и трекер не взводится.")
    t.info("Правило «последнее событие побеждает» не помогает (второго события нет), запасной отметки тоже нет.")

    // Пример с известным ответом: шесть одинаковых повторений, истинные интервалы равны.
    var example = SyntheticSetConfig(exercise: .squat, reps: 6, eccentric: 3.2, concentric: 0.5,
                                     pauseAtFar: 0, pauseAtStart: 0.5)
    example.noiseSigma = 0.01
    example.seed = 1
    let exampleSet = SyntheticSet(example)
    let record = TempoTracker.analyze(exampleSet.samples, exercise: .squat)
    let truth = trueMarks(exampleSet)
    if record.marks.count == 6 {
        // Сдвиг отметки от истинной середины опускания с поправкой на задержку фильтра.
        let shifts = zip(record.marks, truth).map { $0 - $1 - nominalFilterDelay }
        // Ложная отметка: раньше истинной больше чем на 1 с. Она стоит после конца прошлого
        // подъёма (эхо идёт за торможением) и до начала своего опускания.
        let early = shifts.indices.filter { shifts[$0] < -1 }
        let afterLift = early.allSatisfy { i in
            guard i > 0 else { return false }
            // Начало своего опускания: за половину опускания до его середины. Отметка идёт
            // во времени после фильтра, поэтому граница сдвинута на его задержку.
            let loweringStart = exampleSet.reps[i].departureMid - 3.2 / 2
            return record.marks[i] > exampleSet.reps[i - 1].startArrival
                && record.marks[i] < loweringStart + nominalFilterDelay
        }
        t.check(record.reps.count == 6 && record.hasOnlyRegularMarks && record.tempo.agrees(withActualReps: 6)
                && !early.isEmpty && afterLift,
                "присед, опускание 3,2 с, подъём 0,5 с, пауза наверху 0,5 с, зерно 1: ограничение воспроизводится: счёт \(record.reps.count) (верный), запасных отметок \(record.fallbackMarkCount), поздних \(record.lateMarkCount), а отметок раньше истинной больше чем на 1 с: \(early.count) (ожидалась хотя бы одна, все между концом прошлого подъёма и началом своего опускания)")
        t.info("  сдвиг отметок от истинных: \(numbersText(shifts, 2)) с; интервалы \(numbersText(record.tempo.intervals.map(\.duration), 2)) с при истинных \(numbersText(differences(truth), 2)); S = \(numbersText(record.tempo.intervals.map { $0.slowdown ?? .nan }, 2)); разрывов \(record.tempo.gapCount), итоговый уровень «\(levelText(record.tempo.confirmedLevel))» (истинный «ровно»)")
        let delays = streamWithDelays(exampleSet.samples, exercise: .squat).delays
        let earlyDelays = early.compactMap { delays[record.marks[$0]] }
        t.info("  ложные отметки стоят через \(numbersText(early.map { record.marks[$0] - exampleSet.reps[$0 - 1].startArrival }, 2)) с после конца прошлого подъёма, подтверждены через \(numbersText(earlyDelays, 2)) с (порог поздней отметки \(TempoParameters.default.maxConfirmationDelay) с)")
    } else {
        t.check(false, "присед, опускание 3,2 с, подъём 0,5 с: отметок \(record.marks.count) (ожидалось 6)")
    }

    // Статистика по сетке. Подъём 1,2 с добавлен для сравнения: граница, где ограничение пропадает.
    var total = LoweringStats()
    var hiddenAtSharpest: [String] = []
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        for concentric in [0.5, 0.6, 0.8, 1.2] {
            for eccentric in [3.0, 3.2, 3.5, 4.0] {
                let s = loweringStats(exercise: exercise, eccentric: eccentric, concentric: concentric,
                                      startPauses: [0, 0.5, 1], farPauses: [0, 0.5, 1], seeds: seeds)
                total.merge(s)
                t.info("\(name), подъём \(String(format: "%.1f", concentric)) с, опускание \(String(format: "%.1f", eccentric)) с: неверный счёт \(s.countErrors) из \(s.sets); верный счёт и ошибка интервала больше 10 %: \(s.over10), из них без пометки \(s.hiddenOver10); помечено подходов \(s.flagged); без пометок ложный разрыв или замедление интервала в \(s.hiddenWrongInterval), итог выше «ровно» в \(s.hiddenWrongLevel); ошибка в подходах без пометок до \(fmt(s.worstRegular, 3)) с")
                if concentric == 0.5 && eccentric == 3.2 {
                    hiddenAtSharpest.append("\(name) \(s.hiddenOver10)")
                    t.check(s.hiddenOver10 > 0,
                            "\(name), подъём 0,5 с, опускание 3,2 с: ограничение воспроизводится на сетке: подходов с верным счётом, ошибкой интервала больше 10 % и без пометки \(s.hiddenOver10) из \(s.sets) (ожидалось больше 0)")
                }
            }
        }
    }
    t.info("Задержка подтверждения по всей сетке: \(total.delayText).")
    t.check(total.markCountMismatches == 0,
            "число отметок равно числу засчитанных повторений во всех \(total.sets) подходах (не совпало в \(total.markCountMismatches))")
}

// MARK: - Разрыв в замерах

private func runSampleGapTests(_ t: TestRunner) {
    t.section("Темп: разрыв в замерах 1,2 с около середины 4-го опускания (6 × (1,5 + 1,5 с), без шума)")
    t.info("Ограничение, а не защита. Фильтр счётчика после разрыва продолжает со старого состояния, поэтому ноль")
    t.info("сигнала приходит уже после разрыва. Проверяется, что портится только одна отметка: она лежит от начала")
    t.info("разрыва до его конца + 0,2 с (задержка фильтра), остальные отметки те же (допуск \(intervalTolerance) с).")
    for exercise in Exercise.allCases {
        let name = exercise.displayName
        let set = SyntheticSet(SyntheticSetConfig(exercise: exercise, reps: 6, eccentric: 1.5, concentric: 1.5))
        let whole = TempoTracker.analyze(set.samples, exercise: exercise)
        let middle = trueMarks(set)[3]
        for (from, to) in [(-0.6, 0.6), (0.1, 1.3)] {
            let (gapStart, gapEnd) = (middle + from, middle + to)
            let samples = Array(zip(set.samples, set.setTimes)
                .filter { !($0.1 > gapStart && $0.1 < gapEnd) }.map(\.0))
            let record = TempoTracker.analyze(samples, exercise: exercise)
            guard record.marks.count == 6, whole.marks.count == 6 else {
                t.check(false, "\(name): отметок \(record.marks.count) и \(whole.marks.count) (ожидалось 6 и 6)")
                continue
            }
            var others = 0.0
            for i in 0..<6 where i != 3 {
                others = max(others, abs(record.marks[i] - whole.marks[i]))
            }
            let shift = record.marks[3] - whole.marks[3]
            t.check(record.reps.count == 6 && others <= intervalTolerance
                    && record.marks[3] > gapStart && record.marks[3] <= gapEnd + 0.2,
                    "\(name), разрыв от \(fmt(from, 2)) до +\(fmt(to, 2)) с вокруг середины опускания: 4-я отметка \(fmt(record.marks[3], 4)) с лежит в (\(fmt(gapStart, 4)); \(fmt(gapEnd + 0.2, 4))], остальные сдвинулись не больше чем на \(fmt(others, 2)) с")
            t.info("  4-я отметка позже на \(fmt(shift, 3)) с; интервалы \(numbersText(record.tempo.intervals.map(\.duration), 2)) с вместо 3,00; S = \(numbersText(record.tempo.intervals.map { $0.slowdown ?? .nan }, 2)); запасных отметок \(record.fallbackMarkCount), поздних \(record.lateMarkCount): признака нет")
        }
    }
}
