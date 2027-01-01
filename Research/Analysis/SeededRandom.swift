import Foundation

/// Генератор псевдослучайных чисел с фиксированным зерном (алгоритм SplitMix64).
/// Нужен, чтобы «шум» в тестах и перестановки в расчётах были одинаковыми при каждом запуске
/// и результаты повторялись.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Нормально распределённое число со средним 0 и отклонением `sigma`
    /// (преобразование Бокса — Мюллера).
    mutating func gaussian(sigma: Double = 1) -> Double {
        let u1 = Double.random(in: Double.ulpOfOne..<1, using: &self)
        let u2 = Double.random(in: 0..<1, using: &self)
        return sigma * (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}
