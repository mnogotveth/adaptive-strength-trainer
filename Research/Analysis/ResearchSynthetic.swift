import Foundation

// Синтетика с известным ответом: для `research.sh --demo` и самотеста.

enum ResearchSynthetic {
    /// Настройки набора тренировок. По умолчанию: связи готовности с силой нет.
    struct Options: Sendable {
        var workouts = 40
        /// Насколько одно SD готовности меняет вес (доля).
        var readinessEffect = 0.0
        /// Жёлтые и красные дни снижают вес, как приложение.
        var lightDays = false
        /// Готовность растёт со временем (вместе с силой), а не случайна.
        var readinessTrend = false
    }

    /// Средние признаки для отметок «0», «1-2», «3+».
    static let slowdownMeans = [0.30, 0.15, 0.05]
    static let pulseMeans = [30.0, 22.0, 15.0]
    private static let shifts: [(Double, Double)] = [(0, 0), (0.05, -5), (-0.02, 4), (0.03, 2)]
    private static let bases = [100.0, 80, 120, 50]

    private static func level(_ slowdown: Double) -> TempoLevel {
        let parameters = TempoParameters.default
        return slowdown >= parameters.strongThreshold ? .strongSlowing
            : slowdown >= parameters.slowingThreshold ? .slowing : .steady
    }

    private static func label(_ random: inout SeededRandom) -> Int {
        let u = Double.random(in: 0..<1, using: &random)
        return u < 0.3 ? 0 : u < 0.7 ? 1 : 2
    }

    /// Строки модели: 12 тренировок по 9 подходов, три упражнения из четырёх по кругу.
    static func reserveRows(seed: UInt64, linked: Bool, workouts: Int = 12) -> [ReserveRow] {
        var random = SeededRandom(seed: seed)
        var rows: [ReserveRow] = []
        for workout in 0..<workouts {
            for place in 0..<3 {
                let exercise = (workout + place) % 4
                for _ in 0..<3 {
                    let label = label(&random)
                    let source = linked ? label : 1
                    let slowdown = slowdownMeans[source] + shifts[exercise].0 + random.gaussian(sigma: 0.06)
                    let pulse = pulseMeans[source] + shifts[exercise].1 + random.gaussian(sigma: 8)
                    let rule = level(slowdown)
                    rows.append(ReserveRow(sessionID: "t\(workout)", exercise: Recording.knownExerciseCodes[exercise],
                                           features: [slowdown, pulse], label: label,
                                           ruleLabel: rule == .strongSlowing ? 0 : rule == .slowing ? 1 : 2))
                }
            }
        }
        return rows
    }

    /// Ловушка «узнать день»: признаки это сдвиг дня и немного шума, отметка одна на день
    /// и от сдвига не зависит. Связи нет по построению.
    static func dayLeakRows(seed: UInt64) -> [ReserveRow] {
        var random = SeededRandom(seed: seed)
        var rows: [ReserveRow] = []
        // Каждая отметка хотя бы в двух днях: иначе, убрав один день, модель остаётся без
        // класса и оценить нечего.
        var labels: [Int] = []
        repeat {
            labels = (0..<12).map { _ in label(&random) }
        } while (0..<3).contains { mark in labels.filter { $0 == mark }.count < 2 }
        for workout in 0..<12 {
            let shift = (random.gaussian(sigma: 0.1), random.gaussian(sigma: 8))
            let label = labels[workout]
            for place in 0..<3 {
                let exercise = (workout + place) % 4
                for _ in 0..<3 {
                    let slowdown = shift.0 + random.gaussian(sigma: 0.02)
                    let pulse = shift.1 + random.gaussian(sigma: 1.6)
                    rows.append(ReserveRow(sessionID: "t\(workout)", exercise: Recording.knownExerciseCodes[exercise],
                                           features: [slowdown, pulse], label: label))
                }
            }
        }
        return rows
    }

    /// Темп подхода с заданным замедлением, 5 повторений.
    static func tempo(slowdown: Double, reps: Int = 5) -> TempoAnalysis {
        let intervals = (0..<(reps - 1)).map {
            TempoInterval(duration: $0 < reps - 3 ? 2.5 : 2.5 * (1 + slowdown),
                          slowdown: $0 < reps - 3 ? 0 : slowdown, isGap: false,
                          level: $0 < reps - 3 ? .steady : level(slowdown))
        }
        return TempoAnalysis(repCount: reps, droppedMarkCount: 0, intervals: intervals, referenceInterval: 2.5,
                             lastSlowdown: slowdown, lastTwoMeanSlowdown: slowdown,
                             confirmedLevel: level(slowdown), gapCount: 0)
    }

    static func sessions(seed: UInt64, options: Options = Options()) -> [ResearchSession] {
        var random = SeededRandom(seed: seed)
        var day = 0
        var result: [ResearchSession] = []
        let dayID = UUID(uuidString: "00000000-0000-0000-0000-000000000122")!
        for index in 0..<options.workouts {
            if index > 0 { day += Int.random(in: 2...3, using: &random) }
            let readiness = options.readinessTrend
                ? 0.05 * Double(index) + random.gaussian(sigma: 0.5) : random.gaussian()
            var zone = ReadinessZone.green
            var multiplier = 1.0
            if options.lightDays {
                if readiness < -1.5 {
                    (zone, multiplier) = (.red, 0.5)
                } else if readiness < -0.5 {
                    (zone, multiplier) = (.yellow, 0.75)
                }
            }
            var sets: [ResearchSet] = []
            for exercise in 0..<3 {
                let planned = bases[exercise] * (1 + 0.002 * Double(day))
                    * (1 + options.readinessEffect * readiness + random.gaussian(sigma: 0.03))
                let weight = planned * multiplier
                let number = exercise + 1
                var detail = "set=\(number);kind=work;day=\(dayID.uuidString);target_reps=5;target_rir=1-2;"
                detail += "weight=\(weight);plan_weight=\(planned)"
                if multiplier < 1 { detail += ";light=1" }
                let row = Recording.SetRow(setNumber: number, exercise: Recording.knownExerciseCodes[exercise],
                                           weightKg: weight, tStart: Double(number) * 200,
                                           tEnd: Double(number) * 200 + 20,
                                           repsCounted: 5, repsActual: 5, rir: .oneOrTwo)
                sets.append(ResearchSet(row: row, plan: Recording.SetPlan(detail: detail),
                                        motion: .unavailable, pulseRise: nil))
            }
            result.append(ResearchSession(
                folder: "synthetic-\(index + 100)", sessionID: uuid(index),
                start: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400), timeZoneIdentifier: "GMT",
                appVersion: "синтетика", hasEvents: true, hasMotion: true, hasHeartRate: true, sets: sets,
                readiness: Recording.ReadinessStamp(zone: zone, multiplier: multiplier, hrvDeviationSD: readiness),
                pulseGaps: [5, 5, 5]))
        }
        return result
    }

    private static func uuid(_ index: Int) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = UInt8(truncatingIfNeeded: index >> 8)
        bytes[1] = UInt8(truncatingIfNeeded: index)
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Набор для показа отчёта: обе темы набирают минимум, есть и исключённые.
    static func demoDataset() -> ResearchDataset {
        var sessions = sessions(seed: 122, options: Options(workouts: 24, readinessEffect: 0.03))
        var random = SeededRandom(seed: 5)
        for i in sessions.indices {
            var sets: [ResearchSet] = []
            for (exercise, base) in sessions[i].sets.enumerated() {
                for repeatIndex in 0..<3 {
                    let label = label(&random)
                    var set = base
                    set.row.setNumber = exercise * 3 + repeatIndex + 1
                    set.plan?.setNumber = set.row.setNumber
                    // Первый подход остаётся «1-2», как его задала тема 2.
                    if repeatIndex > 0 { set.row.rir = Recording.RepsInReserve.allCases[label] }
                    let source = set.row.rir.map(ReserveAnalysis.label) ?? 1
                    let slowdown = slowdownMeans[source] + shifts[exercise].0 + random.gaussian(sigma: 0.06)
                    set.motion = .tempo(tempo(slowdown: slowdown), regularMarks: true)
                    set.pulseRise = pulseMeans[source] + shifts[exercise].1 + random.gaussian(sigma: 8)
                    // Немного негодных подходов, чтобы в отчёте был счёт исключённых.
                    if repeatIndex == 2 && i % 7 == 0 { set.row.repsActual = 4 }
                    sets.append(set)
                }
            }
            sessions[i].sets = sets
        }
        return ResearchDataset(sessions: sessions)
    }
}
