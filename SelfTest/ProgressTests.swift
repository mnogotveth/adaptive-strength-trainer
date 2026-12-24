import Foundation

// «Прогресс» и освобождение места.
//
// Дни, веса и размеры заданы в самих проверках, поэтому ожидания точные. Допуск нужен только
// расчётному максимуму: 1e-9 кг, это шум Double, а не погрешность формулы.

func runProgressTests(_ t: TestRunner) {
    progressDayPoint(t)
    progressDayKinds(t)
    progressCorrected(t)
    progressCorrectedOnWatch(t)
    progressSkipped(t)
    progressDates(t)
    progressSummary(t)
    progressOneRepMax(t)
    progressChart(t)
    progressTexts(t)
    storageDecision(t)
    storageOnDisk(t)
    storageReceipts(t)
}

// MARK: - Данные

private typealias SetRow = Recording.SetRow
private typealias Day = ExerciseProgress.Day
private let squat = Exercise.squat.rawValue
private let utc = TimeZone.gmt
/// 1 декабря 2026 года, 12:00 UTC. День номер 20788: 56 лет × 365 + 14 високосных + 334 дня.
private let noon = Date(timeIntervalSince1970: 20_788 * 86_400 + 43_200)
private let firstDay = 20_788

/// Подход: вес, повторения, запас и что задано (nil: без плана).
private struct TestSet {
    var weight: Double?
    var reps: Int?
    var rir: Recording.RepsInReserve? = .oneOrTwo
    var plan: String?
    var exercise = Exercise.squat.rawValue
    /// Подход начат с этим упражнением, а в подписи исправлен на `exercise`. План в `plan`
    /// тогда для этого упражнения, как и пишут часы.
    var startedAs: String?

    static func planned(_ weight: Double, _ reps: Int, target: Int, day: Double, plan: Double,
                        rir: Recording.RepsInReserve? = .oneOrTwo) -> TestSet {
        TestSet(weight: weight, reps: reps, rir: rir,
                plan: "kind=work;target_reps=\(target);target_rir=1-2;weight=\(day);plan_weight=\(plan)")
    }
}

/// Запись строится той же функцией, что и на iPhone: через sets.csv и events.csv.
private func record(_ sets: [TestSet], at date: Date? = noon, zone: String = "GMT") -> Recording.SessionOverview {
    let rows = sets.enumerated().map { index, set in
        SetRow(setNumber: index + 1, exercise: set.exercise, weightKg: set.weight, tStart: Double(index) * 100,
               tEnd: Double(index) * 100 + 30, repsCounted: nil, repsActual: set.reps, rir: set.rir)
    }
    let events = sets.enumerated().flatMap { index, set in
        [set.plan.map {
            Recording.EventRow(t: Double(index), kind: .setPlan, detail: "set=\(index + 1);day=\(UUID().uuidString);\($0)")
        }, set.startedAs.map {
            Recording.EventRow(t: Double(index) + 0.5, kind: .setExerciseChanged,
                               detail: "set=\(index + 1);counted_as=\($0);counted=;saved_as=\(set.exercise)")
        }].compactMap { $0 }
    }
    var meta = recordingTestMeta(files: [], motionRate: nil)
    meta.timeZoneIdentifier = zone
    if let date { meta.startAnchor.unixTimeS = date.timeIntervalSince1970 }
    return Recording.sessionOverview(folderName: "x", metaData: date == nil ? nil : try? Recording.encodeMeta(meta),
                                     setsData: Recording.csvData(rows), eventsData: Recording.csvData(events), files: [:])
}

private func progress(_ records: [Recording.SessionOverview], _ code: String = squat) -> ExerciseProgress? {
    ExerciseProgress.all(from: records, fallbackTimeZone: utc).first { $0.code == code }
}

private func day(_ offset: Int) -> Date { noon.addingTimeInterval(Double(offset) * 86_400) }

/// Обычные тренировки через день, один подход в каждой.
private func series(_ sets: [(Double, Int)]) -> ExerciseProgress? {
    progress(sets.enumerated().map { record([TestSet(weight: $0.element.0, reps: $0.element.1)], at: day($0.offset * 2)) })
}

private func text(_ day: Day?) -> String {
    day.map { "\(fmt($0.weightKg)) × \($0.reps), \($0.kind), запас \($0.reserve?.rawValue ?? "нет")" } ?? "нет точки"
}

// MARK: - Точка дня

private func progressDayPoint(_ t: TestRunner) {
    t.section("Прогресс: точка дня")
    func check(_ sets: [TestSet], _ weight: Double, _ reps: Int, _ kind: Day.Kind, _ name: String) {
        let days = progress([record(sets)])?.days ?? []
        t.check(days.count == 1 && days[0].weightKg == weight && days[0].reps == reps && days[0].kind == kind,
                "\(name): \(text(days.first))")
    }
    check([TestSet(weight: 80, reps: 8), TestSet(weight: 90, reps: 3), TestSet(weight: 85, reps: 5)], 90, 3, .regular,
          "без плана берётся самый тяжёлый")
    check([TestSet(weight: 80, reps: 5), TestSet(weight: 80, reps: 8), TestSet(weight: 80, reps: 6)], 80, 8, .regular,
          "равный вес: больше повторений")
    check([.planned(80, 8, target: 8, day: 80, plan: 80), .planned(85, 6, target: 8, day: 80, plan: 80)], 80, 8, .regular,
          "85 кг недоделаны (6 из 8): берётся 80")
    check([.planned(80, 9, target: 8, day: 80, plan: 80)], 80, 9, .regular, "сделано больше заданного")
    check([.planned(80, 7, target: 8, day: 80, plan: 80), .planned(77.5, 6, target: 8, day: 80, plan: 80)], 80, 7, .missed,
          "ни один подход не доделан")
    check([TestSet(weight: 100, reps: 8, plan: "kind=warmup"), .planned(80, 8, target: 8, day: 80, plan: 80)], 80, 8, .regular,
          "разминка тяжелее рабочего не считается")
    // Четвёртый подход при плане на три: часы пишут ему то же задание (WorkoutGuide.planDetail).
    let three = Array(repeating: TestSet.planned(80, 8, target: 8, day: 80, plan: 80), count: 3)
    check(three + [.planned(85, 8, target: 8, day: 80, plan: 80)], 85, 8, .regular, "подход сверх плана доделан: засчитан")
    check(three + [.planned(90, 2, target: 8, day: 80, plan: 80)], 80, 8, .regular, "подход сверх плана, 2 из 8: не засчитан")
    check([TestSet(weight: 90, reps: 2, plan: "kind=extra")], 90, 2, .regular, "упражнение вне плана: задания нет, годится любой")

    let reserves = progress([record([TestSet(weight: 80, reps: 8, rir: nil), TestSet(weight: 80, reps: 8, rir: .threeOrMore),
                                     TestSet(weight: 80, reps: 8, rir: .zero), TestSet(weight: 80, reps: 8)])])
    t.check(reserves?.days.first?.reserve == .zero, "вес и повторения равны: берётся подход ближе к отказу, \(text(reserves?.days.first))")
}

private func progressDayKinds(_ t: TestRunner) {
    t.section("Прогресс: облегчённый день и две тренировки за день")
    let light = record([.planned(60, 8, target: 8, day: 60, plan: 80)])
    let normal = record([.planned(80, 8, target: 8, day: 80, plan: 80)], at: noon.addingTimeInterval(3600))
    t.check(progress([light])?.days.map(\.kind) == [.light], "60 из 80 кг: облегчённый")
    let missedLight = progress([record([.planned(60, 5, target: 8, day: 60, plan: 80)])])
    t.check(missedLight?.days.map(\.kind) == [.missed], "облегчённый и недоделанный: недоделанный")

    let both = progress([light, normal])
    t.check(both?.days.count == 1 && both?.days.first?.kind == .regular && both?.days.first?.weightKg == 80,
            "два сеанса за день, облегчённый и обычный: одна обычная точка, \(text(both?.days.first))")
    let heavyMissed = record([.planned(100, 1, target: 8, day: 100, plan: 100)], at: noon.addingTimeInterval(7200))
    t.check(progress([light, heavyMissed])?.days.map(\.kind) == [.light], "облегчённый важнее недоделанного 100 кг")
    let twice = progress([record([TestSet(weight: 70, reps: 8)]), record([TestSet(weight: 72.5, reps: 8)], at: noon.addingTimeInterval(3600))])
    t.check(twice?.days.map(\.weightKg) == [72.5], "два обычных сеанса за день: один день, тяжёлый подход")

    // Обычные 70 и 80, между ними облегчённый 200: число нарочно невозможное, чтобы было видно, входит ли он.
    let mixed = progress([record([TestSet(weight: 70, reps: 8)]),
                          record([.planned(200, 8, target: 8, day: 200, plan: 300)], at: day(2)),
                          record([TestSet(weight: 80, reps: 8)], at: day(4)),
                          record([.planned(60, 8, target: 8, day: 60, plan: 80)], at: day(6))])
    t.check(mixed?.regular.map(\.weightKg) == [70, 80] && mixed?.plotted.count == 4, "облегчённые есть на графике, но не в линии")
    t.check(mixed?.gain == 10 && mixed?.best?.weightKg == 80, "облегчённый не входит в прирост и в лучший")
    t.checkClose(mixed?.estimatedMax(equipment: .barbell) ?? .nan, 80 * (1 + 9.0 / 30), tolerance: 1e-9, "и в расчётный максимум")
    t.check(mixed?.hasChart == false, "два обычных и два облегчённых дня: для линии рано")
}

/// Упражнение исправлено в подписи: план в events.csv записан для другого упражнения.
private func progressCorrected(_ t: TestRunner) {
    t.section("Прогресс: упражнение исправлено в подписи")
    let bench = Exercise.benchPress.rawValue
    let benchPlan = "kind=work;target_reps=10;target_rir=1-2;weight=60;plan_weight=60"
    func corrected(_ weight: Double, _ reps: Int, plan: String? = benchPlan) -> TestSet {
        TestSet(weight: weight, reps: reps, plan: plan, startedAs: bench)
    }
    func check(_ sets: [TestSet], _ kind: Day.Kind, _ weight: Double, target: Int?, _ name: String) {
        let record = record(sets)
        let point = progress([record])?.days.first
        let number = sets.firstIndex { $0.startedAs != nil }! + 1
        let plan = record.plans[number]
        t.check(point?.kind == kind && point?.weightKg == weight && plan?.targetReps == target && (plan?.setNumber ?? number) == number,
                "\(name): \(text(point)), задано \(plan?.targetReps.map(String.init) ?? "нет")")
    }
    let squat5 = TestSet.planned(100, 5, target: 5, day: 100, plan: 100)
    check([corrected(100, 5)], .regular, 100, target: nil, "присед 100 × 5 начат как жим на 10, соседей нет")
    check([squat5, corrected(102.5, 5)], .regular, 102.5, target: 5, "план взят у приседа рядом")
    check([corrected(102.5, 5), squat5], .regular, 102.5, target: 5, "ошибся в первом подходе: план у следующего")
    check([squat5, corrected(110, 3)], .regular, 100, target: 5, "3 из 5 так и остались недоделанными")
    // В облегчённый день без плана соседа 85 кг стали бы провалом линии.
    let light = TestSet.planned(85, 5, target: 5, day: 85, plan: 100)
    check([light, corrected(85, 5)], .light, 85, target: 5, "облегчённый день остаётся облегчённым")
    // Обратное: облегчённым был жим, а присед нет.
    check([corrected(105, 5, plan: "kind=work;target_reps=5;target_rir=1-2;weight=50;plan_weight=60"), squat5], .regular, 105, target: 5,
          "чужая отметка «облегчённый» не прилипает")
    // Часы по ходу снизили цель с 5 до 4, потом до 3: исправленный третий подход ближе ко второму.
    let falling = [squat5, .planned(100, 4, target: 4, day: 100, plan: 100), corrected(100, 4), .planned(100, 3, target: 3, day: 100, plan: 100)]
    check(falling, .regular, 100, target: 4, "из соседей берётся предыдущий")

    // Перепутаны местами: каждому достаётся план другого.
    var benchSet = TestSet(weight: 60, reps: 10, plan: "kind=work;target_reps=5;target_rir=1-2;weight=100;plan_weight=100")
    benchSet.exercise = bench
    benchSet.startedAs = squat
    let swapped = record([benchSet, corrected(100, 5)])
    t.check(swapped.plans[1]?.targetReps == 10 && swapped.plans[2]?.targetReps == 5, "присед и жим перепутаны местами: планы обменялись")

    let warmup = record([corrected(60, 5, plan: "kind=warmup"), squat5])
    t.check(warmup.plans[1]?.kind == .warmup && progress([warmup])?.days.first?.weightKg == 100, "разминка остаётся разминкой")
    let onlyWarmup = record([TestSet(weight: 40, reps: 5, plan: "kind=warmup"), corrected(100, 5)])
    t.check(onlyWarmup.plans[2] == nil, "у разминки план не берётся")

    let events = [Recording.EventRow(t: 0, kind: .setPlan, detail: "set=1;day=\(UUID().uuidString);\(benchPlan)")]
    func plans(_ detail: String) -> [Int: Recording.SetPlan] {
        Recording.setPlans(in: events + [Recording.EventRow(t: 1, kind: .setExerciseChanged, detail: detail)])
    }
    t.check(plans("set=1;counted_as=benchPress;counted=;saved_as=squat").isEmpty, "sets.csv ещё не пришёл: чужой план не прикладывается")
    t.check(plans("сломано")[1]?.targetReps == 10, "событие не разобралось: план прежний")

    func note(_ sets: [TestSet], _ number: Int) -> String {
        let record = record(sets)
        return record.sets.map { ProgressText.setNote($0[number - 1], plan: record.plans[number]) } ?? "нет подходов"
    }
    for (actual, expected) in [
        (note([corrected(100, 5)], 1), "запас 1-2"), (note([squat5, corrected(110, 3)], 2), "задано 5, запас 1-2"),
        (note([squat5], 1), "запас 1-2"), (note([TestSet(weight: 40, reps: 5, rir: nil, plan: "kind=warmup")], 1), "разминка, запас не отмечен"),
    ] {
        t.check(actual == expected, "пометка на экране записи: «\(actual)», ожидалось «\(expected)»")
    }
}

/// То же настоящими частями часов: проводник пишет план, регистратор пишет файлы, iPhone их читает.
private func progressCorrectedOnWatch(_ t: TestRunner) {
    t.section("Прогресс: исправление в подписи, файлы от регистратора часов")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("progress-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    do {
        var guide = WatchFlow.WorkoutGuide(assignment: DayAssignment(
            createdAt: noon, dayID: UUID(), dayTitle: "День А", readinessZone: "green", readinessMultiplier: 1, exercises: [
                AssignedExercise(exercise: .squat, sets: 2, reps: 5, targetReserve: .oneOrTwo, planWeightKg: 100, weightKg: 100),
                AssignedExercise(exercise: .benchPress, sets: 1, reps: 10, targetReserve: .oneOrTwo, planWeightKg: 60, weightKg: 60),
            ]))
        let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
        var clock = 1000.0
        try recorder.start(WatchFlow.SessionStart(sessionID: UUID(), date: noon, systemUptime: clock, timeZone: utc,
                                                  batteryLevel: 1, deviceModel: nil, osVersion: nil, appVersion: nil))
        /// Подход начат с тем, что стоит на часах, а подписан приседом 100 × 5.
        func squatSet() throws {
            clock += 60
            try recorder.beginSet(exercise: guide.exercise, uptime: clock, planDetail: guide.planDetail(setNumber: recorder.snapshot.setNumber + 1))
            clock += 30
            var draft = guide.draft(from: try recorder.endSet(uptime: clock))
            draft.changeExercise(to: .squat)
            draft.weightStep = TrainingExercise.squat.weightGrid.step(kg: 100)
            draft.reps = 5
            let label = draft.label(rir: .oneOrTwo)
            try recorder.saveSet(label, uptime: clock)
            guide.setSaved(label)
        }
        guide.select(exercise: .benchPress)
        try squatSet()
        try squatSet()
        let summary = try recorder.finish(date: noon.addingTimeInterval(300), uptime: 1300, batteryLevel: 1)
        let events = try Recording.parseCSV(Recording.EventRow.self,
                                            from: Data(contentsOf: summary.folderURL.appendingPathComponent(Recording.FileName.events)))
        let written = events.filter { $0.event == Recording.EventKind.setPlan.rawValue }.compactMap { Recording.SetPlan(detail: $0.detail)?.targetReps }
        let changed = events.filter { $0.event == Recording.EventKind.setExerciseChanged.rawValue }.count
        t.check(written == [10, 5] && changed == 1, "данные: часы записали первому подходу план жима, цели \(written), исправлений \(changed)")
        let overview = Recording.loadSessionOverview(folder: summary.folderURL)
        t.check(overview.plans[1]?.targetReps == 5 && overview.plans[1]?.weightKg == 100, "в сводке у первого подхода план приседа")
        let point = progress([overview])?.days.first
        t.check(point?.kind == .regular && point?.weightKg == 100, "точка дня: \(text(point))")
    } catch {
        t.check(false, "регистратор бросил ошибку: \(error)")
    }
}

private func progressSkipped(_ t: TestRunner) {
    t.section("Прогресс: что пропускается")
    for (sets, name) in [
        ([TestSet(weight: nil, reps: 8)], "нет веса"), ([TestSet(weight: 80, reps: nil)], "нет повторений"),
        ([TestSet(weight: 80, reps: 0)], "ноль повторений"), ([], "нет подходов"),
        ([TestSet(weight: 40, reps: 8, plan: "kind=warmup")], "только разминка"),
    ] {
        t.check(ExerciseProgress.all(from: [record(sets)]).isEmpty, "\(name): упражнения в списке нет")
    }
    t.check(ExerciseProgress.all(from: [record([TestSet(weight: 80, reps: 8)], at: nil)]).isEmpty, "нет даты: meta.json ещё не пришёл")
    t.check(ExerciseProgress.all(from: []).isEmpty, "нет записей")
    let own = "custom-a"
    let all = ExerciseProgress.all(from: [
        record([TestSet(weight: 20, reps: 8, exercise: "custom-b")], at: day(3)),
        record([TestSet(weight: 20, reps: 8, exercise: own), TestSet(weight: 60, reps: 8, exercise: Exercise.deadlift.rawValue),
                TestSet(weight: 80, reps: 8)], at: day(1)),
    ])
    t.check(all.map(\.code) == [squat, Exercise.deadlift.rawValue, own, "custom-b"],
            "порядок: базовые, потом свои по первому появлению, а не по порядку записей")
}

private func progressDates(_ t: TestRunner) {
    t.section("Прогресс: день по поясу записи")
    t.check(ExerciseProgress.dayNumber(noon, in: utc) == firstDay, "1 декабря 2026: день \(ExerciseProgress.dayNumber(noon, in: utc)), посчитано руками \(firstDay)")
    // 22:30 UTC это 01:30 следующего дня в Москве и 17:30 того же дня в Нью-Йорке.
    let late = noon.addingTimeInterval(10.5 * 3600)
    for (zone, expected) in [("GMT", firstDay), ("Europe/Moscow", firstDay + 1), ("America/New_York", firstDay)] {
        let number = progress([record([TestSet(weight: 80, reps: 8)], at: late, zone: zone)])?.days.first?.number
        t.check(number == expected, "22:30 UTC, \(zone): день \(number.map(String.init) ?? "нет"), ожидался \(expected)")
    }
    // 23:59 и 00:01 по Москве: два дня, хотя между ними две минуты.
    let midnight = Date(timeIntervalSince1970: Double(firstDay) * 86_400 - 3 * 3600)
    let around = progress([-60.0, 60].map { record([TestSet(weight: 80, reps: 8)], at: midnight.addingTimeInterval($0), zone: "Europe/Moscow") })
    t.check(around?.days.map(\.number) == [firstDay - 1, firstDay], "две минуты вокруг полуночи: два дня")
    let unknown = ExerciseProgress.all(from: [record([TestSet(weight: 80, reps: 8)], at: late, zone: "Нет/Такого")],
                                       fallbackTimeZone: TimeZone(identifier: "Europe/Moscow")!)
    t.check(unknown.first?.days.first?.number == firstDay + 1, "неизвестный пояс: берётся запасной")
    // Туда и обратно за 800 дней: и летнее время, и пояса дальше 12 часов от UTC.
    for name in ["Europe/Moscow", "America/New_York", "Pacific/Kiritimati", "America/Sao_Paulo"] {
        let zone = TimeZone(identifier: name)!
        let wrong = (firstDay - 400...firstDay + 400).filter {
            ExerciseProgress.dayNumber(ExerciseProgress.date(ofDay: $0, in: zone), in: zone) != $0
        }
        t.check(wrong.isEmpty, "номер в дату и обратно, \(name): расхождений \(wrong.count)")
    }
}

// MARK: - Итоги

private func progressSummary(_ t: TestRunner) {
    t.section("Прогресс: прирост и лучший подход")
    let one = series([(80, 8)])
    t.check(one?.gain == nil && one?.best?.weightKg == 80 && one?.hasChart == false, "одна точка: прироста нет, лучший есть")
    t.check(series([(80, 8), (82.5, 8)])?.gain == 2.5, "две точки: прирост 2,5 кг")
    t.check(series([(80, 8), (82.5, 8)])?.hasChart == false && series([(80, 8), (80, 8), (80, 8)])?.hasChart == true,
            "линия с третьей обычной тренировки")
    let fall = series([(80, 8), (90, 5), (77.5, 8)])
    t.check(fall?.gain == -2.5 && fall?.best?.weightKg == 90, "спад: прирост −2,5 от первой к последней, лучший 90")
    let equal = series([(80, 5), (80, 8), (80, 8), (80, 6)])
    t.check(equal?.best?.reps == 8 && equal?.best?.number == firstDay + 2, "равный вес: лучший с большим числом повторений, из равных первый")

    let pullUps = series([(0, 6), (0, 8), (0, 9)])
    t.check(pullUps?.measure == .reps && pullUps?.gain == 3 && pullUps?.best?.reps == 9, "свой вес без груза: растут повторения, +3")
    let loaded = series([(0, 8), (5, 6), (10, 5)])
    t.check(loaded?.measure == .weight && loaded?.gain == 10, "свой вес с грузом: растёт груз, +10")
}

private func progressOneRepMax(_ t: TestRunner) {
    t.section("Прогресс: расчётный максимум по Эпли")
    // Посчитано руками: 100 × (1 + 5/30) = 116,667; 100 × (1 + 6/30) = 120; 100 × (1 + 8/30) = 126,667;
    // 60 × (1 + 10/30) = 80; 97,5 × (1 + 5/30) = 113,75.
    for (weight, reps, reserve, expected) in [
        (100.0, 5, Recording.RepsInReserve.zero, 350.0 / 3), (100, 5, .oneOrTwo, 120), (100, 5, .threeOrMore, 380.0 / 3),
        (60, 10, .zero, 80), (60, 9, .oneOrTwo, 80), (60, 7, .threeOrMore, 80), (97.5, 5, .zero, 113.75),
        // Один раз без запаса это сам максимум, а с запасом 1 уже два повторения.
        (100, 1, .zero, 100), (90, 1, .oneOrTwo, 96),
    ] {
        t.checkClose(OneRepMax.estimate(weightKg: weight, reps: reps, reserve: reserve) ?? .nan, expected, tolerance: 1e-9,
                     "\(fmt(weight)) кг × \(reps), запас \(reserve.rawValue)")
    }
    for (weight, reps, reserve, name) in [
        (60.0, 11, Recording.RepsInReserve?.some(.zero), "11 повторений"), (60, 10, .oneOrTwo, "10 и запас 1-2"),
        (60, 8, .threeOrMore, "8 и запас 3+"), (60, 5, nil, "запас не отмечен"), (0, 5, .zero, "вес 0"),
        (.nan, 5, .zero, "вес NaN"), (60, 0, .zero, "ноль повторений"), (60, Int.max, .threeOrMore, "Int.max повторений"),
    ] {
        t.check(OneRepMax.estimate(weightKg: weight, reps: reps, reserve: reserve) == nil, "не считается: \(name)")
    }

    let mixed = series([(100, 5), (60, 12), (110, 1)])
    // 100 × 1,2 = 120; 60 × 12 вне границы; 110 × (1 + 2/30) = 117,33.
    t.checkClose(mixed?.estimatedMax(equipment: .barbell) ?? .nan, 120, tolerance: 1e-9, "наибольший по дням, а не у самого тяжёлого")
    t.check(mixed?.estimatedMax(equipment: .bodyweight) == nil && mixed?.estimatedMax(equipment: nil) == nil,
            "свой вес и незнакомое упражнение: не показывается")
    t.check(series([(60, 12), (60, 15)])?.estimatedMax(equipment: .barbell) == nil, "все дни дальше 10 повторений: не показывается")
    let missed = progress([record([.planned(100, 5, target: 8, day: 100, plan: 100)])])
    t.check(missed?.estimatedMax(equipment: .barbell) == nil && missed?.gain == nil && missed?.best == nil,
            "недоделанный день в итоги не входит")
}

private func progressChart(_ t: TestRunner) {
    t.section("Прогресс: график")
    let line = series([(70, 8), (75, 8), (80, 8)])
    t.check(line?.scale?.lowerBound == 69 && line?.scale?.upperBound == 81, "ось 69…81: размах 10 кг и запас 10 %")
    t.check(series([(80, 8), (80, 8)])?.scale == 79...81, "вес не менялся: ось 79…81, а не нулевой высоты")
    let start = Double(firstDay)
    for (x, expected) in [(start - 100, 0), (start + 0.9, 0), (start + 1, 2), (start + 1.1, 2), (start + 3.2, 4), (start + 99, 4)] {
        let found = line?.plottedDay(nearest: x)?.number
        t.check(found == firstDay + expected, "касание у дня \(fmt(x - start)): выбран \(found.map { $0 - firstDay } ?? -1), ожидался \(expected)")
    }
    t.check(line?.plottedDay(nearest: .nan) == nil, "NaN: ничего не выбрано")
    let missed = progress([record([TestSet(weight: 80, reps: 8)]), record([.planned(90, 2, target: 8, day: 90, plan: 90)], at: day(2))])
    t.check(missed?.plottedDay(nearest: start + 2)?.number == firstDay && missed?.scale == 79...81, "недоделанного дня на графике нет")
    t.check(ExerciseProgress(code: squat, days: []).scale == nil, "пустой ряд: оси нет")
}

private func progressTexts(_ t: TestRunner) {
    t.section("Прогресс: тексты")
    func check(_ actual: String, _ expected: String) {
        t.check(actual == expected, "«\(actual)»" + (actual == expected ? "" : ", ожидалось «\(expected)»"))
    }
    let heavy = Day(number: 0, kind: .regular, weightKg: 97.5, reps: 5, reserve: .threeOrMore)
    let light = Day(number: 0, kind: .light, weightKg: 75, reps: 5, reserve: .threeOrMore)
    let missed = Day(number: 0, kind: .missed, weightKg: 0, reps: 2, reserve: nil)
    let headline = ProgressText.headline(heavy, .barbell)
    check("\(headline.value) \(headline.unit)", "97,5 кг × 5")
    let own = ProgressText.headline(missed, .bodyweight)
    check("\(own.value) \(own.unit)", "2 повторения")
    check(ProgressText.short(heavy, .barbell), "97,5 × 5")
    check(ProgressText.short(heavy, .bodyweight), "+97,5 × 5")
    check(ProgressText.short(missed, .bodyweight), "2 повт.")
    check(ProgressText.spoken(heavy, .barbell), "97,5 килограмма, 5 повторений")
    check(ProgressText.note(heavy), "запас 3+")
    check(ProgressText.note(light), "облегчённый день, запас 3+")
    check(ProgressText.note(missed), "недоделано")
    check(ProgressText.rowNote(heavy, namesLight: true), "запас 3+")
    check(ProgressText.rowNote(light, namesLight: true), "облегчённый")
    check(ProgressText.rowNote(light, namesLight: false), "запас 3+")
    check(ProgressText.rowNote(missed, namesLight: false), "недоделано")
    check(ProgressText.gain(10, .weight), "+10 кг")
    check(ProgressText.gain(-2.5, .weight), "−2,5 кг")
    check(ProgressText.gain(0, .weight), "0 кг")
    check(ProgressText.gain(3, .reps), "+3 повт.")
    check(ProgressText.estimatedMax(350.0 / 3), "117 кг")
    if let one = series([(80, 8)]), let two = series([(0, 8), (0, 9)]) {
        check(ProgressText.tooEarly(one), "Записана 1 обычная тренировка. После третьей здесь появится линия рабочего веса.")
        check(ProgressText.tooEarly(two), "Записаны 2 обычные тренировки. После третьей здесь появится линия повторений.")
    }
    check(ProgressText.tooEarly(ExerciseProgress(code: squat, days: [light])),
          "Обычных тренировок пока нет. После третьей здесь появится линия рабочего веса. Облегчённые и недоделанные в счёт не идут.")
    check(ProgressText.trainings(1) + ", " + ProgressText.trainings(23) + ", " + ProgressText.trainings(12), "1 тренировка, 23 тренировки, 12 тренировок")
}

// MARK: - Освобождение места

private func stored(_ index: Int, name: String? = nil, state: Recording.SessionOverview.State = .complete,
                    motion: Int? = 1000) -> Recording.SessionOverview {
    var overview = record([])
    overview.folderName = name ?? "s\(index)"
    overview.state = state
    overview.startDate = state == .waitingForMeta ? nil : day(index)
    overview.files = ["sets.csv": 10]
    overview.files["motion.csv"] = motion
    return overview
}

private func storageDecision(_ t: TestRunner) {
    t.section("Место на iPhone: какие записи можно тронуть")
    func check(_ records: [Recording.SessionOverview], _ expected: [String], _ name: String) {
        let found = Recording.removableMotion(in: records).map(\.folderName)
        t.check(found == expected, "\(name): \(found)")
    }
    check((1...3).map { stored($0) }, [], "три записи: ничего")
    check((1...5).map { stored($0) }.reversed(), ["s1", "s2"], "пять записей: две старые")
    t.check(Recording.removableMotion(in: (1...4).map { stored($0, motion: $0 * 100) }) == [.init(folderName: "s1", bytes: 100)],
            "размер берётся у той же записи")
    check([stored(1), stored(2, state: .incomplete)] + (3...5).map { stored($0) }, ["s1"], "неполная старая не трогается")
    check([stored(1), stored(2), stored(3)] + (4...6).map { stored($0, state: .incomplete) }, [],
          "три последние неполные: полных тоже остаётся три")
    check([stored(1), stored(2), stored(3), stored(4, state: .waitingForMeta), stored(5, state: .unreadableMeta("?"))], [],
          "без описания: не трогаются и места среди последних не занимают")
    check([stored(1, motion: nil), stored(2), stored(3), stored(4), stored(5)], ["s2"], "движения уже нет: второй раз не предлагается")
    // Перелёт на запад: у более поздней тренировки имя папки меньше.
    check([stored(1, name: "z"), stored(2, name: "a"), stored(3, name: "b"), stored(4, name: "c")], ["z"], "порядок по времени, а не по имени")
}

private func storageOnDisk(_ t: TestRunner) {
    t.section("Место на iPhone: удаление с диска")
    withRecords(t, count: 5) { root, names in
        let manager = FileManager.default
        let folders = names.map { root.appendingPathComponent($0, isDirectory: true) }
        let motionBytes = Recording.regularFiles(in: folders[0])["motion.csv"] ?? -1
        // Посторонний файл лежал в папке до удаления.
        try? Data("заметка".utf8).write(to: folders[0].appendingPathComponent("notes.txt"))
        // Вторая запись неполная: пульс не дошёл.
        try? manager.removeItem(at: folders[1].appendingPathComponent("heart_rate.csv"))
        let before = folders.map(diskContents)

        let result = Recording.removeMotion(from: Set(names), sessionsRoot: root, now: noon)
        t.check(result == .init(removed: [.init(folderName: names[0], bytes: motionBytes)]) && motionBytes > 0,
                "подтверждены все пять, удалено у одной: три последние и неполная не тронуты, \(motionBytes) байт")
        t.check(folders.dropFirst().map(diskContents) == Array(before.dropFirst()), "остальные четыре папки байт в байт прежние")
        var kept = before[0]
        kept["motion.csv"] = nil
        var after = diskContents(folders[0])
        let marker = after.removeValue(forKey: Recording.removedMotionFileName)
        t.check(after == kept && kept["notes.txt"] != nil && kept.count == 5, "в старой папке пропал только motion.csv: \(kept.keys.sorted())")
        t.check(Recording.decodeRemovedMotion(marker)?.motionBytes == motionBytes, "отметка помнит размер")

        let overview = Recording.loadSessionOverview(folder: folders[0])
        t.check(overview.state == .complete && overview.removedMotionBytes == motionBytes && overview.sets?.count == 3 && overview.problems.isEmpty,
                "запись осталась полной, подходы на месте")
        t.check(overview.completeness?.unexpected == ["notes.txt"], "отметка не считается лишним файлом: \(overview.completeness?.unexpected ?? [])")
        t.check(overview.files["motion.csv"] == nil && overview.totalBytes == Recording.regularFiles(in: folders[0]).values.reduce(0, +),
                "размер записи: то, что есть на диске, \(overview.totalBytes) байт")

        let again = Recording.removeMotion(from: Set(names), sessionsRoot: root, now: noon)
        t.check(again == .init(), "повтор ничего не удаляет")

        // Файл пришёл с часов снова: важнее отметки, и его опять можно удалить.
        try? before[0]["motion.csv"]?.write(to: folders[0].appendingPathComponent("motion.csv"))
        let returned = Recording.loadSessionOverview(folder: folders[0])
        t.check(returned.state == .complete && returned.removedMotionBytes == nil, "файл пришёл снова: отметка не действует")
        try? Data("мало".utf8).write(to: folders[0].appendingPathComponent("motion.csv"))
        t.check(Recording.loadSessionOverview(folder: folders[0]).state == .incomplete, "пришёл обрезанным: запись неполная, отметка этого не скрывает")

        try? manager.removeItem(at: folders[0].appendingPathComponent("motion.csv"))
        try? Data("{".utf8).write(to: folders[0].appendingPathComponent(Recording.removedMotionFileName))
        t.check(Recording.loadSessionOverview(folder: folders[0]).state == .incomplete, "испорченная отметка: запись неполная")
    }
    withRecords(t, count: 6) { root, names in
        let folders = names.map { root.appendingPathComponent($0, isDirectory: true) }
        let one = Recording.removeMotion(from: [names[1], "нет такой"], sessionsRoot: root, now: noon)
        t.check(one.removed.map(\.folderName) == [names[1]] && one.failure == nil, "удаляется только подтверждённое")
        // Стереть нельзя: файл неизменяемый. Отметка не должна остаться рядом с целым файлом.
        let locked = folders[0].appendingPathComponent("motion.csv")
        let files = diskContents(folders[0])
        try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        let failed = Recording.removeMotion(from: Set(names), sessionsRoot: root, now: noon)
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path)
        t.check(failed.failure != nil && failed.removed.map(\.folderName) == [names[2]], "первую стереть не вышло: ошибка сообщена, следующая удалена")
        t.check(diskContents(folders[0]) == files, "у первой всё на месте, отметки нет")
        // Отметку записать нельзя: файл движения не трогаем.
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folders[0].path)
        let readOnly = Recording.removeMotion(from: Set(names), sessionsRoot: root, now: noon)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folders[0].path)
        t.check(readOnly.failure != nil && diskContents(folders[0]) == files, "папка только для чтения: ничего не удалено")
    }
}

private func storageReceipts(_ t: TestRunner) {
    t.section("Место на iPhone: подтверждение для часов")
    withRecords(t, count: 4) { root, names in
        func receipts() -> Transfer.Receipts {
            Recording.addingRemovedMotion(to: Transfer.receiptsOnDisk(sessionsRoot: root), sessionsRoot: root)
        }
        let before = receipts()
        t.check(before == Transfer.receiptsOnDisk(sessionsRoot: root), "ничего не удаляли: подтверждение прежнее")
        let old = root.appendingPathComponent(names[0], isDirectory: true)
        let watchFiles = Recording.regularFiles(in: old)
        guard let meta = try? Recording.decodeMeta(Data(contentsOf: old.appendingPathComponent("meta.json"))) else {
            t.check(false, "meta.json образца не читается")
            return
        }
        _ = Recording.removeMotion(from: Set(names), sessionsRoot: root, now: noon)
        t.check(Recording.regularFiles(in: old)["motion.csv"] == nil && receipts() == before,
                "motion.csv удалён, подтверждение то же самое, прошлое для этого не нужно")
        // Что решат часы, у которых запись ещё лежит: она получена, досылать нечего.
        let session = Transfer.StoredSession(folderName: names[0], meta: meta, files: watchFiles, hasOtherItems: false)
        t.check(Transfer.isFullyReceived(session, received: receipts()[names[0]] ?? [:]), "часы считают запись полученной")
        t.check(!Transfer.isFullyReceived(session, received: Transfer.receiptsOnDisk(sessionsRoot: root)[names[0]] ?? [:]),
                "без отметки часы сочли бы её недосланной")
        try? Data("мало".utf8).write(to: old.appendingPathComponent("motion.csv"))
        t.check(receipts()[names[0]]?["motion.csv"] == 8, "файл пришёл снова: в подтверждении размер с диска")
    }
}

/// Папка Sessions с настоящими записями из образца, по одной в день. Имена от старых к новым.
private func withRecords(_ t: TestRunner, count: Int, _ body: (URL, [String]) -> Void) {
    let manager = FileManager.default
    let base = manager.temporaryDirectory.appendingPathComponent("storage-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: base) }
    guard let sample = writeSampleSession(t, root: base.appendingPathComponent("sample")),
          let data = try? Data(contentsOf: sample.appendingPathComponent("meta.json")),
          let sampleMeta = try? Recording.decodeMeta(data) else { return }
    let root = base.appendingPathComponent("Sessions", isDirectory: true)
    try? manager.createDirectory(at: root, withIntermediateDirectories: true)
    var names: [String] = []
    for index in 1...count {
        let name = "2026-12-0\(index)_10-00-00_aaaaaa"
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try? manager.copyItem(at: sample, to: folder)
        var meta = sampleMeta
        meta.folderName = name
        meta.startAnchor.unixTimeS = day(index).timeIntervalSince1970
        try? Recording.encodeMeta(meta).write(to: folder.appendingPathComponent("meta.json"))
        names.append(name)
    }
    body(root, names)
}

private func diskContents(_ folder: URL) -> [String: Data] {
    Recording.regularFiles(in: folder).keys.reduce(into: [:]) {
        $0[$1] = try? Data(contentsOf: folder.appendingPathComponent($1))
    }
}
