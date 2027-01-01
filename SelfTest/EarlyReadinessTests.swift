import Foundation

// Предварительная оценка, пока норма набирается.
//
// Обстановка: Europe/Moscow, день D = 26.12.2026. Норма: ln = 4,0 и 4,2 через день, поэтому для
// четырёх дней среднее 4,1, а SD = sqrt(4 · 0,1² / 3) = 0,115470.

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return calendar
}()

private func at(_ k: Int, _ hour: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: 26 + k, hour: hour))!
}

private let rmssd = HRVChannel(metric: .rmssd, context: .background)
private let sdnn = HRVChannel(metric: .sdnn, context: .background)
private let sd = (0.04 / 3).squareRoot()

private func readings(_ days: some Sequence<Int>, _ channel: HRVChannel = rmssd, _ value: (Int) -> Double) -> [HRVReading] {
    days.map { HRVReading(date: at($0, 6), channel: channel, lnValue: value($0)) }
}

private func normValue(_ k: Int) -> Double { k.isMultiple(of: 2) ? 4.0 : 4.2 }

/// Норма в днях `norm`, последние дни `current` сдвинуты от её среднего на `shift` SD.
private func week(_ shift: Double, norm: ClosedRange<Int> = -6 ... -3, current: [Int] = [-2, -1, 0],
                  _ channel: HRVChannel = rmssd) -> [HRVReading] {
    readings(norm, channel, normValue) + readings(current, channel) { _ in 4.1 + shift * sd }
}

private func night(_ k: Int, hours: Double) -> DateInterval {
    DateInterval(start: at(k, 7).addingTimeInterval(-hours * 3600), end: at(k, 7))
}

private func both(_ hrv: [HRVReading], _ resting: [RestingHeartRateReading] = [],
                  _ sleep: [DateInterval] = []) -> (result: ReadinessResult, early: ReadinessResult?) {
    let result = ReadinessCalculator.assess(day: at(0, 9), hrv: hrv, restingHeartRate: resting,
                                            asleepIntervals: sleep, calendar: calendar)
    return (result, ReadinessCalculator.earlyEstimate(for: result, hrv: hrv, restingHeartRate: resting,
                                                      asleepIntervals: sleep, calendar: calendar))
}

func runEarlyReadinessTests(_ t: TestRunner) {
    windowTests(t)
    zoneTests(t)
    absenceTests(t)
    factorTests(t)
    panelTests(t)
    storageTests(t)
    printErrorRates(t)
}

private func windowTests(_ t: TestRunner) {
    t.section("Предварительная оценка: окна")
    let early = ReadinessParameters.early
    t.check(early.isValid, "параметры верны")
    t.check(early.hrvWindow.currentRange == -2 ... 0 && early.hrvWindow.normRange == -36 ... -3,
            "вариабельность: последние 3 дня против дней −36…−3")
    t.check(ReadinessCalculator.historyStart(for: at(0, 9), calendar: calendar, parameters: early)
        == ReadinessCalculator.historyStart(for: at(0, 9), calendar: calendar), "читать больше прежнего не нужно")
    t.check(ReadinessZone.allCases.allSatisfy { early.loadMultiplier(for: $0) == 1 }, "множитель 1 во всех зонах")
    t.check(early.yellowBelowSD == ReadinessParameters.standard.yellowBelowSD
        && early.redBelowSD == ReadinessParameters.standard.redBelowSD, "границы зон те же, что у обычного расчёта")
}

private func zoneTests(_ t: TestRunner) {
    t.section("Предварительная оценка: зона после недели замеров")
    for (shift, zone) in [(0.4, ReadinessZone.green), (-0.4, .green), (-0.75, .yellow), (-1.5, .red)] {
        let (result, early) = both(week(shift))
        t.check(result.status == .insufficientData && result.loadMultiplier == 1,
                "сдвиг \(fmt(shift)) SD: обычный расчёт зоны не даёт, вес по плану")
        t.check(early?.status == .zone(zone), "сдвиг \(fmt(shift)) SD: предварительно \(zone)")
        t.checkClose(early?.hrv.baseline?.deviationSD ?? .nan, shift, tolerance: 1e-9, "отклонение, SD")
        t.check(early?.loadMultiplier == 1, "множитель 1")
    }
    t.check(both(week(-1.5, current: [-1, 0])).early?.status == .zone(.red), "двух дней из последних трёх хватает")
}

private func absenceTests(_ t: TestRunner) {
    t.section("Предварительная оценка: когда её нет")
    t.check(both(week(-1.5, norm: -5 ... -3)).early == nil, "в норме 3 дня")
    t.check(both(week(-1.5, current: [0])).early == nil, "за последние три дня один замер")
    t.check(both([]).early == nil, "замеров нет")
    let ready = both(week(-1.5, norm: -36 ... -3))
    t.check(ready.result.status != .insufficientData && ready.early == nil, "обычная зона уже есть: \(ready.result.status)")
    // Норма готова (30 дней), но за неделю два замера: обычный расчёт говорит «мало замеров».
    let fewRecent = both(readings(-36 ... -7, rmssd, normValue) + readings([-1, 0]) { _ in 3.5 })
    t.check(fewRecent.result.reasons.first == .hrvTooFewRecent(days: 2, required: 3) && fewRecent.early == nil,
            "дело не в норме: \(fewRecent.result.reasons.first.map(\.text) ?? "причины нет")")
}

private func factorTests(_ t: TestRunner) {
    t.section("Предварительная оценка: канал, сон, пульс")
    // У SDNN в обычной норме больше дней (−9…−7), поэтому по нему идёт и график. RMSSD дал бы красную.
    let mixed = both(week(-1.5) + week(0, norm: -9 ... -3, sdnn))
    t.check(mixed.result.hrv.channel == sdnn && mixed.early?.hrv.channel == sdnn && mixed.early?.status == .zone(.green),
            "канал тот же, что у обычного расчёта")

    let short = [night(0, hours: 5.5), night(-1, hours: 5.5)]
    t.check(both(week(0), [], short).early?.status == .zone(.yellow), "две ночи по 5,5 ч: зелёная стала жёлтой")
    t.check(both(week(0), [], [night(0, hours: 8)]).early?.status == .zone(.green), "ночь 8 ч зону не меняет")

    // Норма пульса 58 и 62 через день, последние три дня 70.
    func pulse(_ norm: ClosedRange<Int>) -> [RestingHeartRateReading] {
        norm.map { RestingHeartRateReading(date: at($0, 0), bpm: $0.isMultiple(of: 2) ? 58 : 62) }
            + (-3 ... -1).map { RestingHeartRateReading(date: at($0, 0), bpm: 70) }
    }
    t.check(both(week(0), pulse(-7 ... -4)).early?.status == .zone(.yellow), "пульс повышен, в его норме 4 дня: жёлтая")
    t.check(both(week(0), pulse(-6 ... -4)).early?.status == .zone(.green), "в норме пульса 3 дня: не учитывается")
    t.check(both(week(0), pulse(-7 ... -4), short).early?.status == .zone(.yellow), "сон и пульс вместе: только одна ступень")
}

private func panelTests(_ t: TestRunner) {
    t.section("Предварительная оценка на «Сегодня»")
    func panel(_ pair: (result: ReadinessResult, early: ReadinessResult?)) -> TodayPanel {
        let readiness = TodayReadiness(result: pair.result, startedAt: at(0, 9), now: at(0, 10), calendar: calendar)
        return TodayPanel.resolve(isHealthAvailable: true, isLoading: false, accessError: nil, readErrors: [],
                                  readiness: readiness, result: pair.result, early: pair.early)
    }
    let red = both(week(-1.5))
    t.check(panel(red) == .early(.red, days: 0, required: 14) && panel(red).showsChart, "зона с пометкой, график виден")
    t.check(panel((red.result, nil)) == .gathering(days: 0, required: 14), "оценки нет: «Узнаём вашу норму»")
    let ready = both(week(0, norm: -36 ... -3))
    t.check(panel((ready.result, red.early)) == .zone(.green), "готовая зона важнее предварительной")
    let none = both([])
    t.check(panel((none.result, red.early)) == .noZone(.hrvNoData), "замеров нет: предварительная зона не показана")

    // Задание строится только по обычному итогу: зоны в нём нет, вес плановый.
    let today = TodayReadiness(result: red.result, startedAt: at(0, 9), now: at(0, 10), calendar: calendar)
    let program = TrainingProgram.suggested(experience: .novice, goal: .hypertrophy, now: at(-1, 9))
    let assignment = DayAssignment.next(program: program, records: [], readiness: today, now: at(0, 10))
    t.check(assignment != nil && assignment?.readinessZone == nil && assignment?.readinessMultiplier == 1
        && assignment?.exercises.allSatisfy { $0.weightKg == $0.planWeightKg } == true,
        "предварительно красная: в задании зоны нет, веса плановые")

    t.check(ReadinessMetric.allCases.map { $0.tileTitle(parameters: .early) } == ["HRV за 3 дня", "Пульс за 3 дня", "Сон"],
            "подписи показателей называют короткое окно")
    for (days, text) in [(4, "4 дня"), (0, "0 дней")] {
        t.check(EarlyReadinessText.progress(days: days, required: 14)
            .hasPrefix("Личная норма: \(text) из 14, последние 7 дней в неё ещё не входят."), "счётчик словами: \(text)")
    }
    t.check(EarlyReadinessText.explanation().hasPrefix("Последние 3 дня сравниваются"), "объяснение называет окно")
}

private func storageTests(_ t: TestRunner) {
    t.section("Предварительная оценка в файле")
    let pair = both(week(-1.5))
    let history = ReadinessHistory.make(day: at(0, 9), result: pair.result, hrv: week(-1.5), restingHeartRate: [],
                                        asleepIntervals: [], canRebuildPastZones: true, calendar: calendar)
    let tally = ReadinessInput.Tally(seriesFound: 7, seriesChosen: 7, seriesFailed: 0, seriesReliable: 7,
                                     seriesUnreliable: 0, rmssdDays: 7, sdnnFound: 0, sdnnUsable: 0, sdnnDays: 0,
                                     restingFound: 0, asleepFound: 0)
    func outcome(early: ReadinessResult?) -> ReadinessOutcome {
        ReadinessOutcome(result: pair.result, early: early, tally: tally, readErrors: [], history: history,
                         historyErrors: [], lastHRV: nil, trainingStarts: [], startedAt: at(0, 9), computedAt: at(0, 9))
    }
    let original = outcome(early: pair.early)
    let copy = try? PlanJSON.decode(ReadinessOutcome.self, from: PlanJSON.encode(original))
    t.check(copy?.early?.status == .zone(.red) && copy == original, "туда и обратно без изменений")
    t.check(history.zones.isEmpty, "в полоску недели предварительная зона не попадает")

    // Обычная жёлтая зона, спад всю неделю. Её множитель 0,75 в предварительной оценке изменил бы вес.
    let heavy = ReadinessCalculator.assess(day: at(0, 9), hrv: week(-0.75, norm: -36 ... -7, current: Array(-6 ... 0)), restingHeartRate: [],
                                           asleepIntervals: [], calendar: calendar)
    t.check(heavy.loadMultiplier < 1 && outcome(early: heavy).validationError != nil && original.validationError == nil,
            "предварительный итог с множителем \(fmt(heavy.loadMultiplier)) не принимается")
}

/// Как часто зона ошибается, когда с человеком ничего не происходит. Не проверка: порогов нет.
private func printErrorRates(_ t: TestRunner) {
    t.section("Предварительная оценка: ложные тревоги (для информации)")
    t.info("20000 спокойных дней на строку: ln RMSSD = 4,0 + шум σ 0,3 (SeededRandom, зерно 12), без сна.")
    t.info("С пульсом: ещё шум σ 2 уд/мин вокруг 60, повышенный опускает зону на ступень, как в assess.")
    var random = SeededRandom(seed: 12)
    func rates(_ name: String, _ parameters: ReadinessParameters, normDays: Int, withPulse: Bool = false) {
        let window = parameters.hrvWindow, pulseWindow = parameters.restingHeartRateWindow
        var yellow = 0, red = 0
        let total = 20000
        let days = window.currentRange.lowerBound - normDays ... 0
        for _ in 0..<total {
            let values = Dictionary(uniqueKeysWithValues: days.map { ($0, 4 + random.gaussian(sigma: 0.3)) })
            guard let z = RollingBaseline.compute(dailyValues: values, window: window).deviationSD else { continue }
            var zone = ReadinessCalculator.hrvZone(deviationSD: z, parameters: parameters)
            if withPulse {
                let first = pulseWindow.currentRange.lowerBound - normDays
                let pulse = Dictionary(uniqueKeysWithValues: (first ... -1).map { ($0, 60 + random.gaussian(sigma: 2)) })
                let deviation = RollingBaseline.compute(dailyValues: pulse, window: pulseWindow).deviationSD ?? 0
                if deviation > parameters.restingHeartRateAboveSD { zone = zone.lowered() }
            }
            switch zone {
            case .green: break
            case .yellow: yellow += 1
            case .red: red += 1
            }
        }
        func percent(_ count: Int) -> String {
            String(format: "%.1f", 100 * Double(count) / Double(total)).replacingOccurrences(of: ".", with: ",")
        }
        t.info("\(name): жёлтая \(percent(yellow)) %, красная \(percent(red)) %, вместе \(percent(yellow + red)) %.")
    }
    for normDays in [4, 7, 13] { rates("предварительно, в норме \(PlanText.days(normDays))", .early, normDays: normDays) }
    for normDays in [14, 30] { rates("обычный расчёт, в норме \(PlanText.days(normDays))", .standard, normDays: normDays) }
    rates("предварительно с пульсом, в норме 4 дня", .early, normDays: 4, withPulse: true)
    rates("обычный расчёт с пульсом, в норме 30 дней", .standard, normDays: 30, withPulse: true)
}
