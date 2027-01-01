import Foundation

// Проверки графиков и состояний «Сегодня».
//
// Обстановка: Europe/Moscow, день D = 23.12.2026, утро 08:00, канал RMSSD фоновый.
// Замеры задаются сразу логарифмами по формуле от номера дня, поэтому каждая точка графика
// известна заранее. Допуск 1e-9: ответ это прямая формула, остаётся ошибка округления Double.

private let tolerance = 1e-9
private let rmssd = HRVChannel(metric: .rmssd, context: .background)
private let sdnn = HRVChannel(metric: .sdnn, context: .background)

private struct Scene {
    let calendar: Calendar
    let day: Date

    init(zone: String = "Europe/Moscow", _ year: Int = 2026, _ month: Int = 12, _ dayOfMonth: Int = 23) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        self.calendar = calendar
        day = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: 9))!
    }

    /// Момент дня D+k по календарю, а не через 86 400 с.
    func at(_ k: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(byAdding: DateComponents(day: k, hour: hour, minute: minute), to: calendar.startOfDay(for: day))!
    }

    func midnight(_ month: Int, _ dayOfMonth: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: dayOfMonth))!
    }

    /// Один замер в 08:00 каждого дня из списка.
    func hrv(_ days: some Sequence<Int>, channel: HRVChannel = rmssd, hour: Int = 8,
             _ value: (Int) -> Double) -> [HRVReading] {
        days.map { HRVReading(date: at($0, hour), channel: channel, lnValue: value($0)) }
    }

    func resting(_ days: some Sequence<Int>, _ value: (Int) -> Double) -> [RestingHeartRateReading] {
        days.map { RestingHeartRateReading(date: at($0, 0, 30), bpm: value($0)) }
    }

    /// Сон `hours` часов до 07:00 дня k.
    func night(_ k: Int, hours: Double) -> DateInterval {
        DateInterval(start: at(k, 7).addingTimeInterval(-hours * 3600), end: at(k, 7))
    }

    func assess(_ hrv: [HRVReading], _ resting: [RestingHeartRateReading] = [], _ sleep: [DateInterval] = []) -> ReadinessResult {
        ReadinessCalculator.assess(day: day, hrv: hrv, restingHeartRate: resting, asleepIntervals: sleep, calendar: calendar)
    }

    func history(_ hrv: [HRVReading], _ resting: [RestingHeartRateReading] = [], _ sleep: [DateInterval] = [],
                 canRebuildPastZones: Bool = true) -> ReadinessHistory {
        ReadinessHistory.make(day: day, result: assess(hrv, resting, sleep), hrv: hrv, restingHeartRate: resting,
                              asleepIntervals: sleep, canRebuildPastZones: canRebuildPastZones, calendar: calendar)
    }
}

/// Дневной логарифм п. 1-4: прогрессия с шагом 0,01.
private func progression(_ k: Int) -> Double { 4 + 0.01 * Double(k) }

/// Дневной логарифм п. 7-8: ровная норма 4 ± 0,1, последние 8 дней ниже.
private func dropping(_ k: Int) -> Double { k >= -7 ? 3.8 : (k.isMultiple(of: 2) ? 3.9 : 4.1) }

private func worstError(_ actual: [Int: Double], _ expected: (Int) -> Double) -> Double {
    actual.map { abs($0.value - expected($0.key)) }.max() ?? .infinity
}

func runReadinessHistoryTests(_ t: TestRunner) {
    variabilityTests(t)
    restingTests(t)
    sleepTests(t)
    weekZoneTests(t)
    readingTests(t)
    selectionTests(t)
    panelTests(t)
    reasonTests(t)
    rangeTests(t)
    emptyTests(t)
}

// MARK: - 1-4. Вариабельность

private func variabilityTests(_ t: TestRunner) {
    t.section("График: вариабельность")
    let scene = Scene()
    let readings = scene.hrv(-42 ... 0, progression)
    let result = scene.assess(readings)
    guard let series = scene.history(readings).series[.variability] else {
        t.check(false, "ряд вариабельности есть")
        return
    }

    let days = Set(-13 ... 0)
    t.check(Set(series.daily.keys) == days && Set(series.average.keys) == days, "дни и среднее: все 14 дней −13…0")
    let dotError = worstError(series.daily) { exp(progression($0)) }
    t.check(dotError <= tolerance, "значение дня k это exp(4 + 0,01k): наибольшая ошибка \(fmt(dotError))")
    // Среднее семи членов прогрессии равно среднему члену, то есть дню k − 3.
    let lineError = worstError(series.average) { exp(progression($0 - 3)) }
    t.check(lineError <= tolerance, "среднее в день k это exp(4 + 0,01(k − 3)): наибольшая ошибка \(fmt(lineError))")
    t.checkClose(series.average[0] ?? .nan, exp(result.hrv.baseline?.currentMean ?? .nan), tolerance: tolerance,
                 "последнее среднее равно числу, по которому посчитана зона")

    // Норма −36…−7: 30 членов прогрессии, середина −21,5, SD = 0,01·sqrt(30·31/12).
    let sd = 0.01 * (30.0 * 31 / 12).squareRoot()
    t.checkClose(series.band?.low ?? .nan, exp(3.785 - 0.5 * sd), tolerance: tolerance, "нижний край полосы, мс")
    t.checkClose(series.band?.high ?? .nan, exp(3.785 + 0.5 * sd), tolerance: tolerance, "верхний край полосы, мс")

    // Без дней −12…−6 в семидневном окне меньше трёх замеров ровно при k = −8…−4.
    let gap = scene.history(scene.hrv((-42 ... 0).filter { !(-12 ... -6).contains($0) }, progression)).series[.variability]
    t.check(gap?.averageSegments == [Array(-13 ... -9), Array(-3 ... 0)],
            "пропуск дней −12…−6: пунктир из двух кусков \(gap?.averageSegments ?? [])")
    t.check(gap?.dailySegments == [[-13], Array(-5 ... 0)],
            "в пропущенные дни точек нет, одиночный день остаётся точкой \(gap?.dailySegments ?? [])")

    let noise = scene.hrv(-42 ... 0, channel: sdnn) { _ in 5 } + scene.hrv(-42 ... 0, hour: 20) { _ in 2 }
    t.check(scene.history(readings + noise).series[.variability] == series,
            "SDNN и вечерние RMSSD с другими значениями ряд не меняют")
    t.check(scene.history(scene.hrv(-42 ... 0, channel: sdnn, progression)).series[.variability]?.daily == series.daily,
            "только SDNN: ряд строится по нему, как и зона")
}

// MARK: - 5. Пульс покоя

private func restingTests(_ t: TestRunner) {
    t.section("График: пульс покоя")
    let scene = Scene()
    // День −6 без значения, в день −2 два значения, в день −4 добавлены ноль и NaN.
    var readings = scene.resting((-42 ... -1).filter { $0 != -6 && $0 != -2 }) { $0.isMultiple(of: 2) ? 54 : 56 }
    readings += [50, 60].map { RestingHeartRateReading(date: scene.at(-2, 3), bpm: $0) }
    readings += [0, .nan].map { RestingHeartRateReading(date: scene.at(-4, 3), bpm: $0) }
    let result = scene.assess([], readings)
    let series = scene.history([], readings).series[.restingHeartRate]
    t.checkClose(series?.daily[-2] ?? .nan, 55, tolerance: tolerance, "50 и 60 в один день, уд/мин")
    t.checkClose(series?.daily[-4] ?? .nan, 54, tolerance: tolerance, "ноль и NaN пропущены, уд/мин")
    t.check(series?.dailySegments == [Array(-13 ... -7), Array(-5 ... -1)], "день −6 без значения: разрыв")
    t.check(series?.lastDay == -1, "сегодня значения нет: последний день −1")
    t.check(series?.average.isEmpty == true, "среднего у пульса на графике нет")
    let baseline = result.restingHeartRate.baseline
    t.checkClose(series?.band?.low ?? .nan, (baseline.normMean ?? .nan) - (baseline.normSD ?? .nan), tolerance: tolerance,
                 "нижний край полосы: норма − 1 SD")
    t.checkClose(series?.band?.high ?? .nan, (baseline.normMean ?? .nan) + (baseline.normSD ?? .nan), tolerance: tolerance,
                 "верхний край полосы: норма + 1 SD")

    // Вариабельность готова, а пульс появился недавно: в его норме дни −13…−4, их 10 из 14.
    // Среднее по ним уже считается, но сравнивать с ним ещё нельзя.
    let recent = scene.resting(-13 ... -1) { $0.isMultiple(of: 2) ? 54 : 56 }
    let unready = scene.assess(scene.hrv(-42 ... 0, dropping), recent).restingHeartRate.baseline
    let young = scene.history(scene.hrv(-42 ... 0, dropping), recent)
    let pulse = young.series[.restingHeartRate]
    t.check(unready.normDays == 10 && unready.normMean != nil && pulse?.daily.count == 13
        && pulse?.band == nil && pulse?.caption() == "личной нормы пока нет",
        "в норме пульса 10 дней из 14: линия есть, полосы нет, подпись «\(pulse?.caption() ?? "")»")
    t.check(young.series[.variability]?.band != nil, "у готовой вариабельности на том же экране полоса есть")
    let fewMornings = scene.history(scene.hrv(-15 ... 0, progression)).series[.variability]
    t.check(fewMornings?.average[0] != nil && fewMornings?.band == nil, "в норме вариабельности 9 дней из 14: среднее есть, полосы нет")
}

// MARK: - 6. Сон

private func sleepTests(_ t: TestRunner) {
    t.section("График: сон")
    let scene = Scene()
    let intervals = [
        DateInterval(start: scene.at(-1, 23), end: scene.at(0, 7)),
        DateInterval(start: scene.at(0, 0), end: scene.at(0, 7)),
        // Ночь −13 (на 10 декабря) начата вечером 9 декабря.
        DateInterval(start: scene.at(-14, 23), end: scene.at(-13, 6)),
    ]
    let series = scene.history([], [], intervals).series[.sleep]
    t.checkClose(series?.daily[0] ?? .nan, 8, tolerance: tolerance, "23:00-07:00 и 00:00-07:00 от двух источников, ч")
    t.checkClose(series?.daily[-13] ?? .nan, 7, tolerance: tolerance, "ночь −13, начатая 9 декабря в 23:00, ч")
    t.check(series.map { Set($0.daily.keys) } == [-13, 0], "ночей без интервалов в ряду нет")
    t.check(series?.band == MetricBand(low: 7, high: nil), "полоса от 7 ч вверх без верхнего края")
    t.check(ReadinessHistory.sleepStart(for: scene.day, calendar: scene.calendar) == scene.midnight(12, 9),
            "сон читается с 9 декабря 00:00")
    let berlin = Scene(zone: "Europe/Berlin", 2026, 3, 30)
    t.check(ReadinessHistory.sleepStart(for: berlin.day, calendar: berlin.calendar) == berlin.midnight(3, 16),
            "Берлин, внутри перевод часов 29 марта: сон с 16 марта 00:00")
}

// MARK: - 7-8. Зоны недели

private func weekZoneTests(_ t: TestRunner) {
    t.section("Зоны прошлых дней")
    let scene = Scene()
    let readings = scene.hrv(-42 ... 0, dropping)
    let expected: [Int: ReadinessZone] = [0: .red, -1: .red, -2: .red, -3: .red, -4: .red, -5: .yellow, -6: .yellow]
    let zones = scene.history(readings).zones
    t.check(zones == expected, "спад вариабельности с дня −7: "
        + zones.keys.sorted().map { "\($0) \(zones[$0]!.code)" }.joined(separator: ", "))
    // Отклонения посчитаны руками: норма дней −1…−6 это 15 пар 3,9 и 4,1.
    let sd = 0.1 * (30.0 / 29).squareRoot()
    for (k, mean) in [(-1, 3.8), (-4, 27.1 / 7), (-6, 27.5 / 7)] {
        let past = ReadinessCalculator.assess(day: scene.at(k, 9), hrv: readings, restingHeartRate: [],
                                              asleepIntervals: [], calendar: scene.calendar)
        t.checkClose(past.hrv.baseline?.deviationSD ?? .nan, (mean - 4) / sd, tolerance: tolerance, "отклонение дня \(k), SD")
    }

    t.check(scene.history(readings, canRebuildPastZones: false).zones == [0: .red],
            "прошлое прочитано не полностью: есть только сегодняшняя зона")
    // У дня 0 в норме дни −20…−7, их ровно 14; у дня −1 только 13.
    let short = scene.history(scene.hrv(-20 ... 0, dropping)).zones
    t.check(short[0] != nil && short[-1] == nil, "21 утро: у сегодня в норме 14 дней и зона есть, у вчера 13 и зоны нет")

    // Вариабельность всю неделю в норме, прошлые дни меняют только сон или пульс.
    let steady = scene.hrv(-42 ... 0) { $0 >= -6 ? 4 : ($0.isMultiple(of: 2) ? 3.9 : 4.1) }
    func check(_ zones: [Int: ReadinessZone], yellow: Set<Int>, _ what: String) {
        let expected = Dictionary(uniqueKeysWithValues: (-6 ... 0).map { ($0, yellow.contains($0) ? ReadinessZone.yellow : .green) })
        t.check(zones == expected, "\(what): жёлтые дни \(zones.filter { $0.value == .yellow }.keys.sorted())")
    }
    check(scene.history(steady).zones, yellow: [], "ровная вариабельность без сна и пульса")
    // Одна ночь до 6 ч опускает зелёную зону (день −3), вторая подряд тоже (день −2).
    let sleep = (-7 ... 0).map { scene.night($0, hours: $0 == -3 || $0 == -2 ? 5.5 : 8) }
    check(scene.history(steady, [], sleep).zones, yellow: [-3, -2], "короткие ночи −3 и −2")
    // Норма пульса 55 ± 1,017. День смотрит на три дня до себя: у дня −1 это 54, 56 и 62,
    // среднее 57,3 (+2,3 SD), у дня 0 среднее 60 (+4,9 SD), у дня −2 ещё 55,3 (+0,3 SD).
    let resting = scene.resting(-42 ... -1) { $0 >= -2 ? 62 : ($0.isMultiple(of: 2) ? 54 : 56) }
    check(scene.history(steady, resting).zones, yellow: [-1, 0], "пульс повышен в дни −2 и −1")
}

// MARK: - 9-10. Что читать

private func readingTests(_ t: TestRunner) {
    t.section("Чтение для истории")
    let scene = Scene()
    t.check(ReadinessHistory.readingStart(for: scene.day, calendar: scene.calendar) == scene.midnight(11, 11),
            "замеры читаются с 11 ноября 00:00 (D−42)")
    let moments = [scene.at(0, 8), scene.at(-36, 8), scene.at(-37, 8), scene.at(-40, 20), scene.at(-42, 8), scene.at(-43, 8)]
    let refs = moments.map { ReadinessInput.SeriesRef(id: UUID(), start: $0) }
    let extra = ReadinessHistory.extraSeriesToRead(refs, day: scene.day, calendar: scene.calendar)
    t.check(extra.map(\.start) == [scene.at(-42, 8), scene.at(-37, 8)],
            "дополнительно читаются только утра −42 и −37: выбрано \(extra.count)")
    let main = ReadinessInput.seriesToRead(refs, day: scene.day, calendar: scene.calendar)
    t.check(Set(main.map(\.id)).isDisjoint(with: extra.map(\.id)), "ни одна серия не читается дважды")

    let resting: (Int) -> Double = { $0.isMultiple(of: 2) ? 54 : 56 }
    let short = scene.assess(scene.hrv(-36 ... 0, dropping), scene.resting(-36 ... -1, resting))
    let long = scene.assess(scene.hrv(-42 ... 0, dropping), scene.resting(-42 ... -1, resting))
    t.check(short == long, "итог на сегодня по данным с D−36 и с D−42 одинаковый")
}

// MARK: - 11-12. Выбор дня и тренировки

private func selectionTests(_ t: TestRunner) {
    t.section("График: выбор дня")
    let cases: [(Double, Int?)] = [(-3.4, -3), (-20, -13), (2, 0), (.nan, nil), (-.infinity, nil), (-1e300, -13)]
    for (x, day) in cases {
        let got = ReadinessHistory.dayNumber(at: x, in: -13 ... 0)
        t.check(got == day, "положение \(fmt(x)): день \(got.map(String.init) ?? "нет")")
    }
    t.check(ReadinessHistory.dayNumber(at: -20, in: -6 ... 0) == -6, "на короткой оси левее края это её первый день")
    // Размах данных с полосой 40…60, запас 10 % с каждой стороны.
    let series = MetricSeries(metric: .variability, daily: [0: 40], average: [0: 50], band: MetricBand(low: 45, high: 60))
    t.checkClose(series.scale?.lowerBound ?? .nan, 38, tolerance: tolerance, "низ шкалы")
    t.checkClose(series.scale?.upperBound ?? .nan, 62, tolerance: tolerance, "верх шкалы")
    // Наименьший размах 10 уд/мин и запас по 10 %: 55 ± 6. Те же 12 уд/мин для 54 и 56.
    func pulse(_ daily: [Int: Double]) -> MetricSeries { MetricSeries(metric: .restingHeartRate, daily: daily, average: [:], band: nil) }
    for daily in [[0: 55.0], [-1: 54, 0: 56]] {
        let scale = pulse(daily).scale
        t.checkClose(scale?.lowerBound ?? .nan, 49, tolerance: tolerance, "малый разброс, точек \(daily.count): низ шкалы")
        t.checkClose(scale?.upperBound ?? .nan, 61, tolerance: tolerance, "малый разброс, точек \(daily.count): верх шкалы")
    }
    // Размах 20 больше наименьшего: 50…70 и по 2 сверху и снизу.
    let wide = pulse([-1: 50, 0: 70]).scale
    t.checkClose(wide?.lowerBound ?? .nan, 48, tolerance: tolerance, "большой разброс: низ шкалы")
    t.checkClose(wide?.upperBound ?? .nan, 72, tolerance: tolerance, "большой разброс: верх шкалы")

    let hrvScale = MetricSeries(metric: .variability, daily: [0: 50], average: [:], band: nil).scale
    t.checkClose(hrvScale?.lowerBound ?? .nan, 38, tolerance: tolerance, "вариабельность: размах не меньше 20 мс")
    let sleepScale = MetricSeries(metric: .sleep, daily: [0: 8], average: [:], band: nil).scale
    t.checkClose(sleepScale?.lowerBound ?? .nan, 6.8, tolerance: tolerance, "сон: размах не меньше 2 ч")
    // Среднее ниже всех видимых дней (в него вошли дни левее оси): пунктир не уходит за край.
    let lowAverage = MetricSeries(metric: .variability, daily: [-1: 60, 0: 60], average: [-1: 40, 0: 60], band: nil).scale
    t.checkClose(lowAverage?.lowerBound ?? .nan, 38, tolerance: tolerance, "шкала учитывает и среднее")

    let labels = pulse([-4: 66, -3: 58, -2: 63, -1: 66, 0: 54]).extremes
    t.check(labels?.highest == -1 && labels?.lowest == 0, "подписаны последний из двух дней с 66 и день с 54")
    t.check(pulse([0: 55]).extremes == nil && pulse([-1: 55, 0: 55]).extremes == nil, "одно или одинаковые значения не подписываются")
    t.check(pulse([-1: 55.1, 0: 55.4]).extremes == nil, "55,1 и 55,4 дали бы две подписи «55»: их нет")

    let scene = Scene()
    let dates = [scene.at(0, 23), scene.at(-6, 0, 10), scene.at(-7, 23, 50), scene.at(1, 1)]
    let days = ReadinessHistory.trainingDays(dates, now: scene.day, calendar: scene.calendar)
    t.check(days == [0, -6], "тренировки сегодня в 23:00 и в день −6 попали в неделю, день −7 и завтра нет: \(days.sorted())")
}

// MARK: - 13. Состояния

private func panelTests(_ t: TestRunner) {
    t.section("Состояния готовности на «Сегодня»")
    let scene = Scene()
    let zoneResult = scene.assess(scene.hrv(-42 ... 0, dropping))
    let noData = scene.assess([])
    // 7 последних утр и 9 в норме.
    let gathering = scene.assess(scene.hrv(-15 ... 0, progression))
    // Норма готова, но последние дни пустые.
    let fewRecent = scene.assess(scene.hrv(-36 ... -7, progression))

    func resolve(available: Bool = true, loading: Bool = false, access: String? = nil, errors: [String] = [],
                 _ result: ReadinessResult?) -> TodayPanel {
        let readiness = TodayReadiness(result: result, startedAt: result == nil ? nil : scene.day,
                                       now: scene.day, calendar: scene.calendar)
        return TodayPanel.resolve(isHealthAvailable: available, isLoading: loading, accessError: access,
                                  readErrors: errors, readiness: readiness, result: result, early: nil)
    }
    let cases: [(TodayPanel, TodayPanel, String)] = [
        (resolve(available: false, zoneResult), .unavailable, "«Здоровья» нет на устройстве"),
        (resolve(zoneResult), .zone(.red), "зона на сегодня есть"),
        (resolve(loading: true, zoneResult), .zone(.red), "обновление идёт, прежняя зона остаётся"),
        (resolve(access: "нет доступа", zoneResult), .zone(.red), "обновление не удалось, прежняя зона остаётся"),
        (resolve(gathering), .gathering(days: 9, required: 14), "норма набирается, 9 из 14"),
        (resolve(errors: ["Серии ударов: сбой"], noData), .failed("Серии ударов: сбой"), "замеров нет из-за ошибки чтения"),
        (resolve(noData), .noZone(.hrvNoData), "замеров нет, ошибок нет"),
        (resolve(errors: ["Сон: сбой"], fewRecent), .noZone(.hrvTooFewRecent(days: 0, required: 3)),
         "мало замеров за неделю: ошибка сна причину не заменяет"),
        (resolve(loading: true, access: "нет доступа", nil), .loading, "первая загрузка"),
        (resolve(access: "нет доступа", nil), .failed("нет доступа"), "доступ не получен"),
        (resolve(nil), .notCalculated, "ещё не считали"),
    ]
    for (actual, expected, what) in cases {
        t.check(actual == expected, "\(what): \(actual)")
    }

    // Графики видны и без зоны, но не там, где показывать нечего.
    let charts: [(TodayPanel, Bool)] = [
        (.zone(.green), true), (.gathering(days: 5, required: 14), true), (.noZone(.hrvNoData), true),
        (.unavailable, false), (.failed("сбой"), false), (.loading, false), (.notCalculated, false),
    ]
    for (panel, expected) in charts {
        t.check(panel.showsChart == expected, "графики \(expected ? "видны" : "скрыты"): \(panel)")
    }

    // Норма не готова (5 дней), за последнюю неделю всего 2 замера: линии сегодня нет, есть точки.
    let sparse = scene.hrv(-12 ... -8, progression) + scene.hrv(-3 ... -3, progression) + scene.hrv(-1 ... -1, progression)
    let result = scene.assess(sparse)
    t.check(resolve(result) == .gathering(days: 5, required: 14), "мало замеров: \(resolve(result))")
    let series = ReadinessHistory.make(day: scene.day, result: result, hrv: sparse, restingHeartRate: [],
                                       asleepIntervals: [], canRebuildPastZones: true, calendar: scene.calendar)
        .series[.variability]
    t.check(series?.band == nil, "полосы нормы нет")
    t.check(series?.daily.keys.sorted() == [-12, -11, -10, -9, -8, -3, -1], "точки замеров есть и без зоны")
    // exp(4 − 0,01) = 54,05.
    t.check(series?.valueText(on: -1) == "54 мс", "день с замером: \(series?.valueText(on: -1) ?? "ряда нет")")
    t.check(series?.valueText(on: 0) == "нет данных", "день без замера: \(series?.valueText(on: 0) ?? "ряда нет")")
    // Утром намерили 64, среднее за неделю 67: рядом со словом «сегодня» стоит 64.
    let both = MetricSeries(metric: .variability, daily: [-1: 74, 0: 64], average: [-1: 68, 0: 67], band: nil)
    t.check(both.valueText(on: 0) == "64 мс", "над графиком замер дня, а не среднее: \(both.valueText(on: 0))")
    // Среднее есть и в день без замера, но выбирается день, в который замер был.
    let withAverage = MetricSeries(metric: .variability, daily: [-9: 50, -4: 52], average: [-3: 51], band: nil)
    t.check(withAverage.initialDay == -4, "выбран последний день с замером, а не со средним: \(withAverage.initialDay)")
}

// MARK: - Ось дней

private func rangeTests(_ t: TestRunner) {
    t.section("График: сколько дней на оси")
    let scene = Scene()
    func range(_ hrv: [HRVReading], _ resting: [RestingHeartRateReading] = [], _ sleep: [DateInterval] = []) -> ClosedRange<Int> {
        scene.history(hrv, resting, sleep).visibleRange
    }
    t.check(range([]) == -6 ... 0, "данных нет: неделя")
    t.check(range(scene.hrv(-3 ... 0, progression), scene.resting(-4 ... 0) { _ in 60 }) == -6 ... 0, "пять дней данных: неделя")
    t.check(range(scene.hrv(-3 ... 0, progression), scene.resting(-8 ... 0) { _ in 60 }) == -8 ... 0,
            "у пульса девять дней: ось от его первого дня, одна на все показатели")
    t.check(range([], [], [scene.night(-10, hours: 7)]) == -10 ... 0, "только сон десять ночей назад")
    t.check(range(scene.hrv(-42 ... 0, progression)) == -13 ... 0, "данных много: 14 дней, не больше")
    // Дни −19…−15 на график не попадают, но среднее по ним есть ещё в дни −13…−11.
    t.check(range(scene.hrv(-19 ... -15, progression)) == -13 ... 0, "одно среднее без замеров на оси тоже видно")
    // По дням −19…−17 среднее есть только в день −13, линии из одной точки нет: рисовать нечего.
    let lonely = scene.history(scene.hrv(-19 ... -17, progression))
    t.check(lonely.series[.variability]?.average.count == 1 && lonely.series[.variability]?.scale == nil
        && lonely.visibleRange == -6 ... 0, "одиночное среднее: «данных нет», а не пустой график")
}

// MARK: - 14. Причины, черты, слова

private func reasonTests(_ t: TestRunner) {
    t.section("Причины и показатели на «Сегодня»")
    let scene = Scene()
    let good = scene.hrv(-36 ... 0) { $0 >= -6 ? 4 : ($0.isMultiple(of: 2) ? 3.9 : 4.1) }
    // Норма 4 ± 0,1017: сдвиг недели на −0,075 это −0,74 SD, жёлтая.
    let low = scene.hrv(-36 ... 0) { $0 >= -6 ? 3.925 : ($0.isMultiple(of: 2) ? 3.9 : 4.1) }
    func nights(_ last: Double, _ previous: Double = 8) -> [DateInterval] {
        [scene.night(0, hours: last), scene.night(-1, hours: previous)]
    }
    let resting = scene.resting(-36 ... -1) { $0 >= -3 ? 62 : ($0.isMultiple(of: 2) ? 54 : 56) }

    let sleptWell = ReadinessReason.sleepEnough(seconds: 8 * 3600)
    let rested = scene.assess(good, [], nights(8))
    t.check(rested.status == .zone(.green) && rested.mainReasons == [rested.reasons[0], sleptWell],
            "зелёная: вариабельность и сон")
    let noSleep = scene.assess(good)
    t.check(noSleep.mainReasons == [noSleep.reasons[0]], "зелёная без данных о сне: только вариабельность")
    let tired = scene.assess(good, [], nights(5, 5))
    let twoShort = ReadinessReason.sleepDeprivedTwoNights(lastSeconds: 5 * 3600, previousSeconds: 5 * 3600)
    t.check(tired.status == .zone(.yellow) && tired.mainReasons == [twoShort],
            "жёлтая из-за двух коротких ночей: только сон")
    let lowered = scene.assess(low, [], nights(8))
    t.check(lowered.status == .zone(.yellow) && lowered.mainReasons == [lowered.reasons[0]],
            "жёлтая из-за вариабельности, сон хороший: только вариабельность")
    let pulse = scene.assess(low, resting, nights(8))
    t.check(pulse.status == .zone(.red) && pulse.mainReasons == [pulse.reasons[0], pulse.reasons[1]],
            "красная из-за вариабельности и пульса: обе причины, без сна")
    let fallen = scene.assess(scene.hrv(-36 ... 0, dropping), [], nights(8))
    var isVariabilityOnly = false
    if case .hrvFarBelowNorm? = fallen.mainReasons.first { isVariabilityOnly = fallen.mainReasons.count == 1 }
    t.check(fallen.status == .zone(.red) && isVariabilityOnly, "красная из-за одной вариабельности: только она")

    // Запасной вход SDNN добавляет четвёртую причину между вариабельностью и пульсом.
    let spare = scene.hrv(-36 ... 0, channel: sdnn) { $0 >= -6 ? 4 : ($0.isMultiple(of: 2) ? 3.9 : 4.1) }
    let spareGreen = scene.assess(spare, [], nights(8))
    t.check(spareGreen.reasons.count == 4 && spareGreen.status == .zone(.green)
        && spareGreen.mainReasons == [spareGreen.reasons[0], sleptWell], "SDNN, зелёная: вариабельность и сон")
    let sparePulse = scene.assess(spare, resting, nights(8))
    var isPulseOnly = false
    if case .restingHRElevated? = sparePulse.mainReasons.first { isPulseOnly = sparePulse.mainReasons.count == 1 }
    t.check(sparePulse.status == .zone(.yellow) && isPulseOnly, "SDNN, жёлтая из-за пульса: только пульс")
    t.check(scene.assess(spare, [], nights(5, 5)).mainReasons == [twoShort], "SDNN, жёлтая из-за сна: только сон")

    for (hours, zone) in [(8.0, ReadinessZone.green), (6.5, .green), (6, .yellow)] {
        t.check(scene.assess(good, [], nights(hours)).indicatorZone(.sleep) == zone, "черта сна при \(fmt(hours)) ч: \(zone.code)")
    }
    t.check(noSleep.indicatorZone(.sleep) == nil && noSleep.indicatorValue(.sleep) == nil, "сна нет: черта серая, числа нет")
    t.check(pulse.indicatorZone(.restingHeartRate) == .yellow, "черта повышенного пульса жёлтая")
    t.check(scene.assess(good, scene.resting(-36 ... -1) { $0.isMultiple(of: 2) ? 54 : 56 }).indicatorZone(.restingHeartRate) == .green,
            "черта обычного пульса зелёная")
    t.check(noSleep.indicatorZone(.restingHeartRate) == nil, "черта пульса без нормы серая")
    t.check(lowered.indicatorZone(.variability) == .yellow, "черта вариабельности: её зона")
    t.checkClose(rested.indicatorValue(.variability) ?? .nan, exp(4), tolerance: tolerance, "HRV за 7 дней, мс")
    t.checkClose(pulse.indicatorValue(.restingHeartRate) ?? .nan, 62, tolerance: tolerance, "пульс за 3 дня, уд/мин")

    let weights: [(String, String)] = [
        (TodayPanel.weightText(multiplier: 1, isLightened: false), "Веса по плану"),
        (TodayPanel.weightText(multiplier: 0.75, isLightened: true), "Вес примерно на 25 % ниже плана"),
        (TodayPanel.weightText(multiplier: 0.75, isLightened: false), "Вес меньше уже не сделать"),
        (TodayPanel.weightText(multiplier: .nan, isLightened: true), "Веса по плану"),
        (ReadinessZone.green.dayWord, "По плану"),
        (ReadinessZone.yellow.dayWord, "Полегче"),
        (ReadinessZone.red.dayWord, "Лучше отдохнуть"),
        (TodayPanel.dayText("19 декабря", zone: .yellow, hasTraining: true), "19 декабря: полегче, была тренировка"),
        (TodayPanel.dayText("18 декабря", zone: nil, hasTraining: false), "18 декабря: зоны нет"),
        (ReadinessMetric.variability.valueText(45.6), "46 мс"),
        (ReadinessMetric.restingHeartRate.valueText(56.2), "56 уд/мин"),
        (ReadinessMetric.sleep.valueText(7.5), "7 ч 30 мин"),
        (MetricSeries(metric: .variability, daily: [0: 45], average: [-1: 44, 0: 45], band: MetricBand(low: 40, high: 50)).caption(),
         "пунктир: среднее за 7 дней, ваша норма 40-50"),
        (MetricSeries(metric: .variability, daily: [0: 45], average: [-1: 44, 0: 45], band: nil).caption(),
         "пунктир: среднее за 7 дней, личной нормы пока нет"),
        (MetricSeries(metric: .variability, daily: [0: 45], average: [0: 45], band: nil).caption(), "личной нормы пока нет"),
        (MetricSeries(metric: .variability, daily: [0: 45.6], average: [:], band: nil).labelText(on: 0) ?? "нет", "46"),
        (MetricSeries(metric: .sleep, daily: [0: 7.5], average: [:], band: nil).labelText(on: 0) ?? "нет", "7 ч 30 мин"),
        (MetricSeries(metric: .sleep, daily: [0: 7.5], average: [:], band: nil).labelText(on: -1) ?? "нет", "нет"),
        (MetricSeries(metric: .restingHeartRate, daily: [:], average: [:], band: MetricBand(low: 53.1, high: 57.8)).caption(),
         "ваша норма 53-58"),
        (MetricSeries(metric: .restingHeartRate, daily: [:], average: [:], band: nil).caption(), "личной нормы пока нет"),
        (MetricSeries(metric: .sleep, daily: [:], average: [:], band: nil).caption(), "нужно от 7 часов"),
    ]
    for (actual, expected) in weights {
        t.check(actual == expected, "текст: «\(actual)»")
    }
}

// MARK: - Пустые входы

private func emptyTests(_ t: TestRunner) {
    t.section("График без данных")
    let history = Scene().history([])
    t.check(history.zones.isEmpty, "пустые входы: зон нет")
    for metric in ReadinessMetric.allCases {
        let series = history.series[metric]
        t.check(series?.daily.isEmpty == true && series?.average.isEmpty == true && series?.dailySegments.isEmpty == true
            && series?.lastDay == nil && series?.scale == nil, "\(metric.rawValue): ряд пуст, шкалы нет")
    }
    t.check(history.series[.variability]?.band == nil && history.series[.restingHeartRate]?.band == nil, "без нормы полос нет")
}
