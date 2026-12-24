# Проверка кода приложений без Xcode: Mac Catalyst из Command Line Tools

Дата проверки фактов: 2026-11-22.

Номера в квадратных скобках ведут к списку источников в конце. Команды для повтора даны с переменной `SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk`.

## Коротко

Xcode не установлен, но в Command Line Tools 16.4 есть SDK macOS 15.5, а внутри него библиотеки Mac Catalyst (приложения iPad на Mac) версии 18.5. Это та же версия, что у SDK iOS в Xcode 16.4, поэтому компилятор `swiftc` с целью `arm64-apple-ios17.0-macabi` проверяет код iPhone почти как Xcode: имена, сигнатуры, типы и доступность по версиям (API из iOS 18 без `if #available` даёт ошибку). Код компилируется до SIL (промежуточного языка компилятора), а не только до проверки типов: так видны ещё и ошибки, которые компилятор находит после типов (переменная до присваивания, нет `return`, два `@main`) и предупреждения о гонках при передаче значений. SDK watchOS нет совсем, поэтому код часов проверяется тем же способом, а API часов, которых в Catalyst нет или которые там помечены недоступными, подставляются файлами-заменами из `scripts/typecheck/`. Замены HealthKit и SwiftUI сверяются с настоящими объявлениями SDK автоматически (контракт и режим `-verify`), замена WatchKit сверена только с документацией. Проверка часов слабее проверки iPhone: она не видит API, которых нет на watchOS, но есть в iOS (в одном SwiftUI таких пометок 1054), и различий версий watchOS 10 и iOS 17. Часть этих дыр закрыта простыми правилами текста (П1-П7, раздел 5.6): например, типы UIKit, которых нет на часах, и проверка версии только для одной платформы. Окончательный ответ даст только сборка в Xcode 16.4.

## 1. Что есть на Mac

| Факт | Значение | Как повторить |
|---|---|---|
| Command Line Tools | 16.4.0 | `pkgutil --pkg-info=com.apple.pkg.CLTools_Executables` |
| Компилятор | Swift 6.1.2 (swiftlang-6.1.2.1.2) | `swiftc --version` |
| SDK по умолчанию | `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`, ссылка на `MacOSX15.5.sdk` | `xcrun --sdk macosx --show-sdk-path`, `ls -l` |
| Версия SDK | macOS 15.5, сборка 24F74, `iOSSupportVersion` 18.5 | `plutil -p $SDK/System/Library/CoreServices/SystemVersion.plist` |
| Соответствие версий | `VersionMap.macOS_iOSMac`: macOS 15.5 = Catalyst 18.5 | `python3 -c 'import json; print(json.load(open("'$SDK'/SDKSettings.json"))["VersionMap"]["macOS_iOSMac"]["15.5"])'` |
| Цель Catalyst | `SupportedTargets.iosmac`: `LLVMTargetTripleSys = ios`, `LLVMTargetTripleEnvironment = macabi`, `SystemPrefix = /System/iOSSupport`, минимальные версии от 13.1 до 18.5 (17.0 есть), `MaximumDeploymentTarget = 18.5.99` | то же, ключ `SupportedTargets` |
| Библиотеки Catalyst | `$SDK/System/iOSSupport/System/Library/Frameworks`: UIKit, SwiftUI, WatchConnectivity и др.; HealthKit, CoreMotion, SwiftUICore в основном `System/Library/Frameworks` | `ls` |
| WatchKit | в SDK macOS нет совсем | `find $SDK -iname '*watchkit*'` пусто |
| SDK iOS и watchOS | нет (они только в Xcode); в `/Library/Developer/CommandLineTools/SDKs/` только SDK macOS (14, 14.5, 15, 15.2, 15.5), скрипт берёт тот, что по умолчанию | `ls /Library/Developer/CommandLineTools/SDKs/`; `xcodebuild -showsdks` отвечает «tool 'xcodebuild' requires Xcode» |

Xcode 16.4 по своим Release Notes содержит SDK iOS 18.5, watchOS 11.5 и macOS Sequoia 15.5 [1]. Command Line Tools 16.4 того же выпуска.

**Соответствует ли SDK macOS 15.5 набору API iOS 18.5.** По версиям да: Catalyst 18.5 из этого SDK и SDK iOS 18.5 из Xcode 16.4 вышли одним выпуском, а версии Catalyst совпадают с версиями iOS (`VersionMap`). Но это SDK Catalyst, а не SDK iOS: в нём нет WatchKit, есть пометки «недоступно в Mac Catalyst» и API только для Mac (раздел 4). Побайтное совпадение заголовков с SDK iOS 18.5 не проверялось (SDK iOS нет).

## 2. Команда и флаги

```
swiftc -emit-sil -wmo -o /dev/null \
  -parse-as-library \
  -target arm64-apple-ios17.0-macabi \
  -sdk "$SDK" \
  -Fsystem "$SDK/System/iOSSupport/System/Library/Frameworks" \
  -I "$SDK/System/iOSSupport/usr/lib/swift" \
  -swift-version 5 -strict-concurrency=complete \
  -D DEBUG \
  -diagnostic-style llvm \
  -module-name TrainerPhone <файлы>
```

| Флаг | Зачем | Откуда |
|---|---|---|
| `-emit-sil -wmo -o /dev/null` | типы плюс обязательные проверки SIL (раздел 6), один процесс на модуль, сам SIL не сохраняется. Для замен и контрактов вместо этого `-typecheck` | `swiftc --help`, опыт (раздел 6) |
| `-parse-as-library` | все файлы как библиотека: `main.swift` в проекте нет (проверка К14), а одиночный файл без флага разбирается как скрипт (раздел 6) | `swiftc --help`, опыт |
| `-target arm64-apple-ios17.0-macabi` | Mac Catalyst с минимальной версией 17.0, как минимальная iOS проекта; для часов та же (watchOS 10 и iOS 17 вышли вместе) | `SDKSettings.json`, `project.yml` |
| `-Fsystem ...iOSSupport.../Frameworks`, `-I ...iOSSupport/usr/lib/swift` | библиотеки Catalyst (`SystemPrefix`); без них SwiftUI не находит `View` | `SDKSettings.json`, опыт |
| `-swift-version 5 -strict-concurrency=complete` | как `SWIFT_VERSION = 5.0` и `SWIFT_STRICT_CONCURRENCY = complete` у целей | [2], [3] |
| `-D DEBUG` | конфигурация Debug, которой ставим на устройства | XcodeGen 2.48.0 `debug.yml`: `SWIFT_ACTIVE_COMPILATION_CONDITIONS: DEBUG` [4] |
| `-diagnostic-style llvm` | диагностика строкой `путь:строка:столбец: error|warning: текст`, её легко посчитать | `swiftc --help` |
| `-module-name` | имя модуля как у цели в `project.yml` | `project.yml` |

`-module-cache-path` не задаётся (раздел 7).

Откуда компилятор берёт SwiftUI: флаг `-Rmodule-loading` печатает `source: '.../System/iOSSupport/System/Library/Frameworks/SwiftUI.framework/Modules/SwiftUI.swiftmodule/arm64e-apple-ios-macabi.swiftinterface'`. Отдельных интерфейсов для `arm64` (без `e`) нет, компилятор берёт `arm64e`.

## 3. Что совпадает с iOS

Swift считает доступность в Catalyst унаследованной от iOS, если для Catalyst не указано отдельно: функция `inheritsAvailabilityFromPlatform` возвращает истину для пары «macCatalyst, iOS» [5]. Поэтому пометка `API_AVAILABLE(ios(18.0))` без упоминания Catalyst в Catalyst означает «с 18.0».

Опыты (2026-11-22, файлы-пробы во временной папке, флаги как в разделе 2):

| № | Опыт | Результат |
|---|---|---|
| О1 | скелеты шага 102 (коммит `b9d2ed0`): iPhone 6 файлов, часы 3 файла и 1 замена; то же после слияния этапа 1 (коммит `e8e49ee`, в `Shared/` 15 файлов): iPhone 20, часы 17; коммит `16a053b` (в `Shared/` 17 файлов, в `iOS/` 12): iPhone 29, часы 19 | ни ошибок, ни предупреждений |
| О2 | `HKSampleType.stateOfMindType()` (iOS 18) без проверки версии | `error: 'stateOfMindType()' is only available in Mac Catalyst 18.0 or newer` |
| О3 | то же внутри `if #available(iOS 18.0, *)` | ошибок нет |
| О4 | `Tab("a", systemImage: "tray") { ... }` из SwiftUI (iOS 18) | `'Tab' is only available in Mac Catalyst 18.0 or newer` |
| О5 | обработчик `HKHeartbeatSeriesQuery` с 4 параметрами вместо 5; `CMDeviceMotion.userAcceleration` в `Double`; результат `transferFile` в `Bool` | три ошибки типов: `expects 5 arguments, but 4 were used`, `cannot convert value of type 'CMAcceleration'`, `cannot convert value of type 'WCSessionFileTransfer'` |
| О6 | без замен доступны: `HKHeartbeatSeriesQuery`, `CMMotionManager` (`deviceMotion`, `startDeviceMotionUpdates`), `WCSession` (`transferFile`, `isReachable`, `outstandingFileTransfers`, а также `isPaired`, `isWatchAppInstalled`), `ShareLink`, `fileImporter` | ошибок нет |

Поиск по заголовкам HealthKit, CoreMotion, WatchConnectivity и UIKit: нет ни одного API, у которого версия iOS не выше 17.0, а версия Catalyst выше 17.0 (поиск по строкам, где есть и `ios(...)`, и `macCatalyst(...)`; многострочные объявления так не видны). В HealthKit единственный символ, доступный на iOS и недоступный в Catalyst, это `sendToRemoteWorkoutSession` (`HKWorkoutSession.h`, строка 283; зеркалирование тренировки, проекту не нужен).

В интерфейсе SwiftUI для Catalyst пометок `@available(macCatalyst, unavailable)` 5, все про Mac (например, `DocumentLaunchView`, `dialogPreventsAppTermination`); явные версии Catalyst есть только 13.4, 14.0 и 16.2.

```
I=$SDK/System/iOSSupport/System/Library/Frameworks/SwiftUI.framework/Modules/SwiftUI.swiftmodule/arm64e-apple-ios-macabi.swiftinterface
grep -c '@available(macCatalyst, unavailable)' $I     # 5
grep -o 'macCatalyst [0-9.]*' $I | sort | uniq -c     # 13.4, 14.0, 16.2
```

## 4. Где Catalyst расходится с iOS и watchOS

| Символ | Catalyst | iOS | watchOS | Где записано |
|---|---|---|---|---|
| `HKWorkoutSession` (класс), `prepare`, `startActivity`, `end` | да | с 17.0 | да | `HKWorkoutSession.h`, строки 54, 168-200 |
| `HKWorkoutSession(healthStore:configuration:)` | нет | нет | с 5.0 | `HKWorkoutSession.h`, 153-155: `API_UNAVAILABLE(ios, tvos) API_UNAVAILABLE(macos, macCatalyst)` |
| `associatedWorkoutBuilder()` | нет | нет | с 5.0 | `HKWorkoutSession.h`, 228: `API_UNAVAILABLE(ios)` |
| `HKLiveWorkoutBuilder`, `HKLiveWorkoutBuilderDelegate` | нет | нет | с 5.0 | `HKLiveWorkoutBuilder.h`, 19-21 и 63-66: `API_UNAVAILABLE(ios)` |
| `HKLiveWorkoutDataSource` | нет | нет | с 5.0 | `HKLiveWorkoutDataSource.h`, 21-24 |
| `HKHeartbeatSeriesQuery` | да | да | да | `HKHeartbeatSeriesQuery.h` |
| `CMMotionManager`, `deviceMotion` | да | да | да | `CMMotionManager.h`, 89: `API_AVAILABLE(ios(4.0)) API_UNAVAILABLE(macos)` (только macOS без Catalyst) |
| `WCSession`, `transferFile`, `isReachable`, `outstandingFileTransfers` | да | да | да | `WCSession.h`, 30, 88, 127, 130 |
| `WCSession.isPaired`, `isWatchAppInstalled`, `isComplicationEnabled`, `remainingComplicationUserInfoTransfers`, `watchDirectoryURL`, `transferCurrentComplicationUserInfo`, `sessionWatchStateDidChange` | да | да | **нет** | `WCSession.h`, 61, 64, 67, 70, 73, 120, 157: `__WATCHOS_UNAVAILABLE` |
| `WCSession.isCompanionAppInstalled`, `iOSDeviceNeedsUnlockAfterRebootForReachability`, `sessionCompanionAppInstalledDidChange` | нет | нет | да | `WCSession.h`, 80, 91, 160: `__IOS_UNAVAILABLE` (понадобятся замены) |
| `WCSessionDelegate.sessionDidBecomeInactive`, `sessionDidDeactivate` | обязательны | обязательны | **недоступны** | `WCSession.h`, 149, 152 |
| SwiftUI `digitalCrownRotation`, `DigitalCrownRotationalSensitivity` | нет | нет | с 6.0 | интерфейс SwiftUI, 6258-6313: `@available(iOS, unavailable)`, Catalyst наследует |
| SwiftUI `fileImporter` | да | с 14.0 | **нет** | интерфейс SwiftUI, 6315-6329: `@available(watchOS, unavailable)` |
| SwiftUI `ShareLink` | да | с 16.0 | с 9.0 | интерфейс SwiftUI, 15356-15358 |
| WatchKit (`WKInterfaceDevice` и всё остальное) | модуля нет | модуля нет | да | `find $SDK -iname '*watchkit*'` пусто |
| UIKit `UIColor`, `UIImage`, `UIFont` | да | с 2.0 | с 2.0 | документация Apple [22]-[24] |
| UIKit `UIDevice`, `UIApplication`, `UIScreen` | да | с 2.0 | **нет** | документация Apple [11], [25], [26]: в списке платформ нет watchOS |
| SwiftUI `UIViewRepresentable`, `UIApplicationDelegateAdaptor` (мосты к UIKit) | да | с 13.0 и с 14.0 | **нет** | документация Apple [27], [28] |
| `UIColor.systemBackground` (член типа, который на часах есть) | да | с 13.0 | **нет** | документация Apple [29] |

Пути: HealthKit и CoreMotion в `$SDK/System/Library/Frameworks/<имя>.framework/Headers/`, WatchConnectivity в `$SDK/System/iOSSupport/System/Library/Frameworks/WatchConnectivity.framework/Headers/WCSession.h`, интерфейс SwiftUI как в разделе 3.

Что это значит.

- **Код iPhone.** Ложные ошибки дали бы символы с пометкой «недоступно в Mac Catalyst»: в заголовках UIKit 102 такие строки (например, `UIFontDescriptor.matrix`), команда `grep -h -c 'API_UNAVAILABLE([^)]*macCatalyst' $SDK/System/iOSSupport/System/Library/Frameworks/UIKit.framework/Headers/*.h | paste -sd+ - | bc`. Ложное отсутствие ошибок дали бы API только для Mac (например, `titlebar` у окна: `NSToolbar+UIKitAdditions.h`, строка 52, `API_AVAILABLE(macCatalyst(13.0))`). Проекту ни те, ни другие не нужны.
- **Код часов.** Всё, что есть в iOS и нет на watchOS, проверка пропустит. В интерфейсе SwiftUI пометок `@available(watchOS, unavailable)` 1054, в SwiftUICore ещё 55 (команда `grep -c '@available(watchOS, unavailable)'` по двум интерфейсам). Пример: `fileImporter`, `EditButton`, `TextEditor`. Плюс члены `WCSession` только для iPhone и большая часть UIKit (следующий пункт).
- **UIKit в коде часов.** На watchOS UIKit есть, но урезан: по документации у `UIColor`, `UIImage`, `UIFont` в платформах есть watchOS 2.0, а у `UIDevice`, `UIApplication`, `UIScreen` watchOS нет (таблица выше). В Catalyst UIKit полный, и код его видит даже без `import UIKit`. Опыт: файл часов с одним `import SwiftUI` и строками `UIDevice.current.isBatteryMonitoringEnabled = true` и `UIDevice.current.batteryLevel` (или `_ = UIApplication.shared`) проходит этап 4 без ошибок. В интерфейсе SwiftUI для Catalyst строка `import UIKit` без `@_exported` (строка 19), так что UIKit, видимо, приходит через часть SwiftUI на Objective-C. Точный путь не выяснялся, важен результат опыта. Поэтому одного запрета `import UIKit` мало: правило П6 запрещает в `Watch/` любые имена `UI...`, кроме `UIColor`, `UIImage`, `UIFont` (раздел 5.6).
- **`WCSessionDelegate` в коде часов.** В Catalyst методы `sessionDidBecomeInactive` и `sessionDidDeactivate` обязательны, как на iOS: без них ошибка `type 'Receiver' does not conform to protocol 'WCSessionDelegate'`. На watchOS их нет (`__WATCHOS_UNAVAILABLE`). Расширение протокола не помогает: компилятор пишет, что метод не из `@objc` не выполняет требование `@objc`-протокола. Помогает `#if os(iOS)` вокруг этих двух методов: в Catalyst `os(iOS)` истинно, и блок проверяется, а в цели часов он выбрасывается. Это правило для будущего шага WatchConnectivity; скрипт его не проверяет.

## 5. Как проверяются часы

### 5.1. Три вида замен

Все в `scripts/typecheck/`, папка не входит в цели Xcode (`project.yml`, проверка К5).

1. **Модуль-заменитель WatchKit** (`WatchKit.swift`). Скрипт собирает его в отдельный модуль с именем `WatchKit` во временную папку (`swiftc -emit-module -enable-library-evolution`), проверка часов получает `-I <папка>`. Сейчас в нём только `WKInterfaceDevice` (`current()`, `isBatteryMonitoringEnabled`, `batteryLevel`, `batteryState`) и `WKInterfaceDeviceBatteryState`. Сигнатуры переписаны с документации Apple [6]-[11]. Числовые значения случаев перечисления в документации не показаны (взяты по аналогии с `UIDeviceBatteryState`).
2. **Замены в модуле часов** (`WatchShims.swift`) для символов, которые в SDK есть, но недоступны в Catalyst: `HKWorkoutSession(healthStore:configuration:)`, `associatedWorkoutBuilder()`, `HKLiveWorkoutBuilder`, `HKLiveWorkoutBuilderDelegate`, `HKLiveWorkoutDataSource`, `digitalCrownRotation`, `DigitalCrownRotationalSensitivity` [12]-[18]. Файл компилируется вместе с `Watch/` и `Shared/`.
3. **Контракты** (`WatchShimsContract.swift`, `WatchKitContract.swift`): файлы, которые используют каждое объявление замен и закрепляют точные типы.

### 5.2. Почему замены вообще работают

Два правила компилятора Swift 6.1:

- тип верхнего уровня из своего модуля заслоняет одноимённый тип из импортированного модуля. Комментарий в `lib/AST/NameLookup.cpp`: «Top-level type declarations in a module shadow other declarations visible through the module's imports» [19]. Следствие: заменённый тип объявляется целиком, со всеми нужными членами, а члены, унаследованные от настоящего доступного родителя (`HKWorkoutBuilder`), остаются настоящими;
- для членов (инициализатор, метод) своё расширение с той же сигнатурой не спорит с недоступным членом SDK: решатель типов штрафует ссылку на недоступное объявление (`SK_Unavailable`, «use of an unavailable declaration», `include/swift/Sema/ConstraintSystem.h`) и выбирает доступное [20].

Обязательный метод протокола SDK заменой убрать нельзя (случай `WCSessionDelegate`, раздел 4).

### 5.3. Как доказано, что замены повторяют SDK

Главная опасность замен: ошибка в замене (не тот тип, не та метка) спрячет ошибку в коде часов, и проверка «пропустит» код, который в Xcode не соберётся. Поэтому контракт компилируется дважды.

- **Проход А: контракт против настоящего SDK, без замен, в режиме `-Xfrontend -verify`.** В этом режиме компилятор сверяет свою диагностику с особыми комментариями в файле, например `// expected-error {{is unavailable in Mac Catalyst}}` [21]. Совпадение должно быть точным: лишняя ошибка (не та метка, не тот тип, нет такого члена) и недостающая (символ вдруг стал доступен) это провал. Сообщение достаточно найти подстрокой. Каждая строка контракта, где компилятор жалуется на недоступность, помечена таким ожиданием; сейчас ожиданий 18. Ошибка «недоступно» выдаётся на каждое упоминание недоступного имени (тип в аннотации, вызов инициализатора или метода), но не на обращение к члену через значение недоступного типа: такие обращения (`builder.elapsedTime`) сверяются с SDK как есть.
- **Проход Б: тот же контракт вместе с `WatchShims.swift`, с `-warnings-as-errors`.** Должен пройти чисто.

Раз один и тот же текст сходится и с SDK, и с заменами, замены повторяют SDK во всём, что использует контракт. Если в замене сломать сигнатуру, вызов в контракте либо не сходится с заменой (ошибка типа), либо компилятор откатывается к недоступному объявлению SDK (ошибка «недоступно»); оба случая проверены мутациями (Т7-Т9 в `docs/defense/apps-setup.md`).

**Точные типы.** Аннотация `let s: HKWorkoutSession? = builder.workoutSession` прошла бы и тогда, когда свойство на самом деле необязательное, и тогда, когда обязательное (Swift сам обернёт значение в `Optional`), а `let t: TimeInterval = x` прошла бы и для `CGFloat` (неявное преобразование `CGFloat` и `Double`). Опыт: замена с `workoutSession: HKWorkoutSession` и с `elapsedTime: CGFloat` проходит с такими аннотациями без ошибок. Поэтому контракт читает свойства через функцию `requireExactType(&значение, Тип.self)` с параметром `inout`: для `inout` компилятор не делает никаких неявных преобразований, и тип должен совпасть в точности. Так же закреплено, что `HKLiveWorkoutBuilder`, `HKLiveWorkoutDataSource` и `DigitalCrownRotationalSensitivity` `Sendable` (у классов в заголовках `NS_SWIFT_SENDABLE`).

**Сторож ожиданий.** `-verify` принимает любое ожидание, в том числе `{{cannot convert}}`: тогда настоящее расхождение с SDK было бы записано как «ожидаемое», и проход А стал бы бессмысленным. Опыт: такая строка в контракте проходит `-verify` с кодом 0. Поэтому скрипт до прохода А проверяет текст контракта: каждое ожидание имеет вид `expected-error {{is unavailable in Mac Catalyst}}` или `{{is unavailable in iOS}}`, допускается число (`expected-error 2 {{...}}`), но не `*` (в `-verify` это «ноль или больше», такое ожидание можно не выполнить); `expected-warning`, `expected-note` и всё остальное запрещено; ожиданий не меньше одного. Сам маркер ожидания нельзя писать и в пояснительных комментариях контракта: `-verify` ищет его во всех комментариях файла.

**Перегрузки колёсика.** В SDK у `digitalCrownRotation(_:from:through:by:...)` пометка `@_disfavoredOverload`, и вызов без `by:` на watchOS 9+ выбирает другую перегрузку, с `onChange:` и `onIdle:` (строка 6311 интерфейса). Это видно в проходе А: две строки контракта с колёсиком дают ошибки про две разные перегрузки. Замена одна на оба вида вызова. Контракт доказывает, что оба вызова есть в SDK и сходятся с заменой; аргументы `onChange:`/`onIdle:` замена не принимает (ложная ошибка, тогда замену расширить).

**Обязательные методы протокола.** Класс в контракте, который реализует оба метода `HKLiveWorkoutBuilderDelegate`, проверяет только, что их можно реализовать с такими именами и типами. Если из замены протокола убрать требование, лишний метод класса никому не мешает: оба прохода проходили, и код часов, где делегат забыл обязательный метод, прошёл бы проверку, а в Xcode не собрался бы (найдено при проверке, опыт подтвердил). Поэтому контракт ещё и вызывает оба метода через значение самого протокола: `let anyDelegate: any HKLiveWorkoutBuilderDelegate = delegate`, затем `anyDelegate.workoutBuilderDidCollectEvent(builder)`. Такой вызов компилируется, только если метод объявлен в протоколе. С убранным требованием проход Б падает: `value of type 'any HKLiveWorkoutBuilderDelegate' has no member 'workoutBuilderDidCollectEvent'`.

**Сторож полноты.** Проходы А и Б сверяют только то, чем контракт пользуется. Член, добавленный в замену без строки контракта (например, свойство `lapCount`, которого в SDK нет), прошёл бы оба прохода, а код часов с ним прошёл бы проверку. Поэтому скрипт выписывает из файла замены имена всех объявлений (типы, члены, случаи перечислений, внешние метки параметров инициализаторов и методов) и требует, чтобы каждое имя было отдельным словом в коде контракта (комментарии не считаются). Объявления под `@available(*, unavailable)` пропускаются: они повторяют `NS_UNAVAILABLE` из заголовка, и пользоваться ими нельзя. Сейчас в `WatchShims.swift` 32 разных имени, в `WatchKit.swift` 10. Метки ловят и новую перегрузку старого имени, если у неё есть новая метка (`enableCollection(for:interval:)`). Не ловится перегрузка, все метки которой уже есть в контракте (опыт: добавленный `init(healthStore:)` у `HKLiveWorkoutDataSource` проходит): сторож сверяет имена, а не сигнатуры целиком.

**Контракт WatchKit** компилируется только с модулем-заменителем: настоящего WatchKit нет. Он ловит случайную порчу `WatchKit.swift`, а правильность сигнатур держится на ссылках на документацию.

### 5.4. Перечисления: своё ведёт себя не как SDK

Перечисление из модуля SDK «устойчивое» (resilient: модуль собран так, что в новых версиях могут появиться новые случаи). По нему `switch` без `@unknown default` даёт предупреждение. Опыт с `UIDevice.BatteryState` (перечисление из Objective-C, как и `WKInterfaceDeviceBatteryState`): `warning: switch covers known cases, but 'UIDevice.BatteryState' may have additional unknown values`. По перечислению из своего модуля или из модуля без library evolution такого предупреждения нет.

- Для модуля-заменителя WatchKit это решено флагом `-enable-library-evolution`: с ним предупреждение такое же, как у настоящего. Контракт WatchKit проверяется в режиме `-verify` и содержит `switch` без `@unknown default` с ожидаемым предупреждением: если флаг убрать, предупреждения не будет, и `-verify` это поймает (мутация в `docs/defense/apps-setup.md`). Сторож разрешает в этом контракте только это предупреждение и его пояснение (note).
- Обратное (`@unknown default` у несоответствующего перечисления) предупреждения не даёт ни в каком случае, поэтому само по себе устойчивость не закрепляет.
- Для `DigitalCrownRotationalSensitivity` в `WatchShims.swift` флаг не поможет (замена в модуле часов), поэтому правило: в коде часов не делать `switch` по перечислениям из `WatchShims.swift`.

### 5.5. Правила для замен

- Замена добавляется, только когда код часов использует watch-only API, и только вместе со строками контракта (что каждое имя замены есть в контракте, проверяет сторож полноты).
- У каждого объявления источник: заголовок или интерфейс SDK со строками и ссылка на документацию Apple.
- Тела только `fatalError("только для проверки типов")`: код никогда не запускается.
- Замены не дают предупреждений (компилируются с `-warnings-as-errors`).
- В коде часов нет `switch` по перечислениям из `WatchShims.swift`.

### 5.6. Чего проверка часов не видит

- API, которых нет на watchOS, но есть в iOS и Catalyst (раздел 4: 1054 + 55 пометок в SwiftUI и SwiftUICore, большая часть UIKit, члены `WCSession` только для iPhone). Частично закрыто простыми проверками текста в скрипте (этап 0):
  - П1: `targetEnvironment(macCatalyst)` в любом коде;
  - П2: `os(watchOS)` в коде часов;
  - П3: `import UIKit` и `import AppKit` в коде часов (AppKit на часах нет, UIKit урезан, отдельный импорт не нужен);
  - П4: любой `import`, кроме `Foundation`, в `Shared/`;
  - П5: члены `WCSession` только для iPhone в коде часов;
  - П6: имена `UI...` в коде часов, кроме `UIColor`, `UIImage`, `UIFont` (раздел 4). Ловит `UIDevice`, `UIApplication`, `UIScreen` и мосты SwiftUI к UIKit (`UIViewRepresentable`, `UIApplicationDelegateAdaptor`), которых на часах нет. Не ловит члены разрешённых типов: `UIColor.systemBackground` есть в iOS и нет на watchOS [29], а правило его пропустит;
  - П7: проверка версии в коде часов, которая называет только одну из платформ iOS и watchOS (следующий пункт).

  Остальное (например, `fileImporter` из SwiftUI) увидит только сборка в Xcode.
- Версии: доступность проверяется по iOS 17, а не по watchOS 10. Обычно API приходят парами (iOS 17 и watchOS 10 вышли вместе), но совпадение не гарантировано. Отсюда правило для проверок версии в коде часов: называть обе платформы, `if #available(iOS 18.0, watchOS 11.0, *)`. Опыты с `HKSampleType.stateOfMindType()` (iOS 18, watchOS 11) в файле часов, что даёт этап 4 (без правила П7):
  - `if #available(watchOS 11.0, *) { ... }`: ложная ошибка `'stateOfMindType()' is only available in Mac Catalyst 18.0 or newer`. При проверке через Catalyst условие для watchOS не действует, для iOS действует `*`, то есть минимальная версия 17. То же с `@available(watchOS 11.0, *)` у функции;
  - `if #available(iOS 18.0, *) { ... }`: этап 4 проходит, а на часах условие всегда истинно (для watchOS действует `*`), и Xcode должен выдать ошибку о watchOS 11. Ложный пропуск;
  - `if #available(iOS 18.0, watchOS 11.0, *)` и `@available(iOS 18.0, watchOS 11.0, *)`: этап 4 проходит, и на часах условие правильное.

  П7 запрещает в `Watch/` строки с `#available`, `#unavailable` или `@available`, где из iOS и watchOS названа только одна. Строки без этих платформ (`@available(*, unavailable)`) правило не трогает. Проверка идёт по строке: условие, разбитое на несколько строк, правило может понять неверно.
- Замены верны настолько, насколько верен контракт; WatchKit сверен только с документацией (текущей, а не SDK watchOS 11.5).
- Условная компиляция: в коде часов при проверке `#if os(watchOS)` выбрасывается (поэтому запрещено правилом П2), а `#if os(iOS)` проверяется. Обратная сторона: ветка `#else` после `#if os(iOS)` при проверке выбрасывается, а в цели часов именно она и компилируется. Скрипт этого не ловит; в коде часов `#else` после такого условия не писать. `#if canImport(UIKit)` расхождения не даёт: UIKit есть и в Catalyst, и на watchOS (UIColor, UIImage, UIFont с watchOS 2.0), так что условие истинно в обоих местах (на SDK watchOS не проверено).

## 6. Режим языка и что видит компилятор

- **Swift 5 + `-strict-concurrency=complete`.** Глобальная `var` даёт предупреждение `var 'probeCounter' is not concurrency-safe because it is nonisolated global shared mutable state; this is an error in the Swift 6 language mode`, код 0. Без `-strict-concurrency` ничего, в Swift 6 ошибка. Так же ведёт себя Xcode с `SWIFT_STRICT_CONCURRENCY = complete` при Swift 5 («produce warnings for possible data races», [2]). Поэтому предупреждения скрипт печатает и считает, но не падает; флаг `--warnings-as-errors` делает их ошибками.
- **`-parse-as-library`.** Один файл без флага разбирается как скрипт (верхнеуровневый код), глобальные переменные в нём привязаны к главному актору, и появляется ложная ошибка `main actor-isolated var 'probeCounter' can not be mutated from a nonisolated context`. С флагом правильное предупреждение.
- **`-D DEBUG`**, как в конфигурации Debug XcodeGen [4].
- **`-emit-sil`, а не `-typecheck`.** Часть ошибок компилятор находит после проверки типов, при построении и обязательной проверке SIL. Опыт: файл с переменной до присваивания, функцией без `return`, `swap(&a[0], &a[0])` и передачей несендабельного значения в `Task.detached` с `-typecheck` даёт 0 сообщений, а с `-emit-sil` даёт `constant 'x' used before being initialized`, `missing return in global function`, `overlapping accesses to 'a'` и предупреждение `sending value of non-Sendable type ... risks causing data races`. Два `@main` в одном модуле: `-typecheck` молчит, `-emit-sil` даёт `'main' attribute can only apply to one type in a module`. Xcode выполняет эти проверки при любой сборке, поэтому скрипт для кода приложений использует `-emit-sil -wmo -o /dev/null` (SIL никуда не пишется). На скелетах это не медленнее: 0,4-0,5 с против 1,5 с у `-typecheck` (один процесс на модуль вместо нескольких).

## 7. Время и кэш

Компилятор строит из интерфейсов SDK кэш модулей. Опыт с пустым кэшем (`-module-cache-path` во временную папку): первый прогон кода iPhone 71,7 с, кэш 221 МБ; второй 0,5 с. Скрипт `-module-cache-path` не задаёт: тогда кэш лежит в системной временной папке (`/var/folders/.../C/clang/ModuleCache`, это видно в выводе `-Rmodule-loading`), вне репозитория, и живёт между запусками. Своя временная папка для кэша означала бы минуту на каждый этап при каждом запуске. Весь скрипт с тёплым кэшем идёт 5,4-6,2 с (шесть замеров 2026-11-22).

Драйвер `swiftc` при каждом вызове заводит в `TMPDIR` папку `TemporaryDirectory.*` и не удаляет её (найдено при проверке: в системной временной папке их накопилось больше 800). Поэтому скрипт после создания своей временной папки делает `export TMPDIR="$tmp"`, и эти папки удаляются вместе с ней. Опыт: число `TemporaryDirectory.*` в системной временной папке до прогона без правки 884, после 888; с правкой до и после 888. Кэш модулей от `TMPDIR` не зависит (он в папке кэшей пользователя `.../C/`): прогоны с правкой идут так же быстро.

## 8. Не подтверждено

- Совпадение SDK из Command Line Tools 16.4 с SDK macOS внутри Xcode 16.4. После установки Xcode сравнить `ProductBuildVersion` (ожидается 24F74).
- Сигнатуры и изоляция WatchKit в SDK watchOS 11.5: документация показывает самый новый SDK. Если в 11.5 у `WKInterfaceDevice` есть `@MainActor` или `Sendable`, в Xcode появятся предупреждения, которых проверка не показала.
- Числовые значения случаев `WKInterfaceDeviceBatteryState` (в документации не показаны).
- Что `switch` без `@unknown default` по настоящему `WKInterfaceDeviceBatteryState` даёт предупреждение: проверено на аналоге `UIDevice.BatteryState` из того же Objective-C, не на SDK watchOS.
- Что заголовки HealthKit в SDK macOS 15.5 описывают символы часов так же, как SDK watchOS 11.5 (один выпуск, но не сравнивалось).
- `-verify` это режим для тестов самого компилятора [21]. Его поведение и тексты ошибок «unavailable» могут измениться в новой версии `swiftc`; тогда этап 3 упадёт с понятным сообщением, и ожидания или сторож придётся поправить.
- Что набор проверок `-emit-sil` совпадает с тем, что Xcode выполняет при сборке Debug (по устройству компилятора это обязательные проходы, но сравнения с Xcode не было).
- Что в цели часов `if #available(iOS 18.0, *)` вокруг API watchOS 11 даёт ошибку сборки: так следует из правил доступности Swift (`*` значит минимальную версию проекта), но на SDK watchOS не проверялось.
- Что на watchOS `import SwiftUI` открывает `UIColor`, `UIImage`, `UIFont` без `import UIKit` (в Catalyst открывает, раздел 4). Если нет, правило П3 придётся ослабить, когда коду часов понадобится один из этих типов.

## Источники

- [1] Apple, Xcode 16.4 Release Notes: https://developer.apple.com/documentation/xcode-release-notes/xcode-16_4-release-notes
- [2] Apple, Build settings reference (`SWIFT_STRICT_CONCURRENCY`): https://developer.apple.com/documentation/xcode/build-settings-reference
- [3] Swift, Enabling complete concurrency checking (Swift 6 migration guide): https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/enabledataracesafety (исходник: https://github.com/swiftlang/swift-migration-guide/blob/main/Guide.docc/EnableDataRaceSafety.md)
- [4] XcodeGen 2.48.0, `SettingPresets/Configs/debug.yml`: https://github.com/yonaskolb/XcodeGen/blob/2.48.0/SettingPresets/Configs/debug.yml
- [5] Swift 6.1, `lib/AST/PlatformKind.cpp` (`inheritsAvailabilityFromPlatform`): https://github.com/swiftlang/swift/blob/release/6.1/lib/AST/PlatformKind.cpp
- [6] Apple, WKInterfaceDevice: https://developer.apple.com/documentation/watchkit/wkinterfacedevice
- [7] Apple, WKInterfaceDevice.current(): https://developer.apple.com/documentation/watchkit/wkinterfacedevice/current()
- [8] Apple, isBatteryMonitoringEnabled: https://developer.apple.com/documentation/watchkit/wkinterfacedevice/isbatterymonitoringenabled
- [9] Apple, batteryLevel: https://developer.apple.com/documentation/watchkit/wkinterfacedevice/batterylevel
- [10] Apple, batteryState: https://developer.apple.com/documentation/watchkit/wkinterfacedevice/batterystate
- [11] Apple, WKInterfaceDeviceBatteryState: https://developer.apple.com/documentation/watchkit/wkinterfacedevicebatterystate ; для сравнения UIDevice (`@MainActor` в объявлении): https://developer.apple.com/documentation/uikit/uidevice
- [12] Apple, HKWorkoutSession init(healthStore:configuration:): https://developer.apple.com/documentation/healthkit/hkworkoutsession/init(healthstore:configuration:)
- [13] Apple, associatedWorkoutBuilder(): https://developer.apple.com/documentation/healthkit/hkworkoutsession/associatedworkoutbuilder()
- [14] Apple, HKLiveWorkoutBuilder: https://developer.apple.com/documentation/healthkit/hkliveworkoutbuilder
- [15] Apple, HKLiveWorkoutBuilderDelegate: https://developer.apple.com/documentation/healthkit/hkliveworkoutbuilderdelegate
- [16] Apple, HKLiveWorkoutDataSource: https://developer.apple.com/documentation/healthkit/hkliveworkoutdatasource
- [17] Apple, digitalCrownRotation: https://developer.apple.com/documentation/swiftui/view/digitalcrownrotation(_:from:through:by:sensitivity:iscontinuous:ishapticfeedbackenabled:)
- [18] Apple, DigitalCrownRotationalSensitivity: https://developer.apple.com/documentation/swiftui/digitalcrownrotationalsensitivity
- [19] Swift 6.1, `lib/AST/NameLookup.cpp` (заслонение импортированных типов своими): https://github.com/swiftlang/swift/blob/release/6.1/lib/AST/NameLookup.cpp
- [20] Swift 6.1, `include/swift/Sema/ConstraintSystem.h` (`SK_Unavailable`): https://github.com/swiftlang/swift/blob/release/6.1/include/swift/Sema/ConstraintSystem.h
- [21] Swift, `docs/Diagnostics.md`, раздел о `-verify`: https://github.com/swiftlang/swift/blob/main/docs/Diagnostics.md
- [22] Apple, UIColor (в платформах watchOS 2.0+): https://developer.apple.com/documentation/uikit/uicolor
- [23] Apple, UIImage (watchOS 2.0+): https://developer.apple.com/documentation/uikit/uiimage
- [24] Apple, UIFont (watchOS 2.0+): https://developer.apple.com/documentation/uikit/uifont
- [25] Apple, UIApplication (watchOS в платформах нет): https://developer.apple.com/documentation/uikit/uiapplication
- [26] Apple, UIScreen (watchOS нет): https://developer.apple.com/documentation/uikit/uiscreen
- [27] Apple, UIViewRepresentable (watchOS нет): https://developer.apple.com/documentation/swiftui/uiviewrepresentable
- [28] Apple, UIApplicationDelegateAdaptor (watchOS нет): https://developer.apple.com/documentation/swiftui/uiapplicationdelegateadaptor
- [29] Apple, UIColor.systemBackground (watchOS нет): https://developer.apple.com/documentation/uikit/uicolor/systembackground

Списки платформ в [11] и [22]-[29] сверены 2026-11-22 по данным страниц документации: `https://developer.apple.com/tutorials/data/documentation/<раздел>/<имя>.json`, поле `metadata.platforms`. У `UIDevice` [11] watchOS в платформах тоже нет.

Локальные источники (пути внутри `$SDK`): `System/Library/CoreServices/SystemVersion.plist`, `SDKSettings.json`; заголовки `HealthKit.framework/Headers/HKWorkoutSession.h`, `HKLiveWorkoutBuilder.h`, `HKLiveWorkoutDataSource.h`, `CoreMotion.framework/Headers/CMMotionManager.h`, `System/iOSSupport/System/Library/Frameworks/WatchConnectivity.framework/Headers/WCSession.h`, `UIKit.framework/Headers/*.h`; интерфейсы `SwiftUI.swiftmodule/arm64e-apple-ios-macabi.swiftinterface` и `SwiftUICore.swiftmodule/arm64e-apple-ios-macabi.swiftinterface`.
