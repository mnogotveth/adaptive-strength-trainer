// Демонстрационные записи «Прогресса» и «Истории»: шесть недель тренировок с двумя
// облегчёнными днями. Аргументы: -demoRecords none|few|removed, -demoExercise <код>|curls,
// -demoDay light, -demoConfirm yes, -demoDetails yes. Экраны: -demoScreen progress|history|record.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

#if DEBUG
import Foundation

struct DemoProgress {
    /// nil: обычный запуск.
    static let current = DemoProgress(arguments: ProcessInfo.processInfo.arguments)

    /// Облегчённые дни присед и жим лёжа, дней назад.
    private static let lightDays = [28, 11]

    let path: [ProgressRoute]
    let exercise: String?
    let lightDay: Int?
    /// Сразу показать вопрос об удалении: касаться экрана при съёмке нечем.
    let isConfirming: Bool
    /// Технические подробности записи раскрыты.
    let showsDetails: Bool
    /// nil: обычный набор записей.
    let records: [Recording.SessionOverview]?

    private init?(arguments: [String]) {
        func value(_ key: String) -> String? {
            guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let screen = value("-demoScreen") else { return nil }
        path = screen == "history" ? [.history] : []
        exercise = value("-demoExercise").map { $0 == "curls" ? DemoMode.curls.code : $0 }
        lightDay = value("-demoDay") == "light"
            ? ExerciseProgress.dayNumber(DemoMode.daysAgo(Self.lightDays[1]), in: .current) : nil
        isConfirming = value("-demoConfirm") == "yes"
        showsDetails = value("-demoDetails") == "yes"
        records = switch value("-demoRecords") {
        case "none": []
        case "few": [Self.workout(2, squat: 80), Self.workout(6, squat: 77.5), Self.workout(9, squat: 60, plan: 77.5)]
        // Последняя запись со всеми пометками: разминка, недоделанный подход, удалённое движение.
        case "removed": [Self.workout(2, squat: 80, hasWarmup: true, isMotionRemoved: true)]
        default: nil
        }
    }

    /// Дни раньше круга программы (он начат 10 дней назад), поэтому «Сегодня» от них не меняется.
    static let earlierRecords: [Recording.SessionOverview] = {
        let a = [(11, 60.0, 77.5), (14, 77.5, 77.5), (18, 77.5, 77.5), (21, 75, 75), (25, 75, 75), (28, 55, 72.5),
                 (32, 72.5, 72.5), (35, 70, 70), (39, 70, 70), (42, 67.5, 67.5)]
        let b = [(16, 100.0), (23, 97.5), (30, 92.5), (37, 90)]
        let records = a.map { day, weight, plan in (day, workout(day, squat: weight, plan: plan)) }
            + b.map { day, weight in
                (day, DemoMode.record(daysAgo: day, sets: [(.deadlift, weight, 8, .oneOrTwo), (.deadlift, weight, 8, .zero),
                                                          (.overheadPress, 37.5, 8, .oneOrTwo), (DemoMode.curls, 10, 10, .oneOrTwo)],
                                      isComplete: true))
            }
        return records.sorted { $0.0 < $1.0 }.map(\.1)
    }()

    /// Присед и жим лёжа. Вес меньше планового значит облегчённый день. План едет через
    /// events.csv и читается тем же разбором, что и настоящий.
    private static func workout(_ daysAgo: Int, squat: Double, plan: Double? = nil, hasWarmup: Bool = false,
                                isMotionRemoved: Bool = false) -> Recording.SessionOverview {
        var sets: [(TrainingExercise, Double, Int, Recording.RepsInReserve)] = [
            (.squat, squat, 8, .threeOrMore), (.squat, squat, 8, .oneOrTwo), (.squat, squat, 8, .oneOrTwo),
            (.benchPress, squat - 17.5, 8, .oneOrTwo), (.benchPress, squat - 17.5, 8, .zero),
        ]
        if hasWarmup {
            sets.insert((.squat, 40, 10, .threeOrMore), at: 0)
            sets[sets.count - 1].2 = 6
        }
        let day = UUID().uuidString
        let events = sets.indices.map { index in
            let planned = (plan ?? squat) - (sets[index].0 == .squat ? 0 : 17.5)
            let detail = hasWarmup && index == 0 ? "set=1;kind=warmup;day=\(day)"
                : "set=\(index + 1);kind=work;day=\(day);target_reps=8;target_rir=1-2;weight=\(sets[index].1);plan_weight=\(planned)"
            return Recording.EventRow(t: Double(index) * 180 + 60, kind: .setPlan, detail: detail)
        }
        let removed = try? JSONEncoder().encode(Recording.RemovedMotion(motionBytes: 9_500_000, removedAt: ""))
        return DemoMode.record(daysAgo: daysAgo, sets: sets, isComplete: true, eventsData: Recording.csvData(events),
                               removedMotionData: isMotionRemoved ? removed : nil)
    }
}
#endif
