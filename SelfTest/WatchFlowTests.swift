import Foundation

// Проверки хода тренировки на часах (Shared/WatchFlow): регистратор сеанса
// пишет настоящие файлы во временную папку, они читаются обратно только через
// Shared/Recording. Правильные ответы известны из построения: число повторений
// в синтетических подходах, времена нажатий, подписи, поданные замеры.

/// Вызывается из main.swift одной строкой.
func runWatchFlowTests(_ t: TestRunner) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("watchflow-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    watchFlowMainScenario(t, root: root.appendingPathComponent("main"))
    watchFlowTransitionsAndEmptySession(t, root: root.appendingPathComponent("transitions"))
    watchFlowEdgeCases(t, root: root.appendingPathComponent("edge"))
    watchFlowSnapshotAndFlush(t, root: root.appendingPathComponent("snapshot"))
    watchFlowDraftTests(t)
    watchFlowExerciseCodes(t)
    watchFlowTempoNote(t, root: root.appendingPathComponent("tempo"))
    watchFlowRest(t, root: root.appendingPathComponent("rest"))
}

// MARK: - Помощники

private let u0 = RecordingFixtures.uptime
private let d0 = RecordingFixtures.start
/// Шаг замеров синтетики, с (100 Гц).
private let sampleStep = 0.01
/// Скорость вращения у всех замеров: проверяет, что она доходит до файла.
private let testRotation = Vector3(0.1, -0.2, 0.3)

private func startInfo(sessionID: UUID = RecordingFixtures.sessionID, battery: Float = 0.85) -> WatchFlow.SessionStart {
    WatchFlow.SessionStart(sessionID: sessionID, date: d0, systemUptime: u0,
                           timeZone: RecordingFixtures.moscow, batteryLevel: battery,
                           deviceModel: "Watch5,9", osVersion: "10.6.2", appVersion: "0.1 (1)")
}

/// Подаёт замеры в регистратор подряд с шагом 0,01 с и помнит, сколько подано.
private final class MotionFeeder {
    let recorder: WatchFlow.SessionRecorder
    /// Отметка следующего замера.
    private(set) var nextTimestamp: Double
    private(set) var lastTimestamp: Double
    private(set) var firstTimestamp: Double?
    private(set) var fedCount = 0
    /// Все поданные замеры по порядку: с ними сверяются строки motion.csv.
    private(set) var fedInputs: [WatchFlow.MotionInput] = []

    init(recorder: WatchFlow.SessionRecorder, firstTimestamp: Double) {
        self.recorder = recorder
        nextTimestamp = firstTimestamp
        lastTimestamp = firstTimestamp
    }

    /// Момент нажатия кнопки: между последним поданным и следующим замером.
    var pressUptime: Double { lastTimestamp + sampleStep / 2 }

    /// Синтетический подход. Возвращает, сколько раз addMotion вернул true.
    ///
    /// - Parameter cutFromEnd: сколько секунд с конца подхода не подавать
    ///   (пользователь нажал кнопку раньше, чем закончил движение).
    func feed(_ config: SyntheticSetConfig, cutFromEnd: Double = 0, latency: Double = 0.012) -> Int {
        var config = config
        // Первый замер куска на 0,01 с позже последнего замера прошлого куска.
        config.timeOffset = nextTimestamp
        let samples = SyntheticSet(config).samples
        let cut = Int((cutFromEnd / sampleStep).rounded())
        return feed(Array(samples.dropLast(cut)), latency: latency)
    }

    /// Один замер с девятью разными значениями: по нему видно, если столбцы
    /// motion.csv перепутаны. Подаётся только вне подхода (в счётчик не идёт).
    func feedMarker(_ marker: WatchFlow.MotionInput) {
        var marker = marker
        marker.timestamp = nextTimestamp
        _ = feed([marker], latency: 0.012)
    }

    /// Покой: рука неподвижна, часы экраном вверх.
    func feedRest(seconds: Double) -> Int {
        let count = Int((seconds / sampleStep).rounded())
        let start = nextTimestamp
        let samples = (0..<count).map {
            MotionSample(time: start + Double($0) * sampleStep,
                         userAcceleration: Vector3(0, 0, 0), gravity: Vector3(0, 0, -1))
        }
        return feed(samples, latency: 0.012)
    }

    private func feed(_ samples: [MotionSample], latency: Double) -> Int {
        feed(samples.map {
            WatchFlow.MotionInput(timestamp: $0.time, userAcceleration: $0.userAcceleration,
                                  gravity: $0.gravity, rotationRate: testRotation)
        }, latency: latency)
    }

    private func feed(_ inputs: [WatchFlow.MotionInput], latency: Double) -> Int {
        var changed = 0
        for input in inputs {
            if recorder.addMotion(input, receivedAtUptime: input.timestamp + latency) {
                changed += 1
            }
            if firstTimestamp == nil { firstTimestamp = input.timestamp }
            lastTimestamp = input.timestamp
            fedCount += 1
            fedInputs.append(input)
        }
        nextTimestamp = lastTimestamp + sampleStep
        return changed
    }
}

/// Ошибка регистратора, которую бросил `body`, или nil.
private func flowError(_ body: () throws -> Void) -> WatchFlow.FlowError? {
    do {
        try body()
        return nil
    } catch let error as WatchFlow.FlowError {
        return error
    } catch {
        return nil
    }
}

private func readRows<R: Recording.Row>(_ type: R.Type, _ folder: URL, _ name: String) -> [R]? {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
    return try? Recording.parseCSV(type, from: data)
}

private func readMeta(_ folder: URL) -> Recording.Meta? {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent(Recording.FileName.meta)) else { return nil }
    return try? Recording.decodeMeta(data)
}

/// Имена и размеры файлов папки сеанса с диска.
private func fileSizes(_ folder: URL) -> [String: Int] {
    var sizes: [String: Int] = [:]
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    for name in names {
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
        sizes[name] = (attributes?[.size] as? NSNumber)?.intValue ?? -1
    }
    return sizes
}

/// Время из файла против ожидаемого. Допуск: половина шага записи времени
/// (6 знаков после точки). Печатает с 6 знаками: `fmt` с 4 значащими цифрами
/// не различил бы 20.055 и 20.06.
private func checkTime(_ t: TestRunner, _ actual: Double, _ expected: Double, _ description: String) {
    t.check(abs(actual - expected) <= 0.5e-6,
            "\(description): получено \(String(format: "%.6f", actual)), ожидалось \(String(format: "%.6f", expected)) ± 0.5e-6")
}

/// Сколько строк файла уже лежит на диске (сеанс ещё не закрыт). Буфер
/// сбрасывается целыми строками, поэтому недописанной строки в файле нет.
private func rowsOnDisk<R: Recording.Row>(_ type: R.Type, _ folder: URL?, _ name: String) -> Int {
    guard let folder, let rows = readRows(type, folder, name) else { return -1 }
    return rows.count
}

/// Девять чисел замера или строки motion.csv в порядке столбцов файла.
private func nineValues(_ input: WatchFlow.MotionInput) -> [Double] {
    [input.userAcceleration.x, input.userAcceleration.y, input.userAcceleration.z,
     input.gravity.x, input.gravity.y, input.gravity.z,
     input.rotationRate.x, input.rotationRate.y, input.rotationRate.z]
}

private func nineValues(_ row: Recording.MotionRow) -> [Double] {
    [row.uaX, row.uaY, row.uaZ, row.gX, row.gY, row.gZ, row.rrX, row.rrY, row.rrZ].map { $0 ?? .nan }
}

private let motionColumnNames = ["ua_x", "ua_y", "ua_z", "g_x", "g_y", "g_z", "rr_x", "rr_y", "rr_z"]

/// Пересчёт подхода с диска: строки motion.csv между нажатиями «начать» и
/// «конец» снова проходят через счётчик повторений.
private func recount(_ motion: [Recording.MotionRow], from tStart: Double, to tEnd: Double, exercise: Exercise) -> Int {
    let samples = motion.filter { $0.t >= tStart && $0.t <= tEnd }.map {
        MotionSample(time: $0.t,
                     userAcceleration: Vector3($0.uaX ?? .nan, $0.uaY ?? .nan, $0.uaZ ?? .nan),
                     gravity: Vector3($0.gX ?? .nan, $0.gY ?? .nan, $0.gZ ?? .nan))
    }
    return RepCounter.analyze(samples, exercise: exercise).count
}

private func describe(_ exercise: TrainingExercise?) -> String { exercise?.code ?? "nil" }

private func describe(_ value: Any?) -> String {
    value.map { "\($0)" } ?? "nil"
}

// MARK: - Проверка 1. Главный сценарий

private func watchFlowMainScenario(_ t: TestRunner, root: URL) {
    t.section("Ход тренировки: полный сеанс из пяти подходов")

    // Куски движения. Фазы по 1,5 с, кроме последнего опускания подхода Б.
    let setA = SyntheticSetConfig(exercise: .squat, reps: 5, eccentric: 1.5, concentric: 1.5)
    let stray = SyntheticSetConfig(exercise: .squat, reps: 4, eccentric: 1.5, concentric: 1.5)
    // Последнее опускание становой медленное (4 с). По верхней точке это те же
    // 3 повторения, а по нижней (как у приседа) последний горб у пола одинарный
    // и слабый: 2π·0,55 / (4² · 9,80665) = 0,022 g, ниже порога счётчика 0,03 g.
    // Поэтому счёт «как присед» теряет повторение, и неверное упражнение видно.
    let setB = SyntheticSetConfig(exercise: .deadlift, eccentric: [1.5, 1.5, 4.0], concentric: [1.5, 1.5, 1.5],
                                  pauseAtFar: [0, 0, 0], pauseAtStart: [0, 0, 0])
    let setC = SyntheticSetConfig(exercise: .squat, reps: 5, eccentric: 1.5, concentric: 1.5)
    /// Сколько секунд обрезано с конца подхода, оборванного кнопкой.
    let cutSeconds = 3.0
    // Замер-метка: девять разных чисел, все на сетке записи (4 знака).
    let marker = WatchFlow.MotionInput(timestamp: 0, userAcceleration: Vector3(0.011, -0.022, 0.033),
                                       gravity: Vector3(0.44, -0.55, 0.66), rotationRate: Vector3(1.7, -2.8, 3.9))

    // Исходные данные должны быть «острыми»: иначе проверки ниже ничего не ловят.
    let countA = RepCounter.analyze(SyntheticSet(setA).samples, exercise: .squat).count
    let countB = RepCounter.analyze(SyntheticSet(setB).samples, exercise: .deadlift).count
    let countBWrong = RepCounter.analyze(SyntheticSet(setB).samples, exercise: .squat).count
    t.check(countA == 5, "данные: подход А как присед даёт \(countA) повторений, по построению 5")
    t.check(countB == 3, "данные: подход Б как становая даёт \(countB) повторений, по построению 3")
    t.check(countBWrong != 3, "данные: подход Б, посчитанный как присед, даёт \(countBWrong), а не 3 (ловит неверное упражнение)")
    // Подход А без последних 3 с: пользователь нажал кнопку через 0,5 с после
    // начала последнего подъёма (после него шли бы ещё 1 с подъёма и 2 с покоя).
    // Нижняя точка пятого повторения уже пройдена, но её горб ещё не закрыт:
    // до finish() счётчик показывает 4, после 5.
    var cutCounter = RepCounter(exercise: .squat)
    for sample in SyntheticSet(setA).samples.dropLast(Int((cutSeconds / sampleStep).rounded())) {
        _ = cutCounter.process(sample)
    }
    let cutLive = cutCounter.count
    _ = cutCounter.finish()
    t.check(cutLive == 4 && cutCounter.count == 5,
            "данные: подход А без последних \(fmt(cutSeconds)) с даёт \(cutLive) до finish() счётчика и \(cutCounter.count) после; ожидалось 4 и 5")

    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
    // Первый замер снят чуть позже якоря.
    let feeder = MotionFeeder(recorder: recorder, firstTimestamp: u0 + 0.05)
    /// Времена нажатий «начать» и «конец» по подходам: из них ожидания для sets.csv.
    var presses: [(start: Double, end: Double)] = []

    do {
        // 1. Начало и покой между подходами.
        try recorder.start(startInfo())
        t.check(recorder.phase == .betweenSets, "после start состояние \(recorder.phase), ожидалось betweenSets")
        recorder.logAppState(.active, uptime: u0 + 0.01)
        recorder.logWorkoutState("running", uptime: u0 + 0.02)
        recorder.addHeartRate(bpm: 95, date: d0)
        feeder.feedMarker(marker)
        let restChanges = feeder.feedRest(seconds: 1)
        t.check(restChanges == 0 && recorder.snapshot.repCount == 0,
                "покой до первого подхода: счёт менялся \(restChanges) раз, repCount \(recorder.snapshot.repCount), ожидалось 0 и 0")

        // 2. Подход 1: присед, 5 повторений.
        var start = feeder.pressUptime
        try recorder.beginSet(exercise: .squat, uptime: start)
        let changesA = feeder.feed(setA)
        let liveA = recorder.snapshot.repCount
        // Сброс на диск без finish: после падения приложения остаётся только
        // то, что уже сброшено. Движение сбрасывается раз в 100 строк и в
        // конце подхода.
        let folderNow = recorder.folderURL
        let motionBeforeEnd = rowsOnDisk(Recording.MotionRow.self, folderNow, Recording.FileName.motion)
        // Нижняя граница: в буфере не больше 99 строк. Верхняя строгая: иначе
        // проверка «после endSet на диске всё» ничего бы не ловила.
        t.check(motionBeforeEnd >= feeder.fedCount - 99 && motionBeforeEnd < feeder.fedCount,
                "посреди подхода 1 на диске \(motionBeforeEnd) строк motion.csv из \(feeder.fedCount) поданных; ожидалось отставание от 1 до 99 строк")
        var end = feeder.pressUptime
        var draft = try recorder.endSet(uptime: end)
        presses.append((start, end))
        let motionAfterEnd = rowsOnDisk(Recording.MotionRow.self, folderNow, Recording.FileName.motion)
        t.check(motionAfterEnd == feeder.fedCount,
                "сразу после endSet подхода 1 на диске \(motionAfterEnd) строк motion.csv, подано \(feeder.fedCount) (сброс в конце подхода)")
        t.check(liveA == 5, "подход 1: на экране в конце подхода \(liveA) повторений, ожидалось 5")
        // Последний горб может закрыться только в endSet, тогда изменений 4.
        t.check(changesA == 5 || changesA == 4, "подход 1: addMotion сообщил об изменении счёта \(changesA) раз, ожидалось 5 или 4")
        t.check(draft.countedReps == 5 && draft.reps == 5 && draft.weightStep == 8 && draft.exercise == .squat && draft.setNumber == 1,
                "подход 1, черновик: насчитано \(describe(draft.countedReps)), повторений \(draft.reps), шаг веса \(draft.weightStep), \(draft.exercise.code), номер \(draft.setNumber); ожидалось 5, 5, 8 (гриф 20 кг), squat, 1")
        t.check(recorder.snapshot.repCount == 0 && recorder.snapshot.currentExercise == .squat,
                "подпись подхода 1: repCount \(recorder.snapshot.repCount), упражнение \(describe(recorder.snapshot.currentExercise)); ожидалось 0 и squat")
        draft.weightStep = 40
        try recorder.saveSet(draft.label(rir: .oneOrTwo), uptime: feeder.pressUptime)
        // Подходы, журнал и пульс сбрасываются после каждой строки.
        let setsNow = folderNow.flatMap { readRows(Recording.SetRow.self, $0, Recording.FileName.sets) } ?? []
        let eventsNow = folderNow.flatMap { readRows(Recording.EventRow.self, $0, Recording.FileName.events) } ?? []
        let heartNow = rowsOnDisk(Recording.HeartRateRow.self, folderNow, Recording.FileName.heartRate)
        t.check(setsNow.count == 1 && setsNow.first?.setNumber == 1 && setsNow.first?.repsActual == 5,
                "после saveSet подхода 1, без finish: на диске \(setsNow.count) строк sets.csv, ожидалась 1 (подход 1, 5 повторений)")
        t.check(eventsNow.map { "\($0.event) \($0.detail)" }
                    == ["session_start ", "app_state active", "workout_state running", "set_start 1", "set_end 1"],
                "после saveSet подхода 1, без finish: в events.csv на диске \(eventsNow.map { "\($0.event) \($0.detail)" }); ожидалось 5 событий до set_end 1")
        t.check(heartNow == 1, "после saveSet подхода 1, без finish: на диске \(heartNow) строк heart_rate.csv, ожидалась 1")
        recorder.logError("проверка, запятая", uptime: feeder.pressUptime)
        recorder.addHeartRate(bpm: 96, date: d0.addingTimeInterval(5))
        recorder.addHeartRate(bpm: 97, date: d0.addingTimeInterval(10))

        // 3. Ложное движение между подходами: в счётчик попасть не должно.
        let strayChanges = feeder.feed(stray)
        t.check(strayChanges == 0 && recorder.snapshot.repCount == 0,
                "движение между подходами (4 приседа): счёт менялся \(strayChanges) раз, repCount \(recorder.snapshot.repCount), ожидалось 0 и 0")
        // Между подходами движение сбрасывается только по счётчику строк:
        // после 16 с движения в буфере должно быть меньше 100 строк (секунда).
        let motionInRest = rowsOnDisk(Recording.MotionRow.self, folderNow, Recording.FileName.motion)
        t.check(motionInRest >= feeder.fedCount - 99 && motionInRest <= feeder.fedCount,
                "между подходами на диске \(motionInRest) строк motion.csv из \(feeder.fedCount) поданных; ожидалось отставание не больше 99 строк")
        t.check(recorder.snapshot.lastExercise == .squat && recorder.snapshot.savedSetCount == 1,
                "между подходами: прошлое упражнение \(describe(recorder.snapshot.lastExercise)), сохранено \(recorder.snapshot.savedSetCount); ожидалось squat и 1")

        // 4. Подход 2: становая, 3 повторения, пользователь правит число на 4.
        start = feeder.pressUptime
        try recorder.beginSet(exercise: .deadlift, uptime: start)
        _ = feeder.feed(setB)
        end = feeder.pressUptime
        draft = try recorder.endSet(uptime: end)
        presses.append((start, end))
        // Не 7 и не 12: счётчик новый, прошлый подход и ложное движение в него не попали.
        t.check(draft.countedReps == 3, "подход 2 (становая): насчитано \(describe(draft.countedReps)), по построению 3")
        t.check(draft.weightStep == 8, "подход 2: шаг веса по умолчанию \(draft.weightStep), ожидалось 8 (становой ещё не было)")
        var labelingChanges = feeder.feedRest(seconds: 1)
        labelingChanges += feeder.feed(stray)
        t.check(labelingChanges == 0 && recorder.snapshot.repCount == 0,
                "движение во время подписи: счёт менялся \(labelingChanges) раз, repCount \(recorder.snapshot.repCount), ожидалось 0 и 0")
        // Повтор уже принятого замера пульса (делегат HealthKit так бывает делает).
        recorder.addHeartRate(bpm: 97, date: d0.addingTimeInterval(10))
        draft.weightStep = 48
        draft.reps = 4
        try recorder.saveSet(draft.label(rir: .zero), uptime: feeder.pressUptime)
        recorder.addHeartRate(bpm: 98, date: d0.addingTimeInterval(15))

        // 5. Подход 3: считали как присед, в подписи сменили на становую.
        start = feeder.pressUptime
        try recorder.beginSet(exercise: .squat, uptime: start)
        _ = feeder.feed(setC)
        end = feeder.pressUptime
        draft = try recorder.endSet(uptime: end)
        presses.append((start, end))
        t.check(draft.weightStep == 40, "подход 3 (присед): шаг веса по умолчанию \(draft.weightStep), ожидалось 40 (прошлый вес приседа 100 кг)")
        draft.changeExercise(to: .deadlift)
        t.check(draft.weightStep == 48 && draft.reps == 5,
                "подход 3 после смены на становую: шаг веса \(draft.weightStep), повторений \(draft.reps); ожидалось 48 и 5")
        // Новый вес: он должен запомниться за становой, а не за приседом.
        draft.weightStep = 50
        try recorder.saveSet(draft.label(rir: .threeOrMore), uptime: feeder.pressUptime)
        t.check(recorder.snapshot.lastExercise == .deadlift,
                "после подхода 3: прошлое упражнение \(describe(recorder.snapshot.lastExercise)), ожидалось deadlift (сохранённое, а не то, с которым считали)")
        recorder.addHeartRate(bpm: 99, date: d0.addingTimeInterval(20))
        recorder.addHeartRate(bpm: .nan, date: d0.addingTimeInterval(30))

        // 6. Подход 4: начат случайно, отменён.
        start = feeder.pressUptime
        try recorder.beginSet(exercise: .squat, uptime: start)
        _ = feeder.feedRest(seconds: 1)
        end = feeder.pressUptime
        draft = try recorder.endSet(uptime: end)
        presses.append((start, end))
        t.check(draft.weightStep == 40, "подход 4 (присед): шаг веса по умолчанию \(draft.weightStep), ожидалось 40 (вес приседа сменой упражнения в подходе 3 не тронут)")
        draft.changeExercise(to: .deadlift)
        t.check(draft.weightStep == 50, "подход 4 после смены на становую: шаг веса \(draft.weightStep), ожидалось 50 (вес подхода 3)")
        try recorder.discardSet(uptime: feeder.pressUptime)
        t.check(recorder.phase == .betweenSets && recorder.snapshot.savedSetCount == 3,
                "после отмены подхода 4: состояние \(recorder.phase), сохранено \(recorder.snapshot.savedSetCount); ожидалось betweenSets и 3")

        // 7. Подход 5: тренировку завершили посреди подхода, во время
        // последнего подъёма. Последний горб закрывает только finish() счётчика.
        start = feeder.pressUptime
        try recorder.beginSet(exercise: .squat, uptime: start)
        _ = feeder.feed(setA, cutFromEnd: cutSeconds)
        let liveCut = recorder.snapshot.repCount
        t.check(liveCut == 4, "подход 5 (оборван на последнем подъёме): на экране \(liveCut) повторений, ожидалось 4")
        end = feeder.pressUptime
        presses.append((start, end))
    } catch {
        t.check(false, "сценарий прерван ошибкой: \(error)")
        return
    }

    let endUptime = presses[4].end
    let endDate = d0.addingTimeInterval(endUptime - u0)
    let summary: WatchFlow.SessionSummary
    do {
        summary = try recorder.finish(date: endDate, uptime: endUptime, batteryLevel: -1)
    } catch {
        t.check(false, "finish бросил ошибку: \(error)")
        return
    }
    t.check(recorder.phase == .finished, "после finish состояние \(recorder.phase), ожидалось finished")
    let folder = summary.folderURL
    t.info("подано замеров: \(feeder.fedCount), папка сеанса: \(summary.folderName)")

    // Файлы на диске.
    let sizes = fileSizes(folder)
    t.check(Set(sizes.keys) == ["motion.csv", "heart_rate.csv", "sets.csv", "events.csv", "meta.json"],
            "в папке сеанса файлы \(sizes.keys.sorted()), ожидалось ровно 5")
    guard let meta = readMeta(folder),
          let motion = readRows(Recording.MotionRow.self, folder, Recording.FileName.motion),
          let heart = readRows(Recording.HeartRateRow.self, folder, Recording.FileName.heartRate),
          let sets = readRows(Recording.SetRow.self, folder, Recording.FileName.sets),
          let events = readRows(Recording.EventRow.self, folder, Recording.FileName.events) else {
        t.check(false, "файлы сеанса не читаются обратно через Shared/Recording")
        return
    }
    let report = Recording.checkCompleteness(meta: meta, receivedFiles: sizes)
    t.check(report.isComplete, "проверка полноты по meta.json: \(report.summaryText)")
    let readCounts = ["motion.csv": motion.count, "heart_rate.csv": heart.count,
                      "sets.csv": sets.count, "events.csv": events.count]
    t.check(meta.files.map(\.name) == ["motion.csv", "heart_rate.csv", "sets.csv", "events.csv"]
                && meta.files.allSatisfy { readCounts[$0.name] == $0.rows },
            "meta.files: \(meta.files.map { "\($0.name) \($0.rows)" }), прочитано строк \(readCounts.sorted { $0.key < $1.key })")

    // motion.csv: всё движение сеанса, а не только подходы.
    t.check(motion.count == feeder.fedCount, "motion.csv: \(motion.count) строк, подано замеров \(feeder.fedCount)")
    if let first = motion.first, let firstTimestamp = feeder.firstTimestamp {
        // Допуск: половина шага записи времени (6 знаков после точки).
        checkTime(t, first.t, firstTimestamp - u0, "motion.csv: время первого замера")
    }
    if motion.count == feeder.fedInputs.count {
        // Допуск: половина шага записи движения (4 знака после точки) плюс
        // 1e-12 на то, что десятичная запись читается обратно в Double неточно.
        let tolerance = 0.5e-4 + 1e-12
        // Замер-метка (первая строка): девять разных чисел, по столбцам.
        for (index, name) in motionColumnNames.enumerated() {
            t.checkClose(nineValues(motion[0])[index], nineValues(marker)[index], tolerance: tolerance,
                         "motion.csv, замер-метка: \(name)")
        }
        // Замер внутри подхода 1 с наибольшим ускорением (в покое ускорение
        // нулевое и ничего бы не показало): все девять полей против поданного.
        let inSetOne = feeder.fedInputs.indices.filter {
            let time = feeder.fedInputs[$0].timestamp
            return time > presses[0].start && time < presses[0].end
        }
        func accelerationSize(_ index: Int) -> Double {
            let a = feeder.fedInputs[index].userAcceleration
            return abs(a.x) + abs(a.y) + abs(a.z)
        }
        if let peak = inSetOne.max(by: { accelerationSize($0) < accelerationSize($1) }) {
            for (index, name) in motionColumnNames.enumerated() {
                t.checkClose(nineValues(motion[peak])[index], nineValues(feeder.fedInputs[peak])[index],
                             tolerance: tolerance, "motion.csv, строка \(peak + 1) (подход 1, наибольшее ускорение): \(name)")
            }
        } else {
            t.check(false, "motion.csv: в подходе 1 нет замеров")
        }
        // Все строки против поданных замеров.
        var worst = 0.0
        var allFinite = true
        for (row, input) in zip(motion, feeder.fedInputs) {
            for (got, want) in zip(nineValues(row), nineValues(input)) {
                if got.isFinite { worst = max(worst, abs(got - want)) } else { allFinite = false }
            }
        }
        t.check(allFinite && worst <= tolerance,
                "motion.csv: наибольшее расхождение с поданными замерами по всем \(motion.count) строкам и 9 столбцам \(String(format: "%.2e", worst)), допуск 0.5e-4")
    }
    // С диска обратно в счётчик: то, что записано, можно пересчитать на Mac.
    if sets.count == 4 {
        let recountA = recount(motion, from: sets[0].tStart, to: sets[0].tEnd, exercise: .squat)
        let recountB = recount(motion, from: sets[1].tStart, to: sets[1].tEnd, exercise: .deadlift)
        let recountCut = recount(motion, from: sets[3].tStart, to: sets[3].tEnd, exercise: .squat)
        t.check(recountA == 5, "пересчёт подхода 1 по строкам motion.csv между t_start и t_end: \(recountA) повторений, ожидалось 5")
        t.check(recountB == 3, "пересчёт подхода 2 по строкам motion.csv: \(recountB) повторений, ожидалось 3")
        t.check(recountCut == 5, "пересчёт подхода 5 (оборван кнопкой) по строкам motion.csv: \(recountCut) повторений, ожидалось 5")
    }

    // sets.csv: 4 строки, номера 1, 2, 3, 5 (4-й отменён).
    typealias Expected = (number: Int, exercise: String, weight: Double?, counted: Int?, actual: Int?,
                          rir: Recording.RepsInReserve?, press: Int)
    let expectedSets: [Expected] = [
        (1, "squat", 100, 5, 5, .oneOrTwo, 0),
        (2, "deadlift", 120, 3, 4, .zero, 1),
        (3, "deadlift", 125, nil, 5, .threeOrMore, 2),
        // Не 4 (счёт на экране в момент нажатия) и не 0: последний горб
        // закрыт при завершении, насчитанное записано.
        (5, "squat", nil, 5, nil, nil, 4),
    ]
    t.check(sets.map(\.setNumber) == [1, 2, 3, 5], "sets.csv: номера подходов \(sets.map(\.setNumber)), ожидалось [1, 2, 3, 5]")
    for (row, expected) in zip(sets, expectedSets) {
        let same = row.setNumber == expected.number && row.exercise == expected.exercise
            && row.weightKg == expected.weight && row.repsCounted == expected.counted
            && row.repsActual == expected.actual && row.rir == expected.rir
        t.check(same, "sets.csv, подход \(expected.number): \(row.exercise), вес \(describe(row.weightKg)), насчитано \(describe(row.repsCounted)), фактически \(describe(row.repsActual)), запас \(describe(row.rir?.rawValue)); ожидалось \(expected.exercise), \(describe(expected.weight)), \(describe(expected.counted)), \(describe(expected.actual)), \(describe(expected.rir?.rawValue))")
        checkTime(t, row.tStart, presses[expected.press].start - u0, "sets.csv, подход \(expected.number): t_start")
        checkTime(t, row.tEnd, presses[expected.press].end - u0, "sets.csv, подход \(expected.number): t_end")
    }

    // events.csv: порядок и содержание.
    let expectedEvents: [(String, String)] = [
        ("session_start", ""), ("app_state", "active"), ("workout_state", "running"),
        ("set_start", "1"), ("set_end", "1"), ("error", "проверка, запятая"),
        ("set_start", "2"), ("set_end", "2"),
        ("set_start", "3"), ("set_end", "3"),
        ("set_exercise_changed", "set=3;counted_as=squat;counted=5;saved_as=deadlift"),
        ("set_start", "4"), ("set_end", "4"), ("set_discarded", "4"),
        ("set_start", "5"), ("set_end", "5"), ("session_end", ""),
    ]
    let gotEvents = events.map { "\($0.event) \($0.detail)" }
    let wantEvents = expectedEvents.map { "\($0.0) \($0.1)" }
    t.check(gotEvents == wantEvents, "events.csv: \(events.count) событий в ожидаемом порядке (ожидалось \(wantEvents.count))")
    if gotEvents != wantEvents {
        t.info("получено: \(gotEvents)")
    }
    let eventTimes = events.map(\.t)
    t.check(zip(eventTimes, eventTimes.dropFirst()).allSatisfy { $0 <= $1 }, "events.csv: время не убывает")
    if let last = events.last {
        checkTime(t, last.t, endUptime - u0, "events.csv: время session_end")
    }

    // heart_rate.csv: 5 замеров, повтор не записан, NaN посчитан писателем.
    t.check(heart.map(\.bpm) == [95, 96, 97, 98, 99] && heart.map(\.t) == [0, 5, 10, 15, 20],
            "heart_rate.csv: пульс \(heart.map(\.bpm)) в моменты \(heart.map(\.t)); ожидалось 95...99 через 5 с")
    let heartInfo = meta.files.first { $0.name == Recording.FileName.heartRate }
    t.check(heartInfo?.skippedRows == 1, "heart_rate.csv: skipped_rows \(describe(heartInfo?.skippedRows)), ожидалось 1 (пульс NaN)")

    // meta.json.
    t.check(meta.batteryStart == 0.85 && meta.batteryEnd == nil,
            "meta.json: заряд в начале \(describe(meta.batteryStart)), в конце \(describe(meta.batteryEnd)); ожидалось 0.85 и nil (-1 это «неизвестно»)")
    t.check(meta.motionRate?.sampleCount == feeder.fedCount && meta.motionRate?.gapCount == 0,
            "meta.json: в оценке частоты \(describe(meta.motionRate?.sampleCount)) замеров и \(describe(meta.motionRate?.gapCount)) разрывов; ожидалось \(feeder.fedCount) и 0")
    // Замеры построены с шагом 0,01 с; допуски покрывают округление Double
    // у отметок порядка 4·10^4 с (шаг Double там около 7·10^-12 с).
    t.checkClose(meta.motionRate?.medianIntervalS ?? .nan, 0.01, tolerance: 1e-9, "meta.json: медиана интервала")
    t.checkClose(meta.motionRate?.meanRateHz ?? .nan, 100, tolerance: 1e-6, "meta.json: средняя частота, Гц")
    t.checkClose(meta.firstMotionLatencyS ?? .nan, 0.012, tolerance: 1e-9, "meta.json: задержка первого замера")
    t.check(meta.requestedMotionHz == 100, "meta.json: запрошенная частота \(meta.requestedMotionHz), ожидалось 100")
    let expectedFolder = Recording.sessionFolderName(start: d0, sessionID: RecordingFixtures.sessionID,
                                                     timeZone: RecordingFixtures.moscow)
    t.check(meta.folderName == expectedFolder && folder.lastPathComponent == expectedFolder,
            "имя папки \(meta.folderName), на диске \(folder.lastPathComponent), ожидалось \(expectedFolder)")
    t.check(meta.startAnchor == Recording.ClockAnchor(date: d0, systemUptime: u0)
                && meta.endAnchor == Recording.ClockAnchor(date: endDate, systemUptime: endUptime),
            "meta.json: якоря начала и конца равны переданным в start и finish")
    t.check(meta.deviceModel == "Watch5,9" && meta.osVersion == "10.6.2" && meta.appVersion == "0.1 (1)"
                && meta.sessionID == RecordingFixtures.sessionID && meta.timeZoneIdentifier == "Europe/Moscow",
            "meta.json: модель, версии, идентификатор сеанса и пояс как переданы в start")

    // Итог для экрана.
    let csvBytes = sizes.filter { $0.key != Recording.FileName.meta }.values.reduce(0, +)
    t.check(summary.setCount == 4, "итог: подходов \(summary.setCount), ожидалось 4")
    t.check(summary.totalBytes == csvBytes, "итог: размер \(summary.totalBytes) байт, сумма четырёх CSV на диске \(csvBytes)")
    t.checkClose(summary.durationS, endUptime - u0, tolerance: 1e-9, "итог: длительность, с")
    t.check(summary.writeFailure == nil, "итог: ошибок записи нет (\(describe(summary.writeFailure)))")
}

// MARK: - Проверки 2 и 3. Запрещённые переходы и пустой сеанс

private enum FlowAction: String, CaseIterable {
    case start, beginSet, endSet, saveSet, discardSet, finish
}

private func perform(_ action: FlowAction, on recorder: WatchFlow.SessionRecorder, sessionID: UUID) throws {
    let uptime = u0 + 50
    switch action {
    case .start: try recorder.start(startInfo(sessionID: sessionID))
    case .beginSet: try recorder.beginSet(exercise: .squat, uptime: uptime)
    case .endSet: _ = try recorder.endSet(uptime: uptime)
    case .saveSet:
        try recorder.saveSet(WatchFlow.SetLabel(exercise: .squat, weightStep: 8, reps: 5, rir: .zero), uptime: uptime)
    case .discardSet: try recorder.discardSet(uptime: uptime)
    case .finish: _ = try recorder.finish(date: d0.addingTimeInterval(50), uptime: uptime, batteryLevel: 0.5)
    }
}

/// Вызывает все действия, запрещённые в текущем состоянии регистратора.
private func checkRejected(_ t: TestRunner, _ recorder: WatchFlow.SessionRecorder,
                           allowed: Set<FlowAction>, sessionID: UUID) {
    let phase = recorder.phase
    for action in FlowAction.allCases where !allowed.contains(action) {
        let error = flowError { try perform(action, on: recorder, sessionID: sessionID) }
        let expected = WatchFlow.FlowError.invalidTransition(action: action.rawValue, phase: phase)
        t.check(error == expected && recorder.phase == phase,
                "\(action.rawValue) в состоянии \(phase.rawValue): получено \(describe(error)), состояние \(recorder.phase.rawValue); ожидался отказ без смены состояния")
    }
}

private func watchFlowTransitionsAndEmptySession(_ t: TestRunner, root: URL) {
    t.section("Ход тренировки: запрещённые переходы и пустой сеанс")
    // У каждого регистратора свой идентификатор сеанса, значит и своя папка
    // (в имя папки идут первые 6 символов идентификатора).
    let ids = (1...3).map { UUID(uuidString: "\($0)0000000-0000-4000-8000-000000000000")! }

    do {
        // Пустой сеанс: start и сразу finish, между ними только отвергнутые вызовы.
        let empty = WatchFlow.SessionRecorder(sessionsRoot: root)
        checkRejected(t, empty, allowed: [.start], sessionID: ids[0])
        try empty.start(startInfo(sessionID: ids[0]))
        checkRejected(t, empty, allowed: [.beginSet, .finish], sessionID: ids[0])
        let summary = try empty.finish(date: d0.addingTimeInterval(2), uptime: u0 + 2, batteryLevel: 0.84)
        checkRejected(t, empty, allowed: [], sessionID: ids[0])

        let folder = summary.folderURL
        let sizes = fileSizes(folder)
        if let meta = readMeta(folder),
           let motion = readRows(Recording.MotionRow.self, folder, Recording.FileName.motion),
           let heart = readRows(Recording.HeartRateRow.self, folder, Recording.FileName.heartRate),
           let sets = readRows(Recording.SetRow.self, folder, Recording.FileName.sets),
           let events = readRows(Recording.EventRow.self, folder, Recording.FileName.events) {
            t.check(motion.isEmpty && heart.isEmpty && sets.isEmpty,
                    "пустой сеанс: строк в motion \(motion.count), heart_rate \(heart.count), sets \(sets.count); ожидалось 0, 0, 0")
            // Ровно две строки: отвергнутые вызовы в журнал ничего не написали.
            t.check(events.map(\.event) == ["session_start", "session_end"],
                    "пустой сеанс: события \(events.map(\.event)), ожидалось [session_start, session_end]")
            t.check(meta.motionRate?.sampleCount == 0 && meta.motionRate?.meanRateHz == nil && meta.firstMotionLatencyS == nil,
                    "пустой сеанс: замеров \(describe(meta.motionRate?.sampleCount)), частота \(describe(meta.motionRate?.meanRateHz)), задержка \(describe(meta.firstMotionLatencyS)); ожидалось 0, nil, nil")
            t.check(summary.setCount == 0 && summary.meanMotionRateHz == nil,
                    "пустой сеанс, итог: подходов \(summary.setCount), частота \(describe(summary.meanMotionRateHz)); ожидалось 0 и nil")
            let report = Recording.checkCompleteness(meta: meta, receivedFiles: sizes)
            t.check(report.isComplete && sizes.count == 5, "пустой сеанс: файлов \(sizes.count), полнота: \(report.summaryText)")
        } else {
            t.check(false, "пустой сеанс: файлы не читаются обратно")
        }

        // Состояния inSet и labeling.
        let inSet = WatchFlow.SessionRecorder(sessionsRoot: root)
        try inSet.start(startInfo(sessionID: ids[1]))
        try inSet.beginSet(exercise: .squat, uptime: u0 + 1)
        checkRejected(t, inSet, allowed: [.endSet, .finish], sessionID: ids[1])
        _ = try inSet.finish(date: d0.addingTimeInterval(3), uptime: u0 + 3, batteryLevel: 0.5)

        // Подход для проверки ниже: присед, 5 повторений (как подход А главного сценария).
        let fiveSquats = SyntheticSetConfig(exercise: .squat, reps: 5, eccentric: 1.5, concentric: 1.5)

        let labeling = WatchFlow.SessionRecorder(sessionsRoot: root)
        try labeling.start(startInfo(sessionID: ids[2]))
        let labelingFeeder = MotionFeeder(recorder: labeling, firstTimestamp: u0 + 0.05)
        try labeling.beginSet(exercise: .squat, uptime: labelingFeeder.pressUptime)
        _ = labelingFeeder.feed(fiveSquats)
        _ = try labeling.endSet(uptime: labelingFeeder.pressUptime)
        checkRejected(t, labeling, allowed: [.saveSet, .discardSet, .finish], sessionID: ids[2])
        let labelingEnd = labelingFeeder.pressUptime
        let labelingSummary = try labeling.finish(date: d0.addingTimeInterval(labelingEnd - u0), uptime: labelingEnd,
                                                  batteryLevel: 0.5)
        // Отвергнутые вызовы не оставили следов: одна неподписанная строка и 4 события.
        let sets = readRows(Recording.SetRow.self, labelingSummary.folderURL, Recording.FileName.sets) ?? []
        let events = readRows(Recording.EventRow.self, labelingSummary.folderURL, Recording.FileName.events) ?? []
        t.check(sets.count == 1 && sets.first?.repsActual == nil && sets.first?.weightKg == nil && sets.first?.rir == nil
                    && events.map(\.event) == ["session_start", "set_start", "set_end", "session_end"],
                "finish из подписи: строк в sets \(sets.count), события \(events.map(\.event)); ожидалась одна неподписанная строка и 4 события")
        t.check(sets.first?.repsCounted == 5,
                "finish из подписи: насчитано в неподписанной строке \(describe(sets.first?.repsCounted)), ожидалось 5")
    } catch {
        t.check(false, "проверка переходов прервана ошибкой: \(error)")
    }
}

// MARK: - Проверка 4. Крайние случаи

private func watchFlowEdgeCases(_ t: TestRunner, root: URL) {
    t.section("Ход тренировки: крайние случаи")
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
    let rest = WatchFlow.MotionInput(timestamp: u0 + 0.1, userAcceleration: Vector3(0, 0, 0),
                                     gravity: Vector3(0, 0, -1), rotationRate: testRotation)

    t.check(recorder.addMotion(rest, receivedAtUptime: u0 + 0.11) == false
                && !FileManager.default.fileExists(atPath: root.path),
            "addMotion до start: возвращает false, папка записей не создана")

    do {
        try recorder.start(startInfo())
        guard let folder = recorder.folderURL else {
            t.check(false, "после start нет папки сеанса")
            return
        }

        // Папка сеанса уже есть: чужие данные не трогаем.
        let second = WatchFlow.SessionRecorder(sessionsRoot: root)
        let exists = flowError { try second.start(startInfo()) }
        t.check(exists == .sessionFolderExists(path: folder.path) && second.phase == .notStarted,
                "start при существующей папке: \(describe(exists)), состояние \(second.phase.rawValue); ожидались sessionFolderExists и notStarted")

        let badTime = flowError { try recorder.beginSet(exercise: .squat, uptime: .nan) }
        t.check(badTime == .invalidTime(action: "beginSet") && recorder.phase == .betweenSets,
                "beginSet с временем NaN: \(describe(badTime)), состояние \(recorder.phase.rawValue); ожидались invalidTime и betweenSets")

        // Замер с нечисловым временем: не пишется, но посчитан.
        recorder.addMotion(rest, receivedAtUptime: u0 + 0.11)
        var broken = rest
        broken.timestamp = .nan
        recorder.addMotion(broken, receivedAtUptime: u0 + 0.12)

        try recorder.beginSet(exercise: .squat, uptime: u0 + 1)
        _ = try recorder.endSet(uptime: u0 + 2)
        for (step, reps, what) in [(121, 5, "шаг веса 121"), (-1, 5, "шаг веса -1"), (8, 51, "51 повторение"), (8, -1, "-1 повторение")] {
            let error = flowError {
                try recorder.saveSet(WatchFlow.SetLabel(exercise: .squat, weightStep: step, reps: reps, rir: .zero), uptime: u0 + 3)
            }
            var isInvalidLabel = false
            if case .invalidLabel = error { isInvalidLabel = true }
            t.check(isInvalidLabel && recorder.phase == .labeling,
                    "saveSet, \(what): \(describe(error)), состояние \(recorder.phase.rawValue); ожидались invalidLabel и labeling")
        }
        let badSave = flowError {
            try recorder.saveSet(WatchFlow.SetLabel(exercise: .squat, weightStep: 8, reps: 5, rir: .zero), uptime: .infinity)
        }
        t.check(badSave == .invalidTime(action: "saveSet") && recorder.phase == .labeling,
                "saveSet с бесконечным временем: \(describe(badSave)), состояние \(recorder.phase.rawValue)")
        // Границы сетки допустимы: вес 0 (упражнение без веса) и 0 повторений.
        try recorder.saveSet(WatchFlow.SetLabel(exercise: .squat, weightStep: 0, reps: 0, rir: .zero), uptime: u0 + 3)

        let badFinish = flowError { _ = try recorder.finish(date: d0, uptime: .nan, batteryLevel: 0.5) }
        t.check(badFinish == .invalidTime(action: "finish") && recorder.phase == .betweenSets,
                "finish с временем NaN: \(describe(badFinish)), состояние \(recorder.phase.rawValue); ожидались invalidTime и betweenSets")

        let summary = try recorder.finish(date: d0.addingTimeInterval(4), uptime: u0 + 4, batteryLevel: .nan)
        let motionPath = folder.appendingPathComponent(Recording.FileName.motion).path
        let sizeBefore = fileSizes(folder)[Recording.FileName.motion]
        var late = rest
        late.timestamp = u0 + 5
        let lateResult = recorder.addMotion(late, receivedAtUptime: u0 + 5.01)
        recorder.addHeartRate(bpm: 100, date: d0.addingTimeInterval(5))
        recorder.logError("после конца", uptime: u0 + 5)
        recorder.flush()
        let sizeAfter = fileSizes(folder)[Recording.FileName.motion]
        t.check(lateResult == false && sizeBefore == sizeAfter && FileManager.default.fileExists(atPath: motionPath),
                "замер после finish: false, размер motion.csv \(describe(sizeBefore)) → \(describe(sizeAfter)) не изменился")

        let meta = readMeta(folder)
        let sets = readRows(Recording.SetRow.self, folder, Recording.FileName.sets) ?? []
        let events = readRows(Recording.EventRow.self, folder, Recording.FileName.events) ?? []
        let motionInfo = meta?.files.first { $0.name == Recording.FileName.motion }
        t.check(motionInfo?.rows == 1 && motionInfo?.skippedRows == 1 && meta?.motionRate?.nonFiniteCount == 1,
                "замер с временем NaN: строк \(describe(motionInfo?.rows)), skipped_rows \(describe(motionInfo?.skippedRows)), nonFiniteCount \(describe(meta?.motionRate?.nonFiniteCount)); ожидалось 1, 1, 1")
        t.check(sets.count == 1 && sets.first?.weightKg == 0 && sets.first?.repsActual == 0 && sets.first?.repsCounted == 0,
                "подход с весом 0 и 0 повторений без единого замера: строк \(sets.count), вес \(describe(sets.first?.weightKg)), фактически \(describe(sets.first?.repsActual)), насчитано \(describe(sets.first?.repsCounted))")
        t.check(events.map(\.event) == ["session_start", "set_start", "set_end", "session_end"],
                "события: \(events.map(\.event)); отвергнутые вызовы и вызовы после finish в журнал не попали")
        t.check(meta?.batteryEnd == nil && summary.setCount == 1, "заряд NaN в конце записан как nil, подходов в итоге \(summary.setCount)")
    } catch {
        t.check(false, "проверка крайних случаев прервана ошибкой: \(error)")
    }
}

// MARK: - Проверка 4а. Снимок состояния и ручной сброс буфера

// Три места регистратора, которые остальные проверки не различали (найдено
// при повторной проверке): пульс в снимке, последнее упражнение сразу после
// beginSet и публичный flush().
private func watchFlowSnapshotAndFlush(_ t: TestRunner, root: URL) {
    t.section("Ход тренировки: снимок состояния и сброс буфера по команде")
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
    do {
        try recorder.start(startInfo())
        t.check(recorder.snapshot.lastHeartRateBpm == nil && recorder.snapshot.lastExercise == nil,
                "до первого замера пульса и первого подхода в снимке пусто")

        recorder.addHeartRate(bpm: 72, date: d0.addingTimeInterval(1))
        t.check(recorder.snapshot.lastHeartRateBpm == 72,
                "пульс в снимке после замера 72: \(describe(recorder.snapshot.lastHeartRateBpm))")
        // Возраст замера проверяет экран: когда датчик молчит, новых снимков нет.
        let pulse = recorder.snapshot
        t.check(pulse.freshHeartRate(at: 1) == 72 && pulse.freshHeartRate(at: 16) == 72 && pulse.freshHeartRate(at: 16.1) == nil,
                "замер на 1-й секунде: виден до 15 с, на 15,1 с уже прочерк")
        // Нечисловой замер экрану не показывается: остаётся последний честный.
        recorder.addHeartRate(bpm: .nan, date: d0.addingTimeInterval(2))
        t.check(recorder.snapshot.lastHeartRateBpm == 72,
                "после замера NaN пульс в снимке прежний: \(describe(recorder.snapshot.lastHeartRateBpm)); ожидалось 72")
        t.check(recorder.snapshot.freshHeartRate(at: 16.5) == nil, "замер NaN старый пульс не освежает")

        // Между подходами подано 250 замеров: не кратно 100, поэтому 50 строк
        // остаются в буфере, пока их не сбросит flush().
        let feeder = MotionFeeder(recorder: recorder, firstTimestamp: u0 + 0.01)
        _ = feeder.feedRest(seconds: 2.5)
        let before = rowsOnDisk(Recording.MotionRow.self, recorder.folderURL, Recording.FileName.motion)
        recorder.flush()
        let after = rowsOnDisk(Recording.MotionRow.self, recorder.folderURL, Recording.FileName.motion)
        t.check(feeder.fedCount == 250 && before == 200 && after == 250,
                "flush() между подходами: подано \(feeder.fedCount), на диске до \(before), после \(after); ожидались 250, 200, 250")

        try recorder.beginSet(exercise: .deadlift, uptime: feeder.pressUptime)
        t.check(recorder.snapshot.lastExercise == .deadlift,
                "сразу после beginSet(становая) последнее упражнение: \(describe(recorder.snapshot.lastExercise))")
        _ = try recorder.endSet(uptime: feeder.pressUptime + 1)
        try recorder.discardSet(uptime: feeder.pressUptime + 2)
        t.check(recorder.snapshot.lastExercise == .deadlift && recorder.snapshot.savedSetCount == 0,
                "после отмены подхода последнее упражнение то же: \(describe(recorder.snapshot.lastExercise)), сохранённых подходов \(recorder.snapshot.savedSetCount)")
        _ = try recorder.finish(date: d0.addingTimeInterval(10), uptime: u0 + 10, batteryLevel: 0.5)
    } catch {
        t.check(false, "проверка снимка и сброса прервана ошибкой: \(error)")
    }
}

// MARK: - Проверка 5. Черновик подписи без регистратора

private func watchFlowDraftTests(_ t: TestRunner) {
    t.section("Ход тренировки: черновик подписи и сетка весов")
    var draft = WatchFlow.SetDraft(setNumber: 1, countedExercise: .benchPress, countedReps: 60,
                                   lastWeightSteps: [.benchPress: 24, .squat: 40])
    t.check(draft.reps == 50, "насчитано 60: в черновике \(draft.reps) повторений, ожидалось 50 (потолок колёсика)")
    t.check(draft.weightStep == 24 && draft.weightKg == 60,
            "вес по умолчанию: шаг \(draft.weightStep), \(draft.weightKg) кг; ожидалось 24 и 60 (прошлый жим лёжа)")
    draft.changeExercise(to: .squat)
    t.check(draft.weightStep == 40 && draft.exercise == .squat, "смена на присед: шаг \(draft.weightStep), ожидалось 40")
    draft.changeExercise(to: .deadlift)
    t.check(draft.weightStep == 8 && draft.weightKg == 20, "смена на становую (её не было): шаг \(draft.weightStep), ожидалось 8 (гриф 20 кг)")
    draft.weightStep = 10
    draft.changeExercise(to: .deadlift)
    t.check(draft.weightStep == 10, "повторный выбор того же упражнения: шаг \(draft.weightStep), ручная правка 10 сохранена")
    t.check(draft.reps == 50, "смена упражнения повторения не трогает: \(draft.reps)")
    let label = draft.label(rir: .oneOrTwo)
    t.check(label == WatchFlow.SetLabel(exercise: .deadlift, weightStep: 10, reps: 50, rir: .oneOrTwo),
            "подпись из черновика: \(label.exercise.code), шаг \(label.weightStep), \(label.reps) повторений, запас \(label.rir.rawValue)")
    let grid = TrainingExercise.squat.weightGrid
    t.check(grid.kg(step: 120) == 300 && grid.kg(step: 1) == 2.5
                && grid.kg(step: 0) == 0,
            "сетка весов: шаг 120 это \(grid.kg(step: 120)) кг, шаг 1 это \(grid.kg(step: 1)) кг, шаг 0 это \(grid.kg(step: 0)) кг")
    t.check(grid.kg(step: grid.startStep) == 20
                && grid.kg(step: grid.maxStep) == 300,
            "умолчание и потолок сетки: 20 и 300 кг")
}

// MARK: - Проверка 6. Коды упражнений

private func watchFlowExerciseCodes(_ t: TestRunner) {
    t.section("Ход тренировки: коды упражнений в записи")
    let codes = Exercise.allCases.map(\.rawValue)
    t.check(Recording.knownExerciseCodes == codes,
            "Recording.knownExerciseCodes \(Recording.knownExerciseCodes) совпадает с Exercise.allCases \(codes)")
}

// MARK: - Проверка 7. Итог темпа

private func watchFlowTempoNote(_ t: TestRunner, root: URL) {
    t.section("Ход тренировки: строка о темпе только после отметки запаса")

    /// Один подход в своём сеансе. `during`: появлялся ли итог до сохранения подписи.
    func run(_ name: String, _ config: SyntheticSetConfig, cutFromEnd: Double = 0,
             finishSet: (WatchFlow.SessionRecorder, WatchFlow.SetDraft, Double) throws -> Void
                = { try $0.saveSet($1.label(rir: .zero), uptime: $2) },
             then: (WatchFlow.SessionRecorder, Double) throws -> Void = { _, _ in }) -> (during: Bool, after: TempoLevel?)? {
        let recorder = WatchFlow.SessionRecorder(sessionsRoot: root.appendingPathComponent(name))
        do {
            try recorder.start(startInfo())
            let feeder = MotionFeeder(recorder: recorder, firstTimestamp: u0 + 0.05)
            _ = feeder.feedRest(seconds: 1)
            try recorder.beginSet(exercise: TrainingExercise(config.exercise), uptime: feeder.pressUptime)
            _ = feeder.feed(config, cutFromEnd: cutFromEnd)
            var during = recorder.snapshot.lastSetTempo != nil
            if cutFromEnd == 0 { _ = feeder.feedRest(seconds: 1) }
            during = during || recorder.snapshot.lastSetTempo != nil
            let draft = try recorder.endSet(uptime: feeder.pressUptime)
            during = during || recorder.snapshot.lastSetTempo != nil
            try finishSet(recorder, draft, feeder.pressUptime)
            let after = recorder.snapshot.lastSetTempo
            try then(recorder, feeder.pressUptime)
            return (during, after)
        } catch {
            t.check(false, "\(name): прервано ошибкой \(error)")
            return nil
        }
    }
    func text(_ result: (during: Bool, after: TempoLevel?)?) -> String {
        "до отметки \(result?.during == true ? "виден" : "не виден"), после: \(result?.after?.rawValue ?? "nil")"
    }

    for exercise in Exercise.allCases {
        var cleared = false
        let result = run("fatigue-\(exercise.rawValue)", fatigueSet(exercise, disturbed: false), then: { recorder, uptime in
            try recorder.beginSet(exercise: TrainingExercise(exercise), uptime: uptime)
            cleared = recorder.snapshot.lastSetTempo == nil
        })
        t.check(result?.during == false && result?.after == .strongSlowing && cleared,
                "\(exercise.displayName), подъём 1,5 → 3,6 с: \(text(result)); новый подход строку убирает: \(cleared)")
    }
    let steady = run("steady", SyntheticSetConfig(exercise: .squat, reps: 8, eccentric: 1.5, concentric: 1.5))
    t.check(steady != nil && steady?.after == nil, "ровный подход: \(text(steady))")
    let short = run("short", SyntheticSetConfig(exercise: .squat, reps: 2, eccentric: 1.5, concentric: 1.5))
    t.check(short != nil && short?.after == nil, "два повторения, опоры ещё нет: \(text(short))")

    let discarded = run("discard", fatigueSet(.squat, disturbed: false), finishSet: { recorder, _, uptime in
        try recorder.discardSet(uptime: uptime)
    })
    t.check(discarded != nil && discarded?.after == nil, "«Не сохранять»: \(text(discarded))")
    let corrected = run("corrected", fatigueSet(.squat, disturbed: false), finishSet: { recorder, draft, uptime in
        var draft = draft
        draft.reps += 1
        try recorder.saveSet(draft.label(rir: .zero), uptime: uptime)
    })
    t.check(corrected != nil && corrected?.after == nil, "повторения поправили, значит интервалы неверны: \(text(corrected))")

    // Ненадёжные отметки. Сначала доказательство, что сами данные «острые»: уровень есть,
    // и молчать заставляет только запасная или поздняя отметка.
    let fallbackSet = SyntheticSet(fatigueSet(.deadlift, disturbed: false))
    let cutTime = fallbackSet.reps[7].returnStart + 0.3
    let cut = (fallbackSet.setTimes.last ?? 0) - cutTime
    let cutRecord = TempoTracker.analyze(Array(fallbackSet.samples.dropLast(Int((cut / sampleStep).rounded()))), exercise: .deadlift)
    t.check(cutRecord.fallbackMarkCount == 1 && cutRecord.lateMarkCount == 0 && cutRecord.tempo.confirmedLevel == .strongSlowing,
            "данные: становая оборвана на последнем опускании: запасных \(cutRecord.fallbackMarkCount), поздних \(cutRecord.lateMarkCount), уровень \(cutRecord.tempo.confirmedLevel?.rawValue ?? "nil")")
    let fallback = run("fallback", fatigueSet(.deadlift, disturbed: false), cutFromEnd: cut)
    t.check(fallback != nil && fallback?.after == nil, "есть запасная отметка: \(text(fallback))")

    let lateConfig = lateMarkSet()
    let lateRecord = TempoTracker.analyze(SyntheticSet(lateConfig).samples, exercise: lateConfig.exercise)
    let lateLevel = lateRecord.tempo.confirmedLevel
    t.check(lateRecord.lateMarkCount > 0 && lateRecord.fallbackMarkCount == 0 && lateLevel != nil && lateLevel != .steady,
            "данные: медленное опускание: поздних \(lateRecord.lateMarkCount), запасных \(lateRecord.fallbackMarkCount), уровень \(lateLevel?.rawValue ?? "nil")")
    let late = run("late", lateConfig)
    t.check(late != nil && late?.after == nil, "есть поздняя отметка: \(text(late))")
}

/// Подход Т, в котором третье опускание очень медленное (4,5 с) после паузы 1 с, шум
/// 0,01 g: разгон опускания 2π·0,55 / (4,5² · 9,80665) = 0,017 g ниже порога 0,02 g, и
/// отметка подтверждается поздно (см. runSlowLoweringTests). Последние два интервала
/// те же, что в подходе Т, поэтому уровень остаётся сильным.
private func lateMarkSet() -> SyntheticSetConfig {
    var config = fatigueSet(.squat, disturbed: false)
    config.eccentric[2] = 4.5
    config.noiseSigma = 0.01
    config.pauseAtStart[1] = 1
    return config
}

// MARK: - Проверка 8. Отдых и события

private func watchFlowRest(_ t: TestRunner, root: URL) {
    t.section("Ход тренировки: отдых и события set_plan, rest_end")
    let recorder = WatchFlow.SessionRecorder(sessionsRoot: root)
    let window = WatchFlow.RestWindow.normal
    func heart(_ bpm: Double, at t: Double) { recorder.addHeartRate(bpm: bpm, date: d0.addingTimeInterval(t)) }
    do {
        t.check(!recorder.tick(uptime: u0), "до начала сеанса tick даёт false")
        try recorder.start(startInfo())
        heart(80, at: 5)
        try recorder.beginSet(exercise: .squat, uptime: u0 + 10, restWindow: window, planDetail: "set=1;kind=work")
        heart(140, at: 35)
        t.check(recorder.snapshot.rest == nil && !recorder.tick(uptime: u0 + 39), "во время подхода отдыха нет")
        let draft = try recorder.endSet(uptime: u0 + 40)
        t.check(recorder.snapshot.rest?.startedAt == 40 && recorder.snapshot.rest?.recoveryBpm == 110,
                "отсчёт от «Конец подхода»: \(describe(recorder.snapshot.rest?.startedAt)) с, порог \(describe(recorder.snapshot.rest?.recoveryBpm))")
        heart(108, at: 105)
        heart(106, at: 110)
        let tooEarly = recorder.tick(uptime: u0 + 99.9)
        // Подпись ещё открыта: отдых идёт и заканчивается независимо от неё.
        let ended = recorder.tick(uptime: u0 + 115.2)
        t.check(!tooEarly && ended && recorder.phase == .labeling && recorder.snapshot.rest?.end == .pulse,
                "отдых кончился при открытой подписи: \(describe(recorder.snapshot.rest?.end))")
        try recorder.saveSet(draft.label(rir: .oneOrTwo), uptime: u0 + 116)
        t.check(!recorder.tick(uptime: u0 + 117) && recorder.snapshot.rest?.end == .pulse, "сигнал один, состояние «закончен» остаётся")

        try recorder.beginSet(exercise: .squat, uptime: u0 + 120, restWindow: window)
        t.check(recorder.snapshot.rest == nil, "новый подход убирает прошлый отдых")
        let second = try recorder.endSet(uptime: u0 + 150)
        try recorder.saveSet(second.label(rir: .oneOrTwo), uptime: u0 + 155)
        let beforeMax = recorder.tick(uptime: u0 + 269.9)
        let atMax = recorder.tick(uptime: u0 + 270)
        t.check(!beforeMax && atMax && recorder.snapshot.rest?.end == .time, "без новых замеров пульса: по верхней границе, 120 с")

        try recorder.beginSet(exercise: .squat, uptime: u0 + 280, restWindow: window)
        _ = try recorder.endSet(uptime: u0 + 281)
        try recorder.discardSet(uptime: u0 + 282)
        t.check(recorder.snapshot.rest == nil && !recorder.tick(uptime: u0 + 900), "«Не сохранять»: отдыха нет")

        try recorder.beginSet(exercise: .squat, uptime: u0 + 900, restWindow: window)
        let fourth = try recorder.endSet(uptime: u0 + 930)
        try recorder.saveSet(fourth.label(rir: .oneOrTwo), uptime: u0 + 931)
        recorder.cancelRest()
        t.check(recorder.snapshot.rest == nil && !recorder.tick(uptime: u0 + 2000), "cancelRest: отдыха нет")

        try recorder.beginSet(exercise: .squat, uptime: u0 + 2000, restWindow: window)
        let summary = try recorder.finish(date: d0.addingTimeInterval(2030), uptime: u0 + 2030, batteryLevel: 0.5)
        t.check(recorder.snapshot.rest == nil && !recorder.tick(uptime: u0 + 3000), "завершение посреди подхода: отдыха нет")

        let folder = summary.folderURL
        let events = (readRows(Recording.EventRow.self, folder, Recording.FileName.events) ?? []).map { "\($0.event) \($0.detail)" }
        let expected = ["session_start ", "set_start 1", "set_plan set=1;kind=work", "set_end 1",
                        "rest_end set=1;reason=pulse;rest_s=75", "set_start 2", "set_end 2",
                        "rest_end set=2;reason=time;rest_s=120", "set_start 3", "set_end 3", "set_discarded 3",
                        "set_start 4", "set_end 4", "set_start 5", "set_end 5", "session_end "]
        t.check(events == expected, "events.csv: \(events)")
        let overview = Recording.loadSessionOverview(folder: folder)
        let meta = readMeta(folder)
        t.check(meta?.formatVersion == 1 && overview.sets?.count == 4,
                "формат прежний: версия \(describe(meta?.formatVersion)), сводка читает подходов \(describe(overview.sets?.count))")
    } catch {
        t.check(false, "проверка отдыха прервана ошибкой: \(error)")
    }
}
