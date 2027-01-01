import Foundation

// Итог одной загрузки готовности целиком.
//
// Хранится в файле, чтобы после перезапуска приложения сегодняшняя зона была сразу: иначе
// часы получали бы задание без поправки, пока идёт новый расчёт. Это снимок, а не источник
// данных: не прочитался или устарел, считаем заново по «Здоровью».

/// Публикуется и сохраняется целиком, чтобы индекс не оказался от одной загрузки, а счётчики от другой.
struct ReadinessOutcome: PlanDocument {
    /// 2: ряды графиков хранят значения дней и среднее отдельно. 3: добавлена предварительная
    /// оценка, файл версии 2 читается и без неё. Файл версии 1 не читается,
    /// итог считается заново при открытии. Если этот первый расчёт не удастся, зоны на сегодня
    /// не будет, хотя в старом файле она была: такое возможно один раз, в день обновления.
    static let supportedVersions = 2...3

    var formatVersion = 3
    var result: ReadinessResult
    /// Предварительная оценка, пока норма набирается. Отдельно от `result`: веса и задание
    /// для часов берутся только из него.
    var early: ReadinessResult?
    var tally: ReadinessInput.Tally
    /// «Серии ударов: текст ошибки» и т. п.
    var readErrors: [String]
    /// Ряды для графиков и зоны прошлых дней. На индекс не влияют.
    var history: ReadinessHistory
    /// Почему история неполная: ошибки всех запросов (индекса тоже) и непрочитанные серии.
    var historyErrors: [String]
    /// Последний замер вариабельности, который вошёл в расчёт. nil: замеров нет.
    var lastHRV: Date?
    /// Начала тренировок, о которых расчёт знал: замеры после них он не брал.
    var trainingStarts: [Date]
    /// Момент начала чтения: его день и считали. Чтение могло закончиться уже после полуночи.
    var startedAt: Date
    var computedAt: Date

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case result, early, tally, history
        case readErrors = "read_errors"
        case historyErrors = "history_errors"
        case lastHRV = "last_hrv"
        case trainingStarts = "training_starts"
        case startedAt = "started_at"
        case computedAt = "computed_at"
    }

    /// Прочитано всё, что нужно индексу. Ошибки одной только истории зону не портят.
    var isComplete: Bool { readErrors.isEmpty && tally.seriesFailed == 0 }

    /// Почему итог неполный; nil, если полный.
    var incompleteReason: String? {
        if let error = readErrors.first { return error }
        return tally.seriesFailed > 0 ? "Не прочитано серий ударов: \(tally.seriesFailed)" : nil
    }

    var validationError: String? {
        // Множитель сразу идёт в вес на штанге, поэтому проверяется и при чтении своего файла.
        guard result.loadMultiplier > 0 && result.loadMultiplier <= 1 else { return "Множитель готовности вне (0, 1]" }
        if let early, early.loadMultiplier != 1 { return "Предварительная оценка не должна менять вес" }
        return nil
    }
}
