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
