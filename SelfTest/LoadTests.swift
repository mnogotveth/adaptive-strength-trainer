import Foundation

// Проверки корректировки веса.
// Все ожидаемые ответы посчитаны вручную по формулам постановки, ход расчёта в комментариях.
// Допуск веса 1e-9 кг: ответ лежит на сетке, шум Double порядка 1e-13.

private let std = LoadParameters.standard
private let weightTolerance = 1e-9

private func mark(_ m: ReserveMark) -> String {
    switch m {
    case .zero: "«0»"
    case .oneOrTwo: "«1-2»"
    case .threeOrMore: "«3+»"
    }
}

/// Подход в записи постановки: вес, сделано/задано, отметка (цель по умолчанию «1-2»).
private func made(_ weight: Double, _ actual: Int, _ target: Int, _ reserve: ReserveMark,
                  goal: ReserveMark = .oneOrTwo) -> LoadSetResult {
    LoadSetResult(weight: weight, targetReps: target, actualReps: actual,
                  reserve: reserve, targetReserve: goal)
}

private func name(_ s: LoadSetResult) -> String {
    let goal = s.targetReserve == .oneOrTwo ? "" : ", цель \(mark(s.targetReserve))"
    return "\(fmt(s.weight, 6)), \(s.actualReps)/\(s.targetReps), \(mark(s.reserve))\(goal)"
}

/// Проверяет совет: вес (planWeight), цель повторений, действие, причину.
private func expect(_ t: TestRunner, _ advice: LoadAdvice?, _ label: String,
                    weight: Double, reps: Int, _ action: LoadAction, _ reason: LoadReason) {
    guard let advice else {
        t.check(false, "\(label): совет есть")
        return
    }
    t.checkClose(advice.planWeight, weight, tolerance: weightTolerance, "\(label): вес")
    t.check(advice.repTarget == reps && advice.action == action && advice.reason == reason,
            "\(label): цель \(advice.repTarget), \(advice.action.rawValue), \(advice.reason.rawValue)"
                + " (ожидалось \(reps), \(action.rawValue), \(reason.rawValue))")
}

private func expectNextSet(_ t: TestRunner, _ s: LoadSetResult, _ p: LoadParameters = std,
                           note: String = "",
                           weight: Double, reps: Int, _ action: LoadAction, _ reason: LoadReason) {
    expect(t, LoadAdjuster.nextSet(after: s, parameters: p), "подход \(name(s))\(note)",
           weight: weight, reps: reps, action, reason)
}

private func expectWorkout(_ t: TestRunner, _ s: LoadSetResult, _ p: LoadParameters = std,
                           note: String = "",
                           weight: Double, reps: Int, _ action: LoadAction, _ reason: LoadReason) {
    expect(t, LoadAdjuster.nextWorkout(sets: [s], parameters: p), "тренировка [\(name(s))]\(note)",
           weight: weight, reps: reps, action, reason)
}

func runLoadTests(_ t: TestRunner) {
    deviationTests(t)
    nextSetTests(t)
    smallWeightTests(t)
    lowerBoundTests(t)
    offGridAndNoiseTests(t)
    parameterTests(t)
    nextWorkoutTests(t)
    invalidInputTests(t)
    propertyTests(t)
    textTests(t)
    unclearMarkTests(t)
}

/// Недоделано, а отмечено «3+» (или любая отметка, по которой вышло бы «легко»).
private func unclearMarkTests(_ t: TestRunner) {
    t.section("Вес: повторения недоделаны, а запас «3+»")
    expectNextSet(t, made(100, 6, 8, .threeOrMore), weight: 100, reps: 8, .keep, .unclear)
    // Цель «0»: мог 6 + 3 = 9 при заданных 8, раньше вес рос до 105.
    expectNextSet(t, made(100, 6, 8, .threeOrMore, goal: .zero), weight: 100, reps: 8, .keep, .unclear)
    expectWorkout(t, made(100, 6, 8, .threeOrMore, goal: .zero), weight: 100, reps: 8, .keep, .unclear)
    expectNextSet(t, made(100, 8, 8, .threeOrMore), weight: 105, reps: 8, .raiseWeight, .easier)
    // Запас «1-2» при недоделанном подходе ничему не противоречит: правило прежнее.
    expectNextSet(t, made(100, 7, 8, .oneOrTwo), weight: 100, reps: 8, .keep, .onTarget)
    var raised = 0
    for target in 1...15 {
        for actual in 0..<target {
            for reserve in ReserveMark.allCases {
                for goal in ReserveMark.allCases
                where LoadAdjuster.repDeviation(made(100, actual, target, reserve, goal: goal)) > 0 { raised += 1 }
            }
        }
    }
    t.check(raised == 0, "любая отметка и любая цель при недоделанных повторениях: «легко» \(raised) раз (ожидалось 0)")
    let advice = LoadAdjuster.nextSet(after: made(100, 6, 8, .threeOrMore))
    t.check(advice?.text == "Недоделано повторений: 2, а запас 3+. Проверьте отметку. Вес тот же: 100 кг."
                && advice?.shortText(offeredWeight: 100, isHeldByReadiness: false) == "Недоделано 2 при запасе 3+",
            "тексты: «\(advice?.text ?? "нет")», не «запас в цели»")
}

// MARK: 5.1

private func deviationTests(_ t: TestRunner) {
    t.section("Вес: отклонение e в повторениях")
    t.check(ReserveMark.allCases.map(\.minReps) == [0, 1, 3]
                && ReserveMark.allCases.map(\.maxReps) == [0, 2, nil],
            "отметки это диапазоны 0…0, 1…2, 3…∞")

    // Задано 5, сделано 5. Строка цель, столбец отметка.
    // Цель «0»: должен мочь 5…5; «1-2»: 6…7; «3+»: 8…
    // Отметка «0»: мог 5…5; «1-2»: 6…7; «3+»: 8…
    let table: [(ReserveMark, [Int])] = [
        (.zero, [0, 1, 3]),          // 5−5; 6−5; 8−5
        (.oneOrTwo, [-1, 0, 1]),     // 5−6; пересекаются; 8−7
        (.threeOrMore, [-3, -1, 0]), // 5−8; 7−8; пересекаются
    ]
    for (goal, row) in table {
        for (reserve, expected) in zip(ReserveMark.allCases, row) {
            let e = LoadAdjuster.repDeviation(made(100, 5, 5, reserve, goal: goal))
            t.check(e == expected, "5/5, цель \(mark(goal)), отметка \(mark(reserve)): e = \(e) (ожидалось \(expected))")
        }
    }

    // Цель «1-2», задано 5: должен мочь 6…7.
    let cases: [(Int, ReserveMark, Int, String)] = [
        (4, .zero, -2, "4−6, пример Helms 2018: −8 %"),
        (3, .zero, -3, "3−6"),
        (0, .zero, -6, "0−6"),
        (4, .oneOrTwo, 0, "5…6 против 6…7"),
        (3, .oneOrTwo, -1, "5−6"),
        (4, .threeOrMore, 0, "7… против 6…7"),
        (6, .oneOrTwo, 0, "7…8 против 6…7"),
        (7, .oneOrTwo, 1, "8−7"),
        (6, .threeOrMore, 2, "9−7"),
        (12, .threeOrMore, 8, "15−7"),
    ]
    for (actual, reserve, expected, why) in cases {
        let e = LoadAdjuster.repDeviation(made(100, actual, 5, reserve))
        t.check(e == expected, "\(actual)/5, \(mark(reserve)): e = \(e) (ожидалось \(expected): \(why))")
    }
}

// MARK: 5.2

private func nextSetTests(_ t: TestRunner) {
    t.section("Вес: следующий подход, основные случаи")
    // W* = W0 · (1 + 0,04 · e); x = (W* − 20) / 2,5.
    expectNextSet(t, made(100, 5, 5, .threeOrMore), weight: 105, reps: 5, .raiseWeight, .easier)   // 104, x 33,6 → 34
    expectNextSet(t, made(100, 5, 5, .zero), weight: 95, reps: 5, .lowerWeight, .harder)           // 96, x 30,4 → 30
    expectNextSet(t, made(100, 5, 5, .oneOrTwo), weight: 100, reps: 5, .keep, .onTarget)
    expectNextSet(t, made(100, 4, 5, .zero), weight: 90, reps: 5, .lowerWeight, .missedReps)       // 92, вниз: x 28,8 → 28
    expectNextSet(t, made(50, 3, 5, .zero), weight: 42.5, reps: 5, .lowerWeight, .missedReps)      // −12 %: 44, вниз x 9,6 → 9
    expectNextSet(t, made(50, 5, 5, .zero, goal: .threeOrMore),
                  weight: 45, reps: 5, .lowerWeight, .harder)                                      // те же 44, ближайшая x 9,6 → 10
    expectNextSet(t, made(60, 5, 5, .zero), weight: 57.5, reps: 5, .lowerWeight, .harder)          // 57,6
    expectNextSet(t, made(60, 5, 5, .threeOrMore), weight: 62.5, reps: 5, .raiseWeight, .easier)   // 62,4
    expectNextSet(t, made(62.5, 5, 5, .zero), weight: 60, reps: 5, .lowerWeight, .harder)          // 60 ровно
    expectNextSet(t, made(100, 6, 5, .threeOrMore), weight: 107.5, reps: 5, .raiseWeight, .easier) // e +2: 108, x 35,2 → 35
    expectNextSet(t, made(100, 7, 5, .oneOrTwo), weight: 105, reps: 5, .raiseWeight, .easier)      // e +1: 104

    if let a = LoadAdjuster.nextSet(after: made(100, 5, 5, .threeOrMore)) {
        t.checkClose(a.baseWeight, 100, tolerance: weightTolerance, "100, 5/5, «3+»: baseWeight")
        t.checkClose(a.weight, 105, tolerance: weightTolerance, "100, 5/5, «3+»: weight равен planWeight")
        t.check(a.repDeviation == 1 && a.missedReps == 0 && a.setIndex == nil,
                "100, 5/5, «3+»: e = 1, недоделано 0, setIndex nil")
        // 0,04 · 1: одно умножение, шум не больше 1e-17.
        t.checkClose(a.relativeChange, 0.04, tolerance: 1e-12, "100, 5/5, «3+»: доля Δ")
    } else {
        t.check(false, "100, 5/5, «3+»: совет есть")
    }
    if let a = LoadAdjuster.nextSet(after: made(100, 5, 5, .oneOrTwo)) {
        t.check(a.relativeChange == 0 && a.relativeChange.sign == .plus, "100, 5/5, «1-2»: Δ ровно 0 (не −0)")
    } else {
        t.check(false, "100, 5/5, «1-2»: совет есть")
    }
    if let a = LoadAdjuster.nextSet(after: made(100, 4, 5, .zero)) {
        t.check(a.missedReps == 1 && a.repDeviation == -2, "100, 4/5, «0»: недоделано 1, e = −2")
        t.checkClose(a.relativeChange, -0.08, tolerance: 1e-12, "100, 4/5, «0»: Δ = −8 % (пример Helms 2018)")
    } else {
        t.check(false, "100, 4/5, «0»: совет есть")
    }
}

// MARK: 5.3

private func smallWeightTests(_ t: TestRunner) {
    t.section("Вес: малые веса, половина ступени, предел повышения")
    expectNextSet(t, made(30, 5, 5, .zero), weight: 30, reps: 4, .lowerReps, .harder)              // 28,8: 1,2 < 1,25
    expectNextSet(t, made(32.5, 5, 5, .zero), weight: 30, reps: 5, .lowerWeight, .harder)          // 31,2: 1,3 > 1,25
    expectNextSet(t, made(30, 5, 5, .threeOrMore), weight: 30, reps: 6, .raiseReps, .easier)       // 31,2
    expectNextSet(t, made(32.5, 5, 5, .threeOrMore), weight: 35, reps: 5, .raiseWeight, .easier)   // 33,8
    expectNextSet(t, made(30, 3, 5, .zero), weight: 25, reps: 5, .lowerWeight, .missedReps)        // 26,4, вниз
    expectNextSet(t, made(22.5, 5, 5, .threeOrMore), weight: 22.5, reps: 6, .raiseReps, .easier)   // 23,4
    // e = +8, Δ = 0,10 (предел): 24,75; ближайшая 25 это +11,1 % > 10 %, на ступень ниже.
    expectNextSet(t, made(22.5, 12, 5, .threeOrMore), weight: 22.5, reps: 6, .raiseReps, .easier)
    // Ровно +10 % разрешено (в Double 27,500000000000004).
    expectNextSet(t, made(25, 12, 5, .threeOrMore), weight: 27.5, reps: 5, .raiseWeight, .easier)
    expectNextSet(t, made(100, 12, 5, .threeOrMore), weight: 110, reps: 5, .raiseWeight, .easier)  // без предела +32 %
    expectNextSet(t, made(100, 7, 5, .threeOrMore), weight: 110, reps: 5, .raiseWeight, .easier)   // e +3: 12 % → 10 %
    if let a = LoadAdjuster.nextSet(after: made(100, 12, 5, .threeOrMore)) {
        t.checkClose(a.relativeChange, 0.10, tolerance: 1e-12, "100, 12/5, «3+»: Δ срезана до 10 %")
    } else {
        t.check(false, "100, 12/5, «3+»: совет есть")
    }

    // Ровно половина ступени: 2,5 % от 50 кг это 1,25 кг.
    var half = std
    half.percentPerRep = 0.025
    expectNextSet(t, made(50, 5, 5, .zero), half, note: " при 2,5 % на повторение",
                  weight: 47.5, reps: 5, .lowerWeight, .harder)   // 48,75: равенство, вниз
    expectNextSet(t, made(50, 5, 5, .threeOrMore), half, note: " при 2,5 % на повторение",
                  weight: 50, reps: 6, .raiseReps, .easier)       // 51,25: равенство, вес остаётся
}

// MARK: 5.4

private func lowerBoundTests(_ t: TestRunner) {
    t.section("Вес: нижняя граница (гриф)")
    expectNextSet(t, made(20, 3, 5, .zero), weight: 20, reps: 4, .lowerReps, .missedReps)   // на грифе снижать некуда
    expectNextSet(t, made(22.5, 4, 5, .zero), weight: 20, reps: 5, .lowerWeight, .missedReps) // 20,7 → 20
    expectNextSet(t, made(100, 0, 30, .zero), weight: 20, reps: 30, .lowerWeight, .missedReps) // e −31: W* = −24
    expectNextSet(t, made(100, 0, 5, .zero), weight: 75, reps: 5, .lowerWeight, .missedReps)   // e −6: 76 → 75
    expectNextSet(t, made(30, 1, 1, .zero), weight: 30, reps: 1, .keep, .harder)               // цель не меньше 1

    var bar15 = std
    bar15.barWeight = 15
    expectNextSet(t, made(17.5, 4, 5, .zero), bar15, note: " при грифе 15",
                  weight: 15, reps: 5, .lowerWeight, .missedReps)   // 16,1 → 15
    expectNextSet(t, made(100, 5, 5, .threeOrMore), bar15, note: " при грифе 15",
                  weight: 105, reps: 5, .raiseWeight, .easier)

    // Гриф 17: сетка 17; 19,5; 22; … 100 кг на ней нет: x = 33,2 → 33, это 17 + 82,5 = 99,5.
    var bar17 = std
    bar17.barWeight = 17
    if let a = LoadAdjuster.nextSet(after: made(100, 5, 5, .oneOrTwo), parameters: bar17) {
        t.checkClose(a.baseWeight, 99.5, tolerance: weightTolerance, "гриф 17: 100 кг приводится к 99,5")
    } else {
        t.check(false, "гриф 17: совет есть")
    }
    // 99,5 · 1,04 = 103,48; x = 34,592 → 35; 17 + 87,5 = 104,5.
    expectNextSet(t, made(100, 5, 5, .threeOrMore), bar17, note: " при грифе 17",
                  weight: 104.5, reps: 5, .raiseWeight, .easier)
}

// MARK: 5.5, 5.6

private func offGridAndNoiseTests(_ t: TestRunner) {
    t.section("Вес: вес не по сетке")
    let offGrid: [(Double, Double)] = [(101.3, 102.5), (101.25, 100), (98.75, 97.5)]
    for (entered, expected) in offGrid {
        if let a = LoadAdjuster.nextSet(after: made(entered, 5, 5, .oneOrTwo)) {
            t.checkClose(a.baseWeight, expected, tolerance: weightTolerance, "\(fmt(entered, 6)) кг: baseWeight")
            t.checkClose(a.planWeight, expected, tolerance: weightTolerance, "\(fmt(entered, 6)) кг, в цели: вес")
        } else {
            t.check(false, "\(fmt(entered, 6)) кг: совет есть")
        }
    }
    // W0 = 102,5; W* = 106,6; x = 34,64 → 35.
    expectNextSet(t, made(101.3, 5, 5, .threeOrMore), weight: 107.5, reps: 5, .raiseWeight, .easier)

    t.section("Вес: шум Double и «минимум ступень вниз»")
    // e = 1 − 9 = −8, Δ = −0,32, W* = 42,5 точно, в Double 42,49999999999999.
    t.info("62,5 · (1 − 0,32) в Double: \(62.5 * (1 - 0.32)); 87,5 · 1,10: \(87.5 * 1.10)")
    expectNextSet(t, made(62.5, 1, 8, .zero), weight: 42.5, reps: 8, .lowerWeight, .missedReps)
    // e = +2, Δ = 0,10, W* = 96,25 точно, в Double 96,25000000000001; x = 30,5: равенство → 95.
    var p5 = std
    p5.percentPerRep = 0.05
    p5.maxIncrease = 0.20
    expectNextSet(t, made(87.5, 6, 5, .threeOrMore), p5, note: " при 5 % на повторение",
                  weight: 95, reps: 5, .raiseWeight, .easier)
    // Почти нулевой процент: округление вниз ступень не снимает, снимает отдельное правило.
    var tiny = std
    tiny.percentPerRep = 1e-12
    expectNextSet(t, made(100, 4, 5, .zero), tiny, note: " при 1e-12 на повторение",
                  weight: 97.5, reps: 5, .lowerWeight, .missedReps)
    expectNextSet(t, made(100, 5, 5, .zero), tiny, note: " при 1e-12 на повторение",
                  weight: 100, reps: 4, .lowerReps, .harder)

    let grid: [(String, Double, Double)] = [
        ("nearest(21,25)", LoadGrid.nearest(21.25, parameters: std), 20),
        ("nearest(21,26)", LoadGrid.nearest(21.26, parameters: std), 22.5),
        ("nearest(5)", LoadGrid.nearest(5, parameters: std), 20),
        ("floor(22,49)", LoadGrid.floor(22.49, parameters: std), 20),
        ("floor(22,5)", LoadGrid.floor(22.5, parameters: std), 22.5),
        ("floor(−3)", LoadGrid.floor(-3, parameters: std), 20),
    ]
    for (label, actual, expected) in grid {
        t.checkClose(actual, expected, tolerance: weightTolerance, "сетка: \(label)")
    }
}

// MARK: 5.7

private func parameterTests(_ t: TestRunner) {
    t.section("Вес: параметры")
    var step1 = std
    step1.plateStep = 1
    expectNextSet(t, made(30, 5, 5, .zero), step1, note: " при шаге 1 кг",
                  weight: 29, reps: 5, .lowerWeight, .harder)       // 28,8 → 29
    // 37,5 это 17,5 ступени от 20: равенство к лёгкому, 37. 37 · 0,96 = 35,52 → 36.
    if let a = LoadAdjuster.nextSet(after: made(37.5, 5, 5, .zero), parameters: step1) {
        t.checkClose(a.baseWeight, 37, tolerance: weightTolerance, "шаг 1 кг: 37,5 приводится к 37")
        t.checkClose(a.planWeight, 36, tolerance: weightTolerance, "шаг 1 кг: 37,5, 5/5, «0»: вес")
    } else {
        t.check(false, "шаг 1 кг: совет есть")
    }

    var p3 = std
    p3.percentPerRep = 0.03
    expectNextSet(t, made(100, 5, 5, .threeOrMore), p3, note: " при 3 % на повторение",
                  weight: 102.5, reps: 5, .raiseWeight, .easier)    // 103 → 102,5

    var cap5 = std
    cap5.maxIncrease = 0.05
    expectNextSet(t, made(100, 7, 5, .threeOrMore), cap5, note: " при пределе 5 %",
                  weight: 105, reps: 5, .raiseWeight, .easier)
    // 41,6; ближайшая 42,5 это +6,25 % > 5 %.
    expectNextSet(t, made(40, 5, 5, .threeOrMore), cap5, note: " при пределе 5 %",
                  weight: 40, reps: 6, .raiseReps, .easier)

    var noAllowance = std
    noAllowance.workoutDeficitAllowance = 0
    expectWorkout(t, made(100, 5, 5, .zero), noAllowance, note: " без прощения",
                  weight: 95, reps: 5, .lowerWeight, .harder)

    t.check(std.isValid, "стандартные параметры верны")
    t.check(std.percentPerRep == 0.04 && std.maxIncrease == 0.10 && std.plateStep == 2.5
                && std.barWeight == 20 && std.workoutDeficitAllowance == 2,
            "значения по умолчанию: 4 %, 10 %, шаг 2,5 кг, гриф 20 кг, прощение 2")
    let broken: [(String, (inout LoadParameters) -> Void)] = [
        ("percentPerRep 0", { $0.percentPerRep = 0 }),
        ("percentPerRep отрицательный", { $0.percentPerRep = -0.04 }),
        ("percentPerRep NaN", { $0.percentPerRep = .nan }),
        ("maxIncrease 0", { $0.maxIncrease = 0 }),
        ("plateStep 0", { $0.plateStep = 0 }),
        ("plateStep отрицательный", { $0.plateStep = -2.5 }),
        ("plateStep бесконечность", { $0.plateStep = .infinity }),
        ("barWeight отрицательный", { $0.barWeight = -1 }),
        ("barWeight NaN", { $0.barWeight = .nan }),
        ("workoutDeficitAllowance −1", { $0.workoutDeficitAllowance = -1 }),
    ]
    for (label, change) in broken {
        var p = std
        change(&p)
        t.check(!p.isValid, "неверные параметры: \(label)")
    }
    var bar0 = std
    bar0.barWeight = 0
    t.check(bar0.isValid, "barWeight 0 верен")
}

// MARK: 5.8

private func nextWorkoutTests(_ t: TestRunner) {
    t.section("Вес: следующая тренировка, один подход")
    expectWorkout(t, made(100, 5, 5, .oneOrTwo), weight: 100, reps: 5, .keep, .onTarget)
    expectWorkout(t, made(100, 5, 5, .threeOrMore), weight: 105, reps: 5, .raiseWeight, .easier)
    expectWorkout(t, made(100, 5, 5, .zero), weight: 100, reps: 5, .keep, .harder)          // e −1 прощается
    expectWorkout(t, made(100, 4, 5, .zero), weight: 100, reps: 5, .keep, .missedReps)      // e −2 прощается
    expectWorkout(t, made(100, 3, 5, .zero), weight: 95, reps: 5, .lowerWeight, .missedReps)  // e −3: −4 %, 96 → 95
    expectWorkout(t, made(100, 2, 5, .zero), weight: 90, reps: 5, .lowerWeight, .missedReps)  // −8 %: 92 → 90
    expectWorkout(t, made(200, 3, 5, .zero), weight: 190, reps: 5, .lowerWeight, .missedReps) // 192, вниз (ближайшая 192,5)
    expectWorkout(t, made(100, 5, 5, .zero, goal: .threeOrMore),
                  weight: 95, reps: 5, .lowerWeight, .harder)                               // e −3: 96, ближайшая
    expectWorkout(t, made(100, 12, 5, .threeOrMore), weight: 110, reps: 5, .raiseWeight, .easier)
    if let a = LoadAdjuster.nextWorkout(sets: [made(100, 5, 5, .zero)]) {
        t.check(a.relativeChange == 0 && a.relativeChange.sign == .plus && a.repDeviation == -1
                    && a.setIndex == 0,
                "тренировка [100, 5/5, «0»]: Δ ровно 0, e = −1, setIndex 0")
    } else {
        t.check(false, "тренировка [100, 5/5, «0»]: совет есть")
    }

    t.section("Вес: следующая тренировка, несколько подходов")
    func workout(_ sets: [LoadSetResult], _ label: String, weight: Double, index: Int) {
        guard let a = LoadAdjuster.nextWorkout(sets: sets) else {
            t.check(false, "\(label): совет есть")
            return
        }
        t.checkClose(a.planWeight, weight, tolerance: weightTolerance, "\(label): вес")
        t.check(a.setIndex == index, "\(label): судим по подходу № \(index) (получено \(a.setIndex ?? -1))")
    }
    workout([made(100, 5, 5, .threeOrMore), made(105, 5, 5, .oneOrTwo), made(105, 5, 5, .zero)],
            "100 «3+», 105 «1-2», 105 «0»", weight: 105, index: 2)
    workout([made(100, 5, 5, .oneOrTwo), made(100, 5, 5, .zero), made(95, 5, 5, .oneOrTwo)],
            "100 «1-2», 100 «0», 95 «1-2»", weight: 95, index: 2)
    workout([made(100, 5, 5, .oneOrTwo), made(100, 5, 5, .threeOrMore)],
            "100 «1-2», 100 «3+»", weight: 105, index: 1)
    workout([made(100, 5, 5, .threeOrMore), made(100, 5, 5, .oneOrTwo)],
            "100 «3+», 100 «1-2» (обратный порядок)", weight: 100, index: 1)
    workout([made(100, 5, 5, .threeOrMore), made(.nan, 5, 5, .oneOrTwo)],
            "100 «3+», вес NaN", weight: 105, index: 0)
    t.check(LoadAdjuster.nextWorkout(sets: []) == nil, "пустой список подходов: nil")
    t.check(LoadAdjuster.nextWorkout(sets: [made(.nan, 5, 5, .oneOrTwo)]) == nil,
            "только неверный подход: nil")

    t.section("Вес: следующая тренировка и готовность")
    let easy = [made(100, 5, 5, .threeOrMore)]
    // План 105. 105 · 0,75 = 78,75: x = 23,5, равенство к лёгкому, 77,5. 105 · 0,5 = 52,5.
    let byMultiplier: [(Double, Double)] = [(0.75, 77.5), (0.5, 52.5), (1, 105), (1.2, 105)]
    for (m, expected) in byMultiplier {
        if let a = LoadAdjuster.nextWorkout(sets: easy, readinessMultiplier: m) {
            t.checkClose(a.planWeight, 105, tolerance: weightTolerance, "множитель \(fmt(m)): плановый вес не меняется")
            t.checkClose(a.weight, expected, tolerance: weightTolerance, "множитель \(fmt(m)): вес на штангу")
            t.check(a.repTarget == 5, "множитель \(fmt(m)): цель повторений не меняется")
        } else {
            t.check(false, "множитель \(fmt(m)): совет есть")
        }
    }
    for m in [Double.nan, 0, -1, .infinity] {
        t.check(LoadAdjuster.nextWorkout(sets: easy, readinessMultiplier: m) == nil,
                "множитель \(m): nil")
    }
    // Единственное место, где набор знает о типах готовности: множитель жёлтой зоны.
    let yellow = ReadinessParameters.standard.loadMultiplier(for: .yellow)
    if let a = LoadAdjuster.nextWorkout(sets: easy, readinessMultiplier: yellow) {
        t.info("множитель жёлтой зоны из готовности: \(fmt(yellow))")
        t.checkClose(a.weight, 77.5, tolerance: weightTolerance, "множитель жёлтой зоны: вес на штангу")
    } else {
        t.check(false, "множитель жёлтой зоны: совет есть")
    }

    let daily: [(Double, Double, Double)] = [
        (100, 0.75, 75),
        (45, 0.75, 32.5),     // 33,75: x = 5,5, равенство к лёгкому
        (42.5, 0.5, 20),      // 21,25: x = 0,5, равенство к лёгкому
        (82.5, 0.75, 62.5),   // 61,875: x = 16,75 → 17
        (25, 0.5, 20),        // 12,5: ниже грифа
        (20, 0.75, 20),
        (101.3, 1, 102.5),    // план сначала приводится к сетке
        (100, 1.5, 100),      // множитель больше 1 считается как 1
    ]
    for (plan, m, expected) in daily {
        if let w = LoadAdjuster.readinessWeight(planWeight: plan, multiplier: m) {
            t.checkClose(w, expected, tolerance: weightTolerance, "readinessWeight(\(fmt(plan, 6)); \(fmt(m)))")
        } else {
            t.check(false, "readinessWeight(\(fmt(plan, 6)); \(fmt(m))): ответ есть")
        }
    }
    let rejected: [(Double, Double)] = [(100, .nan), (100, 0), (.nan, 1), (10, 1), (1001, 1)]
    for (plan, m) in rejected {
        t.check(LoadAdjuster.readinessWeight(planWeight: plan, multiplier: m) == nil,
                "readinessWeight(\(plan); \(m)): nil")
    }

    // Утренний пересчёт по сохранённому плану обязан совпасть с расчётом после тренировки.
    var mismatches = 0
    var compared = 0
    for i in 0...112 {
        let w = 20 + 2.5 * Double(i)
        for m in [0.5, 0.75, 1.0] {
            for reserve in ReserveMark.allCases {
                compared += 1
                guard let a = LoadAdjuster.nextWorkout(sets: [made(w, 5, 5, reserve)], readinessMultiplier: m),
                      let again = LoadAdjuster.readinessWeight(planWeight: a.planWeight, multiplier: m),
                      again == a.weight else {
                    mismatches += 1
                    continue
                }
            }
        }
    }
    t.check(mismatches == 0,
            "nextWorkout и readinessWeight согласованы: расхождений \(mismatches) из \(compared)")
}

// MARK: 5.9

private func invalidInputTests(_ t: TestRunner) {
    t.section("Вес: неверные входы")
    for w in [Double.nan, .infinity, 0, -50, 19.9, 1001] {
        t.check(LoadAdjuster.nextSet(after: made(w, 5, 5, .oneOrTwo)) == nil, "вес \(w): nil")
    }
    for n in [0, -1, 1001] {
        t.check(LoadAdjuster.nextSet(after: made(100, 5, n, .oneOrTwo)) == nil, "задано \(n) повторений: nil")
    }
    for a in [-1, 1001, Int.max] {
        t.check(LoadAdjuster.nextSet(after: made(100, a, 5, .oneOrTwo)) == nil, "сделано \(a) повторений: nil")
    }
    t.check(LoadAdjuster.nextSet(after: made(20, 5, 5, .oneOrTwo)) != nil, "вес 20 кг (гриф) верен")
    t.check(LoadAdjuster.nextSet(after: made(1000, 5, 5, .oneOrTwo)) != nil, "вес 1000 кг верен")
    t.check(LoadAdjuster.nextSet(after: made(100, 0, 5, .zero)) != nil, "0 сделанных повторений верны")
    t.check(LoadAdjuster.nextSet(after: made(100, 1000, 1000, .threeOrMore)) != nil,
            "1000 повторений верны (граница включительно)")
}

// MARK: 5.10

private func propertyTests(_ t: TestRunner) {
    t.section("Вес: свойства на переборе")
    // Нарушения по свойствам 1…8 постановки (п. 5.10). Пороги 1e-6 это запас на шум Double.
    var violations = [Int](repeating: 0, count: 9)
    var calls = 0

    func onGrid(_ w: Double) -> Bool {
        let x = (w - 20) / 2.5
        return abs(x - x.rounded()) < 1e-6 && w >= 20
    }
    func actionMatches(_ a: LoadAdvice, target: Int) -> Bool {
        switch a.action {
        case .raiseWeight: a.planWeight > a.baseWeight
        case .lowerWeight: a.planWeight < a.baseWeight
        case .raiseReps: a.planWeight == a.baseWeight && a.repTarget > target
        case .lowerReps: a.planWeight == a.baseWeight && a.repTarget < target
        case .keep: a.planWeight == a.baseWeight && a.repTarget == target
        }
    }

    for i in 0...112 {
        let w = 20 + 2.5 * Double(i)
        for target in [1, 3, 5, 8, 12] {
            for reserve in ReserveMark.allCases {
                for goal in ReserveMark.allCases {
                    var previousSet: Double?
                    var previousWorkout: Double?
                    for actual in 0...(target + 3) {
                        let s = made(w, actual, target, reserve, goal: goal)
                        guard let a = LoadAdjuster.nextSet(after: s),
                              let b = LoadAdjuster.nextWorkout(sets: [s]) else {
                            violations[0] += 1
                            continue
                        }
                        calls += 2
                        let e = LoadAdjuster.repDeviation(s)
                        for advice in [a, b] {
                            if !onGrid(advice.weight) || !onGrid(advice.planWeight) { violations[1] += 1 }
                            if advice.weight > advice.baseWeight * 1.10 + 1e-6 { violations[2] += 1 }
                            let ok3 = e > 0 ? advice.weight >= advice.baseWeight
                                : e < 0 ? advice.weight <= advice.baseWeight
                                : advice.weight == advice.baseWeight && advice.repTarget == target
                            if !ok3 { violations[3] += 1 }
                            if !actionMatches(advice, target: target) { violations[8] += 1 }
                        }
                        if e < 0 && a.missedReps > 0 && a.baseWeight > 20 && a.weight > a.baseWeight - 2.5 {
                            violations[4] += 1
                        }
                        if a.weight == a.baseWeight && e != 0 && a.repTarget == target && !(target == 1 && e < 0) {
                            violations[5] += 1
                        }
                        if let p = previousSet, a.weight < p { violations[6] += 1 }
                        if let p = previousWorkout, b.weight < p { violations[6] += 1 }
                        previousSet = a.weight
                        previousWorkout = b.weight
                        if e >= 0 ? b.weight != a.weight : b.weight < a.weight { violations[7] += 1 }
                    }
                }
            }
        }
    }
    t.info("вызовов: \(calls) (веса 20…300 кг, задано 1, 3, 5, 8, 12, сделано 0…задано+3, 3 отметки, 3 цели)")
    t.check(violations[0] == 0, "совет есть для каждого верного подхода: нарушений \(violations[0])")
    t.check(violations[1] == 0, "1. вес на сетке и не меньше грифа: нарушений \(violations[1])")
    t.check(violations[2] == 0, "2. повышение не больше 10 %: нарушений \(violations[2])")
    t.check(violations[3] == 0, "3. знак изменения веса совпадает со знаком e: нарушений \(violations[3])")
    t.check(violations[4] == 0, "4. недоделанные повторения дают минимум ступень вниз: нарушений \(violations[4])")
    t.check(violations[5] == 0, "5. вес не изменился при e ≠ 0, значит изменилась цель повторений: нарушений \(violations[5])")
    t.check(violations[6] == 0, "6. больше сделанных повторений, вес не меньше: нарушений \(violations[6])")
    t.check(violations[7] == 0, "7. тренировка не строже подхода: нарушений \(violations[7])")
    t.check(violations[8] == 0, "8. действие согласовано с числами: нарушений \(violations[8])")
}

// MARK: 5.11

private func textTests(_ t: TestRunner) {
    t.section("Вес: тексты")
    func same(_ advice: LoadAdvice?, _ expected: String) {
        let text = advice?.text ?? "nil"
        t.check(text == expected, "«\(text)»" + (text == expected ? "" : " (ожидалось «\(expected)»)"))
    }
    same(LoadAdjuster.nextSet(after: made(100, 5, 5, .threeOrMore)), "Запас больше цели. Вес больше: 105 кг.")
    same(LoadAdjuster.nextSet(after: made(100, 5, 5, .oneOrTwo)), "Запас в цели. Вес тот же: 100 кг.")
    same(LoadAdjuster.nextSet(after: made(100, 5, 5, .zero)), "Запас меньше цели. Вес меньше: 95 кг.")
    same(LoadAdjuster.nextSet(after: made(30, 5, 5, .zero)),
         "Запас меньше цели. Вес тот же: 30 кг, повторений меньше: 4.")
    same(LoadAdjuster.nextSet(after: made(30, 5, 5, .threeOrMore)),
         "Запас больше цели. Вес тот же: 30 кг, повторений больше: 6.")
    same(LoadAdjuster.nextSet(after: made(30, 3, 5, .zero)), "Недоделано повторений: 2. Вес меньше: 25 кг.")
    same(LoadAdjuster.nextWorkout(sets: [made(100, 4, 5, .zero)]), "Недоделано повторений: 1. Вес тот же: 100 кг.")
    same(LoadAdjuster.nextWorkout(sets: [made(100, 5, 5, .threeOrMore)], readinessMultiplier: 0.75),
         "Запас больше цели. Вес больше: 105 кг. С учётом готовности: 77,5 кг.")
    same(LoadAdjuster.nextSet(after: made(60, 5, 5, .zero)), "Запас меньше цели. Вес меньше: 57,5 кг.")
    var quarter = std
    quarter.plateStep = 0.25
    same(LoadAdjuster.nextSet(after: made(21.25, 5, 5, .oneOrTwo), parameters: quarter),
         "Запас в цели. Вес тот же: 21,25 кг.")
}
