import Foundation

/// Проверки формата записи тренировки (Shared/Recording).
/// Вызывается из main.swift одной строкой.
func runRecordingTests(_ t: TestRunner) {
    recordingFormatTests(t)
    recordingSampleRateTests(t)
    recordingWriterTests(t)
}

// MARK: - Общие для трёх файлов проверок значения и помощники

/// Значения, общие для всех групп: один и тот же сеанс, чтобы ожидания
/// можно было пересчитать вручную.
enum RecordingFixtures {
    static let sessionID = UUID(uuidString: "AB12CD34-5678-4ABC-9DEF-0123456789AB")!
    /// 2026-11-22 15:05:31.25 UTC (посчитано `date -u -j -f ... +%s`).
    static let start = Date(timeIntervalSince1970: 1795359931.25)
    /// systemUptime в момент начала сеанса.
    static let uptime = 37770.5
    static let moscow = TimeZone(identifier: "Europe/Moscow")!
    static let newYork = TimeZone(identifier: "America/New_York")!
    static let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    static let utc = TimeZone(identifier: "UTC")!
}

/// Проверяет, что `body` бросает ровно ошибку `expected`, и печатает,
/// что получено.
func recordingExpectError<E: Error & Equatable>(_ t: TestRunner, _ description: String,
                                                expected: E, _ body: () throws -> Void) {
    do {
        try body()
        t.check(false, "\(description): ошибки не было, ожидалось \(expected)")
    } catch let error as E {
        t.check(error == expected, "\(description): получено \(error), ожидалось \(expected)")
    } catch {
        t.check(false, "\(description): получено \(error), ожидалось \(expected)")
    }
}

/// Случайная строка движения: ua из нормального распределения с σ = 0,5 g,
/// g равномерно в [-1, 1), rr из нормального с σ = 2 рад/с.
func recordingRandomMotionRow(_ rng: inout SeededRandom, t: Double) -> Recording.MotionRow {
    let ua = (0..<3).map { _ in rng.gaussian(sigma: 0.5) }
    let g = (0..<3).map { _ in Double.random(in: -1..<1, using: &rng) }
    let rr = (0..<3).map { _ in rng.gaussian(sigma: 2) }
    return Recording.MotionRow(t: t, uaX: ua[0], uaY: ua[1], uaZ: ua[2],
                               gX: g[0], gY: g[1], gZ: g[2],
                               rrX: rr[0], rrY: rr[1], rrZ: rr[2])
}

/// Наибольшая ошибка по каждому из 10 столбцов motion.csv (t и 9 значений).
/// Пропавшее значение (nil вместо числа) считается бесконечной ошибкой.
func recordingMotionColumnErrors(_ original: [Recording.MotionRow],
                                 _ parsed: [Recording.MotionRow]) -> [Double] {
    var worst = Array(repeating: 0.0, count: 10)
    for (a, b) in zip(original, parsed) {
        let lhs: [Double?] = [a.t, a.uaX, a.uaY, a.uaZ, a.gX, a.gY, a.gZ, a.rrX, a.rrY, a.rrZ]
        let rhs: [Double?] = [b.t, b.uaX, b.uaY, b.uaZ, b.gX, b.gY, b.gZ, b.rrX, b.rrY, b.rrZ]
        for column in 0..<10 {
            let error: Double
            if let x = lhs[column], let y = rhs[column] {
                error = abs(x - y)
            } else {
                error = .infinity
            }
            worst[column] = max(worst[column], error)
        }
    }
    return worst
}

/// Допуск при чтении обратно: половина шага округления плюс запас 1e-9 на
/// ошибку умножения и разбора Double (для |x| ≤ 7200 она меньше 1e-11).
func recordingRoundTripTolerance(decimals: Int) -> Double {
    0.5 * pow(10, -Double(decimals)) + 1e-9
}

/// Проверка ошибок чтения обратно по столбцам motion.csv.
func recordingCheckMotionErrors(_ t: TestRunner, _ errors: [Double], _ label: String) {
    let names = Recording.MotionRow.header
    for (column, error) in errors.enumerated() {
        let decimals = column == 0 ? Recording.Decimals.time : Recording.Decimals.motion
        let tolerance = recordingRoundTripTolerance(decimals: decimals)
        t.check(error <= tolerance,
                "\(label), \(names[column]): наибольшая ошибка \(fmt(error, 3)) ≤ \(fmt(tolerance, 3))")
    }
}

/// meta.json для проверок: сеанс из RecordingFixtures, час длиной.
func recordingTestMeta(files: [Recording.FileInfo], motionRate: Recording.SampleRateSummary?) -> Recording.Meta {
    Recording.Meta(
        formatVersion: Recording.formatVersion,
        sessionID: RecordingFixtures.sessionID,
        folderName: Recording.sessionFolderName(start: RecordingFixtures.start,
                                                sessionID: RecordingFixtures.sessionID,
                                                timeZone: RecordingFixtures.moscow),
        timeZoneIdentifier: "Europe/Moscow",
        startAnchor: Recording.ClockAnchor(unixTimeS: 1795359931.25, systemUptimeS: 37770.5),
        endAnchor: Recording.ClockAnchor(unixTimeS: 1795363531.25, systemUptimeS: 41370.5),
        firstMotionLatencyS: 0.012,
        deviceModel: "Watch5,9",
        osVersion: "10.6.2",
        appVersion: "0.1 (1)",
        requestedMotionHz: 100,
        motionRate: motionRate,
        batteryStart: 0.85,
        batteryEnd: nil,
        batchedAccelerometerSupported: false,
        batchedDeviceMotionSupported: false,
        files: files
    )
}

/// `\r` и `\n` видимыми, чтобы текст CSV помещался в одну строку вывода.
func recordingVisible(_ text: String) -> String {
    text.replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n")
}

// MARK: - Группы А-Д и Ж

func recordingFormatTests(_ t: TestRunner) {
    recordingNumberChecks(t)
    recordingCSVTextChecks(t)
    recordingParseErrorChecks(t)
    recordingTimeAndNameChecks(t)
    recordingMetaChecks(t)
    recordingCompletenessChecks(t)
}

/// Строка CSV для одной строки данных (nil, если строку нельзя записать).
fileprivate func recordingCSVText<R: Recording.Row>(_ row: R) -> String? {
    row.csvFields().map(Recording.csvLine)
}

fileprivate func recordingNumberChecks(_ t: TestRunner) {
    t.section("Запись: числа с фиксированным числом знаков")
    // Ожидания выведены по правилу: модуль·10^d, округление к ближайшему
    // (половина от нуля), точка перед последними d цифрами.
    let cases: [(Double?, Int, String)] = [
        (0.5, 4, "0.5000"),
        (-0.12345678, 4, "-0.1235"),
        (1.0 / 3, 4, "0.3333"),
        (0, 4, "0.0000"),
        (-0.00004, 4, "0.0000"),
        (-3, 1, "-3.0"),
        (5, 0, "5"),
        (7200, 6, "7200.000000"),
        (12345.6789012, 6, "12345.678901"),
        // Половины на точно представимых в Double числах: от нуля.
        (0.125, 2, "0.13"),
        (-0.125, 2, "-0.13"),
        (72.25, 1, "72.3"),
        // Нет значения: пустое поле.
        (nil, 4, ""),
        (.nan, 4, ""),
        (.infinity, 4, ""),
        (-.infinity, 4, ""),
        (1e20, 4, ""),
    ]
    for (value, decimals, expected) in cases {
        let text = Recording.formatFixed(value, decimals: decimals)
        let shown = value.map { "\($0)" } ?? "nil"
        t.check(text == expected, "formatFixed(\(shown), \(decimals)) = «\(text)», ожидалось «\(expected)»")
    }

    t.section("Запись: туда-обратно 2000 случайных строк движения")
    var rng = SeededRandom(seed: 101)
    let rows = (0..<2000).map { _ in
        recordingRandomMotionRow(&rng, t: Double.random(in: 0..<7200, using: &rng))
    }
    do {
        let parsed = try Recording.parseCSV(Recording.MotionRow.self, from: Recording.csvData(rows))
        t.check(parsed.count == rows.count, "прочитано строк: \(parsed.count), ожидалось \(rows.count)")
        let errors = recordingMotionColumnErrors(rows, parsed)
        t.info("Наибольшие ошибки по столбцам: " + errors.map { fmt($0, 3) }.joined(separator: ", "))
        recordingCheckMotionErrors(t, errors, "туда-обратно")
    } catch {
        t.check(false, "туда-обратно: ошибка разбора \(error)")
    }

    t.section("Запись: независимость от локали")
    let locale = Locale.current
    t.info("Локаль процесса: \(locale.identifier), её десятичный разделитель «\(locale.decimalSeparator ?? "?")»")
    t.check(Double("0.5") == 0.5, "Double(\"0.5\") = 0.5: разбор с точкой работает при любой локали")
    t.check(Double("0,5") == nil, "Double(\"0,5\") = nil: запятая как разделитель не принимается")
}

fileprivate func recordingCSVTextChecks(_ t: TestRunner) {
    t.section("CSV: экранирование по RFC 4180")
    let escapes: [(String, String)] = [
        ("abc", "abc"),
        ("a,b", "\"a,b\""),
        ("say \"hi\"", "\"say \"\"hi\"\"\""),
        ("a\nb", "\"a\nb\""),
        ("a\rb", "\"a\rb\""),
        // Для Swift пара \r\n один символ, не равный ни \r, ни \n: проверка
        // по символам пропустила бы это поле без кавычек.
        ("a\r\nb", "\"a\r\nb\""),
        ("", ""),
    ]
    for (field, expected) in escapes {
        let escaped = Recording.csvEscape(field)
        t.check(escaped == expected,
                "csvEscape(«\(recordingVisible(field))») = «\(recordingVisible(escaped))», ожидалось «\(recordingVisible(expected))»")
    }

    t.section("CSV: точный текст строк")
    let motion = Recording.MotionRow(t: 12.5, uaX: 0.1, uaY: -0.2, uaZ: 0,
                                     gX: 0, gY: -0.70710678, gZ: -0.70710678,
                                     rrX: 1.0 / 3, rrY: -2.5, rrZ: nil)
    var motionNaN = motion
    motionNaN.uaY = .nan
    let texts: [(String, String?, String)] = [
        ("движение", recordingCSVText(motion),
         "12.500000,0.1000,-0.2000,0.0000,0.0000,-0.7071,-0.7071,0.3333,-2.5000,\n"),
        ("движение с ua_y = NaN", recordingCSVText(motionNaN),
         "12.500000,0.1000,,0.0000,0.0000,-0.7071,-0.7071,0.3333,-2.5000,\n"),
        ("пульс", recordingCSVText(Recording.HeartRateRow(t: 30, bpm: 118)),
         "30.000000,118.0\n"),
        ("подход", recordingCSVText(Recording.SetRow(setNumber: 3, exercise: "benchPress", weightKg: 82.5,
                                            tStart: 615.25, tEnd: 652.75,
                                            repsCounted: 8, repsActual: 7, rir: .oneOrTwo)),
         "3,benchPress,82.50,615.250000,652.750000,8,7,1-2\n"),
        ("подход без необязательных полей",
         recordingCSVText(Recording.SetRow(setNumber: 1, exercise: "squat", weightKg: nil, tStart: 1, tEnd: 2,
                                  repsCounted: nil, repsActual: nil, rir: nil)),
         "1,squat,,1.000000,2.000000,,,\n"),
        ("начало сеанса", recordingCSVText(Recording.EventRow(t: 0, kind: .sessionStart)),
         "0.000000,session_start,\n"),
    ]
    for (label, text, expected) in texts {
        t.check(text == expected,
                "\(label): «\(recordingVisible(text ?? "nil"))», ожидалось «\(recordingVisible(expected))»")
    }

    let errorEvent = Recording.EventRow(t: 5.5, kind: .error, detail: "диск: \"полон\", запись\nостановлена")
    let expectedError = "5.500000,error,\"диск: \"\"полон\"\", запись\nостановлена\"\n"
    let errorText = recordingCSVText(errorEvent)
    t.check(errorText == expectedError,
            "событие с кавычками, запятой и переводом строки: «\(recordingVisible(errorText ?? "nil"))»")
    do {
        let parsed = try Recording.parseCSV(Recording.EventRow.self, from: Recording.csvData([errorEvent]))
        t.check(parsed == [errorEvent], "это событие читается обратно тем же (detail совпал побайтно)")
    } catch {
        t.check(false, "событие с кавычками: ошибка разбора \(error)")
    }
    // Текст ошибки из системы может прийти с концом строки Windows.
    let crlfEvent = Recording.EventRow(t: 6, kind: .error, detail: "строка 1\r\nстрока 2")
    let crlfText = recordingCSVText(crlfEvent)
    t.check(crlfText == "6.000000,error,\"строка 1\r\nстрока 2\"\n",
            "событие с \\r\\n в detail: «\(recordingVisible(crlfText ?? "nil"))»")
    do {
        let parsed = try Recording.parseCSV(Recording.EventRow.self, from: Recording.csvData([crlfEvent]))
        let bytesSame = parsed.count == 1 && Array(parsed[0].detail.utf8) == Array(crlfEvent.detail.utf8)
        t.check(bytesSame, "событие с \\r\\n читается обратно тем же (detail совпал побайтно)")
    } catch {
        t.check(false, "событие с \\r\\n: ошибка разбора \(error)")
    }

    t.section("CSV: заголовки")
    let headers: [(String, Data, Int)] = [
        ("motion.csv", Recording.csvData([Recording.MotionRow]()), 44),
        ("heart_rate.csv", Recording.csvData([Recording.HeartRateRow]()), 6),
        ("sets.csv", Recording.csvData([Recording.SetRow]()), 66),
        ("events.csv", Recording.csvData([Recording.EventRow]()), 15),
    ]
    for (name, data, bytes) in headers {
        t.check(data.count == bytes, "\(name): заголовок \(data.count) байт, ожидалось \(bytes)")
    }
    let motionHeader = String(decoding: headers[0].1, as: UTF8.self)
    t.check(motionHeader == "t,ua_x,ua_y,ua_z,g_x,g_y,g_z,rr_x,rr_y,rr_z\n",
            "motion.csv: заголовок «\(recordingVisible(motionHeader))»")

    t.section("CSV: строки, которые нельзя записать честно")
    t.check(Recording.HeartRateRow(t: .nan, bpm: 70).csvFields() == nil, "пульс с t = NaN не пишется")
    t.check(Recording.HeartRateRow(t: 1, bpm: .nan).csvFields() == nil, "пульс с bpm = NaN не пишется")
    let three = [
        Recording.HeartRateRow(t: 1, bpm: 70),
        Recording.HeartRateRow(t: .nan, bpm: 71),
        Recording.HeartRateRow(t: 3, bpm: 72),
    ]
    let threeParsed = try? Recording.parseCSV(Recording.HeartRateRow.self, from: Recording.csvData(three))
    t.check(threeParsed == [three[0], three[2]],
            "из трёх строк со средней t = NaN записано и прочитано \(threeParsed?.count ?? -1), ожидалось 2")

    // Движение и события: то же правило. Строка с пустым t прочиталась бы
    // ошибкой (группа В), и разбор отверг бы весь файл, а motion.csv
    // главный файл исследования.
    for (label, row) in recordingInvalidMotionRows() {
        t.check(row.csvFields() == nil, "движение с \(label) не пишется")
    }
    for (label, row) in recordingInvalidEventRows() {
        t.check(row.csvFields() == nil, "событие с \(label) не пишется")
    }
    // Неправильные строки между двумя правильными: из файла должны
    // прочитаться ровно две правильные. Значения 0.1 и 0.3 и время 0 и
    // 0.02 записываются без округления и читаются в те же Double.
    let motionFirst = Recording.MotionRow(t: 0, uaX: 0.1)
    let motionLast = Recording.MotionRow(t: 0.02, uaX: 0.3)
    let invalidMotion = recordingInvalidMotionRows().map(\.1)
    do {
        let parsed = try Recording.parseCSV(Recording.MotionRow.self,
                                            from: Recording.csvData([motionFirst] + invalidMotion + [motionLast]))
        t.check(parsed == [motionFirst, motionLast],
                "движение: из \(invalidMotion.count + 2) строк (в середине \(invalidMotion.count) неправильных) "
                + "прочитано \(parsed.count), ожидалось 2 правильные")
    } catch {
        t.check(false, "движение с неправильными строками в середине: файл не читается, \(error)")
    }
    let eventFirst = Recording.EventRow(t: 0, kind: .sessionStart)
    let eventLast = Recording.EventRow(t: 2.5, kind: .sessionEnd)
    let invalidEvents = recordingInvalidEventRows().map(\.1)
    do {
        let parsed = try Recording.parseCSV(Recording.EventRow.self,
                                            from: Recording.csvData([eventFirst] + invalidEvents + [eventLast]))
        t.check(parsed == [eventFirst, eventLast],
                "события: из \(invalidEvents.count + 2) строк (в середине \(invalidEvents.count) неправильных) "
                + "прочитано \(parsed.count), ожидалось 2 правильные")
    } catch {
        t.check(false, "события с неправильными строками в середине: файл не читается, \(error)")
    }

    // Подход: при записи те же правила, что при разборе (группа В): номер
    // с 1, код упражнения не пустой, повторений не меньше 0, оба времени
    // конечные. Иначе писатель записал бы строку, на которой разбор бросит
    // ошибку, и на iPhone не прочитался бы весь sets.csv.
    for (label, row) in recordingInvalidSetRows() {
        t.check(row.csvFields() == nil, "подход с \(label) не пишется")
    }
    // Граница: ноль повторений допустим (подход мог не получиться).
    let zeroReps = recordingValidSetRow(repsCounted: 0, repsActual: 0)
    let zeroText = recordingCSVText(zeroReps)
    t.check(zeroText == "1,squat,,1.000000,2.000000,0,0,0\n",
            "подход с 0 повторений пишется: «\(recordingVisible(zeroText ?? "nil"))»")
    let zeroParsed = try? Recording.parseCSV(Recording.SetRow.self, from: Recording.csvData([zeroReps]))
    t.check(zeroParsed == [zeroReps], "подход с 0 повторений читается обратно тем же")
}

/// Правильный подход: номер 1, присед, без веса, с 1 по 2 с, запас 0.
/// Отдельные поля портятся в `recordingInvalidSetRows`.
func recordingValidSetRow(repsCounted: Int? = 5, repsActual: Int? = 5) -> Recording.SetRow {
    Recording.SetRow(setNumber: 1, exercise: "squat", weightKg: nil, tStart: 1, tEnd: 2,
                     repsCounted: repsCounted, repsActual: repsActual, rir: .zero)
}

/// Подходы, каждый с одним неверным полем, которые нельзя записать честно.
/// Нужны и группе Б (`csvFields() == nil`), и писателю (`skippedRowCount`).
func recordingInvalidSetRows() -> [(String, Recording.SetRow)] {
    var setZero = recordingValidSetRow()
    setZero.setNumber = 0
    var noExercise = recordingValidSetRow()
    noExercise.exercise = ""
    var startNaN = recordingValidSetRow()
    startNaN.tStart = .nan
    var endInfinite = recordingValidSetRow()
    endInfinite.tEnd = .infinity
    return [
        ("set = 0", setZero),
        ("пустым кодом упражнения", noExercise),
        ("reps_counted = -1", recordingValidSetRow(repsCounted: -1)),
        ("reps_actual = -1", recordingValidSetRow(repsActual: -1)),
        ("t_start = NaN", startNaN),
        ("t_end = ∞", endInfinite),
    ]
}

/// Строки движения, у которых время нельзя записать: не число, бесконечность
/// или число за пределами формата (1e10 с при 6 знаках даёт 10^16 единиц,
/// больше предела 9·10^15 у `formatFixed`). Значение ua_x правильное, чтобы
/// строку отвергало именно время. Нужны группе Б и писателю.
func recordingInvalidMotionRows() -> [(String, Recording.MotionRow)] {
    [
        ("t = NaN", Recording.MotionRow(t: .nan, uaX: 0.2)),
        ("t = +∞", Recording.MotionRow(t: .infinity, uaX: 0.2)),
        ("t = -∞", Recording.MotionRow(t: -.infinity, uaX: 0.2)),
        ("t = 1e10 (за пределами формата)", Recording.MotionRow(t: 1e10, uaX: 0.2)),
    ]
}

/// События, которые нельзя записать: время не число или бесконечность,
/// пустой код. Нужны группе Б и писателю.
func recordingInvalidEventRows() -> [(String, Recording.EventRow)] {
    [
        ("t = NaN", Recording.EventRow(t: .nan, kind: .error, detail: "x")),
        ("t = +∞", Recording.EventRow(t: .infinity, kind: .sessionEnd)),
        ("пустым кодом", Recording.EventRow(t: 1, event: "", detail: "x")),
    ]
}

fileprivate func recordingParseErrorChecks(_ t: TestRunner) {
    typealias FE = Recording.FormatError
    let hr = Recording.HeartRateRow.self
    let ev = Recording.EventRow.self
    func data(_ text: String) -> Data { Data(text.utf8) }

    t.section("CSV: разбор и ошибки (номера строк выведены из текста)")
    recordingExpectError(t, "пустой файл", expected: FE.missingHeader) {
        _ = try Recording.parseCSV(hr, from: data(""))
    }
    let headerOnly = try? Recording.parseCSV(hr, from: data("t,bpm"))
    t.check(headerOnly == [], "только заголовок без \\n: 0 строк (получено \(headerOnly?.count ?? -1))")
    let noNewline = try? Recording.parseCSV(hr, from: data("t,bpm\n1.000000,72.0"))
    t.check(noNewline == [Recording.HeartRateRow(t: 1, bpm: 72)],
            "последняя строка без \\n читается: "
            + (noNewline.map { $0.map { "t = \(fmt($0.t)), bpm = \(fmt($0.bpm))" }.joined(separator: "; ") } ?? "ошибка"))
    recordingExpectError(t, "строка из одного поля",
                         expected: FE.wrongFieldCount(line: 3, expected: 2, found: 1)) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\n1.000000,72.0\n2.000000\n"))
    }
    recordingExpectError(t, "запятая как десятичный разделитель",
                         expected: FE.wrongFieldCount(line: 2, expected: 2, found: 3)) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\n1,5,72\n"))
    }
    recordingExpectError(t, "пустая строка в конце файла",
                         expected: FE.wrongFieldCount(line: 3, expected: 2, found: 1)) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\n1.000000,72.0\n\n"))
    }
    recordingExpectError(t, "пульс не число",
                         expected: FE.invalidValue(line: 2, column: "bpm", text: "abc")) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\n1.000000,abc\n"))
    }
    recordingExpectError(t, "время nan",
                         expected: FE.invalidValue(line: 2, column: "t", text: "nan")) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\nnan,72.0\n"))
    }
    recordingExpectError(t, "пустое обязательное время",
                         expected: FE.invalidValue(line: 2, column: "t", text: "")) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\n,72.0\n"))
    }
    // Так выглядела бы строка движения с t = NaN, если бы запись её не
    // отвергла (группа Б): одна такая строка делает нечитаемым весь файл.
    recordingExpectError(t, "motion.csv: пустое время во второй строке данных",
                         expected: FE.invalidValue(line: 3, column: "t", text: "")) {
        _ = try Recording.parseCSV(Recording.MotionRow.self,
                                   from: data("t,ua_x,ua_y,ua_z,g_x,g_y,g_z,rr_x,rr_y,rr_z\n"
                                              + "0.000000,0.1000,,,,,,,,\n,0.2000,,,,,,,,\n0.020000,0.3000,,,,,,,,\n"))
    }
    recordingExpectError(t, "events.csv: пустое время",
                         expected: FE.invalidValue(line: 2, column: "t", text: "")) {
        _ = try Recording.parseCSV(ev, from: data("t,event,detail\n,error,x\n"))
    }
    recordingExpectError(t, "events.csv: пустой код события",
                         expected: FE.invalidValue(line: 2, column: "event", text: "")) {
        _ = try Recording.parseCSV(ev, from: data("t,event,detail\n1.000000,,x\n"))
    }
    recordingExpectError(t, "чужой заголовок",
                         expected: FE.unexpectedHeader(expected: ["t", "bpm"], found: ["time", "bpm"])) {
        _ = try Recording.parseCSV(hr, from: data("time,bpm\n"))
    }
    recordingExpectError(t, "конец строки \\r\\n не поддерживается",
                         expected: FE.unexpectedHeader(expected: ["t", "bpm"], found: ["t", "bpm\r"])) {
        _ = try Recording.parseCSV(hr, from: data("t,bpm\r\n"))
    }
    recordingExpectError(t, "перевод строки в кавычках: запись 2 занимает строки 2-3, следующая на 4",
                         expected: FE.wrongFieldCount(line: 4, expected: 3, found: 2)) {
        _ = try Recording.parseCSV(ev, from: data("t,event,detail\n1.000000,error,\"a\nb\"\n2.000000,error\n"))
    }
    recordingExpectError(t, "незакрытая кавычка", expected: FE.unterminatedQuote(line: 2)) {
        _ = try Recording.parseCSV(ev, from: data("t,event,detail\n1.000000,error,\"abc\n"))
    }
    recordingExpectError(t, "кавычка внутри поля без кавычек", expected: FE.malformedQuotes(line: 2)) {
        _ = try Recording.parseCSV(ev, from: data("t,event,detail\n1.000000,err\"or,x\n"))
    }
    recordingExpectError(t, "неверный UTF-8", expected: FE.invalidUTF8(line: 2)) {
        var bytes = Data("t,event,detail\n1.000000,error,".utf8)
        bytes.append(0xFF)
        bytes.append(contentsOf: Data("\n".utf8))
        _ = try Recording.parseCSV(ev, from: bytes)
    }

    t.section("CSV: подходы и коды")
    let setsHeader = "set,exercise,weight_kg,t_start,t_end,reps_counted,reps_actual,rir\n"
    recordingExpectError(t, "rir = 2 (не из 0, 1-2, 3+)",
                         expected: FE.invalidValue(line: 2, column: "rir", text: "2")) {
        _ = try Recording.parseCSV(Recording.SetRow.self, from: data(setsHeader + "1,squat,,1.000000,2.000000,,,2\n"))
    }
    recordingExpectError(t, "дробное число повторений",
                         expected: FE.invalidValue(line: 2, column: "reps_actual", text: "3.5")) {
        _ = try Recording.parseCSV(Recording.SetRow.self, from: data(setsHeader + "1,squat,,1.000000,2.000000,,3.5,\n"))
    }
    // Те же правила, что при записи (группа Б): строку, которую писатель
    // отказался бы записать, разбор тоже не принимает.
    let badSets: [(String, String, FE)] = [
        ("номер подхода 0", "0,squat,,1.000000,2.000000,,,\n",
         FE.invalidValue(line: 2, column: "set", text: "0")),
        ("пустой код упражнения", "1,,,1.000000,2.000000,,,\n",
         FE.invalidValue(line: 2, column: "exercise", text: "")),
        ("reps_counted = -1", "1,squat,,1.000000,2.000000,-1,,\n",
         FE.invalidValue(line: 2, column: "reps_counted", text: "-1")),
        ("reps_actual = -1", "1,squat,,1.000000,2.000000,,-1,\n",
         FE.invalidValue(line: 2, column: "reps_actual", text: "-1")),
        ("пустое t_start", "1,squat,,,2.000000,,,\n",
         FE.invalidValue(line: 2, column: "t_start", text: "")),
        ("t_end = nan", "1,squat,,1.000000,nan,,,\n",
         FE.invalidValue(line: 2, column: "t_end", text: "nan")),
    ]
    for (label, line, expected) in badSets {
        recordingExpectError(t, label, expected: expected) {
            _ = try Recording.parseCSV(Recording.SetRow.self, from: data(setsHeader + line))
        }
    }
    let oneSet = try? Recording.parseCSV(Recording.SetRow.self, from: data(setsHeader + "1,squat,,1.000000,2.000000,0,0,0\n"))
    t.check(oneSet == [recordingValidSetRow(repsCounted: 0, repsActual: 0)],
            "номер 1 и 0 повторений (нижние границы) читаются")
    let unknown = try? Recording.parseCSV(Recording.SetRow.self,
                                          from: data(setsHeader + "2,frontSquat,60.00,10.000000,40.000000,5,5,3+\n"))
    t.check(unknown == [Recording.SetRow(setNumber: 2, exercise: "frontSquat", weightKg: 60, tStart: 10, tEnd: 40,
                                         repsCounted: 5, repsActual: 5, rir: .threeOrMore)],
            "неизвестное упражнение frontSquat читается как есть")
    t.check(!Recording.isKnownExercise("frontSquat") && Recording.isKnownExercise("squat"),
            "frontSquat не из известных, squat из известных")
    t.check(Recording.knownExerciseCodes.count == 4,
            "известных кодов упражнений 4: \(Recording.knownExerciseCodes.joined(separator: ", "))")
    let rirCodes = Recording.RepsInReserve.allCases.map(\.rawValue)
    t.check(rirCodes == ["0", "1-2", "3+"], "коды запаса повторений: \(rirCodes.joined(separator: " / "))")
}

fileprivate func recordingTimeAndNameChecks(_ t: TestRunner) {
    let start = RecordingFixtures.start
    let uptime = RecordingFixtures.uptime
    let anchor = Recording.ClockAnchor(date: start, systemUptime: uptime)

    t.section("Время: перевод через якорь")
    // Шаг Double около 4·10^4 примерно 7·10^-12, около 1,8·10^9 равен 2,4·10^-7.
    t.checkClose(anchor.sessionTime(systemUptime: uptime + 12.5), 12.5, tolerance: 1e-9,
                 "отметка движения U + 12,5 с")
    t.checkClose(anchor.sessionTime(systemUptime: uptime - 0.25), -0.25, tolerance: 1e-9,
                 "отметка движения чуть раньше якоря, U - 0,25 с")
    t.checkClose(anchor.sessionTime(date: start.addingTimeInterval(30)), 30, tolerance: 1e-6,
                 "дата пульса D + 30 с")
    t.check(anchor.date == start, "якорь возвращает ту же дату начала")

    t.section("Время: имя папки сеанса (дробь .25 отбрасывается)")
    let zones: [(String, TimeZone, String)] = [
        ("Москва, +3", RecordingFixtures.moscow, "2026-11-22_18-05-31_ab12cd"),
        ("Нью-Йорк, в ноябре -5", RecordingFixtures.newYork, "2026-11-22_10-05-31_ab12cd"),
        ("UTC", TimeZone(secondsFromGMT: 0)!, "2026-11-22_15-05-31_ab12cd"),
        ("Токио, +9, уже следующие сутки", RecordingFixtures.tokyo, "2026-11-23_00-05-31_ab12cd"),
    ]
    for (label, zone, expected) in zones {
        let name = Recording.sessionFolderName(start: start, sessionID: RecordingFixtures.sessionID, timeZone: zone)
        t.check(name == expected, "\(label): \(name), ожидалось \(expected)")
    }

    t.section("Время: ISO 8601 для meta.json")
    let isoCases: [(String, TimeZone, String)] = [
        ("Москва", RecordingFixtures.moscow, "2026-11-22T18:05:31.250+03:00"),
        ("Нью-Йорк", RecordingFixtures.newYork, "2026-11-22T10:05:31.250-05:00"),
        ("UTC", RecordingFixtures.utc, "2026-11-22T15:05:31.250Z"),
    ]
    for (label, zone, expected) in isoCases {
        let text = Recording.iso8601String(start, timeZone: zone)
        t.check(text == expected, "\(label): \(text), ожидалось \(expected)")
    }

    t.section("Заряд батареи")
    let battery: [(String, Float, Double?)] = [
        ("-1 (неизвестно)", -1, nil),
        ("NaN", .nan, nil),
        ("1,2", 1.2, nil),
        ("0", 0, 0),
        ("1", 1, 1),
        ("Float 0,85", 0.85, 0.85),
    ]
    for (label, raw, expected) in battery {
        let value = Recording.normalizedBatteryLevel(raw)
        t.check(value == expected,
                "\(label): \(value.map { "\($0)" } ?? "nil"), ожидалось \(expected.map { "\($0)" } ?? "nil")")
    }
}

/// JSON как словарь, чтобы смотреть на ключи и null.
fileprivate func recordingJSONObject(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

/// Какие ключи лишние и каких не хватает (пусто, если наборы совпали).
fileprivate func recordingKeyDifference(_ found: Set<String>, _ expected: Set<String>) -> String {
    let extra = found.subtracting(expected).sorted()
    let missing = expected.subtracting(found).sorted()
    if extra.isEmpty && missing.isEmpty { return "" }
    return "; лишние: \(extra), не хватает: \(missing)"
}

fileprivate func recordingJSONData(_ object: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
}

fileprivate func recordingMetaChecks(_ t: TestRunner) {
    typealias FE = Recording.FormatError
    var estimator = Recording.SampleRateEstimator()
    for i in 0...1000 { estimator.add(Double(i) / 100) }
    let files = [
        Recording.FileInfo(name: "motion.csv", bytes: 28_500_000, rows: 360_000, skippedRows: 0),
        Recording.FileInfo(name: "heart_rate.csv", bytes: 9_000, rows: 720, skippedRows: 1),
        Recording.FileInfo(name: "sets.csv", bytes: 1_200, rows: 20, skippedRows: 0),
        Recording.FileInfo(name: "events.csv", bytes: 2_400, rows: 80, skippedRows: 0),
    ]
    let meta = recordingTestMeta(files: files, motionRate: estimator.summary())

    t.section("meta.json: туда-обратно")
    guard let encoded = try? Recording.encodeMeta(meta) else {
        t.check(false, "meta.json не закодировался")
        return
    }
    t.check((try? Recording.decodeMeta(encoded)) == meta, "decodeMeta(encodeMeta(m)) == m")

    t.section("meta.json: ключи и значения")
    let object = recordingJSONObject(encoded) ?? [:]
    let expectedKeys: Set<String> = [
        "format_version", "session_id", "folder_name", "time_zone", "start_anchor", "end_anchor",
        "started_at", "ended_at", "first_motion_latency_s", "device_model", "os_version", "app_version",
        "requested_motion_hz", "motion_rate", "battery_start", "battery_end",
        "batched_accelerometer_supported", "batched_device_motion_supported", "files",
    ]
    t.check(Set(object.keys) == expectedKeys,
            "ключи верхнего уровня: \(object.count), ожидалось ровно 19 из постановки"
            + recordingKeyDifference(Set(object.keys), expectedKeys))
    let rate = object["motion_rate"] as? [String: Any] ?? [:]
    let expectedRateKeys: Set<String> = [
        "sample_count", "non_monotonic_count", "non_finite_count", "duration_s", "mean_rate_hz",
        "median_interval_s", "p5_interval_s", "p95_interval_s", "max_interval_s", "nominal_interval_s",
        "gap_threshold_s", "gap_count", "gap_total_s", "histogram_bin_s",
    ]
    t.check(Set(rate.keys) == expectedRateKeys,
            "ключи motion_rate: \(rate.count), ожидалось ровно 14 из постановки"
            + recordingKeyDifference(Set(rate.keys), expectedRateKeys))
    t.check(object["battery_end"] is NSNull, "неизвестный battery_end записан как null")
    t.check(object["started_at"] as? String == "2026-11-22T18:05:31.250+03:00",
            "started_at = \(object["started_at"] ?? "нет")")
    t.check(object["ended_at"] as? String == "2026-11-22T19:05:31.250+03:00",
            "ended_at = \(object["ended_at"] ?? "нет")")
    t.check(object["format_version"] as? Int == 1, "format_version = \(object["format_version"] ?? "нет")")
    t.check(object["session_id"] as? String == "AB12CD34-5678-4ABC-9DEF-0123456789AB",
            "session_id в верхнем регистре: \(object["session_id"] ?? "нет")")
    let encodedText = String(decoding: encoded, as: UTF8.self)
    t.check(encodedText.contains("\"time_zone\" : \"Europe/Moscow\""),
            "в тексте meta.json пояс без экранирования косой черты: \"time_zone\" : \"Europe/Moscow\"")

    t.section("meta.json: сеанс без конца (все необязательные поля nil)")
    // Такой meta.json понадобится при восстановлении сеанса после падения:
    // второго якоря нет, о часах и частоте ничего не известно.
    var bare = meta
    bare.endAnchor = nil
    bare.firstMotionLatencyS = nil
    bare.deviceModel = nil
    bare.osVersion = nil
    bare.appVersion = nil
    bare.motionRate = nil
    bare.batteryStart = nil
    bare.batteryEnd = nil
    bare.batchedAccelerometerSupported = nil
    bare.batchedDeviceMotionSupported = nil
    bare.files = []
    if let bareData = try? Recording.encodeMeta(bare) {
        t.check((try? Recording.decodeMeta(bareData)) == bare, "decodeMeta(encodeMeta(m)) == m без конца сеанса")
        let bareObject = recordingJSONObject(bareData) ?? [:]
        t.check(Set(bareObject.keys) == expectedKeys,
                "ключей верхнего уровня по-прежнему \(bareObject.count), ожидалось 19"
                + recordingKeyDifference(Set(bareObject.keys), expectedKeys))
        // ended_at выводится из end_anchor, поэтому тоже null.
        let nullKeys = [
            "end_anchor", "ended_at", "first_motion_latency_s", "device_model", "os_version", "app_version",
            "motion_rate", "battery_start", "battery_end",
            "batched_accelerometer_supported", "batched_device_motion_supported",
        ]
        let notNull = nullKeys.filter { !(bareObject[$0] is NSNull) }
        t.check(notNull.isEmpty, "\(nullKeys.count) ключей записаны как null, в том числе end_anchor и ended_at"
                + (notNull.isEmpty ? "" : "; не null: \(notNull)"))
    } else {
        t.check(false, "Meta без конца сеанса не закодировался")
    }

    t.section("meta.json: нечисловые значения")
    var odd = meta
    odd.batteryStart = .nan
    odd.firstMotionLatencyS = .infinity
    if let oddData = try? Recording.encodeMeta(odd), let oddObject = recordingJSONObject(oddData) {
        t.check(oddObject["battery_start"] is NSNull && oddObject["first_motion_latency_s"] is NSNull,
                "battery_start = NaN и first_motion_latency_s = ∞ записаны как null")
    } else {
        t.check(false, "Meta с NaN и ∞ не закодировался")
    }

    t.section("meta.json: совместимость и версия")
    var future = object
    future["future_field"] = ["x": 1]
    t.check((try? Recording.decodeMeta(recordingJSONData(future))) == meta, "неизвестный ключ future_field игнорируется")
    var withoutBattery = object
    withoutBattery.removeValue(forKey: "battery_start")
    var expectedWithoutBattery = meta
    expectedWithoutBattery.batteryStart = nil
    t.check((try? Recording.decodeMeta(recordingJSONData(withoutBattery))) == expectedWithoutBattery,
            "без ключа battery_start: batteryStart = nil, остальное то же")
    var version2 = object
    version2["format_version"] = 2
    recordingExpectError(t, "format_version = 2",
                         expected: FE.unsupportedFormatVersion(found: 2, supported: 1)) {
        _ = try Recording.decodeMeta(recordingJSONData(version2))
    }
    var withoutVersion = object
    withoutVersion.removeValue(forKey: "format_version")
    for (label, input) in [("без format_version", recordingJSONData(withoutVersion)), ("текст not json", Data("not json".utf8))] {
        do {
            _ = try Recording.decodeMeta(input)
            t.check(false, "\(label): ошибки не было, ожидалось invalidMeta")
        } catch FE.invalidMeta {
            t.check(true, "\(label): ошибка invalidMeta")
        } catch {
            t.check(false, "\(label): получено \(error), ожидалось invalidMeta")
        }
    }
}

fileprivate func recordingCompletenessChecks(_ t: TestRunner) {
    let files = [
        Recording.FileInfo(name: "motion.csv", bytes: 1000, rows: 10, skippedRows: 0),
        Recording.FileInfo(name: "heart_rate.csv", bytes: 50, rows: 3, skippedRows: 0),
        Recording.FileInfo(name: "sets.csv", bytes: 80, rows: 1, skippedRows: 0),
        Recording.FileInfo(name: "events.csv", bytes: 120, rows: 4, skippedRows: 0),
    ]
    let meta = recordingTestMeta(files: files, motionRate: nil)
    let all = ["motion.csv": 1000, "heart_rate.csv": 50, "sets.csv": 80, "events.csv": 120]

    t.section("Полнота сеанса на iPhone")
    func checkText(_ report: Recording.CompletenessReport, _ expected: String) {
        t.check(report.summaryText == expected, "текст: «\(report.summaryText)», ожидалось «\(expected)»")
    }
    let full = Recording.checkCompleteness(meta: meta, receivedFiles: all)
    t.check(full.isComplete && full.missing.isEmpty && full.sizeMismatches.isEmpty && full.unexpected.isEmpty,
            "все файлы на месте: полный, списки пустые")
    checkText(full, "полный")

    var partial = all
    partial.removeValue(forKey: "heart_rate.csv")
    partial.removeValue(forKey: "sets.csv")
    let missing = Recording.checkCompleteness(meta: meta, receivedFiles: partial)
    t.check(!missing.isComplete && missing.missing == ["heart_rate.csv", "sets.csv"],
            "нет пульса и подходов: не хватает \(missing.missing)")
    checkText(missing, "не хватает: heart_rate.csv, sets.csv")

    var truncated = all
    truncated["motion.csv"] = 900
    let mismatch = Recording.checkCompleteness(meta: meta, receivedFiles: truncated)
    t.check(!mismatch.isComplete
            && mismatch.sizeMismatches == [.init(name: "motion.csv", expectedBytes: 1000, actualBytes: 900)],
            "motion.csv обрезан до 900 байт: не полный, расхождение размера")
    checkText(mismatch, "размер не совпал: motion.csv (ожидалось 1000 байт, получено 900)")

    var extra = all
    extra["meta.json"] = 2000
    extra["notes.txt"] = 10
    let withExtra = Recording.checkCompleteness(meta: meta, receivedFiles: extra)
    t.check(withExtra.isComplete && withExtra.unexpected == ["notes.txt"],
            "лишний notes.txt (и meta.json) не мешают: лишние \(withExtra.unexpected)")
    checkText(withExtra, "полный; лишние: notes.txt")

    let nothing = Recording.checkCompleteness(meta: meta, receivedFiles: [:])
    t.check(!nothing.isComplete && nothing.missing == files.map(\.name),
            "ничего не пришло: не хватает всех четырёх")
}
