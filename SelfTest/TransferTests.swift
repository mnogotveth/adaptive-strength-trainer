import Foundation

// Проверки передачи записей (Shared/Transfer) и сводки сеанса для iPhone
// (Shared/Recording/RecordingOverview.swift).
//
// Образец «сеанс П» пишет настоящий регистратор во временную папку, поэтому
// правильные ответы известны из построения: три подхода, 250 замеров, 600 с.
// Сама передача WatchConnectivity здесь не участвует: проверяется всё, что
// стоит вокруг неё (подпись файла, перенос на место, план досылки, полнота).

/// Вызывается из main.swift одной строкой.
func runTransferTests(_ t: TestRunner) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("transfer-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    transferDurationText(t)
    transferMetadata(t)
    transferPlan(t)
    transferSendingRules(t)
    transferState(t, root: root.appendingPathComponent("state"))
    transferStoreFile(t, root: root.appendingPathComponent("store"))

    guard let sample = writeSampleSession(t, root: root.appendingPathComponent("watch")) else { return }
    overviewOfCompleteSession(t, sample: sample)
    overviewOfIncompleteSessions(t, sample: sample, root: root.appendingPathComponent("broken"))
    transferInspectFolder(t, sample: sample, root: root.appendingPathComponent("inspect"))
    transferEndToEnd(t, sample: sample, root: root.appendingPathComponent("e2e"))
}

// MARK: - Помощники (без private: нужны и TransferReceiptsTests.swift)

private let u0 = RecordingFixtures.uptime
private let d0 = RecordingFixtures.start
private var fileManager: FileManager { FileManager.default }

private func describe(_ value: Any?) -> String {
    value.map { "\($0)" } ?? "nil"
}

func makeFolder(_ url: URL) {
    try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
}

private func write(_ text: String, to url: URL) {
    try? Data(text.utf8).write(to: url)
}

/// Копия папки сеанса под тем же именем в другом корне.
func copySession(_ folder: URL, to root: URL) -> URL {
    makeFolder(root)
    let copy = root.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
    try? fileManager.copyItem(at: folder, to: copy)
    return copy
}

func startInfo(sessionID: UUID = RecordingFixtures.sessionID) -> WatchFlow.SessionStart {
    WatchFlow.SessionStart(sessionID: sessionID, date: d0, systemUptime: u0,
                           timeZone: RecordingFixtures.moscow, batteryLevel: 0.85,
                           deviceModel: "Watch5,9", osVersion: "10.6.2", appVersion: "0.1 (1)")
}

/// Образец «сеанс П»: 250 замеров движения с шагом 0,01 с, один замер пульса,
/// три подписанных подхода (присед, становая, присед), 600 с по uptime и
/// 601,5 с по дате (расхождение нарочно: видно, по какой шкале длительность).
func writeSampleSession(_ t: TestRunner, root: URL) -> URL? {
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
    do {
        try recorder.start(startInfo())
        for k in 1...250 {
            let stamp = u0 + 0.01 * Double(k)
            recorder.addMotion(WatchFlow.MotionInput(timestamp: stamp, userAcceleration: Vector3(0, 0, 0),
                                                     gravity: Vector3(0, 0, -1), rotationRate: Vector3(0, 0, 0)),
                               receivedAtUptime: stamp + 0.012)
        }
        recorder.addHeartRate(bpm: 96, date: d0.addingTimeInterval(5))
        let sets: [(TrainingExercise, Int, Int, Recording.RepsInReserve)] = [
            (.squat, 40, 5, .oneOrTwo), (.deadlift, 48, 3, .zero), (.squat, 40, 5, .threeOrMore),
        ]
        for (index, set) in sets.enumerated() {
            let base = u0 + 100 * Double(index + 1)
            try recorder.beginSet(exercise: set.0, uptime: base)
            _ = try recorder.endSet(uptime: base + 30)
            try recorder.saveSet(WatchFlow.SetLabel(exercise: set.0, weightStep: set.1, reps: set.2, rir: set.3),
                                 uptime: base + 40)
        }
        _ = try recorder.finish(date: d0.addingTimeInterval(601.5), uptime: u0 + 600, batteryLevel: 0.80)
    } catch {
        t.check(false, "образец сеанса не записался: \(error)")
        return nil
    }
    guard let folder = recorder.folderURL else {
        t.check(false, "у образца сеанса нет папки")
        return nil
    }
    return folder
}

/// meta для проверок плана: размеры файлов заданы в тесте.
func planMeta(_ files: [(String, Int)]) -> Recording.Meta {
    recordingTestMeta(files: files.map { Recording.FileInfo(name: $0.0, bytes: $0.1, rows: 1, skippedRows: 0) },
                      motionRate: nil)
}

// MARK: - Проверка 9. Длительность текстом

private func transferDurationText(_ t: TestRunner) {
    t.section("Записи: длительность текстом")
    let cases: [(Double, String)] = [
        (0, "0:00"), (59.4, "0:59"), (59.5, "1:00"), (600, "10:00"),
        (3599.5, "1:00:00"), (3661, "1:01:01"),
        (.nan, "--"), (.infinity, "--"), (-1, "--"),
        // Граница защиты от переполнения Int: 1e12 уже прочерк, на секунду меньше ещё число.
        // 999 999 999 999 = 277 777 777 · 3600 + 46 · 60 + 39.
        (1e12, "--"), (999_999_999_999, "277777777:46:39"), (-.infinity, "--"),
    ]
    for (seconds, expected) in cases {
        let text = Recording.durationText(seconds)
        t.check(text == expected, "durationText(\(seconds)): получено \(text), ожидалось \(expected)")
    }
}

// MARK: - Проверка 3. Metadata

private func transferMetadata(_ t: TestRunner) {
    t.section("Передача: подпись файла (metadata) и проверка имён")
    let tag = Transfer.FileTag(folderName: "2026-11-22_18-05-31_ab12cd", fileName: "motion.csv")
    let metadata = Transfer.metadata(for: tag)
    let parsed = try? Transfer.parseMetadata(metadata)
    t.check(parsed == tag, "туда и обратно: получено \(describe(parsed)), ожидалось \(tag)")
    // Строки ключей это договор двух приложений: проверяются буквально.
    t.check(metadata.keys.sorted() == ["file_name", "session_folder"]
                && metadata["session_folder"] as? String == tag.folderName
                && metadata["file_name"] as? String == tag.fileName,
            "ключи metadata: \(metadata.keys.sorted()); ожидались ровно file_name и session_folder с именами файла и папки")
    var extra = metadata
    extra["later"] = 1
    t.check((try? Transfer.parseMetadata(extra)) == tag, "лишний ключ в metadata не мешает разбору")

    recordingExpectError(t, "metadata нет", expected: Transfer.TransferError.missingMetadata) {
        _ = try Transfer.parseMetadata(nil)
    }
    recordingExpectError(t, "нет ключа папки", expected: Transfer.TransferError.missingKey("session_folder")) {
        _ = try Transfer.parseMetadata(["file_name": "motion.csv"])
    }
    recordingExpectError(t, "нет ключа файла", expected: Transfer.TransferError.missingKey("file_name")) {
        _ = try Transfer.parseMetadata(["session_folder": "a"])
    }
    // Порядок проверки: сначала папка. Без обоих ключей названа папка.
    recordingExpectError(t, "пустой словарь", expected: Transfer.TransferError.missingKey("session_folder")) {
        _ = try Transfer.parseMetadata([:])
    }
    recordingExpectError(t, "папка числом 5", expected: Transfer.TransferError.notAString(key: "session_folder")) {
        _ = try Transfer.parseMetadata(["session_folder": 5, "file_name": "motion.csv"])
    }
    recordingExpectError(t, "файл числом 5", expected: Transfer.TransferError.notAString(key: "file_name")) {
        _ = try Transfer.parseMetadata(["session_folder": "a", "file_name": 5])
    }

    let longest = String(repeating: "a", count: 255)
    let tooLong = String(repeating: "a", count: 256)
    let unsafe = ["", ".", "..", "a/b", "../x", "x\ny", tooLong]
    for name in unsafe {
        let shown = name.count > 20 ? "строка из \(name.count) букв" : "\"\(name.replacingOccurrences(of: "\n", with: "\\n"))\""
        recordingExpectError(t, "имя папки \(shown)",
                             expected: Transfer.TransferError.unsafeName(key: "session_folder", value: name)) {
            _ = try Transfer.parseMetadata(["session_folder": name, "file_name": "motion.csv"])
        }
        recordingExpectError(t, "имя файла \(shown)",
                             expected: Transfer.TransferError.unsafeName(key: "file_name", value: name)) {
            _ = try Transfer.parseMetadata(["session_folder": "a", "file_name": name])
        }
    }
    t.check(Transfer.isSafeName(longest) && !Transfer.isSafeName(tooLong),
            "граница длины: 255 букв проходит, 256 нет")
    // Длина считается в байтах UTF-8: 128 русских букв это 256 байт.
    t.check(Transfer.isSafeName(String(repeating: "я", count: 127))
                && !Transfer.isSafeName(String(repeating: "я", count: 128)),
            "длина в байтах UTF-8: 127 русских букв (254 байта) проходят, 128 (256 байт) нет")
    t.check(Transfer.isSafeName("motion.csv") && Transfer.isSafeName("2026-11-22_18-05-31_ab12cd")
                && Transfer.isSafeName("..csv"),
            "обычные имена файла и папки сеанса проходят")
    // Граница управляющих символов: запрещены коды меньше 0x20, пробел (0x20) уже можно.
    let controls: [(String, String, Bool)] = [
        ("a\u{1F}b", "код 0x1F", false), ("a\u{00}b", "код 0x00", false), ("a\tb", "табуляция, код 0x09", false),
        ("a\u{20}b", "пробел, код 0x20", true), ("a\u{7F}b", "код 0x7F, правило его не запрещает", true),
    ]
    for (name, shown, expected) in controls {
        t.check(Transfer.isSafeName(name) == expected,
                "имя с символом (\(shown)): получено \(Transfer.isSafeName(name)), ожидалось \(expected)")
    }
}

// MARK: - Проверки Б-4 и Б-5. Когда досылать и что писать

private func transferSendingRules(_ t: TestRunner) {
    t.section("Передача: когда начинать досылку и строки статуса")
    let phases: [(WatchFlow.Phase, Bool)] = [
        (.notStarted, true), (.finished, true), (.betweenSets, false), (.inSet, false), (.labeling, false),
    ]
    for (phase, expected) in phases {
        t.check(Transfer.canStartSending(during: phase) == expected,
                "досылка в фазе \(phase.rawValue): получено \(Transfer.canStartSending(during: phase)), ожидалось \(expected)")
    }

    let status = Transfer.SendStatus.inProgress(deliveredFiles: 1, totalFiles: 4, remainingBytes: 1000)
    func plan(toSend: [String] = [], inFlight: [String] = [], unavailable: [String] = []) -> Transfer.SendPlan {
        Transfer.SendPlan(toSend: toSend, inFlight: inFlight, unavailable: unavailable, status: status)
    }
    func shown(_ lines: [String]) -> String { lines.map { "«\($0)»" }.joined(separator: " | ") }
    let errorText = "motion.csv не отправлен: сбой"
    let minutes = "может идти несколько минут"

    // (а) Файл в очереди системы: отправка действительно идёт.
    let queued = Transfer.statusLines(plan: plan(inFlight: ["motion.csv"]), isActivated: true, lastError: nil)
    t.check(queued.count == 2 && queued.first?.hasPrefix("Отправка на iPhone: файлов 1 из 4") == true
                && queued.last?.contains(minutes) == true,
            "файл в очереди: \(shown(queued)); ожидались 2 строки, первая «Отправка на iPhone: файлов 1 из 4...»")

    // (б) После ошибки очередь пуста: экран не обещает, что файл идёт.
    let failed = Transfer.statusLines(plan: plan(toSend: ["motion.csv"]), isActivated: true, lastError: errorText)
    t.check(failed.first?.hasPrefix("Не отправлено: файлов 1 из 4") == true && failed.contains(errorText)
                && !failed.contains { $0.contains(minutes) }
                && failed.last == "Повтор при следующем открытии приложения",
            "очередь пуста после ошибки: \(shown(failed)); ожидались «Не отправлено: файлов 1 из 4...», текст ошибки, без слов про несколько минут")
    let queuedWithError = Transfer.statusLines(plan: plan(inFlight: ["motion.csv"]), isActivated: true, lastError: errorText)
    t.check(queuedWithError.count == 3 && queuedWithError.contains(errorText),
            "файл в очереди и есть прошлая ошибка: \(shown(queuedWithError)); ожидались 3 строки с текстом ошибки")

    // (в) Связи нет.
    let offline = Transfer.statusLines(plan: plan(toSend: ["motion.csv"]), isActivated: false, lastError: nil)
    t.check(offline == ["Ждёт отправки на iPhone", "Связь с iPhone ещё не установлена"],
            "связь не активна: \(shown(offline))")
    let offlineError = Transfer.statusLines(plan: plan(toSend: ["motion.csv"]), isActivated: false, lastError: errorText)
    t.check(offlineError == ["Ждёт отправки на iPhone", errorText], "связь не активна и есть ошибка: \(shown(offlineError))")

    // (г) Доставлено: старая ошибка уже не важна.
    let done = Transfer.SendPlan(toSend: [], inFlight: [], unavailable: [], status: .delivered)
    let delivered = Transfer.statusLines(plan: done, isActivated: true, lastError: errorText)
    t.check(delivered == ["Передано на iPhone"], "доставлено, ошибка в памяти: \(shown(delivered)); ожидалось ровно «Передано на iPhone»")

    // (д) Папки ещё нет в планах.
    let unknown = Transfer.statusLines(plan: nil, isActivated: true, lastError: errorText)
    t.check(unknown == ["Ждёт отправки на iPhone", errorText], "плана нет: \(shown(unknown)); ожидались 2 строки")

    // (е) Нужного файла нет на часах.
    let lost = Transfer.statusLines(plan: plan(inFlight: ["motion.csv"], unavailable: ["sets.csv"]),
                                    isActivated: true, lastError: nil)
    t.check(lost.last == "На часах нет файлов: sets.csv", "файла нет на часах: последняя строка «\(lost.last ?? "")»")
}

// MARK: - Проверка 4. План досылки

private func transferPlan(_ t: TestRunner) {
    t.section("Передача: план досылки")
    let meta = planMeta([("motion.csv", 1000), ("heart_rate.csv", 50), ("sets.csv", 200), ("events.csv", 120)])
    let all: Set<String> = ["meta.json", "motion.csv", "heart_rate.csv", "sets.csv", "events.csv"]

    func check(_ plan: Transfer.SendPlan, toSend: [String], inFlight: [String], unavailable: [String],
               status: Transfer.SendStatus, _ what: String) {
        t.check(plan == Transfer.SendPlan(toSend: toSend, inFlight: inFlight, unavailable: unavailable, status: status),
                "\(what): toSend \(plan.toSend), в очереди \(plan.inFlight), недоступны \(plan.unavailable), статус \(plan.status); ожидались \(toSend), \(inFlight), \(unavailable), \(status)")
    }

    // 1370 = 1000 + 50 + 200 + 120; meta.json в байтах не считается.
    check(Transfer.sendPlan(meta: meta, delivered: [], inFlight: [], filesOnDisk: all),
          toSend: ["meta.json", "heart_rate.csv", "events.csv", "sets.csv", "motion.csv"], inFlight: [], unavailable: [],
          status: .inProgress(deliveredFiles: 0, totalFiles: 5, remainingBytes: 1370),
          "ничего не доставлено")
    // 1320 = 1000 + 200 + 120.
    check(Transfer.sendPlan(meta: meta, delivered: ["meta.json", "heart_rate.csv"], inFlight: ["motion.csv"], filesOnDisk: all),
          toSend: ["events.csv", "sets.csv"], inFlight: ["motion.csv"], unavailable: [],
          status: .inProgress(deliveredFiles: 2, totalFiles: 5, remainingBytes: 1320),
          "доставлены два, в очереди motion.csv")
    check(Transfer.sendPlan(meta: meta, delivered: ["meta.json", "heart_rate.csv", "sets.csv", "events.csv"],
                            inFlight: ["motion.csv"], filesOnDisk: all),
          toSend: [], inFlight: ["motion.csv"], unavailable: [],
          status: .inProgress(deliveredFiles: 4, totalFiles: 5, remainingBytes: 1000),
          "доставлено 4, в очереди motion.csv (ставить нечего, но ещё не доставлено)")
    check(Transfer.sendPlan(meta: meta, delivered: all, inFlight: [], filesOnDisk: all),
          toSend: [], inFlight: [], unavailable: [], status: .delivered,
          "доставлены все пять")
    // Доставленные файлы на часах могут уже отсутствовать: статус от диска не зависит.
    check(Transfer.sendPlan(meta: meta, delivered: all, inFlight: [], filesOnDisk: []),
          toSend: [], inFlight: [], unavailable: [], status: .delivered,
          "доставлены все пять, на диске пусто")
    check(Transfer.sendPlan(meta: meta, delivered: ["sets.csv"], inFlight: ["sets.csv"], filesOnDisk: all),
          toSend: ["meta.json", "heart_rate.csv", "events.csv", "motion.csv"], inFlight: [], unavailable: [],
          status: .inProgress(deliveredFiles: 1, totalFiles: 5, remainingBytes: 1170),
          "sets.csv и доставлен, и в очереди: считается доставленным")
    check(Transfer.sendPlan(meta: meta, delivered: [], inFlight: [], filesOnDisk: all.subtracting(["sets.csv"])),
          toSend: ["meta.json", "heart_rate.csv", "events.csv", "motion.csv"], inFlight: [], unavailable: ["sets.csv"],
          status: .inProgress(deliveredFiles: 0, totalFiles: 5, remainingBytes: 1370),
          "sets.csv нет на диске")
    check(Transfer.sendPlan(meta: meta, delivered: ["old.csv", "meta.json"], inFlight: ["other.csv"], filesOnDisk: all),
          toSend: ["heart_rate.csv", "events.csv", "sets.csv", "motion.csv"], inFlight: [], unavailable: [],
          status: .inProgress(deliveredFiles: 1, totalFiles: 5, remainingBytes: 1370),
          "чужие имена old.csv в доставленных и other.csv в очереди не считаются")

    check(Transfer.sendPlan(meta: planMeta([]), delivered: [], inFlight: [], filesOnDisk: ["meta.json"]),
          toSend: ["meta.json"], inFlight: [], unavailable: [],
          status: .inProgress(deliveredFiles: 0, totalFiles: 1, remainingBytes: 0),
          "meta.files пуст")
    check(Transfer.sendPlan(meta: planMeta([("b.csv", 50), ("a.csv", 50), ("c.csv", 10)]), delivered: [], inFlight: [],
                            filesOnDisk: ["meta.json", "a.csv", "b.csv", "c.csv"]),
          toSend: ["meta.json", "c.csv", "b.csv", "a.csv"], inFlight: [], unavailable: [],
          status: .inProgress(deliveredFiles: 0, totalFiles: 4, remainingBytes: 110),
          "два файла по 50 байт: порядок как в meta.files (b, потом a)")
    check(Transfer.sendPlan(meta: planMeta([("../x", 5), ("a.csv", 50)]), delivered: [], inFlight: [],
                            filesOnDisk: ["meta.json", "a.csv", "../x"]),
          toSend: ["meta.json", "a.csv"], inFlight: [], unavailable: ["../x"],
          status: .inProgress(deliveredFiles: 0, totalFiles: 3, remainingBytes: 55),
          "небезопасное имя ../x в meta.files")
    check(Transfer.sendPlan(meta: planMeta([("a.csv", 50), ("a.csv", 70), ("meta.json", 9)]), delivered: [], inFlight: [],
                            filesOnDisk: ["meta.json", "a.csv"]),
          toSend: ["meta.json", "a.csv"], inFlight: [], unavailable: [],
          status: .inProgress(deliveredFiles: 0, totalFiles: 2, remainingBytes: 50),
          "повтор имени и meta.json внутри meta.files пропускаются")
}

// MARK: - Проверка 5. Состояние отправки

private func transferState(_ t: TestRunner, root: URL) {
    t.section("Передача: состояние отправки (transfer_state.json)")
    makeFolder(root)
    t.check(Transfer.decodeState(nil) == Transfer.SessionState(delivered: []), "файла нет: пустое состояние")
    t.check(Transfer.decodeState(Data("не json".utf8)) == Transfer.SessionState(delivered: [])
                && Transfer.decodeState(Data("{\"delivered\": 5}".utf8)) == Transfer.SessionState(delivered: []),
            "мусор и чужая структура читаются как пустое состояние")
    let encoded = try? Transfer.encodeState(Transfer.SessionState(delivered: ["sets.csv", "events.csv", "sets.csv"]))
    let decoded = Transfer.decodeState(encoded)
    t.check(decoded.delivered == ["events.csv", "sets.csv"],
            "запись и чтение: \(decoded.delivered); ожидалось [events.csv, sets.csv] (без повтора, по алфавиту)")
    t.check(encoded.map { String(decoding: $0, as: UTF8.self) } == "{\"delivered\":[\"events.csv\",\"sets.csv\"]}",
            "текст файла: \(describe(encoded.map { String(decoding: $0, as: UTF8.self) }))")

    let stateURL = root.appendingPathComponent(Transfer.stateFileName)
    do {
        try Transfer.markDelivered(fileName: "sets.csv", in: root)
        try Transfer.markDelivered(fileName: "events.csv", in: root)
        let afterTwo = try Data(contentsOf: stateURL)
        t.check(Transfer.decodeState(afterTwo).delivered == ["events.csv", "sets.csv"],
                "markDelivered дважды: в файле \(Transfer.decodeState(afterTwo).delivered); ожидались оба имени")
        try Transfer.markDelivered(fileName: "sets.csv", in: root)
        let afterRepeat = try Data(contentsOf: stateURL)
        t.check(afterRepeat == afterTwo, "повтор имени: файл не изменился")
        // Испорченный файл состояния не мешает: читается как пустой и перезаписывается.
        write("{", to: stateURL)
        try Transfer.markDelivered(fileName: "motion.csv", in: root)
        t.check(Transfer.decodeState(try Data(contentsOf: stateURL)).delivered == ["motion.csv"],
                "после испорченного файла состояние начинается заново")
    } catch {
        t.check(false, "проверка состояния прервана ошибкой: \(error)")
    }
}

// MARK: - Проверка 8. Перенос файла на место

private func transferStoreFile(_ t: TestRunner, root: URL) {
    t.section("Передача: перенос полученного файла")
    let inbox = root.appendingPathComponent("inbox", isDirectory: true)
    let sessions = root.appendingPathComponent("Sessions", isDirectory: true)
    makeFolder(inbox)
    let tag = Transfer.FileTag(folderName: "2026-11-22_18-05-31_ab12cd", fileName: "sets.csv")
    let expected = sessions.appendingPathComponent(tag.folderName).appendingPathComponent(tag.fileName)

    let first = inbox.appendingPathComponent("first.tmp")
    write("первое содержимое", to: first)
    let stored = try? Transfer.storeReceivedFile(at: first, tag: tag, sessionsRoot: sessions)
    let firstText = (try? Data(contentsOf: expected)).map { String(decoding: $0, as: UTF8.self) }
    t.check(stored?.path == expected.path && firstText == "первое содержимое" && !fileManager.fileExists(atPath: first.path),
            "перенос: файл на месте \(describe(stored?.lastPathComponent)), содержимое \(describe(firstText)), исходного файла нет")

    // Повтор: прежний файл мог быть обрезан, новый его заменяет.
    let second = inbox.appendingPathComponent("second.tmp")
    write("второе", to: second)
    let again = try? Transfer.storeReceivedFile(at: second, tag: tag, sessionsRoot: sessions)
    let secondText = (try? Data(contentsOf: expected)).map { String(decoding: $0, as: UTF8.self) }
    t.check(again != nil && secondText == "второе" && !fileManager.fileExists(atPath: second.path),
            "повторный перенос с той же меткой: содержимое \(describe(secondText)); ожидалось «второе»")

    let third = inbox.appendingPathComponent("third.tmp")
    write("x", to: third)
    recordingExpectError(t, "метка с папкой ..",
                         expected: Transfer.TransferError.unsafeName(key: "session_folder", value: "..")) {
        _ = try Transfer.storeReceivedFile(at: third, tag: Transfer.FileTag(folderName: "..", fileName: "x.csv"),
                                           sessionsRoot: sessions)
    }
    recordingExpectError(t, "метка с файлом ..",
                         expected: Transfer.TransferError.unsafeName(key: "file_name", value: "..")) {
        _ = try Transfer.storeReceivedFile(at: third, tag: Transfer.FileTag(folderName: "a", fileName: ".."),
                                           sessionsRoot: sessions)
    }
    let sessionFolders = (try? fileManager.contentsOfDirectory(atPath: sessions.path)) ?? []
    let rootItems = ((try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    t.check(sessionFolders == [tag.folderName] && rootItems == ["Sessions", "inbox"]
                && fileManager.fileExists(atPath: third.path),
            "плохая метка ничего не создала: в Sessions \(sessionFolders), в корне \(rootItems), исходный файл на месте")

    var cannotStore = false
    do {
        _ = try Transfer.storeReceivedFile(at: inbox.appendingPathComponent("missing.tmp"), tag: tag, sessionsRoot: sessions)
    } catch Transfer.TransferError.cannotStore {
        cannotStore = true
    } catch {}
    let kept = (try? Data(contentsOf: expected)).map { String(decoding: $0, as: UTF8.self) }
    t.check(cannotStore && kept == "второе",
            "исходного файла нет: cannotStore \(cannotStore), прежний файл цел (\(describe(kept)))")

    // Замена не теряет прежний файл.
    // Исходный файл лежит в папке без права записи: перенести его оттуда нельзя.
    // Прежний код сначала удалял файл на месте и после такой ошибки не оставлял ни одного.
    let sessionFolder = sessions.appendingPathComponent(tag.folderName, isDirectory: true)
    func leftovers() -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: sessionFolder.path)) ?? [])
            .filter { $0.hasPrefix(Transfer.incomingPrefix) }
    }
    t.check(leftovers().isEmpty && Transfer.incomingPrefix == ".incoming-",
            "после первого переноса и после замены временных файлов .incoming- в папке сеанса нет: \(leftovers())")

    let locked = root.appendingPathComponent("locked", isDirectory: true)
    makeFolder(locked)
    let stuck = locked.appendingPathComponent("stuck.tmp")
    write("новое", to: stuck)
    try? fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    var refused = false
    do {
        _ = try Transfer.storeReceivedFile(at: stuck, tag: tag, sessionsRoot: sessions)
    } catch Transfer.TransferError.cannotStore {
        refused = true
    } catch {}
    // Права возвращаются до проверок и уборки: иначе временную папку не удалить.
    try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
    let survived = (try? Data(contentsOf: expected)).map { String(decoding: $0, as: UTF8.self) }
    let stuckText = (try? Data(contentsOf: stuck)).map { String(decoding: $0, as: UTF8.self) }
    t.check(refused, "перенос из папки без права записи: ошибка cannotStore \(refused)")
    t.check(survived == "второе", "после неудачной замены прежний файл на месте: \(describe(survived)); ожидалось «второе»")
    t.check(stuckText == "новое" && leftovers().isEmpty,
            "исходный файл на месте (\(describe(stuckText))), временных файлов в папке сеанса нет: \(leftovers())")

    // После возврата прав тот же файл заменяет прежний.
    let retried = try? Transfer.storeReceivedFile(at: stuck, tag: tag, sessionsRoot: sessions)
    let finalText = (try? Data(contentsOf: expected)).map { String(decoding: $0, as: UTF8.self) }
    let folderItems = ((try? fileManager.contentsOfDirectory(atPath: sessionFolder.path)) ?? []).sorted()
    t.check(retried != nil && finalText == "новое" && folderItems == [tag.fileName],
            "повтор после возврата прав: содержимое \(describe(finalText)), в папке сеанса только \(folderItems)")
}

// MARK: - Проверка 1. Сводка полного сеанса

private func overviewOfCompleteSession(_ t: TestRunner, sample: URL) {
    t.section("Записи: сводка полного сеанса")
    let overview = Recording.loadSessionOverview(folder: sample)
    // 15:05:31 UTC это 18:05:31 в Москве; хвост из UUID образца.
    t.check(overview.folderName == "2026-11-22_18-05-31_ab12cd", "имя папки: \(overview.folderName)")
    t.check(overview.state == .complete && overview.completeness?.isComplete == true,
            "состояние: \(overview.state); ожидалось complete")
    t.check(overview.startDate == d0 && overview.timeZoneIdentifier == "Europe/Moscow",
            "начало \(describe(overview.startDate)), пояс \(describe(overview.timeZoneIdentifier))")
    // Точное равенство: 37770,5 и 38370,5 представимы в Double точно. По
    // датам вышло бы 601,5: так видно, что взята шкала uptime.
    t.check(overview.durationS == 600, "длительность: \(describe(overview.durationS)) с; ожидалось 600 (по uptime, а не 601,5 по дате)")
    t.check(overview.sets?.count == 3, "подходов: \(describe(overview.sets?.count)); ожидалось 3")
    t.check(overview.exercises == ["squat", "deadlift"],
            "упражнения: \(overview.exercises); ожидалось [squat, deadlift] (без повтора, в порядке появления)")
    t.check(overview.sets?.map(\.repsActual) == [5, 3, 5] && overview.sets?.map(\.weightKg) == [100, 120, 100]
                && overview.sets?.map(\.rir) == [.oneOrTwo, .zero, .threeOrMore],
            "подписи подходов: повторения \(describe(overview.sets?.map(\.repsActual))), вес \(describe(overview.sets?.map(\.weightKg)))")
    t.check(overview.batteryStart == 0.85 && overview.batteryEnd == 0.8,
            "заряд: \(describe(overview.batteryStart)) → \(describe(overview.batteryEnd)); ожидалось 0.85 → 0.8")

    let meta = (try? Data(contentsOf: sample.appendingPathComponent("meta.json"))).flatMap { try? Recording.decodeMeta($0) }
    t.check(overview.meanMotionRateHz != nil && overview.meanMotionRateHz == meta?.motionRate?.meanRateHz,
            "частота в сводке равна частоте из meta.json: \(describe(overview.meanMotionRateHz))")
    // 249 интервалов по 0,01 с; допуск на погрешность сложения Double.
    t.checkClose(overview.meanMotionRateHz ?? .nan, 100, tolerance: 0.01, "средняя частота замеров, Гц")

    var onDisk = 0
    let names = ["motion.csv", "heart_rate.csv", "sets.csv", "events.csv", "meta.json"]
    for name in names {
        let attributes = try? fileManager.attributesOfItem(atPath: sample.appendingPathComponent(name).path)
        onDisk += (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }
    t.check(overview.files.keys.sorted() == names.sorted() && overview.totalBytes == onDisk && onDisk > 0,
            "файлов \(overview.files.count), размер \(overview.totalBytes) байт; на диске пять файлов, \(onDisk) байт")
    t.check(overview.problems.isEmpty, "проблем разбора нет: \(overview.problems)")
    t.info("motion.csv \(overview.files["motion.csv"] ?? -1) байт, sets.csv \(overview.files["sets.csv"] ?? -1), events.csv \(overview.files["events.csv"] ?? -1), heart_rate.csv \(overview.files["heart_rate.csv"] ?? -1), meta.json \(overview.files["meta.json"] ?? -1)")
}

// MARK: - Проверка 2. Неполные сеансы

private func overviewOfIncompleteSessions(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Записи: неполные сеансы")
    func variant(_ name: String, _ change: (URL) -> Void) -> Recording.SessionOverview {
        let copy = copySession(sample, to: root.appendingPathComponent(name))
        change(copy)
        return Recording.loadSessionOverview(folder: copy)
    }
    func remove(_ file: String) -> (URL) -> Void {
        { try? fileManager.removeItem(at: $0.appendingPathComponent(file)) }
    }

    let noMotion = variant("no-motion", remove("motion.csv"))
    t.check(noMotion.state == .incomplete && noMotion.completeness?.missing == ["motion.csv"] && noMotion.sets?.count == 3,
            "без motion.csv: \(noMotion.state), не хватает \(describe(noMotion.completeness?.missing)), подходов \(describe(noMotion.sets?.count)); ожидались incomplete, [motion.csv], 3")

    let noMeta = variant("no-meta", remove("meta.json"))
    t.check(noMeta.state == .waitingForMeta && noMeta.completeness == nil && noMeta.startDate == nil
                && noMeta.durationS == nil,
            "без meta.json: \(noMeta.state), полнота \(describe(noMeta.completeness)), начало \(describe(noMeta.startDate))")
    t.check(noMeta.sets?.count == 3 && noMeta.exercises == ["squat", "deadlift"] && noMeta.files.count == 4,
            "без meta.json подходов \(describe(noMeta.sets?.count)), упражнения \(noMeta.exercises), файлов \(noMeta.files.count); ожидались 3, [squat, deadlift], 4")

    let noSets = variant("no-sets", remove("sets.csv"))
    t.check(noSets.sets == nil && noSets.exercises.isEmpty && noSets.completeness?.missing == ["sets.csv"]
                && noSets.state == .incomplete && noSets.problems.isEmpty,
            "без sets.csv: подходы \(describe(noSets.sets)), упражнения \(noSets.exercises), не хватает \(describe(noSets.completeness?.missing))")

    let cut = variant("cut-motion") { folder in
        let url = folder.appendingPathComponent("motion.csv")
        if let data = try? Data(contentsOf: url) {
            try? data.dropLast(10).write(to: url)
        }
    }
    let mismatch = cut.completeness?.sizeMismatches ?? []
    t.check(cut.state == .incomplete && mismatch.count == 1 && mismatch.first?.name == "motion.csv"
                && (mismatch.first.map { $0.expectedBytes - $0.actualBytes }) == 10
                && cut.completeness?.missing == [],
            "motion.csv короче на 10 байт: \(cut.state), несовпадений \(mismatch.count), разница \(describe(mismatch.first.map { $0.expectedBytes - $0.actualBytes })) байт")

    let badMeta = variant("bad-meta") { write("{", to: $0.appendingPathComponent("meta.json")) }
    var isUnreadable = false
    if case .unreadableMeta = badMeta.state { isUnreadable = true }
    t.check(isUnreadable && badMeta.problems.count == 1 && badMeta.completeness == nil && badMeta.sets?.count == 3,
            "meta.json испорчен: unreadableMeta \(isUnreadable), проблем \(badMeta.problems.count), подходов \(describe(badMeta.sets?.count))")

    let badSets = variant("bad-sets") { write("a,b\r\n1,2\r\n", to: $0.appendingPathComponent("sets.csv")) }
    t.check(badSets.sets == nil && badSets.problems.count == 1 && badSets.exercises.isEmpty
                && badSets.startDate == d0,
            "sets.csv с чужим заголовком: подходы \(describe(badSets.sets)), проблем \(badSets.problems.count), остальная сводка цела")

    let emptyFolder = root.appendingPathComponent("empty/2026-01-01_00-00-00_000000", isDirectory: true)
    makeFolder(emptyFolder)
    let empty = Recording.loadSessionOverview(folder: emptyFolder)
    t.check(empty.state == .waitingForMeta && empty.totalBytes == 0 && empty.files.isEmpty && empty.sets == nil
                && empty.exercises.isEmpty && empty.problems.isEmpty && empty.folderName == "2026-01-01_00-00-00_000000",
            "пустая папка: \(empty.state), байт \(empty.totalBytes), файлов \(empty.files.count)")

    // Подпапка внутри папки сеанса в список файлов не попадает.
    let withSubfolder = variant("subfolder") { makeFolder($0.appendingPathComponent("extra", isDirectory: true)) }
    t.check(withSubfolder.files.count == 5 && withSubfolder.state == .complete,
            "подпапка внутри сеанса: файлов \(withSubfolder.files.count), состояние \(withSubfolder.state); ожидались 5 и complete")

    // Сеанс без подходов: только start и finish.
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root.appendingPathComponent("no-sets-session"))
    do {
        try recorder.start(startInfo())
        _ = try recorder.finish(date: d0.addingTimeInterval(10), uptime: u0 + 10, batteryLevel: 0.84)
        if let folder = recorder.folderURL {
            let overview = Recording.loadSessionOverview(folder: folder)
            t.check(overview.sets?.count == 0 && overview.exercises.isEmpty && overview.state == .complete
                        && overview.meanMotionRateHz == nil,
                    "сеанс без подходов: подходов \(describe(overview.sets?.count)), упражнений \(overview.exercises.count), \(overview.state)")
        }
    } catch {
        t.check(false, "сеанс без подходов не записался: \(error)")
    }

    // Без диска: meta без end_anchor и неизвестный код упражнения.
    var meta = recordingTestMeta(files: [], motionRate: nil)
    meta.endAnchor = nil
    let rows = [
        Recording.SetRow(setNumber: 1, exercise: "lunge", weightKg: 20, tStart: 1, tEnd: 2),
        Recording.SetRow(setNumber: 2, exercise: "squat", weightKg: 20, tStart: 3, tEnd: 4),
        Recording.SetRow(setNumber: 3, exercise: "lunge", weightKg: 20, tStart: 5, tEnd: 6),
    ]
    let built = Recording.sessionOverview(folderName: "x", metaData: try? Recording.encodeMeta(meta),
                                          setsData: Recording.csvData(rows), files: ["meta.json": 1, "sets.csv": 1])
    t.check(built.durationS == nil && built.startDate == d0 && built.state == .complete,
            "meta без end_anchor: длительность \(describe(built.durationS)), начало есть, \(built.state)")
    t.check(built.exercises == ["lunge", "squat"] && built.sets?.count == 3,
            "неизвестный код упражнения остаётся как есть: \(built.exercises)")
    // С end_anchor из образца meta: час по обеим шкалам.
    let hour = Recording.sessionOverview(folderName: "x",
                                         metaData: try? Recording.encodeMeta(recordingTestMeta(files: [], motionRate: nil)),
                                         setsData: nil, files: [:])
    t.check(hour.durationS == 3600 && hour.batteryStart == 0.85 && hour.batteryEnd == nil,
            "meta с end_anchor: длительность \(describe(hour.durationS)) с, заряд в конце \(describe(hour.batteryEnd))")
}

// MARK: - Проверка 6. Просмотр папки на часах

private func transferInspectFolder(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Передача: просмотр папки сеанса и список папок")
    let state = Transfer.inspectFolder(sample, inFlight: [])
    if case .closed(let plan) = state {
        let sizes = Recording.regularFiles(in: sample)
        let csvBytes = sizes.filter { $0.key != "meta.json" }.values.reduce(0, +)
        t.check(plan.toSend.count == 5 && plan.toSend.first == "meta.json" && plan.toSend.last == "motion.csv"
                    && plan.inFlight.isEmpty && plan.unavailable.isEmpty,
                "закрытый сеанс: toSend \(plan.toSend); первый meta.json, последний motion.csv (самый большой)")
        t.check(plan.status == .inProgress(deliveredFiles: 0, totalFiles: 5, remainingBytes: csvBytes),
                "статус \(plan.status); ожидалось 0 из 5 и \(csvBytes) байт (сумма CSV на диске)")
        let order = plan.toSend.dropFirst().map { sizes[$0] ?? -1 }
        t.check(order == order.sorted(), "CSV в плане по возрастанию размера: \(order)")
    } else {
        t.check(false, "закрытый сеанс: получено \(state), ожидалось closed")
    }
    let queued = Transfer.inspectFolder(sample, inFlight: ["motion.csv", "meta.json"])
    if case .closed(let plan) = queued {
        t.check(plan.toSend.count == 3 && plan.inFlight == ["meta.json", "motion.csv"],
                "два файла уже в очереди: toSend \(plan.toSend), в очереди \(plan.inFlight)")
    } else {
        t.check(false, "сеанс с очередью: получено \(queued)")
    }

    let open = WatchFlow.SessionRecorder(sessionsRoot: root.appendingPathComponent("open"))
    do {
        try open.start(startInfo())
        if let folder = open.folderURL {
            let state = Transfer.inspectFolder(folder, inFlight: [])
            t.check(state == .unclosed, "сеанс начат и не закончен: \(state); ожидалось unclosed")
        }
    } catch {
        t.check(false, "незакрытый сеанс не начался: \(error)")
    }

    let bad = copySession(sample, to: root.appendingPathComponent("bad"))
    write("{", to: bad.appendingPathComponent("meta.json"))
    var isUnreadable = false
    if case .unreadableMeta = Transfer.inspectFolder(bad, inFlight: []) { isUnreadable = true }
    t.check(isUnreadable, "meta.json испорчен: unreadableMeta \(isUnreadable)")

    let list = root.appendingPathComponent("list", isDirectory: true)
    for name in ["2026-11-22_18-05-31_ab12cd", "2026-11-20_07-00-00_ffffff", "2026-11-21_23-59-59_000000"] {
        makeFolder(list.appendingPathComponent(name, isDirectory: true))
    }
    write("x", to: list.appendingPathComponent("2026-11-19_note.txt"))
    let names = Recording.sessionFolderNames(in: list)
    t.check(names == ["2026-11-20_07-00-00_ffffff", "2026-11-21_23-59-59_000000", "2026-11-22_18-05-31_ab12cd"],
            "три папки и файл в корне: \(names); ожидались три имени по возрастанию")
    t.check(Recording.sessionFolderNames(in: root.appendingPathComponent("nowhere")).isEmpty,
            "несуществующий корень: пустой список")
}

// MARK: - Проверка 7. Передача целиком без WatchConnectivity

private func transferEndToEnd(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Передача целиком: часы → телефон, порядок доставки обратный")
    // Отдельная копия «часов»: в ней появится transfer_state.json.
    let watchFolder = copySession(sample, to: root.appendingPathComponent("watch"))
    let phoneRoot = root.appendingPathComponent("phone", isDirectory: true)
    let inbox = root.appendingPathComponent("inbox", isDirectory: true)
    makeFolder(inbox)
    let folderName = watchFolder.lastPathComponent
    let phoneFolder = phoneRoot.appendingPathComponent(folderName, isDirectory: true)

    /// Одна «доставка»: метка едет через metadata, копия файла попадает во
    /// входящие телефона и переносится на место, часы помечают доставку.
    func deliver(_ name: String, to phoneRoot: URL, markOnWatch: Bool) throws {
        let tag = try Transfer.parseMetadata(Transfer.metadata(for: Transfer.FileTag(folderName: folderName, fileName: name)))
        let incoming = inbox.appendingPathComponent(UUID().uuidString)
        try fileManager.copyItem(at: watchFolder.appendingPathComponent(name), to: incoming)
        try Transfer.storeReceivedFile(at: incoming, tag: tag, sessionsRoot: phoneRoot)
        if markOnWatch {
            try Transfer.markDelivered(fileName: name, in: watchFolder)
        }
    }

    guard case .closed(let plan) = Transfer.inspectFolder(watchFolder, inFlight: []) else {
        t.check(false, "папка часов не читается как закрытый сеанс")
        return
    }
    do {
        // Обратный порядок: motion.csv первым, meta.json последним.
        for (index, name) in plan.toSend.reversed().enumerated() {
            try deliver(name, to: phoneRoot, markOnWatch: true)
            let overview = Recording.loadSessionOverview(folder: phoneFolder)
            var deliveredOnWatch = -1
            if case .closed(let now) = Transfer.inspectFolder(watchFolder, inFlight: []) {
                switch now.status {
                case .delivered: deliveredOnWatch = 5
                case .inProgress(let delivered, _, _): deliveredOnWatch = delivered
                }
            }
            if index < 4 {
                t.check(overview.state == .waitingForMeta && overview.files.count == index + 1 && deliveredOnWatch == index + 1,
                        "после \(name): на телефоне \(overview.state), файлов \(overview.files.count); на часах доставлено \(deliveredOnWatch); ожидались waitingForMeta, \(index + 1), \(index + 1)")
            } else {
                t.check(overview.state == .complete && overview.files.count == 5 && overview.sets?.count == 3,
                        "после \(name) (последний): на телефоне \(overview.state), файлов \(overview.files.count), подходов \(describe(overview.sets?.count))")
            }
        }
        let final = Transfer.inspectFolder(watchFolder, inFlight: [])
        t.check(final == .closed(Transfer.SendPlan(toSend: [], inFlight: [], unavailable: [], status: .delivered)),
                "на часах в конце: \(final); ожидалось closed со статусом delivered и пустым планом")
        let phoneFiles = ((try? fileManager.contentsOfDirectory(atPath: phoneFolder.path)) ?? []).sorted()
        t.check(phoneFiles == ["events.csv", "heart_rate.csv", "meta.json", "motion.csv", "sets.csv"]
                    && fileManager.fileExists(atPath: watchFolder.appendingPathComponent(Transfer.stateFileName).path),
                "на телефоне файлы \(phoneFiles): transfer_state.json остался только на часах")
        // Отметка о доставке сама ничего не удаляет: все пять файлов сеанса на месте.
        let watchFiles = Recording.regularFiles(in: watchFolder).keys.sorted()
        t.check(watchFiles == ["events.csv", "heart_rate.csv", "meta.json", "motion.csv", "sets.csv", "transfer_state.json"],
                "на часах после передачи: \(watchFiles)")
        // Байт в байт: содержимое на телефоне то же, что на часах.
        let same = phoneFiles.allSatisfy {
            (try? Data(contentsOf: phoneFolder.appendingPathComponent($0))) == (try? Data(contentsOf: watchFolder.appendingPathComponent($0)))
        }
        t.check(same, "содержимое пяти файлов на телефоне совпадает с часами")

        // Прямой порядок: после одного meta.json видно, чего не хватает.
        let forwardRoot = root.appendingPathComponent("phone-forward", isDirectory: true)
        try deliver("meta.json", to: forwardRoot, markOnWatch: false)
        let partial = Recording.loadSessionOverview(folder: forwardRoot.appendingPathComponent(folderName))
        t.check(partial.state == .incomplete
                    && partial.completeness?.missing == ["motion.csv", "heart_rate.csv", "sets.csv", "events.csv"],
                "прямой порядок, пришёл только meta.json: \(partial.state), не хватает \(describe(partial.completeness?.missing))")
        t.info("текст для экрана: \(partial.completeness?.summaryText ?? "")")
    } catch {
        t.check(false, "передача прервана ошибкой: \(error)")
    }
}
