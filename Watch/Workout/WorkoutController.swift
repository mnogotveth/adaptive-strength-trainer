// Состояние тренировки для экранов часов: тренировка HealthKit, пульс, заряд,
// сведения об устройстве, команды кнопок.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import HealthKit
import SwiftUI
import WatchKit

/// Связывает экраны с очередью записи и с тренировкой HealthKit.
///
/// Сам ничего не считает и не форматирует файлы: это делает
/// `WatchFlow.SessionRecorder` на очереди записи. Здесь только край: снять
/// время нажатия, перевести данные Apple в свои типы, показать результат.
///
/// Тренировка HealthKit нужна не ради записи в «Здоровье», а ради работы с
/// погасшим экраном: пока идёт `HKWorkoutSession`, приложение получает
/// датчики и при опущенной руке (docs/research/apple-platform.md, раздел 3).
///
/// Не сделано: восстановление тренировки после падения приложения
/// (`handleActiveWorkoutRecovery`). После падения остаётся папка сеанса без
/// meta.json.
@MainActor
final class WorkoutController: NSObject, ObservableObject {
    @Published private(set) var snapshot = WatchFlow.Snapshot(
        phase: .notStarted, setNumber: 0, savedSetCount: 0, repCount: 0,
        currentExercise: nil, lastExercise: nil, lastHeartRateBpm: nil, writeFailure: nil)
    /// Черновик подписи: есть, пока открыт экран подписи.
    @Published var draft: WatchFlow.SetDraft?
    @Published private(set) var summary: WatchFlow.SessionSummary?
    /// Ход тренировки: упражнение, вес и цель следующего подхода. Упражнение нужно знать
    /// до подхода: счётчик считает дальнюю точку, а она у упражнений разная (своё не считается вовсе).
    @Published private(set) var guide = WatchFlow.WorkoutGuide(assignment: nil)
    /// Начало тренировки для таймера на экране.
    @Published private(set) var startDate: Date?
    @Published private(set) var isStarting = false
    /// Предупреждение: тренировка HealthKit не началась или нет датчика.
    @Published private(set) var warning: String?
    /// Датчик движения есть. Без него экран подхода говорит, что счёта нет.
    @Published private(set) var isMotionAvailable = true
    /// Ошибка последней команды или HealthKit.
    @Published private(set) var errorText: String?

    /// Sendable-обёртка над очередью записи: к ней обращаются и методы
    /// делегатов HealthKit, которые вызываются не на главном потоке.
    nonisolated let pipeline = RecordingPipeline()

    /// Одна тренировка HealthKit. Пометка «завершение начато» живёт вместе с
    /// сеансом, а не одна на контроллер: страховочный таймер держит свой
    /// сеанс и завершает именно его, даже если пользователь за это время
    /// начал новую тренировку (у неё свой объект и своя пометка).
    @MainActor
    private final class HealthRun {
        let session: HKWorkoutSession
        let builder: HKLiveWorkoutBuilder
        /// Завершение уже начато (по состоянию stopped или по таймеру):
        /// второй раз не начинать.
        var finalized = false

        init(session: HKWorkoutSession, builder: HKLiveWorkoutBuilder) {
            self.session = session
            self.builder = builder
        }
    }

    private let healthStore = HKHealthStore()
    /// Текущая тренировка HealthKit. Прошлая, если её завершение ещё идёт,
    /// живёт в своей задаче завершения, а не здесь.
    private var healthRun: HealthRun?
    /// Пользователь или система уже начали закрывать сеанс записи.
    private var isFinishing = false
    /// Отметка «задание использовано» в этой тренировке уже поставлена.
    private var isPlanMarkedUsed = false
    /// Последнее известное состояние приложения: пишется в журнал в начале
    /// записи, иначе отрезок до первой смены состояния остался бы без пометки.
    private var appState: Recording.AppState?

    /// Сколько ждать состояния stopped перед тем, как завершить тренировку
    /// HealthKit без него. Страховка: приход stopped на watchOS 10 не
    /// проверен; 5 с выбрано с запасом, не из источника.
    private static let stopTimeoutNanoseconds: UInt64 = 5_000_000_000

    static let noWorkoutWarning =
        "Без тренировки HealthKit запись остановится, когда экран погаснет, и сигнал конца отдыха не придёт"

    private let assignments: AssignmentStore

    init(assignments: AssignmentStore) {
        self.assignments = assignments
        super.init()
        pipeline.setSnapshotHandler { [weak self] snapshot in
            self?.apply(snapshot)
        }
    }

    /// Новый снимок от очереди записи.
    private func apply(_ newSnapshot: WatchFlow.Snapshot) {
        // Отдых закончился: единственная вибрация за отдых. Одна, потому что, пока работает
        // вибромотор, пульс не измеряется (docs/research/rest-timer.md). На любом экране:
        // подпись может быть ещё открыта, а рука опущена.
        if newSnapshot.rest?.end != nil, snapshot.rest?.end == nil {
            WKInterfaceDevice.current().play(.notification)
        }
        snapshot = newSnapshot
    }

    #if DEBUG
    /// Демонстрационный режим: готовое состояние. Обработчик снимков не ставится, поэтому
    /// очередь записи это состояние не перезапишет; датчики и HealthKit не запускаются.
    private var isDemo = false

    init(demo snapshot: WatchFlow.Snapshot, guide: WatchFlow.WorkoutGuide, startDate: Date,
         draft: WatchFlow.SetDraft? = nil, summary: WatchFlow.SessionSummary? = nil, warning: String? = nil,
         isMotionAvailable: Bool = true) {
        assignments = AssignmentStore(folder: nil)
        super.init()
        isDemo = true
        self.snapshot = snapshot
        self.guide = guide
        self.startDate = startDate
        self.draft = draft
        self.summary = summary
        self.warning = warning
        self.isMotionAvailable = isMotionAvailable
    }
    #endif

    // MARK: - Начало тренировки

    /// - Parameter assignment: задание с экрана старта; nil: свободная тренировка.
    ///   Берётся копия: задание, пришедшее посреди тренировки, её не меняет.
    func startWorkout(assignment: DayAssignment?) {
        #if DEBUG
        if isDemo { return }
        #endif
        guard snapshot.phase == .notStarted, !isStarting else { return }
        // Свои упражнения приходят вместе с заданием, но нужны и в свободной тренировке.
        guide = WatchFlow.WorkoutGuide(assignment: assignment, exercises: assignments.assignment?.availableExercises)
        // И в свободной тренировке: готовность это состояние дня, а не часть плана.
        let readiness = assignments.assignment?.readinessStamp(now: Date(), calendar: .current)
        isStarting = true
        warning = nil
        errorText = nil
        isFinishing = false
        Task {
            // Разрешение спрашивается до начала записи: иначе системное окно
            // закрыло бы экран уже идущей тренировки.
            let healthProblem = await prepareHealthSession()
            beginRecording(healthProblem: healthProblem, readiness: readiness)
        }
    }

    /// Готовит тренировку HealthKit. Возвращает текст причины, если её не будет.
    private func prepareHealthSession() async -> String? {
        // Сначала забываем прошлый сеанс. Если новая тренировка HealthKit не
        // создастся (нет разрешения, ошибка), здесь остался бы прежний, и его
        // запоздавшее состояние stopped закрыло бы новую запись. Прошлый сеанс
        // доводит до конца его собственная задача-страховка (она держит его
        // сама), а состояние сеанса, которого здесь нет, отбрасывается.
        healthRun = nil
        guard HKHealthStore.isHealthDataAvailable() else {
            return "HealthKit недоступен"
        }
        let workoutType = HKObjectType.workoutType()
        do {
            try await healthStore.requestAuthorization(toShare: [workoutType],
                                                       read: [HKQuantityType(.heartRate)])
        } catch {
            return "HealthKit: запрос разрешения не прошёл: \(error.localizedDescription)"
        }
        guard healthStore.authorizationStatus(for: workoutType) == .sharingAuthorized else {
            return "HealthKit: нет разрешения на запись тренировок"
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore,
                                                         workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            // Прежний сеанс, если он ещё завершается, отсюда просто уходит:
            // его держит и доведёт до конца его собственный таймер.
            healthRun = HealthRun(session: session, builder: builder)
            return nil
        } catch {
            return "HealthKit: тренировка не создалась: \(error.localizedDescription)"
        }
    }

    private func beginRecording(healthProblem: String?, readiness: Recording.ReadinessStamp?) {
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        // Якорь времени: два вызова подряд, этот момент и есть t = 0 в файлах.
        let date = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let info = WatchFlow.SessionStart(
            sessionID: UUID(), date: date, systemUptime: uptime, timeZone: .current,
            batteryLevel: device.batteryLevel,
            deviceModel: Self.deviceModel(), osVersion: Self.osVersion(), appVersion: Self.appVersion(),
            requestedMotionHz: RecordingPipeline.requestedMotionHz, readiness: readiness)
        pipeline.start(info) { [weak self] result in
            guard let self else { return }
            self.isStarting = false
            switch result {
            case .failure(let error):
                self.errorText = "Запись не началась: \(error)"
                self.discardHealthSession()
            case .success(let motionAvailable):
                self.startDate = date
                self.isMotionAvailable = motionAvailable
                // Состояние приложения на момент начала записи.
                if let appState = self.appState {
                    self.pipeline.logAppState(appState, uptime: ProcessInfo.processInfo.systemUptime)
                }
                var warnings: [String] = []
                if let healthProblem {
                    // Запись идёт и без тренировки HealthKit (первая сборка с
                    // бесплатным Apple ID может её не дать), причина в журнале.
                    self.pipeline.logError(healthProblem, uptime: ProcessInfo.processInfo.systemUptime)
                    warnings.append(Self.noWorkoutWarning)
                } else {
                    self.startHealthSession(at: date)
                }
                if !motionAvailable {
                    // Событие error об этом уже записала очередь записи.
                    warnings.append("Датчик движения недоступен: повторения не считаются")
                }
                self.warning = warnings.isEmpty ? nil : warnings.joined(separator: ". ")
            }
        }
    }

    private func startHealthSession(at date: Date) {
        guard let run = healthRun else { return }
        run.session.startActivity(with: date)
        Task {
            do {
                try await run.builder.beginCollection(at: date)
            } catch {
                pipeline.logError("HealthKit: сбор данных не начался: \(error.localizedDescription)",
                                  uptime: ProcessInfo.processInfo.systemUptime)
                warning = Self.noWorkoutWarning
            }
        }
    }

    // MARK: - Подходы

    func beginSet() {
        // Время нажатия снимается здесь, на главном потоке, до пересылки в очередь.
        let uptime = ProcessInfo.processInfo.systemUptime
        // Окно отдыха и цель берутся до подхода: после сохранения ход уже сдвинут.
        // Номер тот же, что даст регистратор: он всегда следующий.
        pipeline.beginSet(exercise: guide.exercise, uptime: uptime, restWindow: guide.restWindow(),
                          planDetail: guide.planDetail(setNumber: snapshot.setNumber + 1)) { [weak self] result in
            self?.report(result)
        }
    }

    func endSet() {
        let uptime = ProcessInfo.processInfo.systemUptime
        pipeline.endSet(uptime: uptime) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let draft): self.draft = self.guide.draft(from: draft)
            case .failure(let error): self.report(error)
            }
        }
    }

    // MARK: - Выбор перед подходом

    func select(exercise: TrainingExercise) { guide.select(exercise: exercise) }

    func select(weightStep: Int) { guide.select(weightStep: weightStep) }

    func setWarmup(_ isWarmup: Bool) { guide.isWarmup = isWarmup }

    // MARK: - Подпись

    /// Смена упражнения на экране подписи: вес меняется вместе с ним.
    func changeDraftExercise(to exercise: TrainingExercise) {
        draft?.changeExercise(to: exercise)
    }

    /// Нажатие на кнопку запаса повторений: одно касание сохраняет подход.
    func saveSet(rir: Recording.RepsInReserve) {
        guard let draft else { return }
        let label = draft.label(rir: rir)
        let uptime = ProcessInfo.processInfo.systemUptime
        pipeline.saveSet(label, uptime: uptime) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.draft = nil
                self.guide.setSaved(label)
                self.setWasSaved()
            case .failure(let error):
                self.report(error)
            }
        }
    }

    private func setWasSaved() {
        // Отметка ставится один раз, временем первого рабочего подхода по плану.
        if !isPlanMarkedUsed, let assignment = guide.assignment, let progress = guide.progress, progress.done > 0 {
            isPlanMarkedUsed = true
            assignments.markUsed(dayID: assignment.dayID, at: Date())
        }
        if guide.isPlanDone, snapshot.rest != nil {
            pipeline.cancelRest()
        }
    }

    /// «Не сохранять»: подход начат случайно.
    func discardSet() {
        let uptime = ProcessInfo.processInfo.systemUptime
        pipeline.discardSet(uptime: uptime) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success: self.draft = nil
            case .failure(let error): self.report(error)
            }
        }
    }

    // MARK: - Конец тренировки

    /// Сначала закрывается запись (файлы сеанса не зависят от HealthKit),
    /// потом тренировка HealthKit.
    func endWorkout() {
        guard !isFinishing else { return }
        isFinishing = true
        let date = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let battery = WKInterfaceDevice.current().batteryLevel
        pipeline.finish(date: date, uptime: uptime, batteryLevel: battery) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let summary):
                self.summary = summary
            case .failure(let error):
                self.isFinishing = self.snapshot.phase == .finished
                self.errorText = "Запись закрыта с ошибкой: \(error)"
            }
            self.draft = nil
            self.stopHealthSession()
        }
    }

    private func stopHealthSession() {
        guard let run = healthRun, !run.finalized else { return }
        run.session.stopActivity(with: Date())
        Task {
            try? await Task.sleep(nanoseconds: Self.stopTimeoutNanoseconds)
            // Страховка относится к тому сеансу, для которого запущена, и с
            // текущим не сверяется: за 5 с пользователь мог нажать «Готово» и
            // начать новую тренировку, но прошлый сеанс всё равно нужно
            // завершить. Если состояние stopped уже пришло, вызов ничего не
            // сделает (пометка `finalized`); новую тренировку он не трогает.
            finalize(run)
        }
    }

    /// Завершает сбор данных и сохраняет тренировку в «Здоровье».
    private func finalize(_ run: HealthRun) {
        guard !run.finalized else { return }
        run.finalized = true
        let endDate = Date()
        Task {
            do {
                try await run.builder.endCollection(at: endDate)
                _ = try await run.builder.finishWorkout()
            } catch {
                // На запись это не влияет: файлы сеанса уже закрыты.
                errorText = "HealthKit: тренировка не сохранилась: \(error.localizedDescription)"
            }
            run.session.end()
            run.session.delegate = nil
            run.builder.delegate = nil
            // Текущий сеанс к этому времени может быть уже другим.
            if healthRun === run {
                healthRun = nil
            }
        }
    }

    /// Убирает сеанс HealthKit, который так и не начался (запись не началась).
    private func discardHealthSession() {
        healthRun?.session.delegate = nil
        healthRun?.builder.delegate = nil
        healthRun = nil
    }

    /// «Готово» на экране итога: всё сбрасывается к стартовому экрану.
    func resetForNewWorkout() {
        pipeline.reset()
        summary = nil
        draft = nil
        startDate = nil
        warning = nil
        errorText = nil
        isFinishing = false
        isPlanMarkedUsed = false
        guide = WatchFlow.WorkoutGuide(assignment: nil)
    }

    // MARK: - Состояние приложения

    func scenePhaseChanged(to phase: ScenePhase) {
        let state: Recording.AppState
        switch phase {
        case .active: state = .active
        case .inactive: state = .inactive
        case .background: state = .background
        @unknown default: return
        }
        appState = state
        // Вне записи регистратор это событие не пишет.
        pipeline.logAppState(state, uptime: ProcessInfo.processInfo.systemUptime)
    }

    // MARK: - Внутреннее

    private func report(_ result: Result<Void, Error>) {
        if case .failure(let error) = result {
            report(error)
        }
    }

    private func report(_ error: Error) {
        // Запрещённый переход здесь значит двойное нажатие: первое уже
        // сработало, экран сейчас сменится. Пользователю это не ошибка.
        if case WatchFlow.FlowError.invalidTransition = error { return }
        errorText = "\(error)"
    }

    /// Смена состояния тренировки HealthKit (вызывается с главного потока).
    ///
    /// - Parameter sessionID: от какого сеанса пришло состояние. Сверяется с
    ///   текущим: состояние прошлого сеанса может прийти, когда пользователь
    ///   уже начал новую тренировку, и тогда оно не должно ни попасть в журнал
    ///   новой записи, ни закрыть её.
    private func workoutStateChanged(_ state: HKWorkoutSessionState, sessionID: ObjectIdentifier, uptime: Double) {
        guard let run = healthRun, ObjectIdentifier(run.session) == sessionID else { return }
        pipeline.logWorkoutState(Self.stateText(state), uptime: uptime)
        // `ended` без `stopped`: система могла завершить тренировку сразу.
        // Запись закрывается так же, иначе она осталась бы без meta.json.
        guard state == .stopped || state == .ended else { return }
        // Тренировку могла остановить система: тогда запись закрывается здесь.
        if snapshot.phase != .notStarted, !isFinishing {
            endWorkout()
        }
        finalize(run)
    }

    /// Идентификатор модели часов, например Watch5,9 (поле machine из uname).
    private static func deviceModel() -> String? {
        var systemInfo = utsname()
        guard uname(&systemInfo) == 0 else { return nil }
        let model = withUnsafeBytes(of: &systemInfo.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return model.isEmpty ? nil : model
    }

    private static func osVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Версия приложения в виде `0.1 (1)`.
    private static func appVersion() -> String? {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else { return nil }
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }
}

// MARK: - Делегаты HealthKit

// HealthKit вызывает делегатов не на главном потоке, поэтому методы
// nonisolated: данные переводятся в значения и пересылаются в очередь записи
// (она Sendable) или на главный поток.

extension WorkoutController: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        // Время снимается здесь, а сверка сеанса и запись в журнал идут на
        // главном потоке: только там известно, какой сеанс сейчас текущий.
        // Главная очередь выполняет блоки в порядке отправки, порядок
        // состояний в журнале сохраняется.
        let uptime = ProcessInfo.processInfo.systemUptime
        let sessionID = ObjectIdentifier(workoutSession)
        DispatchQueue.main.async {
            self.workoutStateChanged(toState, sessionID: sessionID, uptime: uptime)
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let text = "HealthKit: \(error.localizedDescription)"
        let uptime = ProcessInfo.processInfo.systemUptime
        let sessionID = ObjectIdentifier(workoutSession)
        DispatchQueue.main.async {
            // Ошибка прошлого сеанса к новой записи не относится.
            guard let run = self.healthRun, ObjectIdentifier(run.session) == sessionID else { return }
            self.pipeline.logError(text, uptime: uptime)
            self.errorText = text
        }
    }

    /// Текст состояния для события workout_state (список в `Recording.EventKind`).
    private nonisolated static func stateText(_ state: HKWorkoutSessionState) -> String {
        switch state {
        case .notStarted: return "not_started"
        case .prepared: return "prepared"
        case .running: return "running"
        case .paused: return "paused"
        case .stopped: return "stopped"
        case .ended: return "ended"
        @unknown default: return "unknown"
        }
    }
}

extension WorkoutController: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heartRateType = HKQuantityType(.heartRate)
        guard collectedTypes.contains(heartRateType),
              let statistics = workoutBuilder.statistics(for: heartRateType),
              let quantity = statistics.mostRecentQuantity(),
              let interval = statistics.mostRecentQuantityDateInterval() else { return }
        let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
        // Повтор того же замера отбрасывает регистратор (по времени замера).
        pipeline.addHeartRate(bpm: quantity.doubleValue(for: beatsPerMinute), date: interval.end)
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        // События тренировки (пауза, круг) не используются.
    }
}
