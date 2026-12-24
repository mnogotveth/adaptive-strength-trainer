// Контракт модуля-заменителя WatchKit. Только для scripts/typecheck-apps.sh.
//
// Использует каждое объявление из WatchKit.swift так, как его описывает
// документация Apple, и закрепляет точные типы. Настоящего WatchKit без SDK watchOS
// нет, поэтому контракт собирается только с заменой: он ловит случайную порчу
// WatchKit.swift (сменили тип, убрали член, случай перечисления), но не доказывает,
// что замена совпадает с SDK. Это держится на ссылках на документацию.
//
// Файл проверяется в режиме компилятора -verify: любая диагностика, кроме заранее
// записанной в комментарии-ожидании, это ошибка (то есть и любое предупреждение).
// Ожидание здесь одно (предупреждение и его пояснение, в contractResilience),
// и скрипт разрешает только его. Само слово ожидания в пояснениях не писать:
// -verify ищет его во всех комментариях файла.

import WatchKit

/// Компилируется, только если тип значения совпадает с T в точности.
/// Параметр inout не допускает неявных преобразований (обёртки в Optional,
/// Double <-> CGFloat), поэтому `let x: Float? = level` прошёл бы, а это нет.
private func requireExactType<T>(_ value: inout T, _ type: T.Type) {}

private func requireSendable<T: Sendable>(_ type: T.Type) {}

func contractBattery() -> String {
    var device = WKInterfaceDevice.current()
    requireExactType(&device, WKInterfaceDevice.self)

    device.isBatteryMonitoringEnabled = true
    var monitoring = device.isBatteryMonitoringEnabled
    requireExactType(&monitoring, Bool.self)

    var level = device.batteryLevel
    requireExactType(&level, Float.self)

    var state = device.batteryState
    requireExactType(&state, WKInterfaceDeviceBatteryState.self)
    requireSendable(WKInterfaceDeviceBatteryState.self)

    // Закрепляет набор случаев: лишний или недостающий случай в замене даст ошибку.
    switch state {
    case .unknown: return "неизвестно"
    case .unplugged: return "от батареи"
    case .charging: return "заряжается"
    case .full: return "заряжено"
    @unknown default: return "неизвестно"
    }
}

func contractHaptic() {
    var type = WKHapticType.notification
    requireExactType(&type, WKHapticType.self)
    requireSendable(WKHapticType.self)
    let play: (WKHapticType) -> Void = WKInterfaceDevice.current().play
    play(type)
}

/// Закрепляет «устойчивость» перечисления. По настоящему перечислению из
/// Objective-C switch без `@unknown default` даёт предупреждение (в Swift 6 ошибку):
/// в будущих версиях могут появиться новые случаи. Если модуль-заменитель собрать
/// без -enable-library-evolution, предупреждения не будет, и -verify это поймает.
func contractResilience(_ state: WKInterfaceDeviceBatteryState) -> Int {
    switch state { // expected-warning {{may have additional unknown values}} expected-note {{handle unknown values using "@unknown default"}}
    case .unknown: return 0
    case .unplugged: return 1
    case .charging: return 2
    case .full: return 3
    }
}
