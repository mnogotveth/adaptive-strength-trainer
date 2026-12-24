import Foundation

// Слова и числа «Прогресса». Лежат в Shared, чтобы склонения и знаки проверял самотест.

enum ProgressText {
    /// Крупное число дня: «97,5» и «кг × 5», у своего веса без груза «8» и «повторений».
    static func headline(_ day: ExerciseProgress.Day, _ equipment: Equipment?) -> (value: String, unit: String) {
        let weight = WeightDisplay(day.weightKg, equipment)
        guard let unit = weight.unit else { return (String(day.reps), repsWord(day.reps)) }
        return (weight.value, "\(unit) × \(day.reps)")
    }

    /// Коротко для списка и плитки: «97,5 × 5», «+10 × 6», «8 повт.».
    static func short(_ day: ExerciseProgress.Day, _ equipment: Equipment?) -> String {
        let weight = WeightDisplay(day.weightKg, equipment)
        return weight.unit == nil ? "\(day.reps) повт." : "\(weight.value) × \(day.reps)"
    }

    /// Для VoiceOver: «97,5 килограмма, 5 повторений».
    static func spoken(_ day: ExerciseProgress.Day, _ equipment: Equipment?) -> String {
        "\(WeightDisplay(day.weightKg, equipment).spoken), \(day.reps) \(repsWord(day.reps))"
    }

    /// «облегчённый день, запас 3+». Пусто, если добавить нечего.
    static func note(_ day: ExerciseProgress.Day) -> String {
        let kind: String? = switch day.kind {
        case .regular: nil
        case .light: "облегчённый день"
        case .missed: "недоделано"
        }
        return [kind, day.reserve.map { "запас \($0.rawValue)" }].compactMap { $0 }.joined(separator: ", ")
    }

    /// Правая часть строки дня: «запас 3+», «недоделано», «облегчённый», у обычного дня без отметки
    /// пусто.
    ///
    /// - Parameter namesLight: false, если рядом есть график: под ним подписано, что значит
    ///   жёлтый кружок. Без графика кружок никто не объяснил бы.
    static func rowNote(_ day: ExerciseProgress.Day, namesLight: Bool) -> String {
        switch day.kind {
        case .missed: "недоделано"
        case .light where namesLight: "облегчённый"
        case .light, .regular: day.reserve.map { "запас \($0.rawValue)" } ?? ""
        }
    }

    /// Пометка подхода на экране записи: «разминка, запас 3+», «задано 8, запас 0».
    static func setNote(_ row: Recording.SetRow, plan: Recording.SetPlan?) -> String {
        var parts: [String] = []
        if plan?.kind == .warmup { parts.append("разминка") }
        if let target = plan?.targetReps, let done = row.repsActual, done < target { parts.append("задано \(target)") }
        parts.append("запас \(row.rir?.rawValue ?? "не отмечен")")
        return parts.joined(separator: ", ")
    }

    /// «+10 кг», «−2,5 кг», «0 кг», у своего веса «+2 повт.».
    static func gain(_ value: Double, _ measure: ExerciseProgress.Measure) -> String {
        let number = (value > 0 ? "+" : value < 0 ? "−" : "") + WeightText.kilograms(abs(value))
        return switch measure {
        case .weight: "\(number) кг"
        case .reps: "\(number) повт."
        }
    }

    /// Целые килограммы: ошибка формулы в разы больше десятых долей.
    static func estimatedMax(_ value: Double) -> String { "\(Int(value.rounded())) кг" }

    /// Пояснение на карточке «Пока рано для графика».
    static func tooEarly(_ progress: ExerciseProgress) -> String {
        let count = progress.regular.count
        let done = count == 0 ? "Обычных тренировок пока нет."
            : "\(plural(count, "Записана", "Записаны", "Записано")) \(count) \(plural(count, "обычная тренировка", "обычные тренировки", "обычных тренировок"))."
        let line = progress.measure == .weight ? "линия рабочего веса" : "линия повторений"
        var text = "\(done) После третьей здесь появится \(line)."
        if progress.days.count > count { text += " Облегчённые и недоделанные в счёт не идут." }
        return text
    }

    static func trainings(_ n: Int) -> String { "\(n) \(plural(n, "тренировка", "тренировки", "тренировок"))" }

    private static func repsWord(_ n: Int) -> String { plural(n, "повторение", "повторения", "повторений") }

    private static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        PlanText.plural(n, one, few, many)
    }
}
