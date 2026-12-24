import Foundation

/// Ограничения программы.
///
/// Верхние границы веса и повторений совпадают с колёсиками часов: иначе программа дала бы
/// задание, которое на часах не набрать. Границы веса у каждого снаряда свои
/// (`TrainingExercise.weightGrid`), ими пользуются и план, и часы. Предел повторений записан
/// здесь заново, чтобы план не зависел от экранов часов (`WatchFlow`); равенство сторожит самотест.
enum PlanLimits {
    static let days = 1...7
    /// Выбор. Больше четырёх бывает только со своими упражнениями: базовых всего четыре.
    static let exercisesPerDay = 1...10
    static let sets = 1...10
    static let reps = 1...50
    static let titleLength = 30
    /// Записей в справочнике своих упражнений вместе с убранными. Выбор: справочник целиком
    /// едет на часы в задании, и задание должно оставаться небольшим.
    static let customExercises = 50

    /// Вес годится для плана: число в границах и точно на ступени сетки упражнения.
    /// Точное сравнение законно: шаги кратны 0,25, и такие веса в Double представимы без ошибки.
    static func isPlanWeight(_ weight: Double, for exercise: TrainingExercise) -> Bool {
        weight.isFinite && exercise.weightGrid.planRange.contains(weight)
            && exercise.nearestPlanWeight(weight) == weight
    }

    /// «вес от 20 до 300 кг»: границы для подсказок и ошибок.
    static func weightRangeText(_ exercise: TrainingExercise) -> String {
        let range = exercise.weightGrid.planRange
        return "вес от \(WeightText.kilograms(range.lowerBound)) до \(WeightText.kilograms(range.upperBound)) кг"
    }

    /// Причина, по которой название дня не годится, или nil.
    static func titleError(_ title: String) -> String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Введите название дня" }
        if title.count > titleLength { return "Название дня длиннее \(titleLength) знаков" }
        return nil
    }

    /// Общая часть проверки упражнения: одна и та же для программы и для задания на день.
    /// Определение проверяется первым: по неверному шагу вес проверять нечем.
    static func exerciseError(_ exercise: TrainingExercise, sets: Int, reps: Int, planWeightKg: Double) -> String? {
        if let error = exercise.validationError { return error }
        if !Self.sets.contains(sets) {
            return "\(exercise.name): подходов от \(Self.sets.lowerBound) до \(Self.sets.upperBound)"
        }
        if !Self.reps.contains(reps) {
            return "\(exercise.name): повторений от \(Self.reps.lowerBound) до \(Self.reps.upperBound)"
        }
        if !isPlanWeight(planWeightKg, for: exercise) {
            return "\(exercise.name): \(weightRangeText(exercise)) с шагом \(WeightText.kilograms(exercise.weightGrid.stepKg)) кг"
        }
        return nil
    }

    /// Число упражнений дня и отсутствие повторов. Повтор запрещён, потому что записи
    /// с часов сопоставляются с программой по коду упражнения.
    static func exerciseListError(_ exercises: [TrainingExercise]) -> String? {
        if !exercisesPerDay.contains(exercises.count) {
            return "В дне от \(exercisesPerDay.lowerBound) до \(exercisesPerDay.upperBound) упражнений"
        }
        if Set(exercises.map(\.code)).count != exercises.count { return "Упражнение встречается в дне дважды" }
        return nil
    }
}
