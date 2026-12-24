// Контракт замен из WatchShims.swift. Только для scripts/typecheck-apps.sh.
//
// Зачем. Замены переписаны руками, и в них легко ошибиться: не тот тип свойства,
// не та метка аргумента. Тогда проверка часов «пропустит» код, который в Xcode
// не соберётся. Контракт использует каждое объявление замен так, как оно объявлено
// в SDK, и закрепляет точные типы. Скрипт компилирует этот файл дважды:
//
// Проход А: контракт против настоящего SDK, без замен, в режиме компилятора -verify.
//   Символы часов в Catalyst недоступны, поэтому на строках с ними есть ошибки
//   «is unavailable», и каждая такая ошибка заранее записана в конце строки особым
//   комментарием-ожиданием (его вид виден ниже, у класса ContractBuilderDelegate).
//   -verify требует точного совпадения: лишняя ошибка (не та метка, не тот тип,
//   нет такого члена) или недостающая (символ вдруг стал доступен, замена не нужна)
//   это провал. Значит, за вычетом недоступности весь текст контракта сходится
//   с настоящими объявлениями SDK.
// Проход Б: тот же контракт вместе с WatchShims.swift, с -warnings-as-errors.
//   Должен пройти чисто. Раз один и тот же текст сходится и с SDK, и с заменами,
//   замены повторяют SDK во всём, что использует контракт.
//
// Разрешены только ожидания ошибки с текстом «is unavailable in Mac Catalyst»
// или «is unavailable in iOS» (с числом, если в строке их несколько). Скрипт
// проверяет это до прохода А: иначе ожидание вроде «cannot convert» спрятало бы
// настоящее расхождение с SDK. Само слово ожидания в этих пояснениях не писать:
// -verify ищет его во всех комментариях файла.
//
// Ошибка «unavailable» выдаётся на каждое упоминание недоступного имени (тип в
// аннотации, вызов инициализатора или метода), но не на обращение к члену через
// значение недоступного типа: такие обращения проверяются по SDK без ожиданий.

import HealthKit
import SwiftUI

/// Компилируется, только если тип значения совпадает с T в точности.
/// Параметр inout не допускает неявных преобразований: аннотация
/// `let s: HKWorkoutSession? = builder.workoutSession` прошла бы и для необязательного,
/// и для обязательного свойства, а `let t: TimeInterval = x` прошла бы и для CGFloat.
private func requireExactType<T>(_ value: inout T, _ type: T.Type) {}

private func requireSendable<T: Sendable>(_ type: T.Type) {}

private func requireHashable<T: Hashable>(_ type: T.Type) {}

// Делегат с обоими обязательными методами: в проходе А компилятор сверяет их
// имена и типы с настоящим протоколом SDK. Что эти методы в протоколе обязательны
// (а не просто есть у класса), закрепляют вызовы через протокол в contractWorkout.
final class ContractBuilderDelegate: NSObject, HKLiveWorkoutBuilderDelegate { // expected-error {{is unavailable in Mac Catalyst}}
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {} // expected-error {{is unavailable in Mac Catalyst}}
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {} // expected-error {{is unavailable in Mac Catalyst}}
}

func contractWorkout(store: HKHealthStore, configuration: HKWorkoutConfiguration,
                     delegate: ContractBuilderDelegate) throws {
    // Инициализатор бросает ошибку и не возвращает nil: без `throws` у замены
    // `try` дал бы предупреждение, при `init?` не сошёлся бы тип.
    let session: HKWorkoutSession = try HKWorkoutSession(healthStore: store, configuration: configuration) // expected-error {{is unavailable in Mac Catalyst}}
    var builder = session.associatedWorkoutBuilder() // expected-error {{is unavailable in Mac Catalyst}}
    requireExactType(&builder, HKLiveWorkoutBuilder.self) // expected-error {{is unavailable in Mac Catalyst}}
    requireSendable(HKLiveWorkoutBuilder.self) // expected-error {{is unavailable in Mac Catalyst}}

    let source = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration) // expected-error {{is unavailable in Mac Catalyst}}
    let sourceWithoutConfiguration = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: nil) // expected-error {{is unavailable in Mac Catalyst}}
    requireSendable(HKLiveWorkoutDataSource.self) // expected-error {{is unavailable in Mac Catalyst}}
    var types = source.typesToCollect
    requireExactType(&types, Set<HKQuantityType>.self)
    source.enableCollection(for: HKQuantityType(.heartRate), predicate: nil)
    source.disableCollection(for: HKQuantityType(.heartRate))

    // Запись и чтение свойств: запись проверяет, что свойство изменяемое
    // и принимает такой тип, чтение закрепляет точный тип.
    builder.dataSource = sourceWithoutConfiguration
    var currentSource = builder.dataSource
    requireExactType(&currentSource, HKLiveWorkoutDataSource?.self) // expected-error {{is unavailable in Mac Catalyst}}

    builder.delegate = delegate
    var currentDelegate = builder.delegate
    requireExactType(&currentDelegate, (any HKLiveWorkoutBuilderDelegate)?.self) // expected-error {{is unavailable in Mac Catalyst}}

    // Обязательные методы вызываются через сам протокол, а не через класс. Класс
    // ContractBuilderDelegate закрепляет только то, что их можно реализовать: если из
    // замены протокола убрать требование, лишний метод класса никому не мешает, и
    // код часов без этого метода в делегате прошёл бы проверку, а в Xcode нет.
    // Вызов через значение протокола требует, чтобы требование в протоколе было.
    let anyDelegate: any HKLiveWorkoutBuilderDelegate = delegate // expected-error {{is unavailable in Mac Catalyst}}
    anyDelegate.workoutBuilder(builder, didCollectDataOf: [])
    anyDelegate.workoutBuilderDidCollectEvent(builder)

    builder.shouldCollectWorkoutEvents = true
    var collectsEvents = builder.shouldCollectWorkoutEvents
    requireExactType(&collectsEvents, Bool.self)

    var elapsed = builder.elapsedTime
    requireExactType(&elapsed, TimeInterval.self)

    var owner = builder.workoutSession
    requireExactType(&owner, HKWorkoutSession?.self)

    var activity = builder.currentWorkoutActivity
    requireExactType(&activity, HKWorkoutActivity?.self)
}

struct ContractCrownView: View {
    @State private var weight = 60.0

    var body: some View {
        VStack {
            // Все параметры: в SDK это перегрузка watchOS 6 (с `by:`).
            Text("Вес")
                .digitalCrownRotation($weight, from: 0, through: 300, by: 2.5, sensitivity: .low, // expected-error {{is unavailable in iOS}}
                                      isContinuous: false, isHapticFeedbackEnabled: true)
            // Только обязательные: в SDK это перегрузка watchOS 9 (с onChange:/onIdle:).
            Text("Вес")
                .digitalCrownRotation($weight, from: 0, through: 300) // expected-error {{is unavailable in iOS}}
        }
    }
}

// Набор случаев без switch: своё перечисление в switch ведёт себя не как перечисление SDK.
func contractSensitivity() -> [DigitalCrownRotationalSensitivity] { // expected-error {{is unavailable in iOS}}
    requireSendable(DigitalCrownRotationalSensitivity.self) // expected-error {{is unavailable in iOS}}
    requireHashable(DigitalCrownRotationalSensitivity.self) // expected-error {{is unavailable in iOS}}
    return [.low, .medium, .high]
}
