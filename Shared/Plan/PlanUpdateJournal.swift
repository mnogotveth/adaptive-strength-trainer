import Foundation

// Журнал изменений плана, plan_updates.json рядом с program.json. Помнит то, чего нет ни в программе,
// ни в записях: какие записи уже учтены, с каких повторений начинал пользователь
// и что показать в блоке «План обновлён».

/// Вес и повторения: всё, что приложение меняет в упражнении программы само.
struct PlanLoad: Codable, Sendable, Equatable {
    var weightKg: Double
    var reps: Int

    enum CodingKeys: String, CodingKey {
        case reps
        case weightKg = "weight_kg"
    }

    /// Вес на сетке здесь не проверить: журнал не знает снаряда. Это делает программа.
    var isValid: Bool {
        weightKg.isFinite && weightKg >= 0 && PlanLimits.reps.contains(reps)
    }
}

/// Одно изменение упражнения программы.
struct PlanChange: Codable, Sendable, Equatable, Identifiable {
    enum Reason: String, Codable, Sendable {
        case easier, harder
        case missedReps = "missed_reps"
        /// Отметка последнего подхода сдвиг не объясняет: вес сменился ещё по ходу
        /// тренировки, и план берёт его.
        case lastSet = "last_set"
    }

    /// id упражнения в программе: одно и то же упражнение в двух днях это два разных id.
    var id: UUID
    var old: PlanLoad
    var new: PlanLoad
    /// Исходные повторения до изменения. Нужны, чтобы «Вернуть» вернуло и их.
    var baseReps: Int
    var reason: Reason
    var missedReps: Int

    enum CodingKeys: String, CodingKey {
        case id, old, new, reason
        case baseReps = "base_reps"
        case missedReps = "missed_reps"
    }
}

/// Исходные повторения упражнения, пока приложение держит в программе другие.
struct PlanBaseReps: Codable, Sendable, Equatable, Identifiable {
    var id: UUID
    var baseReps: Int
    /// Сколько повторений поставило приложение. Если в программе другое число, его ввёл
    /// пользователь, и запись больше не действует.
    var reps: Int

    enum CodingKeys: String, CodingKey {
        case id, reps
        case baseReps = "base_reps"
    }
}

struct PlanUpdateJournal: PlanDocument {
    static let supportedVersions = 1...1

    /// Имена папок учтённых записей.
    var processed: [String]
    /// Начало самой новой учтённой тренировки. Всё, что началось раньше, план не меняет.
    var processedUntil: Date
    var baseReps: [PlanBaseReps] = []
    /// Что показать в блоке «План обновлён». Пусто: блока нет.
    var changes: [PlanChange] = []

    var formatVersion: Int { 1 }

    var validationError: String? {
        if processed.contains("") { return "Пустое имя записи" }
        if !changes.allSatisfy({ $0.old.isValid && $0.new.isValid && $0.missedReps >= 0
                && PlanLimits.reps.contains($0.baseReps) }) { return "Неверные числа изменения" }
        if !baseReps.allSatisfy({ PlanLimits.reps.contains($0.baseReps) && PlanLimits.reps.contains($0.reps) }) {
            return "Неверные исходные повторения"
        }
        if Set(changes.map(\.id)).count != changes.count || Set(baseReps.map(\.id)).count != baseReps.count {
            return "Повторяется идентификатор упражнения"
        }
        return nil
    }

    /// Начало журнала. Всё, что было до него, считается учтённым: тренировки до появления
    /// этой возможности не должны внезапно изменить план. По имени отмечены записи,
    /// которые уже здесь, по времени те, что ещё едут с часов.
    static func start(records: [Recording.SessionOverview], now: Date) -> PlanUpdateJournal {
        PlanUpdateJournal(processed: records.map(\.folderName).sorted(), processedUntil: now)
    }

    /// Исходные повторения упражнения. Сам пользователь ввёл другое число: исходным
    /// становится оно.
    func baseReps(of item: PlannedExercise) -> Int {
        baseReps.first { $0.id == item.id && $0.reps == item.reps }?.baseReps ?? item.reps
    }

    mutating func setBaseReps(_ base: Int, for item: PlannedExercise) {
        baseReps.removeAll { $0.id == item.id }
        if item.reps != base { baseReps.append(PlanBaseReps(id: item.id, baseReps: base, reps: item.reps)) }
    }
}

extension PlanUpdateJournal {
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case processed, changes
        case processedUntil = "processed_until"
        case baseReps = "base_reps"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(processed: try container.decode([String].self, forKey: .processed),
                  processedUntil: try container.decode(Date.self, forKey: .processedUntil),
                  baseReps: try container.decode([PlanBaseReps].self, forKey: .baseReps),
                  changes: try container.decode([PlanChange].self, forKey: .changes))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(processed, forKey: .processed)
        try container.encode(processedUntil, forKey: .processedUntil)
        try container.encode(baseReps, forKey: .baseReps)
        try container.encode(changes, forKey: .changes)
    }
}
