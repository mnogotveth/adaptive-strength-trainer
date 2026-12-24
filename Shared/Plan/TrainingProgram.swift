import Foundation

// Программа тренировок: дни по кругу.

struct PlannedExercise: Sendable, Equatable, Identifiable {
    var id: UUID
    /// Базовое или своё, у своего вместе с определением: день в файле понятен сам по себе.
    var exercise: TrainingExercise
    var sets: Int
    var reps: Int
    var targetReserve: ReserveMark
    /// Плановый вес без поправки на готовность, кг, на сетке.
    var planWeightKg: Double
}

extension PlannedExercise: Codable {
    enum CodingKeys: String, CodingKey {
        case id, sets, reps
        case targetReserve = "target_reserve"
        case planWeightKg = "plan_weight_kg"
    }

    // Руками, потому что упражнение занимает два ключа этого же объекта (`TrainingExercise`).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try container.decode(UUID.self, forKey: .id),
                  exercise: try TrainingExercise(from: decoder),
                  sets: try container.decode(Int.self, forKey: .sets),
                  reps: try container.decode(Int.self, forKey: .reps),
                  targetReserve: try container.decode(ReserveMark.self, forKey: .targetReserve),
                  planWeightKg: try container.decode(Double.self, forKey: .planWeightKg))
    }

    func encode(to encoder: any Encoder) throws {
        try exercise.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(sets, forKey: .sets)
        try container.encode(reps, forKey: .reps)
        try container.encode(targetReserve, forKey: .targetReserve)
        try container.encode(planWeightKg, forKey: .planWeightKg)
    }
}

struct TrainingDay: Codable, Sendable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var exercises: [PlannedExercise]

    /// Причина по-русски или nil, если день годится для программы.
    var validationError: String? {
        if let error = PlanLimits.titleError(title) { return error }
        if let error = PlanLimits.exerciseListError(exercises.map(\.exercise)) { return error }
        for item in exercises {
            if let error = PlanLimits.exerciseError(item.exercise, sets: item.sets, reps: item.reps,
                                                    planWeightKg: item.planWeightKg) { return error }
        }
        return nil
    }
}

/// Откуда считать круг: день и момент. Записи до этого момента на выбор дня не влияют.
struct CycleStart: Codable, Sendable, Equatable {
    var dayID: UUID
    var date: Date

    enum CodingKeys: String, CodingKey {
        case dayID = "day_id"
        case date
    }
}

struct TrainingProgram: PlanDocument {
    static let supportedVersions = 1...2

    var days: [TrainingDay]
    var cycleStart: CycleStart
    /// Справочник своих упражнений, вместе с убранными. Лежит в самой программе: один файл,
    /// и программа не может разойтись со своими упражнениями из-за обрыва записи.
    var customExercises: [CustomExercise] = []

    /// Вычисляется, а не хранится: записать неверную версию нельзя.
    var formatVersion: Int { customExercises.isEmpty ? 1 : 2 }

    /// cycleStart на удалённый день ошибкой не считается: круг тогда начинается с первого дня.
    var validationError: String? {
        if !PlanLimits.days.contains(days.count) {
            return "В программе от \(PlanLimits.days.lowerBound) до \(PlanLimits.days.upperBound) дней"
        }
        for day in days {
            if let error = day.validationError { return "\(day.title): \(error)" }
        }
        // По id экран и правка находят день и упражнение: одинаковые сломали бы их молча.
        if Set(days.map(\.id)).count != days.count { return "Повторяется идентификатор дня" }
        let exerciseIDs = days.flatMap(\.exercises).map(\.id)
        if Set(exerciseIDs).count != exerciseIDs.count { return "Повторяется идентификатор упражнения" }
        return customExercisesError
    }

    /// Название для нового дня. Счёт идёт от числа дней, а занятые номера пропускаются:
    /// после удаления дня из середины «число дней + 1» повторило бы существующее название,
    /// и в меню «Выбрать другой день» два дня было бы не различить.
    var newDayTitle: String {
        let taken = Set(days.map(\.title))
        var number = days.count + 1
        while taken.contains("День \(number)") { number += 1 }
        return "День \(number)"
    }

    /// Подходы и повторения стартовой программы.
    ///
    /// При целевом запасе «1-2» повторения плюс запас дают примерно повторный максимум (ПМ):
    /// новичок 8 + (1-2) = 9-10ПМ, внутри 8-12ПМ (ACSM 2009); сила 5-6ПМ, внутри 1-6ПМ;
    /// рост мышц 9-10ПМ, внутри 6-12ПМ; общая форма 11-12ПМ, внутри 1-12ПМ.
    /// Три подхода по ACSM 2026 (для силы 2-3), четвёртый для роста мышц это выбор.
    static func scheme(experience: TrainingExperience, goal: TrainingGoal) -> (sets: Int, reps: Int) {
        switch (experience, goal) {
        // Новичку цель схему не меняет: рекомендация для него одна.
        case (.novice, _): (3, 8)
        case (_, .strength): (3, 4)
        case (_, .hypertrophy): (4, 8)
        case (_, .general): (3, 10)
        }
    }

    /// Стартовый вес базового упражнения, кг: пустой гриф. Выбор: проверенной формулы от веса
    /// тела нет, а ошибка вверх опасна. Внутри тренировки вес подстраивают часы по отметкам
    /// запаса, плановый вес после тренировки меняет `PlanUpdate`.
    static let startWeightKg = LoadParameters.standard.barWeight

    /// Два дня по кругу. В каждом упражнение на ноги и на верх, поэтому при 2-3 тренировках
    /// в неделю обе половины тела нагружаются не реже двух раз; крупные группы мышц
    /// раньше мелких (ACSM 2009). Само разбиение это выбор.
    static func suggested(experience: TrainingExperience, goal: TrainingGoal, now: Date) -> TrainingProgram {
        let (sets, reps) = scheme(experience: experience, goal: goal)
        func day(_ title: String, _ exercises: [TrainingExercise]) -> TrainingDay {
            TrainingDay(id: UUID(), title: title, exercises: exercises.map {
                PlannedExercise(id: UUID(), exercise: $0, sets: sets, reps: reps,
                                targetReserve: .oneOrTwo, planWeightKg: startWeightKg)
            })
        }
        let first = day("День А", [.squat, .benchPress])
        let second = day("День Б", [.deadlift, .overheadPress])
        return TrainingProgram(days: [first, second], cycleStart: CycleStart(dayID: first.id, date: now))
    }

    /// Подсказка частоты по ACSM 2009. Для опытных там 4-5 раз, но с четырьмя
    /// упражнениями берём нижнее значение, выбор.
    static func frequencyText(_ experience: TrainingExperience) -> String {
        switch experience {
        case .novice: "2-3 тренировки в неделю"
        case .intermediate, .advanced: "3-4 тренировки в неделю"
        }
    }
}

extension TrainingProgram {
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case days
        case cycleStart = "cycle_start"
        case customExercises = "custom_exercises"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(days: try container.decode([TrainingDay].self, forKey: .days),
                  cycleStart: try container.decode(CycleStart.self, forKey: .cycleStart),
                  customExercises: try container.decodeIfPresent([CustomExercise].self, forKey: .customExercises) ?? [])
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(days, forKey: .days)
        try container.encode(cycleStart, forKey: .cycleStart)
        // Пустого справочника в файле нет: программа без своих упражнений та же, что в версии 1.
        if !customExercises.isEmpty { try container.encode(customExercises, forKey: .customExercises) }
    }
}
