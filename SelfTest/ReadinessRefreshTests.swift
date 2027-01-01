import Foundation

// Свежесть готовности: когда считать заново, что хранить, что писать о времени данных (шаг 118).
//
// Обстановка: пояс Europe/Moscow (UTC+3, перевода часов нет), сегодня 20.01.2027.

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return calendar
}()

/// Момент дня D+k. Календарём, а не через 86 400 с.
private func at(_ k: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2027, month: 1, day: 20 + k, hour: hour, minute: minute, second: second))!
}

private let channel = HRVChannel(metric: .rmssd, context: .background)
private let sdnn = HRVChannel(metric: .sdnn, context: .background)

private func hrv(_ date: Date, _ ms: Double) -> HRVReading {
    HRVReading(date: date, channel: channel, lnValue: log(ms))
}

/// Норма: 30 дней, через день 38 и 46 мс.
private let norm = (-36 ... -7).map { (date: at($0, 5), ms: $0.isMultiple(of: 2) ? 38.0 : 46.0) }

private func outcome(startedAt: Date, errors: [String] = [], failedSeries: Int = 0, trainings: [Date] = [],
                     lastHRV: Date? = nil) -> ReadinessOutcome {
    let readings = (norm + (-6 ... 0).map { (at($0, 5), 43.0) }).map { hrv($0.date, $0.ms) }
    let night = [DateInterval(start: at(-1, 23), end: at(0, 6))]
    let pulse = (-33 ... -1).map { RestingHeartRateReading(date: at($0, 0), bpm: $0.isMultiple(of: 2) ? 56 : 60) }
    let result = ReadinessCalculator.assess(day: startedAt, hrv: readings, restingHeartRate: pulse,
                                            asleepIntervals: night, calendar: calendar)
    let history = ReadinessHistory.make(day: startedAt, result: result, hrv: readings, restingHeartRate: pulse,
                                        asleepIntervals: night, canRebuildPastZones: true, calendar: calendar)
    let tally = ReadinessInput.Tally(seriesFound: 40, seriesChosen: 37, seriesFailed: failedSeries, seriesReliable: 37,
                                     seriesUnreliable: 0, rmssdDays: 37, sdnnFound: 0, sdnnUsable: 0, sdnnDays: 0,
                                     restingFound: 33, asleepFound: 1)
    return ReadinessOutcome(result: result, tally: tally, readErrors: errors, history: history, historyErrors: [],
                            lastHRV: lastHRV, trainingStarts: trainings, startedAt: startedAt, computedAt: startedAt)
}

func runReadinessRefreshTests(_ t: TestRunner) {
    neededTests(t)
    replaceTests(t)
    holdTests(t)
    trainingTests(t)
    storageTests(t)
    textTests(t)
}

// MARK: - Пора ли

private func neededTests(_ t: TestRunner) {
    t.section("Готовность: пора ли считать заново")
    func needed(_ outcome: ReadinessOutcome?, now: Date, consent: Bool = true, failedAt: Date? = nil,
                trainings: [Date] = []) -> Bool {
        ReadinessRefresh.isNeeded(calculatesItself: consent, outcome: outcome, failedAt: failedAt,
                                  trainingStarts: trainings, now: now, calendar: calendar)
    }
    let morning = outcome(startedAt: at(0, 8))
    t.check(!needed(nil, now: at(0, 8), consent: false) && !needed(morning, now: at(0, 20), consent: false),
            "человек сам ещё не считал: приложение не считает никогда")
    t.check(needed(nil, now: at(0, 8)), "итога нет: пора")
    t.check(needed(outcome(startedAt: at(0, 0, 30)), now: at(0, 7, 30)), "считали в 00:30, сейчас 07:30: пора, пришёл сон")
    t.check(!needed(morning, now: at(0, 8, 9, 59)), "итогу 9 мин 59 с: рано")
    t.check(needed(morning, now: at(0, 8, 10)), "итогу ровно 10 мин: пора")
    t.check(needed(outcome(startedAt: at(-1, 23, 59)), now: at(0, 0, 1)), "считали вчера в 23:59, сейчас 00:01: пора, хотя прошло 2 мин")
    t.check(needed(morning, now: at(0, 7, 59)), "итог «из будущего» (часы перевели назад): пора")

    let withError = outcome(startedAt: at(0, 8), errors: ["Сон: сбой"])
    let unread = outcome(startedAt: at(0, 8), failedSeries: 2)
    for (item, name) in [(withError, "раздел с ошибкой"), (unread, "непрочитанные серии")] {
        t.check(!needed(item, now: at(0, 8, 0, 59)) && needed(item, now: at(0, 8, 1)), "\(name): через 59 с рано, через 60 с пора")
    }
    t.check(!needed(morning, now: at(0, 8, 20, 59), failedAt: at(0, 8, 20)) && needed(morning, now: at(0, 8, 21), failedAt: at(0, 8, 20)),
            "попытка не удалась: через 59 с рано, через 60 с пора, хотя итогу уже больше 10 мин")
    t.check(!needed(nil, now: at(0, 8, 0, 30), failedAt: at(0, 8)), "итога нет, но попытка была 30 с назад: рано")

    t.check(needed(nil, now: at(0, 0, 0, 10), failedAt: at(-1, 23, 59, 50)), "неудача 20 с назад, но вчера: новый день не ждёт")

    let training = at(0, 7)
    t.check(needed(morning, now: at(0, 8, 0, 30), failedAt: at(0, 8, 0, 20), trainings: [training]),
            "новая тренировка через 10 с после неудачи: пора")
    t.check(needed(morning, now: at(0, 8, 1), trainings: [training]), "пришла сегодняшняя тренировка, о которой итог не знал: пора")
    let known = outcome(startedAt: at(0, 8), trainings: [training.addingTimeInterval(0.4)])
    t.check(!needed(known, now: at(0, 8, 1), trainings: [training]), "о тренировке итог знал (время отличается на 0,4 с): рано")
    t.check(!needed(morning, now: at(0, 8, 1), trainings: [at(-1, 7)]), "вчерашняя тренировка повода не даёт")

    t.section("Готовность: нужна ли ещё одна загрузка после идущей")
    func again(_ startedAt: Date, now: Date, known: [Date] = [], trainings: [Date] = []) -> Bool {
        ReadinessRefresh.needsAnotherLoad(startedAt: startedAt, knownTrainings: known, trainingStarts: trainings,
                                          now: now, calendar: calendar)
    }
    t.check(!again(at(0, 8), now: at(0, 8, 9, 59)) && again(at(0, 8), now: at(0, 8, 10)),
            "идёт 9 мин 59 с: нет; 10 мин (замерла вместе с приложением): да")
    t.check(again(at(-1, 23, 59, 58), now: at(0, 0)), "началась в 23:59:58, наступила полночь: да, через 2 с")
    t.check(again(at(0, 8), now: at(0, 8, 0, 1), trainings: [training]), "через секунду пришла сегодняшняя тренировка: да")
    t.check(!again(at(0, 8), now: at(0, 8, 0, 1), known: [training], trainings: [training, at(-1, 7)]),
            "тренировка известна с начала, вторая вчерашняя: нет")
}

// MARK: - Замена и ожидание

private func replaceTests(_ t: TestRunner) {
    t.section("Готовность: чем можно заменить прежний итог")
    func replaces(_ old: ReadinessOutcome?, _ new: ReadinessOutcome) -> Bool {
        ReadinessRefresh.shouldReplace(old, with: new, calendar: calendar)
    }
    let full = outcome(startedAt: at(0, 8)), later = outcome(startedAt: at(0, 9))
    let broken = outcome(startedAt: at(0, 9), errors: ["Серии ударов: сбой"])
    let unread = outcome(startedAt: at(0, 9), failedSeries: 1)
    t.check(replaces(nil, broken), "прежнего нет: берём и неполный")
    t.check(replaces(full, later), "полный на полный: заменяем")
    t.check(!replaces(full, broken) && !replaces(full, unread), "полный на неполный (ошибка или непрочитанная серия): оставляем прежний")
    t.check(replaces(broken, unread) && replaces(broken, later), "прежний сам неполный: заменяем")
    t.check(replaces(outcome(startedAt: at(-1, 8)), broken), "прежний вчерашний: заменяем и неполным")
    t.check(full.incompleteReason == nil && broken.incompleteReason == "Серии ударов: сбой"
            && unread.incompleteReason == "Не прочитано серий ударов: 1",
            "причина: «\(broken.incompleteReason ?? "нет")», «\(unread.incompleteReason ?? "нет")»")
}

private func holdTests(_ t: TestRunner) {
    t.section("Задание для часов: ждать ли готовность")
    func held(_ readiness: TodayReadiness, complete: Bool = true, loading: Bool = false, consent: Bool = true, attempted: Date? = nil) -> Bool {
        ReadinessRefresh.isAssignmentHeld(readiness: readiness, isComplete: complete, isLoading: loading, calculatesItself: consent,
                                          attemptedAt: attempted, now: at(0, 8), calendar: calendar)
    }
    t.check(held(.notCalculated), "запуск, расчёт вот-вот начнётся: ждём")
    t.check(held(.notCalculated, loading: true, attempted: at(0, 7)), "идёт расчёт: ждём")
    t.check(!held(.notCalculated, attempted: at(0, 7, 59)), "попытка сегодня закончилась ничем: отправляем как есть")
    t.check(held(.notCalculated, attempted: at(-1, 22)), "вчерашняя попытка не в счёт: ждём")
    t.check(!held(.notCalculated, consent: false), "сам расчёт не начнётся (человек не разрешал): отправляем")
    t.check(!held(.zone(.yellow, multiplier: 0.75), loading: true) && !held(.insufficientData, loading: true),
            "итог за сегодня есть (зона или норма набирается), идёт обновление: не ждём")
    t.check(held(.insufficientData, complete: false, loading: true), "зоны нет из-за сбоя чтения, идёт новая загрузка: ждём")
    t.check(!held(.insufficientData, complete: false), "после сбоя загрузка не идёт: отправляем как есть")
    t.check(!held(.zone(.yellow, multiplier: 0.75), complete: false, loading: true), "зона есть, хоть итог и неполный: не ждём")
}

// MARK: - Замеры после тренировки

private func trainingTests(_ t: TestRunner) {
    t.section("Вариабельность после тренировки")
    let training = at(0, 9)
    func after(_ date: Date) -> Bool {
        ReadinessInput.isAfterTraining(date, trainingStarts: [at(-3, 18), training], calendar: calendar)
    }
    t.check(!after(at(0, 8, 59, 59)) && after(training) && after(at(0, 11, 59)), "до начала берём, ровно в начале и позже нет")
    t.check(!after(at(1, 0, 30)), "следующий день берём")
    t.check(!after(at(-1, 11)) && !after(at(-3, 5)) && after(at(-3, 18, 1)), "у каждого дня своя тренировка")
    t.check(!ReadinessInput.isAfterTraining(at(0, 11), trainingStarts: [], calendar: calendar), "тренировок нет: берём всё")

    let refs = [at(0, 6), at(0, 10)].map { ReadinessInput.SeriesRef(id: UUID(), start: $0) }
    let chosen = ReadinessInput.seriesToRead(refs, day: at(0, 13), calendar: calendar, trainingStarts: [training])
    t.check(chosen.map(\.start) == [at(0, 6)], "удары серии после тренировки не читаются: выбрано \(chosen.count) из 2")

    // Сквозной случай. Норма 38/46 мс: среднее ln 3,7331, SD 0,0972. Шесть дней по 40,5 и утро 41 мс
    // дают −0,3 SD, зелёная. Замер 12 мс в 11:00 делает из сегодняшнего утра √(41·12) = 22 мс
    // и опускает неделю до −1,2 SD, красная.
    let samples = (norm + (-6 ... -1).map { (at($0, 5), 40.5) } + [(at(0, 5), 41), (at(0, 11), 12)])
        .map { ReadinessInput.QuantitySample(date: $0.date, value: $0.ms) }
    func assess(_ trainings: [Date]) -> (ReadinessResult, ReadinessInput.Collected) {
        let collected = ReadinessInput.collect(seriesFound: 0, series: [], sdnn: samples, restingHeartRate: [], sleep: [],
                                               day: at(0, 13), calendar: calendar, trainingStarts: trainings)
        return (ReadinessCalculator.assess(day: at(0, 13), hrv: collected.hrv, restingHeartRate: [], asleepIntervals: [],
                                           calendar: calendar), collected)
    }
    let (plain, plainInput) = assess([]), (aware, awareInput) = assess([training])
    t.check(plain.status == .zone(.red), "о тренировке не знаем: \(plain.status.title)")
    t.check(aware.status == .zone(.green), "о тренировке знаем: \(aware.status.title)")
    t.check(plainInput.tally.sdnnUsable == 38 && awareInput.tally.sdnnUsable == 37 && awareInput.tally.sdnnFound == 38,
            "счётчики: годных \(awareInput.tally.sdnnUsable) из \(awareInput.tally.sdnnFound) найденных")

    // То же правило для серий ударов: их отсеивает свой цикл.
    let beats = (0...40).map { Heartbeat(timeSinceSeriesStart: Double($0 / 2) * 1.65 + ($0.isMultiple(of: 2) ? 0 : 0.8), precededByGap: false) }
    let series = [at(0, 6), at(0, 10)].map { ReadinessInput.SeriesOutcome(start: $0, report: RMSSDCalculator.analyze(beats)) }
    let fromSeries = ReadinessInput.collect(seriesFound: 2, series: series, sdnn: [], restingHeartRate: [], sleep: [],
                                            day: at(0, 13), calendar: calendar, trainingStarts: [training])
    t.check(fromSeries.hrv.map(\.date) == [at(0, 6)], "серия ударов после тренировки в расчёт не идёт")

    let last = ReadinessInput.lastHRV(awareInput.hrv, channel: sdnn, day: at(0, 13), calendar: calendar)
    t.check(last == at(0, 5), "последний замер: до тренировки, в 05:00")
    let evening = awareInput.hrv + [HRVReading(date: at(0, 12), channel: sdnn, lnValue: 4), hrv(at(0, 8), 40)]
    t.check(ReadinessInput.lastHRV(evening, channel: sdnn, day: at(0, 13), calendar: calendar) == at(0, 5),
            "дневной замер и замер другого канала последними не считаются")
    t.check(ReadinessInput.lastHRV([], channel: nil, day: at(0, 13), calendar: calendar) == nil, "замеров нет: nil")
}

// MARK: - Файл

private func storageTests(_ t: TestRunner) {
    t.section("Итог готовности в файле")
    let original = outcome(startedAt: at(0, 8), errors: ["Сон: сбой"], trainings: [at(-1, 18)], lastHRV: at(0, 5))
    guard let data = try? PlanJSON.encode(original), let copy = try? PlanJSON.decode(ReadinessOutcome.self, from: data) else {
        t.check(false, "итог записался и прочитался")
        return
    }
    // Все моменты здесь целые секунды, поэтому равенство точное.
    t.check(copy == original, "туда и обратно без изменений")
    let today = TodayReadiness(result: copy.result, startedAt: copy.startedAt, now: at(0, 20), calendar: calendar)
    let tomorrow = TodayReadiness(result: copy.result, startedAt: copy.startedAt, now: at(1, 0, 1), calendar: calendar)
    t.check(today == .zone(.green, multiplier: 1) && tomorrow == .notCalculated, "из файла: сегодня зона есть, после полуночи нет")

    let text = String(decoding: data, as: UTF8.self)
    func isRejected(_ text: String) -> Bool { (try? PlanJSON.decode(ReadinessOutcome.self, from: Data(text.utf8))) == nil }
    for version in [1, 4] {
        let other = text.replacingOccurrences(of: "\"format_version\" : 3", with: "\"format_version\" : \(version)")
        t.check(other != text && isRejected(other), "версия \(version) не читается")
    }
    let previous = text.replacingOccurrences(of: "\"format_version\" : 3", with: "\"format_version\" : 2")
    let old = try? PlanJSON.decode(ReadinessOutcome.self, from: Data(previous.utf8))
    t.check(previous != text && old?.result == original.result && old?.early == nil,
            "версия 2 без предварительной оценки читается, зона не теряется")
    t.check(isRejected("мусор"), "мусор не читается")
    let heavy = text.replacingOccurrences(of: "\"loadMultiplier\" : 1", with: "\"loadMultiplier\" : 3")
    t.check(heavy != text && isRejected(heavy), "множитель 3 не принимается")

    // Без замеров в итоге нет чисел, которых не записать в JSON (бесконечность, NaN).
    let empty = ReadinessCalculator.assess(day: at(0, 8), hrv: [], restingHeartRate: [], asleepIntervals: [], calendar: calendar)
    var nothing = original
    nothing.result = empty
    t.check((try? PlanJSON.decode(ReadinessOutcome.self, from: PlanJSON.encode(nothing))) == nothing, "итог без данных тоже хранится")
}

// MARK: - Тексты

private func textTests(_ t: TestRunner) {
    t.section("За какой момент числа")
    func text(_ lastHRV: Date?, startedAt: Date = at(0, 8, 10)) -> String {
        ReadinessFreshness.text(startedAt: startedAt, lastHRV: lastHRV, now: at(0, 9), calendar: calendar)
    }
    let cases: [(String, String)] = [
        (text(at(0, 6, 5)), "Обновлено в 8:10, замер HRV сегодня в 6:05."),
        (text(at(-1, 0, 0)), "Обновлено в 8:10, замер HRV вчера в 0:00."),
        (text(at(-31, 5)), "Обновлено в 8:10, замер HRV 20 декабря."),
        (text(nil), "Обновлено в 8:10."),
        (text(at(-1, 5), startedAt: at(-1, 23, 9)), "Обновлено вчера в 23:09, замер HRV вчера в 5:00."),
    ]
    for (actual, expected) in cases { t.check(actual.replacingOccurrences(of: "\u{00A0}", with: " ") == expected, "«\(actual)», ждали «\(expected)»") }

    func warning(_ lastHRV: Date?) -> String? { ReadinessFreshness.staleWarning(lastHRV: lastHRV, now: at(0, 0, 5), calendar: calendar) }
    t.check(warning(at(0, 0, 1)) == nil && warning(at(-1, 0, 1)) == nil && warning(nil) == nil,
            "сегодня, вчера и «замеров нет»: предупреждения нет")
    let two = warning(at(-2, 11, 59)), four = warning(at(-4, 5))
    t.check(two == "Замеров HRV нет уже 2 дня, оценка по более ранним. Надевайте часы на ночь.", "два дня: «\(two ?? "нет")»")
    t.check(four?.hasPrefix("Замеров HRV нет уже 4 дня") == true, "четыре дня: «\(four ?? "нет")»")

    t.check(ReadinessMetric.allCases.map { $0.tileTitle() } == ["HRV за 7 дней", "Пульс за 3 дня", "Сон"], "подписи плиток называют окно")
    t.check(text(at(0, 6, 5)).hasSuffix("HRV сегодня\u{00A0}в\u{00A0}6:05."), "время замера не разрывается по строкам")

    var assignment = DayAssignment(createdAt: at(0, 8), dayID: UUID(), dayTitle: "День А", readinessZone: nil,
                                   readinessMultiplier: 1, exercises: [])
    t.check(assignment.startNote == "Готовность не учтена", "часы, зоны нет: «\(assignment.startNote ?? "нет")»")
    assignment.readinessZone = ReadinessZone.green.code
    t.check(assignment.startNote == nil, "часы, зелёная зона: пометки нет")
    assignment.readinessZone = ReadinessZone.red.code
    t.check(assignment.startNote == assignment.dayNote && assignment.startNote != nil, "часы, красная зона: «\(assignment.startNote ?? "нет")»")
}
