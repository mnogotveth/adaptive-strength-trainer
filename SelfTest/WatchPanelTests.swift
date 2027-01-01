import Foundation

// Новый вид часов: показатели утра и линия пульса (шаг 114).

func runWatchPanelTests(_ t: TestRunner) {
    markPositionTests(t)
    markOffsetTests(t)
    markReasonTests(t)
    markFromCalculatorTests(t)
    markStorageTests(t)
    readinessNumbersTests(t)
    restTraceTests(t)
    restTraceLimitTests(t)
    restChartTests(t)
    restSnapshotTests(t)
    restTextTests(t)
}

// MARK: - Показатели утра

/// Готовая норма с отклонением ровно `z`: среднее 0, SD 1. nil: норма ещё набирается.
private func baseline(_ z: Double?) -> RollingBaseline {
    RollingBaseline(normDays: z == nil ? 5 : 30, normMean: 0, normSD: 1, currentDays: 7, currentMean: z ?? 0,
                    deviationSD: z, status: z == nil ? .calibrating : .ready)
}

/// Итог готовности из отклонений и часов сна. Зоны показателей берутся настоящими правилами
/// расчёта: порог, повторённый в проверке своим числом, ничего бы не доказывал.
private func result(hrv z: Double, resting: Double? = 0, sleep hours: Double? = 8, previous: Double? = 8) -> ReadinessResult {
    let parameters = ReadinessParameters.standard
    let base = ReadinessCalculator.hrvZone(deviationSD: z, parameters: parameters)
    let isElevated = (resting ?? 0) > parameters.restingHeartRateAboveSD
    let sufficiency: SleepSufficiency = switch hours {
    case nil: .noData
    case let hours? where hours >= 7: .enough
    case let hours? where hours > 6: .short
    default: (previous ?? 8) <= 6 ? .deprivedTwoNights : .deprived
    }
    let sleepLowers = sufficiency == .deprivedTwoNights || (sufficiency == .deprived && base == .green)
    let zone = isElevated || sleepLowers ? base.lowered() : base
    return ReadinessResult(
        day: Date(timeIntervalSince1970: 0), status: .zone(zone), loadMultiplier: parameters.loadMultiplier(for: zone),
        hrv: HRVFactor(channel: nil, baseline: baseline(z), zone: base),
        restingHeartRate: RestingHeartRateFactor(baseline: baseline(resting), isElevated: isElevated, lowersZone: isElevated),
        sleep: SleepFactor(lastNightSeconds: hours.map { $0 * 3600 }, previousNightSeconds: previous.map { $0 * 3600 },
                           sufficiency: sufficiency, lowersZone: sleepLowers),
        reasons: [])
}

private func markPositionTests(_ t: TestRunner) {
    t.section("Показатели на часах: положение и уровень на границах")
    func check(_ mark: ReadinessMark?, _ position: Double, _ level: ReadinessMark.Level, _ text: String) {
        // Деление на 0,5 и 1 точное, у сна (h − 7) / 1 тоже: допуск только на представление чисел.
        let isRight = mark.map { abs($0.position - position) < 1e-12 && $0.level == level } ?? false
        t.check(isRight, "\(text): место \(mark.map { fmt($0.position) } ?? "нет"), ждали \(fmt(position)); уровень \(mark?.level.rawValue ?? "нет"), ждали \(level.rawValue)")
    }
    func variability(_ z: Double) -> ReadinessMark? { result(hrv: z).readinessMarks()?[.variability] }
    check(variability(0), 0, .normal, "вариабельность 0 SD")
    check(variability(-0.25), -0.5, .normal, "вариабельность −0,25 SD, полпути до края")
    check(variability(-0.5), -1, .normal, "вариабельность ровно −0,5 SD: край полосы, ещё норма")
    check(variability(-0.5.nextUp - 1e-6), -1.000002, .low, "вариабельность чуть ниже −0,5 SD: выпала")
    check(variability(-1), -2, .low, "вариабельность ровно −1 SD: ещё жёлтая")
    check(variability(-1.25), -2.5, .far, "вариабельность −1,25 SD: красная")
    check(variability(-9), -3, .far, "вариабельность −9 SD: дальше предела кружок не уходит")
    check(variability(2), 1, .normal, "вариабельность +2 SD: выше нормы не штраф, верхний край")

    func resting(_ z: Double?) -> ReadinessMark? { result(hrv: 0, resting: z).readinessMarks()?[.restingHeartRate] }
    check(resting(1), 1, .normal, "пульс покоя ровно +1 SD: край, ещё норма")
    check(resting(1.5), 1.5, .low, "пульс покоя +1,5 SD: выпал вверх")
    check(resting(20), 3, .low, "пульс покоя +20 SD: предел")
    check(resting(-4), -1, .normal, "пульс покоя −4 SD: низкий пульс не штраф, нижний край")
    t.check(resting(nil) == nil, "норма пульса не набралась: кружка нет, а не «в норме»")

    func sleep(_ hours: Double?, previous: Double? = 8) -> ReadinessMark? {
        result(hrv: 0, sleep: hours, previous: previous).readinessMarks()?[.sleep]
    }
    check(sleep(7), 0, .normal, "сон 7 ч: середина")
    check(sleep(6.5), -0.5, .normal, "сон 6 ч 30 мин: внутри полосы")
    check(sleep(6), -1, .low, "сон ровно 6 ч: на краю, но уже недосып")
    check(sleep(5), -2, .low, "сон 5 ч")
    check(sleep(5, previous: 5), -2, .low, "вторая короткая ночь: место то же")
    check(sleep(0.5), -3, .low, "сон 30 мин: предел")
    check(sleep(11), 1, .normal, "сон 11 ч: верхний край")
    t.check(sleep(nil) == nil, "сна за ночь нет: кружка нет")

    let calibrating = ReadinessResult(
        day: Date(timeIntervalSince1970: 0), status: .insufficientData, loadMultiplier: 1,
        hrv: HRVFactor(channel: nil, baseline: baseline(nil), zone: nil),
        restingHeartRate: RestingHeartRateFactor(baseline: baseline(0), isElevated: false, lowersZone: false),
        sleep: SleepFactor(lastNightSeconds: 8 * 3600, previousNightSeconds: nil, sufficiency: .enough, lowersZone: false),
        reasons: [])
    t.check(calibrating.readinessMarks() == nil, "зоны нет: показателей для часов нет, хотя сон и пульс известны")
}

private func markOffsetTests(_ t: TestRunner) {
    t.section("Показатели на часах: сдвиг кружка на экране")
    // Полоса ±12, радиус 5, за полосой ещё 8: дальше 12 + 5 + 8 = 25 кружок уйти не может.
    func offset(_ position: Double, _ level: ReadinessMark.Level) -> Double {
        ReadinessMark(metric: .sleep, position: position, level: level)
            .offset(bandHalfHeight: 12, dotRadius: 5, outerSpace: 8)
    }
    t.checkClose(offset(0, .normal), 0, tolerance: 0, "середина полосы")
    t.checkClose(offset(-1, .normal), -7, tolerance: 1e-12, "норма на краю: кружок целиком внутри (−12 + 5)")
    t.checkClose(offset(-1, .low), -17, tolerance: 1e-12, "выпал на краю: целиком снаружи (−12 − 5)")
    t.checkClose(offset(-2, .low), -21, tolerance: 1e-12, "полпути до предела: −17 − 8 / 2")
    t.checkClose(offset(2, .low), 21, tolerance: 1e-12, "вверх так же")
    var isBounded = true
    for position in [-1e300, -50, -3, 3, 50, 1e300, .infinity, -.infinity, .nan] {
        for level in [ReadinessMark.Level.normal, .low, .far] {
            let y = offset(position, level)
            if !(abs(y) <= 25) { isBounded = false }
        }
    }
    t.check(isBounded, "любое число, бесконечность и NaN: сдвиг не больше 25")
}

private func markReasonTests(_ t: TestRunner) {
    t.section("Показатели на часах: причина и слова для VoiceOver")
    func check(_ result: ReadinessResult, _ expected: String) {
        let reason = result.readinessMarks()?.reason ?? "нет"
        t.check(reason == expected, "«\(reason)»" + (reason == expected ? "" : ", ждали «\(expected)»"))
    }
    check(result(hrv: 0), "все показатели в норме")
    check(result(hrv: 0, resting: nil), "вариабельность в норме")
    check(result(hrv: 1), "показатели не хуже нормы")
    check(result(hrv: 0, sleep: 6.5), "сон 6 ч 30 мин, меньше 7 ч")
    check(result(hrv: -0.75), "вариабельность снижена")
    check(result(hrv: -2), "вариабельность низкая")
    check(result(hrv: 0, resting: 2), "пульс покоя выше обычного")
    check(result(hrv: 0, sleep: 5.5), "короткая ночь, 5 ч 30 мин")
    check(result(hrv: 0, sleep: 5, previous: 5), "две короткие ночи подряд")
    check(result(hrv: -0.75, sleep: 5), "выпали два показателя")
    check(result(hrv: -2, resting: 2, sleep: 5), "выпали все три показателя")
    // 26 букв это самая длинная строка, которая на снимке 40 мм помещается целиком.
    var longest = ""
    for z in [-2, -0.75, 0, 1.0] {
        for pulse in [nil, 0, 2.0] {
            for hours in [nil, 5.99, 6.5, 6.99, 8.0] {
                for previous in [5, 8.0] {
                    let reason = result(hrv: z, resting: pulse, sleep: hours, previous: previous).readinessMarks()?.reason ?? ""
                    if reason.count > longest.count { longest = reason }
                }
            }
        }
    }
    t.check(longest.count <= 26, "все сочетания показателей: самая длинная причина «\(longest)», букв \(longest.count) из 26")

    t.check(ReadinessZone.allCases.map(\.watchWord) == ["По плану", "Полегче", "Отдохните"], "слово дня: \(ReadinessZone.allCases.map(\.watchWord))")
    let spoken = result(hrv: -2, resting: 2, sleep: nil).readinessMarks()?.spoken
    t.check(spoken == "вариабельность: сильно ниже нормы, пульс покоя: выше обычного, сон: нет данных",
            "VoiceOver: «\(spoken ?? "нет")»")
}

/// Весь путь от замеров: норма 30 дней с известными средним и разбросом.
private func markFromCalculatorTests(_ t: TestRunner) {
    t.section("Показатели на часах: от замеров до кружков")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!
    func morning(_ offset: Int) -> Date {
        calendar.startOfDay(for: day).addingTimeInterval(Double(offset) * 86_400 + 6 * 3600)
    }
    // Норма: 15 дней 4,1 и 15 дней 3,9. Среднее 4, SD = 0,1 · sqrt(30 / 29).
    let sd = 0.1 * (30.0 / 29).squareRoot()
    let channel = HRVChannel(metric: .rmssd, context: .background)
    let hrv = (-36 ... 0).map { offset in
        HRVReading(date: morning(offset), channel: channel,
                   lnValue: offset > -7 ? 4 - 0.75 * sd : (offset % 2 == 0 ? 4.1 : 3.9))
    }
    let night = DateInterval(start: morning(0).addingTimeInterval(-7.5 * 3600), end: morning(0))
    let assessed = ReadinessCalculator.assess(day: day, hrv: hrv, restingHeartRate: [], asleepIntervals: [night], calendar: calendar)
    let marks = assessed.readinessMarks()
    t.check(marks?.marks.map(\.metric) == [.variability, .sleep], "пульса покоя в замерах нет: кружков два")
    // −0,75 SD при крае 0,5 SD это −1,5 полуширины. Допуск на сложение 30 чисел.
    t.checkClose(marks?[.variability]?.position ?? .nan, -1.5, tolerance: 1e-9, "вариабельность на 0,75 SD ниже нормы")
    t.checkClose(marks?[.sleep]?.position ?? .nan, 0.5, tolerance: 1e-9, "сон 7 ч 30 мин")
    t.check(marks?.reason == "вариабельность снижена" && assessed.status == .zone(.yellow), "зона жёлтая, причина «\(marks?.reason ?? "нет")»")
}

// MARK: - Показатели в задании

private func assignment() -> DayAssignment {
    DayAssignment(createdAt: Date(timeIntervalSince1970: 1_797_000_000), dayID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
                  dayTitle: "День А", readinessZone: "yellow", readinessMultiplier: 0.75,
                  exercises: [AssignedExercise(exercise: .squat, sets: 3, reps: 8, targetReserve: .oneOrTwo,
                                               planWeightKg: 80, weightKg: 60)])
}

/// Как задание читают часы, на которых ещё старое приложение: те же поля, без показателей.
private struct OldAssignment: Decodable {
    struct Item: Decodable {
        let exercise: String
        let weight_kg: Double
    }
    let format_version: Int
    let day_title: String
    let readiness_zone: String?
    let exercises: [Item]
}

private func markStorageTests(_ t: TestRunner) {
    t.section("Показатели на часах: в задании на день")
    let plain = assignment()
    let marked = plain.withMarks(from: result(hrv: -0.75, resting: 0.3, sleep: 6.6))
    t.check(marked.readinessMarks?.marks.count == 3, "показатели добавлены: \(marked.readinessMarks?.marks.count ?? 0)")
    t.check(!marked.hasSameContent(as: plain), "показатели изменились: задание отправляется снова")
    var noZone = plain
    noZone.readinessZone = nil
    t.check(noZone.withMarks(from: result(hrv: 0)).readinessMarks == nil, "зоны на сегодня нет: вчерашний итог показателей не даёт")
    t.check(plain.withMarks(from: nil).readinessMarks == nil, "итога нет: показателей нет")
    t.check(marked.withoutReadiness.readinessMarks == nil && marked.withoutReadiness.exercises[0].weightKg == 80,
            "вчерашнее задание: вместе с зоной убраны и показатели")
    do {
        let data = try PlanJSON.encode(marked)
        let json = String(decoding: data, as: UTF8.self)
        t.check(json.contains("\"readiness_marks\"") && marked.formatVersion == 1,
                "ключ readiness_marks есть, версия осталась 1, размер \(data.count) байт против \(try PlanJSON.encode(plain).count)")
        t.check(try PlanJSON.decode(DayAssignment.self, from: data) == marked, "туда и обратно: то же самое")
        let context = try Transfer.assignmentContext(marked, sentAt: Date(timeIntervalSince1970: 0))
        t.check(Transfer.parseAssignmentContext(context) == .assignment(marked), "через словарь для часов: то же самое")

        let old = try JSONDecoder().decode(OldAssignment.self, from: data)
        t.check(old.format_version == 1 && old.exercises.first?.weight_kg == 60 && old.readiness_zone == "yellow",
                "старые часы незнакомый ключ пропускают и читают вес \(fmt(old.exercises.first?.weight_kg ?? .nan))")

        let without = try PlanJSON.encode(plain)
        t.check(!String(decoding: without, as: UTF8.self).contains("readiness_marks"), "без показателей ключа в файле нет")
        t.check(try PlanJSON.decode(DayAssignment.self, from: without) == plain, "старое задание без ключа читается, показателей нет")

        // Будущая версия придумает новый уровень: план важнее кружков.
        let future = json.replacingOccurrences(of: "\"low\"", with: "\"tiny\"")
        t.check(future != json, "данные: уровень в тексте действительно заменён")
        let read = try PlanJSON.decode(DayAssignment.self, from: Data(future.utf8))
        t.check(read.readinessMarks == nil && read.exercises == marked.exercises, "незнакомый уровень: план прочитан, кружков нет")
    } catch {
        t.check(false, "запись или чтение прерваны ошибкой: \(error)")
    }
}

/// Числа готовности: расчёт на iPhone → задание → часы → events.csv → чтение для исследования.
private func readinessNumbersTests(_ t: TestRunner) {
    t.section("Готовность в записи тренировки: от расчёта до events.csv")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let plain = assignment()
    let now = plain.createdAt.addingTimeInterval(3600)
    let yellow = TodayReadiness.zone(.yellow, multiplier: 0.75)
    let full = plain.withNumbers(from: result(hrv: -0.756, resting: 0.3, sleep: 6.6), today: yellow)
    let expected = Recording.ReadinessStamp(zone: .yellow, multiplier: 0.75, hrvDeviationSD: -0.76,
                                            restingHeartRateDeviationSD: 0.3, sleepHours: 6.6)
    t.check(full.readinessStamp(now: now, calendar: calendar) == expected, "числа дошли, округлены до двух знаков")

    // Дни выше нормы различаются: у кружков место обрезано краем полосы.
    let high = [0.8, 1.6].map { plain.withMarks(from: result(hrv: $0)).withNumbers(from: result(hrv: $0), today: yellow) }
    t.check(high[0].readinessMarks?[.variability] == high[1].readinessMarks?[.variability]
                && high.map(\.readinessNumbers?.hrvDeviationSD) == [0.8, 1.6],
            "вариабельность +0,8 и +1,6 SD: кружки одинаковы, числа разные")

    t.check(full.hasSameContent(as: plain.withNumbers(from: result(hrv: -0.757, resting: 0.3, sleep: 6.6), today: yellow))
                && !full.hasSameContent(as: plain.withNumbers(from: result(hrv: -0.5, resting: 0.3, sleep: 6.6), today: yellow)),
            "разница в тысячных новой отправки на часы не вызывает, заметная вызывает")

    // Норма ещё не набралась: расчёт сегодня был, зоны нет.
    let some = result(hrv: -0.75, resting: 0.3, sleep: 6.6)
    let gathering = ReadinessResult(day: some.day, status: .insufficientData, loadMultiplier: 1, hrv: some.hrv,
                                    restingHeartRate: some.restingHeartRate, sleep: some.sleep, reasons: [])
    var noZone = plain.withoutReadiness
    noZone = noZone.withNumbers(from: gathering, today: .insufficientData)
    t.check(noZone.readinessStamp(now: now, calendar: calendar)?.detail == "zone=none;multiplier=1.00;rhr_sd=0.30;sleep_h=6.60",
            "норма набирается: zone=none, hrv_sd нет, остальное есть")
    t.check(plain.withoutReadiness.withNumbers(from: some, today: .notCalculated)
                .readinessStamp(now: now, calendar: calendar) == nil, "сегодня не считали: вчерашний итог не пишется")

    let next = now.addingTimeInterval(86_400)
    t.check(full.readinessStamp(now: next, calendar: calendar) == nil && full.withoutReadiness.readinessNumbers == nil,
            "на другой день готовность из задания не берётся")
    t.check(plain.readinessStamp(now: now, calendar: calendar) == .init(zone: .yellow, multiplier: 0.75),
            "iPhone со старым приложением: зона и множитель есть, чисел нет")

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("readiness-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    do {
        let data = try PlanJSON.encode(full)
        let back = try PlanJSON.decode(DayAssignment.self, from: data)
        t.check(String(decoding: data, as: UTF8.self).contains("\"readiness_data\"") && full.formatVersion == 1 && back == full,
                "задание с числами: версия 1, туда и обратно то же самое")
        t.check(try JSONDecoder().decode(OldAssignment.self, from: data).exercises.first?.weight_kg == 60,
                "старые часы ключ readiness_data пропускают")
        let broken = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "-0.76", with: "\"много\"")
        let read = try PlanJSON.decode(DayAssignment.self, from: Data(broken.utf8))
        t.check(read.readinessNumbers == nil && read.exercises == full.exercises, "числа испорчены: план прочитан, чисел нет")

        func events(_ stamp: Recording.ReadinessStamp?) throws -> [Recording.EventRow] {
            let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
            var info = WatchFlow.SessionStart(sessionID: UUID(), date: now, systemUptime: 100,
                                              timeZone: calendar.timeZone, batteryLevel: 1)
            info.readiness = stamp
            try recorder.start(info)
            let summary = try recorder.finish(date: now.addingTimeInterval(5), uptime: 105, batteryLevel: 1)
            let file = root.appendingPathComponent(summary.folderName).appendingPathComponent(Recording.FileName.events)
            return try Recording.parseCSV(Recording.EventRow.self, from: Data(contentsOf: file))
        }
        let written = try events(full.readinessStamp(now: now, calendar: calendar))
        t.check(written.map(\.event) == ["session_start", "readiness", "session_end"] && written[1].t == 0,
                "в events.csv: \(written.map(\.event).joined(separator: ", "))")
        t.check(Recording.readinessStamp(in: written) == expected, "расчёт для исследования читает то же самое")
        t.check(try events(nil).map(\.event) == ["session_start", "session_end"], "готовность неизвестна: события нет")
    } catch {
        t.check(false, "запись или чтение прерваны ошибкой: \(error)")
    }
}

// MARK: - Линия пульса

private func trace(_ samples: [(t: Double, bpm: Double)], window: WatchFlow.RestWindow = .normal) -> WatchFlow.RestPulseTrace {
    var trace = WatchFlow.RestPulseTrace(startedAt: 1000, window: window)
    for sample in samples { trace.add(bpm: sample.bpm, t: 1000 + sample.t) }
    return trace
}

private func restTraceTests(_ t: TestRunner) {
    t.section("Линия пульса: какие точки остаются")
    t.check(trace([]).points.isEmpty, "замеров нет: точек нет")
    t.check(trace([(5, 130)]).points == [.init(t: 5, bpm: 130)], "один замер: одна точка, время от начала отдыха")
    // Отдых 120 с на 40 точек: отрезок 3 с. Времена кратны 1/4: в двоичной записи они точны.
    let same = trace([(3.25, 130), (4, 128), (5.75, 126), (6.25, 124)])
    t.check(same.points == [.init(t: 5.75, bpm: 126), .init(t: 6.25, bpm: 124)],
            "три замера в одном отрезке 3-6 с: остался последний (\(same.points.map(\.bpm)))")
    let dirty = trace([(-2, 150), (5, .nan), (5, .infinity), (5, 0), (5, -60), (.nan, 120), (10, 125), (8, 90), (10, 80), (121, 70)])
    t.check(dirty.points == [.init(t: 10, bpm: 125)],
            "до отдыха, NaN, бесконечность, 0, минус, из прошлого, повтор времени, после конца: пропущены")

    // Разрыв это больше 15 с без замеров, как у таймера.
    let edge = trace([(5, 130), (20, 125)])
    t.check(edge.points.last?.isAfterGap == false, "ровно 15 с между замерами: ещё не разрыв")
    let gap = trace([(5, 130), (20.5, 125), (20.9, 124), (25, 122)])
    t.check(gap.points.map(\.isAfterGap) == [false, true, false] && gap.points[1].bpm == 124,
            "15,5 с: разрыв, и он не теряется, когда замер в отрезке сменился")

    t.check(trace([]).isLost(at: 1001, lastBpm: nil), "пульса не было вовсе: «нет» сразу")
    t.check(!trace([]).isLost(at: 1015, lastBpm: 140) && trace([]).isLost(at: 1015.5, lastBpm: 140),
            "пульс из подхода годится первые 15 с отдыха")
    t.check(!trace([(30, 120)]).isLost(at: 1045, lastBpm: 120) && trace([(30, 120)]).isLost(at: 1046, lastBpm: 120),
            "последний замер на 30-й секунде: на 45-й пульс есть, на 46-й нет")
}

private func restTraceLimitTests(_ t: TestRunner) {
    t.section("Линия пульса: память ограничена")
    for (name, window) in [("120 с", WatchFlow.RestWindow.normal), ("300 с", .heavy)] {
        // Десять замеров в секунду: раз в сто чаще, чем дают часы.
        let samples = (0...Int(window.maxS * 10)).map { (t: Double($0) / 10, bpm: 140 - Double($0) / 100) }
        let dense = trace(samples, window: window)
        t.check(dense.points.count == 40, "отдых \(name), замеров \(samples.count): точек \(dense.points.count) из 40")
        t.check(dense.points.last?.t == window.maxS && dense.points.last?.bpm == samples.last?.bpm, "последний замер сохранён как есть")
        t.check(zip(dense.points, dense.points.dropFirst()).allSatisfy { $0.t < $1.t }, "время точек растёт")
        // Обычная частота: замер раз в 5 с. Прореживание не должно само создавать разрывы.
        let usual = trace(stride(from: 2, through: window.maxS, by: 5).map { ($0, 120) }, window: window)
        t.check(usual.chart(targetBpm: nil).segments.count == 1, "замер раз в 5 с: линия без разрывов, точек \(usual.points.count)")
    }
}

private func restChartTests(_ t: TestRunner) {
    t.section("Линия пульса: масштаб")
    let empty = trace([])
    t.check(empty.chart(targetBpm: nil) == .init(segments: [], targetY: nil), "нет ни точек, ни цели: рисовать нечего")
    t.check(empty.chart(targetBpm: 110) == .init(segments: [], targetY: 0.5), "только цель: пунктир посередине")

    // 140 сверху, 100 снизу, цель 110: (110 − 100) / 40 = 0,25.
    // Замер раз в 15 с: чаще разрыва, спад по 5 ударов.
    let fall = trace((0...8).map { (Double($0) * 15, 140 - Double($0) * 5) }).chart(targetBpm: 110)
    let line = (0...8).map { WatchFlow.RestPulseTrace.Place(x: Double($0) / 8, y: 1 - Double($0) / 8) }
    t.check(fall == .init(segments: [line], targetY: 0.25),
            "спад 140...100 за 120 с при цели 110: прямая из угла в угол, цель на 0,25")
    // Цель ниже всех замеров обязана попасть на экран: размах 140 − 110 = 30.
    let above = trace([(0, 140), (30, 125)]).chart(targetBpm: 110)
    t.check(above.targetY == 0 && above.last == .init(x: 0.25, y: 0.5), "цель ниже линии: она и есть низ шкалы")

    let steady = trace([(0, 100), (10, 100), (20, 100)]).chart(targetBpm: nil)
    t.check(steady.segments.flatMap { $0 }.map(\.y) == [0.5, 0.5, 0.5], "постоянный пульс: ровная линия посередине, деления на ноль нет")
    let shiver = trace([(0, 101), (10, 99)]).chart(targetBpm: nil)
    // Размах 2 удара расширен до 20: 90...110.
    t.check(shiver.segments == [[.init(x: 0, y: 0.55), .init(x: 10.0 / 120, y: 0.45)]], "дрожание на 2 удара остаётся мелким: 0,55 и 0,45")
    let one = trace([(60, 130)]).chart(targetBpm: nil)
    t.check(one.segments == [[.init(x: 0.5, y: 0.5)]] && one.last == .init(x: 0.5, y: 0.5), "одна точка: посередине")
    let torn = trace([(0, 140), (5, 135), (40, 120), (45, 118)]).chart(targetBpm: 110)
    t.check(torn.segments.map(\.count) == [2, 2], "разрыв 35 с: два куска, а не прямая через пропуск")
    t.check(trace([(0, 140)]).chart(targetBpm: .nan).targetY == nil && trace([(0, 140)]).chart(targetBpm: -5).targetY == nil,
            "негодная цель: пунктира нет")

    var isInside = true
    var random = SeededRandom(seed: 114)
    for _ in 0..<200 {
        let samples = (0..<60).map { (t: Double($0) * 5, bpm: Double.random(in: 40...200, using: &random)) }
        let chart = trace(samples, window: .heavy).chart(targetBpm: Double.random(in: 40...200, using: &random))
        for place in chart.segments.flatMap({ $0 }) + [.init(x: 0, y: chart.targetY ?? .nan)] {
            // 1e-12: ошибка округления одного деления.
            if !(place.x >= 0 && place.x <= 1 && place.y >= -1e-12 && place.y <= 1 + 1e-12) { isInside = false }
        }
    }
    t.check(isInside, "200 случайных рядов: все точки и цель внутри 0...1")
}

/// Настоящий регистратор: линия живёт ровно столько же, сколько отдых.
private func restSnapshotTests(_ t: TestRunner) {
    t.section("Линия пульса: вместе с отдыхом")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-panel-\(UUID().uuidString)")
    let date = Date(timeIntervalSince1970: 1_797_000_000)
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: folder)
    func heart(_ bpm: Double, _ t: Double) { recorder.addHeartRate(bpm: bpm, date: date.addingTimeInterval(t)) }
    func label(_ rir: Recording.RepsInReserve = .oneOrTwo) -> WatchFlow.SetLabel {
        WatchFlow.SetLabel(exercise: .squat, weightStep: 0, reps: 5, rir: rir)
    }
    do {
        try recorder.start(WatchFlow.SessionStart(sessionID: UUID(), date: date, systemUptime: 0, timeZone: .gmt, batteryLevel: 1))
        heart(80, 5)
        try recorder.beginSet(exercise: .squat, uptime: 10, restWindow: .normal)
        heart(140, 30)
        t.check(recorder.snapshot.restPulse == nil, "в подходе линии нет")
        _ = try recorder.endSet(uptime: 40)
        t.check(recorder.snapshot.restPulse?.points.isEmpty == true, "отдых начался: линия пустая, пульс подхода в неё не входит")
        heart(130, 45)
        heart(.nan, 50)
        t.check(recorder.snapshot.restPulse?.points == [.init(t: 5, bpm: 130)], "замер при открытой подписи уже на линии, NaN нет")
        try recorder.saveSet(label(), uptime: 55)
        heart(120, 60)
        let shown = recorder.snapshot
        t.check(shown.restPulse?.points.map(\.t) == [5, 20] && shown.restPulse?.startedAt == shown.rest?.startedAt,
                "отсчёт линии и таймера от одного момента")
        t.check(shown.rest?.recoveryBpm == 110, "цель даёт таймер: 80 + 0,5 · 60 = 110")
        try recorder.beginSet(exercise: .squat, uptime: 70, restWindow: .normal)
        t.check(recorder.snapshot.restPulse == nil, "новый подход: линия убрана")
        _ = try recorder.endSet(uptime: 80)
        t.check(recorder.snapshot.restPulse?.points.isEmpty == true, "новый отдых: старых точек нет")
        try recorder.discardSet(uptime: 82)
        t.check(recorder.snapshot.restPulse == nil, "подход не сохранён: отдыха нет, линии нет")
        try recorder.beginSet(exercise: .squat, uptime: 90, restWindow: nil)
        _ = try recorder.endSet(uptime: 100)
        t.check(recorder.snapshot.rest == nil && recorder.snapshot.restPulse == nil, "последний подход плана: ни отдыха, ни линии")
        try recorder.saveSet(label(), uptime: 101)
        _ = try recorder.finish(date: date.addingTimeInterval(110), uptime: 110, batteryLevel: 1)
    } catch {
        t.check(false, "сценарий прерван ошибкой: \(error)")
    }
    try? FileManager.default.removeItem(at: folder)
}

private func restTextTests(_ t: TestRunner) {
    t.section("Экран отдыха: причина веса")
    func advice(_ exercise: TrainingExercise = .squat, plan: Double, today: Double? = nil, reps: Int, _ rir: Recording.RepsInReserve) -> WatchFlow.GuideAdvice? {
        let day = DayAssignment(createdAt: Date(timeIntervalSince1970: 0), dayID: UUID(), dayTitle: "День", readinessZone: nil,
                                readinessMultiplier: 1,
                                exercises: [AssignedExercise(exercise: exercise, sets: 3, reps: 8, targetReserve: .oneOrTwo,
                                                             planWeightKg: plan, weightKg: today ?? plan)])
        var guide = WatchFlow.WorkoutGuide(assignment: day)
        guide.setSaved(WatchFlow.SetLabel(exercise: exercise, weightStep: guide.weightStep, reps: reps, rir: rir))
        return guide.advice
    }
    func check(_ advice: WatchFlow.GuideAdvice?, _ text: String, isLowered: Bool, _ what: String) {
        t.check(advice?.restText == text && advice?.isLowered == isLowered,
                "\(what): «\(advice?.restText ?? "нет")», снижено: \(advice?.isLowered == true ? "да" : "нет")")
    }
    check(advice(plan: 100, reps: 8, .oneOrTwo), "запас в цели", isLowered: false, "100 кг, 8 из 8, «1-2»")
    check(advice(plan: 100, reps: 8, .threeOrMore), "+5 кг, было легко", isLowered: false, "100 кг, «3+»")
    check(advice(plan: 100, reps: 8, .zero), "−5 кг, было тяжело", isLowered: true, "100 кг, «0»")
    check(advice(plan: 80, today: 60, reps: 8, .threeOrMore), "облегчённый день", isLowered: false, "60 при плане 80, «3+»")
    // Легче пустого грифа не сделать: снижаются повторения, и причина обязана это сказать.
    check(advice(plan: 20, reps: 8, .zero), "−1 повт., было тяжело", isLowered: true, "пустой гриф, «0»")
    check(advice(plan: 20, reps: 5, .zero), "−1 повт., недоделано 3", isLowered: true, "пустой гриф, 5 из 8")
}
