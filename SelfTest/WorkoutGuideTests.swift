import Foundation

// Ход тренировки по плану и совет по весу. Ответы выведены руками, расчёт рядом с проверкой.

func runWorkoutGuideTests(_ t: TestRunner) {
    guideOrderTests(t)
    guideWarmupTests(t)
    guideFreeTests(t)
    guideAdviceTests(t)
    guideRestWindowTests(t)
    guideDetailTests(t)
}

private let dayID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

private func item(_ exercise: TrainingExercise, _ sets: Int, _ reps: Int, plan: Double = 60, today: Double? = nil,
                  reserve: ReserveMark = .oneOrTwo) -> AssignedExercise {
    AssignedExercise(exercise: exercise, sets: sets, reps: reps, targetReserve: reserve,
                     planWeightKg: plan, weightKg: today ?? plan)
}

private func guide(_ items: [AssignedExercise]) -> WatchFlow.WorkoutGuide {
    WatchFlow.WorkoutGuide(assignment: DayAssignment(
        createdAt: Date(timeIntervalSince1970: 0), dayID: dayID, dayTitle: "День А",
        readinessZone: nil, readinessMultiplier: 1, exercises: items))
}

/// Присед 3 × 8, жим лёжа 2 × 8.
private var twoExercises: WatchFlow.WorkoutGuide {
    guide([item(.squat, 3, 8, plan: 80), item(.benchPress, 2, 8, plan: 60)])
}

private func label(_ exercise: TrainingExercise, kg: Double = 60, reps: Int = 8,
                   _ rir: Recording.RepsInReserve = .oneOrTwo) -> WatchFlow.SetLabel {
    WatchFlow.SetLabel(exercise: exercise, weightStep: Int(kg / 2.5), reps: reps, rir: rir)
}

/// «squat 1/3»: упражнение и цель следующего подхода.
private func next(_ guide: WatchFlow.WorkoutGuide) -> String {
    guide.exercise.code + " " + (guide.target.map { "\($0.setNumber)/\($0.setCount)" } ?? "без цели")
}

private func kg(_ guide: WatchFlow.WorkoutGuide) -> Double {
    guide.exercise.weightGrid.kg(step: guide.weightStep)
}

private func guideOrderTests(_ t: TestRunner) {
    t.section("Ход по плану: присед 3 × 8, жим лёжа 2 × 8")
    var g = twoExercises
    t.check(kg(g) == 80 && g.target?.reps == 8 && g.target?.reserve == .oneOrTwo, "старт: \(kg(g)) кг × \(g.target?.reps ?? 0)")
    var seen: [String] = []
    while !g.isPlanDone, seen.count < 10 {
        seen.append(next(g))
        g.setSaved(label(g.exercise, kg: kg(g)))
    }
    t.check(seen == ["squat 1/3", "squat 2/3", "squat 3/3", "benchPress 1/2", "benchPress 2/2"], "порядок целей: \(seen)")
    t.check(g.isPlanDone && g.exercise == .benchPress && g.progress?.done == 5 && g.progress?.total == 5,
            "план выполнен, упражнение прежнее: \(g.exercise.name), \(g.progress?.done ?? -1) из \(g.progress?.total ?? -1)")
    g.setSaved(label(.benchPress))
    t.check(g.isPlanDone && next(g) == "benchPress 4/2" && g.target?.reps == 8 && g.progress?.done == 5 && g.advice == nil,
            "лишний подход: следующий \(next(g)), цель прежняя, в счёте плана \(g.progress?.done ?? -1), совета нет")

    var reversed = twoExercises
    reversed.select(exercise: .benchPress)
    t.check(kg(reversed) == 60 && next(reversed) == "benchPress 1/2", "выбран жим: \(next(reversed)), \(kg(reversed)) кг")
    var order: [String] = []
    for _ in 0..<3 {
        order.append(next(reversed))
        reversed.setSaved(label(reversed.exercise))
    }
    t.check(order == ["benchPress 1/2", "benchPress 2/2", "squat 1/3"] && next(reversed) == "squat 2/3",
            "начали с жима: \(order), дальше \(next(reversed))")

    var relabeled = twoExercises
    relabeled.setSaved(label(.benchPress))
    t.check(next(relabeled) == "benchPress 2/2" && relabeled.progress?.done == 1, "в подписи присед сменили на жим: дальше \(next(relabeled))")
    relabeled.select(exercise: .squat)
    t.check(next(relabeled) == "squat 1/3", "присед не сдвинулся: \(next(relabeled))")

    var extra = twoExercises
    extra.setSaved(label(.squat, kg: 80))
    extra.select(exercise: .deadlift)
    t.check(extra.target == nil && kg(extra) == 20, "становая вне плана: цели нет, вес \(kg(extra)) (гриф)")
    extra.setSaved(label(.deadlift, kg: 100))
    t.check(next(extra) == "squat 2/3" && extra.progress?.done == 1 && kg(extra) == 80,
            "после становой: \(next(extra)), сделано \(extra.progress?.done ?? -1), вес \(kg(extra))")

    var chosen = twoExercises
    chosen.select(weightStep: 121)
    chosen.select(weightStep: -1)
    t.check(kg(chosen) == 80, "шаги 121 и −1 вне сетки: вес прежний, \(kg(chosen))")
    chosen.select(weightStep: 30)
    let raw = WatchFlow.SetDraft(setNumber: 4, countedExercise: .squat, countedReps: 7, lastWeightSteps: [.squat: 8])
    var draft = chosen.draft(from: raw)
    t.check(draft.weightKg == 75 && draft.reps == 7 && draft.setNumber == 4, "вес, выбранный до подхода, стоит в подписи: \(draft.weightKg)")
    draft.changeExercise(to: .benchPress)
    t.check(draft.weightKg == 60, "смена на жим в подписи: вес из плана жима, \(draft.weightKg)")
    chosen.setSaved(label(.squat, kg: 75))
    t.check(kg(chosen) == 75, "следующий подход: последний вес \(kg(chosen)), а не плановые 80")
}

private func guideWarmupTests(_ t: TestRunner) {
    t.section("Ход по плану: разминка")
    var g = twoExercises
    g.setSaved(label(.squat, kg: 80))
    let work = g
    g.isWarmup = true
    g.select(weightStep: 8)
    t.check(g.target == nil && g.advice == nil && g.restWindow() == .normal, "перед разминкой: цели и совета нет, отдых обычный")
    g.setSaved(label(.squat, kg: 20, reps: 10, .threeOrMore))
    t.check(g == work && next(g) == "squat 2/3" && kg(g) == 80,
            "после разминки 20 кг «3+» всё как до неё: \(next(g)), \(kg(g)) кг, переключатель выключен: \(!g.isWarmup)")
    t.check(g.draft(from: WatchFlow.SetDraft(setNumber: 3, countedExercise: .squat, countedReps: 8,
                                             lastWeightSteps: [.squat: 8])).weightKg == 80,
            "в подписи рабочего подхода 80 кг, хотя регистратор помнит разминочные 20")
}

private func guideFreeTests(_ t: TestRunner) {
    t.section("Ход без плана: как раньше")
    var g = WatchFlow.WorkoutGuide(assignment: nil)
    t.check(g.exercise == .squat && g.weightStep == 8 && g.target == nil && g.progress == nil && !g.isPlanDone
                && g.planDetail(setNumber: 1) == nil && g.restWindow() == .normal,
            "старт: присед, шаг 8 (20 кг), ни цели, ни события set_plan, отдых обычный")
    // Прежнее правило: память регистратора lastWeightSteps. Та же последовательность подписей.
    var last: [TrainingExercise: Int] = [:]
    var isSame = true
    for (exercise, weight) in [(TrainingExercise.squat, 60.0), (.squat, 65), (.deadlift, 100), (.squat, 70), (.overheadPress, 0)] {
        g.setSaved(label(exercise, kg: weight, .threeOrMore))
        last[exercise] = Int(weight / 2.5)
        isSame = isSame && g.exercise == exercise
            && TrainingExercise.base.allSatisfy { g.weightStep(for: $0) == last[$0] ?? 8 }
    }
    t.check(isSame && g.advice == nil, "пять подходов: упражнение и веса совпадают с прежним правилом lastWeightSteps, советов нет")
}

private func guideAdviceTests(_ t: TestRunner) {
    t.section("Совет по весу: задано 8 с запасом 1-2 (мог 9-10)")
    struct Case {
        var name: String
        var plan = 100.0
        var today = 100.0
        var done: Double
        var reps = 8
        var rir: Recording.RepsInReserve
        var weight: Double
        var target = 8
        var text: String?
    }
    let light = "Облегчённый день: вес не повышаем"
    let cases = [
        Case(name: "11 − 10 = +1, 104 → ступень 33,6", done: 100, rir: .threeOrMore, weight: 105, text: "Было легко: +5 кг"),
        Case(name: "запас в цели", done: 100, rir: .oneOrTwo, weight: 100, text: "Запас в цели, вес тот же"),
        Case(name: "8 − 9 = −1, 96 → ступень 30,4", done: 100, rir: .zero, weight: 95, text: "Было тяжело: −5 кг"),
        Case(name: "6 − 9 = −3, 88 → вниз", done: 100, reps: 6, rir: .zero, weight: 87.5, text: "Недоделано 2: −12,5 кг"),
        Case(name: "недоделано при «3+»", done: 100, reps: 6, rir: .threeOrMore, weight: 100, text: "Недоделано 2 при запасе 3+"),
        Case(name: "20,8 меньше половины ступени", plan: 20, today: 20, done: 20, rir: .threeOrMore, weight: 20, target: 9,
             text: "Было легко: +1 повторение"),
        Case(name: "гриф, легче некуда", plan: 20, today: 20, done: 20, rir: .zero, weight: 20, target: 7,
             text: "Было тяжело: −1 повторение"),
        Case(name: "62,4 → 62,5, удержано", plan: 80, today: 60, done: 60, rir: .threeOrMore, weight: 60, text: light),
        Case(name: "57,2 → 57,5, ниже потолка 60", plan: 80, today: 60, done: 55, rir: .threeOrMore, weight: 57.5,
             text: "Было легко: +2,5 кг"),
        Case(name: "67,6 → 67,5, потолок 65", plan: 80, today: 60, done: 65, rir: .threeOrMore, weight: 65, text: light),
        Case(name: "облегчённый день, 57,6 → 57,5", plan: 80, today: 60, done: 60, rir: .zero, weight: 57.5,
             text: "Было тяжело: −2,5 кг"),
        Case(name: "облегчённый день на грифе: повторения тоже не растут", plan: 22.5, today: 20, done: 20,
             rir: .threeOrMore, weight: 20, text: light),
        Case(name: "312,5, потолок колёсика", plan: 300, today: 300, done: 300, rir: .threeOrMore, weight: 300, text: "Вес тот же"),
        Case(name: "меньше грифа: совета нет", plan: 20, today: 20, done: 17.5, rir: .threeOrMore, weight: 17.5, text: nil),
    ]
    for c in cases {
        var g = guide([item(.squat, 3, 8, plan: c.plan, today: c.today)])
        g.setSaved(label(.squat, kg: c.done, reps: c.reps, c.rir))
        let text = g.advice?.shortText
        t.check(kg(g) == c.weight && g.target?.reps == c.target && text == c.text,
                "\(fmt(c.done)) кг, \(c.reps) повт., «\(c.rir.rawValue)» (день \(fmt(c.today)), план \(fmt(c.plan))), \(c.name): "
                    + "\(fmt(kg(g))) кг × \(g.target?.reps ?? 0), \(text.map { "«\($0)»" } ?? "совета нет"); "
                    + "ожидалось \(fmt(c.weight)) × \(c.target)")
    }

    var g = guide([item(.squat, 2, 8, plan: 100), item(.benchPress, 1, 8, plan: 60)])
    g.setSaved(label(.squat, kg: 100, .threeOrMore))
    t.check(g.advice?.spokenText == "Запас больше цели. Вес больше: 105 кг.", "VoiceOver читает полный текст: \(g.advice?.spokenText ?? "nil")")
    g.select(exercise: .benchPress)
    t.check(g.advice == nil && kg(g) == 60, "совет приседа на жим не переносится")
    g.select(exercise: .squat)
    t.check(kg(g) == 105 && g.advice != nil, "вернулись к приседу: совет на месте, \(kg(g)) кг")
    g.setSaved(label(.squat, kg: 105, .threeOrMore))
    t.check(g.exercise == .benchPress && g.advice == nil, "последний подход приседа с «3+»: совета нет, дальше \(next(g))")

    // Карточка отдыха: изменение веса от сделанного до предложенного или почему он не вырос.
    for (done, reps, rir, plan, today, expected) in [
        (100.0, 8, Recording.RepsInReserve.threeOrMore, 100.0, 100.0, "+5 кг, было легко" as String?),
        (100, 8, .zero, 100, 100, "−5 кг, было тяжело"), (100, 6, .zero, 100, 100, "−12,5 кг, недоделано 2"),
        (100, 8, .oneOrTwo, 100, 100, nil), (20, 8, .threeOrMore, 20, 20, nil), (60, 8, .threeOrMore, 80, 60, "облегчённый день"),
        (60, 8, .oneOrTwo, 80, 60, nil),
        (55, 8, .threeOrMore, 80, 60, "+2,5 кг, было легко"),
        // Предложено меньше, чем советовал расчёт (105 и 312,5): строка о предложенном.
        (100, 8, .threeOrMore, 110, 102.5, "+2,5 кг, было легко"), (300, 8, .threeOrMore, 300, 300, nil),
    ] {
        var g = guide([item(.squat, 3, 8, plan: plan, today: today)])
        g.setSaved(label(.squat, kg: done, reps: reps, rir))
        let text = g.advice?.changeText
        t.check(g.advice != nil && text == expected,
                "карточка отдыха, \(fmt(done)) кг × \(reps), «\(rir.rawValue)»: \(text.map { "«\($0)»" } ?? "вес тот же, строки нет")")
    }

    var twice = guide([item(.squat, 3, 8, plan: 20)])
    twice.setSaved(label(.squat, kg: 20, .threeOrMore))
    twice.setSaved(label(.squat, kg: 20, reps: 9, .threeOrMore))
    t.check(twice.target?.reps == 10, "цель считается от прошлой цели: 8 → 9 → \(twice.target?.reps ?? 0)")

    var held = guide([item(.squat, 3, 8, plan: 80, today: 60)])
    held.setSaved(label(.squat, kg: 60, .threeOrMore))
    t.check(held.advice?.spokenText == light, "VoiceOver не называет вес, который не предложен: \(held.advice?.spokenText ?? "nil")")
}

private func guideRestWindowTests(_ t: TestRunner) {
    t.section("Окно отдыха: повторения + запас ≤ 6 это тяжёлый подход")
    typealias Window = WatchFlow.RestWindow
    for (reps, reserve, expected) in [(4, ReserveMark.oneOrTwo, Window.heavy), (5, .oneOrTwo, .heavy),
                                      (6, .oneOrTwo, .normal), (6, .zero, .heavy), (8, .oneOrTwo, .normal)] {
        let window = guide([item(.squat, 3, reps, reserve: reserve)]).restWindow()
        t.check(window == expected, "\(reps) повторений, запас \(reserve.code): \(reps + reserve.minReps) до отказа, отдых \(window.map { "\(fmt($0.minS))-\(fmt($0.maxS)) с" } ?? "nil")")
    }
    var g = guide([item(.squat, 1, 4), item(.benchPress, 1, 4)])
    g.isWarmup = true
    t.check(g.restWindow() == .normal, "разминка в тяжёлом упражнении: обычный")
    g.isWarmup = false
    g.setSaved(label(.squat))
    t.check(g.exercise == .benchPress && g.restWindow() == nil, "последний подход плана: отдыха после него нет")
    g.isWarmup = true
    t.check(g.restWindow() == .normal, "разминка перед последним подходом: отдых есть")
    g.isWarmup = false
    g.select(exercise: .deadlift)
    t.check(g.restWindow() == .normal, "упражнение вне плана перед последним подходом: отдых есть")
    g.setSaved(label(.benchPress))
    t.check(g.isPlanDone && g.restWindow() == nil, "после выполненного плана отдыха нет")
}

private func guideDetailTests(_ t: TestRunner) {
    t.section("Событие set_plan")
    let day = dayID.uuidString
    var g = guide([item(.squat, 3, 8, plan: 80, today: 62.5)])
    g.setSaved(label(.squat, kg: 62.5))
    t.check(g.planDetail(setNumber: 3) == "set=3;kind=work;day=\(day);plan_set=2;plan_sets=3;target_reps=8;target_rir=1-2;weight=62.5;plan_weight=80",
            "рабочий: \(g.planDetail(setNumber: 3) ?? "nil")")
    g.isWarmup = true
    t.check(g.planDetail(setNumber: 3) == "set=3;kind=warmup;day=\(day)", "разминка: \(g.planDetail(setNumber: 3) ?? "nil")")
    g.isWarmup = false
    g.select(exercise: .deadlift)
    t.check(g.planDetail(setNumber: 3) == "set=3;kind=extra;day=\(day)", "вне плана: \(g.planDetail(setNumber: 3) ?? "nil")")
}
