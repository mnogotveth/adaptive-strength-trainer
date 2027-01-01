import Foundation

// Проверки сбора входов для экрана «Готовность».
//
// Обстановка: календарь григорианский, пояс Europe/Moscow (UTC+3, перевода часов нет),
// день D = 2026-11-22, момент расчёта 09:00. Правильные ответы известны из построения:
// серии и образцы расставлены по дням и часам так, что видно, какие должны пройти отбор.
//
// Надёжная серия: 41 удар, интервалы чередуются 800 и 850 мс. Это 40 интервалов и 39
// разностей по ±50 мс, поэтому RMSSD ровно 50 мс; интервал отличается от медианы соседей
// на 50/850 = 5,9 %, меньше порога 20 %, так что все интервалы приняты.
// Ненадёжная серия: 6 ударов, 4 разности при нужных 30.

// MARK: - Обстановка

private func makeCalendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    guard let timeZone = TimeZone(identifier: zone) else {
        preconditionFailure("Нет часового пояса \(zone)")
    }
    calendar.timeZone = timeZone
    return calendar
}

private struct Scene {
    let calendar: Calendar
    let day: Date

    init(zone: String = "Europe/Moscow", year: Int = 2026, month: Int = 11, dayOfMonth: Int = 22, hour: Int = 9) {
        calendar = makeCalendar(zone)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: hour)) else {
            preconditionFailure("Календарь не собрал дату")
        }
        day = date
    }

    /// Момент дня D+k. Через календарь, а не через 86 400 с, как и сам расчёт.
    func at(_ k: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        let parts = DateComponents(day: k, hour: hour, minute: minute, second: second)
        guard let date = calendar.date(byAdding: parts, to: calendar.startOfDay(for: day)) else {
            preconditionFailure("Календарь не отсчитал дни")
        }
        return date
    }
}

private let rmssdBackground = HRVChannel(metric: .rmssd, context: .background)
private let sdnnBackground = HRVChannel(metric: .sdnn, context: .background)

/// Отчёт по серии, где интервалы чередуются 800 мс и `second` мс: RMSSD = second − 800.
private func alternatingReport(second: Double = 850, beatCount: Int = 41) -> RMSSDReport {
    var beats = [Heartbeat(timeSinceSeriesStart: 0, precededByGap: false)]
    var time = 0.0
    for index in 0 ..< (beatCount - 1) {
        time += (index % 2 == 0 ? 800 : second) / 1000
        beats.append(Heartbeat(timeSinceSeriesStart: time, precededByGap: false))
    }
    return RMSSDCalculator.analyze(beats)
}

private func show(_ dates: [Date], _ scene: Scene) -> String {
    let formatter = DateFormatter()
    formatter.calendar = scene.calendar
    formatter.timeZone = scene.calendar.timeZone
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MM-dd HH:mm:ss"
    return "[" + dates.map { formatter.string(from: $0) }.joined(separator: ", ") + "]"
}

private func show(_ lines: [String]) -> String {
    lines.isEmpty ? "[]" : lines.map { "«\($0)»" }.joined(separator: " | ")
}

private func checkLines(_ t: TestRunner, _ actual: [String], _ expected: [String], _ what: String) {
    t.check(actual == expected, "\(what): получено \(show(actual)); ожидалось \(show(expected))")
}

private func ref(_ date: Date) -> ReadinessInput.SeriesRef {
    ReadinessInput.SeriesRef(id: UUID(), start: date)
}

/// Вход «только SDNN» из А-7: норма 14 дней D−20…D−7 (ln 3,6 и 3,8 через день),
/// текущее D−2, D−1, D со значением ln = 3,7 − 0,75·s, где s выборочное SD нормы.
private func sdnnOnlySamples(_ scene: Scene) -> [ReadinessInput.QuantitySample] {
    let s = (14 * 0.01 / 13).squareRoot()
    var samples: [ReadinessInput.QuantitySample] = []
    for (index, k) in (-20 ... -7).enumerated() {
        samples.append(.init(date: scene.at(k, 7), value: exp(index % 2 == 0 ? 3.6 : 3.8)))
    }
    for k in -2 ... 0 {
        samples.append(.init(date: scene.at(k, 7), value: exp(3.7 - 0.75 * s)))
    }
    return samples
}

private func assess(_ collected: ReadinessInput.Collected, _ scene: Scene) -> ReadinessResult {
    ReadinessCalculator.assess(day: scene.day, hrv: collected.hrv,
                               restingHeartRate: collected.restingHeartRate,
                               asleepIntervals: collected.asleepIntervals, calendar: scene.calendar)
}

// MARK: - Запуск

func runReadinessInputTests(_ t: TestRunner) {
    testSeriesChoice(t)
    testSleepInputs(t)
    testOrigins(t)
    testCollect(t)
    testFallbackEndToEnd(t)
    testNoData(t)
    testInputTexts(t)
}

// MARK: - А-1, А-2, А-3. Выбор серий

private func testSeriesChoice(_ t: TestRunner) {
    t.section("Вход готовности: какие серии ударов читать")
    let scene = Scene()

    // Утро до 12:00 строго, окна −36…0 (норма −36…−7, текущее −6…0).
    let wanted = [scene.at(-36, 0), scene.at(0, 8), scene.at(0, 11, 59, 59)]
    let series = [
        ref(scene.at(0, 8)), ref(scene.at(0, 11, 59, 59)), ref(scene.at(0, 12)),
        ref(scene.at(-36, 0)), ref(scene.at(-36, 23)), ref(scene.at(-37, 11)), ref(scene.at(1, 8)),
    ]
    let chosen = ReadinessInput.seriesToRead(series, day: scene.day, calendar: scene.calendar)
    t.check(chosen.map(\.start) == wanted,
            "из 7 серий выбраны три по возрастанию начала: получено \(show(chosen.map(\.start), scene)), ожидалось \(show(wanted, scene))")
    t.check(ReadinessInput.hrvDayRange() == -36 ... 0,
            "дни вариабельности при стандартных параметрах: получено \(ReadinessInput.hrvDayRange()), ожидалось -36...0")
    t.check(ReadinessInput.seriesToRead([], day: scene.day, calendar: scene.calendar).isEmpty, "пустой список серий: пусто")

    // Две серии с одним началом: порядок по строке id, а не по порядку входа.
    let low = ReadinessInput.SeriesRef(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, start: scene.at(0, 7))
    let high = ReadinessInput.SeriesRef(id: UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!, start: scene.at(0, 7))
    let tied = ReadinessInput.seriesToRead([high, low], day: scene.day, calendar: scene.calendar)
    let tiedBack = ReadinessInput.seriesToRead([low, high], day: scene.day, calendar: scene.calendar)
    t.check(tied == [low, high] && tiedBack == [low, high], "одно начало у двух серий: порядок по uuidString при любом порядке входа")

    // А-2. Час считается по календарю пользователя, а не по UTC.
    let afternoon = [ref(scene.at(0, 13))]
    let moscow = ReadinessInput.seriesToRead(afternoon, day: scene.day, calendar: scene.calendar)
    let utc = ReadinessInput.seriesToRead(afternoon, day: scene.day, calendar: makeCalendar("UTC"))
    t.check(moscow.isEmpty && utc.count == 1,
            "серия в 13:00 по Москве (10:00 UTC): с московским календарём выбрано \(moscow.count) (ожидалось 0), с календарём UTC \(utc.count) (ожидалось 1)")

    // А-3. Свои окна: текущее 3 дня (−2…0), норма 10 дней перед ним (−12…−3).
    var custom = ReadinessParameters.standard
    custom.hrvWindow = BaselineWindow(currentDays: 3, currentEndOffset: 0, minCurrentDays: 2, normDays: 10, minNormDays: 5)
    t.check(ReadinessInput.hrvDayRange(custom) == -12 ... 0,
            "свои окна: дни \(ReadinessInput.hrvDayRange(custom)), ожидалось -12...0")
    let edge = ReadinessInput.seriesToRead([ref(scene.at(-13, 8)), ref(scene.at(-12, 8))], day: scene.day,
                                           calendar: scene.calendar, parameters: custom)
    t.check(edge.map(\.start) == [scene.at(-12, 8)],
            "свои окна: серия D−12 выбрана, D−13 нет: получено \(show(edge.map(\.start), scene))")
}

// MARK: - А-4, А-5. Сон

private func testSleepInputs(_ t: TestRunner) {
    t.section("Вход готовности: сон")
    let scene = Scene()
    let start = ReadinessInput.sleepHistoryStart(for: scene.day, calendar: scene.calendar)
    t.check(start == scene.at(-2, 0),
            "начало чтения сна в Москве: получено \(show([start], scene)), ожидалось 11-20 00:00:00")

    // 29 марта 2026 в Берлине часы переводят вперёд: сутки длятся 23 ч.
    let berlin = Scene(zone: "Europe/Berlin", year: 2026, month: 3, dayOfMonth: 30, hour: 15)
    let berlinStart = ReadinessInput.sleepHistoryStart(for: berlin.day, calendar: berlin.calendar)
    let parts = berlin.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: berlinStart)
    let hours = berlin.calendar.startOfDay(for: berlin.day).timeIntervalSince(berlinStart) / 3600
    t.check(parts == DateComponents(year: 2026, month: 3, day: 28, hour: 0, minute: 0),
            "Берлин, D = 30 марта: начало чтения сна \(show([berlinStart], berlin)), ожидалось 03-28 00:00:00")
    // Точное равенство: обе даты целые секунды. Деление на 86 400 дало бы 48 ч.
    t.check(hours == 47, "от него до начала дня D: \(fmt(hours)) ч, ожидалось 47 (в день перевода часов 23 ч)")

    let spans = [
        ReadinessInput.SleepSpan(start: scene.at(-1, 23), end: scene.at(0, 3), isAsleep: true),
        ReadinessInput.SleepSpan(start: scene.at(0, 2), end: scene.at(0, 7), isAsleep: true),
        ReadinessInput.SleepSpan(start: scene.at(-1, 22), end: scene.at(0, 8), isAsleep: false),
        ReadinessInput.SleepSpan(start: scene.at(0, 4), end: scene.at(0, 4), isAsleep: true),
        ReadinessInput.SleepSpan(start: scene.at(0, 5), end: scene.at(0, 4), isAsleep: true),
    ]
    let intervals = ReadinessInput.asleepIntervals(spans)
    let expected = [DateInterval(start: scene.at(-1, 23), end: scene.at(0, 3)),
                    DateInterval(start: scene.at(0, 2), end: scene.at(0, 7))]
    t.check(intervals == expected,
            "из 5 интервалов (два сна, «в кровати», нулевой, перевёрнутый) осталось \(intervals.count) в порядке входа, ожидалось 2; аварии нет")
    let seconds = ReadinessDays.asleepSeconds(night: 0, intervals: intervals, day: scene.day, calendar: scene.calendar)
    // Объединение 23:00–07:00 это 8 ч; сумма дала бы 9 ч, с «в кровати» 10 ч.
    t.check(seconds == 28_800, "сон ночи D по этим интервалам: \(seconds.map { fmt($0, 6) } ?? "nil") с, ожидалось 28800 (8 ч)")
    t.check(ReadinessInput.asleepIntervals([]).isEmpty, "пустой список интервалов: пусто")
}

// MARK: - Источники

private func testOrigins(_ t: TestRunner) {
    t.section("Вход готовности: какому источнику верить")
    let scene = Scene()
    let origins: [(String, String?, SampleOrigin)] = [
        ("com.apple.health.EE83959D-D009-4BA0-83A5-2E5A1CC05FE6", "Watch5,9", .watch),
        ("com.apple.health.EE83959D-D009-4BA0-83A5-2E5A1CC05FE6", "iPhone15,4", .system),
        ("com.apple.health.EE83959D-D009-4BA0-83A5-2E5A1CC05FE6", nil, .system),
        ("com.apple.Health", "iPhone15,4", .other),
        ("com.example.sleep", "Watch5,9", .other),
    ]
    let wrong = origins.filter { SampleOrigin(bundleIdentifier: $0.0, productType: $0.1) != $0.2 }
    t.check(wrong.isEmpty, "часы, iPhone, без устройства, ручной ввод, чужое приложение на часах: неверно \(wrong.count) из 5")

    func preferred(_ items: [SampleOrigin], known: Bool = false) -> [SampleOrigin] {
        ReadinessInput.preferred(items, systemKnown: known) { $0 }
    }
    t.check(preferred([.other, .watch, .system, .other]) == [.watch, .system], "есть замеры Apple: чужие не берутся")
    t.check(preferred([.other, .other]) == [.other, .other], "замеров Apple нет: остаются чужие")
    t.check(preferred([.other], known: true).isEmpty, "за другой срок замеры Apple были: чужие не подмешиваются")

    func span(_ from: Date, _ to: Date, _ origin: SampleOrigin) -> ReadinessInput.SleepSpan {
        .init(start: from, end: to, isAsleep: true, origin: origin)
    }
    func hours(_ spans: [ReadinessInput.SleepSpan], night: Int = 0) -> Double? {
        let intervals = ReadinessInput.sleepIntervals(spans, day: scene.day, calendar: scene.calendar)
        return ReadinessDays.nightSleepSeconds(night: night, intervals: intervals, day: scene.day, calendar: scene.calendar)
            .map { $0 / 3600 }
    }
    let phone = span(scene.at(-1, 22), scene.at(0, 7), .system)            // 9 ч по расписанию
    let watch = span(scene.at(0, 0), scene.at(0, 6), .watch)               // 6 ч
    t.check(hours([phone, watch]) == 6, "часы 6 ч, iPhone 9 ч: верим часам, получено \(hours([phone, watch]).map { fmt($0) } ?? "нет")")
    let died = span(scene.at(-1, 23), scene.at(0, 1), .watch)
    t.check(hours([phone, died]) == 9, "часы сели через 2 ч: ночь от iPhone, 9 ч")
    t.check(hours([died]) == nil, "часы сели, больше никто не писал: данных нет")
    // Выбор по ночам: прошлую ночь записал только iPhone.
    let previous = span(scene.at(-2, 23), scene.at(-1, 6), .system)
    t.check(hours([phone, watch, previous]) == 6 && hours([phone, watch, previous], night: -1) == 7,
            "каждая ночь отдельно: эта от часов 6 ч, прошлая от iPhone 7 ч")
    let collected = ReadinessInput.collect(seriesFound: 0, series: [], sdnn: [], restingHeartRate: [],
                                           sleep: [phone, watch], day: scene.day, calendar: scene.calendar)
    t.check(collected.asleepIntervals == [DateInterval(start: watch.start, end: watch.end)] && collected.tally.asleepFound == 1,
            "сбор входов отдаёт расчёту только интервалы часов")
}

// MARK: - А-6. Сбор входов

private func testCollect(_ t: TestRunner) {
    t.section("Вход готовности: сбор замеров и счётчики")
    let scene = Scene()
    let reliable = alternatingReport()
    let unreliable = alternatingReport(beatCount: 6)
    t.info("надёжная серия: разностей \(reliable.differenceCount), RMSSD \(reliable.rmssdMs.map { fmt($0, 6) } ?? "nil") мс, isReliable \(reliable.isReliable)")
    t.info("ненадёжная серия: разностей \(unreliable.differenceCount), isReliable \(unreliable.isReliable)")
    t.check(reliable.isReliable && reliable.differenceCount == 39 && !unreliable.isReliable && unreliable.differenceCount == 4,
            "построение: 41 удар даёт надёжный отчёт с 39 разностями, 6 ударов ненадёжный с 4")

    let series = [
        ReadinessInput.SeriesOutcome(start: scene.at(0, 7), report: reliable),
        ReadinessInput.SeriesOutcome(start: scene.at(0, 7, 30), report: reliable),
        ReadinessInput.SeriesOutcome(start: scene.at(-1, 8), report: unreliable),
        ReadinessInput.SeriesOutcome(start: scene.at(-2, 8), report: nil),
        ReadinessInput.SeriesOutcome(start: scene.at(-3, 6), report: reliable),
    ]
    let sdnn: [ReadinessInput.QuantitySample] = [
        .init(date: scene.at(0, 6), value: 45), .init(date: scene.at(0, 18), value: 60),
        .init(date: scene.at(-1, 7), value: 0), .init(date: scene.at(-1, 7, 10), value: .nan),
        .init(date: scene.at(-40, 7), value: 50), .init(date: scene.at(-5, 9), value: 30),
    ]
    let resting: [ReadinessInput.QuantitySample] = [
        .init(date: scene.at(-1, 0), value: 55), .init(date: scene.at(-2, 0), value: 0),
        .init(date: scene.at(-3, 0), value: .nan), .init(date: scene.at(-4, 0), value: 58),
    ]
    let collected = ReadinessInput.collect(seriesFound: 9, series: series, sdnn: sdnn, restingHeartRate: resting,
                                           sleep: [], day: scene.day, calendar: scene.calendar)
    let expected = ReadinessInput.Tally(seriesFound: 9, seriesChosen: 5, seriesFailed: 1, seriesReliable: 3,
                                        seriesUnreliable: 1, rmssdDays: 2, sdnnFound: 6, sdnnUsable: 2, sdnnDays: 2,
                                        restingFound: 2, asleepFound: 0)
    t.check(collected.tally == expected, "счётчики: получено \(collected.tally); ожидалось \(expected)")

    let hrv = collected.hrv
    t.check(hrv.count == 7, "чтений вариабельности \(hrv.count), ожидалось 7 (3 по сериям и 4 SDNN)")
    if hrv.count == 7 {
        t.check(hrv.prefix(3).allSatisfy { $0.channel == rmssdBackground }
                    && hrv.prefix(3).map(\.date) == [scene.at(0, 7), scene.at(0, 7, 30), scene.at(-3, 6)],
                "первые три чтения: канал RMSSD, фоновые, даты начала надёжных серий в порядке входа")
        // Допуск 1e-9: значение проходит через корень и логарифм, ошибка порядка 1e-15.
        for reading in hrv.prefix(3) {
            t.checkClose(reading.lnValue, log(50), tolerance: 1e-9, "ln RMSSD надёжной серии (ln 50 = 3,912023)")
        }
        t.check(hrv.suffix(4).allSatisfy { $0.channel == sdnnBackground }
                    && hrv.suffix(4).map(\.date) == [scene.at(0, 6), scene.at(0, 18), scene.at(-40, 7), scene.at(-5, 9)],
                "следующие четыре: канал SDNN, фоновые, образцы 45, 60, 50 и 30 мс в порядке входа (0 и NaN отброшены)")
        t.checkClose(hrv[3].lnValue, log(45), tolerance: 1e-9, "ln первого SDNN (ln 45 = 3,806662)")
        t.checkClose(hrv[3].lnValue, 3.806662, tolerance: 1e-6, "то же число, записанное от руки")
        t.checkClose(hrv[0].lnValue, 3.912023, tolerance: 1e-6, "ln 50, записанный от руки")
    }
    t.check(!hrv.contains { $0.channel.context == .breathing }, "условия «Дыхание» нет ни у одного чтения")
    t.check(collected.restingHeartRate == [RestingHeartRateReading(date: scene.at(-1, 0), bpm: 55),
                                           RestingHeartRateReading(date: scene.at(-4, 0), bpm: 58)],
            "пульс покоя: остались 55 и 58 с датами образцов (0 и NaN отброшены)")

    let empty = ReadinessInput.collect(seriesFound: 0, series: [], sdnn: [], restingHeartRate: [], sleep: [],
                                       day: scene.day, calendar: scene.calendar)
    let zero = ReadinessInput.Tally(seriesFound: 0, seriesChosen: 0, seriesFailed: 0, seriesReliable: 0,
                                    seriesUnreliable: 0, rmssdDays: 0, sdnnFound: 0, sdnnUsable: 0, sdnnDays: 0,
                                    restingFound: 0, asleepFound: 0)
    t.check(empty.tally == zero && empty.hrv.isEmpty && empty.restingHeartRate.isEmpty && empty.asleepIntervals.isEmpty,
            "пустые входы: все счётчики 0, массивы пусты")
}

// MARK: - А-7. Запасной вход насквозь

private func testFallbackEndToEnd(_ t: TestRunner) {
    t.section("Вход готовности: запасной вход SDNN насквозь до индекса")
    let scene = Scene()
    let sdnn = sdnnOnlySamples(scene)

    // Среднее нормы 3,7; выборочное SD s = √(14·0,01/13) = 0,103775; текущее 3,7 − 0,75·s,
    // значит z = −0,75: между −1 и −0,5, жёлтая зона.
    let collected = ReadinessInput.collect(seriesFound: 0, series: [], sdnn: sdnn, restingHeartRate: [], sleep: [],
                                           day: scene.day, calendar: scene.calendar)
    let result = assess(collected, scene)
    t.check(result.status == .zone(.yellow) && result.loadMultiplier == 0.75,
            "только SDNN: статус \(result.status), множитель \(result.loadMultiplier); ожидались жёлтая зона и 0,75")
    t.check(result.hrv.channel == sdnnBackground, "канал: \(String(describing: result.hrv.channel)); ожидался SDNN, фоновые")
    // Допуск 1e-6: z проходит через exp, log, сумму 14 чисел и корень; ошибка порядка 1e-13.
    t.checkClose(result.hrv.baseline?.deviationSD ?? .nan, -0.75, tolerance: 1e-6, "отклонение от нормы, SD")
    var reasonsOK = result.reasons.count == 4
    if reasonsOK {
        if case .hrvBelowNorm = result.reasons[0] {} else { reasonsOK = false }
        reasonsOK = reasonsOK && Array(result.reasons[1...]) == [.hrvFallbackSDNN, .restingHRNotEnoughData, .sleepNoData]
    }
    t.check(reasonsOK, "причины: \(result.reasons.map(\.text)); ожидались «ниже нормы», «по SDNN», «пульс: мало данных», «сон: нет данных»")

    // Свой RMSSD есть только в 5 днях нормы: его норма набирается, считаем по SDNN.
    let few = (-20 ... -16).map { ReadinessInput.SeriesOutcome(start: scene.at($0, 7), report: alternatingReport()) }
    let withFew = assess(ReadinessInput.collect(seriesFound: 5, series: few, sdnn: sdnn, restingHeartRate: [], sleep: [],
                                                day: scene.day, calendar: scene.calendar), scene)
    t.check(withFew.hrv.channel == sdnnBackground && withFew.status == .zone(.yellow),
            "RMSSD только в 5 днях нормы: канал остался SDNN (\(String(describing: withFew.hrv.channel))), зона жёлтая")

    // Свой RMSSD во всех 17 днях: норма через день 50 и 60 мс, текущее 50 мс.
    // Среднее логарифмов нормы посередине между ln 50 и ln 60, половина расстояния h;
    // SD = h·√(14/13), текущее ниже среднего на h, значит z = −√(13/14) = −0,963624.
    var full: [ReadinessInput.SeriesOutcome] = []
    for (index, k) in (-20 ... -7).enumerated() {
        full.append(.init(start: scene.at(k, 7), report: alternatingReport(second: index % 2 == 0 ? 850 : 860)))
    }
    for k in -2 ... 0 {
        full.append(.init(start: scene.at(k, 7), report: alternatingReport()))
    }
    let withFull = assess(ReadinessInput.collect(seriesFound: 17, series: full, sdnn: sdnn, restingHeartRate: [], sleep: [],
                                                 day: scene.day, calendar: scene.calendar), scene)
    t.check(withFull.hrv.channel == rmssdBackground && !withFull.reasons.contains(.hrvFallbackSDNN),
            "RMSSD во всех 17 днях: выбран свой RMSSD (\(String(describing: withFull.hrv.channel))), причины «по SDNN» нет")
    t.checkClose(withFull.hrv.baseline?.deviationSD ?? .nan, -(13.0 / 14).squareRoot(), tolerance: 1e-9,
                 "отклонение по RMSSD (−√(13/14))")
}

// MARK: - А-8. Нет данных

private func testNoData(_ t: TestRunner) {
    t.section("Вход готовности: данных нет")
    let scene = Scene()
    let collected = ReadinessInput.collect(seriesFound: 0, series: [], sdnn: [], restingHeartRate: [], sleep: [],
                                           day: scene.day, calendar: scene.calendar)
    let result = assess(collected, scene)
    t.check(result.status == .insufficientData && result.loadMultiplier == 1.0
                && result.reasons == [.hrvNoData, .restingHRNotEnoughData, .sleepNoData],
            "статус \(result.status), множитель \(result.loadMultiplier), причины \(result.reasons.map(\.text)); ожидались «мало данных», 1,0 и три причины «нет данных»")
    let missing = ReadinessInput.missingLines(collected.tally)
    t.check(missing.count == 5 && missing.last?.hasPrefix("Нет данных или нет доступа") == true,
            "чего не хватает: строк \(missing.count), ожидалось 5 (четыре пустых входа и строка про доступ)")
    checkLines(t, ReadinessInput.preliminaryNotes(result),
               ["Пороги зон и множители взяты из литературы и по вашим данным ещё не настроены.",
                "Замеров вариабельности нет: личную норму считать не из чего."],
               "почему предварительный")
}

// MARK: - А-9. Тексты

private func testInputTexts(_ t: TestRunner) {
    t.section("Вход готовности: тексты экрана")
    let scene = Scene()

    let titles: [(HRVChannel?, String)] = [
        (rmssdBackground, "RMSSD по сериям ударов (свой расчёт), фоновые замеры"),
        (HRVChannel(metric: .rmssd, context: .breathing), "RMSSD по сериям ударов (свой расчёт), сеансы «Дыхание»"),
        (sdnnBackground, "SDNN от Apple (запасной вход), фоновые замеры"),
        (HRVChannel(metric: .sdnn, context: .breathing), "SDNN от Apple (запасной вход), сеансы «Дыхание»"),
        (nil, "Замеров вариабельности нет"),
    ]
    for (channel, expected) in titles {
        let text = ReadinessInput.channelTitle(channel)
        t.check(text == expected, "название входа: получено «\(text)», ожидалось «\(expected)»")
    }

    let loads: [(Double, String)] = [
        (1.0, "Вес по плану"), (0.75, "Вес на штанге × 0,75 (минус 25 %)"),
        (0.5, "Вес на штанге × 0,5 (минус 50 %)"), (0.9, "Вес на штанге × 0,9 (минус 10 %)"),
        (1.1, "Вес на штанге × 1,1 (плюс 10 %)"), (.nan, "?"), (0, "?"), (-1, "?"), (.infinity, "?"),
    ]
    for (multiplier, expected) in loads {
        let text = ReadinessInput.loadText(multiplier: multiplier)
        t.check(text == expected, "вес при множителе \(multiplier): получено «\(text)», ожидалось «\(expected)»")
    }

    // Результат А-7: норма exp(3,7) = 40,447 мс, текущее exp(3,7 − 0,077831) = 37,42 мс.
    let window = ReadinessParameters.standard.hrvWindow
    let fallback = assess(ReadinessInput.collect(seriesFound: 0, series: [], sdnn: sdnnOnlySamples(scene),
                                                 restingHeartRate: [], sleep: [], day: scene.day, calendar: scene.calendar), scene)
    checkLines(t, ReadinessInput.hrvLines(fallback.hrv, window: window),
               ["Норма: 40,4 мс (дней с замерами 14 из 30)", "Текущее: 37,4 мс (дней с замерами 3 из 7)",
                "Отклонение: -0,75 SD"],
               "строки вариабельности")
    checkLines(t, ReadinessInput.hrvLines(HRVFactor(channel: nil, baseline: nil, zone: nil), window: window), [],
               "строки вариабельности без нормы")

    let tally = ReadinessInput.Tally(seriesFound: 9, seriesChosen: 5, seriesFailed: 1, seriesReliable: 3,
                                     seriesUnreliable: 1, rmssdDays: 2, sdnnFound: 6, sdnnUsable: 2, sdnnDays: 2,
                                     restingFound: 2, asleepFound: 0)
    checkLines(t, ReadinessInput.tallyLines(tally),
               ["Серии ударов: найдено 9, утренних за период 5, не прочитано 1, надёжных 3, ненадёжных 1, дней с замерами 2",
                "SDNN: образцов 6, утренних за период 2, дней с замерами 2",
                "Пульс покоя: значений 2",
                "Сон: интервалов 0"],
               "счётчики текстом")

    let access = "Нет данных или нет доступа: «Здоровье» не сообщает приложению, запрещено ли чтение. "
        + "Доступ проверяется в приложении «Здоровье», в списке приложений с доступом к данным."
    var present = tally
    present.asleepFound = 3
    checkLines(t, ReadinessInput.missingLines(present), [], "чего не хватает, когда всё есть")
    var noSeries = present
    noSeries.seriesFound = 0
    noSeries.seriesReliable = 0
    checkLines(t, ReadinessInput.missingLines(noSeries), ["Серий ударов нет", access], "нет только серий")
    var noReliable = present
    noReliable.seriesReliable = 0
    checkLines(t, ReadinessInput.missingLines(noReliable), ["Серии ударов есть, но надёжных утренних замеров нет"],
               "серии есть, надёжных нет")

    let thresholds = "Пороги зон и множители взяты из литературы и по вашим данным ещё не настроены."
    let background = "Все замеры считаются фоновыми: отличать сеанс «Дыхание» приложение пока не умеет."
    checkLines(t, ReadinessInput.preliminaryNotes(fallback),
               [thresholds, "Личная норма посчитана по 14 дням из 30 и ещё уточняется.",
                "Использован запасной вход SDNN от Apple: зоны в литературе описаны для RMSSD.", background],
               "предварительный: запасной вход, норма 14 из 30")

    // Чтения RMSSD строятся напрямую: здесь проверяются тексты, перевод отчётов проверен выше.
    func readings(normDays: ClosedRange<Int>) -> [HRVReading] {
        var result: [HRVReading] = []
        for (index, k) in normDays.enumerated() {
            result.append(HRVReading(date: scene.at(k, 7), channel: rmssdBackground, lnValue: index % 2 == 0 ? 3.6 : 3.8))
        }
        for k in -2 ... 0 {
            result.append(HRVReading(date: scene.at(k, 7), channel: rmssdBackground, lnValue: 3.7))
        }
        return result
    }
    let calibrating = ReadinessCalculator.assess(day: scene.day, hrv: readings(normDays: -16 ... -7), restingHeartRate: [],
                                                 asleepIntervals: [], calendar: scene.calendar)
    checkLines(t, ReadinessInput.preliminaryNotes(calibrating),
               [thresholds, "Личная норма набирается: дней с утренними замерами 10 из 14 нужных.", background],
               "предварительный: норма набирается")
    let complete = ReadinessCalculator.assess(day: scene.day, hrv: readings(normDays: -36 ... -7), restingHeartRate: [],
                                              asleepIntervals: [], calendar: scene.calendar)
    checkLines(t, ReadinessInput.preliminaryNotes(complete), [thresholds, background],
               "предварительный: норма 30 дней по своему RMSSD")
}
