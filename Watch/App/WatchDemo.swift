// Демонстрационный режим часов для снимков: экран открывается аргументом -demoScreen, данные
// только в памяти. Диск, связь с iPhone, HealthKit и датчики не трогаются.
// Ещё два аргумента: -demoDim on (рука опущена, экран притушен) и -demoAnchor bottom
// (экран прокручен вниз).
// Весь файл под #if DEBUG: в сборке Release этого режима нет.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

#if DEBUG
import SwiftUI

struct WatchDemo {
    enum Screen: String {
        case start, startOutdated, startUsed, startNone, ready, readyFree, change, set, setSlow, label
        case rest, restNoPulse, restDone, planDone, summary
        /// Самые длинные строки, которые бывают на экране: проверка вёрстки.
        case startLong, readyLong, setLong, labelLong, restLong
        /// Отдых перед другим упражнением и отдых с пульсом вместо строки о темпе.
        case restNext, restPulse
        /// Предупреждение на каждом экране, где оно бывает.
        case readyWarning, restWarning, restPulseWarning, restDoneWarning
        /// Облегчённый день: пометка на старте и вес, который не вырос после «3+».
        case startLight, startRed, restLight
        /// Свои упражнения: гантели, тренажёр и свой вес. «Body» это подтягивания.
        case startOwn, readyOwn, readyBody, changeOwn, setOwn, labelOwn, labelBody, restOwn, restBody
        /// Задание без показателей утра: норма ещё набирается или на iPhone старое приложение.
        case startNoMarks
        /// Пульса покоя за ночь нет, в норме набраны не все показатели.
        case startPartial
        /// Датчика движения нет, пульс пропадал, отдых кончился раньше максимума по пульсу,
        /// следующее упражнение другое.
        case setNoMotion, restGap, restDonePulse, restDoneNext
        case confirmEnd, confirmDiscard, summaryFailed
    }

    // Коды создаются один раз за запуск, как и в настоящем справочнике.
    private static let curls = TrainingExercise.custom(name: "Сгибания с гантелями", equipment: .dumbbell)
    private static let pulldown = TrainingExercise.custom(name: "Тяга верхнего блока", equipment: .machine)
    private static let pullUps = TrainingExercise.custom(name: "Подтягивания", equipment: .bodyweight)

    let screen: Screen
    let isDimmed: Bool
    let anchor: UnitPoint?

    /// nil: обычный запуск. Опечатка в значении тоже обычный запуск, а не экран наугад.
    static let current = WatchDemo(arguments: ProcessInfo.processInfo.arguments)

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: "-demoScreen"), index + 1 < arguments.count,
              let screen = Screen(rawValue: arguments[index + 1]) else { return nil }
        self.screen = screen
        func has(_ key: String, _ value: String) -> Bool {
            arguments.firstIndex(of: key).map { $0 + 1 < arguments.count && arguments[$0 + 1] == value } ?? false
        }
        isDimmed = has("-demoDim", "on")
        anchor = has("-demoAnchor", "bottom") ? .bottom : nil
    }

    // MARK: - Задание

    private static func exercise(_ exercise: TrainingExercise, sets: Int = 3, reps: Int = 8, plan: Double,
                                 today: Double? = nil) -> AssignedExercise {
        AssignedExercise(exercise: exercise, sets: sets, reps: reps, targetReserve: .oneOrTwo,
                         planWeightKg: plan, weightKg: today ?? plan)
    }

    private var assignment: DayAssignment {
        var result = DayAssignment(createdAt: Date(), dayID: UUID(), dayTitle: "День А", readinessZone: "green",
                                   readinessMultiplier: 1,
                                   exercises: [Self.exercise(.squat, plan: 60), Self.exercise(.benchPress, plan: 45)])
        result.customExercises = [Self.curls, Self.pulldown, Self.pullUps]
        result.readinessMarks = marks
        switch screen {
        case .startNoMarks:
            result.readinessZone = nil
        case .startOwn, .readyOwn, .changeOwn, .setOwn, .labelOwn, .restOwn:
            result.dayTitle = "День В"
            result.exercises = [Self.exercise(Self.curls, plan: 12), Self.exercise(Self.pulldown, plan: 40),
                                Self.exercise(Self.pullUps, plan: 0)]
        case .readyBody, .labelBody, .restBody:
            result.dayTitle = "День В"
            result.exercises = [Self.exercise(Self.pullUps, plan: 10), Self.exercise(Self.curls, plan: 12)]
        case .startOutdated:
            result.createdAt = Date().addingTimeInterval(-10 * 86_400)
        case .startLong:
            // Жёлтая зона, веса это план · 0,75 до ближайшей ступени. Красной здесь быть не может:
            // один повышенный пульс опускает зону на одну ступень.
            result.dayTitle = "Тяжёлый день на всё тело"
            result.readinessZone = "yellow"
            result.readinessMultiplier = 0.75
            result.exercises = [Self.exercise(.deadlift, reps: 12, plan: 137.5, today: 102.5),
                                Self.exercise(.squat, plan: 135, today: 100),
                                Self.exercise(.benchPress, plan: 82.5, today: 62.5),
                                Self.exercise(.overheadPress, plan: 57.5, today: 42.5)]
        case .restLong:
            // Тяжёлый подход: отсчёт от 5 минут. Обычный день, чтобы совет изменил вес.
            result.exercises = [Self.exercise(.deadlift, reps: 4, plan: 107.5)]
        case .startLight, .restLight:
            // Жёлтая зона: 80 · 0,75 = 60 ровно, 50 · 0,75 = 37,5 ровно.
            result.readinessZone = "yellow"
            result.readinessMultiplier = 0.75
            result.exercises = [Self.exercise(.squat, plan: 80, today: 60), Self.exercise(.benchPress, plan: 50, today: 37.5)]
        case .startRed:
            // Красная зона: 80 · 0,5 = 40 ровно, 50 · 0,5 = 25 ровно.
            result.readinessZone = "red"
            result.readinessMultiplier = 0.5
            result.exercises = [Self.exercise(.squat, plan: 80, today: 40), Self.exercise(.benchPress, plan: 50, today: 25)]
        case .readyLong, .setLong, .labelLong:
            // Жёлтая зона: 137,5 · 0,75 = 103,1, ближайшая ступень 102,5.
            result.readinessZone = "yellow"
            result.readinessMultiplier = 0.75
            result.exercises = [Self.exercise(.deadlift, reps: 12, plan: 137.5, today: 102.5)]
        default:
            break
        }
        return result
    }

    /// Показатели утра под зону каждого экрана: места из настоящих отклонений.
    private var marks: ReadinessMarks {
        func mark(_ metric: ReadinessMetric, _ position: Double, _ level: ReadinessMark.Level = .normal) -> ReadinessMark {
            ReadinessMark(metric: metric, position: position, level: level)
        }
        switch screen {
        case .startLight:
            return ReadinessMarks(marks: [mark(.variability, -0.3), mark(.restingHeartRate, 0.4), mark(.sleep, -1.5, .low)],
                                  reason: "короткая ночь, 5 ч 30 мин")
        case .startRed:
            return ReadinessMarks(marks: [mark(.variability, -2.6, .far), mark(.restingHeartRate, 1.6, .low), mark(.sleep, -2.4, .low)],
                                  reason: "выпали все три показателя")
        case .startPartial:
            return ReadinessMarks(marks: [mark(.variability, 0.2), mark(.sleep, -0.5)], reason: "сон 6 ч 30 мин, меньше 7 ч")
        case .startLong:
            // Самая широкая причина, кружки почти на самых краях. Сон 6 ч 6 мин: ровно 6 ч уже недосып.
            return ReadinessMarks(marks: [mark(.variability, 1), mark(.restingHeartRate, 3, .low), mark(.sleep, -0.9)],
                                  reason: "пульс покоя выше обычного")
        default:
            return ReadinessMarks(marks: [mark(.variability, 0.5), mark(.restingHeartRate, -0.2), mark(.sleep, 0.6)],
                                  reason: "все показатели в норме")
        }
    }

    @MainActor
    func makeAssignments() -> AssignmentStore {
        switch screen {
        case .startNone: return AssignmentStore(demo: nil)
        case .startUsed:
            let assignment = assignment
            return AssignmentStore(demo: assignment, used: UsedAssignment(dayID: assignment.dayID, date: Date()))
        default: return AssignmentStore(demo: assignment)
        }
    }

    // MARK: - Тренировка

    /// Ход тренировки получается настоящими подходами, а не подставляется.
    private var guide: WatchFlow.WorkoutGuide {
        var guide = WatchFlow.WorkoutGuide(assignment: screen == .readyFree ? nil : assignment)
        func save(_ count: Int, _ rir: Recording.RepsInReserve) {
            for _ in 0..<count {
                guide.setSaved(WatchFlow.SetLabel(exercise: guide.exercise, weightStep: guide.weightStep,
                                                  reps: guide.target?.reps ?? 8, rir: rir))
            }
        }
        switch screen {
        case .rest, .restNoPulse, .restDone, .restWarning, .restDoneWarning, .restLight, .restOwn, .restGap, .restDonePulse, .confirmEnd, .confirmDiscard,
             .set, .setSlow, .setNoMotion, .label, .restLong: save(1, screen == .restLong ? .zero : .threeOrMore)
        case .restPulse, .restPulseWarning: save(1, .zero)
        case .restNext, .restDoneNext: save(3, .oneOrTwo)
        case .planDone: save(6, .oneOrTwo)
        case .summary, .summaryFailed: save(5, .oneOrTwo)
        case .restBody:
            // 5 из 8 до отказа: у своего веса снижаются повторения, а не груз.
            guide.setSaved(WatchFlow.SetLabel(exercise: guide.exercise, weightStep: guide.weightStep, reps: 5, rir: .zero))
        case .change: guide.isWarmup = true
        default: break
        }
        return guide
    }

    /// Сколько секунд отдыха уже прошло на снимке.
    private var restElapsed: Double {
        switch screen {
        case .restLong: 96
        case .restDone, .restDoneWarning, .restDoneNext: 125
        case .restDonePulse: 80
        default: 45
        }
    }

    /// Отдых настоящим таймером: пульс 80 до подхода, 140 в нём, затем спад к 95.
    private var rest: (state: WatchFlow.RestState, pulse: WatchFlow.RestPulseTrace)? {
        guard screen.rawValue.hasPrefix("rest"), let window = guide.restWindow() else { return nil }
        let start = 970.0
        var timer = WatchFlow.RestTimer()
        var trace = WatchFlow.RestPulseTrace(startedAt: start, window: window)
        // У «restDone» отдых кончает время, у «restDonePulse» пульс.
        let hasPulse = screen != .restNoPulse && screen != .restDone
        if hasPulse { timer.addHeartRate(bpm: 80, t: 900) }
        timer.setStarted(t: 930)
        if hasPulse { timer.addHeartRate(bpm: 140, t: 965) }
        timer.setEnded(t: start, window: window)
        for second in stride(from: 3.0, through: restElapsed, by: 5) where hasPulse {
            if screen == .restGap, (10...30).contains(second) { continue }
            timer.addHeartRate(bpm: Self.heartRate(second), t: start + second)
            trace.add(bpm: Self.heartRate(second), t: start + second)
            _ = timer.tick(t: start + second)
        }
        _ = timer.tick(t: start + restElapsed)
        return timer.state.map { ($0, trace) }
    }

    /// Спад по экспоненте с мелкой волной: ровной кривой у настоящего пульса не бывает.
    private static func heartRate(_ second: Double) -> Double {
        (95 + 45 * exp(-second / 60) + 1.5 * sin(second / 4)).rounded()
    }

    private var phase: WatchFlow.Phase {
        switch screen {
        case .start, .startOutdated, .startUsed, .startNone, .startLong, .startLight, .startRed, .startOwn, .startNoMarks, .startPartial: .notStarted
        case .set, .setSlow, .setLong, .setOwn, .setNoMotion: .inSet
        case .label, .labelLong, .labelOwn, .labelBody, .confirmDiscard: .labeling
        case .summary, .summaryFailed: .finished
        default: .betweenSets
        }
    }

    @MainActor
    func makeController() -> WorkoutController {
        let guide = guide
        let rest = rest
        // Отдых идёт с 970-й секунды; «План выполнен» показывает длительность всей тренировки.
        let startOffset = rest == nil ? (screen == .planDone ? -3120 : -985) : -970 - restElapsed
        let done = guide.progress?.done ?? 0
        let isLong = screen == .setLong || screen == .labelLong
        let reps = isLong ? 12 : 6
        // У «setSlow» темп сильно упал, и по экрану этого быть не видно: снимок доказывает,
        // что во время подхода подсказки нет.
        let isSlow = [Screen.setSlow, .rest, .restWarning, .restLong, .restNext, .planDone].contains(screen)
        let snapshot = WatchFlow.Snapshot(
            phase: phase, setNumber: done + (phase == .inSet || phase == .labeling ? 1 : 0), savedSetCount: done,
            repCount: phase == .inSet && guide.exercise.base != nil ? reps : 0,
            currentExercise: phase == .inSet || phase == .labeling ? guide.exercise : nil,
            lastExercise: screen == .restNext || screen == .restDoneNext ? .squat : guide.exercise,
            lastHeartRateBpm: screen == .restNoPulse ? nil : rest?.pulse.points.last?.bpm ?? 128,
            // Снимок стоит на месте: замер всегда «только что».
            lastHeartRateAt: .infinity, writeFailure: nil,
            lastSetTempo: isSlow ? .strongSlowing : nil, rest: rest?.state, restPulse: rest?.pulse,
            // Тренировка начата 985 с назад, подход 25 с назад.
            setStartedAt: phase == .inSet ? 960 : nil)
        let draft = WatchFlow.SetDraft(setNumber: done + 1, countedExercise: guide.exercise,
                                       countedReps: guide.exercise.base == nil ? nil : isLong ? 12 : 8, lastWeightSteps: [:])
        let summary = WatchFlow.SessionSummary(
            folderName: Self.folderName, folderURL: URL(fileURLWithPath: "/dev/null"), setCount: done,
            durationS: 2712, totalBytes: 21_400_000, meanMotionRateHz: 99.8,
            writeFailure: screen == .summaryFailed ? "motion.csv: на часах закончилось место" : nil)
        return WorkoutController(
            demo: snapshot, guide: guide, startDate: Date().addingTimeInterval(startOffset),
            draft: phase == .labeling ? guide.draft(from: draft) : nil,
            summary: phase == .finished ? summary : nil,
            warning: screen.rawValue.hasSuffix("Warning") ? WorkoutController.noWorkoutWarning : nil,
            isMotionAvailable: screen != .setNoMotion)
    }

    private static let folderName = "2026-12-12_18-30-00_demo"

    @MainActor
    func makeSender(_ assignments: AssignmentStore) -> SessionSender {
        let plan = Transfer.SendPlan(toSend: [], inFlight: ["motion.csv"], unavailable: [],
                                     status: .inProgress(deliveredFiles: 4, totalFiles: 5, remainingBytes: 21_000_000))
        return SessionSender(demoPlans: phase == .finished ? [Self.folderName: plan] : [:], assignments: assignments)
    }
}

/// Нужный экран и пометка, чтобы снимок не приняли за настоящий результат. Пометка лежит
/// поверх полосы с часами и места у экрана не отнимает.
struct WatchDemoRoot: View {
    let demo: WatchDemo
    let controller: WorkoutController
    let sender: SessionSender
    let assignments: AssignmentStore

    var body: some View {
        screen
            // Настоящий лист, а не его содержимое: у листа своя полоса сверху.
            .sheet(isPresented: .constant(demo.screen == .change || demo.screen == .changeOwn)) {
                ChangeSetSheet(controller: controller)
                    .overlay(alignment: .top) { mark }
                    .presentationBackground(.black)
            }
            .overlay(alignment: .top) { mark }
            .defaultScrollAnchor(demo.anchor)
    }

    /// Вопросы открываются нажатием, поэтому для снимка они заданы заранее.
    @ViewBuilder
    private var screen: some View {
        switch demo.screen {
        // Признак погасшего экрана NavigationStack внутрь не пропускает: он ставится под ним.
        case _ where demo.isDimmed:
            NavigationStack {
                CurrentScreen(controller: controller, sender: sender, assignments: assignments)
                    .environment(\.isLuminanceReduced, true)
            }
        case .confirmEnd: NavigationStack { BetweenSetsScreen(controller: controller, isConfirmingEnd: true) }
        case .confirmDiscard: NavigationStack { SetLabelScreen(controller: controller, isConfirmingDiscard: true) }
        default: WorkoutScreens(controller: controller, sender: sender, assignments: assignments)
        }
    }

    private var mark: some View {
        Text("Демо")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}
#endif
