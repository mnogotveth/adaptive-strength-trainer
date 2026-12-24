import Foundation

// Проверки программы, задания на день и выбора следующего дня.
// Ожидаемые ответы взяты из таблиц постановки или посчитаны вручную.

/// 2026-01-12 08:00:00 UTC, понедельник. Целые секунды: в JSON дата это число секунд.
private let base = Date(timeIntervalSince1970: 1_768_204_800)
private let hour: TimeInterval = 3600
private let weightTolerance = 1e-9

private func planned(_ exercise: TrainingExercise, sets: Int = 3, reps: Int = 8, weight: Double = 20) -> PlannedExercise {
    PlannedExercise(id: UUID(), exercise: exercise, sets: sets, reps: reps,
                    targetReserve: .oneOrTwo, planWeightKg: weight)
}

private func day(_ title: String, _ exercises: [TrainingExercise]) -> TrainingDay {
    TrainingDay(id: UUID(), title: title, exercises: exercises.map { planned($0) })
}

private func program(_ days: [TrainingDay], startAt index: Int = 0, date: Date = base) -> TrainingProgram {
    TrainingProgram(days: days, cycleStart: CycleStart(dayID: days[index].id, date: date))
}

func runPlanTests(_ t: TestRunner) {
    suggestedTests(t)
    assignmentTests(t)
    todayReadinessTests(t)
    cycleTests(t)
    completedSessionTests(t)
    newDayTitleTests(t)
    limitTests(t)
    profileTests(t)
    weightTextTests(t)
    textTests(t)
}

// MARK: - 1. Стартовая программа

private func suggestedTests(_ t: TestRunner) {
    t.section("Программа: стартовая по опыту и цели")
    // Подходы, повторения и диапазон ПМ из таблицы 3.2.
    let table: [(TrainingExperience, TrainingGoal, Int, Int, ClosedRange<Int>)] = [
        (.novice, .strength, 3, 8, 8...12), (.novice, .hypertrophy, 3, 8, 8...12), (.novice, .general, 3, 8, 8...12),
        (.intermediate, .strength, 3, 4, 1...6), (.advanced, .strength, 3, 4, 1...6),
        (.intermediate, .hypertrophy, 4, 8, 6...12), (.advanced, .hypertrophy, 4, 8, 6...12),
        (.intermediate, .general, 3, 10, 1...12), (.advanced, .general, 3, 10, 1...12),
    ]
    for (experience, goal, sets, reps, rm) in table {
        let p = TrainingProgram.suggested(experience: experience, goal: goal, now: base)
        let all = p.days.flatMap(\.exercises)
        t.check(all.allSatisfy { $0.sets == sets && $0.reps == reps },
                "\(experience.rawValue), \(goal.rawValue): \(sets) × \(reps)")
        t.check(all.allSatisfy { rm.contains($0.reps + 1) && rm.contains($0.reps + 2) },
                "  повторения с запасом 1-2 внутри \(rm.lowerBound)-\(rm.upperBound)ПМ")
        t.check(p.days.map { $0.exercises.map(\.exercise) } == [[.squat, .benchPress], [.deadlift, .overheadPress]]
                && p.days.map(\.title) == ["День А", "День Б"]
                && all.allSatisfy { $0.targetReserve == .oneOrTwo && $0.planWeightKg == 20 }
                && p.cycleStart == CycleStart(dayID: p.days[0].id, date: base)
                && p.validationError == nil,
                "  дни А и Б, запас 1-2, пустой гриф, программа верна")
    }
    t.check(TrainingProgram.frequencyText(.novice) == "2-3 тренировки в неделю"
            && TrainingProgram.frequencyText(.intermediate) == "3-4 тренировки в неделю"
            && TrainingProgram.frequencyText(.advanced) == "3-4 тренировки в неделю", "подсказка частоты")
}

// MARK: - 2. Веса на день

private func assignmentTests(_ t: TestRunner) {
    t.section("Задание на день: веса с поправкой на готовность")
    // План, множитель, ответ: таблица раздела 5, сетка 20 + 2,5k, половина ступени вниз.
    let table: [(Double, Double, Double)] = [
        (100, 1, 100), (80, 0.75, 60), (62.5, 0.75, 47.5), (45, 0.75, 32.5), (62.5, 0.5, 30), (20, 0.5, 20),
    ]
    for (plan, multiplier, expected) in table {
        let training = TrainingDay(id: UUID(), title: "День", exercises: [planned(.squat, sets: 4, reps: 6, weight: plan)])
        guard let a = DayAssignment.make(day: training, readiness: .zone(.yellow, multiplier: multiplier), now: base),
              let item = a.exercises.first else {
            t.check(false, "план \(fmt(plan)), множитель \(fmt(multiplier)): задание есть")
            continue
        }
        t.checkClose(item.weightKg, expected, tolerance: weightTolerance, "план \(fmt(plan)) × \(fmt(multiplier))")
        t.check(item.planWeightKg == plan && item.sets == 4 && item.reps == 6 && item.targetReserve == .oneOrTwo
                && a.dayID == training.id && a.dayTitle == "День" && a.createdAt == base
                && a.readinessZone == "yellow" && a.readinessMultiplier == multiplier && a.validationError == nil,
                "  плановый вес и остальное не изменились")
    }
    let good = day("День", [.squat])
    for bad in [0, -1, Double.nan, .infinity] {
        t.check(DayAssignment.make(day: good, readiness: .zone(.red, multiplier: bad), now: base) == nil,
                "множитель \(bad): задания нет")
    }
    let heavier = DayAssignment.make(day: TrainingDay(id: UUID(), title: "День", exercises: [planned(.squat, weight: 100)]),
                                     readiness: .zone(.green, multiplier: 1.2), now: base)
    t.check(heavier?.exercises.first?.weightKg == 100 && heavier?.readinessMultiplier == 1,
            "множитель 1,2 считается как 1: готовность только облегчает")
    t.check(DayAssignment.make(day: day("День", []), readiness: .notCalculated, now: base) == nil,
            "день без упражнений: задания нет")
}

// MARK: - 3. Готовность на сегодня

private func result(_ status: ReadinessStatus, multiplier: Double, day: Date) -> ReadinessResult {
    // Остальные поля на задание не влияют, поэтому берутся из расчёта по пустым данным.
    let empty = ReadinessCalculator.assess(day: day, hrv: [], restingHeartRate: [], asleepIntervals: [], calendar: utc)
    return ReadinessResult(day: utc.startOfDay(for: day), status: status, loadMultiplier: multiplier, hrv: empty.hrv,
                           restingHeartRate: empty.restingHeartRate, sleep: empty.sleep, reasons: empty.reasons)
}

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

private func todayReadinessTests(_ t: TestRunner) {
    t.section("Готовность на сегодня")
    let midnight = utc.startOfDay(for: base)
    for (zone, multiplier) in [(ReadinessZone.green, 1.0), (.yellow, 0.75), (.red, 0.5)] {
        let today = TodayReadiness(result: result(.zone(zone), multiplier: multiplier, day: base),
                                   startedAt: base, now: base.addingTimeInterval(hour), calendar: utc)
        t.check(today == .zone(zone, multiplier: multiplier) && today.multiplier == multiplier,
                "итог за сегодня, \(zone.code): множитель \(fmt(multiplier))")
    }
    let evening = midnight.addingTimeInterval(-60)
    let late = result(.zone(.red), multiplier: 0.5, day: evening)
    let stale = TodayReadiness(result: late, startedAt: evening, now: midnight.addingTimeInterval(60), calendar: utc)
    t.check(stale == .notCalculated && stale.multiplier == 1, "посчитано в 23:59, сейчас 00:01: не считается")
    t.check(TodayReadiness(result: nil, startedAt: nil, now: base, calendar: utc) == .notCalculated, "расчёта не было")
    let little = TodayReadiness(result: result(.insufficientData, multiplier: 1, day: base), startedAt: base,
                                now: base, calendar: utc)
    let assignment = DayAssignment.make(day: day("День", [.squat]), readiness: little, now: base)
    t.check(little == .insufficientData && assignment?.readinessZone == nil && assignment?.readinessMultiplier == 1,
            "мало данных: множитель 1, зоны в задании нет")

    // Переезд. base это 12.01.2026 08:00 UTC, считали по UTC, а «сейчас» уже в другом поясе.
    func moved(hoursFromUTC: Int, hoursLater: Double) -> TodayReadiness {
        var there = Calendar(identifier: .gregorian)
        there.timeZone = TimeZone(secondsFromGMT: hoursFromUTC * 3600)!
        return TodayReadiness(result: result(.zone(.yellow), multiplier: 0.75, day: base), startedAt: base,
                              now: base.addingTimeInterval(hoursLater * hour), calendar: there)
    }
    // На западе расчёт был в 03:00 местного 12-го, сейчас 05:00 того же дня.
    t.check(moved(hoursFromUTC: -5, hoursLater: 2) == .zone(.yellow, multiplier: 0.75),
            "переезд на 5 часов западнее, день тот же: итог действует")
    // На востоке расчёт был в 18:00 местного 12-го: через 5 часов 23:00, через 7 уже 01:00 13-го.
    t.check(moved(hoursFromUTC: 10, hoursLater: 5) == .zone(.yellow, multiplier: 0.75),
            "переезд на 10 часов восточнее, день тот же: итог действует")
    t.check(moved(hoursFromUTC: 10, hoursLater: 7) == .notCalculated,
            "переезд на 10 часов восточнее, там уже завтра: итог не действует")
}

// MARK: - 4. Следующий день

private func cycleTests(_ t: TestRunner) {
    t.section("Следующий день программы")
    let a = day("А", [.squat, .benchPress])
    let b = day("Б", [.deadlift, .overheadPress])
    let two = program([a, b])

    /// Записи через сутки друг за другом, первая через час после начала круга.
    func sessions(_ list: [[TrainingExercise]], from start: Date = base.addingTimeInterval(hour)) -> [CompletedSession] {
        list.enumerated().map { index, exercises in
            CompletedSession(date: start.addingTimeInterval(Double(index) * 24 * hour),
                             exerciseCodes: exercises.map(\.code))
        }
    }
    func expect(_ p: TrainingProgram, _ s: [CompletedSession], _ expected: String?, _ label: String) {
        let got = ProgramCycle.nextDay(in: p, sessions: s)?.title
        t.check(got == expected, "\(label): \(got ?? "nil") (ожидалось \(expected ?? "nil"))")
    }
    let doneA: [TrainingExercise] = [.squat, .benchPress]
    let doneB: [TrainingExercise] = [.deadlift, .overheadPress]

    expect(two, [], "А", "записей нет")
    expect(two, sessions([doneA]), "Б", "после А")
    expect(two, sessions([doneA, doneB]), "А", "после А и Б")
    expect(two, sessions([doneA, doneB]).reversed(), "А", "те же записи в обратном порядке")
    expect(two, sessions([doneA, [.deadlift]]), "А", "после А только становая")
    expect(two, sessions([[.squat, .deadlift]]), "Б", "равенство 1 и 1, ожидался А")
    expect(program([a, b], startAt: 1), sessions([[.squat, .deadlift]]), "А", "равенство 1 и 1, ожидался Б")

    let c = day("В", [.squat, .benchPress])
    let three = program([a, b, c])
    expect(three, sessions([doneA, doneB]), "В", "дни А, Б, В (В как А): записи А, Б")
    expect(three, sessions([doneA, doneB, doneA]), "А", "дни А, Б, В: записи А, Б, А")
    expect(three, sessions([doneA, doneB, doneA]).reversed(), "А", "то же в обратном порядке массива")
    // Без сортировки обратный порядок [Б, А] дал бы: Б -> указатель В, А -> В, ответ А.
    expect(three, sessions([doneA, doneB]).reversed(), "В", "записи А, Б в обратном порядке массива")

    expect(two, [CompletedSession(date: base.addingTimeInterval(-1), exerciseCodes: ["squat"])], "А",
           "запись за секунду до начала круга не влияет")
    expect(two, [CompletedSession(date: base, exerciseCodes: ["squat"])], "Б", "запись ровно в начале круга влияет")
    expect(two, [CompletedSession(date: base.addingTimeInterval(hour), exerciseCodes: ["pullUp"])], "А",
           "неизвестный код не влияет")

    let manual = program([a, b], startAt: 1, date: base.addingTimeInterval(10 * 24 * hour))
    expect(manual, sessions([doneA, doneB, doneB]), "Б", "ручной выбор Б, старые записи не сдвигают")
    var orphan = program([a, b], startAt: 1)
    orphan.cycleStart.dayID = UUID()
    expect(orphan, [], "А", "день из начала круга удалён")
    expect(TrainingProgram(days: [], cycleStart: CycleStart(dayID: UUID(), date: base)), sessions([doneA]), nil,
           "программа без дней")
}

private func completedSessionTests(_ t: TestRunner) {
    t.section("Прошедшая тренировка из записи")
    let row = Recording.SetRow(setNumber: 1, exercise: "squat", weightKg: 60, tStart: 0, tEnd: 30,
                               repsCounted: 5, repsActual: 5, rir: .oneOrTwo)
    var overview = Recording.sessionOverview(folderName: "x", metaData: nil, setsData: Recording.csvData([row]), files: [:])
    t.check(CompletedSession(overview) == nil, "без даты (meta.json не пришёл): nil")
    overview.startDate = base
    t.check(CompletedSession(overview) == CompletedSession(date: base, exerciseCodes: ["squat"]), "дата и подходы есть")
    overview.sets = []
    t.check(CompletedSession(overview) == nil, "подходов нет: nil")
    overview.sets = nil
    t.check(CompletedSession(overview) == nil, "sets.csv нет: nil")
}

// MARK: - 5. Ограничения

private func newDayTitleTests(_ t: TestRunner) {
    t.section("Название нового дня")
    func title(_ existing: [String]) -> String {
        program(existing.map { day($0, [.squat]) }).newDayTitle
    }
    t.check(title(["День А", "День Б"]) == "День 3", "после А и Б: День 3")
    // Был ещё «День 3», его удалили: дней три, но номер 4 уже занят.
    t.check(title(["День А", "День Б", "День 4"]) == "День 5", "День 3 удалён, День 4 остался: День 5")
    t.check(title(["День 5", "День 4", "День 6"]) == "День 7", "заняты 4, 5, 6 подряд: День 7")
}

private func limitTests(_ t: TestRunner) {
    t.section("Ограничения программы")
    func ok(_ item: PlannedExercise) -> Bool {
        TrainingDay(id: UUID(), title: "День", exercises: [item]).validationError == nil
    }
    for (reps, good) in [(0, false), (1, true), (50, true), (51, false)] {
        t.check(ok(planned(.squat, reps: reps)) == good, "повторений \(reps): \(good ? "годится" : "отклонено")")
    }
    for (sets, good) in [(0, false), (1, true), (10, true), (11, false)] {
        t.check(ok(planned(.squat, sets: sets)) == good, "подходов \(sets): \(good ? "годится" : "отклонено")")
    }
    for (weight, good) in [(17.5, false), (20, true), (300, true), (302.5, false), (61, false), (62.5, true),
                           (Double.nan, false), (.infinity, false), (-.infinity, false)] {
        t.check(ok(planned(.squat, weight: weight)) == good, "вес \(weight): \(good ? "годится" : "отклонено")")
    }
    for (title, good) in [("", false), ("  ", false), ("Д", true), (String(repeating: "д", count: 30), true),
                          (String(repeating: "д", count: 31), false)] {
        t.check((day(title, [.squat]).validationError == nil) == good,
                "название из \(title.count) знаков «\(title.prefix(3))»: \(good ? "годится" : "отклонено")")
    }
    t.check(day("День", []).validationError != nil, "упражнений 0: отклонено")
    t.check(day("День", TrainingExercise.base).validationError == nil, "упражнений 4: годится")
    // Больше четырёх без повтора бывает только со своими.
    func full(_ count: Int) -> TrainingDay {
        day("День", TrainingExercise.base + (4..<count).map { .custom(name: "Своё \($0)", equipment: .barbell) })
    }
    t.check(full(10).exercises.count == 10 && full(10).validationError == nil, "упражнений 10: годится")
    t.check(full(11).exercises.count == 11 && full(11).validationError != nil, "упражнений 11: отклонено")
    t.check(day("День", [.squat, .squat]).validationError != nil, "два одинаковых упражнения: отклонено")

    func days(_ n: Int) -> [TrainingDay] { (0..<n).map { day("День \($0)", [.squat]) } }
    t.check(program(days(1)).validationError == nil && program(days(7)).validationError == nil, "дней 1 и 7: годится")
    t.check(program(days(8)).validationError != nil, "дней 8: отклонено")
    var p = program(days(1))
    p.days = []
    t.check(p.validationError != nil, "дней 0: отклонено")
    p = program(days(2))
    p.days[1].id = p.days[0].id
    t.check(p.validationError != nil, "повтор id дня: отклонено")
    p = program(days(2))
    p.days[1].exercises[0].id = p.days[0].exercises[0].id
    t.check(p.validationError != nil, "повтор id упражнения: отклонено")
    p = program(days(2))
    p.cycleStart.dayID = UUID()
    t.check(p.validationError == nil, "начало круга на удалённом дне: не ошибка")

    let grid = TrainingExercise.squat.weightGrid
    t.check(grid.planRange.upperBound == 300 && grid.kg(step: grid.maxStep) == 300
            && PlanLimits.reps.upperBound == WatchFlow.Limits.maxReps, "пределы равны пределам часов (300 кг, 50)")
    t.check(grid.planRange.lowerBound == LoadParameters.standard.barWeight, "нижняя граница веса это гриф")

    // Задание на день держит и свои правила: вес не тяжелее плана, известная зона, множитель в (0, 1].
    let source = TrainingDay(id: UUID(), title: "День", exercises: [planned(.squat, weight: 80)])
    guard let good = DayAssignment.make(day: source, readiness: .zone(.yellow, multiplier: 0.75), now: base) else {
        t.check(false, "задание построено")
        return
    }
    func broken(_ label: String, _ change: (inout DayAssignment) -> Void) {
        var copy = good
        change(&copy)
        t.check(good.validationError == nil && copy.validationError != nil, "задание, \(label): отклонено")
    }
    broken("вес тяжелее планового") { $0.exercises[0].weightKg = 82.5 }
    broken("вес не на сетке") { $0.exercises[0].weightKg = 61 }
    broken("неизвестная зона") { $0.readinessZone = "blue" }
    broken("множитель 0") { $0.readinessMultiplier = 0 }
    broken("множитель NaN") { $0.readinessMultiplier = .nan }
    broken("множитель 1,1") { $0.readinessMultiplier = 1.1 }
}

private func profileTests(_ t: TestRunner) {
    t.section("Анкета: границы ввода")
    func profile(height: Int = 180, weight: Double = 80, year: Int = 2000) -> UserProfile {
        UserProfile(heightCm: height, bodyWeightKg: weight, birthYear: year, sex: .notSpecified,
                    experience: .novice, goal: .general)
    }
    for (height, good) in [(119, false), (120, true), (230, true), (231, false)] {
        t.check((profile(height: height).inputError(currentYear: 2026) == nil) == good, "рост \(height): \(good)")
    }
    for (weight, good) in [(29.9, false), (30, true), (250, true), (250.1, false), (Double.nan, false), (.infinity, false)] {
        t.check((profile(weight: weight).inputError(currentYear: 2026) == nil) == good, "вес тела \(weight): \(good)")
    }
    // 2026 − 14 = 2012, 2026 − 90 = 1936.
    for (year, good) in [(2013, false), (2012, true), (1936, true), (1935, false)] {
        t.check((profile(year: year).inputError(currentYear: 2026) == nil) == good, "год рождения \(year): \(good)")
    }
    t.check(profile(year: 1935).validationError == nil, "возраст вне границ файл не портит")
    t.check(profile(year: .min).validationError != nil && profile(year: .min).inputError(currentYear: 2026) != nil,
            "мусорный год отклонён без переполнения")
    t.check(profile(year: 2000).age(inYear: 2026) == 26, "возраст 2026 − 2000 = 26")
}

// MARK: - 8. Текст веса

private func weightTextTests(_ t: TestRunner) {
    t.section("Вес текстом")
    for (weight, text) in [(100.0, "100"), (77.5, "77,5"), (21.25, "21,25"), (20.0, "20")] {
        t.check(WeightText.kilograms(weight) == text, "\(weight) -> «\(WeightText.kilograms(weight))»")
    }
    for (text, value) in [("62,5", 62.5), ("62.5", 62.5), (" 60 ", 60.0), ("0", 0.0)] {
        t.check(WeightText.parse(text) == value, "разбор «\(text)»: \(value)")
    }
    for text in ["", " ", "-5", "1e3", "nan", "inf", "6,2,5", "6,2.5", ",", "6 0", "0x10", "٣", String(repeating: "9", count: 400)] {
        t.check(WeightText.parse(text) == nil, "разбор «\(text.prefix(10))»: nil")
    }
    for (text, value) in [("61", 60.0), ("62,5", 62.5), ("20", 20.0), ("300", 300.0)] {
        t.check(WeightText.planWeight(fromInput: text, for: .squat) == value, "вес в план «\(text)»: \(value)")
    }
    for text in ["19", "301", "19,99", "abc"] {
        t.check(WeightText.planWeight(fromInput: text, for: .squat) == nil, "вес в план «\(text)»: nil")
    }
}

private func textTests(_ t: TestRunner) {
    t.section("Тексты программы")
    let expected = [1: "1 подход", 2: "2 подхода", 4: "4 подхода", 5: "5 подходов", 11: "11 подходов",
                    14: "14 подходов", 21: "21 подход", 111: "111 подходов"]
    t.check(expected.allSatisfy { PlanText.sets($0.key) == $0.value }, "склонение: 1, 2, 4, 5, 11, 14, 21, 111")
    t.check([1, 3, 7].map(PlanText.days) == ["1 день", "3 дня", "7 дней"], "склонение дней: 1, 3, 7")
    t.check(PlanText.spokenScheme(sets: 3, reps: 4) == "3 подхода по 4 повторения", "по 4 повторения")
    t.check(PlanText.spoken(.squat, sets: 3, reps: 8, weightKg: 60, planWeightKg: 80)
            == "Присед, 3 подхода по 8 повторений, 60 килограммов, по плану 80", "фраза VoiceOver, облегчённый день")
    t.check(PlanText.spoken(.benchPress, sets: 1, reps: 1, weightKg: 62.5, planWeightKg: 62.5)
            == "Жим лёжа, 1 подход по 1 повторению, 62,5 килограмма", "фраза VoiceOver, вес по плану")
}
