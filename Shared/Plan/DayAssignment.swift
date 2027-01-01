import Foundation

// Задание на сегодня: день программы с весами, поправленными на готовность. Документ с версией, потому что
// на шаге 109 он уйдёт на часы, а версии приложений там и здесь могут разойтись.

/// Готовность, которой можно верить сегодня. Вчерашний итог сюда не попадает.
enum TodayReadiness: Sendable, Equatable {
    case notCalculated, insufficientData
    case zone(ReadinessZone, multiplier: Double)

    /// - Parameter startedAt: момент, на который считали. `result.day` не годится: это полночь
    ///   того пояса, где считали, и после переезда на запад она попадает уже на вчера.
    init(result: ReadinessResult?, startedAt: Date?, now: Date, calendar: Calendar) {
        // Сравниваются календарные дни, а не «прошло меньше суток»: итог, посчитанный
        // вчера в 23:59, утром уже ничего не говорит о прошедшей ночи.
        guard let result, let startedAt, calendar.isDate(startedAt, inSameDayAs: now) else {
            self = .notCalculated
            return
        }
        switch result.status {
        case .insufficientData: self = .insufficientData
        case .zone(let zone): self = .zone(zone, multiplier: result.loadMultiplier)
        }
    }

    /// Нет зоны, нет и поправки: вес по плану.
    var multiplier: Double {
        switch self {
        case .notCalculated, .insufficientData: 1
        case .zone(_, let multiplier): multiplier
        }
    }

    var zone: ReadinessZone? {
        if case .zone(let zone, _) = self { zone } else { nil }
    }
}

extension ReadinessZone {
    /// Код зоны для файла. Слово, а не rawValue: число 0 в файле ничего не говорит.
    var code: String {
        switch self {
        case .green: "green"
        case .yellow: "yellow"
        case .red: "red"
        }
    }
}

struct AssignedExercise: Sendable, Equatable {
    var exercise: TrainingExercise
    var sets: Int
    var reps: Int
    var targetReserve: ReserveMark
    /// Вес по программе, кг.
    var planWeightKg: Double
    /// Вес на сегодня, кг. Хранятся оба: после облегчённого дня план менять нельзя
    /// (правило шага 006), а узнать такой день можно только сравнив два веса.
    var weightKg: Double
}

extension AssignedExercise: Codable {
    enum CodingKeys: String, CodingKey {
        case sets, reps
        case targetReserve = "target_reserve"
        case planWeightKg = "plan_weight_kg"
        case weightKg = "weight_kg"
    }

    // Руками по той же причине, что у PlannedExercise.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(exercise: try TrainingExercise(from: decoder),
                  sets: try container.decode(Int.self, forKey: .sets),
                  reps: try container.decode(Int.self, forKey: .reps),
                  targetReserve: try container.decode(ReserveMark.self, forKey: .targetReserve),
                  planWeightKg: try container.decode(Double.self, forKey: .planWeightKg),
                  weightKg: try container.decode(Double.self, forKey: .weightKg))
    }

    func encode(to encoder: any Encoder) throws {
        try exercise.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sets, forKey: .sets)
        try container.encode(reps, forKey: .reps)
        try container.encode(targetReserve, forKey: .targetReserve)
        try container.encode(planWeightKg, forKey: .planWeightKg)
        try container.encode(weightKg, forKey: .weightKg)
    }
}

struct DayAssignment: PlanDocument {
    static let supportedVersions = 1...2

    var createdAt: Date
    var dayID: UUID
    var dayTitle: String
    /// "green", "yellow", "red" или nil, если зоны на сегодня нет.
    var readinessZone: String? {
        // Кружки объясняют зону: у вчерашнего задания, где её убрали, остаться они не должны.
        didSet { if readinessZone == nil { readinessMarks = nil } }
    }
    /// 0 < m <= 1
    var readinessMultiplier: Double
    var exercises: [AssignedExercise]
    /// Все неубранные свои упражнения, а не только из этого дня: на часах можно выбрать любое.
    var customExercises: [TrainingExercise] = []
    /// Показатели утра для экрана часов. nil: зоны нет или задание от старого приложения.
    var readinessMarks: ReadinessMarks? = nil
    /// Готовность числами: часы переписывают их в запись тренировки. nil: сегодня не считали
    /// или задание от старого приложения.
    var readinessNumbers: ReadinessNumbers? = nil

    /// Версия 2, только если своё упражнение стоит в самом дне. Обычный день остаётся
    /// версией 1, и старые часы его принимают: незнакомый ключ `custom_exercises` они
    /// пропускают. День со своим упражнением они обязаны отвергнуть целиком, а не выполнить
    /// молча без него.
    var formatVersion: Int { exercises.allSatisfy { $0.exercise.base != nil } ? 1 : 2 }

    /// Что можно выбрать на часах: базовые, потом свои.
    var availableExercises: [TrainingExercise] {
        let fromDay = exercises.map(\.exercise).filter { item in
            item.base == nil && !customExercises.contains { $0.code == item.code }
        }
        return TrainingExercise.base + customExercises + fromDay
    }

    var validationError: String? {
        if let error = PlanLimits.titleError(dayTitle) { return error }
        if !(readinessMultiplier > 0 && readinessMultiplier <= 1) { return "Множитель готовности вне (0, 1]" }
        if let readinessZone, !ReadinessZone.allCases.contains(where: { $0.code == readinessZone }) {
            return "Неизвестная зона готовности «\(readinessZone)»"
        }
        if let error = PlanLimits.exerciseListError(exercises.map(\.exercise)) { return error }
        for item in exercises {
            if let error = PlanLimits.exerciseError(item.exercise, sets: item.sets, reps: item.reps,
                                                    planWeightKg: item.planWeightKg) { return error }
            // Готовность только облегчает: вес тяжелее планового это ошибка.
            if !PlanLimits.isPlanWeight(item.weightKg, for: item.exercise) || item.weightKg > item.planWeightKg {
                return "\(item.exercise.name): неверный вес на сегодня"
            }
        }
        if customExercises.count > PlanLimits.customExercises { return "Слишком много своих упражнений" }
        if Set(customExercises.map(\.code)).count != customExercises.count { return "Повторяется код своего упражнения" }
        for own in customExercises {
            if let error = own.validationError { return error }
            if own.base != nil { return "\(own.name): это базовое упражнение" }
            // Два описания с одним кодом дали бы на часах два разных шага веса.
            if exercises.contains(where: { $0.exercise.code == own.code && $0.exercise != own }) {
                return "\(own.name): два разных описания"
            }
        }
        return nil
    }

    /// nil, если день нарушает ограничения программы или множитель не конечен или <= 0.
    static func make(day: TrainingDay, readiness: TodayReadiness, now: Date,
                     customExercises: [TrainingExercise] = []) -> DayAssignment? {
        let multiplier = readiness.multiplier
        guard day.validationError == nil, multiplier.isFinite, multiplier > 0 else { return nil }
        var exercises: [AssignedExercise] = []
        for item in day.exercises {
            guard let weight = LoadAdjuster.readinessWeight(planWeight: item.planWeightKg,
                                                            multiplier: multiplier,
                                                            parameters: item.exercise.loadParameters) else { return nil }
            exercises.append(AssignedExercise(exercise: item.exercise, sets: item.sets, reps: item.reps,
                                              targetReserve: item.targetReserve,
                                              planWeightKg: item.planWeightKg, weightKg: weight))
        }
        return DayAssignment(createdAt: now, dayID: day.id, dayTitle: day.title,
                             readinessZone: readiness.zone?.code,
                             // Больше 1 расчёт веса считает как 1, в файле должно быть то же.
                             readinessMultiplier: min(multiplier, 1), exercises: exercises,
                             customExercises: customExercises)
    }
}

extension DayAssignment {
    /// То же задание с показателями утра. Без зоны на сегодня их нет: `result` тогда вчерашний
    /// или норма ещё не набралась.
    func withMarks(from result: ReadinessResult?) -> DayAssignment {
        var copy = self
        copy.readinessMarks = readinessZone == nil ? nil : result?.readinessMarks()
        return copy
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case createdAt = "created_at"
        case dayID = "day_id"
        case dayTitle = "day_title"
        case readinessZone = "readiness_zone"
        case readinessMultiplier = "readiness_multiplier"
        case exercises
        case customExercises = "custom_exercises"
        case readinessMarks = "readiness_marks"
        case readinessNumbers = "readiness_data"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(createdAt: try container.decode(Date.self, forKey: .createdAt),
                  dayID: try container.decode(UUID.self, forKey: .dayID),
                  dayTitle: try container.decode(String.self, forKey: .dayTitle),
                  readinessZone: try container.decodeIfPresent(String.self, forKey: .readinessZone),
                  readinessMultiplier: try container.decode(Double.self, forKey: .readinessMultiplier),
                  exercises: try container.decode([AssignedExercise].self, forKey: .exercises),
                  customExercises: try container.decodeIfPresent([TrainingExercise].self, forKey: .customExercises) ?? [],
                  // Кружки только украшают план: если iPhone новее и написал их иначе, часы
                  // показывают план без них, а не отвергают его целиком.
                  readinessMarks: (try? container.decodeIfPresent(ReadinessMarks.self, forKey: .readinessMarks)) ?? nil,
                  // Числа нужны только записи: план без них тоже годится.
                  readinessNumbers: (try? container.decodeIfPresent(ReadinessNumbers.self, forKey: .readinessNumbers)) ?? nil)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(dayID, forKey: .dayID)
        try container.encode(dayTitle, forKey: .dayTitle)
        try container.encodeIfPresent(readinessZone, forKey: .readinessZone)
        try container.encode(readinessMultiplier, forKey: .readinessMultiplier)
        try container.encode(exercises, forKey: .exercises)
        if !customExercises.isEmpty { try container.encode(customExercises, forKey: .customExercises) }
        try container.encodeIfPresent(readinessMarks, forKey: .readinessMarks)
        try container.encodeIfPresent(readinessNumbers, forKey: .readinessNumbers)
    }
}
