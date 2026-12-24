import Foundation

// Тексты анкеты, программы и экрана «Сегодня». Лежат в Shared, чтобы склонения
// проверял самотест и чтобы на часах потом были те же слова.

extension Sex {
    var title: String {
        switch self {
        case .male: "Мужской"
        case .female: "Женский"
        case .notSpecified: "Не указан"
        }
    }
}

extension TrainingExperience {
    var title: String {
        switch self {
        case .novice: "Меньше 6 месяцев или был большой перерыв"
        case .intermediate: "От 6 месяцев до 2 лет"
        case .advanced: "Больше 2 лет"
        }
    }
}

extension TrainingGoal {
    var title: String {
        switch self {
        case .strength: "Сила"
        case .hypertrophy: "Рост мышц"
        case .general: "Общая форма"
        }
    }
}

extension ReadinessZone {
    var name: String {
        switch self {
        case .green: "Зелёная зона"
        case .yellow: "Жёлтая зона"
        case .red: "Красная зона"
        }
    }

    /// Что делать, одной строкой. Чисел нет: множители показаны в подробностях.
    var hint: String {
        switch self {
        case .green: "Тренировка по плану"
        case .yellow: "Облегчённая тренировка"
        case .red: "Сегодня лучше отдохнуть"
        }
    }
}

enum PlanText {
    /// Русское окончание по числу: 1 подход, 2 подхода, 5 подходов, 11 подходов, 21 подход.
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let (tens, units) = (n % 100, n % 10)
        if (11...14).contains(tens) { return many }
        if units == 1 { return one }
        return (2...4).contains(units) ? few : many
    }

    static func days(_ n: Int) -> String {
        "\(n) \(plural(n, "день", "дня", "дней"))"
    }

    static func sets(_ n: Int) -> String {
        "\(n) \(plural(n, "подход", "подхода", "подходов"))"
    }

    /// «60 килограммов», «77,5 килограмма»: у дробного числа всегда родительный единственного.
    static func spokenKilograms(_ weight: Double) -> String {
        let word = weight == weight.rounded() && abs(weight) < 1e6
            ? plural(Int(weight), "килограмм", "килограмма", "килограммов") : "килограмма"
        return "\(WeightText.kilograms(weight)) \(word)"
    }

    /// «3 подхода по 8 повторений», «1 подход по 1 повторению», «3 подхода по 4 повторения».
    static func spokenScheme(sets: Int, reps: Int) -> String {
        "\(Self.sets(sets)) по \(reps) \(plural(reps, "повторению", "повторения", "повторений"))"
    }

    /// Строка упражнения для VoiceOver: «Присед, 3 подхода по 8 повторений, 60 килограммов, по плану 80».
    static func spoken(_ exercise: TrainingExercise, sets: Int, reps: Int, weightKg: Double, planWeightKg: Double) -> String {
        let weight = WeightDisplay(weightKg, exercise.equipment)
        var text = "\(exercise.name), \(spokenScheme(sets: sets, reps: reps)), \(weight.spoken)"
        if weightKg < planWeightKg { text += ", по плану \(WeightDisplay(planWeightKg, exercise.equipment).value)" }
        return text
    }
}
