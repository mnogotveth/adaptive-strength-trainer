import Foundation

// Каталог упражнений с техникой.
//
// Каталог это справка и заготовка, а не третий вид упражнений: в программу из него попадает
// базовое упражнение или обычное своё. Поэтому форматы файлов, часы и расчёт веса о каталоге
// ничего не знают.

/// Мышцы. Набор и распределение по упражнениям взяты из free-exercise-db.
enum Muscle: String, CaseIterable, Sendable {
    case quadriceps, hamstrings, glutes, calves
    case lats, middleBack, lowerBack, traps
    case chest, shoulders, biceps, triceps, forearms, abdominals

    var title: String {
        switch self {
        case .quadriceps: "Квадрицепсы"
        case .hamstrings: "Задняя поверхность бедра"
        case .glutes: "Ягодицы"
        case .calves: "Икры"
        case .lats: "Широчайшие"
        case .middleBack: "Середина спины"
        case .lowerBack: "Поясница"
        case .traps: "Трапеции"
        case .chest: "Грудь"
        case .shoulders: "Плечи"
        case .biceps: "Бицепс"
        case .triceps: "Трицепс"
        case .forearms: "Предплечья"
        case .abdominals: "Пресс"
        }
    }

    /// «Икры, ягодицы, поясница»: с большой буквы только первая.
    static func list(_ muscles: [Muscle]) -> String {
        muscles.enumerated().map { $0.offset == 0 ? $0.element.title : $0.element.title.lowercased() }
            .joined(separator: ", ")
    }

    var group: MuscleGroup {
        switch self {
        case .quadriceps, .hamstrings, .glutes, .calves: .legs
        case .lats, .middleBack, .lowerBack, .traps: .back
        case .chest: .chest
        case .shoulders: .shoulders
        case .biceps, .triceps, .forearms: .arms
        case .abdominals: .core
        }
    }
}

/// Раздел каталога. Порядок здесь это порядок на экране.
enum MuscleGroup: CaseIterable, Sendable {
    case legs, back, chest, shoulders, arms, core

    var title: String {
        switch self {
        case .legs: "Ноги"
        case .back: "Спина"
        case .chest: "Грудь"
        case .shoulders: "Плечи"
        case .arms: "Руки"
        case .core: "Пресс"
        }
    }
}

struct CatalogExercise: Sendable, Equatable, Identifiable {
    /// Постоянный ключ. У базовых равен коду `Exercise`. В файлы не пишется.
    let key: String
    let name: String
    let equipment: Equipment
    /// Не пустые: первая мышца задаёт раздел каталога.
    let primary: [Muscle]
    let secondary: [Muscle]
    let steps: [String]
    let mistakes: [String]
    /// Имя записи в free-exercise-db.
    let sourceID: String
    let weightStepKg: Double
    /// Только у штанги.
    let barWeightKg: Double?

    init(_ key: String, _ name: String, _ equipment: Equipment, step: Double? = nil, bar: Double? = nil,
         primary: [Muscle], secondary: [Muscle] = [], steps: [String], mistakes: [String], source: String) {
        self.key = key
        self.name = name
        self.equipment = equipment
        self.primary = primary
        self.secondary = secondary
        self.steps = steps
        self.mistakes = mistakes
        sourceID = source
        weightStepKg = step ?? equipment.defaultWeightStep
        barWeightKg = equipment == .barbell ? bar ?? Equipment.defaultBarWeight : nil
    }

    init(_ base: Exercise, primary: [Muscle], secondary: [Muscle], steps: [String], mistakes: [String], source: String) {
        self.init(base.rawValue, base.displayName, .barbell, primary: primary, secondary: secondary,
                  steps: steps, mistakes: mistakes, source: source)
    }

    var id: String { key }
    var base: Exercise? { Exercise(rawValue: key) }
    var group: MuscleGroup { primary[0].group }

    /// Упражнение для программы. У своего каждый вызов даёт новый код, поэтому вызывать только
    /// когда упражнение действительно создаётся (`TrainingProgram.choice(for:)`).
    func makeExercise() -> TrainingExercise {
        base.map(TrainingExercise.init)
            ?? .custom(name: name, equipment: equipment, weightStepKg: weightStepKg, barWeightKg: barWeightKg)
    }

    var sourceURL: URL? {
        URL(string: "https://github.com/yuhonas/free-exercise-db/blob/main/exercises/\(sourceID).json")
    }
}

enum ExerciseCatalog {
    static let sourceName = "free-exercise-db"
    static let disclaimer = "Это общая справка. Она не заменяет тренера: если движение вызывает боль, остановитесь."

    /// Человек узнаёт это до того, как добавит упражнение.
    static func countingText(isBase: Bool) -> String {
        isBase ? "Часы считают повторения сами, ошибку можно поправить"
            : "Часы повторения не считают: после подхода число вводите сами"
    }

    static func item(key: String) -> CatalogExercise? { items.first { $0.key == key } }

    /// Техника для упражнения программы или nil. Своё узнаётся по названию вместе со снарядом:
    /// жим с тем же названием, но в тренажёре, выполняют иначе. Кода каталога в своём упражнении
    /// нет, поэтому после переименования техника пропадает: чужая была бы хуже, чем никакой.
    static func technique(for exercise: TrainingExercise) -> CatalogExercise? {
        if let base = exercise.base { return item(key: base.rawValue) }
        let name = normalized(exercise.name)
        return items.first { $0.base == nil && $0.equipment == exercise.equipment && normalized($0.name) == name }
    }

    // MARK: - Поиск

    /// Для сравнения: без пробелов по краям, регистра и разницы «ё» и «е».
    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// Каждое слово запроса есть в названии, снаряде или мышцах. Порядок слов не важен.
    static func matches(_ query: String, _ exercise: TrainingExercise) -> Bool {
        matches(query, name: exercise.name, equipment: exercise.equipment, technique: technique(for: exercise))
    }

    static func matches(_ query: String, _ item: CatalogExercise) -> Bool {
        matches(query, name: item.name, equipment: item.equipment, technique: item)
    }

    private static func matches(_ query: String, name: String, equipment: Equipment, technique: CatalogExercise?) -> Bool {
        var texts = [name, equipment.title]
        if let technique {
            texts += (technique.primary + technique.secondary).map(\.title) + [technique.group.title]
        }
        let text = normalized(texts.joined(separator: " "))
        return normalized(query).split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }
}

// MARK: - Добавление в программу

/// Что надо сделать, чтобы упражнение каталога появилось в программе.
enum CatalogChoice: Equatable {
    /// Уже есть: базовое или своё с таким названием.
    case ready(TrainingExercise)
    /// Было убрано, название и снаряд те же: вернуть.
    case restore(TrainingExercise)
    case create(TrainingExercise)
}

extension TrainingProgram {
    /// Второго упражнения с тем же названием не бывает: берётся имеющееся, а убранное
    /// возвращается вместе со своей историей. «Жим лежа» и «Жим лёжа» здесь одно название,
    /// хотя справочник программы их различает: из каталога такая пара получиться не должна.
    ///
    /// Убранное возвращается, только если совпал и снаряд. Человек выбрал «Подтягивания, свой вес»,
    /// а убранные «Подтягивания» в тренажёре это другой смысл веса. Название убранного не занято,
    /// поэтому создаётся новое. Действующее на другом снаряде название занимает, и берётся оно:
    /// в списке на его месте видна строка с его собственным снарядом.
    func choice(for item: CatalogExercise) -> CatalogChoice {
        if let base = item.base { return .ready(TrainingExercise(base)) }
        let name = ExerciseCatalog.normalized(item.name)
        let same = customExercises.filter { ExerciseCatalog.normalized($0.exercise.name) == name }
        if let active = same.first(where: { !$0.isRemoved }) { return .ready(active.exercise) }
        if let removed = same.first(where: { $0.exercise.equipment == item.equipment }) { return .restore(removed.exercise) }
        return .create(item.makeExercise())
    }

    /// Упражнения каталога, которых нет среди доступных: базовые и уже созданные показаны отдельно.
    func newCatalogItems(in group: MuscleGroup) -> [CatalogExercise] {
        let own = Set(activeCustomExercises.map { ExerciseCatalog.normalized($0.name) })
        return ExerciseCatalog.items.filter {
            $0.base == nil && $0.group == group && !own.contains(ExerciseCatalog.normalized($0.name))
        }
    }
}
