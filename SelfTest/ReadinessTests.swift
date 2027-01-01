import Foundation

// Проверки индекса готовности.
//
// Как построены данные. Норма «N15»: 15 дневных значений на днях −21…−7, по порядку
// 4,25; 3,75 (7 пар) и последнее 4,0. Все числа точно представимы в двоичной записи,
// частичные суммы кратны 0,25, поэтому среднее ровно 4,0, сумма квадратов отклонений
// 14 · 0,0625 = 0,875 и выборочное SD = √(0,875 / 14) = 0,25 ровно. Текущее окно «C(c)»:
// значение c на днях −6, −3, 0; c кратно 1/16, поэтому z = (c − 4) / 0,25 считается без
// ошибки округления. Там, где ответ точный, сравнение идёт на равенство (допуск 0),
// где число проходит через логарифм или корень из неточного числа, допуск 1e-12.
//
// Пульс «P15»: 62; 58 (7 пар) и 60 на днях −18…−4: среднее 60, SD = √(14 · 4 / 14) = 2 ровно.

// MARK: - Обстановка

private func makeCalendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    guard let timeZone = TimeZone(identifier: zone) else {
        preconditionFailure("Нет часового пояса \(zone)")
    }
    calendar.timeZone = timeZone
    return calendar
}

private func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0,
                    in calendar: Calendar) -> Date {
    let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
    guard let date = calendar.date(from: parts) else {
        preconditionFailure("Календарь не собрал дату")
    }
    return date
}

/// Общая обстановка: Новосибирск (UTC+7, перевода часов нет), D = 2026-11-20, `day` = D 09:00.
private struct Scene {
    let calendar = makeCalendar("Asia/Novosibirsk")
    var day: Date { moment(2026, 11, 20, 9, in: calendar) }

    /// Момент дня D+k. Через календарь, а не через 86 400 с, как и сам расчёт.
    func at(_ k: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        let parts = DateComponents(day: k, hour: hour, minute: minute, second: second)
        guard let date = calendar.date(byAdding: parts, to: calendar.startOfDay(for: day)) else {
            preconditionFailure("Календарь не отсчитал дни")
        }
        return date
    }

    func interval(_ startDay: Int, _ startHour: Int, _ startMinute: Int = 0,
                  to endDay: Int, _ endHour: Int, _ endMinute: Int = 0, _ endSecond: Int = 0) -> DateInterval {
        DateInterval(start: at(startDay, startHour, startMinute), end: at(endDay, endHour, endMinute, endSecond))
    }
}

private typealias DayValue = (day: Int, value: Double)

private let rmssdBreathing = HRVChannel(metric: .rmssd, context: .breathing)
private let rmssdBackground = HRVChannel(metric: .rmssd, context: .background)
private let sdnnBreathing = HRVChannel(metric: .sdnn, context: .breathing)
private let sdnnBackground = HRVChannel(metric: .sdnn, context: .background)

/// Первые `count` значений набора N15 (дни −21, −20, …).
private func norm(_ count: Int = 15) -> [DayValue] {
    (0..<count).map { i in (day: -21 + i, value: i == 14 ? 4.0 : (i % 2 == 0 ? 4.25 : 3.75)) }
}

/// Текущее окно C(c): значение c на днях −6, −3, 0.
private func current(_ c: Double) -> [DayValue] {
    [(-6, c), (-3, c), (0, c)]
}

/// Набор P15 и текущее значение пульса на перечисленных днях.
private func pulse(_ bpm: Double? = nil, days: [Int] = [-3, -2, -1]) -> [DayValue] {
    let norm: [DayValue] = (0..<15).map { i in (day: -18 + i, value: i == 14 ? 60.0 : (i % 2 == 0 ? 62.0 : 58.0)) }
    guard let bpm else { return norm }
    return norm + days.map { (day: $0, value: bpm) }
}

private func dictionary(_ values: [DayValue]) -> [Int: Double] {
    Dictionary(uniqueKeysWithValues: values.map { ($0.day, $0.value) })
}

/// Удары накопленной суммой интервалов, как в RMSSDTests.swift (там помощник приватный).
private func beats(fromIntervalsMs intervals: [Double]) -> [Heartbeat] {
    var result = [Heartbeat(timeSinceSeriesStart: 0, precededByGap: false)]
    var time = 0.0
    for rr in intervals {
        time += rr / 1000
        result.append(Heartbeat(timeSinceSeriesStart: time, precededByGap: false))
    }
    return result
}

private func show<T>(_ value: T?) -> String {
    value.map { "\($0)" } ?? "nil"
}

private func show(_ channel: HRVChannel?) -> String {
    channel.map { "\($0.metric.rawValue)/\($0.context.rawValue)" } ?? "nil"
}

private func show(_ status: ReadinessStatus) -> String {
    switch status {
    case .zone(.green): "зелёная"
    case .zone(.yellow): "жёлтая"
    case .zone(.red): "красная"
    case .insufficientData: "мало данных"
    }
}

/// Проверки одного прогона: точные сравнения с печатью «получено / ожидалось»
/// и сбор всех причин, которые встретились (для проверки текстов в 5.15).
private final class Probe {
    let t: TestRunner
    let scene = Scene()
    private(set) var seenReasons: [ReadinessReason] = []

    init(_ t: TestRunner) {
        self.t = t
    }

    func equal<T: Equatable>(_ actual: T?, _ expected: T?, _ description: String) {
        t.check(actual == expected, "\(description): получено \(show(actual)), ожидалось \(show(expected))")
    }

    func hrv(_ channel: HRVChannel, _ values: [DayValue], hour: Int = 9) -> [HRVReading] {
        values.map { HRVReading(date: scene.at($0.day, hour), channel: channel, lnValue: $0.value) }
    }

    /// Час по умолчанию 9, но расчёт пульса от времени суток зависеть не должен (5.11 это проверяет).
    func rhr(_ values: [DayValue], hour: Int = 9) -> [RestingHeartRateReading] {
        values.map { RestingHeartRateReading(date: scene.at($0.day, hour), bpm: $0.value) }
    }

    func assess(hrv: [HRVReading] = [], rhr: [RestingHeartRateReading] = [], sleep: [DateInterval] = [],
                parameters: ReadinessParameters = .standard) -> ReadinessResult {
        let result = ReadinessCalculator.assess(day: scene.day, hrv: hrv, restingHeartRate: rhr,
                                                asleepIntervals: sleep, calendar: scene.calendar,
                                                parameters: parameters)
        seenReasons += result.reasons
        return result
    }

    /// Зона, множитель и весь список причин одной строкой.
    func outcome(_ result: ReadinessResult, _ status: ReadinessStatus, multiplier: Double,
                 reasons: [ReadinessReason], _ description: String) {
        t.check(result.status == status && result.loadMultiplier == multiplier,
                "\(description): получено \(show(result.status)), множитель \(result.loadMultiplier); "
                    + "ожидалось \(show(status)), множитель \(multiplier)")
        t.check(result.reasons == reasons,
                "\(description), причины: получено \(result.reasons), ожидалось \(reasons)")
    }
}

// MARK: - Точка входа

func runReadinessTests(_ t: TestRunner) {
    let p = Probe(t)
    testIntervalUnion(p)
    testNights(p)
    testMainSleep(p)
    testCalendarDays(p)
    testDailyValues(p)
    testWindows(p)
    testBaselineStatuses(p)
    testZoneBoundaries(p)
    testWindowTraps(p)
    testChannels(p)
    testReadingsFromReports(p)
    testRestingHeartRate(p)
    testSleep(p)
    testCombination(p)
    testEdgeCases(p)
    testParameters(p)
    testCustomParameters(p)
    testTexts(p)
    printFalseAlarmRates(p)
}

// MARK: - 5.1 Объединение интервалов

private func testIntervalUnion(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.1: объединение интервалов сна")
    t.info("Три интервала ночи: [23:00; 02:00], [02:30; 06:30] и [01:00; 03:00] из другого источника.")
    t.info("Объединение одно: [23:00; 06:30] = 7,5 ч = 27 000 с. Простая сумма дала бы 3 + 4 + 2 = 9 ч = 32 400 с.")
    let overlapping = [s.interval(-1, 23, to: 0, 2), s.interval(0, 2, 30, to: 0, 6, 30), s.interval(0, 1, to: 0, 3)]
    let whole = [s.interval(-1, 23, to: 0, 6, 30)]
    p.equal(IntervalUnion.merge(overlapping), whole, "пересечение из двух источников сливается в один интервал")
    p.equal(IntervalUnion.totalDuration(overlapping), 27_000, "длительность объединения, с")
    p.equal(IntervalUnion.merge(Array(overlapping.reversed())), whole, "тот же ввод в обратном порядке")
    p.equal(IntervalUnion.totalDuration(Array(overlapping.reversed())), 27_000, "длительность в обратном порядке, с")

    let apart = [s.interval(0, 0, to: 0, 1), s.interval(0, 2, to: 0, 3)]
    p.equal(IntervalUnion.merge(apart), apart, "[00:00; 01:00] и [02:00; 03:00]: два интервала, промежуток не заполняется")
    p.equal(IntervalUnion.totalDuration(apart), 7200, "длительность с промежутком, с")

    let touching = [s.interval(0, 0, to: 0, 1), s.interval(0, 1, to: 0, 2)]
    p.equal(IntervalUnion.merge(touching), [s.interval(0, 0, to: 0, 2)], "касание [00:00; 01:00] и [01:00; 02:00]: один интервал")
    p.equal(IntervalUnion.totalDuration(touching), 7200, "длительность при касании, с")

    let nested = [s.interval(0, 0, to: 0, 5), s.interval(0, 1, to: 0, 2)]
    p.equal(IntervalUnion.merge(nested), [s.interval(0, 0, to: 0, 5)], "вложение [01:00; 02:00] в [00:00; 05:00]: один интервал")
    p.equal(IntervalUnion.totalDuration(nested), 18_000, "длительность при вложении, с")

    p.equal(IntervalUnion.merge([]), [], "пустой ввод: пустой массив")
    p.equal(IntervalUnion.totalDuration([]), 0, "пустой ввод: длительность, с")
    let single = [s.interval(0, 1, to: 0, 4)]
    p.equal(IntervalUnion.merge(single), single, "один интервал остаётся собой")
    let empty = [s.interval(0, 3, to: 0, 3)]
    p.equal(IntervalUnion.merge(empty), [], "интервал нулевой длины [03:00; 03:00] отбрасывается")
    p.equal(IntervalUnion.totalDuration(empty), 0, "нулевой интервал: длительность, с")
}

// MARK: - 5.2 Ночь

private func testNights(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.2: к какой ночи относится интервал сна")
    t.info("Ночь на день D: интервал начался в [D−1 12:00; D 12:00). Четыре интервала по 1 ч на границах.")
    let hours = [s.interval(-1, 11, 59, to: -1, 12, 59),   // ночь −1
                 s.interval(-1, 12, to: -1, 13),           // ночь 0
                 s.interval(0, 11, 59, to: 0, 12, 59),     // ночь 0
                 s.interval(0, 12, to: 0, 13)]             // ночь +1
    let starts = hours.map { ReadinessDays.nightOffset(ofSleepStart: $0.start, from: s.day, calendar: s.calendar) }
    p.equal(starts, [-1, 0, 0, 1], "номера ночей для начал 19.11 11:59, 19.11 12:00, 20.11 11:59, 20.11 12:00")
    p.equal(ReadinessDays.asleepSeconds(night: 0, intervals: hours, day: s.day, calendar: s.calendar), 7200,
            "ночь 0: два интервала по часу, с")
    p.equal(ReadinessDays.asleepSeconds(night: -1, intervals: hours, day: s.day, calendar: s.calendar), 3600,
            "ночь −1: один интервал, с")
    p.equal(ReadinessDays.asleepSeconds(night: 0, intervals: [s.interval(0, 3, to: 0, 3)], day: s.day, calendar: s.calendar),
            nil, "только нулевой интервал [03:00; 03:00]: данных нет (nil, а не 0)")
    p.equal(ReadinessDays.asleepSeconds(night: 0, intervals: [], day: s.day, calendar: s.calendar), nil,
            "пустой ввод: nil")

    // Объединение проверено у IntervalUnion (5.1), но длительность ночи считает asleepSeconds:
    // если она сложит длительности сама, 5.1 этого не увидит. Поэтому те же три интервала идут сюда.
    t.info("Три пересекающихся интервала из 5.1, все начались в ночь 0: объединение 27 000 с, сумма была бы 32 400 с.")
    let overlapping = [s.interval(-1, 23, to: 0, 2), s.interval(0, 2, 30, to: 0, 6, 30), s.interval(0, 1, to: 0, 3)]
    p.equal(ReadinessDays.asleepSeconds(night: 0, intervals: overlapping, day: s.day, calendar: s.calendar), 27_000,
            "ночь 0 из пересекающихся интервалов: длительность объединения, с")
    p.equal(ReadinessDays.asleepSeconds(night: 0, intervals: Array(overlapping.reversed()), day: s.day, calendar: s.calendar),
            27_000, "те же интервалы в обратном порядке, с")
}

/// Ночь отдельно от дневного сна, неполная запись это «нет данных».
private func testMainSleep(_ p: Probe) {
    let s = p.scene
    p.t.section("Готовность: дневной сон и неполная ночь")
    func night(_ intervals: [DateInterval], _ number: Int = 0) -> TimeInterval? {
        ReadinessDays.nightSleepSeconds(night: number, intervals: intervals, day: s.day, calendar: s.calendar)
    }
    let short = s.interval(0, 1, to: 0, 6, 30)   // 5,5 ч
    let nap = s.interval(-1, 14, to: -1, 16)     // 2 ч, по правилу 12:00 относится к той же ночи
    p.equal(night([nap, short]), 19_800, "ночь 5 ч 30 мин и 2 ч днём накануне: дневной сон не прибавлен, с")
    p.equal(night([short, s.interval(0, 11, to: 0, 11, 50)]), 19_800, "сон в 11:00 после ночи: не прибавлен, с")
    // Проснулся в 02:00, уснул в 05:00: перерыв ровно 3 ч это ещё одна ночь, на минуту больше уже две.
    let first = s.interval(-1, 22, to: 0, 2)     // 4 ч
    p.equal(night([first, s.interval(0, 5, to: 0, 8)]), 25_200, "перерыв ровно 3 ч: одна ночь 4 + 3 ч, с")
    p.equal(night([first, s.interval(0, 5, 1, to: 0, 8, 1)]), 14_400, "перерыв 3 ч 1 мин: берётся длинный блок 4 ч, с")
    p.equal(night([s.interval(0, 1, to: 0, 4)]), 10_800, "запись ровно 3 ч: ночь есть, с")
    p.equal(night([s.interval(0, 1, to: 0, 3, 59)]), nil, "запись 2 ч 59 мин: неполная, данных нет")
    p.equal(night([nap]), nil, "только дневной сон: ночи нет")
    p.equal(night([]), nil, "ничего: ночи нет")

    // Расчёт целиком: сумма 7 ч 30 мин скрыла бы недосып, а снятые часы выглядели бы недосыпом.
    func assess(_ intervals: [DateInterval]) -> SleepFactor {
        ReadinessCalculator.assess(day: s.day, hrv: [], restingHeartRate: [], asleepIntervals: intervals,
                                   calendar: s.calendar).sleep
    }
    p.equal(assess([nap, short]).sufficiency, .deprived, "индекс: 5,5 ч ночью и 2 ч днём это недосып")
    p.equal(assess([s.interval(-1, 23, to: 0, 1)]).sufficiency, .noData, "индекс: часы сели в 01:00, данных нет, а не недосып")
    let before = s.interval(-2, 23, to: -1, 1)
    p.equal(assess([before, short]).sufficiency, .deprived, "индекс: неполная прошлая ночь не делает недосып вторым подряд")
}

// MARK: - 5.3 Дни по календарю

private func testCalendarDays(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.3: дни по календарю, утро, часовой пояс")
    let berlin = makeCalendar("Europe/Berlin")
    t.info("Europe/Berlin, перевод часов 29.03.2026 (сутки 23 ч) и 25.10.2026 (сутки 25 ч).")
    let spring = moment(2026, 3, 28, 23, 30, in: berlin)
    let springDay = moment(2026, 3, 30, 10, in: berlin)
    let autumn = moment(2026, 10, 25, 0, 30, in: berlin)
    let autumnDay = moment(2026, 10, 26, 10, in: berlin)
    // Что дало бы деление секунд на сутки: печатаем, чтобы было видно, что проверка такое ловит.
    let naiveDays = { (date: Date, day: Date) in
        berlin.startOfDay(for: date).timeIntervalSince(berlin.startOfDay(for: day)) / 86_400
    }
    t.info("Секунды между началами дней / 86 400: весной \(fmt(naiveDays(spring, springDay))), осенью \(fmt(naiveDays(autumn, autumnDay))).")
    t.info("Отбросить дробную часть: −1 и −1; округлить вниз: −2 и −2. По календарю должно быть −2 и −1.")
    p.equal(ReadinessDays.dayOffset(of: spring, from: springDay, calendar: berlin), -2,
            "28.03 23:30 относительно 30.03 10:00")
    p.equal(ReadinessDays.dayOffset(of: autumn, from: autumnDay, calendar: berlin), -1,
            "25.10 00:30 относительно 26.10 10:00")
    p.equal(ReadinessDays.dayOffset(of: s.at(0, 23, 59), from: s.day, calendar: s.calendar), 0, "тот же день 23:59")
    p.equal(ReadinessDays.dayOffset(of: s.at(1, 0), from: s.day, calendar: s.calendar), 1, "завтра 00:00")

    p.equal(ReadinessDays.isMorning(s.at(0, 11, 59), calendar: s.calendar), true, "11:59 это утро")
    p.equal(ReadinessDays.isMorning(s.at(0, 12), calendar: s.calendar), false, "12:00 уже не утро")
    p.equal(ReadinessDays.isMorning(s.at(0, 0), calendar: s.calendar), true, "00:00 это утро")

    t.info("Один и тот же ввод в двух календарях: норма N15 и замеры дней −3, −2 в 02:00 UTC (09:00 в Новосибирске),")
    t.info("замер 20.11 в 06:00 UTC это 13:00 в Новосибирске: по UTC утро, по Новосибирску нет.")
    let utc = makeCalendar("UTC")
    let utcDay = moment(2026, 11, 20, 5, in: utc)
    var readings = (norm() + [(-3, 4.0), (-2, 4.0)]).map { item -> HRVReading in
        HRVReading(date: moment(2026, 11, 20 + item.day, 2, in: utc), channel: rmssdBackground, lnValue: item.value)
    }
    readings.append(HRVReading(date: moment(2026, 11, 20, 6, in: utc), channel: rmssdBackground, lnValue: 4.0))
    let inUTC = ReadinessCalculator.assess(day: utcDay, hrv: readings, restingHeartRate: [], asleepIntervals: [], calendar: utc)
    let inNovosibirsk = ReadinessCalculator.assess(day: utcDay, hrv: readings, restingHeartRate: [], asleepIntervals: [],
                                                   calendar: s.calendar)
    p.equal(inUTC.hrv.baseline?.currentDays, 3, "календарь UTC: утренних дней в текущем окне")
    p.equal(inUTC.hrv.baseline?.status, .ready, "календарь UTC: статус нормы")
    p.equal(inNovosibirsk.hrv.baseline?.currentDays, 2, "календарь Новосибирска: утренних дней в текущем окне")
    p.equal(inNovosibirsk.reasons.first, .hrvTooFewRecent(days: 2, required: 3), "календарь Новосибирска: причина")

    p.equal(ReadinessCalculator.historyStart(for: s.day, calendar: s.calendar), moment(2026, 10, 15, 0, in: s.calendar),
            "historyStart: D минус 36 дней, 15.10.2026 00:00 по Новосибирску")
    // Норма пульса 40 дней: окно нормы −43…−4 (1 + 3 + 40 − 1 = 43), это дальше, чем 36 дней вариабельности.
    var longPulseNorm = ReadinessParameters.standard
    longPulseNorm.restingHeartRateWindow.normDays = 40
    p.equal(longPulseNorm.restingHeartRateWindow.normRange, -43...(-4), "норма пульса 40 дней: окно нормы")
    p.equal(ReadinessCalculator.historyStart(for: s.day, calendar: s.calendar, parameters: longPulseNorm),
            moment(2026, 10, 8, 0, in: s.calendar),
            "historyStart при норме пульса 40 дней: D минус 43 дня, 08.10.2026 00:00 (самое дальнее из окон)")
}

// MARK: - 5.4 Дневные значения

private func testDailyValues(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.4: дневные значения, счёт дней, а не замеров")
    let twoMorning = [(date: s.at(0, 7), value: 3.5), (date: s.at(0, 9), value: 4.5)]
    p.equal(ReadinessDays.dailyMeans(twoMorning, from: s.day, calendar: s.calendar, morningOnly: true), [0: 4.0],
            "два утренних замера 3,5 и 4,5 за день 0 дают одно значение")
    let afternoon = [(date: s.at(0, 13), value: 4.0)]
    p.equal(ReadinessDays.dailyMeans(afternoon, from: s.day, calendar: s.calendar, morningOnly: true), [:],
            "замер в 13:00 при morningOnly: true не попадает")
    p.equal(ReadinessDays.dailyMeans(afternoon, from: s.day, calendar: s.calendar, morningOnly: false), [0: 4.0],
            "замер в 13:00 при morningOnly: false попадает")
    let withNaN = [(date: s.at(-1, 9), value: Double.nan), (date: s.at(-1, 10), value: 4.0),
                   (date: s.at(-2, 9), value: Double.infinity)]
    p.equal(ReadinessDays.dailyMeans(withNaN, from: s.day, calendar: s.calendar, morningOnly: true), [-1: 4.0],
            "NaN и бесконечность пропускаются, день −2 без годных замеров не появляется")

    t.info("N15 и четыре замера 4,0: по два в дни 0 и −1. Дней с замерами 2, хотя замеров 4.")
    let four = p.hrv(rmssdBackground, norm() + [(0, 4.0), (-1, 4.0)]) + p.hrv(rmssdBackground, [(0, 4.0), (-1, 4.0)], hour: 7)
    let result = p.assess(hrv: four)
    p.equal(result.hrv.baseline?.currentDays, 2, "дней в текущем окне")
    p.equal(result.reasons.first, .hrvTooFewRecent(days: 2, required: 3), "причина")
    p.equal(result.status, .insufficientData, "статус")
}

// MARK: - 5.5 Окна

private func testWindows(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.5: границы окон")
    let hrvWindow = ReadinessParameters.standard.hrvWindow
    p.equal(hrvWindow.currentRange, -6...0, "вариабельность: окно текущего значения")
    p.equal(hrvWindow.normRange, -36...(-7), "вариабельность: окно нормы")
    t.info("Ключи −37, −36, −7, −6, 0, 1: в норму входят −36 и −7, в текущее окно −6 и 0, остальные мимо.")
    let hrvEdges = RollingBaseline.compute(dailyValues: [-37: 1, -36: 1, -7: 1, -6: 1, 0: 1, 1: 1], window: hrvWindow)
    p.equal(hrvEdges.normDays, 2, "вариабельность: дней в норме")
    p.equal(hrvEdges.currentDays, 2, "вариабельность: дней в текущем окне")

    let rhrWindow = ReadinessParameters.standard.restingHeartRateWindow
    p.equal(rhrWindow.currentRange, -3...(-1), "пульс: окно текущего значения (без сегодняшнего дня)")
    p.equal(rhrWindow.normRange, -33...(-4), "пульс: окно нормы")
    t.info("Ключи −34, −33, −4, −3, −1, 0: в норму входят −33 и −4, в текущее окно −3 и −1.")
    let rhrEdges = RollingBaseline.compute(dailyValues: [-34: 1, -33: 1, -4: 1, -3: 1, -1: 1, 0: 1], window: rhrWindow)
    p.equal(rhrEdges.normDays, 2, "пульс: дней в норме")
    p.equal(rhrEdges.currentDays, 2, "пульс: дней в текущем окне")
}

// MARK: - 5.6 Норма и статусы

private func testBaselineStatuses(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.6: норма, отклонение и статусы")
    let window = ReadinessParameters.standard.hrvWindow
    t.info("N15: среднее 4,0; SD = √(0,875/14) = 0,25 (с делителем N было бы 0,2415). C(3,8125): z = −0,1875/0,25 = −0,75.")
    let ready = RollingBaseline.compute(dailyValues: dictionary(norm() + current(3.8125)), window: window)
    p.equal(ready.normDays, 15, "дней в норме")
    p.equal(ready.normMean, 4.0, "среднее нормы")
    p.equal(ready.normSD, 0.25, "SD нормы (делитель N − 1)")
    p.equal(ready.currentMean, 3.8125, "текущее значение")
    p.equal(ready.deviationSD, -0.75, "отклонение, SD")
    p.equal(ready.status, .ready, "статус")

    let thirteen = RollingBaseline.compute(dailyValues: dictionary(norm(13) + current(4.0)), window: window)
    p.equal(thirteen.status, .calibrating, "13 дней нормы при минимуме 14")
    p.equal(thirteen.normDays, 13, "дней в норме")
    p.equal(thirteen.deviationSD, nil, "отклонение при калибровке не заполнено")
    t.check(thirteen.normMean != nil && thirteen.normSD != nil && thirteen.currentMean == 4.0,
            "при калибровке остальные поля посчитаны: среднее \(show(thirteen.normMean)), SD \(show(thirteen.normSD)), текущее \(show(thirteen.currentMean))")

    let fourteen = RollingBaseline.compute(dailyValues: dictionary(norm(14) + current(4.0)), window: window)
    p.equal(fourteen.status, .ready, "14 дней нормы: готово")
    // Допуск 1e-12: 0,875/13 не представимо точно, корень из него тоже.
    t.checkClose(fourteen.normSD ?? .nan, (0.875 / 13).squareRoot(), tolerance: 1e-12, "SD 14 дней = √(0,875/13) = 0,259437")
    p.equal(fourteen.deviationSD, 0, "отклонение при C(4,0)")

    let fewRecent = RollingBaseline.compute(dailyValues: dictionary(norm() + [(-6, 4.0), (0, 4.0)]), window: window)
    p.equal(fewRecent.status, .tooFewRecent, "N15 и только 2 текущих дня")
    p.equal(fewRecent.currentDays, 2, "дней в текущем окне")
    p.equal(fewRecent.deviationSD, nil, "отклонение не заполнено")

    let both = RollingBaseline.compute(dailyValues: dictionary(norm(13) + [(-6, 4.0), (0, 4.0)]), window: window)
    p.equal(both.status, .calibrating, "13 дней нормы и 2 текущих: калибровка проверяется первой")

    let flatDays: [DayValue] = (0..<14).map { (day: -20 + $0, value: 4.1) }
    let flat = RollingBaseline.compute(dailyValues: dictionary(flatDays + current(4.0)), window: window)
    t.info("14 значений 4,1: среднее \(show(flat.normMean)), SD \(show(flat.normSD)). SD не ровно 0, поэтому нужен допуск 1e-9.")
    p.equal(flat.status, .flatNorm, "14 одинаковых значений 4,1: нет разброса")
    p.equal(flat.deviationSD, nil, "отклонение при плоской норме не заполнено")
    let exactFlat = RollingBaseline.compute(dailyValues: dictionary(flatDays.map { ($0.day, 4.0) } + current(4.0)), window: window)
    p.equal(exactFlat.normSD, 0, "14 значений 4,0: SD ровно 0")
    p.equal(exactFlat.status, .flatNorm, "14 значений 4,0: нет разброса")

    // Обратная сторона допуска: малый, но настоящий разброс плоской нормой считаться не должен.
    // 14 дней 4,0 ± 1e-6 по очереди: сумма квадратов 14e-12, SD = 1e-6 · √(14/13) = 1,0377e-6,
    // это на три порядка больше допуска 1e-9. Допуски сравнения: числа 4,0 ± 1e-6 хранятся с ошибкой
    // до 4,4e-16 (половина шага double около 4), у SD это доля 4e-10 от величины, берём 1e-12;
    // у z = (4,0 − среднее) / SD ошибка среднего 1e-15 делится на 1e-6, выходит до 1e-9, берём 1e-6.
    let tinyDays: [DayValue] = (0..<14).map { (day: -20 + $0, value: $0 % 2 == 0 ? 4.0 + 1e-6 : 4.0 - 1e-6) }
    let tiny = RollingBaseline.compute(dailyValues: dictionary(tinyDays + current(4.0)), window: window)
    t.info("14 значений 4,0 ± 1e-6 по очереди: SD \(show(tiny.normSD)), z \(show(tiny.deviationSD)).")
    p.equal(tiny.status, .ready, "малый настоящий разброс (SD около 1e-6): норма готова, а не плоская")
    t.checkClose(tiny.normSD ?? .nan, 1e-6 * (14.0 / 13).squareRoot(), tolerance: 1e-12, "малый разброс: SD = 1e-6 · √(14/13)")
    t.checkClose(tiny.deviationSD ?? .nan, 0, tolerance: 1e-6, "малый разброс: отклонение при C(4,0)")

    var withNaN = dictionary(norm() + current(3.8125))
    withNaN[-30] = .nan
    withNaN[-29] = .infinity
    let skipped = RollingBaseline.compute(dailyValues: withNaN, window: window)
    p.equal(skipped.normDays, 15, "NaN и бесконечность на днях нормы не считаются днями")
    p.equal(skipped.deviationSD, -0.75, "отклонение с нечисловыми днями не изменилось")

    let nothing = RollingBaseline.compute(dailyValues: [:], window: window)
    t.check(nothing.status == .calibrating && nothing.normMean == nil && nothing.normSD == nil && nothing.currentMean == nil,
            "пустой словарь: калибровка, средние и SD nil (получено \(nothing.status.rawValue), \(show(nothing.normMean)), \(show(nothing.normSD)), \(show(nothing.currentMean)))")
    let one = RollingBaseline.compute(dailyValues: [-10: 4.0], window: window)
    t.check(one.normMean == 4.0 && one.normSD == nil,
            "один день нормы: среднее есть, SD nil (получено \(show(one.normMean)), \(show(one.normSD)))")
}

// MARK: - 5.7 Зоны на границах

private func testZoneBoundaries(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.7: зоны ровно на границах (rmssd/background, N15 + C(c))")
    t.info("Ровно −0,5 SD ещё зелёная, ровно −1 SD ещё жёлтая, выше нормы не штрафуется.")
    let rows: [(c: Double, z: Double, zone: ReadinessZone, multiplier: Double, reason: ReadinessReason)] = [
        (4.1875, 0.75, .green, 1.0, .hrvAboveNorm(deviationSD: 0.75)),
        (4.125, 0.5, .green, 1.0, .hrvWithinNorm(deviationSD: 0.5)),
        (4.0, 0, .green, 1.0, .hrvWithinNorm(deviationSD: 0)),
        (3.875, -0.5, .green, 1.0, .hrvWithinNorm(deviationSD: -0.5)),
        (3.8125, -0.75, .yellow, 0.75, .hrvBelowNorm(deviationSD: -0.75)),
        (3.75, -1.0, .yellow, 0.75, .hrvBelowNorm(deviationSD: -1.0)),
        (3.6875, -1.25, .red, 0.5, .hrvFarBelowNorm(deviationSD: -1.25)),
    ]
    for row in rows {
        let result = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(row.c)))
        p.equal(result.hrv.baseline?.deviationSD, row.z, "c = \(row.c): отклонение, SD")
        p.equal(result.hrv.zone, row.zone, "c = \(row.c): зона по вариабельности")
        p.outcome(result, .zone(row.zone), multiplier: row.multiplier,
                  reasons: [row.reason, .restingHRNotEnoughData, .sleepNoData], "c = \(row.c), z = \(row.z)")
        if row.c == 4.0 {
            p.equal(result.day, s.at(0, 0), "result.day это начало дня D")
            p.equal(result.hrv.channel, rmssdBackground, "канал")
        }
    }
}

// MARK: - 5.8 Ловушки окон

private func testWindowTraps(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.8: замеры вне окон и не утром не влияют")
    t.info("К N15 + C(3,8125) добавлены замеры 10,0: день −37 (старше нормы), день +1 (будущее), день 0 в 13:00 (не утро).")
    t.info("Любой из них, попав в расчёт, сдвинул бы среднее больше чем на 0,3 и сменил зону.")
    let base = p.hrv(rmssdBackground, norm() + current(3.8125))
    let traps = p.hrv(rmssdBackground, [(-37, 10.0), (1, 10.0)]) + p.hrv(rmssdBackground, [(0, 10.0)], hour: 13)
    let result = p.assess(hrv: base + traps)
    p.equal(result.hrv.baseline?.normDays, 15, "дней в норме")
    p.equal(result.hrv.baseline?.currentDays, 3, "дней в текущем окне")
    p.equal(result.hrv.baseline?.normMean, 4.0, "среднее нормы")
    p.equal(result.hrv.baseline?.deviationSD, -0.75, "отклонение, SD")
    p.equal(result.status, .zone(.yellow), "зона")
    t.check(result == p.assess(hrv: base), "результат целиком равен результату без ловушек")
}

// MARK: - 5.9 Каналы

private func testChannels(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.9: каналы вариабельности не смешиваются")
    let partial: [DayValue] = (0..<10).map { (day: -16 + $0, value: 3.0) }

    t.info("(a) rmssd/background: 10 дней нормы по 3,0 без текущих; sdnn/background: N15 + C(3,8125).")
    let a = p.assess(hrv: p.hrv(rmssdBackground, partial) + p.hrv(sdnnBackground, norm() + current(3.8125)))
    p.equal(show(a.hrv.channel), "sdnn/background", "(a) выбран первый готовый канал")
    p.equal(a.hrv.baseline?.normMean, 4.0, "(a) среднее нормы только по своему каналу")
    p.equal(a.hrv.baseline?.normSD, 0.25, "(a) SD нормы только по своему каналу")
    p.outcome(a, .zone(.yellow), multiplier: 0.75,
              reasons: [.hrvBelowNorm(deviationSD: -0.75), .hrvFallbackSDNN, .restingHRNotEnoughData, .sleepNoData],
              "(a) зона по запасному SDNN")

    let b = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)) + p.hrv(sdnnBackground, norm() + current(3.6875)))
    p.equal(show(b.hrv.channel), "rmssd/background", "(b) оба готовы: свой RMSSD раньше SDNN")
    p.outcome(b, .zone(.green), multiplier: 1.0,
              reasons: [.hrvWithinNorm(deviationSD: 0), .restingHRNotEnoughData, .sleepNoData], "(b) без причины про SDNN")

    let c = p.assess(hrv: p.hrv(rmssdBreathing, norm() + current(3.6875)) + p.hrv(rmssdBackground, norm() + current(4.0)))
    p.equal(show(c.hrv.channel), "rmssd/breathing", "(c) «Дыхание» раньше фоновых серий")
    p.equal(c.status, .zone(.red), "(c) зона")

    let d = p.assess(hrv: p.hrv(rmssdBreathing, [(-10, 3.0)]) + p.hrv(rmssdBackground, partial))
    p.equal(show(d.hrv.channel), "rmssd/background", "(d) готовых нет: канал с наибольшим числом дней в норме")
    p.equal(d.hrv.zone, nil, "(d) зоны по вариабельности нет")
    p.outcome(d, .insufficientData, multiplier: 1.0,
              reasons: [.hrvCalibrating(days: 10, required: 14), .restingHRNotEnoughData, .sleepNoData], "(d) мало данных")

    let e = p.assess(hrv: p.hrv(rmssdBackground, partial) + p.hrv(rmssdBreathing, partial))
    p.equal(show(e.hrv.channel), "rmssd/breathing", "(e) поровну дней: раньше по порядку")
    p.equal(e.reasons.first, .hrvCalibrating(days: 10, required: 14), "(e) причина")

    t.info("(g) только C(4,0) без нормы: замеры есть, поэтому это «норма набирается, дней 0», а не «замеров нет».")
    let g = p.assess(hrv: p.hrv(rmssdBackground, current(4.0)))
    p.equal(show(g.hrv.channel), "rmssd/background", "(g) канал только с текущими днями выбран для причины")
    t.check(g.hrv.baseline?.normDays == 0 && g.hrv.baseline?.currentDays == 3,
            "(g) дней в норме \(show(g.hrv.baseline?.normDays)), в текущем окне \(show(g.hrv.baseline?.currentDays)); ожидалось 0 и 3")
    p.outcome(g, .insufficientData, multiplier: 1.0,
              reasons: [.hrvCalibrating(days: 0, required: 14), .restingHRNotEnoughData, .sleepNoData], "(g) мало данных")

    t.info("(h) только sdnn/background, 10 дней нормы: зоны нет, но пометка про SDNN остаётся (причин четыре).")
    t.info("Так пользователь видит, что норма набирается по запасному показателю, а не по своему RMSSD.")
    let h = p.assess(hrv: p.hrv(sdnnBackground, partial))
    p.equal(show(h.hrv.channel), "sdnn/background", "(h) канал для причины")
    p.outcome(h, .insufficientData, multiplier: 1.0,
              reasons: [.hrvCalibrating(days: 10, required: 14), .hrvFallbackSDNN, .restingHRNotEnoughData, .sleepNoData],
              "(h) мало данных по SDNN")

    // Пара, где спорят два принципа: «свой RMSSD раньше SDNN» и «Дыхание раньше фона».
    // По постановке побеждает первый: фоновый RMSSD раньше SDNN из «Дыхания».
    t.info("(i) rmssd/background: N15 + C(4,0); sdnn/breathing: N15 + C(3,6875). Оба готовы, зоны разные (зелёная и красная).")
    let i = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)) + p.hrv(sdnnBreathing, norm() + current(3.6875)))
    p.equal(show(i.hrv.channel), "rmssd/background", "(i) фоновый RMSSD раньше SDNN из «Дыхания»")
    p.outcome(i, .zone(.green), multiplier: 1.0,
              reasons: [.hrvWithinNorm(deviationSD: 0), .restingHRNotEnoughData, .sleepNoData], "(i) зона по своему RMSSD")

    t.info("(j) sdnn/breathing: N15 + C(3,6875); sdnn/background: N15 + C(4,0). Среди SDNN «Дыхание» раньше фона.")
    let j = p.assess(hrv: p.hrv(sdnnBreathing, norm() + current(3.6875)) + p.hrv(sdnnBackground, norm() + current(4.0)))
    p.equal(show(j.hrv.channel), "sdnn/breathing", "(j) SDNN «Дыхание» раньше SDNN фона")
    p.outcome(j, .zone(.red), multiplier: 0.5,
              reasons: [.hrvFarBelowNorm(deviationSD: -1.25), .hrvFallbackSDNN, .restingHRNotEnoughData, .sleepNoData],
              "(j) зона по SDNN «Дыхания»")

    let priority = ReadinessParameters.standard.channelPriority
    t.check(priority == [rmssdBreathing, rmssdBackground, sdnnBreathing, sdnnBackground],
            "порядок каналов по умолчанию: получено \(priority.map { show($0) }), "
                + "ожидалось rmssd/breathing, rmssd/background, sdnn/breathing, sdnn/background")

    var onlySDNN = ReadinessParameters.standard
    onlySDNN.channelPriority = [sdnnBackground]
    let f = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)) + p.hrv(sdnnBackground, norm() + current(3.6875)),
                     parameters: onlySDNN)
    p.equal(show(f.hrv.channel), "sdnn/background", "(f) канал вне channelPriority не используется")
    p.outcome(f, .zone(.red), multiplier: 0.5,
              reasons: [.hrvFarBelowNorm(deviationSD: -1.25), .hrvFallbackSDNN, .restingHRNotEnoughData, .sleepNoData],
              "(f) зона по SDNN")
}

// MARK: - 5.10 Замеры из отчётов

private func testReadingsFromReports(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.10: замеры из отчёта RMSSD и из SDNN")
    let sdnn = HRVReading.sdnn(milliseconds: 50, date: s.at(0, 9), context: .background)
    p.equal(sdnn?.channel, sdnnBackground, "SDNN 50 мс: канал")
    // Допуск 1e-12: значение проходит через логарифм.
    t.checkClose(sdnn?.lnValue ?? .nan, 3.912023005428146, tolerance: 1e-12, "SDNN 50 мс: lnValue = ln 50")
    for bad in [0.0, -1.0, .nan, .infinity] {
        p.equal(HRVReading.sdnn(milliseconds: bad, date: s.at(0, 9), context: .background), nil, "SDNN \(bad) мс: замера нет")
    }

    let seriesA = (1...60).map { $0 % 2 == 1 ? 1000.0 : 1040.0 }
    let report = RMSSDCalculator.analyze(beats(fromIntervalsMs: seriesA))
    let reading = HRVReading.rmssd(report, date: s.at(0, 7), context: .breathing)
    p.equal(report.isReliable, true, "ряд A (60 интервалов 1000/1040 мс): отчёт надёжен")
    p.equal(reading?.channel, rmssdBreathing, "ряд A: канал")
    p.equal(reading?.date, s.at(0, 7), "ряд A: дата замера")
    p.equal(reading?.lnValue, report.lnRMSSD, "ряд A: lnValue взят из отчёта")
    t.checkClose(reading?.lnValue ?? .nan, 3.6888794541139363, tolerance: 1e-12, "ряд A: lnValue = ln 40")

    let short = RMSSDCalculator.analyze(beats(fromIntervalsMs: [1000, 1020, 990, 1010, 1000]))
    t.info("Ряд из 5 интервалов: разностей \(short.differenceCount), lnRMSSD \(show(short.lnRMSSD)), надёжен: \(short.isReliable).")
    t.check(short.lnRMSSD != nil && !short.isReliable, "короткий ряд: показатель посчитан, но отчёт ненадёжен")
    p.equal(HRVReading.rmssd(short, date: s.at(0, 7), context: .breathing), nil, "ненадёжный отчёт замера не даёт")
}

// MARK: - 5.11 Пульс покоя

private func testRestingHeartRate(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.11: пульс покоя (вариабельность N15 + C(4,0), зелёная)")
    let hrv = p.hrv(rmssdBackground, norm() + current(4.0))
    let within = ReadinessReason.hrvWithinNorm(deviationSD: 0)

    t.info("P15: среднее 60, SD 2. Текущие 62 на днях −3…−1: z = 1,0 ровно, это ещё не «повышен» (строго больше).")
    let atBoundary = p.assess(hrv: hrv, rhr: p.rhr(pulse(62)))
    p.equal(atBoundary.restingHeartRate.baseline.normMean, 60, "среднее нормы, уд/мин")
    p.equal(atBoundary.restingHeartRate.baseline.normSD, 2, "SD нормы, уд/мин")
    p.equal(atBoundary.restingHeartRate.baseline.deviationSD, 1.0, "отклонение, SD")
    p.equal(atBoundary.restingHeartRate.isElevated, false, "z = 1,0: не повышен")
    p.outcome(atBoundary, .zone(.green), multiplier: 1.0,
              reasons: [within, .restingHRNormal(bpm: 62, normBpm: 60), .sleepNoData], "z = 1,0")

    t.info("Ловушки: 90 уд/мин сегодня (день 0) и 120 на дне −34. Сегодня в окне дало бы 69 или 71,3; 120 в норме дало бы 63,75.")
    let trapped = p.assess(hrv: hrv, rhr: p.rhr(pulse(62) + [(0, 90.0), (-34, 120.0)]))
    t.check(trapped == atBoundary, "с ловушками результат тот же: текущее \(show(trapped.restingHeartRate.baseline.currentMean)), норма \(show(trapped.restingHeartRate.baseline.normMean)); ожидалось 62 и 60")

    let elevated = p.assess(hrv: hrv, rhr: p.rhr(pulse(63)))
    p.equal(elevated.restingHeartRate.baseline.deviationSD, 1.5, "63 уд/мин: отклонение, SD")
    p.equal(elevated.restingHeartRate.isElevated, true, "63 уд/мин: повышен")
    p.equal(elevated.restingHeartRate.lowersZone, true, "63 уд/мин: опускает зону")
    p.outcome(elevated, .zone(.yellow), multiplier: 0.75,
              reasons: [within, .restingHRElevated(bpm: 63, normBpm: 60, deviationSD: 1.5), .sleepNoData], "63 уд/мин")

    t.info("Пульс ниже нормы: 56 на днях −3…−1, z = (56 − 60) / 2 = −2,0 ровно. Низкий пульс ничего не меняет (п. 3.5).")
    let below = p.assess(hrv: hrv, rhr: p.rhr(pulse(56)))
    p.equal(below.restingHeartRate.baseline.deviationSD, -2.0, "56 уд/мин: отклонение, SD")
    p.equal(below.restingHeartRate.isElevated, false, "56 уд/мин: не повышен (сравнение по z, а не по |z|)")
    p.equal(below.restingHeartRate.lowersZone, false, "56 уд/мин: зону не опускает")
    p.outcome(below, .zone(.green), multiplier: 1.0,
              reasons: [within, .restingHRNormal(bpm: 56, normBpm: 60), .sleepNoData], "56 уд/мин")

    t.info("Время суток: норма P15 записана в 23:00, текущие 63 в 18:00. Пульс покоя берётся за любое время дня,")
    t.info("поэтому ответ тот же, что утром: z = 1,5, повышен, жёлтая. Отбор «только утро» выбросил бы все образцы.")
    let evening = p.assess(hrv: hrv, rhr: p.rhr(pulse(), hour: 23) + p.rhr([(-3, 63.0), (-2, 63.0), (-1, 63.0)], hour: 18))
    t.check(evening.restingHeartRate.baseline.normDays == 15 && evening.restingHeartRate.baseline.currentDays == 3,
            "вечерние образцы: дней в норме \(evening.restingHeartRate.baseline.normDays), в текущем окне \(evening.restingHeartRate.baseline.currentDays); ожидалось 15 и 3")
    p.equal(evening.restingHeartRate.baseline.deviationSD, 1.5, "вечерние образцы: отклонение, SD")
    p.equal(evening.restingHeartRate.isElevated, true, "вечерние образцы: повышен")
    p.outcome(evening, .zone(.yellow), multiplier: 0.75,
              reasons: [within, .restingHRElevated(bpm: 63, normBpm: 60, deviationSD: 1.5), .sleepNoData], "вечерние образцы")
    t.check(evening == elevated, "результат с вечерними образцами целиком равен результату с утренними")

    let oneDay = p.assess(hrv: hrv, rhr: p.rhr(pulse(63, days: [-1])))
    p.equal(oneDay.restingHeartRate.baseline.status, .tooFewRecent, "63 только на дне −1: мало текущих дней")
    p.equal(oneDay.restingHeartRate.isElevated, false, "один день: не повышен")
    p.outcome(oneDay, .zone(.green), multiplier: 1.0, reasons: [within, .restingHRNotEnoughData, .sleepNoData], "один день")

    t.info("Минимум дней нормы пульса (14). 13 дней (62; 58 по очереди, дни −18…−6) и 63 на днях −3…−1: норма набирается.")
    t.info("14 дней (дни −18…−5, по 7 раз 62 и 58): среднее 60, SD = √(56/13) = 2,075, z = 3 / 2,075 = 1,45, повышен.")
    let recent: [DayValue] = [(-3, 63.0), (-2, 63.0), (-1, 63.0)]
    let pulseNorm = { (count: Int) -> [DayValue] in (0..<count).map { (day: -18 + $0, value: $0 % 2 == 0 ? 62.0 : 58.0) } }
    let thirteen = p.assess(hrv: hrv, rhr: p.rhr(pulseNorm(13) + recent))
    p.equal(thirteen.restingHeartRate.baseline.normDays, 13, "13 дней нормы пульса: дней в норме")
    p.equal(thirteen.restingHeartRate.baseline.status, .calibrating, "13 дней нормы пульса: статус")
    p.equal(thirteen.restingHeartRate.isElevated, false, "13 дней нормы пульса: не повышен")
    p.outcome(thirteen, .zone(.green), multiplier: 1.0, reasons: [within, .restingHRNotEnoughData, .sleepNoData],
              "13 дней нормы пульса")
    let fourteen = p.assess(hrv: hrv, rhr: p.rhr(pulseNorm(14) + recent))
    p.equal(fourteen.restingHeartRate.baseline.normDays, 14, "14 дней нормы пульса: дней в норме")
    p.equal(fourteen.restingHeartRate.baseline.status, .ready, "14 дней нормы пульса: статус")
    // Допуск 1e-12: корень из 56/13 не представим точно.
    t.checkClose(fourteen.restingHeartRate.baseline.deviationSD ?? .nan, 3 / (56.0 / 13).squareRoot(), tolerance: 1e-12,
                 "14 дней нормы пульса: отклонение = 3 / √(56/13) = 1,4454 SD")
    p.equal(fourteen.restingHeartRate.isElevated, true, "14 дней нормы пульса: повышен")
    p.equal(fourteen.status, .zone(.yellow), "14 дней нормы пульса: зона")

    let junk = p.assess(hrv: hrv, rhr: p.rhr(pulse(63, days: [-1]) + [(-3, .nan), (-2, 0.0)]))
    p.equal(junk.restingHeartRate.baseline.currentDays, 1, "NaN и 0 уд/мин на днях −3, −2 пропущены: текущих дней")
    p.equal(junk.restingHeartRate.baseline.status, .tooFewRecent, "NaN и 0: статус")

    t.info("Отрицательный пульс: 63 на днях −3 и −1, −5 на дне −2. Если бы −5 взяли, дней стало бы 3, среднее 40,3.")
    let negative = p.assess(hrv: hrv, rhr: p.rhr(pulse(63, days: [-3, -1]) + [(-2, -5.0)]))
    p.equal(negative.restingHeartRate.baseline.currentDays, 2, "−5 уд/мин пропущен: текущих дней")
    p.equal(negative.restingHeartRate.baseline.currentMean, 63, "−5 уд/мин пропущен: текущее значение")
    p.equal(negative.restingHeartRate.isElevated, true, "−5 уд/мин пропущен: по двум дням 63 пульс повышен")

    let twice = p.assess(hrv: hrv, rhr: p.rhr(pulse(62) + [(-1, 64.0), (-2, 60.0), (-3, 62.0)]))
    p.equal(twice.restingHeartRate.baseline.currentMean, 62, "два значения за день усредняются: дни 63, 61, 62 дают 62")
    p.equal(twice.restingHeartRate.baseline.currentDays, 3, "два значения за день это один день")

    // Известное ограничение (не желаемое поведение): Apple пишет пульс покоя целыми уд/мин, и у человека
    // с ровным пульсом SD нормы меньше 1 уд/мин. Проверка закрепляет, что код сейчас делает, и даёт
    // числа для docs/defense/readiness.md. Если появится нижняя граница SD, ожидания здесь изменятся.
    t.info("Ограничение: ровный пульс целыми числами. Норма 20 дней (−23…−4): 58, каждый пятый день 59 (16 раз 58, 4 раза 59).")
    t.info("Среднее 58,2; сумма квадратов 16 · 0,04 + 4 · 0,64 = 3,2; SD = √(3,2 / 19) = 0,41. Текущие три дня 59: z = 0,8 / 0,41 = 1,95.")
    let steadyNorm: [DayValue] = (0..<20).map { (day: -23 + $0, value: $0 % 5 == 4 ? 59.0 : 58.0) }
    let steady = p.assess(hrv: hrv, rhr: p.rhr(steadyNorm + [(-3, 59.0), (-2, 59.0), (-1, 59.0)]))
    // Допуск 1e-12: 58,2 и корень из 3,2/19 не представимы точно.
    t.checkClose(steady.restingHeartRate.baseline.normSD ?? .nan, (3.2 / 19).squareRoot(), tolerance: 1e-12,
                 "ровный пульс: SD нормы = √(3,2/19) = 0,4104 уд/мин")
    t.checkClose(steady.restingHeartRate.baseline.deviationSD ?? .nan, 0.8 / (3.2 / 19).squareRoot(), tolerance: 1e-12,
                 "ровный пульс: отклонение = 0,8 / 0,4104 = 1,9494 SD")
    p.equal(steady.restingHeartRate.isElevated, true, "ровный пульс: рост на 1 уд/мин уже «повышен»")
    t.check(steady.status == .zone(.yellow) && steady.loadMultiplier == 0.75,
            "ровный пульс: получено \(show(steady.status)), множитель \(steady.loadMultiplier); ожидалось жёлтая, 0.75 (ограничение)")
    t.info("Текст для пользователя: «\(steady.reasons[1].text)».")

    // Вторая половина того же ограничения: совсем ровный пульс даёт SD ровно 0 и статус flatNorm,
    // по постановке (п. 3.8) это «мало данных, не учитывается». Чуть неровный пульс срабатывает от +1 уд/мин,
    // идеально ровный не срабатывает никогда. Закрепляем, что код делает сейчас.
    t.info("Ограничение: совсем ровный пульс. Норма 20 дней по 58 (дни −23…−4), текущие три дня по 70 (на 12 уд/мин выше).")
    let flatNorm: [DayValue] = (0..<20).map { (day: -23 + $0, value: 58.0) }
    let flat = p.assess(hrv: hrv, rhr: p.rhr(flatNorm + [(-3, 70.0), (-2, 70.0), (-1, 70.0)]))
    p.equal(flat.restingHeartRate.baseline.status, .flatNorm, "совсем ровный пульс: статус нормы")
    p.equal(flat.restingHeartRate.baseline.normSD, 0, "совсем ровный пульс: SD нормы")
    p.equal(flat.restingHeartRate.baseline.currentMean, 70, "совсем ровный пульс: текущее значение")
    p.equal(flat.restingHeartRate.isElevated, false, "совсем ровный пульс: скачок на 12 уд/мин не замечен (ограничение)")
    p.outcome(flat, .zone(.green), multiplier: 1.0, reasons: [within, .restingHRNotEnoughData, .sleepNoData],
              "совсем ровный пульс (ограничение)")
    t.info("Текст для пользователя: «\(flat.reasons[1].text)».")
}

// MARK: - 5.12 Сон

private func testSleep(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.12: категории сна на границах 7 ч и 6 ч (вариабельность зелёная)")
    let hrv = p.hrv(rmssdBackground, norm() + current(4.0))
    let sixHours = s.interval(0, 0, to: 0, 6)

    let seven = p.assess(hrv: hrv, sleep: [s.interval(-1, 23, to: 0, 6)])
    p.equal(seven.sleep.sufficiency, .enough, "ровно 7 ч [23:00; 06:00]")
    p.equal(seven.sleep.lastNightSeconds, 25_200, "длительность, с")
    p.equal(seven.reasons.last, .sleepEnough(seconds: 25_200), "причина")
    let almostSeven = p.assess(hrv: hrv, sleep: [s.interval(-1, 23, to: 0, 5, 59, 59)])
    p.equal(almostSeven.sleep.sufficiency, .short, "7 ч без 1 с")
    p.equal(almostSeven.status, .zone(.green), "короткий сон зону не меняет")
    let justOverSix = p.assess(hrv: hrv, sleep: [s.interval(0, 0, to: 0, 6, 0, 1)])
    p.equal(justOverSix.sleep.sufficiency, .short, "6 ч и 1 с")
    p.equal(justOverSix.reasons.last, .sleepShort(seconds: 21_601), "причина")

    let six = p.assess(hrv: hrv, sleep: [sixHours])
    p.equal(six.sleep.sufficiency, .deprived, "ровно 6 ч, ночи D−1 нет: недосып")
    p.equal(six.sleep.previousNightSeconds, nil, "ночь D−1: нет данных")
    p.equal(six.sleep.lowersZone, true, "недосып опускает зелёную")
    p.outcome(six, .zone(.yellow), multiplier: 0.75,
              reasons: [.hrvWithinNorm(deviationSD: 0), .restingHRNotEnoughData, .sleepDeprived(seconds: 21_600)], "ровно 6 ч")

    let two = p.assess(hrv: hrv, sleep: [sixHours, s.interval(-1, 1, to: -1, 6)])
    p.equal(two.sleep.sufficiency, .deprivedTwoNights, "6 ч и 5 ч накануне: две ночи подряд")
    p.equal(two.sleep.previousNightSeconds, 18_000, "ночь D−1, с")
    p.equal(two.reasons.last, .sleepDeprivedTwoNights(lastSeconds: 21_600, previousSeconds: 18_000), "причина")

    let twoExact = p.assess(hrv: hrv, sleep: [sixHours, s.interval(-1, 0, to: -1, 6)])
    p.equal(twoExact.sleep.sufficiency, .deprivedTwoNights, "6 ч и ровно 6 ч накануне: две ночи подряд (порог включён)")
    p.equal(twoExact.sleep.previousNightSeconds, 21_600, "ночь D−1 ровно на пороге, с")
    p.equal(twoExact.reasons.last, .sleepDeprivedTwoNights(lastSeconds: 21_600, previousSeconds: 21_600), "причина")

    let previousOk = p.assess(hrv: hrv, sleep: [sixHours, s.interval(-1, 0, to: -1, 6, 0, 1)])
    p.equal(previousOk.sleep.sufficiency, .deprived, "6 ч, накануне 6 ч и 1 с: одна ночь")
    p.equal(previousOk.sleep.previousNightSeconds, 21_601, "ночь D−1, с")

    let onlyPrevious = p.assess(hrv: hrv, sleep: [s.interval(-1, 1, to: -1, 6)])
    p.equal(onlyPrevious.sleep.sufficiency, .noData, "ночи D нет, накануне 5 ч")
    p.equal(onlyPrevious.sleep.lowersZone, false, "без данных за ночь D сон зону не меняет")
    p.outcome(onlyPrevious, .zone(.green), multiplier: 1.0,
              reasons: [.hrvWithinNorm(deviationSD: 0), .restingHRNotEnoughData, .sleepNoData], "ночи D нет")

    let zeroLength = p.assess(hrv: hrv, sleep: [s.interval(0, 3, to: 0, 3)])
    p.equal(zeroLength.sleep.sufficiency, .noData, "один интервал нулевой длины за ночь это не данные")

    // Главное правило сна (п. 3.2): два источника пишут пересекающиеся интервалы, считается объединение.
    // Случаи подобраны так, что сумма длительностей меняет категорию и зону.
    t.info("Ночь D из двух источников: [23:00; 03:00] и [02:00; 05:00]. Объединение [23:00; 05:00] = 6 ч = 21 600 с: недосып.")
    t.info("Сумма дала бы 4 + 3 = 7 ч: «достаточно», зелёная.")
    let overlapNight = [s.interval(-1, 23, to: 0, 3), s.interval(0, 2, to: 0, 5)]
    let union = p.assess(hrv: hrv, sleep: overlapNight)
    p.equal(union.sleep.lastNightSeconds, 21_600, "пересечение в ночи D: длительность, с")
    p.equal(union.sleep.sufficiency, .deprived, "пересечение в ночи D: категория")
    p.outcome(union, .zone(.yellow), multiplier: 0.75,
              reasons: [.hrvWithinNorm(deviationSD: 0), .restingHRNotEnoughData, .sleepDeprived(seconds: 21_600)],
              "пересечение в ночи D")

    t.info("Жёлтая база (C(3,8125)), ночь D 5 ч, ночь D−1 из [18.11 23:00; 19.11 03:00] и [19.11 02:00; 05:00]:")
    t.info("объединение 6 ч, две ночи недосыпа, красная. Сумма дала бы 7 ч накануне: одна ночь, жёлтая.")
    let yellowHRV = p.hrv(rmssdBackground, norm() + current(3.8125))
    let overlapBefore = [s.interval(-2, 23, to: -1, 3), s.interval(-1, 2, to: -1, 5)]
    let unionBefore = p.assess(hrv: yellowHRV, sleep: [s.interval(0, 1, to: 0, 6)] + overlapBefore)
    p.equal(unionBefore.sleep.previousNightSeconds, 21_600, "пересечение в ночи D−1: длительность, с")
    p.equal(unionBefore.sleep.sufficiency, .deprivedTwoNights, "пересечение в ночи D−1: категория")
    p.outcome(unionBefore, .zone(.red), multiplier: 0.5,
              reasons: [.hrvBelowNorm(deviationSD: -0.75), .restingHRNotEnoughData,
                        .sleepDeprivedTwoNights(lastSeconds: 18_000, previousSeconds: 21_600)],
              "пересечение в ночи D−1")
}

// MARK: - 5.13 Сочетание поправок

private func testCombination(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.13: пульс и сон вместе опускают не больше чем на одну ступень")
    let eight = s.interval(-1, 23, to: 0, 7)
    let eightBefore = s.interval(-2, 23, to: -1, 7)
    let five = s.interval(0, 1, to: 0, 6)
    let fiveBefore = s.interval(-1, 1, to: -1, 6)
    let six = s.interval(0, 0, to: 0, 6)
    let sixBefore = s.interval(-1, 0, to: -1, 6)

    typealias Row = (name: String, c: Double, bpm: Double, sleep: [DateInterval],
                     zone: ReadinessZone, multiplier: Double, rhrLowers: Bool, sleepLowers: Bool)
    let rows: [Row] = [
        ("зелёная, пульс повышен, сон 8/8", 4.0, 63, [eight, eightBefore], .yellow, 0.75, true, false),
        ("жёлтая, пульс повышен, сон 8/8", 3.8125, 63, [eight, eightBefore], .red, 0.5, true, false),
        ("красная, пульс повышен, сон 8/8", 3.6875, 63, [eight, eightBefore], .red, 0.5, false, false),
        ("зелёная, пульс в норме, сон 5/8", 4.0, 62, [five, eightBefore], .yellow, 0.75, false, true),
        ("жёлтая, пульс в норме, сон 5/8", 3.8125, 62, [five, eightBefore], .yellow, 0.75, false, false),
        ("жёлтая, пульс в норме, сон 5/5", 3.8125, 62, [five, fiveBefore], .red, 0.5, false, true),
        ("зелёная, пульс повышен, сон 5/5", 4.0, 63, [five, fiveBefore], .yellow, 0.75, true, true),
        // Обе ночи ровно на пороге 6 ч: при жёлтой базе от этого зависит, красная или жёлтая.
        ("жёлтая, пульс в норме, сон 6/6 ровно", 3.8125, 62, [six, sixBefore], .red, 0.5, false, true),
        // Красную опускать некуда: вклад сна должен остаться false, а не «опустил».
        ("красная, пульс в норме, сон 5/5", 3.6875, 62, [five, fiveBefore], .red, 0.5, false, false),
    ]
    for row in rows {
        let result = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(row.c)), rhr: p.rhr(pulse(row.bpm)), sleep: row.sleep)
        t.check(result.status == .zone(row.zone) && result.loadMultiplier == row.multiplier,
                "\(row.name): получено \(show(result.status)), множитель \(result.loadMultiplier); "
                    + "ожидалось \(show(.zone(row.zone))), множитель \(row.multiplier)")
        t.check(result.restingHeartRate.lowersZone == row.rhrLowers && result.sleep.lowersZone == row.sleepLowers,
                "\(row.name), вклад: пульс \(result.restingHeartRate.lowersZone), сон \(result.sleep.lowersZone); "
                    + "ожидалось \(row.rhrLowers) и \(row.sleepLowers)")
        p.equal(result.restingHeartRate.isElevated, row.bpm == 63, "\(row.name): пульс повышен")
    }

    let short = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)), rhr: p.rhr(pulse(62)),
                         sleep: [s.interval(0, 0, to: 0, 6, 30)])
    p.outcome(short, .zone(.green), multiplier: 1.0,
              reasons: [.hrvWithinNorm(deviationSD: 0), .restingHRNormal(bpm: 62, normBpm: 60), .sleepShort(seconds: 23_400)],
              "зелёная, пульс в норме, сон 6,5 ч")
    t.check(!short.restingHeartRate.lowersZone && !short.sleep.lowersZone, "сон 6,5 ч: ни пульс, ни сон зону не опускают")

    t.info("Норма вариабельности 13 дней: «мало данных». Пульс повышен и две ночи по 4 ч, но менять нечего.")
    let calibrating = p.assess(hrv: p.hrv(rmssdBackground, norm(13) + current(4.0)), rhr: p.rhr(pulse(63)),
                               sleep: [s.interval(0, 2, to: 0, 6), s.interval(-1, 2, to: -1, 6)])
    p.outcome(calibrating, .insufficientData, multiplier: 1.0,
              reasons: [.hrvCalibrating(days: 13, required: 14),
                        .restingHRElevated(bpm: 63, normBpm: 60, deviationSD: 1.5),
                        .sleepDeprivedTwoNights(lastSeconds: 14_400, previousSeconds: 14_400)],
              "мало данных")
    p.equal(calibrating.restingHeartRate.isElevated, true, "мало данных: пульс всё равно отмечен повышенным")
    t.check(!calibrating.restingHeartRate.lowersZone && !calibrating.sleep.lowersZone,
            "мало данных: вклад пульса \(calibrating.restingHeartRate.lowersZone) и сна \(calibrating.sleep.lowersZone), ожидалось false и false")
}

// MARK: - Крайние случаи из раздела 4

private func testEdgeCases(_ p: Probe) {
    let t = p.t
    t.section("Готовность: крайние случаи")
    let empty = p.assess()
    p.outcome(empty, .insufficientData, multiplier: 1.0,
              reasons: [.hrvNoData, .restingHRNotEnoughData, .sleepNoData], "все три входа пустые")
    t.check(empty.hrv.channel == nil && empty.hrv.baseline == nil && empty.hrv.zone == nil,
            "пустой ввод: канала, нормы и зоны вариабельности нет")
    p.equal(empty.sleep.sufficiency, .noData, "пустой ввод: сон")

    let outside = p.assess(hrv: p.hrv(rmssdBackground, [(-37, 4.0), (-50, 4.0), (1, 4.0), (5, 4.0)]))
    p.equal(outside.reasons.first, .hrvNoData, "замеры только старше нормы и в будущем: как будто их нет")
    p.equal(outside.hrv.channel, nil, "замеры вне окон: канала нет")

    let nonFinite = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(3.8125) + [(-25, .nan), (-2, .infinity)]))
    p.equal(nonFinite.hrv.baseline?.deviationSD, -0.75, "нечисловые lnValue пропускаются: отклонение то же")
    t.check(nonFinite.hrv.baseline?.normDays == 15 && nonFinite.hrv.baseline?.currentDays == 3,
            "нечисловые lnValue днями не считаются: в норме \(show(nonFinite.hrv.baseline?.normDays)), в текущем окне \(show(nonFinite.hrv.baseline?.currentDays)); ожидалось 15 и 3")

    // Плоская норма в 5.6 проверена только у RollingBaseline; здесь весь путь до причины.
    let flatDays: [DayValue] = (0..<14).map { (day: -20 + $0, value: 4.1) }
    let flat = p.assess(hrv: p.hrv(rmssdBackground, flatDays + current(4.0)))
    p.equal(flat.hrv.baseline?.status, .flatNorm, "14 дней по 4,1 и C(4,0): статус нормы")
    p.equal(flat.hrv.zone, nil, "плоская норма: зоны по вариабельности нет")
    p.outcome(flat, .insufficientData, multiplier: 1.0,
              reasons: [.hrvFlatNorm, .restingHRNotEnoughData, .sleepNoData], "плоская норма вариабельности")

    p.equal(ReadinessZone.green.lowered(), .yellow, "зелёная на ступень ниже")
    p.equal(ReadinessZone.yellow.lowered(), .red, "жёлтая на ступень ниже")
    p.equal(ReadinessZone.red.lowered(), .red, "красная остаётся красной")
}

// MARK: - 5.14 Параметры

private func testParameters(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.14: проверка параметров")
    t.check(ReadinessParameters.standard.isValid, "параметры по умолчанию верны")
    let broken: [(String, (inout ReadinessParameters) -> Void)] = [
        ("yellowBelowSD = 1,0 (равен redBelowSD)", { $0.yellowBelowSD = 1.0 }),
        ("redBelowSD = NaN", { $0.redBelowSD = .nan }),
        ("hrvWindow.minNormDays = 1", { $0.hrvWindow.minNormDays = 1 }),
        ("hrvWindow.minCurrentDays = 0", { $0.hrvWindow.minCurrentDays = 0 }),
        ("hrvWindow.minCurrentDays = 8 при currentDays = 7", { $0.hrvWindow.minCurrentDays = 8 }),
        ("restingHeartRateWindow.currentEndOffset = −1", { $0.restingHeartRateWindow.currentEndOffset = -1 }),
        ("restingHeartRateAboveSD = 0", { $0.restingHeartRateAboveSD = 0 }),
        ("sleepDeprivedHours = 7 (равен sleepEnoughHours)", { $0.sleepDeprivedHours = 7 }),
        ("yellowMultiplier = 1,1 (больше зелёного)", { $0.yellowMultiplier = 1.1 }),
        ("redMultiplier = 0", { $0.redMultiplier = 0 }),
        ("channelPriority пуст", { $0.channelPriority = [] }),
        ("канал повторён дважды", { $0.channelPriority = [rmssdBackground, rmssdBackground] }),
        ("hrvWindow.minNormDays = 31 при normDays = 30", { $0.hrvWindow.minNormDays = 31 }),
        ("restingHeartRateWindow.minNormDays = 31 при normDays = 30", { $0.restingHeartRateWindow.minNormDays = 31 }),
        ("hrvWindow.currentDays = 0", { $0.hrvWindow.currentDays = 0 }),
        ("hrvWindow.normDays = 1", { $0.hrvWindow.normDays = 1 }),
        ("yellowBelowSD = 0", { $0.yellowBelowSD = 0 }),
        ("yellowBelowSD = −0,1", { $0.yellowBelowSD = -0.1 }),
        ("redBelowSD = бесконечность", { $0.redBelowSD = .infinity }),
        ("restingHeartRateAboveSD = бесконечность", { $0.restingHeartRateAboveSD = .infinity }),
        ("sleepDeprivedHours = 0", { $0.sleepDeprivedHours = 0 }),
        ("sleepEnoughHours = бесконечность", { $0.sleepEnoughHours = .infinity }),
        ("greenMultiplier = бесконечность", { $0.greenMultiplier = .infinity }),
    ]
    for (name, change) in broken {
        var parameters = ReadinessParameters.standard
        change(&parameters)
        t.check(!parameters.isValid, "неверно: \(name)")
    }

    // Обратная сторона: значения ровно на разрешённой границе должны проходить,
    // иначе слишком строгая проверка тоже осталась бы незамеченной.
    let allowed: [(String, (inout ReadinessParameters) -> Void)] = [
        ("hrvWindow.minNormDays = 30 при normDays = 30", { $0.hrvWindow.minNormDays = 30 }),
        ("hrvWindow.minCurrentDays = 7 при currentDays = 7", { $0.hrvWindow.minCurrentDays = 7 }),
        ("restingHeartRateWindow.currentEndOffset = 0", { $0.restingHeartRateWindow.currentEndOffset = 0 }),
        ("yellowMultiplier = 1,0 (равен зелёному)", { $0.yellowMultiplier = 1.0 }),
        ("redMultiplier = 0,75 (равен жёлтому)", { $0.redMultiplier = 0.75 }),
        ("множители 0,9 и 0,8", { $0.yellowMultiplier = 0.9; $0.redMultiplier = 0.8 }),
    ]
    for (name, change) in allowed {
        var parameters = ReadinessParameters.standard
        change(&parameters)
        t.check(parameters.isValid, "верно: \(name)")
    }
}

// MARK: - 5.14б Расчёт с нестандартными параметрами

/// Расчёт должен читать пороги, множители и окна из `parameters`, а не из зашитых чисел:
/// множители 0,9 и 0,8 вместо 0,75 и 0,5 постановка оставляет на выбор, пороги уточняются
/// в исследовательской части. Все ответы ниже отличаются от ответов при стандартных параметрах.
private func testCustomParameters(_ p: Probe) {
    let t = p.t, s = p.scene
    t.section("Готовность 5.14б: расчёт читает параметры, а не зашитые числа")
    let noExtras: [ReadinessReason] = [.restingHRNotEnoughData, .sleepNoData]

    t.info("(1) Пороги 0,25 и 0,625 SD, множители 0,95 / 0,9 / 0,8. На N15 + C(c) z те же, зоны другие:")
    t.info("z = −0,5 теперь жёлтая (была зелёная), z = −0,75 красная (была жёлтая), z = +0,5 «выше нормы» (было «в норме»).")
    var zones = ReadinessParameters.standard
    zones.yellowBelowSD = 0.25
    zones.redBelowSD = 0.625
    zones.greenMultiplier = 0.95
    zones.yellowMultiplier = 0.9
    zones.redMultiplier = 0.8
    let zoneRows: [(c: Double, zone: ReadinessZone, multiplier: Double, reason: ReadinessReason)] = [
        (4.125, .green, 0.95, .hrvAboveNorm(deviationSD: 0.5)),
        (4.0625, .green, 0.95, .hrvWithinNorm(deviationSD: 0.25)),
        (3.9375, .green, 0.95, .hrvWithinNorm(deviationSD: -0.25)),
        (3.875, .yellow, 0.9, .hrvBelowNorm(deviationSD: -0.5)),
        (3.84375, .yellow, 0.9, .hrvBelowNorm(deviationSD: -0.625)),
        (3.8125, .red, 0.8, .hrvFarBelowNorm(deviationSD: -0.75)),
    ]
    for row in zoneRows {
        let result = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(row.c)), parameters: zones)
        p.outcome(result, .zone(row.zone), multiplier: row.multiplier, reasons: [row.reason] + noExtras,
                  "(1) c = \(row.c)")
    }
    let noData = p.assess(parameters: zones)
    p.equal(noData.loadMultiplier, 1.0, "(1) «мало данных» при зелёном множителе 0,95: всё равно 1,0 (по плану)")

    let green = p.hrv(rmssdBackground, norm() + current(4.0))
    let within = ReadinessReason.hrvWithinNorm(deviationSD: 0)

    t.info("(2) Порог пульса. При 2,0 SD: P15 + 63 (z = 1,5) не повышен. При 0,5 SD: P15 + 62 (z = 1,0) повышен.")
    var calmPulse = ReadinessParameters.standard
    calmPulse.restingHeartRateAboveSD = 2.0
    let calm = p.assess(hrv: green, rhr: p.rhr(pulse(63)), parameters: calmPulse)
    p.equal(calm.restingHeartRate.isElevated, false, "(2) порог 2,0: z = 1,5 не повышен")
    p.outcome(calm, .zone(.green), multiplier: 1.0,
              reasons: [within, .restingHRNormal(bpm: 63, normBpm: 60), .sleepNoData], "(2) порог 2,0")
    var strictPulse = ReadinessParameters.standard
    strictPulse.restingHeartRateAboveSD = 0.5
    let strict = p.assess(hrv: green, rhr: p.rhr(pulse(62)), parameters: strictPulse)
    p.equal(strict.restingHeartRate.isElevated, true, "(2) порог 0,5: z = 1,0 повышен")
    p.outcome(strict, .zone(.yellow), multiplier: 0.75,
              reasons: [within, .restingHRElevated(bpm: 62, normBpm: 60, deviationSD: 1.0), .sleepNoData], "(2) порог 0,5")

    t.info("(3) Пороги сна 8 ч и 7 ч. Ровно 7 ч это уже недосып (было «достаточно»), 7 ч 30 мин «мало», 8 ч «достаточно».")
    var longSleep = ReadinessParameters.standard
    longSleep.sleepEnoughHours = 8
    longSleep.sleepDeprivedHours = 7
    let sevenHours = p.assess(hrv: green, sleep: [s.interval(-1, 23, to: 0, 6)], parameters: longSleep)
    p.equal(sevenHours.sleep.sufficiency, .deprived, "(3) ровно 7 ч")
    p.outcome(sevenHours, .zone(.yellow), multiplier: 0.75,
              reasons: [within, .restingHRNotEnoughData, .sleepDeprived(seconds: 25_200)], "(3) ровно 7 ч")
    let sevenAndHalf = p.assess(hrv: green, sleep: [s.interval(-1, 23, to: 0, 6, 30)], parameters: longSleep)
    p.equal(sevenAndHalf.sleep.sufficiency, .short, "(3) 7 ч 30 мин")
    let eightHours = p.assess(hrv: green, sleep: [s.interval(-1, 23, to: 0, 7)], parameters: longSleep)
    p.equal(eightHours.sleep.sufficiency, .enough, "(3) ровно 8 ч")
    let twoSevens = p.assess(hrv: green, sleep: [s.interval(-1, 23, to: 0, 6), s.interval(-2, 23, to: -1, 6)],
                             parameters: longSleep)
    p.equal(twoSevens.sleep.sufficiency, .deprivedTwoNights, "(3) 7 ч и 7 ч накануне: две ночи подряд")

    t.info("(4) Окно вариабельности. minNormDays = 10: десяти дней нормы хватает (было «норма набирается»).")
    var shortNorm = ReadinessParameters.standard
    shortNorm.hrvWindow.minNormDays = 10
    let tenDays = p.assess(hrv: p.hrv(rmssdBackground, norm(10) + current(4.0)), parameters: shortNorm)
    p.equal(tenDays.hrv.baseline?.status, .ready, "(4) 10 дней нормы при минимуме 10: статус")
    p.outcome(tenDays, .zone(.green), multiplier: 1.0, reasons: [within] + noExtras, "(4) minNormDays = 10")
    var longNorm = ReadinessParameters.standard
    longNorm.hrvWindow.minNormDays = 16
    let sixteen = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)), parameters: longNorm)
    p.outcome(sixteen, .insufficientData, multiplier: 1.0,
              reasons: [.hrvCalibrating(days: 15, required: 16)] + noExtras, "(4) minNormDays = 16 на N15")

    t.info("Текущее окно 3 дня (−2…0), норма −32…−3: из C(4,0) в текущее окно попадает только день 0,")
    t.info("дни −6 и −3 уходят в норму (15 + 2 = 17 дней). Ожидается «мало замеров»: дней 1, нужно 3.")
    var shortCurrent = ReadinessParameters.standard
    shortCurrent.hrvWindow.currentDays = 3
    let threeDays = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)), parameters: shortCurrent)
    t.check(threeDays.hrv.baseline?.normDays == 17 && threeDays.hrv.baseline?.currentDays == 1,
            "(4) currentDays = 3: дней в норме \(show(threeDays.hrv.baseline?.normDays)), в текущем окне \(show(threeDays.hrv.baseline?.currentDays)); ожидалось 17 и 1")
    p.outcome(threeDays, .insufficientData, multiplier: 1.0,
              reasons: [.hrvTooFewRecent(days: 1, required: 3)] + noExtras, "(4) currentDays = 3")

    t.info("minCurrentDays = 4: трёх дней C(4,0) уже мало, и «нужно» в причине берётся из параметров (4, а не 3).")
    var moreRecent = ReadinessParameters.standard
    moreRecent.hrvWindow.minCurrentDays = 4
    let fourNeeded = p.assess(hrv: p.hrv(rmssdBackground, norm() + current(4.0)), parameters: moreRecent)
    p.outcome(fourNeeded, .insufficientData, multiplier: 1.0,
              reasons: [.hrvTooFewRecent(days: 3, required: 4)] + noExtras, "(4) minCurrentDays = 4")

    t.info("(5) Окно пульса с currentEndOffset = 2: текущее окно −4…−2, норма −34…−5. На P15 + 63 (дни −3…−1):")
    t.info("норма 14 дней (62 и 58 по 7 раз), среднее 60; текущие дни −4 (60), −3 (63), −2 (63), среднее 62.")
    t.info("SD = √(56/13) = 2,075; z = 2 / 2,075 = 0,96: не повышен. При стандартном окне было z = 1,5, повышен.")
    var shifted = ReadinessParameters.standard
    shifted.restingHeartRateWindow.currentEndOffset = 2
    let shiftedResult = p.assess(hrv: green, rhr: p.rhr(pulse(63)), parameters: shifted)
    t.check(shiftedResult.restingHeartRate.baseline.normDays == 14 && shiftedResult.restingHeartRate.baseline.currentDays == 3,
            "(5) дней в норме \(shiftedResult.restingHeartRate.baseline.normDays), в текущем окне \(shiftedResult.restingHeartRate.baseline.currentDays); ожидалось 14 и 3")
    p.equal(shiftedResult.restingHeartRate.baseline.normMean, 60, "(5) среднее нормы")
    p.equal(shiftedResult.restingHeartRate.baseline.currentMean, 62, "(5) текущее значение")
    // Допуск 1e-12: корень из 56/13 не представим точно.
    t.checkClose(shiftedResult.restingHeartRate.baseline.deviationSD ?? .nan, 2 / (56.0 / 13).squareRoot(), tolerance: 1e-12,
                 "(5) отклонение = 2 / √(56/13) = 0,9636 SD")
    p.outcome(shiftedResult, .zone(.green), multiplier: 1.0,
              reasons: [within, .restingHRNormal(bpm: 62, normBpm: 60), .sleepNoData], "(5) currentEndOffset = 2")
}

// MARK: - 5.15 Тексты

private func testTexts(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.15: тексты причин и заголовки")
    let expected: [(ReadinessReason, String)] = [
        (.hrvNoData, "Вариабельность: замеров нет"),
        (.hrvCalibrating(days: 9, required: 14), "Вариабельность: норма набирается (дней с замерами 9, нужно 14)"),
        (.hrvTooFewRecent(days: 2, required: 3), "Вариабельность: мало замеров за неделю (дней с замерами 2, нужно 3)"),
        (.hrvFlatNorm, "Вариабельность: в норме нет разброса, проверьте данные"),
        (.hrvWithinNorm(deviationSD: -0.2), "Вариабельность в норме"),
        (.hrvAboveNorm(deviationSD: 0.75), "Вариабельность выше нормы на 0,8 SD, нагрузку не снижаем"),
        (.hrvBelowNorm(deviationSD: -0.6), "Вариабельность ниже нормы на 0,6 SD"),
        (.hrvFarBelowNorm(deviationSD: -1.25), "Вариабельность сильно ниже нормы, на 1,2 SD"),
        (.hrvFallbackSDNN, "Вариабельность по SDNN от Apple: своих замеров RMSSD не хватило"),
        (.restingHRNotEnoughData, "Пульс покоя: мало данных, не учитывается"),
        (.restingHRNormal(bpm: 62, normBpm: 60), "Пульс покоя 62 уд/мин, в норме"),
        (.restingHRElevated(bpm: 63, normBpm: 60, deviationSD: 1.5), "Пульс покоя 63 уд/мин, выше обычного (60)"),
        (.sleepNoData, "Сон: целой записи за ночь нет"),
        (.sleepEnough(seconds: 25_200), "Сон 7 ч"),
        (.sleepEnough(seconds: 3599), "Сон 1 ч"),
        (.sleepShort(seconds: 23_400), "Сон 6 ч 30 мин, меньше рекомендуемого"),
        (.sleepDeprived(seconds: 21_600), "Сон 6 ч, недосып"),
        (.sleepDeprivedTwoNights(lastSeconds: 18_000, previousSeconds: 14_400), "Сон 5 ч, недосып вторую ночь подряд"),
        // Две ветки, которых нет в постановке (п. 3.8 описывает только «7 ч» и «6 ч 30 мин»):
        // сон короче часа без «0 ч» и значение, которое нельзя перевести в минуты (защита от падения Int(NaN)).
        (.sleepDeprived(seconds: 2700), "Сон 45 мин, недосып"),
        (.sleepDeprived(seconds: 3569), "Сон 59 мин, недосып"),
        (.sleepDeprived(seconds: .nan), "Сон ?, недосып"),
        (.sleepDeprived(seconds: .infinity), "Сон ?, недосып"),
        (.sleepDeprived(seconds: -60), "Сон ?, недосып"),
    ]
    // 0,75 и 1,25 в двоичной записи точные, %.1f округляет половину к чётному: 0,8 и 1,2.
    for (reason, text) in expected {
        t.check(reason.text == text, "\(reason): получено «\(reason.text)», ожидалось «\(text)»")
    }

    // Известное ограничение: сравнение идёт по точным числам, а текст округляет (так в постановке, п. 3.6 и 3.8).
    // Рядом с порогом строка может спорить сама с собой. Закрепляем, что печатается сейчас; решать на шаге экрана.
    t.info("Ограничение: округление в тексте рядом с порогами (значение точное, текст округлён).")
    let awkward: [(ReadinessReason, String)] = [
        (.sleepShort(seconds: 25_199), "Сон 7 ч, меньше рекомендуемого"),
        (.sleepShort(seconds: 21_601), "Сон 6 ч, меньше рекомендуемого"),
        (.restingHRElevated(bpm: 62.4, normBpm: 61.6, deviationSD: 1.2), "Пульс покоя 62 уд/мин, выше обычного (62)"),
        (.hrvBelowNorm(deviationSD: -0.96), "Вариабельность ниже нормы на 1,0 SD"),
        (.hrvFarBelowNorm(deviationSD: -1.04), "Вариабельность сильно ниже нормы, на 1,0 SD"),
    ]
    for (reason, text) in awkward {
        t.check(reason.text == text, "\(reason): получено «\(reason.text)», ожидалось «\(text)» (ограничение)")
    }

    let titles: [(ReadinessStatus, String)] = [
        (.zone(.green), "Зелёная зона: тренировка по плану"),
        (.zone(.yellow), "Жёлтая зона: облегчённая тренировка"),
        (.zone(.red), "Красная зона: лучше отдохнуть"),
        (.insufficientData, "Мало данных: тренировка по плану"),
    ]
    for (status, title) in titles {
        t.check(status.title == title, "заголовок: получено «\(status.title)», ожидалось «\(title)»")
    }

    let bad = p.seenReasons.filter { $0.text.isEmpty || $0.text.contains(".") }
    t.check(!p.seenReasons.isEmpty && bad.isEmpty,
            "у всех \(p.seenReasons.count) причин из прогонов выше текст не пустой и без точки (десятичный знак запятая); плохих \(bad.count)")
}

// MARK: - 5.16 Частота ложных тревог (для информации)

private func printFalseAlarmRates(_ p: Probe) {
    let t = p.t
    t.section("Готовность 5.16: как часто зона меняется сама по себе (для информации, не проверка)")
    t.info("5000 дней без изменения состояния: ln RMSSD = 4,0 + шум σ 0,3; пульс = 60 + шум σ 2 (SeededRandom, зерно 11).")
    let dayCount = 5000
    var random = SeededRandom(seed: 11)
    var lnRMSSD: [Double] = []
    for _ in 0..<dayCount { lnRMSSD.append(4.0 + random.gaussian(sigma: 0.3)) }
    var bpm: [Double] = []
    for _ in 0..<dayCount { bpm.append(60 + random.gaussian(sigma: 2)) }

    let parameters = ReadinessParameters.standard
    // День считается, если оба окна полные: самое дальнее начинается за 36 дней до него.
    let firstDay = -min(parameters.hrvWindow.normRange.lowerBound, parameters.restingHeartRateWindow.normRange.lowerBound)
    var total = 0, yellow = 0, red = 0, elevated = 0
    // Итоговая зона: база по вариабельности, опущенная на ступень при повышенном пульсе (как в assess, п. 3.7).
    // Сна в прогоне нет. Серия: сколько дней подряд итог не зелёный.
    var finalYellow = 0, finalRed = 0
    var streaks: [Int] = []
    var streak = 0
    for today in firstDay..<dayCount {
        var hrvValues: [Int: Double] = [:]
        var rhrValues: [Int: Double] = [:]
        for offset in -firstDay...0 {
            hrvValues[offset] = lnRMSSD[today + offset]
            rhrValues[offset] = bpm[today + offset]
        }
        let hrv = RollingBaseline.compute(dailyValues: hrvValues, window: parameters.hrvWindow)
        let rhr = RollingBaseline.compute(dailyValues: rhrValues, window: parameters.restingHeartRateWindow)
        guard let z = hrv.deviationSD, let pulseZ = rhr.deviationSD else { continue }
        total += 1
        let base = ReadinessCalculator.hrvZone(deviationSD: z, parameters: parameters)
        switch base {
        case .green: break
        case .yellow: yellow += 1
        case .red: red += 1
        }
        let isElevated = pulseZ > parameters.restingHeartRateAboveSD
        if isElevated { elevated += 1 }
        let final = (isElevated && base != .red) ? base.lowered() : base
        switch final {
        case .green: break
        case .yellow: finalYellow += 1
        case .red: finalRed += 1
        }
        if final == .green {
            if streak > 0 { streaks.append(streak) }
            streak = 0
        } else {
            streak += 1
        }
    }
    if streak > 0 { streaks.append(streak) }
    let percent = { (count: Int) in String(format: "%.1f", 100 * Double(count) / Double(total)).replacingOccurrences(of: ".", with: ",") }
    t.info("Дней с полными окнами: \(total).")
    t.info("Жёлтая по вариабельности (−1 ≤ z < −0,5): \(yellow) дней, \(percent(yellow)) %.")
    t.info("Красная по вариабельности (z < −1): \(red) дней, \(percent(red)) %.")
    t.info("Пульс покоя повышен (z > 1): \(elevated) дней, \(percent(elevated)) %.")
    t.info("Ориентир из теории (известное σ): z < −0,5 около 11,7 % дней, из них z < −1 около 0,9 %; пульс около 5 %.")
    t.info("Итоговая зона (вариабельность и поправка пульса, без сна): жёлтая \(finalYellow) дней, \(percent(finalYellow)) %; "
        + "красная \(finalRed) дней, \(percent(finalRed)) %; не зелёная \(finalYellow + finalRed) дней, \(percent(finalYellow + finalRed)) %.")
    let nonGreen = streaks.reduce(0, +)
    let meanStreak = streaks.isEmpty ? 0 : Double(nonGreen) / Double(streaks.count)
    t.info("Не зелёные дни идут сериями: серий \(streaks.count), средняя длина "
        + String(format: "%.1f", meanStreak).replacingOccurrences(of: ".", with: ",")
        + " дня, самая длинная \(streaks.max() ?? 0) дней.")
    t.info("Со сном доля не зелёных дней будет ещё выше: короткие ночи здесь не моделируются.")
}
