import Foundation

// Каталог упражнений и правка дня на месте.
// Ожидаемые числа посчитаны руками по границам PlanLimits и сеткам снарядов.

func runCatalogTests(_ t: TestRunner) {
    catalogContentTests(t)
    catalogSearchTests(t)
    catalogChoiceTests(t)
    planNumberTests(t)
    dayEditTests(t)
}

private func program(_ exercises: [TrainingExercise] = [.squat]) -> TrainingProgram {
    let day = TrainingDay(id: UUID(), title: "День А", exercises: exercises.map {
        PlannedExercise(id: UUID(), exercise: $0, sets: 3, reps: 8, targetReserve: .oneOrTwo,
                        planWeightKg: $0.weightGrid.planRange.lowerBound)
    })
    return TrainingProgram(days: [day], cycleStart: CycleStart(dayID: day.id, date: Date(timeIntervalSince1970: 0)))
}

private func add(_ item: CatalogExercise, to program: inout TrainingProgram) -> (TrainingExercise, String?) {
    // Те же шаги, что делает экран (iOS/Catalog/ExercisePicker.swift).
    switch program.choice(for: item) {
    case .ready(let exercise): return (exercise, nil)
    case .restore(let exercise): return (exercise, program.restoreExercise(code: exercise.code))
    case .create(let exercise): return (exercise, program.addExercise(exercise))
    }
}

// MARK: - Содержание

private func catalogContentTests(_ t: TestRunner) {
    t.section("Каталог: содержание")
    let items = ExerciseCatalog.items
    let own = items.filter { $0.base == nil }
    t.info("базовых \(items.count - own.count), остальных \(own.count)")
    t.check((20...26).contains(own.count), "кроме базовых от 20 до 26 упражнений: \(own.count)")
    t.check(Set(items.map(\.key)).count == items.count, "ключи не повторяются")
    t.check(Set(items.map { ExerciseCatalog.normalized($0.name) }).count == items.count, "названия не повторяются")
    t.check(Set(items.map(\.sourceID)).count == items.count, "у каждого своя запись в источнике")

    for base in Exercise.allCases {
        let item = ExerciseCatalog.item(key: base.rawValue)
        t.check(item?.name == base.displayName && item?.makeExercise() == TrainingExercise(base),
                "базовое «\(base.displayName)» есть в каталоге и даёт само базовое упражнение")
    }

    // Не перечисляем сотни удачных строк: печатается проверка на свойство, а в ней нарушители.
    func none(_ what: String, _ isBad: (CatalogExercise) -> Bool) {
        let bad = items.filter(isBad).map(\.key)
        t.check(bad.isEmpty, "\(what)\(bad.isEmpty ? "" : ", нарушают: \(bad)")")
    }
    none("у каждого 3-5 шагов") { !(3...5).contains($0.steps.count) }
    none("у каждого 2-3 ошибки") { !(2...3).contains($0.mistakes.count) }
    none("у каждого есть основная мышца") { $0.primary.isEmpty }
    none("мышца названа один раз: основная или помогающая") {
        Set($0.primary + $0.secondary).count != $0.primary.count + $0.secondary.count
    }
    none("ссылка на источник собирается") {
        $0.sourceID.isEmpty || $0.sourceURL?.absoluteString.hasSuffix("/exercises/\($0.sourceID).json") != true
    }
    none("тексты не пустые, в одну строку, без длинного тире, с точкой в конце") { item in
        (item.steps + item.mistakes).contains { text in
            text.count < 10 || text.rangeOfCharacter(from: .newlines) != nil || text.contains("\u{2014}")
                || text.trimmingCharacters(in: .whitespaces) != text || !text.hasSuffix(".")
        }
    }
    none("название проходит проверку своего упражнения") { TrainingExercise.nameError($0.name) != nil }
    none("определение проходит проверку своего упражнения") { $0.makeExercise().validationError != nil }
    none("в названии нет длинного тире") { $0.name.contains("\u{2014}") }
    t.check(Muscle.list([.calves, .glutes, .lowerBack]) == "Икры, ягодицы, поясница" && Muscle.list([]).isEmpty,
            "мышцы списком: «Икры, ягодицы, поясница»")
    t.check(own.allSatisfy { $0.makeExercise().base == nil && $0.makeExercise().code != $0.makeExercise().code },
            "упражнение каталога это обычное своё: код каждый раз новый")

    // Таблица «Упражнения» из docs/research/exercise-sources.md, а не копия каталога:
    // случайная правка мышцы разойдётся с записью источника.
    let sourced: [String: [Muscle]] = [
        "Barbell_Squat": [.quadriceps], "Barbell_Bench_Press_-_Medium_Grip": [.chest],
        "Barbell_Deadlift": [.hamstrings, .glutes, .quadriceps], "Standing_Military_Press": [.shoulders],
        "Front_Barbell_Squat": [.quadriceps], "Leg_Press": [.quadriceps], "Leg_Extensions": [.quadriceps],
        "Lying_Leg_Curls": [.hamstrings], "Dumbbell_Lunges": [.quadriceps], "Romanian_Deadlift": [.hamstrings],
        "Barbell_Hip_Thrust": [.glutes], "Standing_Calf_Raises": [.calves],
        "Pullups": [.lats], "Wide-Grip_Lat_Pulldown": [.lats], "Bent_Over_Barbell_Row": [.middleBack],
        "Seated_Cable_Rows": [.middleBack], "One-Arm_Dumbbell_Row": [.middleBack],
        "Hyperextensions_Back_Extensions": [.lowerBack],
        "Dumbbell_Bench_Press": [.chest], "Barbell_Incline_Bench_Press_-_Medium_Grip": [.chest],
        "Dips_-_Chest_Version": [.chest], "Pushups": [.chest],
        "Dumbbell_Shoulder_Press": [.shoulders], "Side_Lateral_Raise": [.shoulders],
        "Barbell_Curl": [.biceps], "Dumbbell_Bicep_Curl": [.biceps],
        "Triceps_Pushdown": [.triceps], "Lying_Triceps_Press": [.triceps],
        "Hanging_Leg_Raise": [.abdominals], "Cable_Crunch": [.abdominals],
    ]
    none("основные мышцы как в таблице источника") { sourced[$0.sourceID] != $0.primary }
    t.check(sourced.count == items.count, "в таблице источника столько же записей, сколько в каталоге: \(sourced.count)")

    // Числа из таблицы параметров docs/defense/exercise-catalog.md. Проверяется созданное
    // упражнение, а не запись каталога: потеряться они могут по дороге.
    func made(_ key: String) -> TrainingExercise? { ExerciseCatalog.item(key: key)?.makeExercise() }
    for key in ["lateralRaise", "dumbbellCurl"] {
        t.check(made(key)?.weightStepKg == 1 && made(key)?.weightGrid.planRange.lowerBound == 1,
                "«\(made(key)?.name ?? key)»: шаг 1 кг, начинается с 1 кг")
    }
    for key in ["barbellCurl", "lyingTricepsPress"] {
        t.check(made(key)?.barWeightKg == 10 && made(key)?.weightGrid.planRange.lowerBound == 10,
                "«\(made(key)?.name ?? key)»: гриф 10 кг, начинается с 10 кг")
    }
    t.check(made("frontSquat")?.barWeightKg == 20 && made("frontSquat")?.weightGrid.planRange.lowerBound == 20
            && made("frontSquat")?.weightStepKg == 2.5, "у обычной штанги гриф 20 кг и шаг 2,5 кг")

    let grouped = MuscleGroup.allCases.map { group in items.filter { $0.group == group } }
    t.check(grouped.allSatisfy { !$0.isEmpty }, "в каждой группе мышц есть упражнения: \(grouped.map(\.count))")

    t.check(ExerciseCatalog.countingText(isBase: false).contains("не считают") && !ExerciseCatalog.countingText(isBase: true).contains("не считают"),
            "у своих сказано, что часы повторения не считают, у базовых нет")

    // Все сразу помещаются в справочник: предел 50 записей.
    var full = program()
    let refusals = own.compactMap { add($0, to: &full).1 }
    t.check(refusals.isEmpty && full.activeCustomExercises.count == own.count && full.validationError == nil,
            "весь каталог добавляется в программу, она остаётся верной")
    t.check(MuscleGroup.allCases.allSatisfy { full.newCatalogItems(in: $0).isEmpty },
            "добавленные из списка каталога пропали")
    t.check(MuscleGroup.allCases.flatMap { program().newCatalogItems(in: $0) }.count == own.count,
            "в пустой программе показан весь каталог без базовых")
}

// MARK: - Поиск и техника

private func catalogSearchTests(_ t: TestRunner) {
    t.section("Каталог: поиск и техника")
    func keys(_ query: String) -> [String] { ExerciseCatalog.items.filter { ExerciseCatalog.matches(query, $0) }.map(\.key) }
    let all = ExerciseCatalog.items.count
    t.check(keys("").count == all && keys("  ").count == all, "пустой запрос показывает всё")
    t.check(keys("жим лёжа").contains("benchPress") && keys("жим лёжа") == keys("ЖИМ ЛЕЖА"),
            "«жим лёжа» и «ЖИМ ЛЕЖА» находят одно и то же")
    t.check(keys("подъем") == keys("подъём") && Set(keys("подъем")) == ["calfRaise", "hangingLegRaise"],
            "«подъем» находит оба «Подъёма»: \(keys("подъем"))")
    t.check(keys("лёжа жим") == keys("жим лёжа"), "порядок слов не важен")
    t.check(keys("румын") == ["romanianDeadlift"], "часть слова находит упражнение")
    t.check(Set(keys("бицепс гантели")) == ["dumbbellCurl", "dumbbellRow"],
            "мышца и снаряд вместе: \(keys("бицепс гантели"))")
    t.check(keys("жонглирование").isEmpty, "чего нет, того нет")

    let own = TrainingExercise.custom(name: " подтягивания ", equipment: .bodyweight)
    t.check(ExerciseCatalog.technique(for: own)?.key == "pullUps", "техника своего находится по названию")
    t.check(ExerciseCatalog.technique(for: .custom(name: "Подтягивания", equipment: .machine)) == nil,
            "у того же названия с другим снарядом чужая техника не показана")
    t.check(ExerciseCatalog.technique(for: .custom(name: "Моя тяга", equipment: .machine)) == nil,
            "у придуманного упражнения техники нет")
    t.check(ExerciseCatalog.technique(for: .custom(name: "Присед", equipment: .barbell)) == nil,
            "своё упражнение не получает технику базового")
    t.check(TrainingExercise.base.allSatisfy { ExerciseCatalog.technique(for: $0)?.key == $0.code },
            "у базовых техника по коду")
    t.check(ExerciseCatalog.matches("широчайшие", own), "своё с техникой ищется и по мышцам")
}

// MARK: - Добавление

private func catalogChoiceTests(_ t: TestRunner) {
    t.section("Каталог: добавление в программу")
    guard let pullUps = ExerciseCatalog.item(key: "pullUps"), let bench = ExerciseCatalog.item(key: "dumbbellBenchPress"),
          let squat = ExerciseCatalog.item(key: "squat") else {
        t.check(false, "упражнения для проверки есть в каталоге")
        return
    }
    var plan = program()
    t.check(plan.choice(for: squat) == .ready(.squat), "базовое ничего не создаёт")

    let (first, refusal) = add(pullUps, to: &plan)
    t.check(refusal == nil && plan.customExercises.count == 1 && first.name == "Подтягивания" && first.equipment == .bodyweight,
            "первое добавление создаёт своё упражнение")
    let (second, _) = add(pullUps, to: &plan)
    t.check(second == first && plan.customExercises.count == 1, "повторное добавление берёт имеющееся, двойника нет")

    plan.removeExercise(code: first.code)
    t.check(plan.activeCustomExercises.isEmpty && plan.choice(for: pullUps) == .restore(first), "убранное предлагается вернуть")
    let (restored, reason) = add(pullUps, to: &plan)
    t.check(reason == nil && restored.code == first.code && plan.customExercises.count == 1
            && plan.activeCustomExercises.map(\.code) == [first.code],
            "убранное вернулось под прежним кодом: старые записи снова его")

    // Убранный тёзка на другом снаряде.
    var machine = program()
    let assisted = TrainingExercise.custom(name: "Подтягивания", equipment: .machine)
    machine.addExercise(assisted)
    t.check(machine.choice(for: pullUps) == .ready(assisted), "действующее на другом снаряде: берётся оно, название занято")
    machine.removeExercise(code: assisted.code)
    let (fresh, freshReason) = add(pullUps, to: &machine)
    t.check(freshReason == nil && fresh.code != assisted.code && fresh.equipment == .bodyweight
            && machine.activeCustomExercises == [fresh] && machine.validationError == nil,
            "убранные «Подтягивания» в тренажёре не возвращаются вместо своего веса: создано новое")
    machine.removeExercise(code: fresh.code)
    t.check(machine.choice(for: pullUps) == .restore(fresh), "из двух убранных тёзок возвращается тот, что на том же снаряде")

    // Своё без «ё», другим регистром и со своим шагом.
    var mine = program()
    let handmade = TrainingExercise.custom(name: "жим гантелей лежа", equipment: .dumbbell, weightStepKg: 1)
    mine.addExercise(handmade)
    t.check(mine.choice(for: bench) == .ready(handmade), "«жим гантелей лежа» уже есть: берётся оно, со своим шагом")
    t.check(!mine.newCatalogItems(in: .chest).contains { $0.key == bench.key }, "и второй раз в списке его нет")

    // Есть и убранное, и действующее с одним названием: действующее важнее.
    mine.removeExercise(code: handmade.code)
    let newer = TrainingExercise.custom(name: "Жим гантелей лёжа", equipment: .dumbbell)
    mine.addExercise(newer)
    t.check(mine.choice(for: bench) == .ready(newer), "из убранного и действующего берётся действующее")

    var crowded = program()
    for number in 1...PlanLimits.customExercises {
        crowded.addExercise(.custom(name: "Своё \(number)", equipment: .machine))
    }
    let before = crowded
    t.check(add(pullUps, to: &crowded).1 != nil && crowded == before, "справочник полон: причина есть, программа не изменилась")
}

// MARK: - Числа на месте

private func planNumberTests(_ t: TestRunner) {
    t.section("Программа: числа на месте")
    func item(_ exercise: TrainingExercise, _ weight: Double, sets: Int = 3, reps: Int = 8) -> PlannedExercise {
        PlannedExercise(id: UUID(), exercise: exercise, sets: sets, reps: reps, targetReserve: .oneOrTwo, planWeightKg: weight)
    }
    let squat = item(.squat, 80)
    t.check(squat.stepped(.sets, up: true)?.sets == 4 && squat.stepped(.reps, up: false)?.reps == 7, "подходы и повторения меняются на 1")
    t.check(squat.stepped(.weight, up: true)?.planWeightKg == 82.5 && squat.stepped(.weight, up: false)?.planWeightKg == 77.5,
            "вес штанги на 2,5 кг: 77,5 и 82,5 вокруг 80")
    var other = squat
    other.planWeightKg = 82.5
    t.check(squat.stepped(.weight, up: true) == other, "меняется только выбранное число")

    t.check(item(.squat, 20).stepped(.weight, up: false) == nil && item(.squat, 300).stepped(.weight, up: true) == nil,
            "штанга не легче грифа 20 и не тяжелее 300 кг")
    t.check(item(.squat, 80, sets: 1).stepped(.sets, up: false) == nil && item(.squat, 80, sets: 10).stepped(.sets, up: true) == nil,
            "подходов от 1 до 10")
    t.check(item(.squat, 80, reps: 1).stepped(.reps, up: false) == nil && item(.squat, 80, reps: 50).stepped(.reps, up: true) == nil,
            "повторений от 1 до 50")

    let curls = TrainingExercise.custom(name: "Сгибания", equipment: .dumbbell, weightStepKg: 2)
    t.check(item(curls, 2).stepped(.weight, up: false) == nil && item(curls, 2).stepped(.weight, up: true)?.planWeightKg == 4,
            "гантель: наименьший вес одна ступень, 2 кг")
    let pullUps = TrainingExercise.custom(name: "Подтягивания", equipment: .bodyweight)
    t.check(item(pullUps, 0).stepped(.weight, up: false) == nil && item(pullUps, 0).stepped(.weight, up: true)?.planWeightKg == 2.5,
            "свой вес: от 0, груз добавляется по 2,5 кг")
    let ez = TrainingExercise.custom(name: "Сгибание со штангой", equipment: .barbell, barWeightKg: 10)
    t.check(item(ez, 12.5).stepped(.weight, up: false)?.planWeightKg == 10 && item(ez, 10).stepped(.weight, up: false) == nil,
            "гриф 10 кг: вниз до 10 и не ниже")

    // Каждая ступень обязана пройти проверку программы: правка записывается сразу.
    let isValid = [TrainingExercise.squat, curls, pullUps, ez].allSatisfy { exercise in
        var current: PlannedExercise? = item(exercise, exercise.weightGrid.planRange.lowerBound)
        var last = 0.0
        while let now = current {
            guard PlanLimits.isPlanWeight(now.planWeightKg, for: exercise) else { return false }
            last = now.planWeightKg
            current = now.stepped(.weight, up: true)
        }
        return last == exercise.weightGrid.planRange.upperBound
    }
    t.check(isValid, "от наименьшего до наибольшего веса все ступени верны, верх достигается")

    t.check(squat.display(.sets) == ("3", "подх.") && squat.display(.reps) == ("8", "повт.") && squat.display(.weight) == ("80", "кг"),
            "числа с единицами: 3 подх., 8 повт., 80 кг")
    t.check(item(pullUps, 0).display(.weight) == ("свой вес", nil), "без груза написано «свой вес», а не 0 кг")
    t.check(PlanNumber.weight.title(.squat) == "Присед, вес по плану"
            && PlanNumber.weight.title(curls) == "Сгибания, вес одной гантели"
            && PlanNumber.sets.title(.squat) == "Присед, подходы", "подпись панели говорит, что значит число")
    t.check(squat.spoken(.sets) == "3 подхода" && squat.spoken(.reps) == "8 повторений" && squat.spoken(.weight) == "80 килограммов",
            "вслух: 3 подхода, 8 повторений, 80 килограммов")
}

// MARK: - День

private func dayEditTests(_ t: TestRunner) {
    t.section("Программа: состав дня")
    var day = TrainingDay(id: UUID(), title: "День 3", exercises: [])
    t.check(day.add(.squat, scheme: (sets: 4, reps: 10)) == nil && day.validationError == nil,
            "первое упражнение делает пустой день верным")
    t.check(day.exercises[0].sets == 4 && day.exercises[0].reps == 10 && day.exercises[0].planWeightKg == 20,
            "в пустой день: схема анкеты и пустой гриф 20 кг")
    day.exercises[0].sets = 2
    day.exercises[0].reps = 5
    day.add(.benchPress, scheme: (sets: 4, reps: 10))
    t.check(day.exercises[1].sets == 2 && day.exercises[1].reps == 5, "следующее берёт схему соседа: 2 × 5")

    let two = day
    t.check(day.add(.squat, scheme: (sets: 3, reps: 8)) != nil && day == two, "повтор в дне: отказ, день не изменился")
    let ids = day.exercises.map(\.id)
    t.check(!day.move(id: ids[0], up: true) && !day.move(id: ids[1], up: false) && day == two, "первое не поднять, последнее не опустить")
    t.check(day.move(id: ids[1], up: true) && day.exercises.map(\.id) == [ids[1], ids[0]], "«Выше» меняет местами с соседом")
    t.check(day.move(id: ids[1], up: false) && day == two, "«Ниже» возвращает обратно")

    for number in 3...PlanLimits.exercisesPerDay.upperBound {
        day.add(.custom(name: "Своё \(number)", equipment: .machine), scheme: (sets: 3, reps: 8))
    }
    let full = day
    t.check(full.exercises.count == 10 && full.validationError == nil, "в дне помещается 10 упражнений")
    t.check(day.add(.deadlift, scheme: (sets: 3, reps: 8)) != nil && day == full, "одиннадцатое не добавляется")
}
