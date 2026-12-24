// Очередь записи: связывает датчик движения часов с регистратором сеанса
// (Shared/WatchFlow) и отдаёт в интерфейс только готовые значения.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import CoreMotion
import Foundation

/// Владелец регистратора сеанса и единственного в приложении `CMMotionManager`.
///
/// Потоки. Регистратор и писатели файлов не потокобезопасные, у них один
/// владелец: последовательная очередь `queue`. Всё, что трогает регистратор
/// (замеры движения, пульс, нажатия кнопок, смена состояния приложения),
/// попадает в эту очередь и выполняется по одному. Замеры между собой идут
/// в порядке поступления, команды между собой тоже. Оговорка: `OperationQueue`
/// отдаёт замеры в очередь по одному, поэтому нажатие может встать перед
/// замерами, которые уже ждут в `motionQueue`. На границе подхода это
/// несколько замеров (миллисекунды), пользователь в этот момент неподвижен.
/// Наружу (на главный поток) уходят только значения: `Snapshot`, `SetDraft`,
/// `SessionSummary`. Они отправляются через `DispatchQueue.main.async`:
/// главная очередь выполняет блоки строго в порядке отправки, поэтому старый
/// снимок не может прийти на экран после нового (у отдельных `Task` такого
/// обещания нет).
///
/// Почему `@unchecked Sendable`. Инвариант, который компилятор проверить не
/// может: свойства `recorder`, `snapshotHandler`, `motionErrorLogged` и
/// `restTimer` читаются и меняются только на `queue`. Пометка стоит на этой обёртке, а не
/// на регистраторе и не на писателе: для них `@unchecked Sendable` запрещён
/// (Shared/Recording/RecordingFileWriter.swift).
///
/// Почему очередь, а не actor: замеры приходят 100 раз в секунду из
/// обработчика Core Motion, вызов actor из него был бы асинхронным, а задачи,
/// отправленные в actor, не обязаны выполняться в порядке отправки. Строки
/// motion.csv могли бы перемешаться. `OperationQueue` поверх той же очереди
/// порядок сохраняет.
final class RecordingPipeline: @unchecked Sendable {
    /// Запрошенная частота замеров, Гц. Больше 100 Гц deviceMotion на часах не
    /// даёт (docs/research/apple-platform.md, раздел 2); настоящую частоту
    /// меряет регистратор и пишет в meta.json.
    static let requestedMotionHz = 100.0

    /// Папка записей на часах: Documents/Sessions.
    static var sessionsRoot: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Sessions", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "trainer.recording")
    /// Очередь для обработчика Core Motion поверх `queue`: замеры и команды
    /// выполняются в одной последовательности.
    private let motionQueue: OperationQueue
    /// Один на приложение: так требует документация Apple
    /// (docs/research/apple-platform.md, раздел 2).
    private let motionManager = CMMotionManager()

    // Только на `queue`.
    private var recorder = WatchFlow.SessionRecorder(sessionsRoot: RecordingPipeline.sessionsRoot)
    private var snapshotHandler: (@MainActor @Sendable (WatchFlow.Snapshot) -> Void)?
    /// Ошибка обработчика движения пишется в журнал один раз за сеанс: иначе
    /// это были бы 100 строк в секунду.
    private var motionErrorLogged = false
    /// Проверка отдыха раз в секунду. Есть, только пока отдых идёт.
    private var restTimer: DispatchSourceTimer?

    init() {
        motionQueue = OperationQueue()
        motionQueue.name = "trainer.recording.motion"
        motionQueue.maxConcurrentOperationCount = 1
        motionQueue.underlyingQueue = queue
    }

    /// Куда отдавать снимок состояния (вызывается на главном потоке).
    func setSnapshotHandler(_ handler: @escaping @MainActor @Sendable (WatchFlow.Snapshot) -> Void) {
        queue.async {
            self.snapshotHandler = handler
        }
    }

    // MARK: - Команды с главного потока

    /// Начать сеанс и запись движения. В ответе: доступен ли датчик движения.
    func start(_ info: WatchFlow.SessionStart,
               completion: @escaping @MainActor @Sendable (Result<Bool, Error>) -> Void) {
        perform(completion: completion) { pipeline, recorder in
            try recorder.start(info)
            pipeline.motionErrorLogged = false
            return pipeline.startMotion(recorder: recorder, uptime: info.systemUptime)
        }
    }

    func beginSet(exercise: TrainingExercise, uptime: Double, restWindow: WatchFlow.RestWindow?, planDetail: String?,
                  completion: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        perform(completion: completion) { _, recorder in
            try recorder.beginSet(exercise: exercise, uptime: uptime, restWindow: restWindow, planDetail: planDetail)
        }
    }

    func endSet(uptime: Double,
                completion: @escaping @MainActor @Sendable (Result<WatchFlow.SetDraft, Error>) -> Void) {
        perform(completion: completion) { _, recorder in
            try recorder.endSet(uptime: uptime)
        }
    }

    func saveSet(_ label: WatchFlow.SetLabel, uptime: Double,
                 completion: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        perform(completion: completion) { _, recorder in
            try recorder.saveSet(label, uptime: uptime)
        }
    }

    func discardSet(uptime: Double,
                    completion: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        perform(completion: completion) { _, recorder in
            try recorder.discardSet(uptime: uptime)
        }
    }

    /// План выполнен: отдыхать больше не к чему.
    func cancelRest() {
        queue.async {
            self.recorder.cancelRest()
            self.updateRestTimer()
            self.publishSnapshot()
        }
    }

    /// Остановить движение и закрыть сеанс. Файлы сеанса от HealthKit не
    /// зависят, поэтому вызывается до завершения тренировки HealthKit.
    func finish(date: Date, uptime: Double, batteryLevel: Float,
                completion: @escaping @MainActor @Sendable (Result<WatchFlow.SessionSummary, Error>) -> Void) {
        perform(completion: completion) { pipeline, recorder in
            pipeline.motionManager.stopDeviceMotionUpdates()
            return try recorder.finish(date: date, uptime: uptime, batteryLevel: batteryLevel)
        }
    }

    /// Новый регистратор для следующей тренировки (после экрана итога).
    func reset() {
        queue.async {
            self.motionManager.stopDeviceMotionUpdates()
            self.recorder = WatchFlow.SessionRecorder(sessionsRoot: RecordingPipeline.sessionsRoot)
            self.updateRestTimer()
            self.publishSnapshot()
        }
    }

    // MARK: - События, которые приходят не с главного потока

    func addHeartRate(bpm: Double, date: Date) {
        queue.async {
            self.recorder.addHeartRate(bpm: bpm, date: date)
            // Отдых мог закончиться как раз этим замером: не ждать следующей секунды.
            _ = self.recorder.tick(uptime: ProcessInfo.processInfo.systemUptime)
            self.updateRestTimer()
            self.publishSnapshot()
        }
    }

    /// Состояние приложения. При уходе в фон буферы сразу сбрасываются на
    /// диск: дальше приложение могут остановить в любой момент.
    func logAppState(_ state: Recording.AppState, uptime: Double) {
        queue.async {
            self.recorder.logAppState(state, uptime: uptime)
            if state == .background {
                self.recorder.flush()
            }
            self.publishSnapshot()
        }
    }

    func logWorkoutState(_ text: String, uptime: Double) {
        queue.async {
            self.recorder.logWorkoutState(text, uptime: uptime)
        }
    }

    func logError(_ text: String, uptime: Double) {
        queue.async {
            self.recorder.logError(text, uptime: uptime)
            self.publishSnapshot()
        }
    }

    // MARK: - Внутреннее (всё на `queue`)

    /// Выполнить команду на очереди записи и вернуть итог на главный поток,
    /// сразу следом за ним новый снимок состояния.
    private func perform<T: Sendable>(
        completion: @escaping @MainActor @Sendable (Result<T, Error>) -> Void,
        _ body: @escaping @Sendable (RecordingPipeline, WatchFlow.SessionRecorder) throws -> T
    ) {
        queue.async {
            let result = Result { try body(self, self.recorder) }
            self.updateRestTimer()
            let snapshot = self.recorder.snapshot
            let handler = self.snapshotHandler
            DispatchQueue.main.async {
                // Сначала снимок: экран переключается по нему, а итог команды
                // (например, черновик подписи) нужен уже новому экрану.
                handler?(snapshot)
                completion(result)
            }
        }
    }

    private func publishSnapshot() {
        let snapshot = recorder.snapshot
        guard let handler = snapshotHandler else { return }
        DispatchQueue.main.async {
            handler(snapshot)
        }
    }

    /// Заводит проверку отдыха, пока он идёт, и убирает, когда закончился.
    ///
    /// Решает очередь записи, а не экран: при опущенной руке экран погашен и его таймеры
    /// ничего не обещают, а приложение с идущей тренировкой HealthKit продолжает работать.
    private func updateRestTimer() {
        let rest = recorder.snapshot.rest
        guard let rest, rest.end == nil else {
            restTimer?.cancel()
            restTimer = nil
            return
        }
        guard restTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self, self.recorder.tick(uptime: ProcessInfo.processInfo.systemUptime) else { return }
            self.updateRestTimer()
            self.publishSnapshot()
        }
        restTimer = timer
        timer.resume()
    }

    /// Запускает замеры движения. Возвращает false, если датчика нет.
    private func startMotion(recorder: WatchFlow.SessionRecorder, uptime: Double) -> Bool {
        guard motionManager.isDeviceMotionAvailable else {
            recorder.logError("deviceMotion недоступен", uptime: uptime)
            return false
        }
        motionManager.deviceMotionUpdateInterval = 1.0 / Self.requestedMotionHz
        // Обработчик вызывается на motionQueue, то есть на очереди записи.
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            guard let self else { return }
            let receivedAt = ProcessInfo.processInfo.systemUptime
            if let error, !self.motionErrorLogged {
                self.motionErrorLogged = true
                self.recorder.logError("deviceMotion: \(error.localizedDescription)", uptime: receivedAt)
            }
            guard let motion else { return }
            // Значения как есть, без смены знака: вертикаль считает счётчик,
            // в файл идут сырые данные (docs/research/coremotion-sign.md).
            let input = WatchFlow.MotionInput(
                timestamp: motion.timestamp,
                userAcceleration: Vector3(motion.userAcceleration.x, motion.userAcceleration.y,
                                          motion.userAcceleration.z),
                gravity: Vector3(motion.gravity.x, motion.gravity.y, motion.gravity.z),
                rotationRate: Vector3(motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z)
            )
            // Интерфейс обновляется, только когда счёт изменился, а не 100 раз
            // в секунду: главный поток не занят, батарея целее.
            if self.recorder.addMotion(input, receivedAtUptime: receivedAt) {
                self.publishSnapshot()
            }
        }
        return true
    }
}
