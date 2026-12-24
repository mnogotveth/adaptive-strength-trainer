// Замены для API часов, которые в SDK Mac Catalyst есть, но помечены недоступными.
// Только для scripts/typecheck-apps.sh: файл компилируется вместе с Watch/ и Shared/
// при проверке типов кода часов и не входит в цели Xcode (папка scripts/ в project.yml
// не указана). В настоящей сборке для watchOS эти объявления берутся из SDK.
//
// Как это работает (правила компилятора Swift 6.1):
// - тип верхнего уровня, объявленный в своём модуле, заслоняет одноимённый тип
//   из импортированного модуля (lib/AST/NameLookup.cpp: «Top-level type declarations
//   in a module shadow other declarations visible through the module's imports»);
//   поэтому заменённый тип объявлен целиком, со всеми нужными членами;
// - член (инициализатор, метод) из своего расширения с той же сигнатурой не спорит
//   с недоступным членом SDK: решатель типов штрафует ссылку на недоступное объявление
//   (SK_Unavailable, «use of an unavailable declaration», include/swift/Sema/ConstraintSystem.h)
//   и выбирает доступное.
// Обязательный метод протокола SDK заменой убрать нельзя (см. typecheck-without-xcode.md).
//
// Правила для этого файла:
// - замена добавляется, только когда код часов использует watch-only API,
//   и только вместе со строками в WatchShimsContract.swift (сторож полноты в скрипте
//   требует, чтобы каждое имя отсюда, включая метки параметров, было в коде контракта;
//   перегрузку с уже знакомыми метками он не отличит, за ней следить самому);
// - у каждого объявления источник: заголовок или интерфейс SDK со строками
//   и ссылка на документацию Apple;
// - тела только fatalError("только для проверки типов"): код никогда не запускается;
// - предупреждений быть не должно (файл собирается с -warnings-as-errors);
// - в коде часов не делать switch по перечислениям отсюда: своё перечисление ведёт
//   себя не как перечисление SDK (switch без `@unknown default` не даёт предупреждения).
//
// Пути заголовков ниже даны внутри SDK macOS 15.5
// (/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk):
// HealthKit: System/Library/Frameworks/HealthKit.framework/Headers/,
// SwiftUI: System/iOSSupport/System/Library/Frameworks/SwiftUI.framework/Modules/
//          SwiftUI.swiftmodule/arm64e-apple-ios-macabi.swiftinterface.

import HealthKit
import SwiftUI

// MARK: - HKWorkoutSession на часах

// HKWorkoutSession.h, строки 153-155: initWithHealthStore:configuration:error:
// API_AVAILABLE(watchos(5.0)) API_UNAVAILABLE(ios, tvos) API_UNAVAILABLE(macos, macCatalyst).
// HKWorkoutSession.h, строка 228: associatedWorkoutBuilder API_AVAILABLE(watchos(5.0)) API_UNAVAILABLE(ios).
// Сам класс HKWorkoutSession доступен и на iOS 17 (строка 54), поэтому заменены только члены.
// https://developer.apple.com/documentation/healthkit/hkworkoutsession/init(healthstore:configuration:)
// https://developer.apple.com/documentation/healthkit/hkworkoutsession/associatedworkoutbuilder()
extension HKWorkoutSession {
    convenience init(healthStore: HKHealthStore, configuration workoutConfiguration: HKWorkoutConfiguration) throws {
        fatalError("только для проверки типов")
    }

    func associatedWorkoutBuilder() -> HKLiveWorkoutBuilder {
        fatalError("только для проверки типов")
    }
}

// MARK: - HKLiveWorkoutBuilder

// HKLiveWorkoutBuilder.h, строки 19-61: @protocol HKLiveWorkoutBuilderDelegate <NSObject>,
// API_AVAILABLE(watchos(5.0)) API_UNAVAILABLE(ios). Два обязательных метода: строки 31 и 39.
// Необязательные методы (didBegin/didEnd активности, строки 50 и 59) не объявлены:
// код часов их пока не использует.
// https://developer.apple.com/documentation/healthkit/hkliveworkoutbuilderdelegate
protocol HKLiveWorkoutBuilderDelegate: NSObjectProtocol {
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>)
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder)
}

// HKLiveWorkoutBuilder.h, строки 63-116: @interface HKLiveWorkoutBuilder : HKWorkoutBuilder,
// NS_SWIFT_SENDABLE (отсюда @unchecked Sendable), API_AVAILABLE(watchos(5.0)) API_UNAVAILABLE(ios).
// Члены, унаследованные от настоящего доступного HKWorkoutBuilder, остаются настоящими.
// https://developer.apple.com/documentation/healthkit/hkliveworkoutbuilder
class HKLiveWorkoutBuilder: HKWorkoutBuilder, @unchecked Sendable {
    // Строки 68-70: initWithHealthStore:configuration:device: NS_UNAVAILABLE.
    @available(*, unavailable)
    override init(healthStore: HKHealthStore, configuration: HKWorkoutConfiguration, device: HKDevice?) {
        fatalError("только для проверки типов")
    }

    // Строка 76: @property (weak) id<HKLiveWorkoutBuilderDelegate> delegate.
    weak var delegate: (any HKLiveWorkoutBuilderDelegate)?

    // Строка 82: @property (weak, readonly) HKWorkoutSession *workoutSession.
    var workoutSession: HKWorkoutSession? {
        fatalError("только для проверки типов")
    }

    // Строка 92: @property (assign) BOOL shouldCollectWorkoutEvents.
    var shouldCollectWorkoutEvents: Bool {
        get { fatalError("только для проверки типов") }
        set { fatalError("только для проверки типов") }
    }

    // Строка 98: @property (strong, nullable) HKLiveWorkoutDataSource *dataSource.
    var dataSource: HKLiveWorkoutDataSource? {
        get { fatalError("только для проверки типов") }
        set { fatalError("только для проверки типов") }
    }

    // Строка 106: @property (assign, readonly) NSTimeInterval elapsedTime.
    var elapsedTime: TimeInterval {
        fatalError("только для проверки типов")
    }

    // Строка 114: @property (copy, readonly, nullable) HKWorkoutActivity *currentWorkoutActivity,
    // API_AVAILABLE(watchos(9.0)).
    var currentWorkoutActivity: HKWorkoutActivity? {
        fatalError("только для проверки типов")
    }
}

// MARK: - HKLiveWorkoutDataSource

// HKLiveWorkoutDataSource.h, строки 21-65: @interface HKLiveWorkoutDataSource : NSObject,
// NS_SWIFT_SENDABLE, API_AVAILABLE(watchos(5.0)) API_UNAVAILABLE(ios).
// https://developer.apple.com/documentation/healthkit/hkliveworkoutdatasource
class HKLiveWorkoutDataSource: NSObject, @unchecked Sendable {
    // Строка 26: init NS_UNAVAILABLE.
    @available(*, unavailable)
    override init() {
        fatalError("только для проверки типов")
    }

    // Строки 43-44: initWithHealthStore:workoutConfiguration: (конфигурация nullable).
    init(healthStore: HKHealthStore, workoutConfiguration configuration: HKWorkoutConfiguration?) {
        fatalError("только для проверки типов")
    }

    // Строка 32: @property (copy, readonly) NSSet<HKQuantityType *> *typesToCollect.
    var typesToCollect: Set<HKQuantityType> {
        fatalError("только для проверки типов")
    }

    // Строки 54-55: enableCollectionForType:predicate: (predicate nullable).
    func enableCollection(for quantityType: HKQuantityType, predicate: NSPredicate?) {
        fatalError("только для проверки типов")
    }

    // Строка 63: disableCollectionForType:.
    func disableCollection(for quantityType: HKQuantityType) {
        fatalError("только для проверки типов")
    }
}

// MARK: - Колёсико Digital Crown (SwiftUI)

// Интерфейс SwiftUI, строки 6258-6272: enum DigitalCrownRotationalSensitivity : Sendable
// (case low, medium, high), @available(watchOS 6.0, *) @available(iOS, unavailable).
// Equatable и Hashable добавлены расширениями в строках 21798 и 21804.
// https://developer.apple.com/documentation/swiftui/digitalcrownrotationalsensitivity
enum DigitalCrownRotationalSensitivity: Hashable, Sendable {
    case low
    case medium
    case high
}

// Интерфейс SwiftUI, строки 6273-6291 (объявление в строке 6283), watchOS 6.0,
// @available(iOS, unavailable). В SDK у него пометка @_disfavoredOverload, и вызов
// без `by:` на watchOS 9+ выбирает другую перегрузку (строка 6311, с onChange: и onIdle:).
// Здесь одна замена на оба вида вызова: контракт проверяет, что оба вызова сходятся
// и с SDK, и с этой заменой. Аргументы onChange:/onIdle: замена не принимает, такой
// код даст ложную ошибку, и тогда замену нужно расширить вместе с контрактом.
// https://developer.apple.com/documentation/swiftui/view/digitalcrownrotation(_:from:through:by:sensitivity:iscontinuous:ishapticfeedbackenabled:)
extension View {
    nonisolated func digitalCrownRotation<V>(
        _ binding: Binding<V>,
        from minValue: V,
        through maxValue: V,
        by stride: V.Stride? = nil,
        sensitivity: DigitalCrownRotationalSensitivity = .high,
        isContinuous: Bool = false,
        isHapticFeedbackEnabled: Bool = true
    ) -> some View where V: BinaryFloatingPoint, V.Stride: BinaryFloatingPoint {
        self
    }
}
