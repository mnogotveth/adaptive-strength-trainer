import Foundation

// Правка дня программы на месте.
// Экран только показывает числа и вызывает эти функции: границы и сетка веса проверяются
// самотестом, а не глазами. Каждая правка оставляет день верным, поэтому её можно сразу записать.

/// Число в строке упражнения, которое меняют на месте.
enum PlanNumber: String, CaseIterable, Sendable {
    case sets, reps, weight

    /// Подпись панели: «Присед, вес по плану». У гантели и тренажёра сказано, что значит число.
    func title(_ exercise: TrainingExercise) -> String {
        let what = switch self {
        case .sets: "подходы"
        case .reps: "повторения"
        case .weight: exercise.equipment.weightCaption?.lowercased() ?? "вес по плану"
        }
        return "\(exercise.name), \(what)"
    }
}

extension PlannedExercise {
    /// Соседнее значение: подходы и повторения на 1, вес на шаг сетки упражнения.
    /// nil: дальше нельзя.
    func stepped(_ number: PlanNumber, up: Bool) -> PlannedExercise? {
        let delta = up ? 1 : -1
        var item = self
        switch number {
        case .sets:
            item.sets += delta
            guard PlanLimits.sets.contains(item.sets) else { return nil }
        case .reps:
            item.reps += delta
            guard PlanLimits.reps.contains(item.reps) else { return nil }
        case .weight:
            let grid = exercise.weightGrid
            let step = grid.step(kg: planWeightKg) + delta
            guard (grid.startStep...grid.maxStep).contains(step) else { return nil }
            item.planWeightKg = grid.kg(step: step)
        }
        return item
    }

    /// Число для строки: «3» и «подх.», «100» и «кг». У своего веса без груза единицы нет.
    func display(_ number: PlanNumber) -> (value: String, unit: String?) {
        switch number {
        case .sets: return ("\(sets)", "подх.")
        case .reps: return ("\(reps)", "повт.")
        case .weight:
            let weight = WeightDisplay(planWeightKg, exercise.equipment)
            return (weight.value, weight.unit)
        }
    }

    /// Для VoiceOver: «3 подхода», «60 килограммов».
    func spoken(_ number: PlanNumber) -> String {
        switch number {
        case .sets: PlanText.sets(sets)
        case .reps: "\(reps) \(PlanText.plural(reps, "повторение", "повторения", "повторений"))"
        case .weight: WeightDisplay(planWeightKg, exercise.equipment).spoken
        }
    }
}

extension TrainingDay {
    var isFull: Bool { exercises.count >= PlanLimits.exercisesPerDay.upperBound }

    func contains(code: String) -> Bool { exercises.contains { $0.exercise.code == code } }

    /// Добавляет с наименьшим весом снаряда (пустым грифом) и схемой соседа по дню.
    /// Возвращает причину отказа и тогда ничего не меняет.
    /// - Parameter scheme: подходы и повторения для пустого дня.
    @discardableResult
    mutating func add(_ exercise: TrainingExercise, scheme: (sets: Int, reps: Int)) -> String? {
        if isFull { return "В дне не больше \(PlanLimits.exercisesPerDay.upperBound) упражнений" }
        if contains(code: exercise.code) { return "«\(exercise.name)» уже есть в этом дне" }
        exercises.append(PlannedExercise(
            id: UUID(), exercise: exercise, sets: exercises.last?.sets ?? scheme.sets,
            reps: exercises.last?.reps ?? scheme.reps, targetReserve: .oneOrTwo,
            planWeightKg: exercise.weightGrid.planRange.lowerBound))
        return nil
    }

    /// Меняет местами с соседом. false: соседа нет.
    @discardableResult
    mutating func move(id: UUID, up: Bool) -> Bool {
        guard let index = exercises.firstIndex(where: { $0.id == id }) else { return false }
        let other = up ? index - 1 : index + 1
        guard exercises.indices.contains(other) else { return false }
        exercises.swapAt(index, other)
        return true
    }
}
