import Foundation

// Справочник своих упражнений. Каждая правка
// одной функцией меняет и справочник, и все дни: по отдельности они могли бы разойтись.

/// Запись справочника.
struct CustomExercise: Sendable, Equatable {
    var exercise: TrainingExercise
    /// Убранное упражнение пропадает из дней и из выбора, но не из справочника:
    /// по нему история показывает название старых подходов.
    var isRemoved = false
}

extension CustomExercise: Codable {
    enum CodingKeys: String, CodingKey { case isRemoved = "is_removed" }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(exercise: try TrainingExercise(from: decoder),
                  isRemoved: try container.decodeIfPresent(Bool.self, forKey: .isRemoved) ?? false)
    }

    func encode(to encoder: any Encoder) throws {
        try exercise.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isRemoved, forKey: .isRemoved)
    }
}

extension TrainingProgram {
    /// Свои упражнения, которые можно выбрать.
    var activeCustomExercises: [TrainingExercise] {
        customExercises.filter { !$0.isRemoved }.map(\.exercise)
    }

    /// Всё, что можно поставить в день: базовые, потом свои.
    var availableExercises: [TrainingExercise] { TrainingExercise.base + activeCustomExercises }

    /// Упражнение по коду из записи, в том числе убранное.
    func exercise(code: String) -> TrainingExercise? {
        Exercise(rawValue: code).map(TrainingExercise.init)
            ?? customExercises.first { $0.exercise.code == code }?.exercise
    }

    func exerciseName(code: String) -> String {
        exercise(code: code)?.name ?? Self.unknownExerciseName(code: code)
    }

    /// Название без справочника: программы нет или запись пришла с другого iPhone.
    /// Длинный код с UUID человеку ничего не говорит, чужой короткий код может сказать.
    static func unknownExerciseName(code: String) -> String {
        if let base = Exercise(rawValue: code) { return base.displayName }
        return code.hasPrefix(TrainingExercise.customCodePrefix) ? "Своё упражнение" : code
    }

    /// Дни, в которых стоит упражнение.
    func days(with code: String) -> [TrainingDay] {
        days.filter { $0.exercises.contains { $0.exercise.code == code } }
    }

    // MARK: - Правка. Каждая функция возвращает причину отказа и тогда ничего не меняет.

    /// Причина, по которой название не годится для своего упражнения с кодом `code`, или nil.
    func customNameError(_ name: String, code: String?) -> String? {
        if let error = TrainingExercise.nameError(name) { return error }
        let key = Self.nameKey(name)
        let isTaken = availableExercises.contains { $0.code != code && Self.nameKey($0.name) == key }
        return isTaken ? "Упражнение «\(name.trimmingCharacters(in: .whitespacesAndNewlines))» уже есть" : nil
    }

    @discardableResult
    mutating func addExercise(_ new: TrainingExercise) -> String? {
        if customExercises.count >= PlanLimits.customExercises {
            return "Своих упражнений не больше \(PlanLimits.customExercises), вместе с убранными"
        }
        // Код занимает и убранное упражнение: иначе его старые записи достались бы новому.
        if exercise(code: new.code) != nil { return "Код упражнения уже занят" }
        var new = new
        new.name = new.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = new.validationError ?? customNameError(new.name, code: nil) { return error }
        customExercises.append(CustomExercise(exercise: new))
        return nil
    }

    /// Меняет название, шаг и гриф. Плановые веса этого упражнения во всех днях приводятся
    /// к новой сетке: вес не с сетки не показать ни полем ввода, ни колёсиком.
    @discardableResult
    mutating func updateExercise(_ changed: TrainingExercise) -> String? {
        guard let index = customExercises.firstIndex(where: { $0.exercise.code == changed.code }) else {
            return "Своего упражнения с таким кодом нет"
        }
        if changed.equipment != customExercises[index].exercise.equipment { return "Снаряд после создания не меняется" }
        var changed = changed
        changed.name = changed.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = changed.validationError ?? customNameError(changed.name, code: changed.code) { return error }
        customExercises[index].exercise = changed
        for day in days.indices { days[day] = withCatalog(days[day]) }
        return nil
    }

    @discardableResult
    mutating func removeExercise(code: String) -> String? {
        guard let index = customExercises.firstIndex(where: { $0.exercise.code == code && !$0.isRemoved }) else {
            return "Своего упражнения с таким кодом нет"
        }
        if let day = days(with: code).first(where: { $0.exercises.count == 1 }) {
            return "Убрать нельзя: в дне «\(day.title)» это единственное упражнение"
        }
        customExercises[index].isRemoved = true
        for day in days.indices { days[day].exercises.removeAll { $0.exercise.code == code } }
        return nil
    }

    /// Возвращает в выбор. В дни упражнение само не встаёт: какие были веса, уже неизвестно.
    @discardableResult
    mutating func restoreExercise(code: String) -> String? {
        guard let index = customExercises.firstIndex(where: { $0.exercise.code == code && $0.isRemoved }) else {
            return "Убранного упражнения с таким кодом нет"
        }
        if let error = customNameError(customExercises[index].exercise.name, code: code) { return error }
        customExercises[index].isRemoved = false
        return nil
    }

    /// Правка дня или новый день (id которого в программе ещё нет). Определения своих
    /// упражнений берутся из справочника: редактор мог быть открыт до их правки.
    mutating func saveDay(_ day: TrainingDay) {
        let day = withCatalog(day)
        if let index = days.firstIndex(where: { $0.id == day.id }) {
            days[index] = day
        } else {
            days.append(day)
        }
    }

    private func withCatalog(_ day: TrainingDay) -> TrainingDay {
        var day = day
        for index in day.exercises.indices {
            let old = day.exercises[index].exercise
            guard let current = customExercises.first(where: { $0.exercise.code == old.code })?.exercise,
                  current != old else { continue }
            day.exercises[index].exercise = current
            day.exercises[index].planWeightKg = current.nearestPlanWeight(day.exercises[index].planWeightKg)
        }
        return day
    }

    /// Часть `validationError`: справочник верен сам по себе и согласован с днями.
    var customExercisesError: String? {
        if customExercises.count > PlanLimits.customExercises { return "Слишком много своих упражнений" }
        if Set(customExercises.map(\.exercise.code)).count != customExercises.count { return "Повторяется код своего упражнения" }
        for item in customExercises {
            if let error = item.exercise.validationError { return error }
            if item.exercise.base != nil { return "\(item.exercise.name): это базовое упражнение" }
            if !item.isRemoved, let error = customNameError(item.exercise.name, code: item.exercise.code) { return error }
        }
        let known = Set(availableExercises)
        for day in days {
            if let item = day.exercises.first(where: { !known.contains($0.exercise) }) {
                return "\(day.title): упражнения «\(item.exercise.name)» нет в справочнике"
            }
        }
        return nil
    }

    private static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
