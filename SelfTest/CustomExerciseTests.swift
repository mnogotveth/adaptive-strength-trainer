import Foundation

// Свои упражнения: совместимость файлов,
// справочник, веса, ход тренировки, запись. Ответы взяты из таблиц постановки или
// посчитаны вручную, расчёт рядом с проверкой.

func runCustomExerciseTests(_ t: TestRunner) {
    compatibilityTests(t)
    versionTests(t)
    rejectionTests(t)
    catalogTests(t)
    gridTests(t)
    customAdviceTests(t)
    customGuideTests(t)
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("custom-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    do {
        try customRecordingTests(t, root: root)
    } catch {
        t.check(false, "запись своего упражнения: неожиданная ошибка \(error)")
    }
    countingSampleTests(t)
    customTextTests(t)
}

// MARK: - Образцы версии 1

// Точный вывод PlanJSON.encode на коде ДО своих упражнений (коммит 235f3c2), снят отдельной
// программой. Не переписывать по новому выводу: проверка потеряет смысл.
private let oldProgramJSON = """
{
  "cycle_start" : {
    "date" : 1768204800,
    "day_id" : "00000000-0000-4000-8000-000000000002"
  },
  "days" : [
    {
      "exercises" : [
        {
          "exercise" : "squat",
          "id" : "00000000-0000-4000-8000-000000000011",
          "plan_weight_kg" : 80,
          "reps" : 8,
          "sets" : 3,
          "target_reserve" : "1-2"
        },
        {
          "exercise" : "benchPress",
          "id" : "00000000-0000-4000-8000-000000000012",
          "plan_weight_kg" : 62.5,
          "reps" : 5,
          "sets" : 4,
          "target_reserve" : "0"
        }
      ],
      "id" : "00000000-0000-4000-8000-000000000001",
      "title" : "День А"
    },
    {
      "exercises" : [
        {
          "exercise" : "deadlift",
          "id" : "00000000-0000-4000-8000-000000000021",
          "plan_weight_kg" : 102.5,
          "reps" : 4,
          "sets" : 3,
          "target_reserve" : "1-2"
        },
        {
          "exercise" : "overheadPress",
          "id" : "00000000-0000-4000-8000-000000000022",
          "plan_weight_kg" : 20,
          "reps" : 10,
          "sets" : 3,
          "target_reserve" : "3+"
        }
      ],
      "id" : "00000000-0000-4000-8000-000000000002",
      "title" : "День Б"
    }
  ],
  "format_version" : 1
}
"""

private let oldAssignmentJSON = """
{
  "created_at" : 1768204800,
  "day_id" : "00000000-0000-4000-8000-000000000001",
  "day_title" : "День А",
  "exercises" : [
    {
      "exercise" : "squat",
      "plan_weight_kg" : 80,
      "reps" : 8,
      "sets" : 3,
      "target_reserve" : "1-2",
      "weight_kg" : 60
    },
    {
      "exercise" : "benchPress",
      "plan_weight_kg" : 62.5,
      "reps" : 5,
      "sets" : 4,
      "target_reserve" : "0",
      "weight_kg" : 47.5
    }
  ],
  "format_version" : 1,
  "readiness_multiplier" : 0.75,
  "readiness_zone" : "yellow"
}
"""

private let oldSetsCSV = """
set,exercise,weight_kg,t_start,t_end,reps_counted,reps_actual,rir
1,squat,62.50,1.000000,30.500000,8,7,1-2

"""

// Образец версии 2 написан руками по постановке (раздел 3.5), а не получен из encode:
// переименованный ключ прошёл бы «туда и обратно», но не прочитал бы файлы пользователя.
private let programSampleV2 = """
{"format_version": 2, "days": [{"id": "11111111-1111-1111-1111-111111111111", "title": "День В", "exercises": [
  {"id": "22222222-2222-2222-2222-222222222222", "exercise": "custom-row", "sets": 3, "reps": 8,
   "custom": {"name": "Тяга блока", "equipment": "machine", "weight_step_kg": 5},
   "target_reserve": "1-2", "plan_weight_kg": 40}]}],
 "cycle_start": {"day_id": "11111111-1111-1111-1111-111111111111", "date": 1768204800},
 "custom_exercises": [
  {"exercise": "custom-row", "custom": {"name": "Тяга блока", "equipment": "machine", "weight_step_kg": 5}, "is_removed": false},
  {"exercise": "custom-press", "custom": {"name": "Жим узким хватом", "equipment": "barbell", "weight_step_kg": 2.5, "bar_weight_kg": 15},
   "is_removed": true}]}
"""

/// Задание, как его описывал прежний код: по нему видно, что прочтут старые часы.
private struct OldAssignment: Decodable {
    struct Item: Decodable {
        var exercise: Exercise
        var sets: Int
        var reps: Int
        var target_reserve: ReserveMark
        var plan_weight_kg: Double
        var weight_kg: Double
    }

    var format_version: Int
    var created_at: Date
    var day_id: UUID
    var day_title: String
    var readiness_zone: String?
    var readiness_multiplier: Double
    var exercises: [Item]
}

// MARK: - Помощники

private let now = Date(timeIntervalSince1970: 1_768_204_800)

private func own(_ name: String, _ equipment: Equipment, step: Double? = nil, bar: Double? = nil) -> TrainingExercise {
    .custom(name: name, equipment: equipment, weightStepKg: step, barWeightKg: bar)
}

private func planned(_ exercise: TrainingExercise, _ weight: Double, sets: Int = 3, reps: Int = 8) -> PlannedExercise {
    PlannedExercise(id: UUID(), exercise: exercise, sets: sets, reps: reps, targetReserve: .oneOrTwo, planWeightKg: weight)
}

private func trainingDay(_ title: String, _ items: [PlannedExercise]) -> TrainingDay {
    TrainingDay(id: UUID(), title: title, exercises: items)
}

private func program(_ days: [TrainingDay], _ customs: [TrainingExercise]) -> TrainingProgram {
    TrainingProgram(days: days, cycleStart: CycleStart(dayID: days[0].id, date: now),
                    customExercises: customs.map { CustomExercise(exercise: $0) })
}

private func text<T: PlanDocument>(_ document: T) -> String {
    (try? PlanJSON.encode(document)).map { String(decoding: $0, as: UTF8.self) } ?? "не закодировано"
}

private func decodeError<T: PlanDocument>(_ type: T.Type, _ json: String) -> PlanJSON.FormatError? {
    do { _ = try PlanJSON.decode(type, from: Data(json.utf8)) } catch { return error as? PlanJSON.FormatError }
    return nil
}

private func isInvalid<T: PlanDocument>(_ type: T.Type, _ json: String) -> Bool {
    if case .invalid = decodeError(type, json) { true } else { false }
}

private func has(_ json: String, version: Int) -> Bool { json.contains("\"format_version\" : \(version)") }

// MARK: - Файлы

private func compatibilityTests(_ t: TestRunner) {
    t.section("Свои упражнения: файлы версии 1 не изменились")
    do {
        let program = try PlanJSON.decode(TrainingProgram.self, from: Data(oldProgramJSON.utf8))
        t.check(program.customExercises.isEmpty && program.days.map { $0.exercises.map(\.exercise) }
                    == [[.squat, .benchPress], [.deadlift, .overheadPress]], "старая программа читается, справочник пуст")
        t.check(text(program) == oldProgramJSON, "после записи программа побайтно та же, \(oldProgramJSON.utf8.count) байт")
        let assignment = try PlanJSON.decode(DayAssignment.self, from: Data(oldAssignmentJSON.utf8))
        t.check(assignment.customExercises.isEmpty && assignment.exercises.map(\.weightKg) == [60, 47.5], "старое задание читается")
        t.check(text(assignment) == oldAssignmentJSON, "после записи задание побайтно то же, \(oldAssignmentJSON.utf8.count) байт")

        let rows = try Recording.parseCSV(Recording.SetRow.self, from: Data(oldSetsCSV.utf8))
        t.check(String(decoding: Recording.csvData(rows), as: UTF8.self) == oldSetsCSV, "sets.csv: старая строка та же после чтения и записи")
        let row = Recording.SetRow(setNumber: 2, exercise: own("Тяга", .machine).code, weightKg: 40, tStart: 40, tEnd: 70,
                                   repsActual: 8, rir: .zero)
        let mixed = try Recording.parseCSV(Recording.SetRow.self, from: Recording.csvData(rows + [row]))
        t.check(mixed == rows + [row] && Recording.formatVersion == 1, "sets.csv со старым и новым кодом читается, версия записи прежняя")
    } catch {
        t.check(false, "файлы версии 1: неожиданная ошибка \(error)")
    }
}

private func versionTests(_ t: TestRunner) {
    t.section("Свои упражнения: версия файла и старые приложения")
    let row = TrainingExercise(code: "custom-row", name: "Тяга блока", equipment: .machine, weightStepKg: 5)
    let narrow = TrainingExercise(code: "custom-press", name: "Жим узким хватом", equipment: .barbell, weightStepKg: 2.5, barWeightKg: 15)
    let sample = try? PlanJSON.decode(TrainingProgram.self, from: Data(programSampleV2.utf8))
    t.check(sample?.customExercises == [CustomExercise(exercise: row), CustomExercise(exercise: narrow, isRemoved: true)]
                && sample?.days.first?.exercises.first?.exercise == row && sample?.days.first?.exercises.first?.planWeightKg == 40,
            "программа версии 2: образец, написанный руками")

    let curl = own("Сгибания", .dumbbell), press = own("Жим; узкий «хват»", .barbell, step: 5, bar: 15)
    let base = trainingDay("Базовый", [planned(.squat, 80)])
    let mixed = trainingDay("Со своим", [planned(.benchPress, 60), planned(curl, 12), planned(press, 15)])
    let both = program([base, mixed], [curl, press])
    do {
        let json = text(both)
        t.check(has(json, version: 2), "справочник не пуст: программа версии 2")
        t.check(try PlanJSON.decode(TrainingProgram.self, from: Data(json.utf8)) == both, "программа со своими: туда и обратно")
        var empty = both
        empty.days = [base]
        t.check(has(text(empty), version: 2), "в днях только базовые, но справочник есть: тоже версия 2")

        func assignment(_ day: TrainingDay) -> DayAssignment? {
            .make(day: day, readiness: .notCalculated, now: now, customExercises: both.activeCustomExercises)
        }
        guard let plain = assignment(base), let custom = assignment(mixed) else {
            t.check(false, "задания построены")
            return
        }
        let plainText = text(plain), customText = text(custom)
        t.check(has(plainText, version: 1) && plainText.contains("custom_exercises"), "день из базовых: задание версии 1, свои едут рядом")
        t.check(has(customText, version: 2), "день со своим: задание версии 2")
        t.check(try PlanJSON.decode(DayAssignment.self, from: Data(plainText.utf8)) == plain
                    && PlanJSON.decode(DayAssignment.self, from: Data(customText.utf8)) == custom, "оба задания: туда и обратно")
        t.check(plain.availableExercises == TrainingExercise.base + [curl, press], "на часах можно выбрать базовые и свои")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let old = try decoder.decode(OldAssignment.self, from: Data(plainText.utf8))
        t.check(old.format_version == 1 && old.exercises.map(\.exercise) == [.squat] && old.exercises[0].weight_kg == 80,
                "прежний декодер читает задание версии 1 с ключом custom_exercises")
        t.check((try? decoder.decode(OldAssignment.self, from: Data(customText.utf8))) == nil,
                "день со своим упражнением прежний декодер не принимает и без проверки версии")

        t.check(decodeError(TrainingProgram.self, json.replacingOccurrences(of: "\"format_version\" : 2", with: "\"format_version\" : 3"))
                    == .unsupportedVersion(found: 3, supported: 2), "программа версии 3: ошибка версии")
        t.check(decodeError(DayAssignment.self, customText.replacingOccurrences(of: "\"format_version\" : 2", with: "\"format_version\" : 3"))
                    == .unsupportedVersion(found: 3, supported: 2), "задание версии 3: ошибка версии")
        t.check(plain.hasSameContent(as: plain) && !{ var copy = plain; copy.customExercises = [curl]; return copy }().hasSameContent(as: plain),
                "изменился только список своих: задание передаётся заново")

        // Худший случай: полный справочник, названия по 40 русских букв (2 байта каждая).
        let many = (0..<PlanLimits.customExercises).map { own(String(repeating: "Ж", count: 38) + String($0 + 10), .barbell) }
        let largest = program([base], many)
        let size = DayAssignment.make(day: base, readiness: .notCalculated, now: now, customExercises: many).map { text($0).utf8.count } ?? 0
        t.check(largest.validationError == nil && size > 0, "справочник из 50 годится")
        t.info("задание с полным справочником: \(size) байт")
    } catch {
        t.check(false, "версии: неожиданная ошибка \(error)")
    }
}

private func rejectionTests(_ t: TestRunner) {
    t.section("Свои упражнения: неверные определения")
    let row = own("Тяга блока", .machine)
    let good = text(program([trainingDay("День", [planned(.squat, 80), planned(row, 40)])], [row]))
    t.check(decodeError(TrainingProgram.self, good) == nil, "образец верен")
    for (what, from, to) in [
        ("неизвестный снаряд", "\"machine\"", "\"kettlebell\""),
        ("шаг не из списка", "\"weight_step_kg\" : 5", "\"weight_step_kg\" : 3"),
        ("шаг 0", "\"weight_step_kg\" : 5", "\"weight_step_kg\" : 0"),
        ("отрицательный шаг", "\"weight_step_kg\" : 5", "\"weight_step_kg\" : -5"),
        ("код базового у своего", row.code, "deadlift"),
        ("код с пробелом", row.code, "custom 1"),
        ("пустой код", row.code, ""),
        ("код из 65 знаков", row.code, String(repeating: "a", count: 65)),
        ("пустое название", "Тяга блока", " "),
        ("название из 41 знака", "Тяга блока", String(repeating: "т", count: 41)),
        ("перевод строки в названии", "Тяга блока", "Тяга\\nблока"),
        ("название базового", "Тяга блока", "присед"),
    ] {
        let changed = good.replacingOccurrences(of: from, with: to)
        t.check(changed != good && isInvalid(TrainingProgram.self, changed), "\(what): invalid")
    }
    let foreign = good.replacingOccurrences(of: row.code, with: "fedb-Seated_Row")
    t.check(decodeError(TrainingProgram.self, foreign) == nil, "код с другой приставкой: годится, тип от приставки не зависит")

    // Числа, которых в JSON не бывает: ошибка проверки, а не падение.
    for bad in [Double.nan, .infinity, -.infinity, 0, 1e-300] {
        let broken = TrainingExercise(code: row.code, name: "Тяга", equipment: .machine, weightStepKg: bad)
        t.check(broken.validationError != nil && broken.weightGrid.maxStep > 0
                    && trainingDay("День", [planned(broken, 40)]).validationError != nil, "шаг \(bad): отклонён без падения")
    }
    for (bar, good) in [(20.0, true), (15, true), (10, true), (17, false), (.nan, false)] {
        let item = TrainingExercise(code: row.code, name: "Жим", equipment: .barbell, weightStepKg: 2.5, barWeightKg: bar)
        t.check((item.validationError == nil) == good, "гриф \(bar): \(good ? "годится" : "отклонён")")
    }
    t.check(TrainingExercise(code: row.code, name: "Жим", equipment: .barbell, weightStepKg: 2.5).validationError != nil,
            "штанга без грифа: отклонена")
    t.check(TrainingExercise(code: row.code, name: "Тяга", equipment: .machine, weightStepKg: 5, barWeightKg: 20).validationError != nil,
            "гриф у тренажёра: отклонён")

    // Справочник и дни обязаны совпадать.
    var renamed = row
    renamed.name = "Другое"
    t.check(program([trainingDay("День", [planned(renamed, 40)])], [row]).validationError != nil, "в дне другое название: отклонено")
    t.check(program([trainingDay("День", [planned(row, 40)])], []).validationError != nil, "упражнения нет в справочнике: отклонено")
    t.check(program([trainingDay("День", [planned(.squat, 80)])], [row, row]).validationError != nil, "код дважды: отклонено")
    var assignment = DayAssignment.make(day: trainingDay("День", [planned(row, 40)]), readiness: .notCalculated, now: now, customExercises: [row])
    assignment?.customExercises = [renamed]
    t.check(assignment?.validationError != nil, "в задании два описания одного кода: отклонено")

    var stale = program([trainingDay("А", [planned(.squat, 80), planned(row, 40)])], [row])
    let oldDay = stale.days[0]
    t.check(stale.removeExercise(code: row.code) == nil && stale.validationError == nil, "упражнение убрано, программа верна")
    stale.saveDay(oldDay)
    t.check(stale.validationError != nil, "день с убранным упражнением: отклонён")

    var bare = DayAssignment.make(day: trainingDay("День", [planned(row, 40)]), readiness: .notCalculated, now: now, customExercises: [row])
    bare?.customExercises = []
    t.check(bare?.availableExercises == TrainingExercise.base + [row], "упражнение дня можно выбрать и без справочника в задании")
}

// MARK: - Справочник

private func catalogTests(_ t: TestRunner) {
    t.section("Свои упражнения: создать, изменить, убрать, вернуть")
    let row = own("Тяга блока", .machine), fly = own("Разводка", .dumbbell)
    var p = program([trainingDay("А", [planned(.squat, 80)]), trainingDay("Б", [planned(.deadlift, 100)])], [])
    let codePattern = row.code.hasPrefix("custom-") && UUID(uuidString: String(row.code.dropFirst(7))) != nil && row.code == row.code.lowercased()
    t.check(codePattern && row.code != own("Тяга блока", .machine).code, "код: custom- и UUID строчными, каждый раз новый")

    var padded = row
    padded.name = "  Тяга блока \n"
    t.check(p.addExercise(padded) == nil && p.addExercise(fly) == nil && p.activeCustomExercises == [row, fly], "созданы два, пробелы по краям обрезаны")
    t.check(p.availableExercises == TrainingExercise.base + [row, fly], "в выборе базовые, потом свои")
    let before = p
    for (what, new) in [("название базового в другом регистре", own("ЖИМ ЛЁЖА", .dumbbell)), ("название своего в другом регистре", own("тяга Блока", .dumbbell)),
                        ("пустое название", own("  ", .dumbbell)), ("тот же код", TrainingExercise(code: row.code, name: "Новое", equipment: .machine, weightStepKg: 5)),
                        ("код базового", TrainingExercise(code: "squat", name: "Новое", equipment: .machine, weightStepKg: 5)),
                        ("шаг не из списка", own("Новое", .machine, step: 3))] {
        let reason = p.addExercise(new)
        t.check(reason != nil && p == before, "\(what): отказ «\(reason ?? "")», программа не тронута")
    }

    p.days[0].exercises.append(planned(row, 40))
    p.days[1].exercises = [planned(row, 45)]
    t.check(p.validationError == nil, "упражнение стоит в двух днях")
    var renamed = row
    renamed.name = "Тяга верхнего блока"
    t.check(p.updateExercise(renamed) == nil && p.validationError == nil, "переименовано")
    let inDays = p.days.flatMap(\.exercises).map(\.exercise).filter { $0.base == nil }
    t.check(inDays.map(\.code) == [row.code, row.code] && inDays.allSatisfy { $0.name == renamed.name }
                && p.customExercises[0].exercise.code == row.code && p.customExercises[0].exercise.name == renamed.name,
            "код прежний, новое название в справочнике и в обоих днях")
    t.check(p.exerciseName(code: row.code) == "Тяга верхнего блока", "история по старому коду находит новое название")
    let sameName = p.updateExercise(renamed)
    t.check(sameName == nil, "сохранение без смены названия: своё название не считается занятым")
    var clash = renamed
    clash.name = "разводка"
    t.check(p.updateExercise(clash) != nil, "переименовать в занятое нельзя")
    let otherEquipment = TrainingExercise(code: row.code, name: renamed.name, equipment: .dumbbell, weightStepKg: 2)
    t.check(p.updateExercise(otherEquipment) != nil && p.customExercises[0].exercise == renamed, "сменить снаряд нельзя")
    t.check(p.updateExercise(.squat) != nil, "базовое через справочник не меняется")

    // Старая запись знает только код: по нему же выбирается следующий день.
    let session = CompletedSession(date: now.addingTimeInterval(60), exerciseCodes: [row.code, "squat"])
    t.check(ProgramCycle.nextDay(in: p, sessions: [session])?.title == "Б", "круг дней двигает и запись, сделанная до переименования")

    var step = renamed
    step.weightStepKg = 10
    // Сетка 10, 20, 30...: 40 остаётся, 45 посередине между 40 и 50, при равенстве вниз.
    t.check(p.updateExercise(step) == nil && p.days[0].exercises[1].planWeightKg == 40 && p.days[1].exercises[0].planWeightKg == 40,
            "шаг 5 → 10: 40 → \(fmt(p.days[0].exercises[1].planWeightKg)), 45 → \(fmt(p.days[1].exercises[0].planWeightKg))")
    t.check(p.days[0].exercises[0].planWeightKg == 80, "вес другого упражнения не тронут")

    // Редактор дня открыли до правки: старое название и вес не с новой сетки.
    var stale = p.days[0]
    stale.exercises[1] = planned(row, 45)
    p.saveDay(stale)
    t.check(p.days.count == 2 && p.days[0].exercises[1].exercise == step && p.days[0].exercises[1].planWeightKg == 40 && p.validationError == nil,
            "запись дня берёт определение из справочника")

    let refused = p.removeExercise(code: row.code)
    t.check(refused?.contains("«Б»") == true && p.days(with: row.code).map(\.title) == ["А", "Б"], "единственное в дне Б: «\(refused ?? "")»")
    p.days[1].exercises.append(planned(.deadlift, 100))
    t.check(p.removeExercise(code: row.code) == nil && p.days(with: row.code).isEmpty && p.validationError == nil
                && p.days.map { $0.exercises.map(\.exercise) } == [[.squat], [.deadlift]], "убрано из обоих дней")
    t.check(p.activeCustomExercises == [fly] && p.customExercises.count == 2 && p.exerciseName(code: row.code) == renamed.name,
            "в выборе его нет, название по коду находится: «\(p.exerciseName(code: row.code))»")
    t.check(p.removeExercise(code: row.code) != nil, "убрать второй раз нельзя")
    let sent = DayAssignment.next(program: p, records: [], readiness: .notCalculated, now: now)
    t.check(sent?.customExercises == [fly] && sent?.formatVersion == 1, "на часы едут только неубранные")
    t.check(p.addExercise(TrainingExercise(code: row.code, name: "Новое", equipment: .machine, weightStepKg: 5)) != nil, "код убранного не занять")
    do {
        t.check(try PlanJSON.decode(TrainingProgram.self, from: PlanJSON.encode(p)) == p, "убранное переживает запись и чтение")
    } catch {
        t.check(false, "убранное переживает запись и чтение: \(error)")
    }

    let twin = own(renamed.name, .machine)
    t.check(p.addExercise(twin) == nil && p.restoreExercise(code: row.code) != nil, "название занято новым: вернуть нельзя")
    t.check(p.removeExercise(code: twin.code) == nil && p.restoreExercise(code: row.code) == nil && p.activeCustomExercises == [step, fly],
            "название освободилось: возвращено со своим шагом")
    t.check(p.exerciseName(code: "squat") == "Присед" && p.exerciseName(code: "custom-000") == "Своё упражнение" && p.exerciseName(code: "lunge") == "lunge",
            "незнакомые коды: «Своё упражнение» и код как есть")

    while p.customExercises.count < 50 { p.addExercise(own("Упражнение \(p.customExercises.count)", .machine)) }
    t.check(p.validationError == nil && p.addExercise(own("Лишнее", .machine)) != nil && p.customExercises.count == 50, "51-е упражнение: отказ")
}

// MARK: - Сетка и совет

private func gridTests(_ t: TestRunner) {
    t.section("Свои упражнения: сетка веса")
    // Снаряд, шаг, гриф; последний шаг колёсика, верх, наименьший вес плана: таблица 3.3.
    let table: [(Equipment, Double, Double?, Int, Double, Double)] = [
        (.barbell, 2.5, 20, 120, 300, 20), (.barbell, 5, 15, 60, 300, 15), (.barbell, 2.5, 10, 120, 300, 10),
        (.dumbbell, 1, nil, 100, 100, 1), (.dumbbell, 2, nil, 50, 100, 2), (.dumbbell, 2.5, nil, 40, 100, 2.5),
        (.machine, 1, nil, 200, 200, 1), (.machine, 2.5, nil, 120, 300, 2.5), (.machine, 5, nil, 60, 300, 5), (.machine, 10, nil, 30, 300, 10),
        (.bodyweight, 1.25, nil, 80, 100, 0), (.bodyweight, 2.5, nil, 40, 100, 0), (.bodyweight, 5, nil, 20, 100, 0),
    ]
    for (equipment, step, bar, maxStep, top, bottom) in table {
        let item = own("Упражнение", equipment, step: step, bar: bar)
        let grid = item.weightGrid
        t.check(grid.maxStep == maxStep && grid.planRange == bottom...top, "\(equipment.title), шаг \(fmt(step)): план \(fmt(grid.planRange.lowerBound))-\(fmt(grid.planRange.upperBound)) кг, ступеней \(grid.maxStep)")
        // Колёсико считает от нуля, план от наименьшего веса: веса обязаны совпасть точно.
        t.check((grid.startStep...grid.maxStep).allSatisfy { PlanLimits.isPlanWeight(grid.kg(step: $0), for: item) && grid.step(kg: grid.kg(step: $0)) == $0 },
                "  каждая ступень колёсика годится для плана")
    }
    t.check(Equipment.allCases.allSatisfy { $0.weightSteps.contains($0.defaultWeightStep) }, "обычный шаг есть среди доступных")
    t.check(TrainingExercise.base.allSatisfy { $0.loadParameters == .standard && $0.weightGrid == WeightGrid(stepKg: 2.5, maxStep: 120, startStep: 8) },
            "у базовых сетка и параметры расчёта прежние")

    for (item, plan, expected) in [(own("Г", .dumbbell), 20.0, 18.0), (own("Т", .machine), 40, 35), (own("С", .bodyweight), 0, 0)] {
        let made = DayAssignment.make(day: trainingDay("День", [planned(item, plan)]), readiness: .zone(.yellow, multiplier: 0.9), now: now)
        let weight = made?.exercises.first?.weightKg ?? -1
        t.check(weight == expected && made?.validationError == nil, "готовность 0,9, \(item.equipment.title) \(fmt(plan)): \(fmt(weight)), ожидалось \(fmt(expected))")
        if item.equipment == .bodyweight { t.check(made?.isLightened == false, "  об облегчении приложение не говорит") }
    }
    func change(_ item: TrainingExercise, to step: Double, bar: Double? = nil, plan: Double) -> Double {
        var p = program([trainingDay("День", [planned(item, plan)])], [item])
        var new = item
        new.weightStepKg = step
        new.barWeightKg = bar
        t.check(p.validationError == nil && p.updateExercise(new) == nil && p.validationError == nil, "  после смены программа верна")
        return p.days[0].exercises[0].planWeightKg
    }
    let dumbbell = change(own("Г", .dumbbell), to: 2.5, plan: 18)
    t.check(dumbbell == 17.5, "шаг гантелей 2 → 2,5, план 18: \(fmt(dumbbell)), ожидалось 17,5")
    let machine = change(own("Т", .machine), to: 1, plan: 300)
    t.check(machine == 200, "шаг тренажёра 5 → 1, план 300: \(fmt(machine)), верх новой сетки 200")
    let bar = change(own("Ш", .barbell, bar: 10), to: 2.5, bar: 20, plan: 12.5)
    t.check(bar == 20, "гриф 10 → 20, план 12,5: \(fmt(bar)), легче грифа нельзя")
}

private func customAdviceTests(_ t: TestRunner) {
    t.section("Свои упражнения: совет, задано 8 с запасом 1-2 (должны мочь 9-10)")
    struct Case {
        var equipment: Equipment
        var weight: Double
        var reps: Int
        var reserve: ReserveMark
        var e: Int
        var expected: Double
        var target: Int
        var text: String
    }
    let cases = [
        // 20 · 1,04 = 20,8: ближе к 20, чем к 22.
        Case(equipment: .dumbbell, weight: 20, reps: 8, reserve: .threeOrMore, e: 1, expected: 20, target: 9, text: "Было легко: +1 повторение"),
        // 12 % обрезаны до 10 %: ровно 22.
        Case(equipment: .dumbbell, weight: 20, reps: 10, reserve: .threeOrMore, e: 3, expected: 22, target: 8, text: "Было легко: +2 кг"),
        // 20 · 0,84 = 16,8, повторения недоделаны: вниз.
        Case(equipment: .dumbbell, weight: 20, reps: 5, reserve: .zero, e: -4, expected: 16, target: 8, text: "Недоделано 3: −4 кг"),
        Case(equipment: .machine, weight: 40, reps: 8, reserve: .zero, e: -1, expected: 40, target: 7, text: "Было тяжело: −1 повторение"),
        // 40 · 1,1 = 44: ближайшая 45 выше предела, остаётся 40.
        Case(equipment: .machine, weight: 40, reps: 10, reserve: .threeOrMore, e: 3, expected: 40, target: 9, text: "Было легко: +1 повторение"),
        Case(equipment: .bodyweight, weight: 0, reps: 8, reserve: .threeOrMore, e: 1, expected: 0, target: 9, text: "Было легко: +1 повторение"),
        Case(equipment: .bodyweight, weight: 10, reps: 8, reserve: .threeOrMore, e: 1, expected: 10, target: 9, text: "Было легко: +1 повторение"),
        Case(equipment: .bodyweight, weight: 10, reps: 12, reserve: .threeOrMore, e: 5, expected: 10, target: 9, text: "Было легко: +1 повторение"),
        Case(equipment: .bodyweight, weight: 0, reps: 5, reserve: .zero, e: -4, expected: 0, target: 4, text: "Недоделано 3: −4 повторения"),
        Case(equipment: .bodyweight, weight: 10, reps: 5, reserve: .zero, e: -4, expected: 10, target: 4, text: "Недоделано 3: −4 повторения"),
        Case(equipment: .bodyweight, weight: 100, reps: 0, reserve: .zero, e: -9, expected: 100, target: 1, text: "Недоделано 8: −7 повторений"),
        Case(equipment: .bodyweight, weight: 0, reps: 8, reserve: .oneOrTwo, e: 0, expected: 0, target: 8, text: "Запас в цели, повторений столько же"),
    ]
    for c in cases {
        let item = own("Упражнение", c.equipment)
        let set = LoadSetResult(weight: c.weight, targetReps: 8, actualReps: c.reps, reserve: c.reserve)
        guard let advice = LoadAdjuster.nextSet(after: set, parameters: item.loadParameters) else {
            t.check(false, "\(item.equipment.title) \(fmt(c.weight)): совет есть")
            continue
        }
        let short = advice.shortText(offeredWeight: advice.planWeight, isHeldByReadiness: false)
        t.check(advice.repDeviation == c.e && advice.planWeight == c.expected && advice.repTarget == c.target && short == c.text,
                "\(item.equipment.title) \(fmt(c.weight)), \(c.reps) повт., «\(c.reserve.code)», e = \(advice.repDeviation): \(fmt(advice.planWeight)) × \(advice.repTarget), «\(short)»; ожидалось \(fmt(c.expected)) × \(c.target)")
        if c.equipment == .bodyweight {
            t.check(!advice.text.contains("кг") && !advice.text.lowercased().contains("вес"), "  полный текст о весе молчит: «\(advice.text)»")
        }
    }
    // Между тренировками две недоделанные прощаются (правило шага 006): −4 + 2 = −2.
    let pullUps = own("Подтягивания", .bodyweight).loadParameters
    let next = LoadAdjuster.nextWorkout(sets: [LoadSetResult(weight: 0, targetReps: 8, actualReps: 5, reserve: .zero)], parameters: pullUps)
    t.check(next?.weight == 0 && next?.repTarget == 6, "свой вес на следующую тренировку: \(next?.repTarget ?? -1) повторений, ожидалось 8 − (4 − 2) = 6")
}

// MARK: - Ход тренировки

/// Если задание не собралось, возвращается пустое: проверки ниже не пройдут, но самотест дойдёт до конца.
private func assignment(_ items: [(TrainingExercise, Double)], multiplier: Double = 1, sets: Int = 3) -> DayAssignment {
    DayAssignment.make(day: trainingDay("День", items.map { planned($0.0, $0.1, sets: sets) }),
                       readiness: .zone(multiplier < 1 ? .yellow : .green, multiplier: multiplier), now: now,
                       customExercises: items.map(\.0).filter { $0.base == nil })
        ?? DayAssignment(createdAt: now, dayID: UUID(), dayTitle: "", readinessMultiplier: 1, exercises: [])
}

private func customGuideTests(_ t: TestRunner) {
    t.section("Свои упражнения: ход тренировки")
    typealias Guide = WatchFlow.WorkoutGuide
    let curl = own("Сгибания", .dumbbell), pullUps = own("Подтягивания", .bodyweight), row = own("Тяга", .machine)
    func label(_ exercise: TrainingExercise, _ kg: Double, _ reps: Int, _ rir: Recording.RepsInReserve) -> WatchFlow.SetLabel {
        WatchFlow.SetLabel(exercise: exercise, weightStep: exercise.weightGrid.step(kg: kg), reps: reps, rir: rir)
    }
    func draft(_ g: Guide, counted: Int? = nil) -> WatchFlow.SetDraft {
        g.draft(from: WatchFlow.SetDraft(setNumber: 1, countedExercise: g.exercise, countedReps: counted, lastWeightSteps: [:]))
    }

    var g = Guide(assignment: assignment([(curl, 12), (pullUps, 0), (.squat, 80)]))
    t.check(g.exercises == TrainingExercise.base + [curl, pullUps] && g.weightStep == 6 && draft(g).weightKg == 12, "гантели 12 кг это шаг 6, а не 5: \(g.weightStep)")
    t.check(draft(g).reps == 8, "колёсико повторений на цели: \(draft(g).reps)")
    g.select(weightStep: 51)
    t.check(g.weightStep == 6, "шаг 51 вне сетки гантелей (50): вес прежний")
    var changed = draft(g)
    changed.changeExercise(to: pullUps)
    t.check(changed.weightStep == 0 && changed.weightKg == 0, "в подписи сменили на подтягивания: вес их, 0")
    changed.changeExercise(to: .squat)
    t.check(changed.weightKg == 80, "сменили на присед: вес приседа, \(fmt(changed.weightKg))")
    changed.changeExercise(to: .deadlift)
    t.check(changed.weightKg == 20, "сменили на становую вне плана: гриф, \(fmt(changed.weightKg))")

    g.setSaved(label(curl, 12, 10, .threeOrMore))
    // 12 · 1,1 = 13,2: ближайшая 14 выше предела, остаётся 12, цель 9.
    t.check(g.target?.reps == 9 && draft(g).reps == 9 && g.weightStep == 6, "совет поднял цель: колёсико на \(draft(g).reps)")
    g.select(exercise: pullUps)
    g.setSaved(label(pullUps, 0, 5, .zero))
    t.check(g.target?.reps == 4 && g.weightStep == 0 && g.advice?.changeText == "−4 повт., недоделано 3" && g.advice?.shortText == "Недоделано 3: −4 повторения",
            "подтягивания 5 из 8, «0»: цель \(g.target?.reps ?? 0), «\(g.advice?.shortText ?? "")»")

    var free = Guide(assignment: nil, exercises: TrainingExercise.base + [curl, row])
    free.select(exercise: row)
    t.check(free.weightStep == 1 && draft(free).reps == 0, "без плана первый подход: вес одна ступень, повторения 0")
    free.setSaved(label(row, 40, 11, .oneOrTwo))
    t.check(draft(free).reps == 11 && draft(free).weightKg == 40 && draft(free, counted: 7).reps == 7, "дальше повторения прошлого подхода; если счёт был, то он")
    free.select(exercise: curl)
    t.check(draft(free).reps == 0 && free.weightStep == 1, "у другого упражнения своя память")

    // Облегчённый день. Свой вес не снижается, но и повторения не растут.
    let held = "Облегчённый день: повторения не добавляем"
    for (weight, multiplier, reps, text) in [(0.0, 0.9, 8, held), (10, 0.9, 8, held), (0, 1, 9, "Было легко: +1 повторение")] {
        var g = Guide(assignment: assignment([(pullUps, weight)], multiplier: multiplier))
        let offered = g.exercise.weightGrid.kg(step: g.weightStep)
        g.setSaved(label(pullUps, offered, 8, .threeOrMore))
        t.check(g.target?.reps == reps && g.advice?.shortText == text,
                "свой вес +\(fmt(weight)), готовность \(fmt(multiplier)), «3+»: цель \(g.target?.reps ?? 0), «\(g.advice?.shortText ?? "")»")
    }
    var eased = Guide(assignment: assignment([(pullUps, 0)], multiplier: 0.9))
    eased.setSaved(label(pullUps, 0, 5, .zero))
    t.check(eased.target?.reps == 4, "в облегчённый день снижать можно: цель \(eased.target?.reps ?? 0)")

    // Наименьший вес снаряда готовность не снижает, но и повышать нагрузку в такой день нельзя.
    for (item, weight) in [(curl, 2.0), (row, 5), (TrainingExercise.squat, 20)] {
        var g = Guide(assignment: assignment([(item, weight)], multiplier: 0.5))
        g.setSaved(label(item, weight, 8, .threeOrMore))
        t.check(g.target?.reps == 8 && g.advice?.weightKg == weight && g.advice?.isHeldByReadiness == true,
                "\(item.name) \(fmt(weight)), готовность 0.5, «3+»: цель \(g.target?.reps ?? 0), вес тот же")
    }
    // Цель не выходит за колёсико часов (50).
    let long = DayAssignment.make(day: trainingDay("День", [planned(pullUps, 0, reps: 50)]), readiness: .notCalculated, now: now, customExercises: [pullUps])
    var limit = Guide(assignment: long)
    limit.setSaved(label(pullUps, 0, 50, .threeOrMore))
    t.check(limit.target?.reps == 50, "цель 50 и «3+»: остаётся \(limit.target?.reps ?? 0)")

    let detail = Guide(assignment: assignment([(own("Брусья", .bodyweight, step: 1.25), 1.25)])).planDetail(setNumber: 1) ?? ""
    t.check(detail.hasSuffix(";weight=1.25;plan_weight=1.25"), "set_plan пишет 1.25 без искажения: \(detail.suffix(29))")
    t.check([60, 62.5, 1.25, 0, 100].map(Recording.formatShort) == ["60", "62.5", "1.25", "0", "100"], "вес в событиях: 60, 62.5, 1.25, 0, 100")
}

// MARK: - Запись

private func customRecordingTests(_ t: TestRunner, root: URL) throws {
    t.section("Свои упражнения: запись сеанса")
    let name = "Присед; с гантелями, «кубок»"
    let goblet = own(name, .dumbbell), plank = own("Тяга", .machine)
    let motion = SyntheticSetConfig(exercise: .squat, reps: 5, eccentric: 1.5, concentric: 1.5)
    t.check(RepCounter.analyze(SyntheticSet(motion).samples, exercise: .squat).count == 5, "данные: счётчик приседа насчитал бы 5")

    let start = RecordingFixtures.uptime
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
    try recorder.start(WatchFlow.SessionStart(sessionID: UUID(), date: RecordingFixtures.start, systemUptime: start,
                                              timeZone: RecordingFixtures.utc, batteryLevel: 1, deviceModel: nil, osVersion: nil, appVersion: nil))
    var clock = start + 1
    var changes = 0
    /// Подход с движением приседа, каким бы ни было упражнение.
    func perform(_ exercise: TrainingExercise) throws -> WatchFlow.SetDraft {
        try recorder.beginSet(exercise: exercise, uptime: clock)
        t.check(recorder.snapshot.setStartedAt == clock - start && recorder.snapshot.repCount == 0, "\(exercise.name): начало подхода \(fmt(clock - start)) с есть в снимке")
        var config = motion
        config.timeOffset = clock + 0.01
        for sample in SyntheticSet(config).samples {
            if recorder.addMotion(WatchFlow.MotionInput(timestamp: sample.time, userAcceleration: sample.userAcceleration, gravity: sample.gravity,
                                                        rotationRate: Vector3(0, 0, 0)), receivedAtUptime: sample.time) { changes += 1 }
            clock = sample.time
        }
        clock += 1
        return try recorder.endSet(uptime: clock)
    }
    func save(_ draft: WatchFlow.SetDraft, reps: Int) throws {
        var draft = draft
        draft.reps = reps
        try recorder.saveSet(draft.label(rir: .oneOrTwo), uptime: clock)
        clock += 1
    }

    var draft = try perform(goblet)
    t.check(draft.countedReps == nil && draft.reps == 0 && changes == 0, "своё: счёта нет (не 0, а пусто), счёт на экране не менялся")
    t.check(recorder.snapshot.setStartedAt == nil, "подход кончился: начала в снимке нет")
    draft.weightStep = 8
    try save(draft, reps: 5)
    t.check(recorder.snapshot.lastSetTempo == nil, "темпа у своего нет")
    try save(try perform(goblet), reps: 5)
    draft = try perform(.squat)
    t.check(draft.countedReps == 5, "базовое в том же сеансе считается: \(draft.countedReps ?? -1)")
    try save(draft, reps: 5)
    draft = try perform(goblet)
    draft.changeExercise(to: .squat)
    try save(draft, reps: 5)
    draft = try perform(.squat)
    draft.changeExercise(to: plank)
    try save(draft, reps: 6)
    // Сеанс завершён посреди подхода: строка без подписи и тоже без счёта.
    try recorder.beginSet(exercise: goblet, uptime: clock)
    let summary = try recorder.finish(date: RecordingFixtures.start.addingTimeInterval(clock + 5 - start), uptime: clock + 5, batteryLevel: 1)

    let rows = try Recording.parseCSV(Recording.SetRow.self, from: Data(contentsOf: summary.folderURL.appendingPathComponent(Recording.FileName.sets)))
    t.check(rows.map(\.exercise) == [goblet.code, goblet.code, "squat", "squat", plank.code, goblet.code], "sets.csv: коды сохранённых упражнений")
    t.check(rows.map(\.repsCounted) == [nil, nil, 5, nil, nil, nil], "reps_counted только у базового без смены: \(rows.map { $0.repsCounted.map(String.init) ?? "пусто" })")
    // Шаг 8 гантелей это 16 кг; второй раз вес помнится; присед начинается с грифа.
    t.check(rows.prefix(4).map(\.weightKg) == [16, 16, 20, 20], "вес по сетке сохранённого упражнения: \(rows.prefix(4).map { fmt($0.weightKg ?? -1) })")
    t.check(rows.map(\.isCountingSample) == [false, false, true, false, false, false], "для точности годится один подход из шести")

    let events = try Recording.parseCSV(Recording.EventRow.self, from: Data(contentsOf: summary.folderURL.appendingPathComponent(Recording.FileName.events)))
    let info = events.filter { $0.event == "exercise_info" }.map(\.detail)
    t.check(info == ["code=\(goblet.code);equipment=dumbbell;step=2;name=\(name)", "code=\(plank.code);equipment=machine;step=5;name=Тяга"],
            "exercise_info по одному разу на упражнение: \(info)")
    let changed = events.filter { $0.event == "set_exercise_changed" }.map(\.detail)
    t.check(changed == ["set=4;counted_as=\(goblet.code);counted=;saved_as=squat", "set=5;counted_as=squat;counted=5;saved_as=\(plank.code)"],
            "смена своего на базовое и обратно: \(changed)")
    t.check(summary.setCount == 6, "подходов в итоге: \(summary.setCount)")
}

private func countingSampleTests(_ t: TestRunner) {
    t.section("Подходы для оценки точности счёта")
    func row(_ code: String, counted: Int?) -> Recording.SetRow {
        Recording.SetRow(setNumber: 1, exercise: code, weightKg: 20, tStart: 1, tEnd: 30, repsCounted: counted, repsActual: 8, rir: .zero)
    }
    for code in Recording.knownExerciseCodes {
        t.check(row(code, counted: 8).isCountingSample && row(code, counted: 0).isCountingSample && !row(code, counted: nil).isCountingSample,
                "\(code): со счётом (и с нулём) годится, без счёта нет")
    }
    let code = own("Своё", .barbell).code
    t.check(!row(code, counted: nil).isCountingSample && !row(code, counted: 8).isCountingSample && !row("lunge", counted: 8).isCountingSample,
            "своё и незнакомое не годятся, даже если число в строке есть")
}

private func customTextTests(_ t: TestRunner) {
    t.section("Показ веса")
    for (kg, equipment, text, spoken) in [
        (0.0, Equipment.bodyweight as Equipment?, "свой вес", "свой вес"), (10, .bodyweight, "+10 кг", "свой вес плюс 10 килограммов"),
        (1.25, .bodyweight, "+1,25 кг", "свой вес плюс 1,25 килограмма"), (20, .dumbbell, "20 кг", "20 килограммов"),
        (62.5, .barbell, "62,5 кг", "62,5 килограмма"), (0, .barbell, "0 кг", "0 килограммов"), (40, nil, "40 кг", "40 килограммов"),
    ] {
        let shown = WeightDisplay(kg, equipment)
        t.check(shown.text == text && shown.spoken == spoken, "\(equipment?.title ?? "неизвестное"), \(fmt(kg)): «\(shown.text)», вслух «\(shown.spoken)»")
    }
    let pullUps = own("Подтягивания", .bodyweight)
    t.check(PlanText.spoken(pullUps, sets: 3, reps: 8, weightKg: 0, planWeightKg: 0) == "Подтягивания, 3 подхода по 8 повторений, свой вес", "фраза VoiceOver, свой вес")
    t.check(PlanText.spoken(pullUps, sets: 3, reps: 8, weightKg: 7.5, planWeightKg: 10)
                == "Подтягивания, 3 подхода по 8 повторений, свой вес плюс 7,5 килограмма, по плану +10", "фраза VoiceOver, облегчённый груз")
    for (input, item, value) in [("0", pullUps, 0.0 as Double?), ("11", pullUps, 10), ("13", own("Г", .dumbbell), 12), ("1", own("Г", .dumbbell), nil), ("101", own("Г", .dumbbell), nil)] {
        let got = WeightText.planWeight(fromInput: input, for: item)
        t.check(got == value, "ввод «\(input)», \(item.equipment.title): \(got.map { fmt($0) } ?? "отклонён")")
    }
}
