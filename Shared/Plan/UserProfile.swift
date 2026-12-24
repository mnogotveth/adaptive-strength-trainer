import Foundation

// Анкета пользователя.
// На программу влияют только опыт и цель. Рост, вес, год рождения и пол описывают
// участника исследования: проверенного источника, по которому из них можно вывести
// рабочий вес, у нас нет.

enum Sex: String, Codable, CaseIterable, Sendable {
    case male, female
    case notSpecified = "not_specified"
}

/// Опыт силовых тренировок. Граница 6 месяцев по ACSM 2009, 2 года это выбор.
enum TrainingExperience: String, Codable, CaseIterable, Sendable {
    case novice, intermediate, advanced
}

enum TrainingGoal: String, Codable, CaseIterable, Sendable {
    case strength, hypertrophy, general
}

struct UserProfile: PlanDocument {
    static let supportedVersions = 1...1

    var formatVersion = 1
    var heightCm: Int
    var bodyWeightKg: Double
    /// Год рождения, а не возраст: возраст в файле устаревал бы.
    var birthYear: Int
    var sex: Sex
    var experience: TrainingExperience
    var goal: TrainingGoal

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case heightCm = "height_cm"
        case bodyWeightKg = "body_weight_kg"
        case birthYear = "birth_year"
        case sex, experience, goal
    }

    // Границы это защита от опечаток, а не медицинские нормы. Выбор.
    static let heightRange = 120...230
    static let bodyWeightRange = 30.0...250.0
    static let ageRange = 14...90
    /// Грубая граница для файла: год вне неё это мусор. Заодно вычитание в `age`
    /// не переполнит Int на испорченном числе.
    static let birthYearRange = 1900...2100

    /// Возраст с точностью до года: день рождения не спрашиваем, лишние личные данные.
    func age(inYear year: Int) -> Int { year - birthYear }

    var validationError: String? {
        if !Self.heightRange.contains(heightCm) {
            return "Рост от \(Self.heightRange.lowerBound) до \(Self.heightRange.upperBound) см"
        }
        // NaN не попадает ни в какой диапазон, бесконечность тоже.
        if !Self.bodyWeightRange.contains(bodyWeightKg) { return "Вес тела от 30 до 250 кг" }
        if !Self.birthYearRange.contains(birthYear) { return "Проверьте год рождения" }
        return nil
    }

    /// Проверка анкеты при вводе. validationError возраст не проверяет:
    /// он зависит от текущего года, а старый файл не должен стать «битым».
    func inputError(currentYear: Int) -> String? {
        if let error = validationError { return error }
        if !Self.ageRange.contains(age(inYear: currentYear)) {
            return "Возраст от \(Self.ageRange.lowerBound) до \(Self.ageRange.upperBound) лет"
        }
        return nil
    }
}
