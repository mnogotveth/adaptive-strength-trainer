import Foundation

// Плановый вес после тренировки.
//
// Записи строятся тем же ходом тренировки, что на часах (`WorkoutGuide`), и проходят через
// CSV и meta.json: проверяется весь путь от отметки «3+» до нового числа в программе.
// Ожидаемые веса посчитаны вручную, расчёт в комментариях. Все они лежат на сетке с шагом,
// кратным 0,25 кг, поэтому сравниваются точно.

private let start = Date(timeIntervalSince1970: 1_768_204_800)
private func date(_ day: Double) -> Date { start.addingTimeInterval(day * 86_400) }

private func item(_ exercise: TrainingExercise, _ weight: Double, reps: Int = 8, sets: Int = 3) -> PlannedExercise {
    PlannedExercise(id: UUID(), exercise: exercise, sets: sets, reps: reps, targetReserve: .oneOrTwo, planWeightKg: weight)
}

private func program(_ days: [[PlannedExercise]]) -> TrainingProgram {
    let days = days.enumerated().map { TrainingDay(id: UUID(), title: "День \($0.offset + 1)", exercises: $0.element) }
    var program = TrainingProgram(days: days, cycleStart: CycleStart(dayID: days[0].id, date: start))
    for exercise in days.flatMap(\.exercises).map(\.exercise) where exercise.base == nil { program.addExercise(exercise) }
    return program
}

/// Один подход: вес nil значит «как предложили часы», повторения nil значит «сколько задано».
private struct Did {
    var weight: Double?
    var reps: Int?
    var rir: Recording.RepsInReserve

    init(_ rir: Recording.RepsInReserve) { self.rir = rir }

    init(_ weight: Double?, _ reps: Int?, _ rir: Recording.RepsInReserve) {
        (self.weight, self.reps, self.rir) = (weight, reps, rir)
    }
}

/// Тренировка по дню программы, как её записали бы часы.
private func workout(_ program: TrainingProgram, day: Int = 0, at when: Date, readiness: TodayReadiness = .notCalculated,
                     _ sets: [String: [Did]], warmup: Bool = false, hasEvents: Bool = true) -> Recording.SessionOverview {
    let day = program.days[day]
    var guide = WatchFlow.WorkoutGuide(assignment: DayAssignment.make(day: day, readiness: readiness, now: when))
    var rows: [Recording.SetRow] = []
    var events: [Recording.EventRow] = []
    func add(_ exercise: TrainingExercise, _ did: Did, isWarmup: Bool = false) {
        guide.select(exercise: exercise)
        guide.isWarmup = isWarmup
        let number = rows.count + 1, time = Double(number) * 180
        events.append(Recording.EventRow(t: time, kind: .setPlan, detail: guide.planDetail(setNumber: number) ?? ""))
        let step = did.weight.map(exercise.weightGrid.step(kg:)) ?? guide.weightStep
        let reps = did.reps ?? guide.target?.reps ?? 5
        rows.append(Recording.SetRow(setNumber: number, exercise: exercise.code, weightKg: exercise.weightGrid.kg(step: step),
                                     tStart: time, tEnd: time + 30, repsCounted: nil, repsActual: reps, rir: did.rir))
        guide.setSaved(WatchFlow.SetLabel(exercise: exercise, weightStep: step, reps: reps, rir: did.rir))
    }
    for planned in day.exercises {
        let done = sets[planned.exercise.code] ?? []
        // Разминка: пустой гриф и «3+». Попади она в расчёт, план бы изменился.
        if warmup, !done.isEmpty { add(planned.exercise, Did(planned.exercise.weightGrid.planRange.lowerBound, 5, .threeOrMore), isWarmup: true) }
        for did in done { add(planned.exercise, did) }
    }
    return overview(at: when, sets: Recording.csvData(rows), events: hasEvents ? Recording.csvData(events) : nil)
}

/// Как на диске: имя файла есть в meta.json, даже если сам он ещё не пришёл.
private func overview(at when: Date, sets: Data, events: Data?, eventsBytes: Int? = nil) -> Recording.SessionOverview {
    let folder = "session-\(Int(when.timeIntervalSince1970))"
    let meta = Recording.Meta(
        formatVersion: Recording.formatVersion, sessionID: UUID(), folderName: folder, timeZoneIdentifier: "Europe/Moscow",
        startAnchor: Recording.ClockAnchor(date: when, systemUptime: 1000), requestedMotionHz: 100,
        files: [Recording.FileInfo(name: Recording.FileName.motion, bytes: 9_000_000, rows: 1, skippedRows: 0),
                Recording.FileInfo(name: Recording.FileName.sets, bytes: sets.count, rows: 1, skippedRows: 0),
                Recording.FileInfo(name: Recording.FileName.events, bytes: eventsBytes ?? events?.count ?? 1, rows: 1, skippedRows: 0)])
    var files = [Recording.FileName.sets: sets.count]
    if let events { files[Recording.FileName.events] = events.count }
    return Recording.sessionOverview(folderName: folder, metaData: try? Recording.encodeMeta(meta), setsData: sets,
                                     eventsData: events, files: files)
}

private func loads(_ program: TrainingProgram, day: Int = 0) -> [PlanLoad] { program.days[day].exercises.map(\.load) }
private func load(_ weight: Double, _ reps: Int) -> PlanLoad { PlanLoad(weightKg: weight, reps: reps) }
private func text(_ load: PlanLoad) -> String { "\(WeightText.kilograms(load.weightKg)) × \(load.reps)" }
private let journal0 = PlanUpdateJournal.start(records: [], now: start)

private let squat = TrainingExercise.squat.code
private let bench = TrainingExercise.benchPress.code

func runPlanUpdateTests(_ t: TestRunner) {
    singleTests(t)
    loweredTargetTests(t)
    readinessAndEditTests(t)
    progressionTests(t)
    equipmentTests(t)
    orderTests(t)
    blockTests(t)
    do { try journalTests(t) } catch { t.check(false, "журнал: неожиданная ошибка \(error)") }
    seriesTests(t)
}

// MARK: - Одна тренировка

private func singleTests(_ t: TestRunner) {
    t.section("План после тренировки: одна тренировка")

    func expect(_ planned: PlannedExercise, _ sets: [Did], _ expected: PlanLoad, _ reason: PlanChange.Reason?, _ name: String,
                warmup: Bool = false) {
        let before = program([[planned]])
        let result = PlanUpdate.apply([workout(before, at: date(1), [planned.exercise.code: sets], warmup: warmup)], to: before,
                                      journal: journal0, now: date(2))
        let got = loads(result.program)[0]
        t.check(got == expected && result.journal.changes.first?.reason == reason
                    && result.journal.changes.count == (reason == nil ? 0 : 1) && result.program.validationError == nil,
                "\(name): \(text(planned.load)) → \(text(got)), ожидалось \(text(expected))"
                    + (reason.map { ", причина \($0.rawValue)" } ?? ", без изменения"))
    }
    let s80 = item(.squat, 80)

    // 80 · 1,04 = 83,2; ступени 82,5 и 85, ближе 82,5.
    expect(s80, Array(repeating: Did(80, 8, .threeOrMore), count: 3), load(82.5, 8), .easier, "все подходы 80 кг, «3+»")
    expect(s80, Array(repeating: Did(80, 8, .oneOrTwo), count: 3), load(80, 8), nil, "запас в цели")
    // e = 8 − (8 + 1) = −1, до двух повторений между тренировками прощается.
    expect(s80, Array(repeating: Did(80, 8, .zero), count: 3), load(80, 8), nil, "«0», но всё сделано")
    // e = 5 − 9 = −4, минус прощённые 2: −2, 80 · 0,92 = 73,6, вниз до 72,5.
    expect(s80, [Did(80, 8, .oneOrTwo), Did(80, 8, .zero), Did(80, 5, .zero)], load(72.5, 8), .missedReps, "«0», сделано 5 из 8")
    // Часы сами вели вверх: 80 → 82,5 → 85 (82,5 · 1,04 = 85,8). После 85: 88,4, ближе 87,5.
    expect(s80, [Did(.threeOrMore), Did(.threeOrMore), Did(.threeOrMore)], load(87.5, 8), .easier, "вес рос и по ходу тренировки")
    // Часы сняли по ступени после первых двух подходов: 80 → 77,5 (76,8) → 75 (74,4). Последний прощён.
    expect(s80, [Did(.zero), Did(.zero), Did(.zero)], load(75, 8), .harder, "вес снижался по ходу тренировки")
    // Последний подход в цели на 82,5: план берёт этот вес, но «легко» было не в нём.
    expect(s80, [Did(80, 8, .threeOrMore), Did(82.5, 8, .oneOrTwo), Did(82.5, 8, .oneOrTwo)], load(82.5, 8), .lastSet,
           "последний подход на 82,5 в цели")
    expect(s80, [Did(80, 8, .zero), Did(70, 8, .oneOrTwo), Did(70, 8, .threeOrMore)], load(72.5, 8), .lastSet,
           "план ниже, но последний подход лёгкий: «легко» не пишем")

    expect(s80, Array(repeating: Did(80, 8, .threeOrMore), count: 2), load(80, 8), nil, "два подхода из трёх: не повышаем")
    expect(s80, [Did(80, 5, .zero)], load(72.5, 8), .missedReps, "один подход из трёх: снижать можно")
    // На пустом грифе «легко» это повторение, и его за неполную тренировку тоже нет.
    expect(item(.squat, 20), Array(repeating: Did(20, 8, .threeOrMore), count: 2), load(20, 8), nil,
           "два подхода из трёх на грифе: повторений не добавляем")
    // Четвёртый, лишний подход лёгким весом: без отсечки план упал бы до 42,5.
    expect(s80, Array(repeating: Did(80, 8, .oneOrTwo), count: 3) + [Did(40, 8, .threeOrMore)], load(80, 8), nil,
           "лишний лёгкий подход в конце не считается")
    expect(s80, Array(repeating: Did(80, 8, .oneOrTwo), count: 3), load(80, 8), nil, "разминка с «3+» не считается", warmup: true)
    expect(s80, Array(repeating: Did(80, 8, .threeOrMore), count: 2), load(80, 8), nil, "разминка не идёт за третий подход", warmup: true)
    expect(s80, [], load(80, 8), nil, "подходов нет")
    // 300 · 1,04 = 312, а колёсико кончается на 300.
    expect(item(.squat, 300), Array(repeating: Did(300, 8, .threeOrMore), count: 3), load(300, 8), nil, "верх колёсика")
    // Новичок с пустого грифа сам поставил 60: план берёт то, что он поднял.
    expect(item(.squat, 20), Array(repeating: Did(60, 8, .oneOrTwo), count: 3), load(60, 8), .lastSet, "первая тренировка: с грифа сразу на 60")

    // Подход без подписи: сеанс оборвался, и сколько сделано, неизвестно.
    let before = program([[s80]])
    var unsigned = workout(before, at: date(1), [squat: Array(repeating: Did(80, 8, .threeOrMore), count: 3)])
    unsigned.sets?[2].rir = nil
    t.check(PlanUpdate.apply([unsigned], to: before, journal: journal0, now: date(2)).program == before,
            "третий подход не подписан: считается несделанным, вес не растёт")
}

// MARK: - Часы снизили повторения

/// Ниже пустого грифа, самой лёгкой гантели и своего веса снижать вес некуда, и часы между
/// подходами снижают цель повторений. Подходы без чисел сделаны ровно так, как просили часы.
private func loweredTargetTests(_ t: TestRunner) {
    t.section("План после тренировки: часы снизили повторения")
    let curls = TrainingExercise.custom(name: "Сгибания", equipment: .dumbbell)
    let pullUps = TrainingExercise.custom(name: "Подтягивания", equipment: .bodyweight)

    func expect(_ planned: PlannedExercise, _ sets: [Did], asked: [Int]? = nil, _ expected: PlanLoad,
                _ reason: PlanChange.Reason?, missed: Int = 0, _ name: String) {
        let before = program([[planned]])
        let record = workout(before, at: date(1), [planned.exercise.code: sets])
        let result = PlanUpdate.apply([record], to: before, journal: journal0, now: date(2))
        let got = loads(result.program)[0], change = result.journal.changes.first
        let targets = (record.sets ?? []).compactMap { record.plans[$0.setNumber]?.targetReps }
        t.check(got == expected && change?.reason == reason && (change?.missedReps ?? 0) == missed && (asked ?? targets) == targets,
                "\(planned.exercise.name), \(name): часы просили \(targets), \(text(planned.load)) → \(text(got)), "
                    + (change.map { "причина \($0.reason.rawValue), нехватка \($0.missedReps)" } ?? "без изменения"))
    }
    let zero = Did(.zero)

    // Всё сделано, как просили часы: минус одно повторение, «было тяжело», не хватило нуля.
    // Ответ не зависит от числа подходов. 22,5 · 0,96 = 21,6 и 12 · 0,96 = 11,5 до ступени не доходят.
    for (exercise, weight) in [(TrainingExercise.squat, 20.0), (.squat, 22.5), (curls, 2), (curls, 12), (pullUps, 0), (pullUps, 10)] {
        for count in 2...5 {
            expect(item(exercise, weight, sets: count), Array(repeating: zero, count: count), asked: Array([8, 7, 6, 5, 4].prefix(count)),
                   load(weight, 7), .harder, "\(count) подх. «0» по заданию")
        }
    }
    // Один подход «0»: часы ничего не снижали, одно повторение прощается, как на 80 кг.
    expect(item(.squat, 20, sets: 1), [zero], asked: [8], load(20, 8), nil, "1 подход «0»")
    // Человек сам добавил 10 кг и недоделал: о плане без груза это не говорит, снимается одно, а не пять.
    expect(item(pullUps, 0, sets: 2), [zero, Did(10, 3, .zero)], asked: [8, 7], load(0, 7), .harder, "груз тяжелее планового")
    // Просили 3, сделано 6 с запасом: сверх сниженной цели это не «легко», программные 8 так и не показаны.
    expect(item(.squat, 30, sets: 6), Array(repeating: zero, count: 5) + [Did(30, 6, .oneOrTwo)], asked: [8, 7, 6, 5, 4, 3],
           load(30, 7), .harder, "сделано больше сниженной цели")
    let bar = item(.squat, 20), body = item(pullUps, 0)
    // 8 программных повторений сделаны вопреки сниженной цели: программа по силам.
    expect(bar, Array(repeating: Did(20, 8, .zero), count: 3), asked: [8, 7, 7], load(20, 8), nil, "все 8 вопреки снижению")
    // 7 и ещё до 2 это до 9, то есть 8 с запасом 1: в цели. 6 и от 3 это от 9, тоже в цели.
    expect(bar, [zero, Did(.oneOrTwo), Did(.oneOrTwo)], asked: [8, 7, 7], load(20, 8), nil, "7 с запасом 1-2")
    expect(bar, [zero, zero, Did(.threeOrMore)], asked: [8, 7, 6], load(20, 8), nil, "6 с запасом 3+")
    // 6 и ещё до 2 это до 8, меньше 9.
    expect(bar, [zero, zero, Did(.oneOrTwo)], asked: [8, 7, 6], load(20, 7), .harder, "6 с запасом 1-2")
    // Нехватка первого подхода настоящая: 5 из 8, e = −4, после прощения −2. Гриф снимает одно, свой вес оба.
    let failed = [Did(nil, 5, .zero), zero, zero]
    expect(bar, failed, asked: [8, 7, 6], load(20, 7), .missedReps, missed: 3, "первый подход 5 из 8")
    // Свой вес часы снижают на всю нехватку: 8 − 4 = 4, после «0» ещё на одно, 3.
    expect(body, failed, asked: [8, 4, 3], load(0, 6), .missedReps, missed: 3, "первый подход 5 из 8")
    // Просили 7, сделано 3: не хватило 4, а не 5. e = −4 − 1 + 2 = −3.
    expect(body, [zero, Did(nil, 3, .zero)], asked: [8, 7], load(0, 5), .missedReps, missed: 4, "второй подход 3 из 7")
    // Цель упала из-за лишних 20 кг: о плане без груза это не говорит.
    expect(body, [Did(20, 8, .zero), Did(0, 7, .zero), Did(0, 6, .zero)], asked: [8, 7, 6], load(0, 8), nil, "первый подход с +20")
    // Плановые 30 кг, на 5 из 7 часы сняли и вес: e = 5 − 8 = −3, 30 · 0,88 = 26,4, вниз до 25. Повторения второй раз не снимаются.
    expect(item(.squat, 30), [zero, Did(nil, 5, .zero), zero], asked: [8, 7, 7], load(25, 8), .harder, "часы сняли и повторения, и вес")
    // Последние подходы на 25 кг 8 повторений не показали: вес из них в план не идёт.
    expect(bar, [zero, Did(25, 7, .zero), Did(25, 6, .zero)], load(20, 8), nil, "после снижения сам взял 25 кг")
}

// MARK: - Облегчённый день и правки пользователя

private func readinessAndEditTests(_ t: TestRunner) {
    t.section("План после тренировки: облегчённый день и правка руками")
    let easy = Array(repeating: Did(.threeOrMore), count: 3)
    let hard = Array(repeating: Did(nil, 3, .zero), count: 3)
    let before = program([[item(.squat, 80), item(.benchPress, 20)], [item(.squat, 100)]])
    func apply(_ record: Recording.SessionOverview, to program: TrainingProgram) -> PlanUpdate {
        PlanUpdate.apply([record], to: program, journal: journal0, now: date(2))
    }

    let yellow = TodayReadiness.zone(.yellow, multiplier: 0.75)
    for (sets, name) in [(easy, "«3+»"), (hard, "«0» и 3 из 8")] {
        let light = workout(before, at: date(1), readiness: yellow, [squat: sets, bench: sets])
        t.check(light.plans.values.contains(where: \.isLight) && apply(light, to: before).program == before,
                "жёлтый день, \(name): план прежний")
    }
    // Пустой гриф снижать некуда (15 → 20), и сам по себе жим облегчённым не выглядит.
    let light = workout(before, at: date(1), readiness: yellow, [squat: [Did(.oneOrTwo)], bench: easy])
    t.check(light.plans.values.contains { !$0.isLight } && apply(light, to: before).program == before,
            "жёлтый день, жим с пустым грифом: облегчён весь день, а не одно упражнение")

    let record = workout(before, at: date(1), [squat: Array(repeating: Did(80, 8, .threeOrMore), count: 3)])
    let plain = apply(record, to: before)
    t.check(loads(plain.program) == [load(82.5, 8), load(20, 8)] && loads(plain.program, day: 1) == [load(100, 8)],
            "присед стоит в двух днях: меняется день из записи")

    for (name, edit) in [
        ("вес", { $0.planWeightKg = 90 }), ("повторения", { $0.reps = 5 }), ("целевой запас", { $0.targetReserve = .zero }),
    ] as [(String, (inout PlannedExercise) -> Void)] {
        var edited = before
        edit(&edited.days[0].exercises[0])
        t.check(apply(record, to: edited).program == edited, "после тренировки пользователь сменил \(name): его правка главнее")
    }
    var removed = before
    removed.days.removeFirst()
    let gone = apply(record, to: removed)
    t.check(gone.program == removed && gone.journal.processed == [record.folderName], "день удалён: план прежний, запись учтена")
    removed = before
    removed.days[0].exercises.removeFirst()
    t.check(apply(record, to: removed).program == removed, "упражнение убрано из дня: план прежний")

    var free = record
    free.plans = [:]
    t.check(apply(free, to: before).program == before, "свободная тренировка без плана: план прежний")
    // Подход начат как присед, а подписан жимом: задание приседа жиму не указ.
    var relabeled = record
    for index in 0..<3 { relabeled.sets?[index].exercise = bench }
    t.check(apply(relabeled, to: before).program == before, "упражнение сменили в подписи: чужое задание не применяется")
}

// MARK: - Двойная прогрессия

private func progressionTests(_ t: TestRunner) {
    t.section("План после тренировки: повторения, потом вес")

    /// Тренировки подряд, каждая с последним подходом `rir` по весу плана.
    func run(_ exercise: TrainingExercise, _ weight: Double, reps: Int = 8, _ marks: [(Int?, Recording.RepsInReserve)])
        -> (path: [PlanLoad], last: PlanUpdate) {
        let first = program([[item(exercise, weight, reps: reps)]])
        var state = PlanUpdate(program: first, journal: journal0)
        var path: [PlanLoad] = []
        for (index, mark) in marks.enumerated() {
            let planned = loads(state.program)[0]
            let sets = Array(repeating: Did(planned.weightKg, mark.0 ?? planned.reps, mark.1), count: 3)
            let record = workout(state.program, at: date(Double(index) + 1), [exercise.code: sets])
            state = PlanUpdate.apply([record], to: state.program, journal: state.journal, now: date(Double(index) + 1.5))
            path.append(loads(state.program)[0])
        }
        return (path, state)
    }
    func expect(_ got: [PlanLoad], _ expected: [PlanLoad], _ name: String) {
        t.check(got == expected, "\(name): \(got.map(text).joined(separator: " → ")), ожидалось \(expected.map(text).joined(separator: " → "))")
    }
    let up: (Int?, Recording.RepsInReserve) = (nil, .threeOrMore)

    // 20 · 1,04 = 20,8, меньше половины ступени: растут повторения. Третье повышение: ступень.
    // На 22,5 то же самое (23,4, до половины ступени 23,75 не хватает).
    let bar = run(.squat, 20, Array(repeating: up, count: 6))
    expect(bar.path, [load(20, 9), load(20, 10), load(22.5, 8), load(22.5, 9), load(22.5, 10), load(25, 8)], "с пустого грифа, шесть раз «3+»")
    t.check(bar.last.journal.baseReps.isEmpty, "повторения вернулись к исходным: помнить нечего")
    // 5 из 9, «0»: e = 5 − 10 = −5, остаётся −3; на грифе снимается одно повторение.
    expect(run(.squat, 20, [up, (5, .zero), (5, .zero), up, up, up, up]).path,
           [load(20, 9), load(20, 8), load(20, 7), load(20, 8), load(20, 9), load(20, 10), load(22.5, 8)],
           "вниз и обратно: исходные повторения остаются 8")
    // 27,5 × 9, сделано 10 «3+»: e = 13 − 11 = 2, 27,5 · 1,08 = 29,7, это уже ступень 30.
    expect(run(.squat, 27.5, [up, (10, .threeOrMore)]).path, [load(27.5, 9), load(30, 8)], "вес вырос раньше третьего раза: повторения исходные")
    // 30 × 9, сделано 5 «0»: e = −5, −3, 30 · 0,88 = 26,4, вниз до 25. Повторения те же.
    expect(run(.squat, 30, [up, (5, .zero)]).path, [load(30, 9), load(25, 9)], "вес снизился: повторения не трогаем")
    // Верх границы повторений: 51 в программе быть не может, сразу ступень.
    expect(run(.squat, 20, reps: 50, [up]).path, [load(22.5, 50)], "50 повторений: сразу ступень веса")

    // Пользователь сам поставил 6 повторений: теперь исходные 6, предел 8.
    var edited = run(.squat, 20, [up, up]).last
    t.check(loads(edited.program) == [load(20, 10)] && edited.journal.baseReps.first?.baseReps == 8, "перед правкой 20 × 10, исходные 8")
    edited.program.days[0].exercises[0].reps = 6
    var path: [PlanLoad] = []
    for index in 0..<3 {
        let day = 10 + Double(index)
        let sets = Array(repeating: Did(20, loads(edited.program)[0].reps, .threeOrMore), count: 3)
        edited = PlanUpdate.apply([workout(edited.program, at: date(day), [squat: sets])], to: edited.program,
                                  journal: edited.journal, now: date(day + 0.5))
        path.append(loads(edited.program)[0])
    }
    expect(path, [load(20, 7), load(20, 8), load(22.5, 6)], "пользователь поставил 6 повторений: исходные 6")
}

// MARK: - Снаряды

private func equipmentTests(_ t: TestRunner) {
    t.section("План после тренировки: гантели, тренажёр, свой вес")
    let curls = TrainingExercise.custom(name: "Сгибания", equipment: .dumbbell)
    let pulldown = TrainingExercise.custom(name: "Тяга блока", equipment: .machine)
    let pullUps = TrainingExercise.custom(name: "Подтягивания", equipment: .bodyweight)

    func expect(_ exercise: TrainingExercise, _ planned: PlanLoad, _ did: Did, _ expected: PlanLoad, _ name: String) {
        let before = program([[item(exercise, planned.weightKg, reps: planned.reps)]])
        let record = workout(before, at: date(1), [exercise.code: Array(repeating: did, count: 3)])
        let after = PlanUpdate.apply([record], to: before, journal: journal0, now: date(2)).program
        t.check(loads(after)[0] == expected && after.validationError == nil,
                "\(exercise.name), \(name): \(text(planned)) → \(text(loads(after)[0])), ожидалось \(text(expected))")
    }
    // Шаг гантелей 2 кг: 30 · 1,04 = 31,2, ближе 32. 12 · 1,04 = 12,48, меньше половины ступени.
    expect(curls, load(30, 8), Did(30, 8, .threeOrMore), load(32, 8), "«3+»")
    expect(curls, load(12, 8), Did(12, 8, .threeOrMore), load(12, 9), "«3+»")
    expect(curls, load(100, 8), Did(100, 8, .threeOrMore), load(100, 8), "верх колёсика")
    // Шаг тренажёра 5 кг: 70 · 1,04 = 72,8, ближе 75; 40, 4 из 8 «0»: e = −5, −3, 35,2, вниз до 35.
    expect(pulldown, load(70, 8), Did(70, 8, .threeOrMore), load(75, 8), "«3+»")
    expect(pulldown, load(40, 8), Did(40, 4, .zero), load(35, 8), "4 из 8, «0»")
    // Свой вес: только повторения. e = 5 − 9 = −4, прощены 2, снимается 2.
    expect(pullUps, load(10, 8), Did(10, 8, .threeOrMore), load(10, 9), "«3+»")
    expect(pullUps, load(0, 8), Did(0, 5, .zero), load(0, 6), "5 из 8, «0»")
    expect(pullUps, load(0, 50), Did(0, 50, .threeOrMore), load(0, 50), "верх границы повторений")
    expect(pullUps, load(0, 1), Did(0, 0, .zero), load(0, 1), "низ границы повторений")
    expect(pullUps, load(10, 8), Did(0, 8, .threeOrMore), load(10, 8), "«3+» без груза при плане +10")
    expect(pullUps, load(10, 8), Did(20, 5, .zero), load(10, 8), "«0» с +20 при плане +10")
    expect(pullUps, load(10, 8), Did(0, 5, .zero), load(10, 6), "«0» даже без груза: повторений меньше, груз прежний")

    // Свой вес растёт повторениями без возврата: ступени веса, в которую их превратить, нет.
    var state = PlanUpdate(program: program([[item(pullUps, 0)]]), journal: journal0)
    for day in 1...5 {
        let record = workout(state.program, at: date(Double(day)), [pullUps.code: Array(repeating: Did(.threeOrMore), count: 3)])
        state = PlanUpdate.apply([record], to: state.program, journal: state.journal, now: date(Double(day) + 0.5))
    }
    t.check(loads(state.program) == [load(0, 13)] && state.journal.baseReps.isEmpty, "свой вес, пять раз «3+»: 8 → 13 повторений")
}

// MARK: - Порядок записей и повторный вызов

private func orderTests(_ t: TestRunner) {
    t.section("План после тренировки: каждая запись один раз")
    let easy = Array(repeating: Did(80, 8, .threeOrMore), count: 3)
    let before = program([[item(.squat, 80)], [item(.benchPress, 80)]])
    let first = workout(before, at: date(1), [squat: easy])

    let started = PlanUpdate.apply([first], to: before, journal: nil, now: date(2))
    t.check(started.program == before && started.journal.changes.isEmpty && started.journal.processed == [first.folderName],
            "первый запуск: старые тренировки план не меняют")
    t.check(PlanUpdate.apply([first], to: before, journal: started.journal, now: date(3)).program == before, "и при втором запуске тоже")
    let late = workout(before, at: date(1.5), [squat: easy])
    t.check(PlanUpdate.apply([first, late], to: before, journal: started.journal, now: date(3)).program == before,
            "тренировка до первого запуска пришла с часов позже: план прежний")

    let once = PlanUpdate.apply([first], to: before, journal: journal0, now: date(2))
    t.check(loads(once.program) == [load(82.5, 8)], "новая запись: 82,5 × 8")
    t.check(PlanUpdate.apply([first], to: once.program, journal: once.journal, now: date(3)) == once, "повторный вызов ничего не меняет")
    // Даже если вернуть прежний вес руками: запись уже учтена.
    t.check(PlanUpdate.apply([first], to: before, journal: once.journal, now: date(3)).program == before, "учтённая запись не применяется снова")

    let second = workout(once.program, at: date(3), [squat: Array(repeating: Did(82.5, 4, .zero), count: 3)])
    let older = workout(before, at: date(2), [squat: easy])
    // e = 4 − 9 = −5, −3: 82,5 · 0,88 = 72,6, вниз до 72,5.
    let newest = PlanUpdate.apply([second, first], to: once.program, journal: once.journal, now: date(4))
    t.check(loads(newest.program) == [load(72.5, 8)], "вторая тренировка: 72,5 × 8")
    var back = newest.program
    back.days[0].exercises[0].planWeightKg = 80
    let stale = PlanUpdate.apply([older], to: back, journal: newest.journal, now: date(5))
    t.check(stale.program == back && stale.journal.processed.contains(older.folderName) && stale.journal.changes == newest.journal.changes,
            "запись пришла позже более новой: план и блок прежние")

    // Обе записи разом, в списке сначала новая (так их отдаёт хранилище). Обратный порядок
    // объявил бы первую опоздавшей.
    let other = workout(before, day: 1, at: date(2), [bench: easy])
    let both = PlanUpdate.apply([other, first], to: before, journal: journal0, now: date(3))
    t.check(loads(both.program) == [load(82.5, 8)] && loads(both.program, day: 1) == [load(82.5, 8)] && both.journal.changes.count == 2,
            "две записи не по порядку: учтены обе, в блоке обе")
    t.check(both.journal.processedUntil == date(2), "граница по времени: начало самой новой")

    // events.csv ещё не пришёл: неизвестно ни задание, ни облегчён ли день.
    let partial = workout(before, at: date(1), [squat: easy], hasEvents: false)
    let waiting = PlanUpdate.apply([partial], to: before, journal: journal0, now: date(2))
    t.check(waiting.program == before && waiting.journal == journal0, "нет events.csv: запись ждёт")
    t.check(first.state == .incomplete && PlanUpdate.apply([first], to: before, journal: waiting.journal, now: date(3)).program == once.program,
            "запись дополнилась (без motion.csv): план изменился")
    let sets = Recording.csvData(first.sets ?? [])
    let events = Recording.csvData([Recording.EventRow(t: 0, event: "session_start")])
    t.check(!PlanUpdate.isReady(overview(at: date(1), sets: sets, events: events, eventsBytes: 5000)), "events.csv короче, чем в meta.json: запись ждёт")
    t.check(!PlanUpdate.isReady(overview(at: date(1), sets: sets, events: Data("мусор\n".utf8))), "events.csv не разбирается: это не свободная тренировка")
    t.check(!PlanUpdate.isReady(Recording.sessionOverview(folderName: "x", metaData: nil, setsData: sets, eventsData: events,
                                                          files: [Recording.FileName.sets: sets.count, Recording.FileName.events: events.count])),
            "нет meta.json: неизвестно, когда была тренировка")

    let empty = overview(at: date(2), sets: Recording.csvData([Recording.SetRow]()), events: events)
    let kept = PlanUpdate.apply([first, empty], to: once.program, journal: once.journal, now: date(3))
    t.check(kept.journal.changes == once.journal.changes && kept.journal.processedUntil == date(1), "запись без подходов: блок остаётся")

    // Часы убежали на год вперёд: запись учтена, но следующие тренировки не «опоздали».
    let future = workout(before, day: 1, at: date(365), [bench: easy])
    let ahead = PlanUpdate.apply([future], to: before, journal: journal0, now: date(2))
    t.check(ahead.journal.processedUntil == date(2) && loads(ahead.program, day: 1) == [load(82.5, 8)]
                && loads(PlanUpdate.apply([future, workout(before, at: date(3), [squat: easy])], to: ahead.program,
                                          journal: ahead.journal, now: date(4)).program) == [load(82.5, 8)],
            "дата из будущего не закрывает план")
}

// MARK: - Блок на экране

private func blockTests(_ t: TestRunner) {
    t.section("Блок «План обновлён»")
    let before = program([[item(.squat, 80), item(.benchPress, 20), item(.deadlift, 60)], [item(.squat, 100)]])
    let sets = [squat: Array(repeating: Did(80, 8, .threeOrMore), count: 3), bench: Array(repeating: Did(20, 8, .threeOrMore), count: 3),
                TrainingExercise.deadlift.code: Array(repeating: Did(60, 8, .oneOrTwo), count: 3)]
    let record = workout(before, at: date(1), sets)
    let after = PlanUpdate.apply([record], to: before, journal: journal0, now: date(2))
    let summary = PlanUpdateSummary(after.journal.changes, in: after.program)
    func shown(_ summary: PlanUpdateSummary?) -> [String] { summary?.lines.map { "\($0.title): \($0.value) \($0.unit), \($0.detail)" } ?? [] }
    t.check(shown(summary) == ["Присед: 80 → 82,5 кг, было легко", "Жим лёжа: 8 → 9 повт., было легко"] && summary?.dayTitle == "День 1",
            "строки: \(shown(summary)); неизменившейся тяги нет")
    t.check(summary?.lines.map(\.spoken) == ["Присед: было 80, стало 82,5 килограмма, было легко", "Жим лёжа: было 8, стало 9 повторений, было легко"],
            "VoiceOver: \(summary?.lines.map(\.spoken) ?? [])")

    // Строки остальных причин.
    let id = before.days[0].exercises[0].id
    func line(_ old: PlanLoad, _ new: PlanLoad, _ reason: PlanChange.Reason, missed: Int = 0) -> String {
        var changed = before
        changed.days[0].exercises[0].load = new
        return shown(PlanUpdateSummary([PlanChange(id: id, old: old, new: new, baseReps: 8, reason: reason, missedReps: missed)], in: changed)).first ?? ""
    }
    for (got, expected) in [
        (line(load(80, 8), load(72.5, 8), .missedReps, missed: 3), "Присед: 80 → 72,5 кг, не хватило 3 повторений"),
        (line(load(80, 8), load(72.5, 8), .missedReps, missed: 1), "Присед: 80 → 72,5 кг, не хватило 1 повторения"),
        (line(load(80, 8), load(75, 8), .harder), "Присед: 80 → 75 кг, было тяжело"),
        (line(load(20, 10), load(22.5, 8), .easier), "Присед: 20 → 22,5 кг, было легко, повторений 8"),
        (line(load(80, 8), load(82.5, 8), .lastSet), "Присед: 80 → 82,5 кг, по последнему подходу"),
    ] { t.check(got == expected, "«\(got)»") }

    let reverted = PlanUpdate.revert(after.program, journal: after.journal)
    t.check(reverted.program == before && reverted.journal.changes.isEmpty && PlanUpdateSummary([], in: before) == nil, "«Вернуть»: прежние числа, блока нет")
    t.check(PlanUpdate.apply([record], to: reverted.program, journal: reverted.journal, now: date(3)) == reverted, "«Вернуть»: запись осталась учтённой")

    // Вернуть надо и исходные повторения: 20 × 10 при исходных 8 стало 22,5 × 8.
    let bar = program([[item(.squat, 20)]])
    var state = PlanUpdate(program: bar, journal: journal0)
    for day in 1...3 {
        let easy = Array(repeating: Did(20, loads(state.program)[0].reps, .threeOrMore), count: 3)
        state = PlanUpdate.apply([workout(state.program, at: date(Double(day)), [squat: easy])], to: state.program, journal: state.journal, now: date(9))
    }
    let undone = PlanUpdate.revert(state.program, journal: state.journal)
    t.check(loads(state.program) == [load(22.5, 8)] && loads(undone.program) == [load(20, 10)]
                && undone.journal.baseReps(of: undone.program.days[0].exercises[0]) == 8, "«Вернуть» после ступени: 20 × 10, исходные по-прежнему 8")

    // Между обновлением и «Вернуть» сменили шаг гантелей с 2 на 2,5 кг. Новые 50 кг на новой
    // сетке есть, прежних 46 нет, ближайшая ступень 45. 10 повторений «3+» при цели 8:
    // e = 13 − 10 = 3, 12 % срезаны до 10 %, 50,6, ближе 50.
    let curls = TrainingExercise.custom(name: "Сгибания", equipment: .dumbbell)
    let heavy = program([[item(curls, 46)]])
    var stepped = PlanUpdate.apply([workout(heavy, at: date(1), [curls.code: Array(repeating: Did(46, 10, .threeOrMore), count: 3)])],
                                   to: heavy, journal: journal0, now: date(2))
    var coarse = curls
    coarse.weightStepKg = 2.5
    t.check(loads(stepped.program) == [load(50, 8)] && stepped.program.updateExercise(coarse) == nil && loads(stepped.program) == [load(50, 8)],
            "гантели 46 → 50 кг, шаг сменили на 2,5: план 50 остался")
    let regrid = PlanUpdate.revert(stepped.program, journal: stepped.journal).program
    t.check(loads(regrid) == [load(45, 8)] && regrid.validationError == nil, "«Вернуть» после смены шага: \(text(loads(regrid)[0])), программа верна")

    // После обновления пользователь поправил жим сам: его число не показываем и не возвращаем.
    var edited = after.program
    edited.days[0].exercises[1].reps = 12
    t.check(shown(PlanUpdateSummary(after.journal.changes, in: edited)).count == 1
                && loads(PlanUpdate.revert(edited, journal: after.journal).program) == [load(80, 8), load(20, 12), load(60, 8)],
            "поправленное руками «Вернуть» не трогает")

    let next = workout(after.program, day: 1, at: date(3), [squat: Array(repeating: Did(100, 8, .oneOrTwo), count: 3)])
    t.check(PlanUpdate.apply([next], to: after.program, journal: after.journal, now: date(4)).journal.changes.isEmpty, "следующая тренировка без изменений: блок ушёл")
    let raised = workout(before, day: 1, at: date(2), [squat: Array(repeating: Did(100, 8, .threeOrMore), count: 3)])
    let days = PlanUpdate.apply([record, raised], to: before, journal: journal0, now: date(4))
    let both = PlanUpdateSummary(days.journal.changes, in: days.program)
    // 100 · 1,04 = 104, ближе 105.
    t.check(both?.dayTitle == nil && shown(both).last == "Присед: 100 → 105 кг, День 2, было легко", "два дня в блоке: день назван в строке, «\(shown(both).last ?? "")»")
}

// MARK: - Журнал на диске

private func journalTests(_ t: TestRunner) throws {
    t.section("Журнал plan_updates.json и обрыв записи")
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("updates-\(UUID().uuidString)", isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    let programURL = root.appendingPathComponent("program.json"), journalURL = root.appendingPathComponent("plan_updates.json")
    func read<T: PlanDocument>(_ type: T.Type, _ url: URL) -> T? {
        if case .loaded(let document) = PlanJSON.load(type, at: url) { document } else { nil }
    }

    // Образец написан руками: переименованный ключ не прочитал бы старые файлы.
    let sampleID = "22222222-2222-2222-2222-222222222222"
    let sample = """
    {"format_version": 1, "processed": ["a"], "processed_until": 1768204800,
     "base_reps": [{"id": "\(sampleID)", "base_reps": 8, "reps": 9}],
     "changes": [{"id": "\(sampleID)", "old": {"weight_kg": 80, "reps": 8}, "new": {"weight_kg": 72.5, "reps": 8},
                  "base_reps": 8, "reason": "missed_reps", "missed_reps": 3}]}
    """
    let uuid = UUID(uuidString: sampleID)!
    let journal = PlanUpdateJournal(processed: ["a"], processedUntil: start, baseReps: [PlanBaseReps(id: uuid, baseReps: 8, reps: 9)],
                                    changes: [PlanChange(id: uuid, old: load(80, 8), new: load(72.5, 8), baseReps: 8, reason: .missedReps, missedReps: 3)])
    t.check(try PlanJSON.decode(PlanUpdateJournal.self, from: Data(sample.utf8)) == journal, "образец, написанный руками, прочитан")
    try PlanJSON.save(journal, to: journalURL)
    t.check(read(PlanUpdateJournal.self, journalURL) == journal, "туда и обратно через файл")
    for (name, text) in [
        ("обрезан", String(sample.prefix(60))), ("0 повторений", sample.replacingOccurrences(of: "\"reps\": 9", with: "\"reps\": 0")),
        ("отрицательный вес", sample.replacingOccurrences(of: "72.5", with: "-1")),
        ("незнакомая причина", sample.replacingOccurrences(of: "\"missed_reps\", \"m", with: "\"bored\", \"m")),
        ("версия 2", sample.replacingOccurrences(of: "\"format_version\": 1", with: "\"format_version\": 2")),
    ] {
        try Data(text.utf8).write(to: journalURL)
        if case .unreadable = PlanJSON.load(PlanUpdateJournal.self, at: journalURL) {
            t.check(true, "битый журнал не читается: \(name)")
        } else {
            t.check(false, "битый журнал не читается: \(name)")
        }
    }
    t.check(try PlanJSON.setAsideBroken(at: journalURL).lastPathComponent == "plan_updates.broken.json", "битый журнал отложен рядом")

    // Обрыв между файлами. Питание «пропадает» перед записью номер `limit`.
    let before = program([[item(.squat, 80), item(.benchPress, 20)]])
    let easy = [squat: Array(repeating: Did(80, 8, .threeOrMore), count: 3), bench: Array(repeating: Did(20, 8, .threeOrMore), count: 3)]
    let record = workout(before, at: date(1), easy)
    func commit(_ update: PlanUpdate, over program: TrainingProgram, _ journal: PlanUpdateJournal, limit: Int) -> Bool {
        var writes = 0
        func write<T: PlanDocument>(_ document: T, _ url: URL) -> Bool {
            writes += 1
            return writes <= limit && (try? PlanJSON.save(document, to: url)) != nil
        }
        return update.save(over: program, journal: journal) { write($0, programURL) } saveJournal: { write($0, journalURL) }
    }
    let expected = [load(82.5, 8), load(20, 9)]
    for limit in 0...2 {
        try PlanJSON.save(before, to: programURL)
        try PlanJSON.save(journal0, to: journalURL)
        let isSaved = commit(PlanUpdate.apply([record], to: before, journal: journal0, now: date(2)), over: before, journal0, limit: limit)
        guard let program = read(TrainingProgram.self, programURL), let kept = read(PlanUpdateJournal.self, journalURL) else {
            t.check(false, "обрыв после \(limit) файлов: оба документа читаются")
            continue
        }
        let isMoved = loads(program) == expected
        t.check(isSaved == (limit == 2) && isMoved == (limit > 0) && (kept == journal0) == (limit < 2), "обрыв после \(limit) файлов: на диске ожидаемое")
        // Следующий запуск читает то, что осталось, и доводит дело до конца.
        let again = PlanUpdate.apply([record], to: program, journal: kept, now: date(3))
        t.check(commit(again, over: program, kept, limit: 2) && read(TrainingProgram.self, programURL).map { loads($0) } == expected
                    && read(PlanUpdateJournal.self, journalURL)?.processed == [record.folderName],
                "  после запуска \(loads(again.program).map(text).joined(separator: ", ")): применено ровно один раз")
    }
    // «Вернуть» оборвалось после программы: числа уже прежние, блок показывать нечему.
    let done = PlanUpdate.apply([record], to: before, journal: journal0, now: date(2))
    try PlanJSON.save(done.journal, to: journalURL)
    _ = commit(PlanUpdate.revert(done.program, journal: done.journal), over: done.program, done.journal, limit: 1)
    if let program = read(TrainingProgram.self, programURL), let kept = read(PlanUpdateJournal.self, journalURL) {
        t.check(program == before && PlanUpdateSummary(kept.changes, in: program) == nil
                    && PlanUpdate.apply([record], to: program, journal: kept, now: date(3)).program == before, "обрыв посреди «Вернуть»: изменение не возвращается")
    } else {
        t.check(false, "обрыв посреди «Вернуть»: файлы читаются")
    }
    var count = 0
    _ = done.save(over: done.program, journal: done.journal) { _ in count += 1; return true } saveJournal: { _ in count += 1; return true }
    t.check(count == 0, "ничего не изменилось: файлы не пишутся")
}

// MARK: - Шесть тренировок подряд

private func seriesTests(_ t: TestRunner) {
    t.section("Шесть тренировок подряд, веса ведут часы")
    let curls = TrainingExercise.custom(name: "Сгибания", equipment: .dumbbell)
    let pullUps = TrainingExercise.custom(name: "Подтягивания", equipment: .bodyweight)
    let exercises = [item(.squat, 80), item(.benchPress, 20), item(curls, 12), item(pullUps, 0)]

    /// Причины всех изменений последней серии.
    var reasons: Set<PlanChange.Reason> = []
    func series(_ rir: Recording.RepsInReserve, missing: Int, _ first: [PlannedExercise]) -> [[PlanLoad]] {
        var state = PlanUpdate(program: program([first]), journal: journal0)
        var path = [loads(state.program)]
        reasons = []
        for day in 1...6 {
            let sets = Dictionary(uniqueKeysWithValues: state.program.days[0].exercises.map { planned in
                (planned.exercise.code, Array(repeating: Did(nil, missing == 0 ? nil : max(0, planned.reps - missing), rir), count: planned.sets))
            })
            state = PlanUpdate.apply([workout(state.program, at: date(Double(day)), sets)], to: state.program,
                                     journal: state.journal, now: date(Double(day) + 0.5))
            path.append(loads(state.program))
            reasons.formUnion(state.journal.changes.map(\.reason))
            if let error = state.program.validationError { t.check(false, "тренировка \(day): \(error)") }
        }
        return path
    }
    func show(_ path: [[PlanLoad]]) {
        for (index, planned) in exercises.enumerated() {
            t.info("\(planned.exercise.name): " + path.map { text($0[index]) }.joined(separator: " → "))
        }
    }
    /// Нагрузка одним числом: вес, потом повторения. У своего веса остаются повторения.
    func isOrdered(_ a: PlanLoad, _ b: PlanLoad) -> Bool { (a.weightKg, a.reps) < (b.weightKg, b.reps) }

    let up = series(.threeOrMore, missing: 0, exercises)
    show(up)
    t.check(exercises.indices.allSatisfy { index in zip(up, up.dropFirst()).allSatisfy { isOrdered($0[index], $1[index]) } }, "«3+» шесть раз: каждый раз больше")
    // Присед: часы поднимают вес после каждого из двух первых подходов, план после третьего,
    // каждый раз на 4 % до ближайшей ступени: 80, 82,5, 85, план 87,5; 90 (91), 92,5 (93,6), план 95 (96,2); и так далее.
    t.check(up.map { $0[0].weightKg }.prefix(3) == [80, 87.5, 95], "присед: первые шаги 80 → 87,5 → 95")

    // 5 из 8 и «0»: и часы внутри тренировки, и план после неё идут вниз.
    let down = series(.zero, missing: 3, exercises)
    show(down)
    t.check(exercises.indices.allSatisfy { index in zip(down, down.dropFirst()).allSatisfy { !isOrdered($0[index], $1[index]) } }, "«0» и недоделано три: ни разу не больше")
    t.check(exercises.indices.allSatisfy { isOrdered(down[6][$0], down[0][$0]) }, "«0» и недоделано три: в итоге меньше у всех")
    // «0», но все повторения сделаны: снимают только часы, по ступени между подходами.
    let held = series(.zero, missing: 0, exercises)
    let heldReasons = reasons
    show(held)
    // Жим, сгибания и подтягивания: вес снижать некуда или 4 % меньше половины ступени, часы
    // снижают повторения, и план теряет ровно одно за тренировку: 8, 7, 6, 5, 4, 3, 2.
    for (index, weight) in [(1, 20.0), (2, 12), (3, 0)] {
        t.check(held.map { $0[index] } == (0...6).map { load(weight, 8 - $0) }, "«0» при всех повторениях: \(exercises[index].exercise.name) минус одно повторение за тренировку")
    }
    t.check(heldReasons == [.harder], "и причина всегда «было тяжело», а не «не хватило»")
    t.check(held[1][0] == load(75, 8) && zip(held, held.dropFirst()).allSatisfy { isOrdered($1[0], $0[0]) }, "«0» при всех повторениях: присед снижается, первый раз до 75")

    // У границ: верх колёсика и пустой гриф с одним повторением.
    let top = series(.threeOrMore, missing: 0, [item(.squat, 295), item(.benchPress, 290, reps: 50), item(curls, 98), item(pullUps, 100, reps: 48)])
    t.check(top[6].map(\.weightKg) == [300, 300, 100, 100] && top[6][3].reps == 50, "у верхних границ: \(top[6].map(text))")
    let bottom = series(.zero, missing: 50, [item(.squat, 25, reps: 2), item(.benchPress, 20, reps: 1), item(curls, 2, reps: 2), item(pullUps, 0, reps: 2)])
    t.check(bottom[6] == [load(20, 1), load(20, 1), load(2, 1), load(0, 1)], "у нижних границ: \(bottom[6].map(text))")
}
