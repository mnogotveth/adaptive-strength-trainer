import Foundation

/// Вектор из трёх чисел. Свой тип, чтобы общая логика не зависела от CoreMotion и simd.
struct Vector3: Sendable, Equatable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    /// Скалярное произведение: длина проекции одного вектора на другой, умноженная на длину другого.
    func dot(_ other: Vector3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    var length: Double {
        dot(self).squareRoot()
    }

    /// Все три компоненты конечны (нет NaN и бесконечностей).
    var isFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite
    }
}

/// Один замер CMDeviceMotion, переведённый в свои типы на краю приложения.
///
/// Код часов берёт из CMDeviceMotion отметку времени и два вектора и кладёт их сюда.
/// Дальше вся логика работает только с этим типом и проверяется самотестом без часов.
struct MotionSample: Sendable, Equatable {
    /// Отметка времени замера, секунды. Начало отсчёта любое (например, CMLogItem.timestamp),
    /// важны только разности.
    var time: Double
    /// CMDeviceMotion.userAcceleration: ускорение без силы тяжести, в g, в осях часов.
    var userAcceleration: Vector3
    /// CMDeviceMotion.gravity: направление силы тяжести (к Земле), в g, в осях часов.
    var gravity: Vector3
}
