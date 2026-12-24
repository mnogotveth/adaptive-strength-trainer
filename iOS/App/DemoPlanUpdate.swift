// Демонстрация блока «План обновлён»: -demoPlanUpdate raise | lower | reps | tired | step | two | days.
// Подходы придуманы, а изменение плана получается настоящим расчётом (PlanUpdate).
// Отдельным файлом, а не в DemoMode: это целая тренировка с заданием на каждый подход.

#if DEBUG
import Foundation

enum DemoPlanUpdate: String {
    /// tired: пустой гриф, «0» в каждом подходе, повторения те, что просили часы.
    /// step: третье повышение подряд с пустого грифа, повторения превращаются в вес.
    /// days: две тренировки, пришедшие разом, изменения в двух днях.
    case raise, lower, reps, tired, step, two, days

    private static var current: DemoPlanUpdate? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-demoPlanUpdate"), index + 1 < arguments.count else { return nil }
        return DemoPlanUpdate(rawValue: arguments[index + 1])
    }

    private typealias Answer = (reps: Int?, rir: Recording.RepsInReserve)
    private static let easy: Answer = (8, .threeOrMore)
    private static let hard: Answer = (4, .zero)
    private static let asAsked: Answer = (nil, .zero)

    @MainActor
    static func apply(to store: PlanStore) -> PlanStore {
        guard let demo = current, var program = store.program else { return store }
        if demo == .reps || demo == .tired || demo == .step {
            program.days[0].exercises[1].planWeightKg = TrainingProgram.startWeightKg
            store.saveProgram(program)
        }
        // На минуту новее последней демонстрационной записи: те план уже не меняют.
        let start = Date().addingTimeInterval(-2 * 86_400 + 60)
        store.applyRecords([], now: start.addingTimeInterval(-60))
        let squat = TrainingExercise.squat.code, bench = TrainingExercise.benchPress.code
        switch demo {
        case .raise: store.applyRecords([record(program.days[0], start, [squat: easy])], now: Date())
        case .lower: store.applyRecords([record(program.days[0], start, [bench: hard])], now: Date())
        case .reps: store.applyRecords([record(program.days[0], start, [bench: easy])], now: Date())
        case .tired: store.applyRecords([record(program.days[0], start, [bench: asAsked])], now: Date())
        case .two: store.applyRecords([record(program.days[0], start, [squat: easy, bench: hard])], now: Date())
        case .step:
            for hour in 0..<3 {
                guard let day = store.program?.days[0] else { return store }
                let answer = Answer(day.exercises[1].reps, .threeOrMore)
                store.applyRecords([record(day, start.addingTimeInterval(Double(hour) * 3600), [bench: answer])], now: Date())
            }
        case .days:
            let own = program.days[2].exercises.map(\.exercise.code)
            store.applyRecords([record(program.days[0], start, [squat: easy, bench: hard]),
                                record(program.days[2], start.addingTimeInterval(3600), [own[0]: easy, own[1]: hard, own[2]: easy])],
                               now: Date())
        }
        return store
    }

    /// Тренировка по дню программы. Чего нет в ответах, сделано ровно по плану.
    private static func record(_ day: TrainingDay, _ start: Date, _ answers: [String: Answer]) -> Recording.SessionOverview {
        var guide = WatchFlow.WorkoutGuide(assignment: DayAssignment.make(day: day, readiness: .notCalculated, now: start))
        var rows: [Recording.SetRow] = []
        var events: [Recording.EventRow] = []
        for item in day.exercises {
            let answer = answers[item.exercise.code] ?? (item.reps, .oneOrTwo)
            for _ in 0..<item.sets {
                let number = rows.count + 1, time = Double(number) * 180
                guide.select(exercise: item.exercise)
                let reps = answer.reps ?? guide.target?.reps ?? item.reps
                events.append(Recording.EventRow(t: time, kind: .setPlan, detail: guide.planDetail(setNumber: number) ?? ""))
                rows.append(Recording.SetRow(setNumber: number, exercise: item.exercise.code, weightKg: item.planWeightKg,
                                             tStart: time, tEnd: time + 35, repsCounted: nil, repsActual: reps, rir: answer.rir))
                guide.setSaved(WatchFlow.SetLabel(exercise: item.exercise, weightStep: item.exercise.weightGrid.step(kg: item.planWeightKg),
                                                  reps: reps, rir: answer.rir))
            }
        }
        let id = UUID()
        let folder = Recording.sessionFolderName(start: start, sessionID: id, timeZone: .current)
        let sets = Recording.csvData(rows), plans = Recording.csvData(events)
        let meta = Recording.Meta(formatVersion: Recording.formatVersion, sessionID: id, folderName: folder,
                                  timeZoneIdentifier: TimeZone.current.identifier,
                                  startAnchor: Recording.ClockAnchor(date: start, systemUptime: 1000),
                                  requestedMotionHz: 100, files: [])
        return Recording.sessionOverview(folderName: folder, metaData: try? Recording.encodeMeta(meta), setsData: sets, eventsData: plans,
                                         files: [Recording.FileName.sets: sets.count, Recording.FileName.events: plans.count])
    }
}
#endif
