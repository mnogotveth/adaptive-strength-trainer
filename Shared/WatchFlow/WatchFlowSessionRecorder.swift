import Foundation

extension WatchFlow {
    /// Регистратор сеанса: принимает замеры, пульс и нажатия в своих типах,
    /// ведёт состояние сеанса и счётчик повторений, пишет пять файлов сеанса
    /// через `Shared/Recording`.
    ///
    /// Потоки. Не потокобезопасный: у регистратора один владелец (на часах это
    /// последовательная очередь записи), все вызовы идут из него. Класс не
    /// Sendable, как и `Recording.CSVFileWriter`, которым он владеет.
    ///
    /// Граница подхода определяется порядком поступления: в счётчик попадают
    /// замеры, пришедшие между `beginSet` и `endSet`. Отметки времени замера и
    /// нажатия не сравниваются: не подтверждено, что `CMLogItem.timestamp` и
    /// `systemUptime` идут по одной шкале, и при разных шкалах счётчик молча
    /// показывал бы 0.
    ///
    /// Ошибка записи на диск. Писатель после ошибки использовать нельзя (см.
    /// его комментарий), поэтому файл помечается испорченным: регистратор в
    /// него больше не пишет, не закрывает его и не включает в meta.files.
    /// Остальные файлы и счётчик работают дальше, методы регистратора из-за
    /// этого не бросают. Оговорка: когда регистратор освобождается, писатель
    /// испорченного файла в своём `deinit` ещё раз пробует записать остаток
    /// буфера, так что в таком файле возможен повтор строк. Его содержимому
    /// доверять нельзя, поэтому его и нет в meta.files.
    final class SessionRecorder {
        private let sessionsRoot: URL
        private let counterParameters: RepCounterParameters

        private(set) var phase: Phase = .notStarted
        /// Папка сеанса, появляется после `start`.
        private(set) var folderURL: URL?
        /// Текст первой ошибки записи на диск.
        private(set) var writeFailure: String?

        // Сеанс.
        private var info: SessionStart?
        private var anchor = Recording.ClockAnchor(unixTimeS: 0, systemUptimeS: 0)
        private var folderName = ""
        private let motion = Channel<Recording.MotionRow>(name: Recording.FileName.motion)
        private let heartRate = Channel<Recording.HeartRateRow>(name: Recording.FileName.heartRate)
        private let sets = Channel<Recording.SetRow>(name: Recording.FileName.sets)
        private let events = Channel<Recording.EventRow>(name: Recording.FileName.events)
        private var rateEstimator = Recording.SampleRateEstimator()
        private var firstMotionLatencyS: Double?
        /// Последнее известное время сеанса: им помечается событие об ошибке
        /// записи, у которой своего времени нет (например, при сбросе буфера).
        private var lastSessionTime = 0.0

        // Текущий подход.
        private var counter: RepCounter?
        private var setNumber = 0
        private var currentExercise: TrainingExercise?
        private var setStartTime = 0.0
        private var setEndTime = 0.0
        /// nil: счётчика не было, упражнение своё.
        private var countedReps: Int?
        /// Отметки повторений для темпа; живёт рядом со счётчиком.
        private var tempo: TempoTracker?
        private var restWindow: RestWindow?
        /// Итог темпа подхода, который подписывается: на экран пойдёт после подписи.
        private var pendingTempo: TempoLevel?
        private var lastSetTempo: TempoLevel?
        private var rest = RestTimer()
        /// Рядом с таймером, а не внутри: линия на экране не должна влиять на конец отдыха.
        private var restPulse: RestPulseTrace?

        // Память сеанса.
        private var savedSetCount = 0
        private var lastExercise: TrainingExercise?
        private var lastWeightSteps: [TrainingExercise: Int] = [:]
        /// Коды своих упражнений, описание которых уже есть в журнале этого сеанса.
        private var describedCodes: Set<String> = []
        private var lastHeartRateDate: Date?
        private var lastHeartRateBpm: Double?

        /// - Parameter sessionsRoot: папка, в которой лежат папки сеансов
        ///   (на часах `Documents/Sessions`).
        init(sessionsRoot: URL, counterParameters: RepCounterParameters = .default) {
            self.sessionsRoot = sessionsRoot
            self.counterParameters = counterParameters
        }

        var snapshot: Snapshot {
            Snapshot(
                phase: phase,
                setNumber: setNumber,
                savedSetCount: savedSetCount,
                repCount: phase == .inSet ? (counter?.count ?? 0) : 0,
                currentExercise: (phase == .inSet || phase == .labeling) ? currentExercise : nil,
                lastExercise: lastExercise,
                lastHeartRateBpm: lastHeartRateBpm,
                lastHeartRateAt: lastHeartRateDate.map { anchor.sessionTime(date: $0) },
                writeFailure: writeFailure,
                lastSetTempo: lastSetTempo,
                rest: rest.state,
                restPulse: rest.state == nil ? nil : restPulse,
                setStartedAt: phase == .inSet ? setStartTime : nil
            )
        }

        // MARK: - Начало и конец сеанса

        /// Создаёт папку сеанса и четыре CSV, пишет `session_start`.
        func start(_ info: SessionStart) throws {
            guard phase == .notStarted else {
                throw FlowError.invalidTransition(action: "start", phase: phase)
            }
            guard info.systemUptime.isFinite else {
                throw FlowError.invalidTime(action: "start")
            }
            let name = Recording.sessionFolderName(start: info.date, sessionID: info.sessionID,
                                                   timeZone: info.timeZone)
            let folder = sessionsRoot.appendingPathComponent(name, isDirectory: true)
            let manager = FileManager.default
            guard !manager.fileExists(atPath: folder.path) else {
                throw FlowError.sessionFolderExists(path: folder.path)
            }
            do {
                try manager.createDirectory(at: sessionsRoot, withIntermediateDirectories: true)
                // Без промежуточных папок: если папка сеанса появилась между
                // проверкой выше и этой строкой, будет ошибка, а не чужие файлы.
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
                // Движение сбрасывается раз в 100 строк (секунда при 100 Гц),
                // остальные файлы после каждой строки: строки редкие и ценные.
                motion.writer = try Recording.CSVFileWriter(
                    url: folder.appendingPathComponent(Recording.FileName.motion), flushEveryRows: 100)
                heartRate.writer = try Recording.CSVFileWriter(
                    url: folder.appendingPathComponent(Recording.FileName.heartRate), flushEveryRows: 1)
                sets.writer = try Recording.CSVFileWriter(
                    url: folder.appendingPathComponent(Recording.FileName.sets), flushEveryRows: 1)
                events.writer = try Recording.CSVFileWriter(
                    url: folder.appendingPathComponent(Recording.FileName.events), flushEveryRows: 1)
            } catch {
                motion.writer = nil
                heartRate.writer = nil
                sets.writer = nil
                events.writer = nil
                throw FlowError.cannotCreateSessionFolder(path: folder.path)
            }
            self.info = info
            anchor = Recording.ClockAnchor(date: info.date, systemUptime: info.systemUptime)
            folderName = name
            folderURL = folder
            // Интервал, с которым оценщик частоты сравнивает разрывы, берётся
            // из запрошенной частоты; при бессмысленном значении остаётся 0,01 с.
            if info.requestedMotionHz.isFinite, info.requestedMotionHz > 0 {
                rateEstimator = Recording.SampleRateEstimator(nominalIntervalS: 1 / info.requestedMotionHz)
            }
            phase = .betweenSets
            logEvent(.sessionStart, uptime: info.systemUptime)
            // Сразу, а не в конце: запись, оборванная падением, тоже годится исследованию.
            if let readiness = info.readiness {
                logEvent(.readiness, detail: readiness.detail, uptime: info.systemUptime)
            }
        }

        /// Закрывает сеанс: дописывает незаконченный подход, пишет
        /// `session_end`, закрывает CSV и последним пишет meta.json.
        ///
        /// После успешной проверки состояния и времени сеанс в любом случае
        /// становится `finished`, даже если meta.json записать не удалось
        /// (тогда `cannotWriteMeta`): CSV уже закрыты, продолжать нечего.
        func finish(date: Date, uptime: Double, batteryLevel: Float) throws -> SessionSummary {
            guard phase == .betweenSets || phase == .inSet || phase == .labeling, let info, let folderURL else {
                throw FlowError.invalidTransition(action: "finish", phase: phase)
            }
            guard uptime.isFinite else {
                throw FlowError.invalidTime(action: "finish")
            }
            // Тренировку могли завершить посреди подхода (или её завершила
            // система). Подход закрывается тем же временем и пишется без
            // подписи: насчитанное и границы не теряются.
            if phase == .inSet {
                closeSet(uptime: uptime)
            }
            if phase == .labeling, let exercise = currentExercise {
                writeSetRow(exercise: exercise, weightKg: nil, repsCounted: countedReps,
                            repsActual: nil, rir: nil, uptime: uptime)
            }
            logEvent(.sessionEnd, uptime: uptime)
            phase = .finished
            rest.cancel()
            counter = nil
            currentExercise = nil

            // Порядок закрытия как в списке файлов meta.json.
            var files: [Recording.FileInfo] = []
            if let file = close(motion) { files.append(file) }
            if let file = close(heartRate) { files.append(file) }
            if let file = close(sets) { files.append(file) }
            if let file = close(events) { files.append(file) }

            let rate = rateEstimator.summary()
            let meta = Recording.Meta(
                formatVersion: Recording.formatVersion,
                sessionID: info.sessionID,
                folderName: folderName,
                timeZoneIdentifier: info.timeZone.identifier,
                startAnchor: anchor,
                endAnchor: Recording.ClockAnchor(date: date, systemUptime: uptime),
                firstMotionLatencyS: firstMotionLatencyS,
                deviceModel: info.deviceModel,
                osVersion: info.osVersion,
                appVersion: info.appVersion,
                requestedMotionHz: info.requestedMotionHz,
                motionRate: rate,
                batteryStart: Recording.normalizedBatteryLevel(info.batteryLevel),
                batteryEnd: Recording.normalizedBatteryLevel(batteryLevel),
                // CMBatchedSensorManager в этом шаге не опрашивается.
                batchedAccelerometerSupported: nil,
                batchedDeviceMotionSupported: nil,
                files: files
            )
            do {
                let data = try Recording.encodeMeta(meta)
                try data.write(to: folderURL.appendingPathComponent(Recording.FileName.meta),
                               options: .withoutOverwriting)
            } catch {
                throw FlowError.cannotWriteMeta(String(describing: error))
            }
            return SessionSummary(
                folderName: folderName,
                folderURL: folderURL,
                setCount: savedSetCount,
                durationS: uptime - anchor.systemUptimeS,
                totalBytes: files.reduce(0) { $0 + $1.bytes },
                meanMotionRateHz: rate.meanRateHz,
                writeFailure: writeFailure
            )
        }

        // MARK: - Замеры

        /// Принять замер движения. Пишется в motion.csv во всех рабочих
        /// состояниях, в счётчик повторений идёт только во время подхода.
        ///
        /// - Parameter receivedAtUptime: `systemUptime` в момент вызова
        ///   обработчика; по первому замеру считается задержка доставки.
        /// - Returns: true, если на этом замере счёт повторений изменился
        ///   (только тогда коду часов нужно обновлять экран).
        @discardableResult
        func addMotion(_ input: MotionInput, receivedAtUptime: Double) -> Bool {
            guard isRecording else { return false }
            let t = anchor.sessionTime(systemUptime: input.timestamp)
            if firstMotionLatencyS == nil, input.timestamp.isFinite, receivedAtUptime.isFinite {
                firstMotionLatencyS = receivedAtUptime - input.timestamp
            }
            rateEstimator.add(input.timestamp)
            let row = Recording.MotionRow(
                t: t,
                uaX: input.userAcceleration.x, uaY: input.userAcceleration.y, uaZ: input.userAcceleration.z,
                gX: input.gravity.x, gY: input.gravity.y, gZ: input.gravity.z,
                rrX: input.rotationRate.x, rrY: input.rotationRate.y, rrZ: input.rotationRate.z
            )
            append(row, to: motion, sessionTime: t)

            guard phase == .inSet, counter != nil else { return false }
            let before = counter?.count ?? 0
            // Счётчику нужны только разности времени, поэтому отметка сырая.
            let hump = counter?.process(MotionSample(time: input.timestamp,
                                                     userAcceleration: input.userAcceleration,
                                                     gravity: input.gravity))
            // Здесь только отметки повторений. Сам темп считается один раз, в конце
            // подхода: посреди подхода его никто не показывает.
            if let point = counter?.lastSignal {
                tempo?.process(time: point.time, signal: point.value, closedHump: hump ?? nil)
            }
            return (counter?.count ?? 0) != before
        }

        /// Принять замер пульса. Замер с временем не позже предыдущего
        /// принятого не пишется: делегат HealthKit может сообщить об одном и
        /// том же замере дважды.
        func addHeartRate(bpm: Double, date: Date) {
            guard isRecording else { return }
            if let last = lastHeartRateDate, date <= last { return }
            let t = anchor.sessionTime(date: date)
            // Нечисловой пульс до писателя доходит: он не запишет строку, а
            // посчитает её в skipped_rows, и это будет видно в meta.json.
            append(Recording.HeartRateRow(t: t, bpm: bpm), to: heartRate, sessionTime: t)
            if bpm.isFinite {
                lastHeartRateDate = date
                lastHeartRateBpm = bpm
                rest.addHeartRate(bpm: bpm, t: t)
                restPulse?.add(bpm: bpm, t: t)
            }
        }

        // MARK: - Подходы

        /// «Начать подход»: новый номер, новый счётчик под выбранное упражнение.
        /// У своего упражнения счётчика и темпа нет: какую крайнюю точку считать, неизвестно,
        /// а движение, пульс и отдых пишутся как обычно.
        ///
        /// - Parameters:
        ///   - restWindow: сколько отдыхать после этого подхода; nil: таймера не будет.
        ///   - planDetail: пояснение события set_plan; nil: плана нет, события тоже.
        func beginSet(exercise: TrainingExercise, uptime: Double, restWindow: RestWindow? = nil,
                      planDetail: String? = nil) throws {
            guard phase == .betweenSets else {
                throw FlowError.invalidTransition(action: "beginSet", phase: phase)
            }
            guard uptime.isFinite else {
                throw FlowError.invalidTime(action: "beginSet")
            }
            // Номер не переиспользуется: после отменённого подхода в sets.csv
            // будет пропуск, зато события и подходы сопоставляются однозначно.
            setNumber += 1
            // Счётчик каждый раз новый: упражнение задаёт, какую крайнюю точку
            // считать, а состояние фильтра прошлого подхода здесь лишнее.
            counter = exercise.base.map { RepCounter(exercise: $0, parameters: counterParameters) }
            currentExercise = exercise
            lastExercise = exercise
            countedReps = nil
            setStartTime = anchor.sessionTime(systemUptime: uptime)
            tempo = exercise.base.map { TempoTracker(exercise: $0) }
            pendingTempo = nil
            lastSetTempo = nil
            self.restWindow = restWindow
            rest.setStarted(t: setStartTime)
            phase = .inSet
            logEvent(.setStart, detail: String(setNumber), uptime: uptime)
            if let planDetail {
                logEvent(.setPlan, detail: planDetail, uptime: uptime)
            }
        }

        /// «Конец подхода»: счёт фиксируется, возвращается черновик подписи.
        func endSet(uptime: Double) throws -> SetDraft {
            guard phase == .inSet, let exercise = currentExercise else {
                throw FlowError.invalidTransition(action: "endSet", phase: phase)
            }
            guard uptime.isFinite else {
                throw FlowError.invalidTime(action: "endSet")
            }
            closeSet(uptime: uptime)
            return SetDraft(setNumber: setNumber, countedExercise: exercise,
                            countedReps: countedReps, lastWeightSteps: lastWeightSteps)
        }

        /// Сохранить подписанный подход строкой sets.csv.
        func saveSet(_ label: SetLabel, uptime: Double) throws {
            guard phase == .labeling, let countedExercise = currentExercise else {
                throw FlowError.invalidTransition(action: "saveSet", phase: phase)
            }
            guard uptime.isFinite else {
                throw FlowError.invalidTime(action: "saveSet")
            }
            let grid = label.exercise.weightGrid
            guard grid.isValid(step: label.weightStep) else {
                throw FlowError.invalidLabel("вес вне сетки: шаг \(label.weightStep)")
            }
            guard (0...Limits.maxReps).contains(label.reps) else {
                throw FlowError.invalidLabel("повторения вне сетки: \(label.reps)")
            }
            let sameExercise = label.exercise.code == countedExercise.code
            // Если упражнение сменили в подписи, счёт вёлся по другой крайней
            // точке и для сохранённого упражнения ничего не значит: в строке
            // он пустой, а само число уходит в событие. У своего упражнения счёта нет вовсе.
            writeSetRow(exercise: label.exercise,
                        weightKg: grid.kg(step: label.weightStep),
                        repsCounted: sameExercise ? countedReps : nil,
                        repsActual: label.reps,
                        rir: label.rir, uptime: uptime)
            if !sameExercise {
                let detail = "set=\(setNumber);counted_as=\(countedExercise.code)"
                    + ";counted=\(countedReps.map { String($0) } ?? "");saved_as=\(label.exercise.code)"
                logEvent(.setExerciseChanged, detail: detail, uptime: uptime)
            }
            lastWeightSteps[label.exercise] = label.weightStep
            lastExercise = label.exercise
            // Если повторения поправили или упражнение сменили, счёт был неверным, значит
            // неверны и интервалы: о темпе молчим (см. TempoAnalysis.agrees).
            lastSetTempo = sameExercise && label.reps == countedReps ? pendingTempo : nil
            pendingTempo = nil
            currentExercise = nil
            phase = .betweenSets
        }

        /// «Не сохранять»: подход начат случайно. Строки в sets.csv не будет,
        /// в журнале остаются его границы и это событие.
        func discardSet(uptime: Double) throws {
            guard phase == .labeling else {
                throw FlowError.invalidTransition(action: "discardSet", phase: phase)
            }
            guard uptime.isFinite else {
                throw FlowError.invalidTime(action: "discardSet")
            }
            logEvent(.setDiscarded, detail: String(setNumber), uptime: uptime)
            pendingTempo = nil
            rest.cancel()
            currentExercise = nil
            phase = .betweenSets
        }

        // MARK: - Отдых

        /// Проверить, не закончился ли отдых. true ровно один раз за отдых. Зовёт очередь
        /// записи раз в секунду и после каждого замера пульса, в том числе при открытой подписи.
        func tick(uptime: Double) -> Bool {
            guard isRecording, uptime.isFinite else { return false }
            let t = anchor.sessionTime(systemUptime: uptime)
            guard rest.tick(t: t), let state = rest.state, let end = state.end else { return false }
            let seconds = Recording.formatFixed(t - state.startedAt, decimals: 0)
            logEvent(.restEnd, detail: "set=\(setNumber);reason=\(end.rawValue);rest_s=\(seconds)", uptime: uptime)
            return true
        }

        /// Отдых больше не нужен: план выполнен. Обычно это известно до подхода (окна нет),
        /// но упражнение могли сменить уже в подписи.
        func cancelRest() {
            rest.cancel()
        }

        // MARK: - Журнал

        func logAppState(_ state: Recording.AppState, uptime: Double) {
            guard isRecording else { return }
            logEvent(.appState, detail: state.rawValue, uptime: uptime)
        }

        func logWorkoutState(_ text: String, uptime: Double) {
            guard isRecording else { return }
            logEvent(.workoutState, detail: text, uptime: uptime)
        }

        func logError(_ text: String, uptime: Double) {
            guard isRecording else { return }
            logEvent(.error, detail: text, uptime: uptime)
        }

        /// Сбросить буферы на диск. Код часов зовёт при уходе приложения в фон.
        func flush() {
            guard isRecording else { return }
            flush(motion)
            flush(heartRate)
            flush(sets)
            flush(events)
        }

        // MARK: - Внутреннее

        private var isRecording: Bool {
            phase == .betweenSets || phase == .inSet || phase == .labeling
        }

        /// Общая часть `endSet` и `finish` посреди подхода.
        private func closeSet(uptime: Double) {
            // Последний горб может быть ещё открыт: finish() его закрывает,
            // и он может оказаться последним повторением.
            let lastHump = counter?.finish()
            countedReps = counter?.count
            counter = nil
            tempo?.finish(closedHump: lastHump ?? nil)
            pendingTempo = tempo.flatMap(Self.tempoNote)
            tempo = nil
            setEndTime = anchor.sessionTime(systemUptime: uptime)
            // Отсчёт от конца подхода, а не от сохранения: подпись это тоже отдых.
            rest.setEnded(t: setEndTime, window: restWindow)
            restPulse = restWindow.map { RestPulseTrace(startedAt: setEndTime, window: $0) }
            phase = .labeling
            logEvent(.setEnd, detail: String(setNumber), uptime: uptime)
            // Движение подхода сразу на диск: это самые ценные секунды записи.
            flush(motion)
        }

        /// Что сказать о темпе. nil: ровный, мало повторений или времени отметок нельзя верить.
        private static func tempoNote(_ tracker: TempoTracker) -> TempoLevel? {
            guard tracker.fallbackMarkCount == 0, tracker.lateMarkCount == 0,
                  let level = tracker.analysis.confirmedLevel, level != .steady else { return nil }
            return level
        }

        private func writeSetRow(exercise: TrainingExercise, weightKg: Double?, repsCounted: Int?,
                                 repsActual: Int?, rir: Recording.RepsInReserve?, uptime: Double) {
            let row = Recording.SetRow(setNumber: setNumber, exercise: exercise.code, weightKg: weightKg,
                                       tStart: setStartTime, tEnd: setEndTime,
                                       repsCounted: repsCounted, repsActual: repsActual, rir: rir)
            append(row, to: sets, sessionTime: setEndTime)
            // Счёт для экрана это число строк в файле: если sets.csv испорчен
            // ошибкой записи, подход в него не попал и не считается.
            if !sets.isBroken {
                savedSetCount += 1
            }
            // Код своего упражнения сам по себе ничего не говорит, а справочник есть только
            // на iPhone: описание в журнале делает запись понятной и без него.
            if exercise.base == nil, describedCodes.insert(exercise.code).inserted {
                let detail = "code=\(exercise.code);equipment=\(exercise.equipment.rawValue)"
                    + ";step=\(Recording.formatShort(exercise.weightGrid.stepKg));name=\(exercise.name)"
                logEvent(.exerciseInfo, detail: detail, uptime: uptime)
            }
        }

        private func logEvent(_ kind: Recording.EventKind, detail: String = "", uptime: Double) {
            let t = anchor.sessionTime(systemUptime: uptime)
            append(Recording.EventRow(t: t, kind: kind, detail: detail), to: events, sessionTime: t)
        }

        private func append<R>(_ row: R, to channel: Channel<R>, sessionTime: Double) {
            if sessionTime.isFinite {
                lastSessionTime = sessionTime
            }
            guard let writer = channel.writer, !channel.isBroken else { return }
            do {
                try writer.append(row)
            } catch {
                markBroken(channel, error: error)
            }
        }

        private func flush<R>(_ channel: Channel<R>) {
            guard let writer = channel.writer, !channel.isBroken else { return }
            do {
                try writer.flush()
            } catch {
                markBroken(channel, error: error)
            }
        }

        /// Закрыть файл и вернуть его описание; nil для испорченного файла
        /// (он не попадает в meta.files, и проверка полноты его не ждёт).
        private func close<R>(_ channel: Channel<R>) -> Recording.FileInfo? {
            guard let writer = channel.writer, !channel.isBroken else { return nil }
            do {
                return try writer.close()
            } catch {
                markBroken(channel, error: error)
                return nil
            }
        }

        private func markBroken<R>(_ channel: Channel<R>, error: Error) {
            channel.isBroken = true
            let text = "ошибка записи \(channel.name): \(error)"
            if writeFailure == nil {
                writeFailure = text
            }
            // О поломке самого журнала в журнал написать нельзя.
            if channel.name != Recording.FileName.events {
                append(Recording.EventRow(t: lastSessionTime, kind: .error, detail: text),
                       to: events, sessionTime: lastSessionTime)
            }
        }
    }

    /// Один файл сеанса: писатель и пометка «испорчен». Класс, а не структура,
    /// чтобы общие функции записи могли пометить файл, получив его аргументом.
    private final class Channel<R: Recording.Row> {
        let name: String
        var writer: Recording.CSVFileWriter<R>?
        /// После ошибки записи писатель использовать нельзя (см. его комментарий).
        var isBroken = false

        init(name: String) {
            self.name = name
        }
    }
}

/// Явная пометка «не Sendable», как у `Recording.CSVFileWriter`: регистратор
/// живёт на одной очереди. `@unchecked Sendable` для него писать нельзя.
@available(*, unavailable)
extension WatchFlow.SessionRecorder: Sendable {}
