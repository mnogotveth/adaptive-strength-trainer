// Модуль-заменитель WatchKit. Только для scripts/typecheck-apps.sh, в цели Xcode не входит.
//
// Зачем. Код часов проверяется через Mac Catalyst (SDK macOS 15.5), а WatchKit
// в этом SDK нет совсем: без замены `import WatchKit` в коде часов не прошёл бы.
// Скрипт собирает этот файл в отдельный модуль с именем WatchKit во временную
// папку (swiftc -emit-module) и показывает его проверке часов через -I.
//
// Почему -enable-library-evolution. Настоящее перечисление WatchKit пришло из
// Objective-C (NS_ENUM), и switch по нему без `@unknown default` даёт
// предупреждение. Обычное перечисление Swift из чужого модуля так себя не ведёт,
// а «устойчивое» (resilient, модуль собран с library evolution) ведёт так же,
// как настоящее. Это закреплено в WatchKitContract.swift.
//
// Откуда сигнатуры. SDK watchOS без Xcode нет, поэтому сверить объявления с SDK
// нельзя: они переписаны с документации Apple (просмотрена 2026-11-22). Документация
// показывает самый новый SDK, а не watchOS 11.5 из Xcode 16.4. WatchKitContract.swift
// защищает только от случайной порчи этого файла, правильность держится на ссылках.
//
// Правила (как для WatchShims.swift):
// - символ добавляется, только когда его использует код часов, и сразу вместе
//   со строками в WatchKitContract.swift (имена сверяет сторож полноты в скрипте);
// - у каждого объявления ссылка на документацию;
// - тела только fatalError: код никогда не запускается, он нужен для проверки типов;
// - файл собирается с -warnings-as-errors, предупреждений быть не должно.

import Foundation

/// Состояние батареи часов.
/// https://developer.apple.com/documentation/watchkit/wkinterfacedevicebatterystate
/// В документации: случаи charging, full, unknown, unplugged; init?(rawValue: Int); Sendable.
/// Числовые значения случаев в документации не показаны. Порядок 0...3 взят по аналогии
/// с UIDeviceBatteryState и не подтверждён: в коде на rawValue не полагаться.
public enum WKInterfaceDeviceBatteryState: Int, Sendable {
    case unknown = 0
    case unplugged = 1
    case charging = 2
    case full = 3
}

/// Виды вибрации. В документации: enum WKHapticType: Int, Sendable; объявлен один случай,
/// который использует код часов (всего их больше). Числовое значение не подтверждено:
/// в коде на rawValue не полагаться.
/// https://developer.apple.com/documentation/watchkit/wkhaptictype
public enum WKHapticType: Int, Sendable {
    /// https://developer.apple.com/documentation/watchkit/wkhaptictype/notification
    case notification = 0
}

/// Сведения о часах. В документации «class WKInterfaceDevice» от NSObject,
/// без @MainActor и без Sendable (для сравнения: у UIDevice документация
/// показывает @MainActor). https://developer.apple.com/documentation/watchkit/wkinterfacedevice
open class WKInterfaceDevice: NSObject {
    /// «class func current() -> WKInterfaceDevice»
    /// https://developer.apple.com/documentation/watchkit/wkinterfacedevice/current()
    open class func current() -> WKInterfaceDevice {
        fatalError("только для проверки типов")
    }

    /// «var isBatteryMonitoringEnabled: Bool { get set }», по умолчанию false.
    /// https://developer.apple.com/documentation/watchkit/wkinterfacedevice/isbatterymonitoringenabled
    open var isBatteryMonitoringEnabled: Bool {
        get { fatalError("только для проверки типов") }
        set { fatalError("только для проверки типов") }
    }

    /// «var batteryLevel: Float { get }»: от 0.0 до 1.0, при выключенном наблюдении -1.0.
    /// https://developer.apple.com/documentation/watchkit/wkinterfacedevice/batterylevel
    open var batteryLevel: Float {
        fatalError("только для проверки типов")
    }

    /// «var batteryState: WKInterfaceDeviceBatteryState { get }»
    /// https://developer.apple.com/documentation/watchkit/wkinterfacedevice/batterystate
    open var batteryState: WKInterfaceDeviceBatteryState {
        fatalError("только для проверки типов")
    }

    /// «func play(_ type: WKHapticType)»
    /// https://developer.apple.com/documentation/watchkit/wkinterfacedevice/play(_:)
    open func play(_ type: WKHapticType) {
        fatalError("только для проверки типов")
    }
}
