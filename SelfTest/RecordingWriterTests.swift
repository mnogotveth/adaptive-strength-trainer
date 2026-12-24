import Foundation

/// Группы З и И: буферизованный писатель на настоящих файлах и сеанс целиком.
/// Всё пишется во временную папку, которая удаляется в конце. Случайные пути
/// и UUID не печатаются: вывод самотеста должен совпадать от запуска к запуску.
func recordingWriterTests(_ t: TestRunner) {
    let fm = FileManager.default
    let root = fm.temporaryDirectory
        .appendingPathComponent("recording-selftest-\(UUID().uuidString)", isDirectory: true)
    do {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    } catch {
        t.check(false, "временная папка не создалась: \(error)")
        return
    }
    defer { try? fm.removeItem(at: root) }

    recordingBufferChecks(t, root: root)
    recordingSkipAndFlushChecks(t, root: root)
    recordingDeinitChecks(t, root: root)
    recordingWriterErrorChecks(t, root: root)
    recordingSessionChecks(t, root: root)
    recordingSizeEstimate(t)
}

/// Размер файла на диске прямо сейчас. Через attributesOfItem, а не
/// URL.resourceValues: значения ресурса кэшируются у объекта URL.
fileprivate func recordingDiskSize(_ url: URL) -> Int {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.size] as? NSNumber)?.intValue ?? -1
}

/// Строка движения фиксированной длины 72 байта: t от 0.000000 до 2.490000
/// (8 символов) и девять значений вида 0.1xxx (по 6 символов), 9 запятых, \n.
fileprivate func recordingFixedMotionRow(_ i: Int) -> Recording.MotionRow {
    let v = (0..<9).map { j in 0.1 + 0.0001 * Double((7 * i + j) % 1000) }
    return Recording.MotionRow(t: Double(i) / 100, uaX: v[0], uaY: v[1], uaZ: v[2],
                               gX: v[3], gY: v[4], gZ: v[5], rrX: v[6], rrY: v[7], rrZ: v[8])
}

/// Все 10 столбцов в пределах половины шага записи (те же допуски, что у
/// `recordingCheckMotionErrors`), одной проверкой вместо десяти.
fileprivate func recordingMotionErrorsWithinTolerance(_ errors: [Double]) -> Bool {
    errors.enumerated().allSatisfy { column, error in
        let decimals = column == 0 ? Recording.Decimals.time : Recording.Decimals.motion
        return error <= recordingRoundTripTolerance(decimals: decimals)
    }
}

fileprivate func recordingBufferChecks(_ t: TestRunner, root: URL) {
    t.section("Писатель: сброс на диск пачками по 100 строк")
    let url = root.appendingPathComponent(Recording.FileName.motion)
    let rows = (0..<250).map(recordingFixedMotionRow)
    do {
        let writer = try Recording.CSVFileWriter<Recording.MotionRow>(url: url, flushEveryRows: 100)
        t.check(recordingDiskSize(url) == 44, "сразу после создания на диске заголовок: \(recordingDiskSize(url)) байт, ожидалось 44")
        for row in rows[0..<99] { try writer.append(row) }
        t.check(recordingDiskSize(url) == 44,
                "после 99 строк на диске всё ещё \(recordingDiskSize(url)) байт (буфер не сброшен), ожидалось 44")
        t.check(writer.rowCount == 99 && writer.byteCount == 7172,
                "после 99 строк: строк \(writer.rowCount), байт \(writer.byteCount); ожидалось 99 и 44 + 99·72 = 7172")
        try writer.append(rows[99])
        t.check(recordingDiskSize(url) == 7244,
                "после 100-й строки сброс: на диске \(recordingDiskSize(url)) байт, ожидалось 44 + 100·72 = 7244")
        for row in rows[100...] { try writer.append(row) }
        t.check(recordingDiskSize(url) == 14444 && writer.byteCount == 18044,
                "после 250 строк: на диске \(recordingDiskSize(url)), посчитано \(writer.byteCount); "
                + "ожидалось 44 + 200·72 = 14444 и 44 + 250·72 = 18044")
        let info = try writer.close()
        t.check(info == Recording.FileInfo(name: "motion.csv", bytes: 18044, rows: 250, skippedRows: 0),
                "close(): \(info.name), \(info.bytes) байт, \(info.rows) строк, пропущено \(info.skippedRows)")
        t.check(recordingDiskSize(url) == 18044, "после close() на диске \(recordingDiskSize(url)) байт, ожидалось 18044")

        let parsed = try Recording.parseCSV(Recording.MotionRow.self, from: Data(contentsOf: url))
        t.check(parsed.count == 250, "записанный файл читается: \(parsed.count) строк, ожидалось 250")
        recordingCheckMotionErrors(t, recordingMotionColumnErrors(rows, parsed), "файл с диска")
    } catch {
        t.check(false, "писатель motion.csv: ошибка \(error)")
    }
}

fileprivate func recordingSkipAndFlushChecks(_ t: TestRunner, root: URL) {
    t.section("Писатель: пропуск строк, явный flush, сброс после каждой строки")
    do {
        let url = root.appendingPathComponent(Recording.FileName.heartRate)
        let writer = try Recording.CSVFileWriter<Recording.HeartRateRow>(url: url, flushEveryRows: 1)
        try writer.append(Recording.HeartRateRow(t: 0, bpm: 70))
        try writer.append(Recording.HeartRateRow(t: .nan, bpm: 71))
        try writer.append(Recording.HeartRateRow(t: 10, bpm: 72))
        t.check(writer.skippedRowCount == 1 && writer.rowCount == 2,
                "пульс с t = NaN пропущен: пропущено \(writer.skippedRowCount), записано \(writer.rowCount)")
        let info = try writer.close()
        t.check(info.skippedRows == 1 && info.rows == 2 && info.bytes == recordingDiskSize(url),
                "FileInfo: пропущено \(info.skippedRows), строк \(info.rows), байт \(info.bytes) = размеру на диске")
    } catch {
        t.check(false, "писатель пульса: ошибка \(error)")
    }

    do {
        // Подходы: между двумя правильными шесть неправильных (номер 0,
        // пустой код, -1 повторений, время не число). Ожидание: записаны 2,
        // пропущено 6, и записанный файл читается целиком.
        let url = root.appendingPathComponent(Recording.FileName.sets)
        let writer = try Recording.CSVFileWriter<Recording.SetRow>(url: url, flushEveryRows: 1)
        let first = recordingValidSetRow()
        var second = recordingValidSetRow(repsCounted: 4, repsActual: 6)
        second.setNumber = 2
        let invalid = recordingInvalidSetRows().map(\.1)
        try writer.append(first)
        for row in invalid { try writer.append(row) }
        try writer.append(second)
        let info = try writer.close()
        t.check(info.rows == 2 && info.skippedRows == invalid.count,
                "sets.csv: записано \(info.rows), пропущено \(info.skippedRows); ожидалось 2 и \(invalid.count)")
        let parsed = try Recording.parseCSV(Recording.SetRow.self, from: Data(contentsOf: url))
        t.check(parsed == [first, second], "записанный sets.csv читается целиком: \(parsed.count) подхода, оба те же")
    } catch {
        t.check(false, "писатель подходов: ошибка \(error)")
    }

    do {
        // Движение: между двумя правильными строками четыре с неправильным
        // временем (NaN, ±∞, 1e10). Ожидание: записаны 2, пропущено 4, файл
        // на диске того размера, что посчитан, и читается целиком.
        let url = root.appendingPathComponent("motion-skip.csv")
        let writer = try Recording.CSVFileWriter<Recording.MotionRow>(url: url, flushEveryRows: 100)
        let first = recordingFixedMotionRow(0)
        let last = recordingFixedMotionRow(1)
        let invalid = recordingInvalidMotionRows().map(\.1)
        try writer.append(first)
        for row in invalid { try writer.append(row) }
        try writer.append(last)
        let info = try writer.close()
        t.check(info.rows == 2 && info.skippedRows == invalid.count && info.bytes == 44 + 2 * 72
                && recordingDiskSize(url) == info.bytes,
                "motion.csv: записано \(info.rows), пропущено \(info.skippedRows), \(info.bytes) байт "
                + "(на диске \(recordingDiskSize(url))); ожидалось 2, \(invalid.count) и 44 + 2·72 = 188")
        let parsed = try Recording.parseCSV(Recording.MotionRow.self, from: Data(contentsOf: url))
        let errors = recordingMotionColumnErrors([first, last], parsed)
        t.check(parsed.count == 2 && recordingMotionErrorsWithinTolerance(errors),
                "записанный motion.csv читается целиком: \(parsed.count) строки, значения в пределах половины шага")
    } catch {
        t.check(false, "писатель движения с неправильными строками: ошибка \(error)")
    }

    do {
        // События: между двумя правильными три неправильных (время NaN и
        // +∞, пустой код). Ожидание: записаны 2, пропущено 3.
        let url = root.appendingPathComponent("events-skip.csv")
        let writer = try Recording.CSVFileWriter<Recording.EventRow>(url: url, flushEveryRows: 1)
        let first = Recording.EventRow(t: 0, kind: .sessionStart)
        let last = Recording.EventRow(t: 2.5, kind: .sessionEnd)
        let invalid = recordingInvalidEventRows().map(\.1)
        try writer.append(first)
        for row in invalid { try writer.append(row) }
        try writer.append(last)
        let info = try writer.close()
        t.check(info.rows == 2 && info.skippedRows == invalid.count && recordingDiskSize(url) == info.bytes,
                "events.csv: записано \(info.rows), пропущено \(info.skippedRows); ожидалось 2 и \(invalid.count)")
        let parsed = try Recording.parseCSV(Recording.EventRow.self, from: Data(contentsOf: url))
        t.check(parsed == [first, last], "записанный events.csv читается целиком: \(parsed.count) события, оба те же")
    } catch {
        t.check(false, "писатель событий с неправильными строками: ошибка \(error)")
    }

    do {
        let url = root.appendingPathComponent("flush-check.csv")
        let writer = try Recording.CSVFileWriter<Recording.MotionRow>(url: url, flushEveryRows: 100)
        for i in 0..<3 { try writer.append(recordingFixedMotionRow(i)) }
        let before = recordingDiskSize(url)
        try writer.flush()
        t.check(before == 44 && recordingDiskSize(url) == writer.byteCount && writer.byteCount == 44 + 3 * 72,
                "flush() после 3 строк: на диске было \(before), стало \(recordingDiskSize(url)) = byteCount \(writer.byteCount)")
        _ = try writer.close()
    } catch {
        t.check(false, "явный flush: ошибка \(error)")
    }

    do {
        let url = root.appendingPathComponent(Recording.FileName.events)
        let writer = try Recording.CSVFileWriter<Recording.EventRow>(url: url, flushEveryRows: 1)
        let events = [
            Recording.EventRow(t: 0, kind: .sessionStart),
            Recording.EventRow(t: 1.5, kind: .appState, detail: Recording.AppState.background.rawValue),
            Recording.EventRow(t: 2.25, kind: .error, detail: "сбой: \"датчик\", повтор\nчерез 1 с"),
            Recording.EventRow(t: 3, kind: .sessionEnd),
        ]
        var everyRowOnDisk = true
        for event in events {
            try writer.append(event)
            everyRowOnDisk = everyRowOnDisk && recordingDiskSize(url) == writer.byteCount
        }
        t.check(everyRowOnDisk, "flushEveryRows = 1: после каждой строки размер на диске равен byteCount")
        _ = try writer.close()
        let parsed = try Recording.parseCSV(Recording.EventRow.self, from: Data(contentsOf: url))
        t.check(parsed == events, "события (одно с запятой, кавычками и переводом строки) читаются обратно теми же")
    } catch {
        t.check(false, "писатель событий: ошибка \(error)")
    }
}

fileprivate func recordingDeinitChecks(_ t: TestRunner, root: URL) {
    t.section("Писатель: забыли close(), буфер сбрасывает deinit")
    // Три строки при сбросе раз в 100 строк остаются в буфере. Писатель
    // живёт только внутри вложенной функции: после её возврата ссылок на
    // него нет, и ARC вызывает deinit сразу, до следующей строки. Размер
    // «до» меряется внутри withExtendedLifetime: без этого компилятор вправе
    // освободить писатель сразу после последнего append, и «до» уже
    // включало бы работу deinit.
    let url = root.appendingPathComponent("deinit-check.csv")
    let rows = (0..<3).map(recordingFixedMotionRow)
    func writeWithoutClose() throws -> (diskSize: Int, byteCount: Int) {
        let writer = try Recording.CSVFileWriter<Recording.MotionRow>(url: url, flushEveryRows: 100)
        for row in rows { try writer.append(row) }
        return withExtendedLifetime(writer) { (recordingDiskSize(url), writer.byteCount) }
    }
    do {
        let before = try writeWithoutClose()
        t.check(before.diskSize == 44 && before.byteCount == 260,
                "пока писатель жив: на диске \(before.diskSize) байт (строки в буфере), посчитано \(before.byteCount); "
                + "ожидалось 44 и 44 + 3·72 = 260")
        let after = recordingDiskSize(url)
        t.check(after == 260, "писатель выпущен без close(): на диске \(after) байт, ожидалось 260")
        let parsed = try Recording.parseCSV(Recording.MotionRow.self, from: Data(contentsOf: url))
        let errors = recordingMotionColumnErrors(rows, parsed)
        t.check(parsed.count == 3 && recordingMotionErrorsWithinTolerance(errors),
                "файл после deinit читается: \(parsed.count) строки, ожидалось 3, значения в пределах половины шага")
    } catch {
        t.check(false, "писатель без close(): ошибка \(error)")
    }
}

fileprivate func recordingWriterErrorChecks(_ t: TestRunner, root: URL) {
    t.section("Писатель: ошибки")
    // Путь во временной папке случайный, поэтому печатается только вид
    // ошибки, а совпадение пути проверяется без вывода.
    let existing = root.appendingPathComponent(Recording.FileName.motion)
    do {
        _ = try Recording.CSVFileWriter<Recording.MotionRow>(url: existing)
        t.check(false, "второй писатель на тот же путь: ошибки не было, ожидалось fileAlreadyExists")
    } catch let error as Recording.WriterError {
        t.check(error == .fileAlreadyExists(path: existing.path),
                "второй писатель на тот же путь: fileAlreadyExists, файл не затёрт (\(recordingDiskSize(existing)) байт)")
    } catch {
        t.check(false, "второй писатель на тот же путь: получено \(error)")
    }
    t.check(recordingDiskSize(existing) == 18044, "существующий motion.csv остался прежним: \(recordingDiskSize(existing)) байт")

    let noFolder = root.appendingPathComponent("нет-такой-папки").appendingPathComponent("x.csv")
    do {
        _ = try Recording.CSVFileWriter<Recording.MotionRow>(url: noFolder)
        t.check(false, "путь в несуществующей папке: ошибки не было, ожидалось cannotCreateFile")
    } catch let error as Recording.WriterError {
        t.check(error == .cannotCreateFile(path: noFolder.path), "путь в несуществующей папке: cannotCreateFile")
    } catch {
        t.check(false, "путь в несуществующей папке: получено \(error)")
    }

    do {
        let url = root.appendingPathComponent("closed-check.csv")
        let writer = try Recording.CSVFileWriter<Recording.HeartRateRow>(url: url)
        _ = try writer.close()
        recordingExpectError(t, "append после close()", expected: Recording.WriterError.closed) {
            try writer.append(Recording.HeartRateRow(t: 1, bpm: 60))
        }
        recordingExpectError(t, "flush после close()", expected: Recording.WriterError.closed) {
            try writer.flush()
        }
        recordingExpectError(t, "повторный close()", expected: Recording.WriterError.closed) {
            _ = try writer.close()
        }
    } catch {
        t.check(false, "проверка закрытого писателя: ошибка \(error)")
    }
}

fileprivate func recordingSessionChecks(_ t: TestRunner, root: URL) {
    t.section("Сеанс целиком: часы пишут, iPhone проверяет")
    let fm = FileManager.default
    let start = RecordingFixtures.start
    let uptime = RecordingFixtures.uptime
    let anchor = Recording.ClockAnchor(date: start, systemUptime: uptime)
    let folderName = Recording.sessionFolderName(start: start, sessionID: RecordingFixtures.sessionID,
                                                 timeZone: RecordingFixtures.moscow)
    let folder = root.appendingPathComponent(folderName, isDirectory: true)
    t.info("папка сеанса: \(folderName)")

    do {
        // «Часы»: четыре писателя, оценка частоты, meta.json последним.
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let motion = try Recording.CSVFileWriter<Recording.MotionRow>(
            url: folder.appendingPathComponent(Recording.FileName.motion), flushEveryRows: 100)
        let heart = try Recording.CSVFileWriter<Recording.HeartRateRow>(
            url: folder.appendingPathComponent(Recording.FileName.heartRate), flushEveryRows: 1)
        let sets = try Recording.CSVFileWriter<Recording.SetRow>(
            url: folder.appendingPathComponent(Recording.FileName.sets), flushEveryRows: 1)
        let events = try Recording.CSVFileWriter<Recording.EventRow>(
            url: folder.appendingPathComponent(Recording.FileName.events), flushEveryRows: 1)

        var estimator = Recording.SampleRateEstimator()
        var rng = SeededRandom(seed: 3)
        for i in 0..<300 {
            // Отметка CMLogItem.timestamp: секунды с загрузки устройства.
            let timestamp = uptime + Double(i) / 100
            estimator.add(timestamp)
            try motion.append(recordingRandomMotionRow(&rng, t: anchor.sessionTime(systemUptime: timestamp)))
        }
        for k in 0..<5 {
            // Дата замера пульса из HealthKit.
            let date = start.addingTimeInterval(5 * Double(k))
            try heart.append(Recording.HeartRateRow(t: anchor.sessionTime(date: date), bpm: 95 + Double(k)))
        }
        try sets.append(Recording.SetRow(setNumber: 1, exercise: "squat", weightKg: 100, tStart: 0.2, tEnd: 1.1,
                                         repsCounted: 5, repsActual: 5, rir: .threeOrMore))
        try sets.append(Recording.SetRow(setNumber: 2, exercise: "squat", weightKg: 102.5, tStart: 1.6, tEnd: 2.8,
                                         repsCounted: 4, repsActual: 5, rir: .oneOrTwo))
        let eventRows = [
            Recording.EventRow(t: 0, kind: .sessionStart),
            Recording.EventRow(t: 0.2, kind: .setStart, detail: "1"),
            Recording.EventRow(t: 1.1, kind: .setEnd, detail: "1"),
            Recording.EventRow(t: 1.3, kind: .error, detail: "пульс: нет данных, ждём"),
            Recording.EventRow(t: 1.6, kind: .setStart, detail: "2"),
            Recording.EventRow(t: 2.8, kind: .setEnd, detail: "2"),
        ]
        for event in eventRows { try events.append(event) }

        let files = [try motion.close(), try heart.close(), try sets.close(), try events.close()]
        let meta = Recording.Meta(
            formatVersion: Recording.formatVersion, sessionID: RecordingFixtures.sessionID,
            folderName: folderName, timeZoneIdentifier: "Europe/Moscow",
            startAnchor: anchor,
            endAnchor: Recording.ClockAnchor(date: start.addingTimeInterval(3), systemUptime: uptime + 3),
            firstMotionLatencyS: 0.012, deviceModel: "Watch5,9", osVersion: "10.6.2", appVersion: "0.1 (1)",
            requestedMotionHz: 100, motionRate: estimator.summary(),
            batteryStart: Recording.normalizedBatteryLevel(0.85), batteryEnd: Recording.normalizedBatteryLevel(-1),
            batchedAccelerometerSupported: false, batchedDeviceMotionSupported: false,
            files: files)
        try Recording.encodeMeta(meta).write(to: folder.appendingPathComponent(Recording.FileName.meta),
                                             options: .withoutOverwriting)

        // «iPhone»: видит только папку с файлами.
        var received: [String: Int] = [:]
        for name in try fm.contentsOfDirectory(atPath: folder.path) {
            received[name] = recordingDiskSize(folder.appendingPathComponent(name))
        }
        for name in received.keys.sorted() {
            t.info("\(name): \(received[name] ?? -1) байт")
        }
        let decoded = try Recording.decodeMeta(Data(contentsOf: folder.appendingPathComponent(Recording.FileName.meta)))
        t.check(decoded == meta, "meta.json с диска совпал с тем, что писали часы")
        let report = Recording.checkCompleteness(meta: decoded, receivedFiles: received)
        t.check(report.isComplete && report.summaryText == "полный", "проверка полноты: «\(report.summaryText)»")

        func read<R: Recording.Row>(_ type: R.Type, _ name: String) throws -> [R] {
            try Recording.parseCSV(type, from: Data(contentsOf: folder.appendingPathComponent(name)))
        }
        let motionRows = try read(Recording.MotionRow.self, Recording.FileName.motion)
        let heartRows = try read(Recording.HeartRateRow.self, Recording.FileName.heartRate)
        let setRows = try read(Recording.SetRow.self, Recording.FileName.sets)
        let eventRowsRead = try read(Recording.EventRow.self, Recording.FileName.events)
        let rowsInMeta = Dictionary(uniqueKeysWithValues: decoded.files.map { ($0.name, $0.rows) })
        t.check(motionRows.count == rowsInMeta["motion.csv"] && heartRows.count == rowsInMeta["heart_rate.csv"]
                && setRows.count == rowsInMeta["sets.csv"] && eventRowsRead.count == rowsInMeta["events.csv"],
                "строк в файлах \(motionRows.count), \(heartRows.count), \(setRows.count), \(eventRowsRead.count) "
                + "= rows в meta.json")
        // Время записано с 6 знаками: допуск половина шага 0,5 мкс.
        t.checkClose(motionRows.first?.t ?? .nan, 0, tolerance: 0.5e-6, "первый t движения (U через якорь)")
        t.checkClose(motionRows.last?.t ?? .nan, 2.99, tolerance: 0.5e-6, "последний t движения (U + 2,99 через якорь)")
        let heartTimes = heartRows.map(\.t)
        let expectedHeart: [Double] = [0, 5, 10, 15, 20]
        t.check(heartTimes.count == 5 && zip(heartTimes, expectedHeart).allSatisfy { abs($0 - $1) <= 1e-6 },
                "t пульса (даты D + 5k через якорь): \(heartTimes.map { fmt($0) }.joined(separator: ", "))")
        t.check(eventRowsRead == eventRows, "события с запятой в detail прочитаны теми же")
        let rate = decoded.motionRate
        t.check(rate?.sampleCount == 300, "в meta.json замеров движения \(rate?.sampleCount ?? -1), ожидалось 300")
        t.checkClose(rate?.medianIntervalS ?? .nan, 0.01, tolerance: 1e-9, "медиана интервала в meta.json, с")
        t.check(decoded.batteryStart == 0.85 && decoded.batteryEnd == nil,
                "заряд: в начале 0,85, в конце неизвестен (было -1) и записан как null")
    } catch {
        t.check(false, "сеанс целиком: ошибка \(error)")
    }
}

fileprivate func recordingSizeEstimate(_ t: TestRunner) {
    t.section("Размер motion.csv за час при 100 Гц")
    // Каждая десятая строка часа (36 000 строк): t от 0 до 3599,9 с и
    // случайные значения, как в группе А. Средняя длина строки на весь час
    // такая же, потому что t растёт равномерно.
    var rng = SeededRandom(seed: 7)
    var totalBytes = 0
    var rowCount = 0
    for i in stride(from: 0, through: 359_990, by: 10) {
        let row = recordingRandomMotionRow(&rng, t: Double(i) / 100)
        totalBytes += Recording.csvLine(row.csvFields() ?? []).utf8.count
        rowCount += 1
    }
    let meanLength = Double(totalBytes) / Double(rowCount)
    let megabytesPerHour = meanLength * 360_000 / 1e6
    t.info("строк \(rowCount), средняя длина \(fmt(meanLength, 4)) байт")
    t.info("за час 360 000 строк: \(fmt(megabytesPerHour, 4)) МБ, за 2 часа \(fmt(2 * megabytesPerHour, 4)) МБ (МБ = 10^6 байт)")
    // Границы: самая короткая строка 0.000000 и 9 положительных значений
    // (72 байта), самая длинная t с 4 цифрами до точки и 9 отрицательных
    // значений с |x| < 10 (84 байта).
    t.check(rowCount == 36_000 && meanLength >= 72 && meanLength <= 84,
            "средняя длина строки \(fmt(meanLength, 4)) байт в границах 72...84")
}
