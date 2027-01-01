import Foundation

// Сбор входов индекса готовности на краю приложения.
//
// Экран «Готовность» читает из HealthKit серии ударов, SDNN, пульс покоя и сон, а индекс
// считает `ReadinessCalculator.assess`. Между ними стоит перевод: какие серии вообще читать,
// как образец превратить в `HRVReading`, какие стадии сна считать сном. Это чистая логика,
// поэтому она здесь и проверяется самотестом, а не лежит в коде экрана, который без Xcode
// не собирается. Порогов, окон и формул индекса здесь нет: окна берутся из параметров расчёта.

/// Сбор входов индекса готовности на краю приложения и тексты экрана «Готовность».
enum ReadinessInput {
    /// Серия ударов без самих ударов: по ней решается, читать ли удары.
    struct SeriesRef: Sendable, Equatable {
        var id: UUID
        var start: Date
    }

    /// Что вышло из чтения одной серии. report == nil: удары серии не прочитались.
    struct SeriesOutcome: Sendable {
        var start: Date
        var report: RMSSDReport?
    }

    /// Числовой образец HealthKit: SDNN в мс или пульс покоя в уд/мин. date: начало образца.
    struct QuantitySample: Sendable, Equatable {
        var date: Date
        var value: Double
    }

    /// Интервал сна одного источника. isAsleep: стадия относится ко сну (asleep*),
    /// а не «в кровати» или «бодрствование».
    struct SleepSpan: Sendable, Equatable {
        var start: Date
        var end: Date
        var isAsleep: Bool
        var origin = SampleOrigin.watch
    }

    /// Счётчики для раздела «Данные за период»: по ним видно, какой вход пуст и почему.
    struct Tally: Sendable, Codable, Equatable {
        /// Серий в ответе HealthKit за период.
        var seriesFound: Int
        /// Утренних в окнах вариабельности (сколько читали).
        var seriesChosen: Int
        /// Удары не прочитались (report == nil).
        var seriesFailed: Int
        var seriesReliable: Int
        /// Прочитана, но отчёт ненадёжен или логарифма нет.
        var seriesUnreliable: Int
        /// Разных дней среди надёжных серий.
        var rmssdDays: Int
        var sdnnFound: Int
        /// Конечное > 0, утро, день в окнах вариабельности.
        var sdnnUsable: Int
        /// Разных дней среди годных SDNN.
        var sdnnDays: Int
        /// Конечных > 0.
        var restingFound: Int
        /// Интервалов сна после отбора.
        var asleepFound: Int
    }

    /// Готовые входы `ReadinessCalculator.assess` и счётчики.
    struct Collected: Sendable {
        var hrv: [HRVReading]
        var restingHeartRate: [RestingHeartRateReading]
        var asleepIntervals: [DateInterval]
        var tally: Tally
    }

    // MARK: - Какие замеры нужны индексу

    /// Номера дней, которые нужны вариабельности: от начала окна нормы до конца окна
    /// текущего значения (при стандартных параметрах −36…0).
    static func hrvDayRange(_ parameters: ReadinessParameters = .standard) -> ClosedRange<Int> {
        parameters.hrvWindow.normRange.lowerBound ... parameters.hrvWindow.currentRange.upperBound
    }

    /// Попадёт ли замер с таким началом в расчёт вариабельности: утро и день в окнах.
    /// Те же два правила применяет сам расчёт (`ReadinessDays.dailyMeans` и окна нормы);
    /// здесь они нужны заранее, чтобы не читать удары серий, которые расчёт выбросит.
    static func isUsableHRVMoment(_ date: Date, day: Date, calendar: Calendar,
                                  parameters: ReadinessParameters = .standard) -> Bool {
        ReadinessDays.isMorning(date, calendar: calendar)
            && hrvDayRange(parameters).contains(ReadinessDays.dayOffset(of: date, from: day, calendar: calendar))
    }

    /// Снят ли замер после начала тренировки того же дня. Такой замер говорит о самой нагрузке,
    /// а не о том, как человек восстановился к утру: с ним обновление после тренировки понижало
    /// бы зону из-за неё самой. Правило одно для всех дней, и в норме, и в текущем значении.
    static func isAfterTraining(_ date: Date, trainingStarts: [Date], calendar: Calendar) -> Bool {
        trainingStarts.contains { $0 <= date && calendar.isDate($0, inSameDayAs: date) }
    }

    /// Последний замер, который вошёл в расчёт: того канала, по которому считали, утренний, в окнах.
    static func lastHRV(_ readings: [HRVReading], channel: HRVChannel?, day: Date, calendar: Calendar,
                        parameters: ReadinessParameters = .standard) -> Date? {
        readings
            .filter { $0.channel == channel && isUsableHRVMoment($0.date, day: day, calendar: calendar, parameters: parameters) }
            .map(\.date).max()
    }

    /// Серии, удары которых стоит читать. Порядок по началу, при равенстве по строке id:
    /// HealthKit порядок не обещает, а счётчик «прочитано N из M» должен идти одинаково.
    static func seriesToRead(_ series: [SeriesRef], day: Date, calendar: Calendar, trainingStarts: [Date] = [],
                             parameters: ReadinessParameters = .standard) -> [SeriesRef] {
        series
            .filter {
                isUsableHRVMoment($0.start, day: day, calendar: calendar, parameters: parameters)
                    && !isAfterTraining($0.start, trainingStarts: trainingStarts, calendar: calendar)
            }
            .sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    /// С какого момента читать сон: начало дня D−2. Ночь D−1 начинается не раньше D−2 12:00,
    /// поэтому двух дней хватает и не нужно тащить стадии сна за весь период нормы.
    /// Через календарь, а не через 2 · 86 400 с: в день перевода часов сутки длятся 23 или 25 ч.
    static func sleepHistoryStart(for day: Date, calendar: Calendar) -> Date {
        guard let start = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: day)) else {
            preconditionFailure("Календарь не смог отсчитать дни назад")
        }
        return start
    }

    /// Интервалы сна для расчёта: только сон и только с положительной длительностью.
    /// Отбор до создания `DateInterval`: его инициализатор аварийно завершает программу
    /// при end < start, а такой образец в чужих данных исключить нельзя.
    /// Какому источнику верить, решает `sleepIntervals`, пересечения снимает `IntervalUnion`.
    static func asleepIntervals(_ spans: [SleepSpan]) -> [DateInterval] {
        spans
            .filter { $0.isAsleep && $0.end > $0.start }
            .map { DateInterval(start: $0.start, end: $0.end) }
    }

    /// Переводит прочитанное в типы расчёта и считает, чего сколько нашлось.
    ///
    /// Условие замера у всех чтений `.background`: отличать сеанс «Дыхание» от фоновой серии
    /// мы не умеем (не подтверждено), а разметка наугад развела бы замеры по разным нормам
    /// неверно. В `hrv` идут все годные замеры, в том числе вечерние и вне окон: отсеивать
    /// их дело расчёта, второе правило отбора здесь могло бы с ним разойтись. Замеры после
    /// тренировки отсеиваются здесь: о тренировках расчёт не знает.
    ///
    /// - Parameters:
    ///   - seriesFound: сколько серий вернул HealthKit (до отбора утренних).
    ///   - trainingStarts: начала тренировок из записей с часов.
    static func collect(seriesFound: Int, series: [SeriesOutcome], sdnn: [QuantitySample],
                        restingHeartRate: [QuantitySample], sleep: [SleepSpan],
                        day: Date, calendar: Calendar, trainingStarts: [Date] = [],
                        parameters: ReadinessParameters = .standard) -> Collected {
        precondition(parameters.isValid, "Неверные параметры индекса готовности")

        var hrv: [HRVReading] = []
        var failed = 0
        var unreliable = 0
        var rmssdDays: Set<Int> = []
        for outcome in series where !isAfterTraining(outcome.start, trainingStarts: trainingStarts, calendar: calendar) {
            guard let report = outcome.report else {
                failed += 1
                continue
            }
            guard let reading = HRVReading.rmssd(report, date: outcome.start, context: .background) else {
                unreliable += 1
                continue
            }
            hrv.append(reading)
            rmssdDays.insert(ReadinessDays.dayOffset(of: outcome.start, from: day, calendar: calendar))
        }
        let reliable = hrv.count

        var sdnnUsable = 0
        var sdnnDays: Set<Int> = []
        for sample in sdnn where !isAfterTraining(sample.date, trainingStarts: trainingStarts, calendar: calendar) {
            guard let reading = HRVReading.sdnn(milliseconds: sample.value, date: sample.date,
                                                context: .background) else { continue }
            hrv.append(reading)
            if isUsableHRVMoment(sample.date, day: day, calendar: calendar, parameters: parameters) {
                sdnnUsable += 1
                sdnnDays.insert(ReadinessDays.dayOffset(of: sample.date, from: day, calendar: calendar))
            }
        }

        let resting = restingHeartRate
            .filter { $0.value.isFinite && $0.value > 0 }
            .map { RestingHeartRateReading(date: $0.date, bpm: $0.value) }
        let asleep = sleepIntervals(sleep, day: day, calendar: calendar)

        let tally = Tally(seriesFound: seriesFound, seriesChosen: series.count, seriesFailed: failed,
                          seriesReliable: reliable, seriesUnreliable: unreliable, rmssdDays: rmssdDays.count,
                          sdnnFound: sdnn.count, sdnnUsable: sdnnUsable, sdnnDays: sdnnDays.count,
                          restingFound: resting.count, asleepFound: asleep.count)
        return Collected(hrv: hrv, restingHeartRate: resting, asleepIntervals: asleep, tally: tally)
    }

    // MARK: - Тексты

    /// Какой вход вариабельности использован: показатель и условие замера.
    static func channelTitle(_ channel: HRVChannel?) -> String {
        guard let channel else { return "Замеров вариабельности нет" }
        let metric: String
        switch channel.metric {
        case .rmssd: metric = "RMSSD по сериям ударов (свой расчёт)"
        case .sdnn: metric = "SDNN от Apple (запасной вход)"
        }
        let context: String
        switch channel.context {
        case .background: context = "фоновые замеры"
        case .breathing: context = "сеансы «Дыхание»"
        }
        return "\(metric), \(context)"
    }

    /// Что множитель значит для веса на штанге: «Вес на штанге × 0,75 (минус 25 %)».
    static func loadText(multiplier: Double) -> String {
        // Верхняя граница защищает Int(...) ниже от переполнения.
        guard multiplier.isFinite, multiplier > 0, multiplier < 1e6 else { return "?" }
        if abs(multiplier - 1) < 1e-9 { return "Вес по плану" }
        let percent = Int((abs(1 - multiplier) * 100).rounded())
        let sign = multiplier < 1 ? "минус" : "плюс"
        return "Вес на штанге × \(trimmed(multiplier)) (\(sign) \(percent) %)"
    }

    /// Строки раздела «Вариабельность»: норма, текущее значение и отклонение.
    ///
    /// Норма и текущее хранятся как средние логарифмов; обратно в мс переводит exp,
    /// то есть показывается среднее геометрическое (оно чуть меньше обычного среднего).
    static func hrvLines(_ factor: HRVFactor, window: BaselineWindow) -> [String] {
        guard let baseline = factor.baseline else { return [] }
        var lines: [String] = []
        if let mean = baseline.normMean {
            lines.append("Норма: \(milliseconds(lnValue: mean)) (дней с замерами \(baseline.normDays) из \(window.normDays))")
        }
        if let mean = baseline.currentMean {
            lines.append("Текущее: \(milliseconds(lnValue: mean)) (дней с замерами \(baseline.currentDays) из \(window.currentDays))")
        }
        if let deviation = baseline.deviationSD {
            lines.append("Отклонение: \(comma(String(format: "%+.2f", deviation))) SD")
        }
        return lines
    }

    /// Ровно четыре строки: что нашлось по каждому входу.
    static func tallyLines(_ tally: Tally) -> [String] {
        [
            "Серии ударов: найдено \(tally.seriesFound), утренних за период \(tally.seriesChosen), "
                + "не прочитано \(tally.seriesFailed), надёжных \(tally.seriesReliable), "
                + "ненадёжных \(tally.seriesUnreliable), дней с замерами \(tally.rmssdDays)",
            "SDNN: образцов \(tally.sdnnFound), утренних за период \(tally.sdnnUsable), "
                + "дней с замерами \(tally.sdnnDays)",
            "Пульс покоя: значений \(tally.restingFound)",
            "Сон: интервалов \(tally.asleepFound)",
        ]
    }

    /// Чего не хватает. HealthKit не говорит приложению, запрещено ли чтение, поэтому
    /// пустой вход честно называется «нет данных или нет доступа».
    static func missingLines(_ tally: Tally) -> [String] {
        var empty: [String] = []
        if tally.seriesFound == 0 { empty.append("Серий ударов нет") }
        if tally.sdnnFound == 0 { empty.append("Значений SDNN нет") }
        if tally.restingFound == 0 { empty.append("Пульса покоя нет") }
        if tally.asleepFound == 0 { empty.append("Интервалов сна нет") }

        var lines: [String] = []
        // Серии есть, значит доступ к ним есть: это уже не вопрос разрешения.
        if tally.seriesFound > 0 && tally.seriesReliable == 0 {
            lines.append("Серии ударов есть, но надёжных утренних замеров нет")
        }
        lines += empty
        if !empty.isEmpty {
            lines.append("Нет данных или нет доступа: «Здоровье» не сообщает приложению, запрещено ли чтение. "
                + "Доступ проверяется в приложении «Здоровье», в списке приложений с доступом к данным.")
        }
        return lines
    }

    /// Почему индекс предварительный. Порядок: пороги, состояние личной нормы,
    /// запасной вход, условие замера.
    static func preliminaryNotes(_ result: ReadinessResult,
                                 parameters: ReadinessParameters = .standard) -> [String] {
        var notes = ["Пороги зон и множители взяты из литературы и по вашим данным ещё не настроены."]
        let window = parameters.hrvWindow
        if let baseline = result.hrv.baseline {
            if baseline.status == .calibrating {
                notes.append("Личная норма набирается: дней с утренними замерами \(baseline.normDays) "
                    + "из \(window.minNormDays) нужных.")
            } else if baseline.normDays < window.normDays {
                notes.append("Личная норма посчитана по \(baseline.normDays) дням из \(window.normDays) "
                    + "и ещё уточняется.")
            }
        } else {
            notes.append("Замеров вариабельности нет: личную норму считать не из чего.")
        }
        if let channel = result.hrv.channel {
            if channel.metric == .sdnn {
                notes.append("Использован запасной вход SDNN от Apple: зоны в литературе описаны для RMSSD.")
            }
            notes.append("Все замеры считаются фоновыми: отличать сеанс «Дыхание» приложение пока не умеет.")
        }
        return notes
    }

    // MARK: - Запись чисел

    /// Русская запись: запятая вместо точки (String(format:) без локали даёт точку).
    private static func comma(_ text: String) -> String {
        text.replacingOccurrences(of: ".", with: ",")
    }

    /// Два знака без хвостовых нулей: 0,75; 0,5; 1,1.
    private static func trimmed(_ x: Double) -> String {
        var text = String(format: "%.2f", x)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return comma(text)
    }

    /// exp(среднего логарифма) в мс с одним знаком.
    private static func milliseconds(lnValue: Double) -> String {
        let value = exp(lnValue)
        guard value.isFinite else { return "? мс" }
        return comma(String(format: "%.1f", value)) + " мс"
    }
}
