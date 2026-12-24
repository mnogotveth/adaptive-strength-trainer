import Foundation

// План подхода из events.csv (Shared/Recording/RecordingPlan.swift).

private typealias SetPlan = Recording.SetPlan
private let day = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

private func work(_ set: Int, weight: String = "60", plan: String = "80") -> String {
    "set=\(set);kind=work;day=\(day.uuidString);plan_set=2;plan_sets=3;target_reps=8;target_rir=1-2;weight=\(weight);plan_weight=\(plan)"
}

func runRecordingPlanTests(_ t: TestRunner) {
    t.section("План подхода из events.csv")
    let light = SetPlan(detail: work(3))
    t.check(light?.setNumber == 3 && light?.kind == .work && light?.dayID == day && light?.targetReps == 8
                && light?.targetReserve == .oneOrTwo && light?.weightKg == 60 && light?.planWeightKg == 80,
            "рабочий подход: все поля прочитаны")
    t.check(light?.isLight == true, "60 из 80 кг: день облегчённый")
    t.check(SetPlan(detail: work(1, weight: "80"))?.isLight == false, "80 из 80 кг: обычный день")
    let empty = SetPlan(detail: work(1, weight: "20", plan: "20") + ";light=1")
    t.check(empty?.isLight == false && empty?.isLightDay == true, "пустой гриф в жёлтый день: вес прежний, день облегчённый")
    t.check(light?.isLightDay == true && SetPlan(detail: work(1, weight: "80"))?.isLightDay == false,
            "запись без ключа light: день узнаётся по весу")
    let warmup = SetPlan(detail: "set=1;kind=warmup;day=\(day.uuidString)")
    t.check(warmup?.kind == .warmup && warmup?.targetReps == nil && warmup?.isLight == false, "разминка: только номер, вид и день")
    t.check(SetPlan(detail: work(2) + ";tempo=slow")?.setNumber == 2, "незнакомый ключ пропущен")

    for (detail, name) in [
        ("", "пустая строка"), ("set=1;kind=work", "нет дня"), ("set=0;kind=warmup;day=\(day.uuidString)", "номер 0"),
        ("set=1;kind=jump;day=\(day.uuidString)", "неизвестный вид"), ("set=1;kind=warmup;day=1", "день не UUID"),
        (work(1, weight: "nan"), "вес NaN"), (work(1, plan: "-5"), "отрицательный плановый вес"),
        (work(1).replacingOccurrences(of: "target_reps=8;", with: ""), "рабочий без цели повторений"),
        ("set=1;мусор", "часть без знака равенства"),
    ] {
        t.check(SetPlan(detail: detail) == nil, "не разбирается: \(name)")
    }

    // То, что пишут часы, читается обратно.
    let assignment = DayAssignment(createdAt: Date(timeIntervalSince1970: 0), dayID: day, dayTitle: "День А",
                                   readinessZone: "yellow", readinessMultiplier: 0.75, exercises: [
        AssignedExercise(exercise: .squat, sets: 3, reps: 5, targetReserve: .oneOrTwo, planWeightKg: 82.5, weightKg: 62.5),
    ])
    let guide = WatchFlow.WorkoutGuide(assignment: assignment)
    let read = guide.planDetail(setNumber: 1).flatMap(SetPlan.init)
    t.check(read?.weightKg == 62.5 && read?.planWeightKg == 82.5 && read?.targetReps == 5 && read?.dayID == day,
            "строка от WorkoutGuide прочитана без потерь")

    var bar = assignment
    bar.exercises[0].planWeightKg = 20
    bar.exercises[0].weightKg = 20
    let barPlan = WatchFlow.WorkoutGuide(assignment: bar).planDetail(setNumber: 1).flatMap(SetPlan.init)
    bar.readinessMultiplier = 1
    let usual = WatchFlow.WorkoutGuide(assignment: bar).planDetail(setNumber: 1).flatMap(SetPlan.init)
    t.check(barPlan?.isLightDay == true && usual?.isLightDay == false, "часы отмечают облегчённый день и с пустым грифом")

    let events = [
        Recording.EventRow(t: 0, event: "session_start"),
        Recording.EventRow(t: 5, event: "set_plan", detail: work(1, weight: "70")),
        Recording.EventRow(t: 9, event: "set_discarded", detail: "1"),
        Recording.EventRow(t: 20, event: "set_plan", detail: work(1)),
        Recording.EventRow(t: 30, event: "set_plan", detail: "сломано"),
        Recording.EventRow(t: 40, event: "error", detail: work(7)),
    ]
    let plans = Recording.setPlans(in: events)
    t.check(plans.count == 1 && plans[1]?.weightKg == 60, "отменённый подход: верна последняя строка, чужие события не читаются")

    let overview = Recording.sessionOverview(folderName: "x", metaData: nil, setsData: nil,
                                             eventsData: Recording.csvData(events), files: [:])
    t.check(overview.plans == plans && overview.problems.isEmpty, "сводка сеанса несёт планы")
    let broken = Recording.sessionOverview(folderName: "x", metaData: nil, setsData: nil,
                                           eventsData: Data("не тот заголовок\n".utf8), files: [:])
    t.check(broken.plans.isEmpty && broken.problems.count == 1, "битый events.csv: планов нет, проблема названа")
    t.check(Recording.sessionOverview(folderName: "x", metaData: nil, setsData: nil, files: [:]).plans.isEmpty,
            "events.csv не пришёл: планов нет, это не ошибка")
}
