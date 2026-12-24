import Foundation

/// Простейший набор проверок для самотеста без Xcode.
/// Когда появится Xcode, эти проверки можно будет перенести в XCTest.
final class TestRunner {
    private(set) var passed = 0
    private(set) var failures: [String] = []

    /// Заголовок группы проверок.
    func section(_ title: String) {
        print("\n== \(title)")
    }

    /// Пояснение в выводе, не проверка.
    func info(_ text: String) {
        print("    \(text)")
    }

    func check(_ condition: Bool, _ description: String) {
        if condition {
            passed += 1
            print("  ✓ \(description)")
        } else {
            failures.append(description)
            print("  ✗ \(description)")
        }
    }

    func checkClose(_ actual: Double, _ expected: Double, tolerance: Double, _ description: String) {
        check(abs(actual - expected) <= tolerance,
              "\(description): получено \(fmt(actual)), ожидалось \(fmt(expected)) ± \(fmt(tolerance))")
    }

    /// Печатает итог и возвращает код выхода программы: 0 — всё прошло, 1 — есть ошибки.
    func summary() -> Int32 {
        print("\nИтог: прошло \(passed), не прошло \(failures.count)")
        for failure in failures {
            print("  ✗ \(failure)")
        }
        return failures.isEmpty ? 0 : 1
    }
}

/// Короткая запись числа: `digits` значащих цифр.
func fmt(_ x: Double, _ digits: Int = 4) -> String {
    String(format: "%.\(digits)g", x)
}

/// Среднеквадратичное значение (RMS) — «средняя сила» сигнала.
func rms<C: Collection>(_ x: C) -> Double where C.Element == Double {
    guard !x.isEmpty else { return 0 }
    return (x.reduce(0) { $0 + $1 * $1 } / Double(x.count)).squareRoot()
}

/// Генератор псевдослучайных чисел с фиксированным зерном (алгоритм SplitMix64).
/// Нужен, чтобы «шум» в тестах был одинаковым при каждом запуске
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
