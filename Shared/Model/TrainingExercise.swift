import Foundation

// Упражнение плана: базовое или своё.
//
// `Exercise` это упражнения, которые умеет считать счётчик повторений, и только их принимают
// `RepCounter` и `TempoTracker`. `TrainingExercise` это всё, что можно поставить в план.
// Два типа, а не один с пометкой: запустить счёт на своём упражнении не даст компилятор.

/// Снаряд. От него зависит, что значит записанное число и какие веса бывают.
enum Equipment: String, Codable, CaseIterable, Sendable {
    case barbell, dumbbell, machine, bodyweight

    var title: String {
        switch self {
        case .barbell: "Штанга"
        case .dumbbell: "Гантели"
        case .machine: "Тренажёр"
        case .bodyweight: "Свой вес"
        }
    }

    /// Какое число вводит человек. Показывается при создании: путаница «одна гантель или
    /// пара» изменила бы вес вдвое.
    var weightMeaning: String {
        switch self {
        case .barbell: "Записывается вся штанга вместе с грифом."
        case .dumbbell: "Записывается вес одной гантели."
        case .machine: "Записывается число на плитках тренажёра."
        case .bodyweight: "Записывается только добавленный груз. Без груза это 0."
        }
    }

    /// Подпись у поля веса. У штанги её нет: там число понятно и так.
    var weightCaption: String? {
        switch self {
        case .barbell: nil
        case .dumbbell: "Вес одной гантели"
        case .machine: "Число на плитках"
        case .bodyweight: "Добавленный груз"
        }
    }

    // Шаги и потолки это ВЫБОР, источника нет: шаг пользователь подстраивает под свой зал.
    // Все шаги кратны 0,25, поэтому `k · шаг` в Double точно.

    var weightSteps: [Double] {
        switch self {
        case .barbell: [2.5, 5]
        case .dumbbell: [1, 2, 2.5]
        case .machine: [1, 2.5, 5, 10]
        case .bodyweight: [1.25, 2.5, 5]
        }
    }

    var defaultWeightStep: Double {
        switch self {
        case .barbell, .bodyweight: 2.5
        case .dumbbell: 2
        case .machine: 5
        }
    }

    fileprivate var ceilingKg: Double {
        switch self {
        case .barbell, .machine: 300
        case .dumbbell, .bodyweight: 100
        }
    }

    /// Веса грифов, кг. Каждый кратен каждому шагу штанги, поэтому сетка от грифа
    /// и сетка колёсика от нуля это одни и те же веса.
    static let barWeights: [Double] = [20, 15, 10]
    static let defaultBarWeight = 20.0
}

/// Сетка весов упражнения. Вес на колёсике хранится номером шага: номер `k` значит `k · шаг` кг.
struct WeightGrid: Hashable, Sendable {
    let stepKg: Double
    /// Последний номер на колёсике.
    let maxStep: Int
    /// Наименьший вес плана: гриф, одна ступень гантели или тренажёра, 0 у своего веса.
    /// Он же стартовый: ошибка вверх опаснее, чем вниз.
    let startStep: Int

    /// Больше ступеней на колёсике не показываем: длинный список на SE 1 не проверен.
    static let stepLimit = 200

    func kg(step: Int) -> Double { Double(step) * stepKg }

    func isValid(step: Int) -> Bool { (0...maxStep).contains(step) }

    /// Номер шага для веса, который уже лежит на сетке: округление только убирает шум Double.
    func step(kg: Double) -> Int {
        guard kg.isFinite else { return startStep }
        return Int(min(max((kg / stepKg).rounded(), 0), Double(maxStep)))
    }

    /// От наименьшего веса плана до верха колёсика, кг.
    var planRange: ClosedRange<Double> { kg(step: startStep)...kg(step: maxStep) }
}

struct TrainingExercise: Hashable, Sendable {
    /// Код в файлах. У своего упражнения не меняется никогда, даже при переименовании:
    /// по нему записи тренировок находят название.
    let code: String
    var name: String
    /// После создания не меняется: «20 кг» гантели и «20 кг» штанги это разные величины,
    /// и смена снаряда изменила бы смысл прежних записей.
    let equipment: Equipment
    var weightStepKg: Double
    /// Только у штанги.
    var barWeightKg: Double?

    init(code: String, name: String, equipment: Equipment, weightStepKg: Double, barWeightKg: Double? = nil) {
        self.code = code
        self.name = name
        self.equipment = equipment
        self.weightStepKg = weightStepKg
        self.barWeightKg = barWeightKg
    }

    init(_ base: Exercise) {
        self.init(code: base.rawValue, name: base.displayName, equipment: .barbell,
                  weightStepKg: Equipment.barbell.defaultWeightStep, barWeightKg: Equipment.defaultBarWeight)
    }

    static let squat = TrainingExercise(.squat)
    static let benchPress = TrainingExercise(.benchPress)
    static let deadlift = TrainingExercise(.deadlift)
    static let overheadPress = TrainingExercise(.overheadPress)
    static let base = Exercise.allCases.map(TrainingExercise.init)

    static let customCodePrefix = "custom-"

    /// Новое своё упражнение. Код создаётся только здесь и только один раз: UUID повторно
    /// не выпадет, поэтому код убранного упражнения новому не достанется.
    static func custom(name: String, equipment: Equipment, weightStepKg: Double? = nil,
                       barWeightKg: Double? = nil) -> TrainingExercise {
        TrainingExercise(code: customCodePrefix + UUID().uuidString.lowercased(), name: name, equipment: equipment,
                         weightStepKg: weightStepKg ?? equipment.defaultWeightStep,
                         barWeightKg: equipment == .barbell ? barWeightKg ?? Equipment.defaultBarWeight : nil)
    }

    /// nil: своё упражнение, считать повторения нельзя.
    var base: Exercise? { Exercise(rawValue: code) }

    var weightGrid: WeightGrid {
        // Шаг не из списка это ошибка проверки (validationError). Здесь для него берётся
        // обычный: деление на 0 или NaN уронило бы программу раньше, чем проверка ответит.
        let step = equipment.weightSteps.contains(weightStepKg) ? weightStepKg : equipment.defaultWeightStep
        let start: Double = switch equipment {
        case .barbell: barWeightKg.flatMap { Equipment.barWeights.contains($0) ? $0 : nil } ?? Equipment.defaultBarWeight
        case .dumbbell, .machine: step
        case .bodyweight: 0
        }
        return WeightGrid(stepKg: step, maxStep: min(Int(equipment.ceilingKg / step), WeightGrid.stepLimit),
                          startStep: Int(start / step))
    }

    /// Числа расчёта веса. У базовых упражнений ровно прежние (`LoadParameters.standard`).
    ///
    /// 4 % на повторение проверены в источнике на приседе и жиме лёжа, +10 % это верх общей
    /// рекомендации ACSM. Перенос на гантели и тренажёр это ВЫБОР; у тренажёра к тому же число
    /// на плитках не равно силе из-за блоков.
    var loadParameters: LoadParameters {
        let grid = weightGrid
        var parameters = LoadParameters.standard
        parameters.plateStep = grid.stepKg
        parameters.barWeight = grid.planRange.lowerBound
        parameters.changesWeight = equipment != .bodyweight
        return parameters
    }

    /// Ближайший вес плана: на сетке, при равенстве вниз, не выше колёсика.
    func nearestPlanWeight(_ weight: Double) -> Double {
        min(LoadGrid.nearest(weight, parameters: loadParameters), weightGrid.planRange.upperBound)
    }

    // MARK: - Проверка

    static let nameLength = 40
    static let codeLength = 64

    /// Причина, по которой название своего упражнения не годится, или nil.
    /// Занятость здесь не видна: её проверяет справочник программы.
    static func nameError(_ name: String) -> String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Введите название упражнения" }
        if name.count > nameLength { return "Название упражнения длиннее \(nameLength) знаков" }
        // Название пишется в журнал записи и показывается одной строкой.
        if name.rangeOfCharacter(from: .newlines) != nil { return "Название упражнения в одну строку" }
        return nil
    }

    /// Причина по-русски или nil, если определение верно.
    var validationError: String? {
        let allowed = code.unicodeScalars.allSatisfy {
            switch $0 {
            case "a"..."z", "A"..."Z", "0"..."9", "_", "-": true
            default: false
            }
        }
        if code.isEmpty || code.unicodeScalars.count > Self.codeLength || !allowed { return "Неверный код упражнения" }
        if let base {
            return self == TrainingExercise(base) ? nil : "Код «\(code)» занят базовым упражнением"
        }
        if let error = Self.nameError(name) { return error }
        if !equipment.weightSteps.contains(weightStepKg) { return "\(name): шага \(WeightText.kilograms(weightStepKg)) кг у снаряда нет" }
        if equipment == .barbell {
            guard let barWeightKg, Equipment.barWeights.contains(barWeightKg) else { return "\(name): неверный вес грифа" }
        } else if barWeightKg != nil {
            return "\(name): гриф бывает только у штанги"
        }
        return nil
    }
}

// MARK: - JSON

/// В файле упражнение это два соседних ключа: `exercise` (код, как раньше) и `custom`
/// с определением, только у своих. JSON базового поэтому тот же, что до своих упражнений.
/// Владелец (`PlannedExercise`, `AssignedExercise`) пишет их в свой же объект.
extension TrainingExercise: Codable {
    private enum CodingKeys: String, CodingKey { case exercise, custom }

    private struct Definition: Codable {
        var name: String
        var equipment: Equipment
        var weightStepKg: Double
        var barWeightKg: Double?

        enum CodingKeys: String, CodingKey {
            case name, equipment
            case weightStepKg = "weight_step_kg"
            case barWeightKg = "bar_weight_kg"
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(String.self, forKey: .exercise)
        let definition = try container.decodeIfPresent(Definition.self, forKey: .custom)
        switch (Exercise(rawValue: code), definition) {
        case (let base?, nil):
            self.init(base)
        case (nil, let own?):
            self.init(code: code, name: own.name, equipment: own.equipment, weightStepKg: own.weightStepKg,
                      barWeightKg: own.barWeightKg)
        case (nil, nil):
            throw DecodingError.dataCorruptedError(forKey: .exercise, in: container,
                                                   debugDescription: "неизвестное упражнение «\(code)»")
        case (_?, _?):
            throw DecodingError.dataCorruptedError(forKey: .custom, in: container,
                                                   debugDescription: "код «\(code)» занят базовым упражнением")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(code, forKey: .exercise)
        guard base == nil else { return }
        try container.encode(Definition(name: name, equipment: equipment, weightStepKg: weightStepKg,
                                        barWeightKg: barWeightKg), forKey: .custom)
    }
}

// MARK: - Показ веса

/// Вес для экрана, истории и VoiceOver. Одно место на оба приложения: у своего веса «0 кг»
/// читалось бы как ошибка, а «10 кг» как вес всего подхода.
struct WeightDisplay: Sendable, Equatable {
    /// «60», «+10» или «свой вес».
    let value: String
    /// nil у «свой вес».
    let unit: String?
    /// Для VoiceOver: «60 килограммов», «свой вес плюс 10 килограммов».
    let spoken: String

    /// - Parameter equipment: nil, если упражнение неизвестно (чужая запись): тогда просто килограммы.
    init(_ kilograms: Double, _ equipment: Equipment?) {
        let number = WeightText.kilograms(kilograms)
        guard equipment == .bodyweight else {
            (value, unit, spoken) = (number, "кг", PlanText.spokenKilograms(kilograms))
            return
        }
        guard kilograms > 0 else {
            (value, unit, spoken) = ("свой вес", nil, "свой вес")
            return
        }
        (value, unit, spoken) = ("+\(number)", "кг", "свой вес плюс \(PlanText.spokenKilograms(kilograms))")
    }

    /// Одной строкой: «60 кг», «+10 кг», «свой вес».
    var text: String { unit.map { "\(value) \($0)" } ?? value }
}
