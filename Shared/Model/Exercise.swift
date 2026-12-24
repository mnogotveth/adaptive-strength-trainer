import Foundation

/// Крайнее положение штанги (и запястья) в повторении.
enum BarPosition: String, CaseIterable, Sendable {
    case top, bottom

    var opposite: BarPosition {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

/// Базовые упражнения, в которых считаем повторения.
/// Упражнение известно из программы тренировки, автоматически его не распознаём.
enum Exercise: String, Codable, CaseIterable, Sendable {
    case squat, benchPress, deadlift, overheadPress

    var displayName: String {
        switch self {
        case .squat: return "Присед"
        case .benchPress: return "Жим лёжа"
        case .deadlift: return "Становая тяга"
        case .overheadPress: return "Жим стоя"
        }
    }

    /// Откуда начинается каждое повторение.
    /// Присед и жим лёжа начинаются сверху (штанга на плечах или на вытянутых руках),
    /// становая тяга с пола и жим стоя от груди начинаются снизу.
    var startPosition: BarPosition {
        switch self {
        case .squat, .benchPress: return .top
        case .deadlift, .overheadPress: return .bottom
        }
    }

    /// Крайняя точка, по которой считаем повторения: дальняя от старта.
    ///
    /// Почему дальняя. Набор из n повторений проходит дальнюю точку n раз,
    /// а стартовую n + 1 раз (первый уход и последнее возвращение тоже дают горб
    /// ускорения). Кроме того, у дальней точки горб обычно «двойной»: торможение
    /// ухода плюс разгон возврата, поэтому он сильный. При медленном подъёме и быстром
    /// опускании (становая, жим стоя) он может распасться на две половины; счёт от этого
    /// не страдает: засчитывается одна половина, вторую поглощает перевзвод
    /// (docs/defense/rep-counting.md, ограничение 9).
    var countedTurn: BarPosition {
        startPosition.opposite
    }
}
