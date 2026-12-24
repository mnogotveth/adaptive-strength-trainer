import Foundation

// Расчётный максимум: вес, который человек поднял бы один раз (docs/research/one-rep-max.md).

/// Формула Эпли: `вес × (1 + n / 30)`, где `n` это повторения до отказа.
///
/// Подходы до отказа мы не просим, поэтому до отказа недостаёт запаса: `n` = сделанные
/// повторения плюс отметка запаса. От отметки берётся нижняя граница, чтобы не завышать.
enum OneRepMax {
    /// Дальше формула ненадёжна: связь веса и повторений перестаёт быть прямой.
    static let maxRepsToFailure = 10

    /// nil: запас не отмечен, повторений до отказа больше 10 или вход неверный.
    static func estimate(weightKg: Double, reps: Int, reserve: Recording.RepsInReserve?) -> Double? {
        guard weightKg.isFinite, weightKg > 0, (1...maxRepsToFailure).contains(reps), let reserve else { return nil }
        let repsToFailure = reps + reserve.minReps
        guard repsToFailure <= maxRepsToFailure else { return nil }
        // Одно повторение без запаса это и есть максимум. Формула добавила бы к нему 3,3 %.
        if repsToFailure == 1 { return weightKg }
        return weightKg * (1 + Double(repsToFailure) / 30)
    }
}

extension Recording.RepsInReserve {
    /// Наименьший запас, повторения. «3+» открыт сверху, поэтому берётся 3.
    var minReps: Int {
        switch self {
        case .zero: 0
        case .oneOrTwo: 1
        case .threeOrMore: 3
        }
    }
}
