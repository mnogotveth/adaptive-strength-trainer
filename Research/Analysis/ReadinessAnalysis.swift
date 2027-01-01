import Foundation

// Тема 2: связана ли готовность с результатом тренировки (п. 3.3).
//
// Ловушка: в жёлтый и красный день приложение само снижает вес. Сравнить готовность с весом
// значит найти собственное правило, поэтому берётся только первый рабочий подход с непониженным весом.

/// Причины, по которым тренировка не входит, в порядке проверки.
enum WorkoutExclusion: String, CaseIterable, Sendable {
    case noEvents = "нет целых событий"
    case noReadiness = "нет события готовности или отклонения вариабельности"
    case secondOfDay = "вторая тренировка за день"
    case noExercises = "не осталось ни одного упражнения"
}

/// Причины, по которым упражнение в тренировке не входит.
enum ExerciseExclusion: String, CaseIterable, Sendable {
    case custom = "своё упражнение"
    case noWorkSet = "нет рабочего подхода по плану"
    case lightened = "первый рабочий подход облегчён"
    case noData = "нет отметки, веса или повторений"
    case rare = "упражнение осталось меньше чем в 6 тренировках"
}

struct ReadinessUnit: Sendable {
    var sessionIndex: Int
    var exercise: String
    var exclusion: ExerciseExclusion?
    /// Итог подхода q; есть у вошедших и у отсеянных за редкость.
    var quality: Double?
}

struct ReadinessWorkout: Sendable {
    var sessionIndex: Int
    var day: Int
    var readiness: Double?
    var zone: ReadinessZone?
    var exclusion: WorkoutExclusion?
    /// «Итог дня»: средний остаток от линии роста, %.
    var result: Double?
    /// Средний q без вычитания роста: только чтобы самотест видел, зачем вычитаем.
    var rawResult: Double?
    var exercises = 0
}

struct ReadinessTable: Sendable {
    /// По времени начала.
    var workouts: [ReadinessWorkout]
    var units: [ReadinessUnit]

    var included: [ReadinessWorkout] { workouts.filter { $0.exclusion == nil } }
}

struct ReadinessLinkResult: Sendable {
    var count: Int
    var rho: Double
    var pValue: Double
    var permutations: Int
    var effectiveCount: Double
    var interval: ClosedRange<Double>?

    /// Нужны оба условия: перестановки не учитывают память ряда, интервал учитывает.
    var isLinked: Bool {
        guard let interval else { return false }
        return pValue < 0.05 && !interval.contains(0)
    }
}

enum ReadinessLinkOutcome: Sendable {
    case insufficient([Requirement])
    case notConverged
    case computed(ReadinessLinkResult)
}

enum ReadinessAnalysis {
    static let minWorkouts = 20
    static let minWorkoutsPerExercise = 6

    /// Итог подхода: формула Эпли в логарифме, разница в 1 это около 1 % силы. Потолка
    /// в 10 повторений нет намеренно: с ним выпадали бы именно удачные дни.
    static func quality(weightKg: Double, reps: Int, reserve: Recording.RepsInReserve) -> Double {
        100 * log(weightKg * (1 + Double(reps + reserve.minReps) / 30))
    }

    static func table(_ sessions: [ResearchSession]) -> ReadinessTable {
        var workouts: [ReadinessWorkout] = []
        var units: [ReadinessUnit] = []
        var days: Set<Int> = []
        let order = sessions.indices.sorted {
            (sessions[$0].start, sessions[$0].folder) < (sessions[$1].start, sessions[$1].folder)
        }
        for index in order {
            let session = sessions[index]
            var workout = ReadinessWorkout(sessionIndex: index, day: session.day,
                                           readiness: session.readiness?.hrvDeviationSD,
                                           zone: session.readiness?.zone)
            // День занимает первая по времени тренировка, каким бы ни был её результат:
            // вторая идёт уже уставшим. Запись без подходов (случайный запуск) день не занимает.
            let isSecond = days.contains(session.day)
            if !session.sets.isEmpty { days.insert(session.day) }
            if !session.hasEvents {
                workout.exclusion = .noEvents
            } else if workout.readiness == nil {
                workout.exclusion = .noReadiness
            } else if isSecond {
                workout.exclusion = .secondOfDay
            } else {
                let sets = session.sets.sorted { $0.row.setNumber < $1.row.setNumber }
                var seen: Set<String> = []
                for code in sets.map(\.row.exercise) where seen.insert(code).inserted {
                    var unit = ReadinessUnit(sessionIndex: index, exercise: code)
                    judge(&unit, sets.filter { $0.row.exercise == code })
                    units.append(unit)
                }
            }
            workouts.append(workout)
        }

        var counts: [String: Int] = [:]
        for unit in units where unit.exclusion == nil { counts[unit.exercise, default: 0] += 1 }
        for i in units.indices where units[i].exclusion == nil && counts[units[i].exercise, default: 0] < minWorkoutsPerExercise {
            units[i].exclusion = .rare
        }

        // Рост силы: у каждого упражнения своя прямая по дням, дальше работают остатки.
        var dayOf: [Int: Int] = [:]
        for workout in workouts { dayOf[workout.sessionIndex] = workout.day }
        var residuals: [Int: [Double]] = [:]
        var raw: [Int: [Double]] = [:]
        for code in Set(units.map(\.exercise)).sorted() {
            let own = units.filter { $0.exercise == code && $0.exclusion == nil }
            let qualities = own.compactMap(\.quality)
            guard let rest = ResearchStatistics.linearResiduals(
                x: own.map { Double(dayOf[$0.sessionIndex] ?? 0) }, y: qualities) else { continue }
            for (i, unit) in own.enumerated() {
                residuals[unit.sessionIndex, default: []].append(rest[i])
                raw[unit.sessionIndex, default: []].append(qualities[i])
            }
        }
        for i in workouts.indices where workouts[i].exclusion == nil {
            let values = residuals[workouts[i].sessionIndex] ?? []
            guard !values.isEmpty else {
                workouts[i].exclusion = .noExercises
                continue
            }
            workouts[i].exercises = values.count
            workouts[i].result = values.reduce(0, +) / Double(values.count)
            workouts[i].rawResult = (raw[workouts[i].sessionIndex] ?? []).reduce(0, +) / Double(values.count)
        }
        return ReadinessTable(workouts: workouts, units: units)
    }

    private static func judge(_ unit: inout ReadinessUnit, _ sets: [ResearchSet]) {
        guard Recording.isKnownExercise(unit.exercise) else {
            unit.exclusion = .custom
            return
        }
        // Только первый: дальше вес меняют советы и усталость. Второй вместо него не берём.
        guard let first = sets.first(where: { $0.plan?.kind == .work }), let plan = first.plan else {
            unit.exclusion = .noWorkSet
            return
        }
        if plan.isLightDay, let weight = first.row.weightKg, let planned = plan.planWeightKg, weight < planned {
            unit.exclusion = .lightened
            return
        }
        guard let mark = first.row.rir, let weight = first.row.weightKg, weight > 0,
              let reps = first.row.repsActual, reps > 0 else {
            unit.exclusion = .noData
            return
        }
        unit.quality = quality(weightKg: weight, reps: reps, reserve: mark)
    }

    static func analyze(_ sessions: [ResearchSession], permutations: Int, seed: UInt64) -> ReadinessLinkOutcome {
        analyze(table(sessions), permutations: permutations, seed: seed)
    }

    static func analyze(_ table: ReadinessTable, permutations: Int, seed: UInt64) -> ReadinessLinkOutcome {
        let workouts = table.included
        guard workouts.count >= minWorkouts else {
            return .insufficient([Requirement(name: "тренировок", have: Double(workouts.count),
                                              need: Double(minWorkouts))])
        }
        var readiness = workouts.compactMap(\.readiness)
        let results = workouts.compactMap(\.result)
        guard let rho = ResearchStatistics.spearman(readiness, results) else { return .notConverged }
        let effective = ResearchStatistics.effectiveCount(
            n: workouts.count, r1: ResearchStatistics.lagOneAutocorrelation(readiness),
            r2: ResearchStatistics.lagOneAutocorrelation(results))
        var random = SeededRandom(seed: seed)
        var atLeast = 0
        for _ in 0..<permutations {
            ResearchStatistics.shuffle(&readiness, using: &random)
            // Двусторонний; 1e-12 чтобы равное значение не потерялось из-за округления.
            if let other = ResearchStatistics.spearman(readiness, results), abs(other) >= abs(rho) - 1e-12 {
                atLeast += 1
            }
        }
        return .computed(ReadinessLinkResult(
            count: workouts.count, rho: rho, pValue: Double(atLeast + 1) / Double(permutations + 1),
            permutations: permutations, effectiveCount: effective,
            interval: ResearchStatistics.spearmanInterval(rho: rho, effectiveCount: effective)))
    }

    static func conclusion(_ result: ReadinessLinkResult) -> String {
        guard result.isLinked else { return "связь не обнаружена; это не доказывает, что её нет" }
        return result.rho > 0
            ? "связь есть, положительная: в дни с вариабельностью выше своей нормы результат выше своей линии"
            : "связь есть, отрицательная: в дни с вариабельностью выше своей нормы результат ниже своей линии"
    }
}
