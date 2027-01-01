// Демонстрационный режим для снимков экранов: нужный экран открывается аргументами запуска
// (-demoScreen, -demoReadiness, -demoMetric, -demoChartDay, -demoDelivery, -demoAnchor),
// данные только в памяти. Файлы, «Здоровье» и связь
// с часами не трогаются. Весь файл под #if DEBUG: в сборке Release этого режима нет.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

#if DEBUG
import SwiftUI

struct DemoMode {
    enum Screen: String {
        case onboarding, onboardingProgram, today, readiness, program, day, history, record, profile, health
        /// Ряд тренировок и аргументы этих экранов: DemoProgress.swift.
        case progress
        /// Свои упражнения: список, создание, правка, день, «Сегодня» и запись с ними.
        case exercises, exerciseNew, exerciseEdit, dayOwn, todayOwn, recordOwn
        /// Анкета, когда пропала только она: шаг «О себе» поверх уцелевшей программы.
        case onboardingProfile
    }

    /// Дальше по кругу идёт день со своими упражнениями, и последняя запись тоже его.
    private var isOwnDay: Bool { screen == .todayOwn || screen == .recordOwn }

    enum Readiness: String {
        /// sleep: жёлтая из-за двух коротких ночей. noData: в «Здоровье» пусто.
        /// error: доступ не получен. unavailable: «Здоровья» на устройстве нет.
        /// oldHRV: последний замер 4 дня назад.
        case green, yellow, sleep, red, oldHRV, insufficient, sparse, noData, none, loading, error, unavailable
        /// Часы носят пять дней, до этого почти не надевали: норма набирается, точек мало,
        /// есть предварительная зона. freshLow: она же, но красная, на ступень её опустил пульс.
        case fresh, freshLow
    }

    let screen: Screen
    let readiness: Readiness
    let metric: ReadinessMetric
    let chartDay: Int?
    let isDeliveryFailed: Bool
    /// С какого места начать: низ экрана иначе не снять без касаний.
    let anchor: UnitPoint?

    /// nil: обычный запуск. Опечатка в значении тоже обычный запуск, а не экран наугад.
    static let current = DemoMode(arguments: ProcessInfo.processInfo.arguments)

    init?(arguments: [String]) {
        func value(_ key: String) -> String? {
            guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let screen = value("-demoScreen").flatMap(Screen.init) else { return nil }
        guard let readiness = Readiness(rawValue: value("-demoReadiness") ?? "yellow") else { return nil }
        self.screen = screen
        self.readiness = readiness
        metric = value("-demoMetric").flatMap(ReadinessMetric.init) ?? .variability
        chartDay = value("-demoChartDay").flatMap(Int.init)
        isDeliveryFailed = value("-demoDelivery") == "failed"
        // «bottom» или доля высоты: середину длинного экрана иначе тоже не снять.
        anchor = value("-demoAnchor").flatMap { $0 == "bottom" ? .bottom : Double($0).map { UnitPoint(x: 0.5, y: $0) } }
    }

    // MARK: - Данные

    static let profile = UserProfile(heightCm: 180, bodyWeightKg: 80, birthYear: 2003, sex: .notSpecified,
                                     experience: .intermediate, goal: .hypertrophy)

    static let program: TrainingProgram = {
        // Круг начат 10 дней назад, чтобы записи ниже в него попали.
        var program = TrainingProgram.suggested(experience: .intermediate, goal: .hypertrophy, now: daysAgo(10))
        let weights: [TrainingExercise: Double] = [.squat: 80, .benchPress: 62.5, .deadlift: 102.5, .overheadPress: 40]
        for d in program.days.indices {
            for e in program.days[d].exercises.indices {
                program.days[d].exercises[e].planWeightKg = weights[program.days[d].exercises[e].exercise] ?? 20
            }
        }
        // По одному упражнению каждого нового снаряда и одно убранное.
        for exercise in [curls, pulldown, pullUps, dips] { program.addExercise(exercise) }
        program.removeExercise(code: dips.code)
        program.saveDay(TrainingDay(id: UUID(), title: "День В", exercises: [(curls, 12.0), (pulldown, 40), (pullUps, 10)].map {
            PlannedExercise(id: UUID(), exercise: $0.0, sets: 3, reps: 8, targetReserve: .oneOrTwo, planWeightKg: $0.1)
        }))
        return program
    }()

    static let curls = TrainingExercise.custom(name: "Сгибания с гантелями", equipment: .dumbbell)
    static let pulldown = TrainingExercise.custom(name: "Тяга верхнего блока", equipment: .machine)
    static let pullUps = TrainingExercise.custom(name: "Подтягивания", equipment: .bodyweight)
    static let dips = TrainingExercise.custom(name: "Брусья", equipment: .bodyweight)

    static func daysAgo(_ days: Int) -> Date { Date().addingTimeInterval(-Double(days) * 86_400) }

    @MainActor
    func makePlan() -> PlanStore {
        if let store = ProgramDemo.current?.store() { return store }
        let isOnboarding = screen == .onboarding || screen == .onboardingProgram
        var program = Self.program
        // Круг с этого дня и с этого момента: прежние записи его не сдвигают.
        if isOwnDay, let own = program.days.last { program.cycleStart = CycleStart(dayID: own.id, date: Date()) }
        return PlanStore(demoProfile: isOnboarding ? nil : Self.profile, program: isOnboarding ? nil : program)
    }

    @MainActor
    func makeRecords() -> RecordsStore {
        if let records = DemoProgress.current?.records { return RecordsStore(demoRecords: records, delivery: .queued) }
        let a: [(TrainingExercise, Double, Int, Recording.RepsInReserve)] = [
            (.squat, 80, 8, .threeOrMore), (.squat, 80, 8, .oneOrTwo), (.squat, 80, 8, .oneOrTwo),
            (.benchPress, 62.5, 8, .oneOrTwo), (.benchPress, 62.5, 7, .zero),
        ]
        let b: [(TrainingExercise, Double, Int, Recording.RepsInReserve)] = [
            (.deadlift, 102.5, 8, .oneOrTwo), (.deadlift, 102.5, 8, .oneOrTwo), (.overheadPress, 40, 8, .oneOrTwo),
        ]
        let own: [(TrainingExercise, Double, Int, Recording.RepsInReserve)] = [
            (Self.curls, 12, 10, .oneOrTwo), (Self.pulldown, 40, 8, .zero), (Self.pullUps, 10, 6, .zero), (Self.pullUps, 0, 8, .oneOrTwo),
            // Убранное упражнение: название в истории остаётся.
            (Self.dips, 0, 9, .oneOrTwo),
        ]
        return RecordsStore(demoRecords: (isOwnDay ? [Self.record(daysAgo: 1, sets: own, isComplete: true)] : []) + [
            Self.record(daysAgo: 2, sets: a, isComplete: true),
            Self.record(daysAgo: 4, sets: b, isComplete: false),
            Self.record(daysAgo: 7, sets: a, isComplete: true),
        ] + DemoProgress.earlierRecords, delivery: isDeliveryFailed ? .failed("часы не подключены к этому iPhone") : .queued)
    }

    /// Сводка строится той же функцией, что и для настоящей папки.
    static func record(daysAgo days: Int, sets: [(TrainingExercise, Double, Int, Recording.RepsInReserve)],
                       isComplete: Bool, eventsData: Data? = nil,
                       removedMotionData: Data? = nil) -> Recording.SessionOverview {
        let rows = sets.enumerated().map { index, set in
            Recording.SetRow(setNumber: index + 1, exercise: set.0.code, weightKg: set.1,
                             tStart: Double(index) * 180 + 60, tEnd: Double(index) * 180 + 95,
                             repsCounted: set.0.base == nil ? nil : set.2, repsActual: set.2, rir: set.3)
        }
        let setsData = Recording.csvData(rows)
        let start = daysAgo(days)
        let id = UUID()
        let folder = Recording.sessionFolderName(start: start, sessionID: id, timeZone: .current)
        let duration = Double(sets.count) * 180 + 300
        let files = [Recording.FileInfo(name: Recording.FileName.motion, bytes: 9_500_000, rows: 120_000, skippedRows: 0),
                     Recording.FileInfo(name: Recording.FileName.sets, bytes: setsData.count, rows: rows.count, skippedRows: 0)]
        let meta = Recording.Meta(
            formatVersion: Recording.formatVersion, sessionID: id, folderName: folder,
            timeZoneIdentifier: TimeZone.current.identifier,
            startAnchor: Recording.ClockAnchor(date: start, systemUptime: 1000),
            endAnchor: Recording.ClockAnchor(date: start.addingTimeInterval(duration), systemUptime: 1000 + duration),
            requestedMotionHz: 100, batteryStart: 0.9, batteryEnd: 0.8, files: files)
        var received = [Recording.FileName.sets: setsData.count, Recording.FileName.meta: 1200]
        if isComplete, removedMotionData == nil { received[Recording.FileName.motion] = 9_500_000 }
        return Recording.sessionOverview(folderName: folder, metaData: try? Recording.encodeMeta(meta),
                                         setsData: setsData, eventsData: eventsData,
                                         removedMotionData: removedMotionData, files: received)
    }

    @MainActor
    func makeReadiness() -> ReadinessModel {
        ReadinessModel(demoOutcome: outcome(), isAvailable: readiness != .unavailable,
                       progress: readiness == .loading ? .init(done: 12, total: 34) : nil,
                       accessError: readiness == .error ? "Не удалось запросить доступ: «Здоровье» не ответило." : nil)
    }

    /// Зона и история получаются настоящим расчётом по придуманным замерам, а не подставляются.
    private func outcome() -> ReadinessOutcome? {
        // Насколько последняя неделя в среднем ниже нормы, в ln(мс). Разброс нормы около 0,09:
        // сдвиг 0,065 это жёлтая зона, 0,16 красная.
        let drop: Double
        // Столько дней читает приложение ради истории: D−42…D.
        var days = 43
        var nights = 8.0
        switch readiness {
        case .none, .loading, .error, .unavailable: return nil
        case .green, .oldHRV: drop = 0
        case .yellow: drop = 0.065
        case .sleep: (drop, nights) = (0, 5 + 40.0 / 60)
        case .red: drop = 0.16
        case .insufficient: (drop, days) = (0, 16)
        // Часы ночью надевали редко: в норме 5 дней, за последнюю неделю 2, среднего сегодня нет.
        case .sparse, .fresh: drop = 0
        case .freshLow: drop = 0.1
        case .noData: (drop, days) = (0, 0)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = Date()
        let midnight = calendar.startOfDay(for: now)
        func morning(_ offset: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -offset, to: midnight) ?? midnight
            return day.addingTimeInterval(6 * 3600)
        }
        // Колебания дней, повторяются по кругу; сумма ноль.
        let wave = [0.05, -0.08, 0.09, -0.03, 0.12, -0.10, -0.01, 0.07, -0.13, 0.10, -0.08]
        let hrvDays = switch readiness {
        case .sparse: [1, 3, 8, 9, 11, 12, 13]
        case .fresh, .freshLow: [0, 1, 2, 3, 20, 21, 25, 30]
        default: Array((readiness == .oldHRV ? 4 : 0)..<days)
        }
        let hrv = hrvDays.map { offset in
            // Спад нарастает к сегодняшнему утру, его среднее за неделю ровно drop.
            let fall = offset < 7 ? drop * Double(7 - offset) / 4 : 0
            return HRVReading(date: morning(offset), channel: HRVChannel(metric: .rmssd, context: .background),
                              lnValue: 3.87 + wave[offset % wave.count] - fall)
        }
        // Сегодняшнего пульса покоя утром ещё нет, как и у Apple; день −6 пропущен.
        let beats = [56.0, 55, 57, 54, 56, 58, 55, 54, 57, 56, 53]
        let isFresh = readiness == .fresh || readiness == .freshLow
        let resting: [RestingHeartRateReading]
        if isFresh {
            // У freshLow три последних дня пульс выше на 6: этого хватает, чтобы он опустил зону.
            let raised: Double = readiness == .freshLow ? 6 : 0
            let bpm: [Int: Double] = [0: 54, 1: 66 + raised, 2: 63 + raised, 3: 58 + raised, 4: 66, 20: 58, 21: 60, 25: 57]
            resting = bpm.sorted { $0.key < $1.key }.map { RestingHeartRateReading(date: morning($0.key), bpm: $0.value) }
        } else {
            resting = (0..<days).filter { $0 != 0 && $0 != 6 }.map {
                RestingHeartRateReading(date: morning($0), bpm: beats[$0 % beats.count] + (readiness == .red && $0 < 4 ? 4 : 0))
            }
        }
        // Две последние ночи задают состояние, ночи −9 нет.
        let hours = [nights, nights, 7.4, 6.6, 7.5, 7.2, 6.8, 7.7, 8.1, 0, 7.0, 7.9, 6.7, 7.1, 7.4]
        let sleep = hours.prefix(isFresh ? 3 : days).enumerated().filter { $0.element > 0 }.map {
            DateInterval(start: morning($0.offset).addingTimeInterval(-$0.element * 3600), end: morning($0.offset))
        }
        let result = ReadinessCalculator.assess(day: now, hrv: hrv, restingHeartRate: resting,
                                                asleepIntervals: sleep, calendar: calendar)
        let history = ReadinessHistory.make(day: now, result: result, hrv: hrv, restingHeartRate: resting,
                                            asleepIntervals: sleep, canRebuildPastZones: true, calendar: calendar)
        // Счётчики экрана подробностей: их окно 37 дней и две ночи.
        let counted = min(days, 37)
        let tally = ReadinessInput.Tally(
            seriesFound: counted, seriesChosen: counted, seriesFailed: 0, seriesReliable: counted, seriesUnreliable: 0,
            rmssdDays: counted, sdnnFound: 0, sdnnUsable: 0, sdnnDays: 0,
            restingFound: resting.filter { $0.date >= morning(36) }.count, asleepFound: min(sleep.count, 2))
        return ReadinessOutcome(
            result: result,
            early: ReadinessCalculator.earlyEstimate(for: result, hrv: hrv, restingHeartRate: resting,
                                                     asleepIntervals: sleep, calendar: calendar),
            tally: tally, readErrors: [], history: history, historyErrors: [],
            lastHRV: ReadinessInput.lastHRV(hrv, channel: result.hrv.channel, day: now, calendar: calendar),
            trainingStarts: [], startedAt: now, computedAt: now)
    }

    static func healthSnapshot() -> HealthCheckSnapshot {
        let now = Date()
        let watch = HealthSource(name: "Демонстрация", bundleIdentifier: "demo", productType: "Watch5,9",
                                 systemVersion: "10.6.2", deviceName: nil, deviceModel: nil, deviceHardware: nil)
        let series = HeartbeatSeriesInfo(id: UUID(), start: daysAgo(1), end: daysAgo(1).addingTimeInterval(60),
                                         reportedBeatCount: 60, source: watch)
        // Ровный пульс 60: интервал 1 с, последний удар на 59-й секунде.
        let beats = (0..<60).map { Heartbeat(timeSinceSeriesStart: Double($0), precededByGap: false) }
        func reading(_ days: Int, _ value: Double) -> HealthQuantityReading {
            HealthQuantityReading(start: daysAgo(days), end: daysAgo(days), value: value, source: watch)
        }
        return HealthCheckSnapshot(
            generatedAt: now, periodStart: now.addingTimeInterval(-HealthCheckLimits.period), periodEnd: now,
            appVersion: "демо", systemVersion: "демо",
            heartbeatSeries: .success([series]),
            beatSummaries: [series.id: .success(BeatIntervalSummary(beats: beats))],
            heartRateVariability: .success([reading(1, 48), reading(2, 52)]),
            restingHeartRate: .failure(HealthReadFailure(message: "пример ошибки чтения")),
            sleep: .success([]))
    }
}

/// Нужный экран и строка над ним, чтобы снимок не приняли за настоящий результат.
struct DemoRoot: View {
    let demo: DemoMode

    var body: some View {
        VStack(spacing: 0) {
            Text("Демонстрационные данные")
                .font(.footnote.weight(.semibold))
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(Theme.background)
            screen
        }
        .background(Theme.background)
    }

    @ViewBuilder
    private var screen: some View {
        switch demo.screen {
        case .onboarding: OnboardingScreen(setup: .both, profile: nil)
        case .onboardingProgram: OnboardingScreen(setup: .program, profile: DemoMode.profile)
        case .today, .todayOwn: RootTabView(initial: .today)
        case .readiness: NavigationStack { ReadinessScreen() }
        case .program: RootTabView(initial: .program)
        // Какой день, число и лист открыть, решает ProgramDemo по своим аргументам.
        case .day, .dayOwn: RootTabView(initial: .program)
        case .onboardingProfile: OnboardingScreen(setup: .profile, profile: nil)
        case .exercises: NavigationStack { ExercisesScreen() }
        case .exerciseNew: ExerciseForm(exercise: nil)
        case .exerciseEdit: ExerciseForm(exercise: DemoMode.curls)
        case .progress, .history: RootTabView(initial: .progress)
        case .record, .recordOwn: DemoRecord()
        case .profile: RootTabView(initial: .profile)
        case .health: NavigationStack { HealthScreen(model: HealthCheckModel(demoSnapshot: DemoMode.healthSnapshot())) }
        }
    }
}

private struct DemoRecord: View {
    @EnvironmentObject private var store: RecordsStore

    var body: some View {
        NavigationStack { RecordDetailScreen(folderName: store.records.first?.folderName ?? "") }
    }
}
#endif
