import Foundation

/// Удар сердца из серии HealthKit (`HKHeartbeatSeriesQuery`), переведённый на краю приложения.
///
/// Свой тип вместо типов HealthKit нужен, чтобы расчёт жил в `Shared/` на чистом Foundation
/// и проверялся самотестом без Xcode.
struct Heartbeat: Sendable, Equatable {
    /// Время удара от начала серии, с.
    var timeSinceSeriesStart: Double
    /// Перед ударом был пропуск в записи: интервал от предыдущего удара не измерен
    /// (между ними могли быть удары, которые часы не увидели).
    var precededByGap: Bool
}

/// Что стало с межударным интервалом. Статус ровно один: проверки идут по порядку, первая сработавшая побеждает.
enum RRIntervalStatus: String, Sendable, Equatable, CaseIterable {
    /// Годный интервал: участвует в среднем, SDNN и в разностях с годными соседями.
    case accepted
    /// Перед конечным ударом пропуск записи: интервал не измерен. Это «нет данных»,
    /// а не артефакт, поэтому в долю артефактов не входит.
    case gap
    /// Время удара не конечное или интервал ≤ 0 (повтор, обратный ход времени).
    case invalidTime
    /// Вне физиологического диапазона (по умолчанию 400–2000 мс, пульс 30–150 уд/мин).
    case outOfRange
    /// Слишком сильно отличается от медианы соседей (по умолчанию больше 20 %).
    case relativeDeviation
}

/// Межударный интервал между ударами `endBeatIndex − 1` и `endBeatIndex`.
struct RRInterval: Sendable, Equatable {
    let endBeatIndex: Int
    /// Длительность, мс. Для `gap` и `invalidTime` записана как получилась (может быть NaN):
    /// так на экране проверки данных видно, что именно пришло из HealthKit.
    let durationMs: Double
    let status: RRIntervalStatus
}
